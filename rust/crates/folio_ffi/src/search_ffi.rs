use std::ffi::c_void;
use std::path::Path;
use std::ptr;

use folio_core::ffi_guard::{ffi_catch, ffi_catch_or};
use folio_core::FolioError;
use folio_search::{
    build_excerpt, pool_and_normalize, NativeTokenizer, PoolingMode, VectorEntryInput,
    VectorQuantKind, VectorSearchRequest, VectorStore,
};
use parking_lot::RwLock;
use serde::{Deserialize, Serialize};

use crate::buf::{slice_to_str, write_out_buf, FolioBuf};

/// Thread-safe handle wrapping [`VectorStore`] so concurrent searches and writes never race.
struct SyncVectorStore {
    inner: RwLock<VectorStore>,
}

#[derive(Debug, Deserialize)]
struct UpsertMetaItem {
    chunk_id: String,
    document_id: String,
    folder_id: String,
    file_extension: String,
    quantization: VectorQuantKind,
    byte_offset: usize,
    byte_len: usize,
    #[serde(default)]
    modified_epoch: i64,
    #[serde(default)]
    tag_ids: Vec<String>,
    #[serde(default)]
    collection_ids: Vec<String>,
    #[serde(default)]
    has_annotation: bool,
}

#[derive(Debug, Serialize)]
struct VectorStoreStatsDto {
    dimensions: usize,
    live_count: usize,
    total_slots: usize,
    generation: u64,
    is_mmap_backed: bool,
    estimated_heap_bytes: usize,
}

#[derive(Debug, Deserialize)]
struct EncodeBatchReq {
    texts: Vec<String>,
    max_length: usize,
}

#[derive(Debug, Deserialize)]
struct EncodePairBatchReq {
    pairs: Vec<(String, String)>,
    max_length: usize,
}

#[derive(Debug, Deserialize)]
struct ExcerptReq {
    text: String,
    needles: Vec<String>,
    max_chars: usize,
}

/// Creates a new in-memory [`VectorStore`] handle (`quantization`: `0 = int8`, `1 = float32`).
#[no_mangle]
pub extern "C" fn folio_rust_vec_store_new(
    dimensions: u32,
    quantization: u32,
    generation: u64,
) -> *mut c_void {
    ffi_catch_or(ptr::null_mut(), || {
        let q = if quantization == 1 {
            VectorQuantKind::Float32
        } else {
            VectorQuantKind::Int8
        };
        let store = SyncVectorStore {
            inner: RwLock::new(VectorStore::new(dimensions as usize, q, generation)),
        };
        Ok(Box::into_raw(Box::new(store)).cast::<c_void>())
    })
}

/// Opens a persisted `.fvec` cache file directly via OS `mmap` (`< 3 ms` cold warm).
///
/// # Safety
/// `path_ptr` valid UTF-8 for `path_len` bytes; `out_handle` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vec_store_open_mmap(
    path_ptr: *const u8,
    path_len: usize,
    out_handle: *mut *mut c_void,
) -> i32 {
    ffi_catch(|| {
        if out_handle.is_null() {
            return Err(FolioError::invalid_arg("Null out_handle pointer"));
        }
        let path_str = slice_to_str(path_ptr, path_len)?;
        let store = VectorStore::open_mmap(Path::new(path_str))?;
        let wrapped = SyncVectorStore {
            inner: RwLock::new(store),
        };
        *out_handle = Box::into_raw(Box::new(wrapped)).cast::<c_void>();
        Ok(())
    })
}

/// Atomically compacts and persists the store to a `.fvec` file, then remaps it via `mmap`.
///
/// # Safety
/// `handle` must be a live vector store handle; `path_ptr` valid UTF-8.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vec_store_save_and_remap(
    handle: *mut c_void,
    path_ptr: *const u8,
    path_len: usize,
) -> i32 {
    ffi_catch(|| {
        if handle.is_null() {
            return Err(FolioError::invalid_arg("Null vector store handle"));
        }
        let path_str = slice_to_str(path_ptr, path_len)?;
        let store = &*(handle.cast::<SyncVectorStore>());
        store.inner.write().save_and_remap(Path::new(path_str))
    })
}

