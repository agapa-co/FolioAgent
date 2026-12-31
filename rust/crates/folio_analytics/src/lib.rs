//! `folio_analytics` — Rust analytics, diff, deduplication, index bundle, and secret redaction engine.
//!
//! - Uncapped Myers/Patience two-level document diff (`diff`) removing the 450-paragraph / 1,800-word cap.
//! - Multi-tier `rayon`-parallel duplicate detection (`duplicates`) with sorted `Vec<u64>` k-shingles,
//!   128-lane MinHash + 32×4 LSH banding, exact Jaccard/Containment verification, and SIMD semantic clustering.
//! - Streaming `.folioindex.zip` inspect/extract/pack and parallel SHA-256 verification (`index_bundle`).
//! - Linear-time DFA `SecretRedactor` (`redactor`) with zero ReDoS exposure.

pub mod diff;
pub mod duplicates;
pub mod graph;
pub mod index_bundle;
pub mod redactor;
pub mod sync_crypto;
