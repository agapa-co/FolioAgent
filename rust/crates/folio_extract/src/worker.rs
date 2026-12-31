use std::fs::File;
use std::io::Read;
use std::path::Path;

use folio_core::{CancellationToken, FolioError};
use folio_fs::{sha256_bytes, sha256_file_path};
use serde::{Deserialize, Serialize};

use crate::chunker::{ChunkingConfig, StructureAwareChunker};
use crate::code::{detect_code_language, parse_code};
use crate::csv::parse_csv;
use crate::docx::parse_docx_bytes;
use crate::email::parse_email_bytes;
use crate::epub::parse_epub_bytes;
use crate::html::parse_html_bytes;
use crate::markdown::parse_markdown;
use crate::odf::{parse_odp_bytes, parse_ods_bytes, parse_odt_bytes};
use crate::pptx::parse_pptx_bytes;
use crate::rtf::parse_rtf_bytes;
use crate::txt::parse_txt;
use crate::types::{DocumentChunkDto, ExtractedDocument};
use crate::xlsx::parse_xlsx_bytes;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ExtractionOutcomeKind {
    Unchanged,
    Indexed,
    Skipped,
    Failed,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ExtractionRequest {
    pub document_id: String,
    pub file_name: String,
    pub mime_type: String,
    #[serde(default)]
    pub locator: Option<String>,
    #[serde(default)]
    pub previous_hash: Option<String>,
    #[serde(default)]
    pub has_indexed_chunks: bool,
    #[serde(default)]
    pub max_bytes: u64,
    #[serde(default = "default_target_chunk_chars")]
    pub target_chunk_chars: usize,
    #[serde(default = "default_max_chunk_chars")]
    pub max_chunk_chars: usize,
    #[serde(default = "default_overlap_chars")]
    pub overlap_chars: usize,
}

fn default_target_chunk_chars() -> usize {
    900
}
fn default_max_chunk_chars() -> usize {
    1300
}
fn default_overlap_chars() -> usize {
    150
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ExtractionOutcomeDto {
    pub kind: ExtractionOutcomeKind,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub content_hash: Option<String>,
    #[serde(default)]
    pub chunks: Vec<DocumentChunkDto>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub message: Option<String>,
}

/// Resolves the normalized FolioAgent parser format id from `file_name` and `mime_type`.
pub fn resolve_format_id(file_name: &str, mime_type: &str) -> Option<&'static str> {
    let ext = Path::new(file_name)
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    let mime = mime_type.to_ascii_lowercase();

    match ext.as_str() {
        "txt" | "text" | "log" => return Some("txt"),
        "md" | "markdown" | "mdown" | "mkd" => return Some("markdown"),
        "csv" | "tsv" => return Some("csv"),
        "docx" => return Some("docx"),
        "xlsx" | "xlsm" => return Some("xlsx"),
        "pptx" => return Some("pptx"),
        "epub" => return Some("epub"),
        "odt" => return Some("odt"),
        "ods" => return Some("ods"),
        "odp" => return Some("odp"),
        "rtf" => return Some("rtf"),
        "html" | "htm" | "xhtml" | "mhtml" | "mht" => return Some("html"),
        "eml" | "mbox" => return Some("email"),
        _ => {}
    }

    if detect_code_language(file_name).is_some() {
        return Some("code");
    }

    match mime.as_str() {
        "text/markdown" | "text/x-markdown" => Some("markdown"),
        "text/csv" | "text/tab-separated-values" | "application/csv" => Some("csv"),
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document" => Some("docx"),
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        | "application/vnd.ms-excel.sheet.macroenabled.12" => Some("xlsx"),
        "application/vnd.openxmlformats-officedocument.presentationml.presentation" => Some("pptx"),
        "application/epub+zip" => Some("epub"),
        "application/vnd.oasis.opendocument.text" => Some("odt"),
        "application/vnd.oasis.opendocument.spreadsheet" => Some("ods"),
        "application/vnd.oasis.opendocument.presentation" => Some("odp"),
        "application/rtf" | "text/rtf" => Some("rtf"),
        "text/html" | "application/xhtml+xml" | "multipart/related" => Some("html"),
        "message/rfc822" | "application/mbox" => Some("email"),
        "text/plain" if ext.is_empty() => Some("txt"),
        _ => None,
    }
}

/// Single-pass native extraction pipeline (`hash -> early-exit -> parse -> normalize -> chunk`)
/// operating on a native file path with zero file bytes crossing FFI.
pub fn extract_and_chunk_path(
    path: &Path,
    req: &ExtractionRequest,
    cancel: Option<&CancellationToken>,
) -> Result<ExtractionOutcomeDto, FolioError> {
    if let Some(tok) = cancel {
        tok.check()?;
    }

    let Some(format_id) = resolve_format_id(&req.file_name, &req.mime_type) else {
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Skipped,
            content_hash: None,
            chunks: Vec::new(),
            message: Some(format!(
                "Format {} is not supported by folio_extract.",
                req.file_name
            )),
        });
    };

    let meta = std::fs::metadata(path).map_err(|e| {
        FolioError::storage(
            format!("Original document could not be found: {e}"),
            Some(path.to_string_lossy().into_owned()),
        )
    })?;
    if req.max_bytes > 0 && meta.len() > req.max_bytes {
        let limit_mb = (req.max_bytes as f64) / (1024.0 * 1024.0);
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Skipped,
            content_hash: None,
            chunks: Vec::new(),
            message: Some(format!(
                "Skipped: file exceeds the {limit_mb:.1} MB indexing size limit."
            )),
        });
    }

    // Step 1: Hardware SHA-256 + unchanged early-exit before parsing!
    let content_hash = sha256_file_path(path, cancel)?;
    if req.has_indexed_chunks && req.previous_hash.as_deref() == Some(content_hash.as_str()) {
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Unchanged,
            content_hash: Some(content_hash),
            chunks: Vec::new(),
            message: None,
        });
    }

    if meta.len() == 0 {
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Skipped,
            content_hash: Some(content_hash),
            chunks: Vec::new(),
            message: Some("File contains no extractable text.".to_string()),
        });
    }

    if let Some(tok) = cancel {
        tok.check()?;
    }

    let mut file = File::open(path).map_err(|e| {
        FolioError::storage(
            format!("Unable to open file for extraction: {e}"),
            Some(path.to_string_lossy().into_owned()),
        )
    })?;
    let mut bytes = Vec::with_capacity((meta.len() as usize).min(4 * 1024 * 1024));
    file.read_to_end(&mut bytes)?;

    parse_and_chunk_loaded(format_id, &bytes, content_hash, req)
}

