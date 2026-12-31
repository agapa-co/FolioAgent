//! C-ABI FFI surface for `libfolio_rust`.
//!
//! Invariants enforced on every exported symbol:
//! 1. Every exported symbol is prefixed with `folio_rust_` (enforced by `folio_rust_linux.map`).
//! 2. Every entrypoint wraps execution in [`folio_core::ffi_guard::ffi_catch`] so no Rust panic
//!    can ever unwind across the C ABI boundary.
//! 3. All returned heap buffers ([`FolioBuf`]) and opaque handles have explicit `*_free` pairs.

pub mod analytics_ffi;
pub mod buf;
pub mod extract_ffi;
pub mod fs_ffi;
pub mod search_ffi;
pub mod vision_ffi;

use std::ffi::c_void;
use std::ptr;

use folio_core::ffi_guard::{ffi_catch, ffi_catch_or};
use folio_core::runtime::FOLIO_RUST_ABI_VERSION;
use folio_core::{
    clear_last_error, count_utf16_units, engine_info, last_error_payload, set_max_threads,
    trim_memory, CancellationToken, FolioError, MemoryPressureLevel,
};

use crate::buf::{slice_to_str, write_out_buf, FolioBuf};

/// Health-check entrypoint returning the active ABI version (`>= 1`).
#[no_mangle]
pub extern "C" fn folio_rust_ping() -> i32 {
    ffi_catch_or(-1, || Ok(FOLIO_RUST_ABI_VERSION as i32))
}

/// Returns the active ABI version number.
#[no_mangle]
pub extern "C" fn folio_rust_abi_version() -> u32 {
    FOLIO_RUST_ABI_VERSION
}

/// Frees a [`FolioBuf`] allocated by Rust.
///
/// # Safety
/// `ptr`, `len`, and `cap` must come verbatim from a prior `folio_rust_*` call and be freed at most once.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_buf_free(ptr: *mut u8, len: usize, cap: usize) {
    let _ = ffi_catch(|| {
        FolioBuf::free(ptr, len, cap);
        Ok(())
    });
}

/// Retrieves the thread-local last error payload as UTF-8 JSON into `out_buf`.
///
/// Returns `0` with an empty buffer if no error is stored on the current thread.
///
/// # Safety
/// `out_buf` must be a valid writable pointer to [`FolioBuf`].
#[no_mangle]
pub unsafe extern "C" fn folio_rust_last_error_json(out_buf: *mut FolioBuf) -> i32 {
    if out_buf.is_null() {
        return folio_core::FolioErrorCode::InvalidArgument.as_i32();
    }
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        if let Some(payload) = last_error_payload() {
            match FolioBuf::from_json(&payload) {
                Ok(buf) => {
                    *out_buf = buf;
                    0
                }
                Err(_) => {
                    *out_buf = FolioBuf::EMPTY;
                    folio_core::FolioErrorCode::Unknown.as_i32()
                }
            }
        } else {
            *out_buf = FolioBuf::EMPTY;
            0
        }
    })) {
        Ok(code) => code,
        Err(_) => folio_core::FolioErrorCode::InternalPanic.as_i32(),
    }
}

/// Clears the thread-local error slot.
#[no_mangle]
pub extern "C" fn folio_rust_clear_last_error() {
    let _ = std::panic::catch_unwind(clear_last_error);
}

/// Writes a JSON-serialized [`folio_core::EngineInfo`] snapshot into `out_buf`.
///
/// # Safety
/// `out_buf` must be a valid writable pointer to [`FolioBuf`].
#[no_mangle]
pub unsafe extern "C" fn folio_rust_get_engine_info_json(out_buf: *mut FolioBuf) -> i32 {
    ffi_catch(|| {
        let info = engine_info();
        let buf = FolioBuf::from_json(&info)?;
        write_out_buf(out_buf, buf)
    })
}

/// Dynamically sets the maximum `rayon` worker thread count (`1..=64`).
#[no_mangle]
pub extern "C" fn folio_rust_set_rayon_threads(max_threads: u32) -> i32 {
    ffi_catch(|| {
        let _ = set_max_threads(max_threads)?;
        Ok(())
    })
}

/// Invokes memory-pressure cleanup hooks and drops idle worker pools on Critical/Background pressure.
///
/// `level`: `1 = Moderate`, `2 = Critical`, `3 = Background`.
#[no_mangle]
pub extern "C" fn folio_rust_trim_memory(level: u32) -> i32 {
    ffi_catch(|| {
        let _ = trim_memory(MemoryPressureLevel::from_u32(level));
        Ok(())
    })
}

/// Allocates a new opaque [`CancellationToken`] handle. Free with `folio_rust_cancel_token_free`.
#[no_mangle]
pub extern "C" fn folio_rust_cancel_token_new() -> *mut c_void {
    ffi_catch_or(ptr::null_mut(), || {
        let boxed = Box::new(CancellationToken::new());
        Ok(Box::into_raw(boxed).cast::<c_void>())
    })
}

