//! Parallel filesystem discovery, compiled `globset` exclusions, magic-byte MIME
//! sniffing, hardware-accelerated SHA-256 hashing, and native debounced folder watching.

pub mod exclusion;
pub mod hash;
pub mod mime;
pub mod scanner;
pub mod watcher;

pub use exclusion::{normalize_relative_path, ExclusionMatcher, ExclusionRule};
#[cfg(unix)]
pub use hash::sha256_raw_fd;
pub use hash::{hash_files_batch, sha256_bytes, sha256_file_path, BatchHashItem};
pub use mime::detect_mime_type;
pub use scanner::{scan_folder, ScannedFileEntry};
pub use watcher::{
    correlate_and_compact_events, FolderWatcher, RawWatchEvent, WatchBatchDto, WatchEventDto,
    WatchEventKind, WatchWarningDto, WatchWarningKind, WatcherConfig,
};
