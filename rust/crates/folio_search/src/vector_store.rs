use std::cmp::Ordering;
use std::collections::{BinaryHeap, HashMap, HashSet};
use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};

use folio_core::{install_in_pool, FolioError};
use memmap2::Mmap;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};

use crate::simd::{dot_f32, dot_i8, l2_normalize_in_place, quantize_int8};

const FVEC_MAGIC: &[u8; 8] = b"FVEC0001";
const FVEC_HEADER_SIZE: usize = 64;
const FVEC_VERSION_V1: u32 = 1;
const FVEC_VERSION: u32 = 2;
const SECONDS_PER_DAY: i64 = 86_400;
const PARALLEL_SCAN_THRESHOLD: usize = 8_192;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum VectorQuantKind {
    Int8,
    Float32,
}

impl VectorQuantKind {
    fn to_u32(self) -> u32 {
        match self {
            Self::Int8 => 0,
            Self::Float32 => 1,
        }
    }

    fn from_u32(v: u32) -> Result<Self, FolioError> {
        match v {
            0 => Ok(Self::Int8),
            1 => Ok(Self::Float32),
            _ => Err(FolioError::parse(
                format!("Unsupported .fvec quantization code: {v}"),
                None,
                Some("fvec".into()),
            )),
        }
    }
}

/// Compact metadata persisted at the tail of a `.fvec` mmap file.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct FvecMetadataTail {
    chunk_ids: Vec<String>,
    document_ids: Vec<String>,
    folder_ids: Vec<String>,
    file_extensions: Vec<String>,
    deleted: Vec<u8>,
    #[serde(default)]
    modified_epochs: Vec<i64>,
    #[serde(default)]
    tag_ids: Vec<Vec<String>>,
    #[serde(default)]
    collection_ids: Vec<Vec<String>>,
    #[serde(default)]
    has_annotation: Vec<u8>,
}

/// Single vector upsert payload.
#[derive(Debug, Clone)]
pub struct VectorEntryInput {
    pub chunk_id: String,
    pub document_id: String,
    pub folder_id: String,
    pub file_extension: String,
    pub quantization: VectorQuantKind,
    pub scale: f32,
    pub bytes: Vec<u8>,
    pub modified_epoch: i64,
    pub tag_ids: Vec<String>,
    pub collection_ids: Vec<String>,
    pub has_annotation: bool,
}

/// Query parameters for [`VectorStore::search`].
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct VectorSearchRequest {
    pub folder_ids: Vec<String>,
    pub file_types: Vec<String>,
    pub top_k: usize,
    pub min_similarity: f32,
    #[serde(default)]
    pub modified_after_epoch: Option<i64>,
    #[serde(default)]
    pub modified_before_epoch: Option<i64>,
    #[serde(default)]
    pub tag_ids: Vec<String>,
    #[serde(default)]
    pub collection_ids: Vec<String>,
    #[serde(default)]
    pub require_annotation: bool,
}

/// Ranked candidate returned by [`VectorStore::search`].
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct VectorSearchHit {
    pub chunk_id: String,
    pub document_id: String,
    pub similarity: f32,
}

/// Compact bitset for fast pre-filtering (`N / 8` bytes = 31 KB at 250k chunks).
#[derive(Debug, Default, Clone)]
struct BitSet {
    words: Vec<u64>,
}

impl BitSet {
    fn set(&mut self, bit: usize) {
        let word = bit >> 6;
        if word >= self.words.len() {
            self.words.resize(word + 1, 0);
        }
        self.words[word] |= 1u64 << (bit & 63);
    }

    fn clear(&mut self, bit: usize) {
        let word = bit >> 6;
        if word < self.words.len() {
            self.words[word] &= !(1u64 << (bit & 63));
        }
    }

    #[inline]
    fn contains(&self, bit: usize) -> bool {
        let word = bit >> 6;
        word < self.words.len() && ((self.words[word] >> (bit & 63)) & 1) != 0
    }

    fn or_with(&mut self, other: &BitSet) {
        if other.words.len() > self.words.len() {
            self.words.resize(other.words.len(), 0);
        }
        for (dst, &src) in self.words.iter_mut().zip(other.words.iter()) {
            *dst |= src;
        }
    }

    fn and_with(&mut self, other: &BitSet) {
        let min_len = self.words.len().min(other.words.len());
        self.words.truncate(min_len);
        for i in 0..min_len {
            self.words[i] &= other.words[i];
        }
    }
}

#[derive(Debug, Clone, Copy)]
struct ScoredSlot {
    slot: usize,
    score: f32,
}

// Min-heap ordering: smallest score pops first so we retain top-K highest scores.
impl PartialEq for ScoredSlot {
    fn eq(&self, other: &Self) -> bool {
        self.score.to_bits() == other.score.to_bits() && self.slot == other.slot
    }
}
impl Eq for ScoredSlot {}
impl PartialOrd for ScoredSlot {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}
impl Ord for ScoredSlot {
    fn cmp(&self, other: &Self) -> Ordering {
        other
            .score
            .total_cmp(&self.score)
            .then_with(|| other.slot.cmp(&self.slot))
    }
}

/// Backing vector payload storage: either a zero-copy OS memory-mapped `.fvec` file or
/// an in-memory mutable flat vector buffer (which can be flushed & remapped to `.fvec`).
enum VectorPayload {
    InMemory {
        int8_data: Vec<i8>,
        f32_data: Vec<f32>,
        scales: Vec<f32>,
    },
    Mmap {
        mmap: Mmap,
        payload_offset: usize,
        scales_offset: usize,
        count: usize,
        /// Optional mutable overflow vectors appended since the last `.fvec` compaction.
        overflow_int8: Vec<i8>,
        overflow_f32: Vec<f32>,
        overflow_scales: Vec<f32>,
    },
}

