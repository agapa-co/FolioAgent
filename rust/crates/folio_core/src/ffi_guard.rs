use std::any::Any;
use std::panic::{catch_unwind, AssertUnwindSafe};

use crate::error::{clear_last_error, set_last_error, FolioError, FolioErrorCode};

/// Executes a fallible FFI body inside [`std::panic::catch_unwind`], ensuring no Rust panic
/// ever unwinds across the C ABI boundary.
///
/// On `Ok(())`, clears the thread-local error slot and returns `0` (`FolioErrorCode::Ok`).
/// On `Err(err)` or a caught panic, records a structured [`ErrorPayload`](crate::ErrorPayload)
/// in thread-local storage and returns the non-zero numeric [`FolioErrorCode`].
pub fn ffi_catch<F>(f: F) -> i32
where
    F: FnOnce() -> Result<(), FolioError>,
{
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(())) => {
            clear_last_error();
            FolioErrorCode::Ok.as_i32()
        }
        Ok(Err(err)) => {
            let code = err.code().as_i32();
            set_last_error(&err);
            code
        }
        Err(panic_payload) => {
            let err = FolioError::InternalPanic {
                message: extract_panic_message(panic_payload),
            };
            let code = err.code().as_i32();
            set_last_error(&err);
            code
        }
    }
}

/// Executes a closure returning a value `T` inside [`std::panic::catch_unwind`].
/// If it fails or panics, records the error in thread-local storage and returns `fallback`.
pub fn ffi_catch_or<T, F>(fallback: T, f: F) -> T
where
    F: FnOnce() -> Result<T, FolioError>,
{
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(value)) => {
            clear_last_error();
            value
        }
        Ok(Err(err)) => {
            set_last_error(&err);
            fallback
        }
        Err(panic_payload) => {
            let err = FolioError::InternalPanic {
                message: extract_panic_message(panic_payload),
            };
            set_last_error(&err);
            fallback
        }
    }
}

fn extract_panic_message(payload: Box<dyn Any + Send>) -> String {
    if let Some(msg) = payload.downcast_ref::<&str>() {
        (*msg).to_string()
    } else if let Some(msg) = payload.downcast_ref::<String>() {
        msg.clone()
    } else {
        "unknown panic payload".to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::error::last_error_payload;

    #[test]
    fn ffi_catch_traps_string_panic_without_unwinding() {
        let code = ffi_catch(|| {
            panic!("synthetic panic for ABI isolation test");
        });
        assert_eq!(code, FolioErrorCode::InternalPanic.as_i32());
        let payload = last_error_payload().expect("panic payload captured");
        assert_eq!(payload.kind, "internal_panic");
        assert!(payload.message.contains("synthetic panic"));
    }

    #[test]
    fn ffi_catch_clears_error_on_success() {
        let _ = ffi_catch(|| Err(FolioError::invalid_arg("bad input")));
        assert!(last_error_payload().is_some());

        let code = ffi_catch(|| Ok(()));
        assert_eq!(code, FolioErrorCode::Ok.as_i32());
        assert!(last_error_payload().is_none());
    }
}