/// Signals cancellation on an opaque [`CancellationToken`] handle.
///
/// # Safety
/// `token` must be a live handle returned by `folio_rust_cancel_token_new`.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_cancel_token_cancel(token: *mut c_void) -> i32 {
    ffi_catch(|| {
        if token.is_null() {
            return Err(FolioError::invalid_arg("Null cancellation token handle"));
        }
        let handle = &*(token.cast::<CancellationToken>());
        handle.cancel();
        Ok(())
    })
}

/// Returns `1` if `token` has been cancelled, `0` otherwise, or negative on error.
///
/// # Safety
/// `token` must be a live handle returned by `folio_rust_cancel_token_new`.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_cancel_token_is_cancelled(token: *const c_void) -> i32 {
    ffi_catch_or(-1, || {
        if token.is_null() {
            return Err(FolioError::invalid_arg("Null cancellation token handle"));
        }
        let handle = &*(token.cast::<CancellationToken>());
        Ok(i32::from(handle.is_cancelled()))
    })
}

/// Frees an opaque [`CancellationToken`] handle.
///
/// # Safety
/// `token` must be null or a live handle returned by `folio_rust_cancel_token_new`, freed at most once.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_cancel_token_free(token: *mut c_void) {
    let _ = ffi_catch(|| {
        if !token.is_null() {
            drop(Box::from_raw(token.cast::<CancellationToken>()));
        }
        Ok(())
    });
}

/// Computes the exact Dart UTF-16 code-unit length of a UTF-8 byte slice for FFI offset parity.
///
/// # Safety
/// `utf8_ptr` must be valid for `utf8_len` bytes when `utf8_len > 0`, and `out_utf16_len` must be non-null.
#[no_mangle]
pub unsafe extern "C" fn folio_rust_utf16_len(
    utf8_ptr: *const u8,
    utf8_len: usize,
    out_utf16_len: *mut usize,
) -> i32 {
    ffi_catch(|| {
        if out_utf16_len.is_null() {
            return Err(FolioError::invalid_arg("Null out_utf16_len pointer"));
        }
        let text = slice_to_str(utf8_ptr, utf8_len)?;
        *out_utf16_len = count_utf16_units(text);
        Ok(())
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ffi_ping_info_threads_trim_and_cancel_round_trip() {
        assert_eq!(folio_rust_ping(), FOLIO_RUST_ABI_VERSION as i32);
        assert_eq!(folio_rust_abi_version(), FOLIO_RUST_ABI_VERSION);

        assert_eq!(
            folio_rust_set_rayon_threads(0),
            folio_core::FolioErrorCode::InvalidArgument.as_i32()
        );

        let mut err_buf = FolioBuf::EMPTY;
        unsafe {
            assert_eq!(folio_rust_last_error_json(&mut err_buf), 0);
            assert!(!err_buf.ptr.is_null() && err_buf.len > 0);
            let err_json =
                std::str::from_utf8(std::slice::from_raw_parts(err_buf.ptr, err_buf.len))
                    .expect("valid utf-8");
            assert!(err_json.contains("invalid_argument"));
            folio_rust_buf_free(err_buf.ptr, err_buf.len, err_buf.cap);
        }

        assert_eq!(folio_rust_set_rayon_threads(2), 0);
        assert_eq!(folio_rust_trim_memory(2), 0);

        let mut info_buf = FolioBuf::EMPTY;
        unsafe {
            assert_eq!(folio_rust_get_engine_info_json(&mut info_buf), 0);
            let json = std::str::from_utf8(std::slice::from_raw_parts(info_buf.ptr, info_buf.len))
                .expect("valid utf-8");
            let parsed: folio_core::EngineInfo = serde_json::from_str(json).expect("valid json");
            assert_eq!(parsed.abi_version, FOLIO_RUST_ABI_VERSION);
            assert_eq!(parsed.rayon_max_threads, 2);
            assert!(parsed.memory_trim_count >= 1);
            folio_rust_buf_free(info_buf.ptr, info_buf.len, info_buf.cap);
        }

        unsafe {
            let tok = folio_rust_cancel_token_new();
            assert!(!tok.is_null());
            assert_eq!(folio_rust_cancel_token_is_cancelled(tok), 0);
            assert_eq!(folio_rust_cancel_token_cancel(tok), 0);
            assert_eq!(folio_rust_cancel_token_is_cancelled(tok), 1);
            folio_rust_cancel_token_free(tok);
        }

        let sample = "می\u{200C}خواهم 😀";
        let mut u16_len = 0usize;
        unsafe {
            assert_eq!(
                folio_rust_utf16_len(sample.as_ptr(), sample.len(), &mut u16_len),
                0
            );
        }
        assert_eq!(u16_len, sample.encode_utf16().count());
    }
}