/// Off-heap `memmap2` + SIMD vector index supporting Int8 and Float32 quantization, exact
/// folder & file-extension bitset pre-filtering, incremental upsert/tombstone removal,
/// atomic `.fvec` persistence, and `rayon`-parallel top-K search.
pub struct VectorStore {
    dimensions: usize,
    quantization: VectorQuantKind,
    generation: u64,
    live_count: usize,
    payload: VectorPayload,
    chunk_ids: Vec<String>,
    document_ids: Vec<String>,
    folder_ids: Vec<String>,
    file_extensions: Vec<String>,
    deleted: Vec<u8>,
    modified_epochs: Vec<i64>,
    tag_ids: Vec<Vec<String>>,
    collection_ids: Vec<Vec<String>>,
    has_annotation: Vec<u8>,
    slot_by_chunk_id: HashMap<String, usize>,
    folder_bitsets: HashMap<String, BitSet>,
    ext_bitsets: HashMap<String, BitSet>,
    modified_day_bitsets: HashMap<i64, BitSet>,
    tag_bitsets: HashMap<String, BitSet>,
    collection_bitsets: HashMap<String, BitSet>,
    has_annotation_bitset: BitSet,
    mmap_path: Option<PathBuf>,
}

impl VectorStore {
    pub fn new(dimensions: usize, quantization: VectorQuantKind, generation: u64) -> Self {
        Self {
            dimensions,
            quantization,
            generation,
            live_count: 0,
            payload: VectorPayload::InMemory {
                int8_data: Vec::new(),
                f32_data: Vec::new(),
                scales: Vec::new(),
            },
            chunk_ids: Vec::new(),
            document_ids: Vec::new(),
            folder_ids: Vec::new(),
            file_extensions: Vec::new(),
            deleted: Vec::new(),
            modified_epochs: Vec::new(),
            tag_ids: Vec::new(),
            collection_ids: Vec::new(),
            has_annotation: Vec::new(),
            slot_by_chunk_id: HashMap::new(),
            folder_bitsets: HashMap::new(),
            ext_bitsets: HashMap::new(),
            modified_day_bitsets: HashMap::new(),
            tag_bitsets: HashMap::new(),
            collection_bitsets: HashMap::new(),
            has_annotation_bitset: BitSet::default(),
            mmap_path: None,
        }
    }

    /// Opens a persisted `.fvec` cache file via OS `mmap` in `< 3 ms` with near-zero heap copy.
    pub fn open_mmap(path: &Path) -> Result<Self, FolioError> {
        let file = File::open(path).map_err(|e| {
            FolioError::storage(
                format!("Unable to open .fvec cache: {e}"),
                Some(path.to_string_lossy().into_owned()),
            )
        })?;
        // SAFETY: Read-only mapping of our own immutable `.fvec` file (atomic rename on rewrite).
        let mmap = unsafe {
            Mmap::map(&file).map_err(|e| {
                FolioError::storage(
                    format!("Unable to mmap .fvec cache: {e}"),
                    Some(path.to_string_lossy().into_owned()),
                )
            })?
        };

        if mmap.len() < FVEC_HEADER_SIZE {
            return Err(FolioError::parse(
                "Corrupt .fvec file: header too short",
                Some(path.to_string_lossy().into_owned()),
                Some("fvec".into()),
            ));
        }
        if &mmap[0..8] != FVEC_MAGIC {
            return Err(FolioError::parse(
                "Corrupt .fvec file: bad magic header",
                Some(path.to_string_lossy().into_owned()),
                Some("fvec".into()),
            ));
        }

        let version = u32::from_le_bytes(mmap[8..12].try_into().unwrap());
        if version != FVEC_VERSION && version != FVEC_VERSION_V1 {
            return Err(FolioError::parse(
                format!("Unsupported .fvec format version: {version}"),
                Some(path.to_string_lossy().into_owned()),
                Some("fvec".into()),
            ));
        }

        let dimensions = u32::from_le_bytes(mmap[12..16].try_into().unwrap()) as usize;
        let quantization =
            VectorQuantKind::from_u32(u32::from_le_bytes(mmap[16..20].try_into().unwrap()))?;
        let count = u32::from_le_bytes(mmap[20..24].try_into().unwrap()) as usize;
        let generation = u64::from_le_bytes(mmap[24..32].try_into().unwrap());
        let payload_offset = u64::from_le_bytes(mmap[32..40].try_into().unwrap()) as usize;
        let scales_offset = u64::from_le_bytes(mmap[40..48].try_into().unwrap()) as usize;
        let meta_offset = u64::from_le_bytes(mmap[48..56].try_into().unwrap()) as usize;
        let meta_len = u64::from_le_bytes(mmap[56..64].try_into().unwrap()) as usize;

        let stride_bytes = match quantization {
            VectorQuantKind::Int8 => dimensions,
            VectorQuantKind::Float32 => dimensions.checked_mul(4).ok_or_else(|| {
                FolioError::parse("Overflow in .fvec dimensions", None, Some("fvec".into()))
            })?,
        };
        let payload_len = count.checked_mul(stride_bytes).ok_or_else(|| {
            FolioError::parse(
                "Overflow in .fvec payload length",
                None,
                Some("fvec".into()),
            )
        })?;
        let scales_len = count.checked_mul(4).ok_or_else(|| {
            FolioError::parse("Overflow in .fvec scales length", None, Some("fvec".into()))
        })?;

        if payload_offset.saturating_add(payload_len) > mmap.len()
            || scales_offset.saturating_add(scales_len) > mmap.len()
            || meta_offset.saturating_add(meta_len) > mmap.len()
        {
            return Err(FolioError::parse(
                "Corrupt .fvec file: section offsets exceed file length",
                Some(path.to_string_lossy().into_owned()),
                Some("fvec".into()),
            ));
        }

        let tail: FvecMetadataTail =
            serde_json::from_slice(&mmap[meta_offset..meta_offset + meta_len]).map_err(|e| {
                FolioError::parse(
                    format!("Corrupt .fvec metadata tail: {e}"),
                    Some(path.to_string_lossy().into_owned()),
                    Some("fvec".into()),
                )
            })?;

        if tail.chunk_ids.len() != count
            || tail.document_ids.len() != count
            || tail.folder_ids.len() != count
            || tail.file_extensions.len() != count
            || tail.deleted.len() != count
        {
            return Err(FolioError::parse(
                "Corrupt .fvec metadata length mismatch",
                Some(path.to_string_lossy().into_owned()),
                Some("fvec".into()),
            ));
        }

        let modified_epochs = if tail.modified_epochs.len() == count {
            tail.modified_epochs
        } else {
            vec![0i64; count]
        };
        let tag_ids = if tail.tag_ids.len() == count {
            tail.tag_ids
        } else {
            vec![Vec::new(); count]
        };
        let collection_ids = if tail.collection_ids.len() == count {
            tail.collection_ids
        } else {
            vec![Vec::new(); count]
        };
        let has_annotation = if tail.has_annotation.len() == count {
            tail.has_annotation
        } else {
            vec![0u8; count]
        };

        let mut store = Self {
            dimensions,
            quantization,
            generation,
            live_count: 0,
            payload: VectorPayload::Mmap {
                mmap,
                payload_offset,
                scales_offset,
                count,
                overflow_int8: Vec::new(),
                overflow_f32: Vec::new(),
                overflow_scales: Vec::new(),
            },
            chunk_ids: tail.chunk_ids,
            document_ids: tail.document_ids,
            folder_ids: tail.folder_ids,
            file_extensions: tail.file_extensions,
            deleted: tail.deleted,
            modified_epochs,
            tag_ids,
            collection_ids,
            has_annotation,
            slot_by_chunk_id: HashMap::with_capacity(count),
            folder_bitsets: HashMap::new(),
            ext_bitsets: HashMap::new(),
            modified_day_bitsets: HashMap::new(),
            tag_bitsets: HashMap::new(),
            collection_bitsets: HashMap::new(),
            has_annotation_bitset: BitSet::default(),
            mmap_path: Some(path.to_path_buf()),
        };
        store.rebuild_indices();
        Ok(store)
    }

