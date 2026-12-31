//! C-ABI FFI surface for `folio_analytics`.

use std::path::Path;

use folio_analytics::diff::{compute_document_diff, DiffRequest};
use folio_analytics::duplicates::{
    analyze_lexical, analyze_semantic, LexicalAnalysisRequest, SemanticAnalysisMeta,
};
use folio_analytics::graph::{build_knowledge_graph, KnowledgeGraphRequest};
use folio_analytics::index_bundle::{
    extract_index_bundle, inspect_index_bundle, pack_index_bundle, verify_bundle_files,
    VerifyFileItem,
};
use folio_analytics::redactor::redact_secrets;
use folio_core::ffi_guard::ffi_catch;
use folio_core::FolioError;

use crate::buf::{slice_to_str, write_out_buf, FolioBuf};

/// Computes an uncapped two-level (paragraph + word) Myers document diff from JSON request.
///
/// # Safety
/// `req_ptr` must be valid for `req_len` bytes, and `out_buf` must be writable.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_analytics_diff_json(
    req_ptr: *const u8,
    req_len: usize,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let req_str = slice_to_str(req_ptr, req_len)?;
        let req: DiffRequest = serde_json::from_str(req_str)
            .map_err(|e| FolioError::invalid_arg(format!("invalid diff request json: {e}")))?;
        let computed = compute_document_diff(&req);
        let buf = FolioBuf::from_json(&computed)?;
        write_out_buf(out_buf, buf)
    })
}

/// Runs parallel Tier 2 (exact normalized text) and Tier 3 (MinHash + LSH + Jaccard/Containment)
/// duplicate analysis from JSON request.
///
/// # Safety
/// `req_ptr` must be valid for `req_len` bytes, and `out_buf` must be writable.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_analytics_lexical_duplicates_json(
    req_ptr: *const u8,
    req_len: usize,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let req_str = slice_to_str(req_ptr, req_len)?;
        let req: LexicalAnalysisRequest = serde_json::from_str(req_str).map_err(|e| {
            FolioError::invalid_arg(format!("invalid lexical analysis request json: {e}"))
        })?;
        let res = analyze_lexical(&req);
        let buf = FolioBuf::from_json(&res)?;
        write_out_buf(out_buf, buf)
    })
}

/// Runs parallel Tier 4 SIMD semantic document-centroid clustering.
///
/// # Safety
/// `meta_ptr` must be valid for `meta_len` bytes, `blob_ptr` valid for `blob_len` bytes (when `blob_len > 0`),
/// and `out_buf` must be writable.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_analytics_semantic_duplicates_json(
    meta_ptr: *const u8,
    meta_len: usize,
    blob_ptr: *const u8,
    blob_len: usize,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let meta_str = slice_to_str(meta_ptr, meta_len)?;
        let meta: SemanticAnalysisMeta = serde_json::from_str(meta_str).map_err(|e| {
            FolioError::invalid_arg(format!("invalid semantic analysis meta json: {e}"))
        })?;
        let blob = if blob_len == 0 {
            &[]
        } else {
            if blob_ptr.is_null() {
                return Err(FolioError::invalid_arg("null vector blob pointer"));
            }
            std::slice::from_raw_parts(blob_ptr, blob_len)
        };
        let clusters = analyze_semantic(&meta, blob)?;
        let buf = FolioBuf::from_json(&clusters)?;
        write_out_buf(out_buf, buf)
    })
}

/// Validates a `.folioindex.zip` archive and returns `{archiveSizeBytes, manifestJson}`.
///
/// # Safety
/// `zip_path_ptr` must be valid for `zip_path_len` bytes and `out_buf` must be writable.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_analytics_inspect_bundle_json(
    zip_path_ptr: *const u8,
    zip_path_len: usize,
    max_archive_bytes: u64,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let zip_path = slice_to_str(zip_path_ptr, zip_path_len)?;
        let res = inspect_index_bundle(Path::new(zip_path), max_archive_bytes)?;
        let buf = FolioBuf::from_json(&res)?;
        write_out_buf(out_buf, buf)
    })
}