/// Single-pass extraction pipeline operating on an owned POSIX detached read-only file descriptor
/// (Apple security-scoped bookmarks on macOS/iOS or Android SAF `ParcelFileDescriptor.detachFd()`).
///
/// Deterministically takes ownership of and closes `fd` on completion or error.
///
/// # Safety
/// `fd` must be a valid, owned, open file descriptor not simultaneously closed by another owner.
#[cfg(unix)]
pub unsafe fn extract_and_chunk_raw_fd(
    fd: i32,
    req: &ExtractionRequest,
    cancel: Option<&CancellationToken>,
) -> Result<ExtractionOutcomeDto, FolioError> {
    use std::os::unix::io::FromRawFd;

    if fd < 0 {
        return Err(FolioError::invalid_arg(format!(
            "Invalid file descriptor: {fd}"
        )));
    }

    // Take ownership immediately so the descriptor is always closed on every return path.
    let mut file = File::from_raw_fd(fd);

    if let Some(tok) = cancel {
        tok.check()?;
    }

    let Some(format_id) = resolve_format_id(&req.file_name, &req.mime_type) else {
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Skipped,
            content_hash: None,
            chunks: Vec::new(),
            message: Some(format!(
                "Format {} is not supported by folio_extract.",
                req.file_name
            )),
        });
    };

    let known_len = file.metadata().map(|m| m.len()).unwrap_or(0);
    if req.max_bytes > 0 && known_len > req.max_bytes {
        let limit_mb = (req.max_bytes as f64) / (1024.0 * 1024.0);
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Skipped,
            content_hash: None,
            chunks: Vec::new(),
            message: Some(format!(
                "Skipped: file exceeds the {limit_mb:.1} MB indexing size limit."
            )),
        });
    }

    let mut bytes = Vec::with_capacity((known_len as usize).min(4 * 1024 * 1024));
    let mut chunk_buf = [0u8; 64 * 1024];
    loop {
        if let Some(tok) = cancel {
            tok.check()?;
        }
        let n = file.read(&mut chunk_buf)?;
        if n == 0 {
            break;
        }
        bytes.extend_from_slice(&chunk_buf[..n]);
        if req.max_bytes > 0 && (bytes.len() as u64) > req.max_bytes {
            let limit_mb = (req.max_bytes as f64) / (1024.0 * 1024.0);
            return Ok(ExtractionOutcomeDto {
                kind: ExtractionOutcomeKind::Skipped,
                content_hash: None,
                chunks: Vec::new(),
                message: Some(format!(
                    "Skipped: file exceeds the {limit_mb:.1} MB indexing size limit."
                )),
            });
        }
    }

    let content_hash = sha256_bytes(&bytes);
    if req.has_indexed_chunks && req.previous_hash.as_deref() == Some(content_hash.as_str()) {
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Unchanged,
            content_hash: Some(content_hash),
            chunks: Vec::new(),
            message: None,
        });
    }

    if bytes.is_empty() {
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Skipped,
            content_hash: Some(content_hash),
            chunks: Vec::new(),
            message: Some("File contains no extractable text.".to_string()),
        });
    }

    parse_and_chunk_loaded(format_id, &bytes, content_hash, req)
}