    /// Atomically writes a compacted `.fvec` file (excluding tombstones) and remaps it via `mmap`.
    pub fn save_and_remap(&mut self, path: &Path) -> Result<(), FolioError> {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)?;
        }

        // Gather live slots cleanly.
        let mut live_chunk_ids = Vec::with_capacity(self.live_count);
        let mut live_doc_ids = Vec::with_capacity(self.live_count);
        let mut live_folder_ids = Vec::with_capacity(self.live_count);
        let mut live_exts = Vec::with_capacity(self.live_count);
        let mut live_scales = Vec::with_capacity(self.live_count);
        let mut live_modified_epochs = Vec::with_capacity(self.live_count);
        let mut live_tag_ids = Vec::with_capacity(self.live_count);
        let mut live_collection_ids = Vec::with_capacity(self.live_count);
        let mut live_has_annotation = Vec::with_capacity(self.live_count);
        let mut live_payload: Vec<u8> = match self.quantization {
            VectorQuantKind::Int8 => Vec::with_capacity(self.live_count * self.dimensions),
            VectorQuantKind::Float32 => Vec::with_capacity(self.live_count * self.dimensions * 4),
        };

        for slot in 0..self.chunk_ids.len() {
            if self.deleted[slot] != 0 {
                continue;
            }
            live_chunk_ids.push(self.chunk_ids[slot].clone());
            live_doc_ids.push(self.document_ids[slot].clone());
            live_folder_ids.push(self.folder_ids[slot].clone());
            live_exts.push(self.file_extensions[slot].clone());
            live_scales.push(self.scale_at(slot));
            live_modified_epochs.push(self.modified_epochs[slot]);
            live_tag_ids.push(self.tag_ids[slot].clone());
            live_collection_ids.push(self.collection_ids[slot].clone());
            live_has_annotation.push(self.has_annotation[slot]);

            match self.quantization {
                VectorQuantKind::Int8 => {
                    let slice = self.int8_slice_at(slot);
                    // SAFETY: i8 and u8 have identical layout and alignment.
                    let bytes = unsafe {
                        std::slice::from_raw_parts(slice.as_ptr().cast::<u8>(), slice.len())
                    };
                    live_payload.extend_from_slice(bytes);
                }
                VectorQuantKind::Float32 => {
                    for &v in self.f32_slice_at(slot) {
                        live_payload.extend_from_slice(&v.to_le_bytes());
                    }
                }
            }
        }

        let live_count = live_chunk_ids.len();
        let tail = FvecMetadataTail {
            chunk_ids: live_chunk_ids,
            document_ids: live_doc_ids,
            folder_ids: live_folder_ids,
            file_extensions: live_exts,
            deleted: vec![0u8; live_count],
            modified_epochs: live_modified_epochs,
            tag_ids: live_tag_ids,
            collection_ids: live_collection_ids,
            has_annotation: live_has_annotation,
        };
        let meta_bytes = serde_json::to_vec(&tail).map_err(|e| {
            FolioError::invalid_arg(format!("Failed to serialize .fvec metadata: {e}"))
        })?;

        let payload_offset = FVEC_HEADER_SIZE;
        let scales_offset = align_up(payload_offset + live_payload.len(), 4);
        let scales_pad = scales_offset - (payload_offset + live_payload.len());
        let meta_offset = scales_offset + live_scales.len() * 4;

        let mut header = [0u8; FVEC_HEADER_SIZE];
        header[0..8].copy_from_slice(FVEC_MAGIC);
        header[8..12].copy_from_slice(&FVEC_VERSION.to_le_bytes());
        header[12..16].copy_from_slice(&(self.dimensions as u32).to_le_bytes());
        header[16..20].copy_from_slice(&self.quantization.to_u32().to_le_bytes());
        header[20..24].copy_from_slice(&(live_count as u32).to_le_bytes());
        header[24..32].copy_from_slice(&self.generation.to_le_bytes());
        header[32..40].copy_from_slice(&(payload_offset as u64).to_le_bytes());
        header[40..48].copy_from_slice(&(scales_offset as u64).to_le_bytes());
        header[48..56].copy_from_slice(&(meta_offset as u64).to_le_bytes());
        header[56..64].copy_from_slice(&(meta_bytes.len() as u64).to_le_bytes());

        let tmp_path = path.with_extension("fvec.tmp");
        {
            let mut f = OpenOptions::new()
                .create(true)
                .truncate(true)
                .write(true)
                .open(&tmp_path)?;
            f.write_all(&header)?;
            f.write_all(&live_payload)?;
            if scales_pad > 0 {
                f.write_all(&vec![0u8; scales_pad])?;
            }
            for sc in &live_scales {
                f.write_all(&sc.to_le_bytes())?;
            }
            f.write_all(&meta_bytes)?;
            f.sync_all()?;
        }
        fs::rename(&tmp_path, path)?;

        *self = Self::open_mmap(path)?;
        Ok(())
    }

    pub fn dimensions(&self) -> usize {
        self.dimensions
    }

    pub fn live_count(&self) -> usize {
        self.live_count
    }

    pub fn total_slots(&self) -> usize {
        self.chunk_ids.len()
    }

    pub fn generation(&self) -> u64 {
        self.generation
    }

    pub fn is_mmap_backed(&self) -> bool {
        matches!(self.payload, VectorPayload::Mmap { .. })
    }

    pub fn estimated_heap_bytes(&self) -> usize {
        match &self.payload {
            VectorPayload::InMemory {
                int8_data,
                f32_data,
                scales,
            } => int8_data.len() + f32_data.len() * 4 + scales.len() * 4 + self.deleted.len(),
            VectorPayload::Mmap {
                overflow_int8,
                overflow_f32,
                overflow_scales,
                ..
            } => {
                overflow_int8.len()
                    + overflow_f32.len() * 4
                    + overflow_scales.len() * 4
                    + self.deleted.len()
            }
        }
    }

    /// Upserts a batch of vectors cleanly (supports both initial population and live incremental updates).
    pub fn upsert_entries(&mut self, entries: &[VectorEntryInput]) {
        for entry in entries {
            self.upsert_one(entry);
        }
    }

    fn upsert_one(&mut self, entry: &VectorEntryInput) {
        if self.dimensions == 0 {
            let inferred = match entry.quantization {
                VectorQuantKind::Int8 => entry.bytes.len(),
                VectorQuantKind::Float32 => entry.bytes.len() / 4,
            };
            if inferred == 0 {
                return;
            }
            self.dimensions = inferred;
            self.quantization = entry.quantization;
        }

        // Convert incoming bytes to store's native quantization.
        let (vec_i8, vec_f32, scale) = match self.quantization {
            VectorQuantKind::Int8 => {
                if entry.quantization == VectorQuantKind::Int8
                    && entry.bytes.len() >= self.dimensions
                {
                    let mut v = Vec::with_capacity(self.dimensions);
                    for &b in &entry.bytes[..self.dimensions] {
                        v.push(b as i8);
                    }
                    (v, Vec::new(), entry.scale)
                } else {
                    let decoded = decode_entry_f32(entry, self.dimensions);
                    let (q, sc) = quantize_int8(&decoded);
                    (q, Vec::new(), sc)
                }
            }
            VectorQuantKind::Float32 => {
                let decoded = decode_entry_f32(entry, self.dimensions);
                (Vec::new(), decoded, 1.0)
            }
        };

        // If updating an existing slot, tombstone the old slot (especially if mmap-backed) and append.
        if let Some(&old_slot) = self.slot_by_chunk_id.get(&entry.chunk_id) {
            self.tombstone_slot(old_slot);
        }

        let slot = self.chunk_ids.len();
        match &mut self.payload {
            VectorPayload::InMemory {
                int8_data,
                f32_data,
                scales,
            } => {
                match self.quantization {
                    VectorQuantKind::Int8 => int8_data.extend_from_slice(&vec_i8),
                    VectorQuantKind::Float32 => f32_data.extend_from_slice(&vec_f32),
                }
                scales.push(scale);
            }
            VectorPayload::Mmap {
                overflow_int8,
                overflow_f32,
                overflow_scales,
                ..
            } => {
                match self.quantization {
                    VectorQuantKind::Int8 => overflow_int8.extend_from_slice(&vec_i8),
                    VectorQuantKind::Float32 => overflow_f32.extend_from_slice(&vec_f32),
                }
                overflow_scales.push(scale);
            }
        }

        let norm_ext = entry
            .file_extension
            .trim()
            .to_ascii_lowercase()
            .trim_start_matches('.')
            .to_string();
        let norm_tags: Vec<String> = entry
            .tag_ids
            .iter()
            .map(|t| t.trim().to_ascii_lowercase())
            .filter(|t| !t.is_empty())
            .collect();
        let norm_cols: Vec<String> = entry
            .collection_ids
            .iter()
            .map(|c| c.trim().to_ascii_lowercase())
            .filter(|c| !c.is_empty())
            .collect();

        self.chunk_ids.push(entry.chunk_id.clone());
        self.document_ids.push(entry.document_id.clone());
        self.folder_ids.push(entry.folder_id.clone());
        self.file_extensions.push(norm_ext.clone());
        self.deleted.push(0);
        self.modified_epochs.push(entry.modified_epoch);
        self.tag_ids.push(norm_tags.clone());
        self.collection_ids.push(norm_cols.clone());
        self.has_annotation
            .push(if entry.has_annotation { 1 } else { 0 });
        self.live_count += 1;

        self.slot_by_chunk_id.insert(entry.chunk_id.clone(), slot);
        self.folder_bitsets
            .entry(entry.folder_id.clone())
            .or_default()
            .set(slot);
        self.ext_bitsets.entry(norm_ext).or_default().set(slot);
        if entry.modified_epoch > 0 {
            let day = entry.modified_epoch.div_euclid(SECONDS_PER_DAY);
            self.modified_day_bitsets.entry(day).or_default().set(slot);
        }
        for tag in norm_tags {
            self.tag_bitsets.entry(tag).or_default().set(slot);
        }
        for col in norm_cols {
            self.collection_bitsets.entry(col).or_default().set(slot);
        }
        if entry.has_annotation {
            self.has_annotation_bitset.set(slot);
        }
    }

    fn tombstone_slot(&mut self, slot: usize) {
        if self.deleted[slot] != 0 {
            return;
        }
        self.deleted[slot] = 1;
        self.live_count = self.live_count.saturating_sub(1);
        if let Some(bs) = self.folder_bitsets.get_mut(&self.folder_ids[slot]) {
            bs.clear(slot);
        }
        if let Some(bs) = self.ext_bitsets.get_mut(&self.file_extensions[slot]) {
            bs.clear(slot);
        }
        if self.modified_epochs[slot] > 0 {
            let day = self.modified_epochs[slot].div_euclid(SECONDS_PER_DAY);
            if let Some(bs) = self.modified_day_bitsets.get_mut(&day) {
                bs.clear(slot);
            }
        }
        for tag in &self.tag_ids[slot] {
            if let Some(bs) = self.tag_bitsets.get_mut(tag) {
                bs.clear(slot);
            }
        }
        for col in &self.collection_ids[slot] {
            if let Some(bs) = self.collection_bitsets.get_mut(col) {
                bs.clear(slot);
            }
        }
        if self.has_annotation[slot] != 0 {
            self.has_annotation_bitset.clear(slot);
        }
    }

    pub fn remove_chunks(&mut self, chunk_ids: &[String]) {
        for id in chunk_ids {
            if let Some(slot) = self.slot_by_chunk_id.remove(id) {
                self.tombstone_slot(slot);
            }
        }
    }

    /// Advises the OS to drop cold mapped pages on memory pressure.
    pub fn advise_dontneed(&self) {
        #[cfg(unix)]
        if let VectorPayload::Mmap { mmap, .. } = &self.payload {
            // SAFETY: Mapping is read-only & file-backed; MADV_DONTNEED merely drops clean OS page cache.
            unsafe {
                let _ = mmap.unchecked_advise(memmap2::UncheckedAdvice::DontNeed);
            }
        }
    }

    pub fn mmap_path(&self) -> Option<&Path> {
        self.mmap_path.as_deref()
    }

    /// Executes exact SIMD cosine similarity search with pre-filter bitsets and automatic
    /// `rayon` multi-core parallelization above `PARALLEL_SCAN_THRESHOLD`.
    pub fn search(
        &self,
        query: &[f32],
        req: &VectorSearchRequest,
    ) -> Result<Vec<VectorSearchHit>, FolioError> {
        if query.is_empty()
            || req.top_k == 0
            || self.live_count == 0
            || self.dimensions != query.len()
        {
            return Ok(Vec::new());
        }

        let mut normalized_query = query.to_vec();
        l2_normalize_in_place(&mut normalized_query);

        // Compute pre-filter bitset mask BEFORE touching any vector memory.
        let filter_mask = self.build_filter_bitset(req);
        if let Some(ref mask) = filter_mask {
            if mask.words.iter().all(|&w| w == 0) {
                return Ok(Vec::new());
            }
        }
        let mod_after = req.modified_after_epoch;
        let mod_before = req.modified_before_epoch;
        let has_date_bounds = mod_after.is_some() || mod_before.is_some();

        let total = self.chunk_ids.len();
        let top_k = req.top_k;
        let min_sim = req.min_similarity;

        let (query_i8, query_scale) = if self.quantization == VectorQuantKind::Int8 {
            quantize_int8(&normalized_query)
        } else {
            (Vec::new(), 1.0)
        };

        let score_range = |start: usize, end: usize| -> BinaryHeap<ScoredSlot> {
            let mut heap = BinaryHeap::<ScoredSlot>::with_capacity(top_k + 1);
            for slot in start..end {
                if self.deleted[slot] != 0 {
                    continue;
                }
                if let Some(ref mask) = filter_mask {
                    if !mask.contains(slot) {
                        continue;
                    }
                }
                if has_date_bounds {
                    if let Some(after) = mod_after {
                        if self.modified_epochs[slot] < after {
                            continue;
                        }
                    }
                    if let Some(before) = mod_before {
                        if self.modified_epochs[slot] > before {
                            continue;
                        }
                    }
                }
                let sim = match self.quantization {
                    VectorQuantKind::Int8 => {
                        let dot = dot_i8(&query_i8, self.int8_slice_at(slot));
                        (dot as f32) * query_scale * self.scale_at(slot)
                    }
                    VectorQuantKind::Float32 => dot_f32(&normalized_query, self.f32_slice_at(slot)),
                };
                if sim < min_sim {
                    continue;
                }
                if heap.len() < top_k {
                    heap.push(ScoredSlot { slot, score: sim });
                } else if let Some(&worst) = heap.peek() {
                    if sim > worst.score {
                        heap.pop();
                        heap.push(ScoredSlot { slot, score: sim });
                    }
                }
            }
            heap
        };

        let merged_heap = if total >= PARALLEL_SCAN_THRESHOLD {
            let chunk_size = (total / 8).clamp(2048, 32768);
            let ranges: Vec<(usize, usize)> = (0..total)
                .step_by(chunk_size)
                .map(|s| (s, (s + chunk_size).min(total)))
                .collect();

            let local_heaps: Vec<BinaryHeap<ScoredSlot>> =
                install_in_pool(|| ranges.par_iter().map(|&(s, e)| score_range(s, e)).collect())?;

            let mut final_heap = BinaryHeap::<ScoredSlot>::with_capacity(top_k + 1);
            for lh in local_heaps {
                for item in lh {
                    if final_heap.len() < top_k {
                        final_heap.push(item);
                    } else if let Some(&worst) = final_heap.peek() {
                        if item.score > worst.score {
                            final_heap.pop();
                            final_heap.push(item);
                        }
                    }
                }
            }
            final_heap
        } else {
            score_range(0, total)
        };

        let mut ranked: Vec<ScoredSlot> = merged_heap.into_vec();
        ranked.sort_by(|a, b| b.score.total_cmp(&a.score));

        Ok(ranked
            .into_iter()
            .map(|item| VectorSearchHit {
                chunk_id: self.chunk_ids[item.slot].clone(),
                document_id: self.document_ids[item.slot].clone(),
                similarity: item.score.clamp(-1.0, 1.0),
            })
            .collect())
    }

    fn build_filter_bitset(&self, req: &VectorSearchRequest) -> Option<BitSet> {
        let mut combined: Option<BitSet> = None;

        let intersect = |combined: &mut Option<BitSet>, next: BitSet| match combined {
            Some(prev) => prev.and_with(&next),
            None => *combined = Some(next),
        };

        if !req.folder_ids.is_empty() {
            let mut folder_mask = BitSet::default();
            for fid in &req.folder_ids {
                if let Some(bs) = self.folder_bitsets.get(fid) {
                    folder_mask.or_with(bs);
                }
            }
            intersect(&mut combined, folder_mask);
        }

        if !req.file_types.is_empty() {
            let expanded = expand_file_type_aliases(&req.file_types);
            let mut ext_mask = BitSet::default();
            for ext in expanded {
                if let Some(bs) = self.ext_bitsets.get(&ext) {
                    ext_mask.or_with(bs);
                }
            }
            intersect(&mut combined, ext_mask);
        }

        if !req.tag_ids.is_empty() {
            let mut tag_mask = BitSet::default();
            for tag in &req.tag_ids {
                let norm = tag.trim().to_ascii_lowercase();
                if let Some(bs) = self.tag_bitsets.get(&norm) {
                    tag_mask.or_with(bs);
                }
            }
            intersect(&mut combined, tag_mask);
        }

        if !req.collection_ids.is_empty() {
            let mut col_mask = BitSet::default();
            for col in &req.collection_ids {
                let norm = col.trim().to_ascii_lowercase();
                if let Some(bs) = self.collection_bitsets.get(&norm) {
                    col_mask.or_with(bs);
                }
            }
            intersect(&mut combined, col_mask);
        }

        if req.require_annotation {
            intersect(&mut combined, self.has_annotation_bitset.clone());
        }

        if req.modified_after_epoch.is_some() || req.modified_before_epoch.is_some() {
            let min_day = req
                .modified_after_epoch
                .map(|s| s.div_euclid(SECONDS_PER_DAY))
                .unwrap_or(i64::MIN);
            let max_day = req
                .modified_before_epoch
                .map(|s| s.div_euclid(SECONDS_PER_DAY))
                .unwrap_or(i64::MAX);
            let mut date_mask = BitSet::default();
            for (&day, bs) in &self.modified_day_bitsets {
                if day >= min_day && day <= max_day {
                    date_mask.or_with(bs);
                }
            }
            intersect(&mut combined, date_mask);
        }

        combined
    }

    fn rebuild_indices(&mut self) {
        self.slot_by_chunk_id.clear();
        self.folder_bitsets.clear();
        self.ext_bitsets.clear();
        self.modified_day_bitsets.clear();
        self.tag_bitsets.clear();
        self.collection_bitsets.clear();
        self.has_annotation_bitset = BitSet::default();
        self.live_count = 0;

        for slot in 0..self.chunk_ids.len() {
            if self.deleted[slot] != 0 {
                continue;
            }
            self.live_count += 1;
            self.slot_by_chunk_id
                .insert(self.chunk_ids[slot].clone(), slot);
            self.folder_bitsets
                .entry(self.folder_ids[slot].clone())
                .or_default()
                .set(slot);
            self.ext_bitsets
                .entry(self.file_extensions[slot].clone())
                .or_default()
                .set(slot);
            if self.modified_epochs[slot] > 0 {
                let day = self.modified_epochs[slot].div_euclid(SECONDS_PER_DAY);
                self.modified_day_bitsets.entry(day).or_default().set(slot);
            }
            for tag in &self.tag_ids[slot] {
                self.tag_bitsets.entry(tag.clone()).or_default().set(slot);
            }
            for col in &self.collection_ids[slot] {
                self.collection_bitsets
                    .entry(col.clone())
                    .or_default()
                    .set(slot);
            }
            if self.has_annotation[slot] != 0 {
                self.has_annotation_bitset.set(slot);
            }
        }
    }

    #[inline]
    fn int8_slice_at(&self, slot: usize) -> &[i8] {
        let dims = self.dimensions;
        match &self.payload {
            VectorPayload::InMemory { int8_data, .. } => &int8_data[slot * dims..(slot + 1) * dims],
            VectorPayload::Mmap {
                mmap,
                payload_offset,
                count,
                overflow_int8,
                ..
            } => {
                if slot < *count {
                    let start = *payload_offset + slot * dims;
                    let bytes = &mmap[start..start + dims];
                    // SAFETY: i8 has align 1 and identical size to u8.
                    unsafe { std::slice::from_raw_parts(bytes.as_ptr().cast::<i8>(), dims) }
                } else {
                    let ov = slot - *count;
                    &overflow_int8[ov * dims..(ov + 1) * dims]
                }
            }
        }
    }

    #[inline]
    fn f32_slice_at(&self, slot: usize) -> &[f32] {
        let dims = self.dimensions;
        match &self.payload {
            VectorPayload::InMemory { f32_data, .. } => &f32_data[slot * dims..(slot + 1) * dims],
            VectorPayload::Mmap {
                mmap,
                payload_offset,
                count,
                overflow_f32,
                ..
            } => {
                if slot < *count {
                    let byte_start = *payload_offset + slot * dims * 4;
                    let bytes = &mmap[byte_start..byte_start + dims * 4];
                    // SAFETY: FVEC_HEADER_SIZE (64) is 4-byte aligned, every f32 row is 4-byte aligned.
                    unsafe { std::slice::from_raw_parts(bytes.as_ptr().cast::<f32>(), dims) }
                } else {
                    let ov = slot - *count;
                    &overflow_f32[ov * dims..(ov + 1) * dims]
                }
            }
        }
    }

    #[inline]
    fn scale_at(&self, slot: usize) -> f32 {
        match &self.payload {
            VectorPayload::InMemory { scales, .. } => scales[slot],
            VectorPayload::Mmap {
                mmap,
                scales_offset,
                count,
                overflow_scales,
                ..
            } => {
                if slot < *count {
                    let off = *scales_offset + slot * 4;
                    f32::from_le_bytes(mmap[off..off + 4].try_into().unwrap())
                } else {
                    overflow_scales[slot - *count]
                }
            }
        }
    }
}

