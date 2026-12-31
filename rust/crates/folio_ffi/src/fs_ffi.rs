use std::ffi::c_void;
use std::path::Path;

use folio_core::ffi_guard::ffi_catch;
use folio_core::{CancellationToken, FolioError};
use folio_fs::{
    hash_files_batch, scan_folder, sha256_file_path, ExclusionMatcher, ExclusionRule,
    FolderWatcher, WatcherConfig,
};
use serde::Deserialize;

use crate::buf::{slice_to_str, write_out_buf, FolioBuf};

/// Callback signature compatible with Dart 3 `NativeCallable.listener`.
///
/// Ownership of `(ptr, len, cap)` transfers to the receiver, which MUST release it via
/// `folio_rust_buf_free(ptr, len, cap)`.
pub type FolioBufCallback = extern "C" fn(ptr: *mut u8, len: usize, cap: usize);

#[derive(Debug, Deserialize)]
struct ScanFolderRequest {
    root_path: String,
    #[serde(default)]
    exclusions: Vec<ExclusionRule>,
    #[serde(default)]
    case_sensitive_exclusions: bool,
}

#[derive(Debug, Deserialize)]
struct HashBatchRequest {
    paths: Vec<String>,
}

#[derive(Debug, Deserialize)]
struct IsExcludedRequest {
    relative_path: String,
    #[serde(default)]
    is_directory: bool,
    #[serde(default)]
    exclusions: Vec<ExclusionRule>,
    #[serde(default)]
    case_sensitive: bool,
}

#[derive(Debug, Deserialize)]
struct UpdateWatcherExclusionsRequest {
    #[serde(default)]
    exclusions: Vec<ExclusionRule>,
    #[serde(default)]
    case_sensitive_exclusions: bool,
}

unsafe fn cancel_ref<'a>(cancel_token: *const c_void) -> Option<&'a CancellationToken> {
    if cancel_token.is_null() {
        None
    } else {
        Some(&*(cancel_token.cast::<CancellationToken>()))
    }
}

/// Scans a native folder in parallel using `folio_fs::scan_folder`, returning a JSON array of
/// [`folio_fs::ScannedFileEntry`] in `out_buf`.
///
/// # Safety
/// `req_json_ptr` must be valid for `req_json_len` UTF-8 bytes; `cancel_token` must be null or a
/// live cancellation token; `out_buf` must be a valid writable pointer.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_fs_scan_folder_json(
    req_json_ptr: *const u8,
    req_json_len: usize,
    cancel_token: *const c_void,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let json_str = slice_to_str(req_json_ptr, req_json_len)?;
        let req: ScanFolderRequest = serde_json::from_str(json_str)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid scan request JSON: {e}")))?;
        let entries = scan_folder(
            Path::new(&req.root_path),
            &req.exclusions,
            req.case_sensitive_exclusions,
            cancel_ref(cancel_token),
        )?;
        let buf = FolioBuf::from_json(&entries)?;
        write_out_buf(out_buf, buf)
    })
}

/// Computes lowercase hex SHA-256 of a native file path using hardware-accelerated streaming I/O.
///
/// # Safety
/// `path_ptr` must be valid for `path_len` UTF-8 bytes; `cancel_token` may be null; `out_buf` non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_fs_sha256_file(
    path_ptr: *const u8,
    path_len: usize,
    cancel_token: *const c_void,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let path_str = slice_to_str(path_ptr, path_len)?;
        let digest = sha256_file_path(Path::new(path_str), cancel_ref(cancel_token))?;
        write_out_buf(out_buf, FolioBuf::from_vec(digest.into_bytes()))
    })
}

/// Computes lowercase hex SHA-256 of an owned POSIX/Android detached read-only file descriptor
/// (`ParcelFileDescriptor.detachFd()`), closing the descriptor on completion or error.
///
/// # Safety
/// `fd` must be a valid, owned file descriptor on Unix/Android.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_fs_sha256_fd(
    fd: i32,
    cancel_token: *const c_void,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        #[cfg(unix)]
        {
            let digest = folio_fs::sha256_raw_fd(fd, cancel_ref(cancel_token))?;
            write_out_buf(out_buf, FolioBuf::from_vec(digest.into_bytes()))
        }
        #[cfg(not(unix))]
        {
            let _ = (fd, cancel_token, out_buf);
            Err(FolioError::invalid_arg(
                "POSIX file descriptor hashing is not supported on this OS",
            ))
        }
    })
}

