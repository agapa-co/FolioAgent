use encoding_rs::WINDOWS_1252;
use folio_core::FolioError;

/// Decoded text with detected encoding label (matches Dart `DecodedTextResult`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DecodedText {
    pub text: String,
    pub encoding: String,
}

/// Fast O(log N) **UTF-16 code-unit offset** -> 1-based line number lookup table.
///
/// Mirrors Dart `LineOffsetIndex` so `lineStart`/`lineEnd` match 1:1.
#[derive(Debug, Clone)]
pub struct LineOffsetIndex {
    pub line_starts_u16: Vec<usize>,
}

impl LineOffsetIndex {
    pub fn build(text: &str) -> Self {
        let mut starts = vec![0usize];
        let mut u16_pos = 0usize;
        let mut chars = text.chars().peekable();
        while let Some(ch) = chars.next() {
            if ch == '\n' {
                u16_pos += 1;
                starts.push(u16_pos);
            } else if ch == '\r' {
                u16_pos += 1;
                if chars.peek() == Some(&'\n') {
                    chars.next();
                    u16_pos += 1;
                }
                starts.push(u16_pos);
            } else {
                u16_pos += ch.len_utf16();
            }
        }
        Self {
            line_starts_u16: starts,
        }
    }

    pub fn line_count(&self) -> usize {
        self.line_starts_u16.len()
    }

    /// Returns the 1-based line number containing UTF-16 code-unit `offset`.
    pub fn line_number_at(&self, u16_offset: usize) -> i32 {
        if u16_offset == 0 {
            return 1;
        }
        let idx = self
            .line_starts_u16
            .partition_point(|&start| start <= u16_offset)
            .saturating_sub(1);
        (idx + 1).clamp(1, self.line_starts_u16.len()) as i32
    }
}

/// Decodes raw bytes with exact parity to Dart `decodeDocumentText`:
/// 1. Enforces `max_bytes` (when `> 0`)
/// 2. Detects UTF-8 BOM, UTF-16LE BOM, UTF-16BE BOM
/// 3. Rejects binary NUL bytes and excessive control bytes (> 5%)
/// 4. Decodes strict UTF-8, falling back to Windows-1252 via `encoding_rs`
pub fn decode_document_text(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
    format: Option<&str>,
) -> Result<DecodedText, FolioError> {
    let loc = locator.map(|s| s.to_string());
    let fmt = format.map(|s| s.to_string());

    if max_bytes > 0 && (bytes.len() as u64) > max_bytes {
        let limit_mb = (max_bytes as f64) / (1024.0 * 1024.0);
        return Err(FolioError::parse(
            format!("File exceeds the {limit_mb:.1} MB plain-text size limit."),
            loc,
            fmt,
        ));
    }

    if bytes.is_empty() {
        return Ok(DecodedText {
            text: String::new(),
            encoding: "utf-8".to_string(),
        });
    }

    // 1. UTF-8 BOM (EF BB BF)
    if bytes.len() >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
        let payload = &bytes[3..];
        assert_not_binary_bytes(payload, locator, format)?;
        let text = match std::str::from_utf8(payload) {
            Ok(s) => s.to_string(),
            Err(_) => String::from_utf8_lossy(payload).into_owned(),
        };
        return Ok(DecodedText {
            text,
            encoding: "utf-8-bom".to_string(),
        });
    }

    // 2. UTF-16 LE BOM (FF FE)
    if bytes.len() >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE {
        return Ok(DecodedText {
            text: decode_utf16(&bytes[2..], true),
            encoding: "utf-16le".to_string(),
        });
    }

    // 3. UTF-16 BE BOM (FE FF)
    if bytes.len() >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF {
        return Ok(DecodedText {
            text: decode_utf16(&bytes[2..], false),
            encoding: "utf-16be".to_string(),
        });
    }

    // Reject obvious binary files.
    assert_not_binary_bytes(bytes, locator, format)?;

    // 4. Strict UTF-8
    if let Ok(s) = std::str::from_utf8(bytes) {
        return Ok(DecodedText {
            text: s.to_string(),
            encoding: "utf-8".to_string(),
        });
    }

    // 5. Fallback to Windows-1252
    let (decoded, _, _) = WINDOWS_1252.decode(bytes);
    Ok(DecodedText {
        text: decoded.into_owned(),
        encoding: "windows-1252".to_string(),
    })
}

fn assert_not_binary_bytes(
    bytes: &[u8],
    locator: Option<&str>,
    format: Option<&str>,
) -> Result<(), FolioError> {
    let sample_len = bytes.len().min(8192);
    if sample_len == 0 {
        return Ok(());
    }
    let mut control_bytes = 0usize;
    for &b in &bytes[..sample_len] {
        if b == 0x00 {
            return Err(FolioError::parse(
                "File contains binary null bytes and cannot be parsed as plain text.",
                locator.map(|s| s.to_string()),
                format.map(|s| s.to_string()),
            ));
        }
        if b < 0x09 || (b > 0x0D && b < 0x20) {
            control_bytes += 1;
        }
    }
    if control_bytes > 4 && (control_bytes as f64 / sample_len as f64) > 0.05 {
        return Err(FolioError::parse(
            "File appears to contain binary data rather than readable text.",
            locator.map(|s| s.to_string()),
            format.map(|s| s.to_string()),
        ));
    }
    Ok(())
}

fn decode_utf16(bytes: &[u8], little_endian: bool) -> String {
    let pair_count = bytes.len() / 2;
    let mut units = Vec::with_capacity(pair_count);
    for i in 0..pair_count {
        let idx = i * 2;
        let u = if little_endian {
            u16::from_le_bytes([bytes[idx], bytes[idx + 1]])
        } else {
            u16::from_be_bytes([bytes[idx], bytes[idx + 1]])
        };
        units.push(u);
    }
    String::from_utf16_lossy(&units)
}