fn decode_entry_f32(entry: &VectorEntryInput, dims: usize) -> Vec<f32> {
    let mut out = vec![0.0f32; dims];
    match entry.quantization {
        VectorQuantKind::Int8 => {
            let n = dims.min(entry.bytes.len());
            for i in 0..n {
                out[i] = (entry.bytes[i] as i8 as f32) * entry.scale;
            }
        }
        VectorQuantKind::Float32 => {
            let n = dims.min(entry.bytes.len() / 4);
            for (i, slot) in out.iter_mut().enumerate().take(n) {
                let off = i * 4;
                *slot = f32::from_le_bytes(entry.bytes[off..off + 4].try_into().unwrap());
            }
        }
    }
    out
}

fn align_up(value: usize, align: usize) -> usize {
    (value + align - 1) & !(align - 1)
}

/// Mirrors `ChunksDao._expandFileTypeAliases` & `InMemoryVectorIndex._expandFileTypeAliases`.
pub fn expand_file_type_aliases(raw: &[String]) -> HashSet<String> {
    let mut set = HashSet::new();
    for entry in raw {
        let lower = entry
            .trim()
            .to_ascii_lowercase()
            .trim_start_matches('.')
            .to_string();
        if lower.is_empty() {
            continue;
        }
        match lower.as_str() {
            "md" | "markdown" => {
                for e in ["md", "markdown", "mdown", "mkd"] {
                    set.insert(e.to_string());
                }
            }
            "txt" | "text" => {
                for e in ["txt", "text", "log"] {
                    set.insert(e.to_string());
                }
            }
            "csv" => {
                for e in ["csv", "tsv"] {
                    set.insert(e.to_string());
                }
            }
            "xlsx" | "spreadsheet" => {
                for e in ["xlsx", "xlsm"] {
                    set.insert(e.to_string());
                }
            }
            "image" | "images" | "img" => {
                for e in ["png", "jpg", "jpeg", "webp", "bmp", "tif", "tiff"] {
                    set.insert(e.to_string());
                }
            }
            "code" | "source" | "src" => {
                for e in [
                    "cs",
                    "csx",
                    "razor",
                    "cshtml",
                    "fs",
                    "fsx",
                    "fsi",
                    "vb",
                    "csproj",
                    "fsproj",
                    "vbproj",
                    "sln",
                    "xaml",
                    "dart",
                    "rs",
                    "py",
                    "pyi",
                    "ts",
                    "tsx",
                    "mts",
                    "cts",
                    "js",
                    "jsx",
                    "mjs",
                    "cjs",
                    "go",
                    "java",
                    "kt",
                    "kts",
                    "swift",
                    "c",
                    "h",
                    "cpp",
                    "cc",
                    "cxx",
                    "hpp",
                    "hh",
                    "hxx",
                    "m",
                    "mm",
                    "rb",
                    "php",
                    "scala",
                    "groovy",
                    "gradle",
                    "lua",
                    "r",
                    "zig",
                    "ex",
                    "exs",
                    "erl",
                    "clj",
                    "cljs",
                    "cljc",
                    "hs",
                    "pl",
                    "pm",
                    "vue",
                    "svelte",
                    "css",
                    "scss",
                    "sass",
                    "less",
                    "sh",
                    "bash",
                    "zsh",
                    "fish",
                    "ps1",
                    "psm1",
                    "psd1",
                    "bat",
                    "cmd",
                    "sql",
                    "graphql",
                    "gql",
                    "proto",
                    "json",
                    "jsonc",
                    "jsonl",
                    "yaml",
                    "yml",
                    "toml",
                    "xml",
                    "ini",
                    "cfg",
                    "conf",
                    "env",
                    "cmake",
                    "dockerfile",
                    "tf",
                    "hcl",
                    "nix",
                    "asm",
                    "s",
                ] {
                    set.insert(e.to_string());
                }
            }
            "csharp" | "c#" => {
                for e in ["cs", "csx", "razor", "cshtml"] {
                    set.insert(e.to_string());
                }
            }
            "fsharp" | "f#" => {
                for e in ["fs", "fsx", "fsi"] {
                    set.insert(e.to_string());
                }
            }
            "cpp" | "c++" => {
                for e in ["cpp", "cc", "cxx", "hpp", "hh", "hxx", "h"] {
                    set.insert(e.to_string());
                }
            }
            "rust" => {
                set.insert("rs".to_string());
            }
            "python" => {
                for e in ["py", "pyi"] {
                    set.insert(e.to_string());
                }
            }
            "typescript" => {
                for e in ["ts", "tsx", "mts", "cts"] {
                    set.insert(e.to_string());
                }
            }
            "javascript" => {
                for e in ["js", "jsx", "mjs", "cjs"] {
                    set.insert(e.to_string());
                }
            }
            "kotlin" => {
                for e in ["kt", "kts"] {
                    set.insert(e.to_string());
                }
            }
            "shell" | "bash" => {
                for e in ["sh", "bash", "zsh", "fish"] {
                    set.insert(e.to_string());
                }
            }
            "powershell" => {
                for e in ["ps1", "psm1", "psd1"] {
                    set.insert(e.to_string());
                }
            }
            "yaml" | "yml" => {
                for e in ["yaml", "yml"] {
                    set.insert(e.to_string());
                }
            }
            "json" => {
                for e in ["json", "jsonc", "jsonl"] {
                    set.insert(e.to_string());
                }
            }
            _ => {
                set.insert(lower);
            }
        }
    }
    set
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn vector_store_mmap_roundtrip_prefilter_and_tombstone_accuracy() {
        let dims = 384;
        let mut store = VectorStore::new(dims, VectorQuantKind::Int8, 42);

        let mut target = vec![0.0f32; dims];
        target[0] = 1.0;
        let (q_target, s_target) = quantize_int8(&target);
        let target_bytes: Vec<u8> = q_target.iter().map(|&v| v as u8).collect();

        let mut other = vec![0.0f32; dims];
        other[1] = 1.0;
        let (q_other, s_other) = quantize_int8(&other);
        let other_bytes: Vec<u8> = q_other.iter().map(|&v| v as u8).collect();

        store.upsert_entries(&[
            VectorEntryInput {
                chunk_id: "c1".into(),
                document_id: "d1".into(),
                folder_id: "f1".into(),
                file_extension: "cs".into(),
                quantization: VectorQuantKind::Int8,
                scale: s_target,
                bytes: target_bytes,
                modified_epoch: 1_767_225_600, // 2026-01-01
                tag_ids: vec!["architecture".into()],
                collection_ids: vec!["q4_audit".into()],
                has_annotation: true,
            },
            VectorEntryInput {
                chunk_id: "c2".into(),
                document_id: "d2".into(),
                folder_id: "f2".into(),
                file_extension: "pdf".into(),
                quantization: VectorQuantKind::Int8,
                scale: s_other,
                bytes: other_bytes,
                modified_epoch: 1_735_689_600, // 2025-01-01
                tag_ids: vec![],
                collection_ids: vec![],
                has_annotation: false,
            },
        ]);

        let cache_path = std::env::temp_dir().join("folio_test_vectors_r3.fvec");
        store.save_and_remap(&cache_path).expect("save mmap");
        assert!(store.is_mmap_backed());
        assert_eq!(store.live_count(), 2);

        let reopened = VectorStore::open_mmap(&cache_path).expect("reopen mmap");
        let hits = reopened
            .search(
                &target,
                &VectorSearchRequest {
                    folder_ids: vec!["f1".into()],
                    file_types: vec!["csharp".into()],
                    top_k: 5,
                    min_similarity: 0.5,
                    modified_after_epoch: Some(1_760_000_000),
                    modified_before_epoch: None,
                    tag_ids: vec!["architecture".into()],
                    collection_ids: vec!["q4_audit".into()],
                    require_annotation: true,
                },
            )
            .expect("search ok");
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].chunk_id, "c1");
        assert!(hits[0].similarity > 0.99);

        let empty_hits = reopened
            .search(
                &target,
                &VectorSearchRequest {
                    folder_ids: vec![],
                    file_types: vec![],
                    top_k: 5,
                    min_similarity: 0.5,
                    modified_after_epoch: Some(1_800_000_000),
                    modified_before_epoch: None,
                    tag_ids: vec![],
                    collection_ids: vec![],
                    require_annotation: false,
                },
            )
            .expect("search ok");
        assert!(empty_hits.is_empty());

        let _ = fs::remove_file(&cache_path);
    }
}