/// Batch-upserts vectors using zero-copy contiguous `flat_bytes` + `scales` buffers.
///
/// # Safety
/// `handle` live; pointers valid for their lengths.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vec_store_upsert_batch(
    handle: *mut c_void,
    meta_json_ptr: *const u8,
    meta_json_len: usize,
    flat_bytes_ptr: *const u8,
    flat_bytes_len: usize,
    scales_ptr: *const f32,
    scales_len: usize,
) -> i32 {
    ffi_catch(|| {
        if handle.is_null() {
            return Err(FolioError::invalid_arg("Null vector store handle"));
        }
        let meta_str = slice_to_str(meta_json_ptr, meta_json_len)?;
        let items: Vec<UpsertMetaItem> = serde_json::from_str(meta_str)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid upsert meta JSON: {e}")))?;
        if items.is_empty() {
            return Ok(());
        }
        if scales_ptr.is_null() || scales_len < items.len() {
            return Err(FolioError::invalid_arg(
                "Scales buffer shorter than upsert items",
            ));
        }
        let flat = if flat_bytes_len == 0 {
            &[]
        } else if flat_bytes_ptr.is_null() {
            return Err(FolioError::invalid_arg(
                "Null flat_bytes_ptr with non-zero len",
            ));
        } else {
            std::slice::from_raw_parts(flat_bytes_ptr, flat_bytes_len)
        };
        let scales = std::slice::from_raw_parts(scales_ptr, scales_len);

        let mut inputs = Vec::with_capacity(items.len());
        for (idx, item) in items.into_iter().enumerate() {
            let end = item.byte_offset.saturating_add(item.byte_len);
            if end > flat.len() {
                return Err(FolioError::invalid_arg(
                    "Vector byte range exceeds flat buffer",
                ));
            }
            inputs.push(VectorEntryInput {
                chunk_id: item.chunk_id,
                document_id: item.document_id,
                folder_id: item.folder_id,
                file_extension: item.file_extension,
                quantization: item.quantization,
                scale: scales[idx],
                bytes: flat[item.byte_offset..end].to_vec(),
                modified_epoch: item.modified_epoch,
                tag_ids: item.tag_ids,
                collection_ids: item.collection_ids,
                has_annotation: item.has_annotation,
            });
        }

        let store = &*(handle.cast::<SyncVectorStore>());
        store.inner.write().upsert_entries(&inputs);
        Ok(())
    })
}

/// Marks chunk IDs as deleted tombstones in the vector store.
///
/// # Safety
/// `handle` live; `ids_json_ptr` valid UTF-8 JSON array of strings.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vec_store_remove_chunks(
    handle: *mut c_void,
    ids_json_ptr: *const u8,
    ids_json_len: usize,
) -> i32 {
    ffi_catch(|| {
        if handle.is_null() {
            return Err(FolioError::invalid_arg("Null vector store handle"));
        }
        let json_str = slice_to_str(ids_json_ptr, ids_json_len)?;
        let ids: Vec<String> = serde_json::from_str(json_str)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid chunk IDs JSON: {e}")))?;
        let store = &*(handle.cast::<SyncVectorStore>());
        store.inner.write().remove_chunks(&ids);
        Ok(())
    })
}

/// Runs SIMD + pre-filter bitset top-K vector search directly against zero-copy `query_ptr`.
///
/// # Safety
/// `handle` live; `query_ptr` valid for `query_len` `f32` values; `req_json_ptr` valid UTF-8; `out_buf` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vec_store_search(
    handle: *const c_void,
    query_ptr: *const f32,
    query_len: usize,
    req_json_ptr: *const u8,
    req_json_len: usize,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        if handle.is_null() {
            return Err(FolioError::invalid_arg("Null vector store handle"));
        }
        let query = if query_len == 0 {
            &[]
        } else if query_ptr.is_null() {
            return Err(FolioError::invalid_arg(
                "Null query_ptr with non-zero length",
            ));
        } else {
            std::slice::from_raw_parts(query_ptr, query_len)
        };
        let req_str = slice_to_str(req_json_ptr, req_json_len)?;
        let req: VectorSearchRequest = serde_json::from_str(req_str)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid vector search req JSON: {e}")))?;

        let store = &*(handle.cast::<SyncVectorStore>());
        let hits = store.inner.read().search(query, &req)?;
        let buf = FolioBuf::from_json(&hits)?;
        write_out_buf(out_buf, buf)
    })
}

/// Returns diagnostics for a [`VectorStore`] handle (`live_count`, `is_mmap_backed`, `estimated_heap_bytes`).
///
/// # Safety
/// `handle` live; `out_buf` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vec_store_stats(
    handle: *const c_void,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        if handle.is_null() {
            return Err(FolioError::invalid_arg("Null vector store handle"));
        }
        let store = &*(handle.cast::<SyncVectorStore>());
        let guard = store.inner.read();
        let stats = VectorStoreStatsDto {
            dimensions: guard.dimensions(),
            live_count: guard.live_count(),
            total_slots: guard.total_slots(),
            generation: guard.generation(),
            is_mmap_backed: guard.is_mmap_backed(),
            estimated_heap_bytes: guard.estimated_heap_bytes(),
        };
        let buf = FolioBuf::from_json(&stats)?;
        write_out_buf(out_buf, buf)
    })
}

/// Advises OS to drop cold mapped pages for this vector store (`MADV_DONTNEED`).
///
/// # Safety
/// `handle` live.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vec_store_trim(handle: *const c_void) -> i32 {
    ffi_catch(|| {
        if handle.is_null() {
            return Err(FolioError::invalid_arg("Null vector store handle"));
        }
        let store = &*(handle.cast::<SyncVectorStore>());
        store.inner.read().advise_dontneed();
        Ok(())
    })
}

/// Frees a [`VectorStore`] handle.
///
/// # Safety
/// `handle` null or live pointer freed at most once.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_vec_store_free(handle: *mut c_void) {
    let _ = ffi_catch(|| {
        if !handle.is_null() {
            drop(Box::from_raw(handle.cast::<SyncVectorStore>()));
        }
        Ok(())
    });
}

