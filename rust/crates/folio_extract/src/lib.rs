//! Security-hardened streaming document parsers (`SafeZip`, `TXT`, `Markdown`, `CSV`,
//! `DOCX`, `XLSX`, `PPTX`, `EPUB`), single-pass UTF-16-preserving `TextNormalizer`,
//! `StructureAwareChunker`, and unified single-pass `extract_and_chunk` worker.

pub mod audio;
pub mod chunker;
pub mod code;
pub mod csv;
pub mod decoding;
pub mod docx;
pub mod email;
pub mod epub;
pub mod html;
pub mod markdown;
pub mod normalizer;
pub mod odf;
pub mod pptx;
pub mod rtf;
pub mod safe_zip;
pub mod txt;
pub mod types;
pub mod worker;
pub mod xlsx;

pub use chunker::{ChunkingConfig, StructureAwareChunker};
pub use decoding::{decode_document_text, DecodedText, LineOffsetIndex};
pub use normalizer::{NormalizedText, TextNormalizer};
pub use safe_zip::SafeZipArchive;
pub use types::{DocumentChunkDto, ExtractedBlock, ExtractedBlockType, ExtractedDocument};
#[cfg(unix)]
pub use worker::extract_and_chunk_raw_fd;
pub use worker::{
    extract_and_chunk_bytes, extract_and_chunk_path, ExtractionOutcomeDto, ExtractionOutcomeKind,
    ExtractionRequest,
};