/// Validates and streams a `.folioindex.zip` archive into `dest_dir`.
///
/// # Safety
/// Path pointers must be valid for their respective byte lengths.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_analytics_extract_bundle(
    zip_path_ptr: *const u8,
    zip_path_len: usize,
    dest_dir_ptr: *const u8,
    dest_dir_len: usize,
    max_archive_bytes: u64,
    max_uncompressed_bytes: u64,
) -> i32 {
    ffi_catch(|| {
        let zip_path = slice_to_str(zip_path_ptr, zip_path_len)?;
        let dest_dir = slice_to_str(dest_dir_ptr, dest_dir_len)?;
        extract_index_bundle(
            Path::new(zip_path),
            Path::new(dest_dir),
            max_archive_bytes,
            max_uncompressed_bytes,
        )
    })
}

/// Streams the 4 staged `.folioindex.zip` files into `dest_zip_path`.
///
/// # Safety
/// Path pointers must be valid for their respective byte lengths.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_analytics_pack_bundle(
    staging_dir_ptr: *const u8,
    staging_dir_len: usize,
    dest_zip_ptr: *const u8,
    dest_zip_len: usize,
) -> i32 {
    ffi_catch(|| {
        let staging_dir = slice_to_str(staging_dir_ptr, staging_dir_len)?;
        let dest_zip = slice_to_str(dest_zip_ptr, dest_zip_len)?;
        pack_index_bundle(Path::new(staging_dir), Path::new(dest_zip))
    })
}

/// Verifies local native files in parallel (existence, byte size, streaming SHA-256).
///
/// # Safety
/// `items_json_ptr` must be valid for `items_json_len` bytes, and `out_buf` must be writable.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_analytics_verify_bundle_files_json(
    items_json_ptr: *const u8,
    items_json_len: usize,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let items_str = slice_to_str(items_json_ptr, items_json_len)?;
        let items: Vec<VerifyFileItem> = serde_json::from_str(items_str).map_err(|e| {
            FolioError::invalid_arg(format!("invalid verify bundle items json: {e}"))
        })?;
        let res = verify_bundle_files(&items);
        let buf = FolioBuf::from_json(&res)?;
        write_out_buf(out_buf, buf)
    })
}

/// Linear-time DFA secret redaction (`SecretRedactor`).
///
/// # Safety
/// `input_ptr` must be valid for `input_len` bytes, and `out_buf` must be writable.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_analytics_redact_secrets(
    input_ptr: *const u8,
    input_len: usize,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let input = slice_to_str(input_ptr, input_len)?;
        let redacted = redact_secrets(input);
        write_out_buf(out_buf, FolioBuf::from_vec(redacted.into_bytes()))
    })
}

/// Builds a deterministic three-layer Knowledge Graph (explicit references, entities/tags, semantic similarity).
///
/// # Safety
/// `req_ptr` must be valid for `req_len` bytes, and `out_buf` must be writable.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_analytics_build_knowledge_graph_json(
    req_ptr: *const u8,
    req_len: usize,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let req_str = slice_to_str(req_ptr, req_len)?;
        let req: KnowledgeGraphRequest = serde_json::from_str(req_str).map_err(|e| {
            FolioError::invalid_arg(format!("invalid knowledge graph request json: {e}"))
        })?;
        let res = build_knowledge_graph(&req);
        let buf = FolioBuf::from_json(&res)?;
        write_out_buf(out_buf, buf)
    })
}

