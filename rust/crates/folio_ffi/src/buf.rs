use std::ptr;

use folio_core::FolioError;

/// FFI-owned byte buffer passed from Rust to Dart and released via `folio_rust_buf_free`.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct FolioBuf {
    pub ptr: *mut u8,
    pub len: usize,
    pub cap: usize,
}

impl FolioBuf {
    pub const EMPTY: Self = Self {
        ptr: ptr::null_mut(),
        len: 0,
        cap: 0,
    };

    /// Transfers ownership of `vec` into a raw [`FolioBuf`].
    pub fn from_vec(mut vec: Vec<u8>) -> Self {
        let len = vec.len();
        let cap = vec.capacity();
        let ptr = vec.as_mut_ptr();
        std::mem::forget(vec);
        Self { ptr, len, cap }
    }

    /// Serializes `value` to UTF-8 JSON and transfers ownership into a [`FolioBuf`].
    pub fn from_json<T: serde::Serialize>(value: &T) -> Result<Self, FolioError> {
        let bytes = serde_json::to_vec(value)
            .map_err(|e| FolioError::invalid_arg(format!("JSON serialization failed: {e}")))?;
        Ok(Self::from_vec(bytes))
    }

    /// Reclaims a [`FolioBuf`] previously created by [`Self::from_vec`].
    ///
    /// # Safety
    /// Must only be called once on a buffer allocated by [`Self::from_vec`] (or an empty buffer).
    pub unsafe fn free(ptr: *mut u8, len: usize, cap: usize) {
        if ptr.is_null() || cap == 0 {
            return;
        }
        drop(Vec::from_raw_parts(ptr, len, cap));
    }
}

/// Safely reads a UTF-8 string slice from an FFI pointer + byte length.
///
/// # Safety
/// `ptr` must be valid for `len` bytes if `len > 0`.
pub unsafe fn slice_to_str<'a>(ptr: *const u8, len: usize) -> Result<&'a str, FolioError> {
    if len == 0 {
        return Ok("");
    }
    if ptr.is_null() {
        return Err(FolioError::invalid_arg(
            "Null UTF-8 pointer with non-zero length",
        ));
    }
    let bytes = std::slice::from_raw_parts(ptr, len);
    std::str::from_utf8(bytes)
        .map_err(|e| FolioError::invalid_arg(format!("Invalid UTF-8 input: {e}")))
}

/// Writes `buf` into out-parameter pointers after validating non-null output targets.
///
/// # Safety
/// `out` must point to valid writable memory for a [`FolioBuf`].
pub unsafe fn write_out_buf(out: *mut FolioBuf, buf: FolioBuf) -> Result<(), FolioError> {
    if out.is_null() {
        FolioBuf::free(buf.ptr, buf.len, buf.cap);
        return Err(FolioError::invalid_arg("Null out_buf pointer"));
    }
    *out = buf;
    Ok(())
}