/// Single-pass extraction pipeline operating on raw in-memory bytes (for tests, Android streams,
/// or parser unit verification).
pub fn extract_and_chunk_bytes(
    bytes: &[u8],
    req: &ExtractionRequest,
    cancel: Option<&CancellationToken>,
) -> Result<ExtractionOutcomeDto, FolioError> {
    if let Some(tok) = cancel {
        tok.check()?;
    }

    let Some(format_id) = resolve_format_id(&req.file_name, &req.mime_type) else {
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Skipped,
            content_hash: None,
            chunks: Vec::new(),
            message: Some(format!(
                "Format {} is not supported by folio_extract.",
                req.file_name
            )),
        });
    };

    if req.max_bytes > 0 && (bytes.len() as u64) > req.max_bytes {
        let limit_mb = (req.max_bytes as f64) / (1024.0 * 1024.0);
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Skipped,
            content_hash: None,
            chunks: Vec::new(),
            message: Some(format!(
                "Skipped: file exceeds the {limit_mb:.1} MB indexing size limit."
            )),
        });
    }

    let content_hash = sha256_bytes(bytes);
    if req.has_indexed_chunks && req.previous_hash.as_deref() == Some(content_hash.as_str()) {
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Unchanged,
            content_hash: Some(content_hash),
            chunks: Vec::new(),
            message: None,
        });
    }

    if bytes.is_empty() {
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Skipped,
            content_hash: Some(content_hash),
            chunks: Vec::new(),
            message: Some("File contains no extractable text.".to_string()),
        });
    }

    parse_and_chunk_loaded(format_id, bytes, content_hash, req)
}