/// Zero-copy SIMD attention-mask pooling + L2 normalization (`0 = Mean`, `1 = Cls`, `2 = Pooled2d`).
///
/// # Safety
/// Input and output pointers must be valid for their respective lengths.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn folio_rust_search_pool_normalize(
    hidden_ptr: *const f32,
    hidden_len: usize,
    mask_ptr: *const i64,
    mask_len: usize,
    batch_size: usize,
    seq_len: usize,
    hidden_size: usize,
    pooling_mode: u32,
    out_ptr: *mut f32,
    out_len: usize,
) -> i32 {
    ffi_catch(|| {
        if hidden_ptr.is_null() || out_ptr.is_null() {
            return Err(FolioError::invalid_arg("Null tensor pointer"));
        }
        let expected_out = batch_size.saturating_mul(hidden_size);
        if out_len < expected_out {
            return Err(FolioError::invalid_arg("Output tensor buffer too small"));
        }
        let hidden = std::slice::from_raw_parts(hidden_ptr, hidden_len);
        let mask = if mask_len == 0 || mask_ptr.is_null() {
            &[]
        } else {
            std::slice::from_raw_parts(mask_ptr, mask_len)
        };
        let pooled = pool_and_normalize(
            hidden,
            mask,
            batch_size,
            seq_len,
            hidden_size,
            PoolingMode::from_u32(pooling_mode),
        )?;
        let out_slice = std::slice::from_raw_parts_mut(out_ptr, expected_out);
        out_slice.copy_from_slice(&pooled);
        Ok(())
    })
}

/// Loads a native HuggingFace `tokenizer.json` into an opaque handle.
///
/// # Safety
/// `json_ptr` valid UTF-8; `out_handle` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_tokenizer_new_json(
    json_ptr: *const u8,
    json_len: usize,
    out_handle: *mut *mut c_void,
) -> i32 {
    ffi_catch(|| {
        if out_handle.is_null() {
            return Err(FolioError::invalid_arg("Null out_handle pointer"));
        }
        let raw = slice_to_str(json_ptr, json_len)?;
        let tok = NativeTokenizer::from_tokenizer_json(raw)?;
        *out_handle = Box::into_raw(Box::new(tok)).cast::<c_void>();
        Ok(())
    })
}

/// Encodes a batch of strings into padded `input_ids`, `attention_mask`, and `token_type_ids`.
///
/// # Safety
/// `handle` live; `req_json_ptr` valid UTF-8; `out_buf` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_tokenizer_encode_batch(
    handle: *const c_void,
    req_json_ptr: *const u8,
    req_json_len: usize,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        if handle.is_null() {
            return Err(FolioError::invalid_arg("Null tokenizer handle"));
        }
        let raw = slice_to_str(req_json_ptr, req_json_len)?;
        let req: EncodeBatchReq = serde_json::from_str(raw)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid encode_batch JSON: {e}")))?;
        let tok = &*(handle.cast::<NativeTokenizer>());
        let encoded = tok.encode_batch(&req.texts, req.max_length);
        let buf = FolioBuf::from_json(&encoded)?;
        write_out_buf(out_buf, buf)
    })
}

/// Encodes a batch of `(query, document)` pairs with longest-first truncation & XLM double-separator support.
///
/// # Safety
/// `handle` live; `req_json_ptr` valid UTF-8; `out_buf` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_tokenizer_encode_pair_batch(
    handle: *const c_void,
    req_json_ptr: *const u8,
    req_json_len: usize,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        if handle.is_null() {
            return Err(FolioError::invalid_arg("Null tokenizer handle"));
        }
        let raw = slice_to_str(req_json_ptr, req_json_len)?;
        let req: EncodePairBatchReq = serde_json::from_str(raw)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid encode_pair_batch JSON: {e}")))?;
        let tok = &*(handle.cast::<NativeTokenizer>());
        let encoded = tok.encode_pair_batch(&req.pairs, req.max_length);
        let buf = FolioBuf::from_json(&encoded)?;
        write_out_buf(out_buf, buf)
    })
}

/// Frees a [`NativeTokenizer`] handle.
///
/// # Safety
/// `handle` null or live pointer freed at most once.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_tokenizer_free(handle: *mut c_void) {
    let _ = ffi_catch(|| {
        if !handle.is_null() {
            drop(Box::from_raw(handle.cast::<NativeTokenizer>()));
        }
        Ok(())
    });
}

/// Builds a highlighted search excerpt with exact **UTF-16** highlight spans (`aho-corasick`).
///
/// # Safety
/// `req_json_ptr` valid UTF-8; `out_buf` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_search_build_excerpt_json(
    req_json_ptr: *const u8,
    req_json_len: usize,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let raw = slice_to_str(req_json_ptr, req_json_len)?;
        let req: ExcerptReq = serde_json::from_str(raw)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid excerpt JSON: {e}")))?;
        let result = build_excerpt(&req.text, &req.needles, req.max_chars);
        let buf = FolioBuf::from_json(&result)?;
        write_out_buf(out_buf, buf)
    })
}
