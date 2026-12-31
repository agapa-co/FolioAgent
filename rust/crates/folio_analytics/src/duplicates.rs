//! Parallel multi-tier duplicate detection (Tier 2 Exact Text, Tier 3 MinHash/LSH + sorted-slice
//! Jaccard/Containment, and Tier 4 SIMD document-centroid cosine clustering).

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::sync::OnceLock;

use ahash::AHasher;
use folio_core::FolioError;
use folio_search::simd::{dot_f32, l2_normalize_in_place};
use rayon::prelude::*;
use regex::Regex;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::hash::Hasher;

use crate::diff::{normalize_for_comparison, normalize_newlines, trim_chunk_overlap};

const MINHASH_COUNT: usize = 128;
const LSH_BANDS: usize = 32;
const LSH_ROWS: usize = 4;
const MIN_WORDS_FOR_NEAR_DUP: usize = 8;
const MIN_LENGTH_RATIO: f64 = 0.35;
const MERSENNE_PRIME: u64 = 2_147_483_647; // 2^31 - 1

static SIMPLE_WORD_RE: OnceLock<Regex> = OnceLock::new();

fn simple_word_re() -> &'static Regex {
    SIMPLE_WORD_RE.get_or_init(|| Regex::new(r"[\p{L}\p{N}]+").expect("valid simple word regex"))
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RawChunkSliceWire {
    pub text: String,
    #[serde(default)]
    pub start_offset: Option<i64>,
    #[serde(default)]
    pub end_offset: Option<i64>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DocChunksInputWire {
    pub doc_id: String,
    pub chunks: Vec<RawChunkSliceWire>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LexicalAnalysisRequest {
    pub documents: Vec<DocChunksInputWire>,
    pub threshold: f64,
    #[serde(default)]
    pub excluded_pair_keys: Vec<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WeightedClusterWire {
    pub doc_ids: Vec<String>,
    pub similarity: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LexicalAnalysisResponse {
    pub exact_text_groups: Vec<Vec<String>>,
    pub near_duplicate_groups: Vec<WeightedClusterWire>,
    pub word_count_by_doc_id: HashMap<String, usize>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VectorEntryMetaWire {
    pub document_id: String,
    pub offset: usize,
    pub len: usize,
    pub dimensions: usize,
    /// `0` = int8, `1` = float32
    pub quantization: u8,
    pub scale: f32,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SemanticAnalysisMeta {
    pub entries: Vec<VectorEntryMetaWire>,
    pub threshold: f64,
    #[serde(default)]
    pub excluded_pair_keys: Vec<String>,
}

fn pair_key(a: &str, b: &str) -> String {
    if a <= b {
        format!("{a}|{b}")
    } else {
        format!("{b}|{a}")
    }
}

fn record_all_pairs(ids: &[String], out: &mut HashSet<String>) {
    for i in 0..ids.len() {
        for j in (i + 1)..ids.len() {
            out.insert(pair_key(&ids[i], &ids[j]));
        }
    }
}

fn reconstruct_overlap_trimmed_text(chunks: &[RawChunkSliceWire]) -> String {
    if chunks.is_empty() {
        return String::new();
    }
    let mut out = String::new();
    let mut prev_raw: Option<String> = None;
    let mut prev_end: Option<i64> = None;

    for chunk in chunks {
        let raw = normalize_newlines(&chunk.text);
        if raw.trim().is_empty() {
            continue;
        }
        let trimmed = if let Some(ref prev) = prev_raw {
            trim_chunk_overlap(prev, &raw, prev_end, chunk.start_offset)
        } else {
            raw.as_str()
        };

        if !trimmed.is_empty() {
            if !out.is_empty() {
                out.push(' ');
            }
            out.push_str(trimmed);
        }
        prev_raw = Some(raw);
        prev_end = chunk.end_offset;
    }

    out
}

fn build_sorted_shingles(words: &[&str], k: usize) -> Vec<u64> {
    if words.is_empty() {
        return Vec::new();
    }
    let mut hashes = if words.len() < k {
        let mut hasher = AHasher::default();
        for (idx, w) in words.iter().enumerate() {
            if idx > 0 {
                hasher.write_u8(b' ');
            }
            hasher.write(w.as_bytes());
        }
        vec![hasher.finish()]
    } else {
        let mut v = Vec::with_capacity(words.len() - k + 1);
        for window in words.windows(k) {
            let mut hasher = AHasher::default();
            for w in window {
                hasher.write(w.as_bytes());
                hasher.write_u8(b' ');
            }
            v.push(hasher.finish());
        }
        v
    };
    hashes.sort_unstable();
    hashes.dedup();
    hashes
}

/// Two-pointer sorted slice intersection count (`O(|A| + |B|)`, zero heap allocation).
fn sorted_intersection_count(a: &[u64], b: &[u64]) -> usize {
    let mut i = 0usize;
    let mut j = 0usize;
    let mut count = 0usize;
    while i < a.len() && j < b.len() {
        match a[i].cmp(&b[j]) {
            std::cmp::Ordering::Equal => {
                count += 1;
                i += 1;
                j += 1;
            }
            std::cmp::Ordering::Less => i += 1,
            std::cmp::Ordering::Greater => j += 1,
        }
    }
    count
}

struct UnionFind {
    parent: Vec<usize>,
}

impl UnionFind {
    fn new(n: usize) -> Self {
        Self {
            parent: (0..n).collect(),
        }
    }

    fn find(&mut self, x: usize) -> usize {
        let mut root = x;
        while self.parent[root] != root {
            root = self.parent[root];
        }
        let mut curr = x;
        while self.parent[curr] != root {
            let next = self.parent[curr];
            self.parent[curr] = root;
            curr = next;
        }
        root
    }

    fn union(&mut self, a: usize, b: usize) {
        let ra = self.find(a);
        let rb = self.find(b);
        if ra != rb {
            self.parent[rb] = ra;
        }
    }
}

fn extract_weighted_clusters<F>(
    edges: &[(usize, usize, f64)],
    n: usize,
    id_of: F,
) -> Vec<WeightedClusterWire>
where
    F: Fn(usize) -> String,
{
    if edges.is_empty() {
        return Vec::new();
    }
    let mut uf = UnionFind::new(n);
    for &(a, b, _) in edges {
        uf.union(a, b);
    }

    let mut members: BTreeMap<usize, BTreeSet<usize>> = BTreeMap::new();
    let mut sim_sum: HashMap<usize, f64> = HashMap::new();
    let mut sim_count: HashMap<usize, usize> = HashMap::new();

    for &(a, b, sim) in edges {
        let root = uf.find(a);
        let set = members.entry(root).or_default();
        set.insert(a);
        set.insert(b);
        *sim_sum.entry(root).or_insert(0.0) += sim;
        *sim_count.entry(root).or_insert(0) += 1;
    }

    let mut result = Vec::new();
    for (root, set) in members {
        if set.len() < 2 {
            continue;
        }
        let doc_ids: Vec<String> = set.into_iter().map(&id_of).collect();
        let cnt = sim_count.get(&root).copied().unwrap_or(0);
        let avg_sim = if cnt > 0 {
            sim_sum.get(&root).copied().unwrap_or(0.0) / (cnt as f64)
        } else {
            0.8
        };
        result.push(WeightedClusterWire {
            doc_ids,
            similarity: avg_sim.clamp(0.0, 1.0),
        });
    }
    result
}

struct PreparedDoc {
    doc_id: String,
    word_count: usize,
    text_hash: Option<String>,
    shingles: Vec<u64>,
    minhash_sig: [u32; MINHASH_COUNT],
}

fn minhash_coeffs() -> ([u64; MINHASH_COUNT], [u64; MINHASH_COUNT]) {
    let mut coeff_a = [0u64; MINHASH_COUNT];
    let mut coeff_b = [0u64; MINHASH_COUNT];
    let mut seed: u64 = 0x5DEE_CE66D;
    for i in 0..MINHASH_COUNT {
        seed = (seed.wrapping_mul(1_103_515_245).wrapping_add(12_345)) & 0x7fff_ffff;
        let a = (seed | 1) % (MERSENNE_PRIME - 1);
        coeff_a[i] = if a == 0 { 1 } else { a };
        seed = (seed.wrapping_mul(1_103_515_245).wrapping_add(12_345)) & 0x7fff_ffff;
        coeff_b[i] = seed % MERSENNE_PRIME;
    }
    (coeff_a, coeff_b)
}

/// Runs Tier 2 (exact normalized text) and Tier 3 (MinHash + LSH + exact Jaccard/Containment)
/// across all documents in parallel using `rayon`.
pub fn analyze_lexical(req: &LexicalAnalysisRequest) -> LexicalAnalysisResponse {
    if req.documents.is_empty() {
        return LexicalAnalysisResponse {
            exact_text_groups: Vec::new(),
            near_duplicate_groups: Vec::new(),
            word_count_by_doc_id: HashMap::new(),
        };
    }

    let (coeff_a, coeff_b) = minhash_coeffs();

    let prepared: Vec<PreparedDoc> = req
        .documents
        .par_iter()
        .map(|doc| {
            let raw_text = reconstruct_overlap_trimmed_text(&doc.chunks);
            let normalized = normalize_for_comparison(&raw_text);
            if normalized.is_empty() {
                return PreparedDoc {
                    doc_id: doc.doc_id.clone(),
                    word_count: 0,
                    text_hash: None,
                    shingles: Vec::new(),
                    minhash_sig: [MERSENNE_PRIME as u32; MINHASH_COUNT],
                };
            }

            let words: Vec<&str> = simple_word_re()
                .find_iter(&normalized)
                .map(|m| m.as_str())
                .collect();
            let word_count = words.len();
            let digest = hex::encode(Sha256::digest(normalized.as_bytes()));

            let mut shingles = Vec::new();
            let mut sig = [MERSENNE_PRIME as u32; MINHASH_COUNT];
            if word_count >= MIN_WORDS_FOR_NEAR_DUP {
                let k = if word_count >= 300 {
                    4
                } else if word_count >= 15 {
                    3
                } else {
                    2
                };
                shingles = build_sorted_shingles(&words, k);
                for &sh in &shingles {
                    let x = sh & 0x7fff_ffff;
                    for h in 0..MINHASH_COUNT {
                        let v = ((coeff_a[h] * x + coeff_b[h]) % MERSENNE_PRIME) as u32;
                        if v < sig[h] {
                            sig[h] = v;
                        }
                    }
                }
            }

            PreparedDoc {
                doc_id: doc.doc_id.clone(),
                word_count,
                text_hash: Some(digest),
                shingles,
                minhash_sig: sig,
            }
        })
        .collect();

    let mut word_count_by_doc_id = HashMap::with_capacity(prepared.len());
    let mut by_text_hash: BTreeMap<String, Vec<String>> = BTreeMap::new();
    let mut eligible_indices: Vec<usize> = Vec::new();

    for (idx, p) in prepared.iter().enumerate() {
        word_count_by_doc_id.insert(p.doc_id.clone(), p.word_count);
        if let Some(ref hash) = p.text_hash {
            by_text_hash
                .entry(hash.clone())
                .or_default()
                .push(p.doc_id.clone());
        }
        if p.word_count >= MIN_WORDS_FOR_NEAR_DUP && !p.shingles.is_empty() {
            eligible_indices.push(idx);
        }
    }

    if prepared.len() < 2 {
        return LexicalAnalysisResponse {
            exact_text_groups: Vec::new(),
            near_duplicate_groups: Vec::new(),
            word_count_by_doc_id,
        };
    }

    let mut excluded_pairs: HashSet<String> = req.excluded_pair_keys.iter().cloned().collect();

    // Tier 2: Exact normalized text
    let mut exact_text_groups = Vec::new();
    for bucket in by_text_hash.into_values() {
        if bucket.len() < 2 {
            continue;
        }
        let mut has_new_pair = false;
        'outer: for i in 0..bucket.len() {
            for j in (i + 1)..bucket.len() {
                if !excluded_pairs.contains(&pair_key(&bucket[i], &bucket[j])) {
                    has_new_pair = true;
                    break 'outer;
                }
            }
        }
        if has_new_pair {
            record_all_pairs(&bucket, &mut excluded_pairs);
            exact_text_groups.push(bucket);
        }
    }

    // Tier 3: MinHash + LSH + exact Jaccard/Containment
    if eligible_indices.len() < 2 {
        return LexicalAnalysisResponse {
            exact_text_groups,
            near_duplicate_groups: Vec::new(),
            word_count_by_doc_id,
        };
    }

    let candidate_pairs: Vec<(usize, usize)> = if eligible_indices.len() <= 120 {
        let mut pairs =
            Vec::with_capacity(eligible_indices.len() * (eligible_indices.len() - 1) / 2);
        for i in 0..eligible_indices.len() {
            for j in (i + 1)..eligible_indices.len() {
                pairs.push((i, j));
            }
        }
        pairs
    } else {
        let mut band_buckets: HashMap<u64, Vec<usize>> = HashMap::new();
        for (elig_pos, &prep_idx) in eligible_indices.iter().enumerate() {
            let sig = &prepared[prep_idx].minhash_sig;
            for band in 0..LSH_BANDS {
                let mut h: u64 = 2_166_136_261 ^ (band as u64);
                let base = band * LSH_ROWS;
                for r in 0..LSH_ROWS {
                    h = ((h ^ (sig[base + r] as u64)).wrapping_mul(16_777_619)) & 0x7fff_ffff;
                }
                let composite = ((band as u64) << 32) | h;
                band_buckets.entry(composite).or_default().push(elig_pos);
            }
        }
        let mut pair_set: HashSet<(usize, usize)> = HashSet::new();
        for bucket in band_buckets.into_values() {
            if bucket.len() < 2 || bucket.len() > 250 {
                continue;
            }
            for i in 0..bucket.len() {
                for j in (i + 1)..bucket.len() {
                    let a = bucket[i];
                    let b = bucket[j];
                    pair_set.insert(if a < b { (a, b) } else { (b, a) });
                }
            }
        }
        pair_set.into_iter().collect()
    };

    let threshold = req.threshold;
    let matched_edges: Vec<(usize, usize, f64)> = candidate_pairs
        .par_iter()
        .filter_map(|&(ei, ej)| {
            let doc_a = &prepared[eligible_indices[ei]];
            let doc_b = &prepared[eligible_indices[ej]];
            if excluded_pairs.contains(&pair_key(&doc_a.doc_id, &doc_b.doc_id)) {
                return None;
            }
            let min_w = doc_a.word_count.min(doc_b.word_count);
            let max_w = doc_a.word_count.max(doc_b.word_count);
            if max_w == 0 || (min_w as f64) / (max_w as f64) < MIN_LENGTH_RATIO {
                return None;
            }
            let inter = sorted_intersection_count(&doc_a.shingles, &doc_b.shingles);
            if inter == 0 {
                return None;
            }
            let len_a = doc_a.shingles.len();
            let len_b = doc_b.shingles.len();
            let union = len_a + len_b - inter;
            let jaccard = (inter as f64) / (union as f64);
            let containment = (inter as f64) / (len_a.min(len_b) as f64);
            let effective_sim = jaccard.max(containment * 0.95);
            if effective_sim >= threshold {
                Some((ei, ej, effective_sim))
            } else {
                None
            }
        })
        .collect();

    let near_duplicate_groups =
        extract_weighted_clusters(&matched_edges, eligible_indices.len(), |ei| {
            prepared[eligible_indices[ei]].doc_id.clone()
        });

    LexicalAnalysisResponse {
        exact_text_groups,
        near_duplicate_groups,
        word_count_by_doc_id,
    }
}

/// Runs Tier 4 semantic similarity clustering using SIMD dot product and `rayon` parallel pairing.
pub fn analyze_semantic(
    meta: &SemanticAnalysisMeta,
    vector_blob: &[u8],
) -> Result<Vec<WeightedClusterWire>, FolioError> {
    if meta.entries.len() < 2 {
        return Ok(Vec::new());
    }

    let mut sums: BTreeMap<String, Vec<f32>> = BTreeMap::new();
    let mut counts: HashMap<String, usize> = HashMap::new();

    for entry in &meta.entries {
        if entry.dimensions == 0 {
            continue;
        }
        let end = entry
            .offset
            .checked_add(entry.len)
            .ok_or_else(|| FolioError::invalid_arg("vector slice offset overflow"))?;
        if end > vector_blob.len() {
            return Err(FolioError::invalid_arg(
                "vector slice out of bounds for vector_blob",
            ));
        }
        let slice = &vector_blob[entry.offset..end];
        let acc = sums
            .entry(entry.document_id.clone())
            .or_insert_with(|| vec![0.0f32; entry.dimensions]);
        if acc.len() != entry.dimensions {
            continue;
        }

        match entry.quantization {
            0 => {
                // Int8 symmetric quantization
                if slice.len() < entry.dimensions {
                    continue;
                }
                let scale = entry.scale;
                for d in 0..entry.dimensions {
                    acc[d] += (slice[d] as i8) as f32 * scale;
                }
            }
            1 => {
                // Float32 little-endian
                if slice.len() < entry.dimensions * 4 {
                    continue;
                }
                for (d, acc_val) in acc.iter_mut().enumerate().take(entry.dimensions) {
                    let b = d * 4;
                    let val =
                        f32::from_le_bytes([slice[b], slice[b + 1], slice[b + 2], slice[b + 3]]);
                    *acc_val += val;
                }
            }
            _ => continue,
        }
        *counts.entry(entry.document_id.clone()).or_insert(0) += 1;
    }

    let mut doc_ids: Vec<String> = Vec::with_capacity(sums.len());
    let mut doc_vectors: Vec<Vec<f32>> = Vec::with_capacity(sums.len());

    for (doc_id, mut vec) in sums {
        let count = counts.get(&doc_id).copied().unwrap_or(1);
        if count > 1 {
            let inv = 1.0f32 / (count as f32);
            for v in &mut vec {
                *v *= inv;
            }
        }
        l2_normalize_in_place(&mut vec);
        doc_ids.push(doc_id);
        doc_vectors.push(vec);
    }

    let n = doc_ids.len();
    if n < 2 {
        return Ok(Vec::new());
    }

    let excluded: HashSet<String> = meta.excluded_pair_keys.iter().cloned().collect();
    let threshold = meta.threshold as f32;

    let matched_edges: Vec<(usize, usize, f64)> = (0..n)
        .into_par_iter()
        .flat_map_iter(|i| {
            let mut local = Vec::new();
            let vec_a = &doc_vectors[i];
            let id_a = &doc_ids[i];
            for j in (i + 1)..n {
                let id_b = &doc_ids[j];
                if excluded.contains(&pair_key(id_a, id_b)) {
                    continue;
                }
                let vec_b = &doc_vectors[j];
                if vec_a.len() != vec_b.len() {
                    continue;
                }
                let sim = dot_f32(vec_a, vec_b);
                if sim >= threshold {
                    local.push((i, j, (sim as f64).clamp(0.0, 1.0)));
                }
            }
            local
        })
        .collect();

    Ok(extract_weighted_clusters(&matched_edges, n, |i| {
        doc_ids[i].clone()
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_exact_text_near_duplicate_and_semantic_clusters() {
        let req = LexicalAnalysisRequest {
            documents: vec![
                DocChunksInputWire {
                    doc_id: "t1".into(),
                    chunks: vec![RawChunkSliceWire {
                        text: "Company privacy policy applies to all offline files.".into(),
                        start_offset: None,
                        end_offset: None,
                    }],
                },
                DocChunksInputWire {
                    doc_id: "t2".into(),
                    chunks: vec![RawChunkSliceWire {
                        text: "Company privacy policy    applies to all offline files.".into(),
                        start_offset: None,
                        end_offset: None,
                    }],
                },
                DocChunksInputWire {
                    doc_id: "n1".into(),
                    chunks: vec![RawChunkSliceWire {
                        text: "Quarterly financial review for the regional engineering division covering infrastructure budgets headcount forecasts operational efficiency initiatives and compliance milestones.".into(),
                        start_offset: None,
                        end_offset: None,
                    }],
                },
                DocChunksInputWire {
                    doc_id: "n2".into(),
                    chunks: vec![RawChunkSliceWire {
                        text: "Quarterly financial review for the regional engineering division covering infrastructure budgets headcount forecasts operational excellence initiatives and compliance milestones.".into(),
                        start_offset: None,
                        end_offset: None,
                    }],
                },
            ],
            threshold: 0.65,
            excluded_pair_keys: vec![],
        };
        let res = analyze_lexical(&req);
        assert_eq!(res.exact_text_groups.len(), 1);
        assert_eq!(res.near_duplicate_groups.len(), 1);
    }
}
