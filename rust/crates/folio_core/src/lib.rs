//! Core primitives shared across all FolioAgent Rust engine crates.
//!
//! Provides:
//! - Typed [`FolioError`] and numeric [`FolioErrorCode`] with thread-local FFI error transport.
//! - Panic-isolated [`ffi_guard::ffi_catch`] guaranteeing zero unwinding across C ABI boundaries.
//! - Cooperative [`CancellationToken`] for instant abort of scans, hashing, parsing, and analytics.
//! - [`Utf16OffsetMapper`] enforcing 1:1 UTF-8 byte <-> UTF-16 code-unit offset parity with Dart.
//! - Bounded [`runtime`] `rayon` thread-pool controller and memory-pressure trim registry.

pub mod cancel;
pub mod error;
pub mod ffi_guard;
pub mod runtime;
pub mod utf16;

pub use cancel::CancellationToken;
pub use error::{
    clear_last_error, last_error_payload, set_last_error, ErrorPayload, FolioError, FolioErrorCode,
};
pub use runtime::{
    detect_simd_features, engine_info, install_in_pool, register_trim_hook, set_max_threads,
    trim_memory, EngineInfo, MemoryPressureLevel,
};
pub use utf16::{count_utf16_units, Utf16OffsetMapper};
