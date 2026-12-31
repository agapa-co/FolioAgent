use std::ffi::c_void;
use std::path::Path;

use folio_core::ffi_guard::ffi_catch;
use folio_core::{CancellationToken, FolioError};
use folio_extract::{extract_and_chunk_bytes, extract_and_chunk_path, ExtractionRequest};
use serde::Deserialize;

use crate::buf::{slice_to_str, write_out_buf, FolioBuf};

#[derive(Debug, Deserialize)]
struct ExtractPathRequest {
    path: String,
    #[serde(flatten)]
    request: ExtractionRequest,
}

unsafe fn cancel_ref<'a>(cancel_token: *const c_void) -> Option<&'a CancellationToken> {
    if cancel_token.is_null() {
        None
    } else {
        Some(&*(cancel_token.cast::<CancellationToken>()))
    }
}

/// Single-pass native document extraction (`hash -> early-exit -> parse -> normalize -> chunk`)
/// from a filesystem path (`TXT`, `MD`, `CSV`, `DOCX`, `XLSX`, `PPTX`, `EPUB`).
///
/// # Safety
/// `req_json_ptr` must be valid UTF-8 for `req_json_len` bytes; `out_buf` must be non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_extract_path_json(
    req_json_ptr: *const u8,
    req_json_len: usize,
    cancel_token: *const c_void,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let json_str = slice_to_str(req_json_ptr, req_json_len)?;
        let req: ExtractPathRequest = serde_json::from_str(json_str)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid extract path JSON: {e}")))?;
        let outcome =
            extract_and_chunk_path(Path::new(&req.path), &req.request, cancel_ref(cancel_token))?;
        let buf = FolioBuf::from_json(&outcome)?;
        write_out_buf(out_buf, buf)
    })
}

/// Single-pass document extraction from an in-memory byte slice (zero-copy `Pointer<Uint8>` input).
///
/// # Safety
/// `bytes_ptr` must be valid for `bytes_len` bytes when `bytes_len > 0`; `req_json_ptr` valid UTF-8;
/// `out_buf` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_extract_bytes_json(
    bytes_ptr: *const u8,
    bytes_len: usize,
    req_json_ptr: *const u8,
    req_json_len: usize,
    cancel_token: *const c_void,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let bytes = if bytes_len == 0 {
            &[]
        } else if bytes_ptr.is_null() {
            return Err(FolioError::invalid_arg(
                "Null bytes pointer with non-zero length",
            ));
        } else {
            std::slice::from_raw_parts(bytes_ptr, bytes_len)
        };
        let json_str = slice_to_str(req_json_ptr, req_json_len)?;
        let req: ExtractionRequest = serde_json::from_str(json_str)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid extract bytes JSON: {e}")))?;
        let outcome = extract_and_chunk_bytes(bytes, &req, cancel_ref(cancel_token))?;
        let buf = FolioBuf::from_json(&outcome)?;
        write_out_buf(out_buf, buf)
    })
}

/// Single-pass document extraction from an owned POSIX detached read-only file descriptor
/// (Apple security-scoped bookmarks on macOS/iOS or Android SAF `detachFd()`), closing `fd`
/// deterministically on exit.
///
/// # Safety
/// `fd` must be a valid, owned POSIX file descriptor; `req_json_ptr` must be valid UTF-8 for
/// `req_json_len` bytes; `out_buf` must be non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_extract_fd_json(
    fd: i32,
    req_json_ptr: *const u8,
    req_json_len: usize,
    cancel_token: *const c_void,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        #[cfg(unix)]
        {
            let json_str = slice_to_str(req_json_ptr, req_json_len)?;
            let req: ExtractionRequest = serde_json::from_str(json_str)
                .map_err(|e| FolioError::invalid_arg(format!("Invalid extract fd JSON: {e}")))?;
            let outcome =
                folio_extract::extract_and_chunk_raw_fd(fd, &req, cancel_ref(cancel_token))?;
            let buf = FolioBuf::from_json(&outcome)?;
            write_out_buf(out_buf, buf)
        }
        #[cfg(not(unix))]
        {
            let _ = (fd, req_json_ptr, req_json_len, cancel_token, out_buf);
            Err(FolioError::invalid_arg(
                "POSIX file descriptor extraction is not supported on this OS",
            ))
        }
    })
}