/// Zero-dependency RFC-7748 X25519 + RFC-8439 ChaCha20-Poly1305 AEAD helper for encrypted LAN P2P sync.
///
/// # Safety
/// `req_ptr` must be valid for `req_len` bytes, and `out_buf` must be writable.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_analytics_sync_crypto_json(
    req_ptr: *const u8,
    req_len: usize,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let req_str = slice_to_str(req_ptr, req_len)?;
        let val: serde_json::Value = serde_json::from_str(req_str)
            .map_err(|e| FolioError::invalid_arg(format!("invalid sync crypto json: {e}")))?;
        let op = val.get("op").and_then(|v| v.as_str()).unwrap_or("");
        let out = match op {
            "public_key" => {
                let priv_hex = val
                    .get("privateKeyHex")
                    .and_then(|v| v.as_str())
                    .unwrap_or("");
                let priv_bytes: [u8; 32] = hex::decode(priv_hex)
                    .map_err(|_| FolioError::invalid_arg("invalid privateKeyHex"))?
                    .try_into()
                    .map_err(|_| FolioError::invalid_arg("privateKeyHex must be 32 bytes"))?;
                let pub_key = folio_analytics::sync_crypto::x25519_public_key(&priv_bytes);
                serde_json::json!({ "publicKeyHex": hex::encode(pub_key) })
            }
            "derive_key" => {
                let priv_bytes: [u8; 32] = hex::decode(
                    val.get("privateKeyHex")
                        .and_then(|v| v.as_str())
                        .unwrap_or(""),
                )
                .map_err(|_| FolioError::invalid_arg("invalid privateKeyHex"))?
                .try_into()
                .map_err(|_| FolioError::invalid_arg("privateKeyHex must be 32 bytes"))?;
                let peer_bytes: [u8; 32] = hex::decode(
                    val.get("peerPublicKeyHex")
                        .and_then(|v| v.as_str())
                        .unwrap_or(""),
                )
                .map_err(|_| FolioError::invalid_arg("invalid peerPublicKeyHex"))?
                .try_into()
                .map_err(|_| FolioError::invalid_arg("peerPublicKeyHex must be 32 bytes"))?;
                let key =
                    folio_analytics::sync_crypto::derive_sync_session_key(&priv_bytes, &peer_bytes);
                serde_json::json!({ "sessionKeyHex": hex::encode(key) })
            }
            "seal" => {
                let key: [u8; 32] =
                    hex::decode(val.get("keyHex").and_then(|v| v.as_str()).unwrap_or(""))
                        .map_err(|_| FolioError::invalid_arg("invalid keyHex"))?
                        .try_into()
                        .map_err(|_| FolioError::invalid_arg("keyHex must be 32 bytes"))?;
                let nonce: [u8; 12] =
                    hex::decode(val.get("nonceHex").and_then(|v| v.as_str()).unwrap_or(""))
                        .map_err(|_| FolioError::invalid_arg("invalid nonceHex"))?
                        .try_into()
                        .map_err(|_| FolioError::invalid_arg("nonceHex must be 12 bytes"))?;
                let aad = hex::decode(val.get("aadHex").and_then(|v| v.as_str()).unwrap_or(""))
                    .map_err(|_| FolioError::invalid_arg("invalid aadHex"))?;
                let pt = hex::decode(
                    val.get("plaintextHex")
                        .and_then(|v| v.as_str())
                        .unwrap_or(""),
                )
                .map_err(|_| FolioError::invalid_arg("invalid plaintextHex"))?;
                let sealed =
                    folio_analytics::sync_crypto::chacha20_poly1305_seal(&key, &nonce, &aad, &pt);
                serde_json::json!({ "sealedHex": hex::encode(sealed) })
            }
            "open" => {
                let key: [u8; 32] =
                    hex::decode(val.get("keyHex").and_then(|v| v.as_str()).unwrap_or(""))
                        .map_err(|_| FolioError::invalid_arg("invalid keyHex"))?
                        .try_into()
                        .map_err(|_| FolioError::invalid_arg("keyHex must be 32 bytes"))?;
                let nonce: [u8; 12] =
                    hex::decode(val.get("nonceHex").and_then(|v| v.as_str()).unwrap_or(""))
                        .map_err(|_| FolioError::invalid_arg("invalid nonceHex"))?
                        .try_into()
                        .map_err(|_| FolioError::invalid_arg("nonceHex must be 12 bytes"))?;
                let aad = hex::decode(val.get("aadHex").and_then(|v| v.as_str()).unwrap_or(""))
                    .map_err(|_| FolioError::invalid_arg("invalid aadHex"))?;
                let sealed =
                    hex::decode(val.get("sealedHex").and_then(|v| v.as_str()).unwrap_or(""))
                        .map_err(|_| FolioError::invalid_arg("invalid sealedHex"))?;
                let pt = folio_analytics::sync_crypto::chacha20_poly1305_open(
                    &key, &nonce, &aad, &sealed,
                )?;
                serde_json::json!({ "plaintextHex": hex::encode(pt) })
            }
            _ => {
                return Err(FolioError::invalid_arg(format!(
                    "unsupported sync crypto op: {op}"
                )))
            }
        };
        let buf = FolioBuf::from_json(&out)?;
        write_out_buf(out_buf, buf)
    })
}