/// Hashes a batch of native file paths in parallel inside FolioAgent's bounded `rayon` pool.
///
/// # Safety
/// `req_json_ptr` must be valid for `req_json_len` UTF-8 bytes; `out_buf` must be non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_fs_hash_files_batch_json(
    req_json_ptr: *const u8,
    req_json_len: usize,
    cancel_token: *const c_void,
    out_buf: *mut FolioBuf,
) -> i32 {
    ffi_catch(|| {
        let json_str = slice_to_str(req_json_ptr, req_json_len)?;
        let req: HashBatchRequest = serde_json::from_str(json_str)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid hash batch JSON: {e}")))?;
        let items = hash_files_batch(&req.paths, cancel_ref(cancel_token))?;
        let buf = FolioBuf::from_json(&items)?;
        write_out_buf(out_buf, buf)
    })
}

/// Evaluates `ExclusionMatcher` in Rust for differential parity tests and native helpers.
///
/// # Safety
/// `req_json_ptr` must be valid for `req_json_len` UTF-8 bytes; `out_excluded` must be non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_fs_is_excluded(
    req_json_ptr: *const u8,
    req_json_len: usize,
    out_excluded: *mut u8,
) -> i32 {
    ffi_catch(|| {
        if out_excluded.is_null() {
            return Err(FolioError::invalid_arg("Null out_excluded pointer"));
        }
        let json_str = slice_to_str(req_json_ptr, req_json_len)?;
        let req: IsExcludedRequest = serde_json::from_str(json_str)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid exclusion request JSON: {e}")))?;
        let matcher = ExclusionMatcher::new(&req.exclusions, req.case_sensitive);
        *out_excluded = u8::from(matcher.is_excluded(&req.relative_path, req.is_directory));
        Ok(())
    })
}

/// Starts a native debounced [`FolderWatcher`] with in-Rust exclusion filtering and rename correlation.
///
/// `batch_cb` and `warn_cb` may be Dart 3 `NativeCallable.listener` function pointers.
///
/// # Safety
/// `cfg_json_ptr` must be valid UTF-8; `out_handle` must be non-null; callbacks must stay alive
/// until `folio_rust_fs_watcher_free` completes.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_fs_watcher_new(
    cfg_json_ptr: *const u8,
    cfg_json_len: usize,
    batch_cb: Option<FolioBufCallback>,
    warn_cb: Option<FolioBufCallback>,
    out_handle: *mut *mut c_void,
) -> i32 {
    ffi_catch(|| {
        if out_handle.is_null() {
            return Err(FolioError::invalid_arg("Null out_handle pointer"));
        }
        let json_str = slice_to_str(cfg_json_ptr, cfg_json_len)?;
        let config: WatcherConfig = serde_json::from_str(json_str)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid watcher config JSON: {e}")))?;

        let watcher = FolderWatcher::start(
            config,
            move |batch| {
                if let Some(cb) = batch_cb {
                    if let Ok(buf) = FolioBuf::from_json(&batch) {
                        cb(buf.ptr, buf.len, buf.cap);
                    }
                }
            },
            move |warning| {
                if let Some(cb) = warn_cb {
                    if let Ok(buf) = FolioBuf::from_json(&warning) {
                        cb(buf.ptr, buf.len, buf.cap);
                    }
                }
            },
        )?;

        *out_handle = Box::into_raw(Box::new(watcher)).cast::<c_void>();
        Ok(())
    })
}

/// Updates exclusion rules on a running [`FolderWatcher`] handle in-place.
///
/// # Safety
/// `handle` must be a live pointer returned by `folio_rust_fs_watcher_new`.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_fs_watcher_update_exclusions(
    handle: *mut c_void,
    req_json_ptr: *const u8,
    req_json_len: usize,
) -> i32 {
    ffi_catch(|| {
        if handle.is_null() {
            return Err(FolioError::invalid_arg("Null watcher handle"));
        }
        let json_str = slice_to_str(req_json_ptr, req_json_len)?;
        let req: UpdateWatcherExclusionsRequest = serde_json::from_str(json_str)
            .map_err(|e| FolioError::invalid_arg(format!("Invalid update exclusions JSON: {e}")))?;
        let watcher = &*(handle.cast::<FolderWatcher>());
        watcher.update_exclusions(&req.exclusions, req.case_sensitive_exclusions);
        Ok(())
    })
}

/// Stops and frees a [`FolderWatcher`] handle, joining its background debouncer thread cleanly.
///
/// # Safety
/// `handle` must be null or a live pointer returned by `folio_rust_fs_watcher_new`, freed at most once.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_fs_watcher_free(handle: *mut c_void) {
    let _ = ffi_catch(|| {
        if !handle.is_null() {
            drop(Box::from_raw(handle.cast::<FolderWatcher>()));
        }
        Ok(())
    });
}