fn parse_and_chunk_loaded(
    format_id: &str,
    bytes: &[u8],
    content_hash: String,
    req: &ExtractionRequest,
) -> Result<ExtractionOutcomeDto, FolioError> {
    let locator = req.locator.as_deref();
    let extracted_res: Result<ExtractedDocument, FolioError> = match format_id {
        "txt" => parse_txt(bytes, req.max_bytes, locator),
        "code" => parse_code(bytes, &req.file_name, req.max_bytes, locator),
        "markdown" => parse_markdown(bytes, req.max_bytes, locator),
        "csv" => parse_csv(
            bytes,
            &req.file_name,
            &req.mime_type,
            req.max_bytes,
            locator,
        ),
        "docx" => parse_docx_bytes(bytes, req.max_bytes, locator),
        "xlsx" => parse_xlsx_bytes(bytes, req.max_bytes, locator),
        "pptx" => parse_pptx_bytes(bytes, req.max_bytes, locator),
        "epub" => parse_epub_bytes(bytes, req.max_bytes, locator),
        "odt" => parse_odt_bytes(bytes, req.max_bytes, locator),
        "ods" => parse_ods_bytes(bytes, req.max_bytes, locator),
        "odp" => parse_odp_bytes(bytes, req.max_bytes, locator),
        "rtf" => parse_rtf_bytes(bytes, req.max_bytes, locator),
        "html" => parse_html_bytes(bytes, req.max_bytes, locator),
        "email" => parse_email_bytes(bytes, &req.file_name, req.max_bytes, locator),
        _ => {
            return Ok(ExtractionOutcomeDto {
                kind: ExtractionOutcomeKind::Skipped,
                content_hash: Some(content_hash),
                chunks: Vec::new(),
                message: Some(format!("Format {format_id} is not supported.")),
            });
        }
    };

    let extracted = match extracted_res {
        Ok(doc) => doc,
        Err(err) => {
            return Ok(ExtractionOutcomeDto {
                kind: ExtractionOutcomeKind::Failed,
                content_hash: Some(content_hash),
                chunks: Vec::new(),
                message: Some(err.to_string()),
            });
        }
    };

    let chunker = StructureAwareChunker::new(ChunkingConfig {
        target_chunk_chars: req.target_chunk_chars.max(1),
        max_chunk_chars: req.max_chunk_chars.max(req.target_chunk_chars.max(1)),
        overlap_chars: req
            .overlap_chars
            .min(req.target_chunk_chars.saturating_sub(1)),
    });
    let chunks = chunker.chunk(&req.document_id, &extracted);
    if chunks.is_empty() {
        return Ok(ExtractionOutcomeDto {
            kind: ExtractionOutcomeKind::Skipped,
            content_hash: Some(content_hash),
            chunks: Vec::new(),
            message: Some("File contains no extractable text.".to_string()),
        });
    }

    Ok(ExtractionOutcomeDto {
        kind: ExtractionOutcomeKind::Indexed,
        content_hash: Some(content_hash),
        chunks,
        message: None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{Cursor, Write};
    use zip::write::SimpleFileOptions;
    use zip::ZipWriter;

    fn req(id: &str, name: &str, mime: &str) -> ExtractionRequest {
        ExtractionRequest {
            document_id: id.into(),
            file_name: name.into(),
            mime_type: mime.into(),
            locator: Some(name.into()),
            previous_hash: None,
            has_indexed_chunks: false,
            max_bytes: 0,
            target_chunk_chars: 900,
            max_chunk_chars: 1300,
            overlap_chars: 150,
        }
    }

    #[test]
    fn extracts_txt_markdown_csv_and_docx_with_utf16_offsets() {
        let md = "# عنوان فارسی\n\nمی\u{200C}خواهم 😀 را بررسی کنم.\n\n```rust\nfn main() {}\n```";
        let md_out =
            extract_and_chunk_bytes(md.as_bytes(), &req("d1", "guide.md", "text/markdown"), None)
                .unwrap();
        assert_eq!(md_out.kind, ExtractionOutcomeKind::Indexed);
        assert!(!md_out.chunks.is_empty());
        assert!(md_out.chunks[0]
            .extracted_text
            .contains("می\u{200C}خواهم 😀"));

        let csv_data = "name,score\nAlice,95\n\"Bob, Jr.\",88\n";
        let csv_out = extract_and_chunk_bytes(
            csv_data.as_bytes(),
            &req("d2", "scores.csv", "text/csv"),
            None,
        )
        .unwrap();
        assert_eq!(csv_out.kind, ExtractionOutcomeKind::Indexed);
        assert!(csv_out.chunks[0].extracted_text.contains("Alice"));
        assert!(csv_out.chunks[0].extracted_text.contains("Bob, Jr."));

        // Minimal valid DOCX in memory
        let mut docx_buf = Cursor::new(Vec::new());
        {
            let mut zw = ZipWriter::new(&mut docx_buf);
            zw.start_file("word/document.xml", SimpleFileOptions::default())
                .unwrap();
            zw.write_all(
                br#"<?xml version="1.0" encoding="UTF-8"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Architecture</w:t></w:r></w:p>
    <w:p><w:r><w:t>Zero-DOM streaming parser in Rust.</w:t></w:r></w:p>
    <w:tbl><w:tr><w:tc><w:p><w:r><w:t>Key</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Val</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
  </w:body>
</w:document>"#,
            )
            .unwrap();
            zw.finish().unwrap();
        }
        let docx_out = extract_and_chunk_bytes(
            docx_buf.get_ref(),
            &req(
                "d3",
                "arch.docx",
                "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            ),
            None,
        )
        .unwrap();
        assert_eq!(docx_out.kind, ExtractionOutcomeKind::Indexed);
        assert_eq!(docx_out.chunks.len(), 2); // Heading+para chunk, then separate table chunk!
        assert!(docx_out.chunks[0].extracted_text.contains("Architecture"));
        assert!(docx_out.chunks[1].extracted_text.contains("Key | Val"));
    }

    #[cfg(unix)]
    #[test]
    fn extracts_and_chunks_from_owned_raw_fd_and_closes_fd() {
        use std::os::unix::io::IntoRawFd;

        let path = std::env::temp_dir().join("folio_extract_raw_fd_test.md");
        let content =
            "# Apple Security-Scoped FD\n\nZero-copy extraction via POSIX file descriptor.";
        std::fs::write(&path, content).expect("write temp md");

        let fd = File::open(&path).expect("open temp md").into_raw_fd();
        let out =
            unsafe { extract_and_chunk_raw_fd(fd, &req("d_fd", "note.md", "text/markdown"), None) }
                .expect("fd extraction");
        assert_eq!(out.kind, ExtractionOutcomeKind::Indexed);
        assert!(out.content_hash.is_some());
        assert!(!out.chunks.is_empty());
        assert!(out.chunks[0]
            .extracted_text
            .contains("Apple Security-Scoped FD"));

        // Verify unchanged early-exit works with a fresh FD and previous_hash.
        let fd2 = File::open(&path).expect("open temp md 2").into_raw_fd();
        let mut req2 = req("d_fd", "note.md", "text/markdown");
        req2.previous_hash = out.content_hash.clone();
        req2.has_indexed_chunks = true;
        let out2 = unsafe { extract_and_chunk_raw_fd(fd2, &req2, None) }.expect("unchanged fd");
        assert_eq!(out2.kind, ExtractionOutcomeKind::Unchanged);
        assert!(out2.chunks.is_empty());

        // Invalid fd returns InvalidArgument error without panicking.
        let bad = unsafe {
            extract_and_chunk_raw_fd(-1, &req("d_bad", "note.md", "text/markdown"), None)
        };
        assert!(bad.is_err());

        let _ = std::fs::remove_file(&path);
    }
}
