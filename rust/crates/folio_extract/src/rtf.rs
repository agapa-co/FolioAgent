use folio_core::FolioError;
use serde_json::{Map, Value};

use crate::types::{ExtractedBlock, ExtractedBlockType, ExtractedDocument};

const SKIP_DESTINATIONS: &[&str] = &[
    "fonttbl",
    "colortbl",
    "stylesheet",
    "info",
    "pict",
    "object",
    "header",
    "footer",
    "headerl",
    "headerr",
    "headerf",
    "footerl",
    "footerr",
    "footerf",
    "listtable",
    "listoverridetable",
    "revtbl",
    "rsidtbl",
    "datastore",
    "themedata",
    "colorschememapping",
    "latentstyles",
];

/// Linear-time streaming RTF tokenizer with exact UTF-16 offset preservation.
pub fn parse_rtf_bytes(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    if max_bytes > 0 && (bytes.len() as u64) > max_bytes {
        return Err(FolioError::parse(
            "RTF document exceeds maximum allowed size.",
            locator.map(String::from),
            Some("rtf".into()),
        ));
    }

    let mut plain = String::with_capacity(bytes.len() / 2);
    let mut i = 0;
    let len = bytes.len();
    let mut skip_depth: usize = 0;
    let mut depth: usize = 0;
    let mut uc_skip: usize = 1;
    let mut uc_stack: Vec<usize> = Vec::new();
    let mut ignorable_next = false;

    while i < len {
        let b = bytes[i];
        match b {
            b'{' => {
                depth += 1;
                uc_stack.push(uc_skip);
                i += 1;
            }
            b'}' => {
                if skip_depth > 0 && depth == skip_depth {
                    skip_depth = 0;
                }
                depth = depth.saturating_sub(1);
                uc_skip = uc_stack.pop().unwrap_or(1);
                ignorable_next = false;
                i += 1;
            }
            b'\r' | b'\n' => {
                i += 1;
            }
            b'\\' => {
                i += 1;
                if i >= len {
                    break;
                }
                let next = bytes[i];
                if next == b'*' {
                    ignorable_next = true;
                    i += 1;
                    continue;
                }
                if next == b'\\' || next == b'{' || next == b'}' {
                    if skip_depth == 0 {
                        plain.push(next as char);
                    }
                    i += 1;
                    continue;
                }
                if next == b'~' {
                    if skip_depth == 0 {
                        plain.push('\u{00A0}');
                    }
                    i += 1;
                    continue;
                }
                if next == b'_' {
                    if skip_depth == 0 {
                        plain.push('-');
                    }
                    i += 1;
                    continue;
                }
                if next == b'\'' {
                    // Hex escape \'xx (Windows-1252 / Latin-1)
                    if i + 2 < len {
                        if let (Some(hi), Some(lo)) = (hex_val(bytes[i + 1]), hex_val(bytes[i + 2]))
                        {
                            let code = (hi << 4) | lo;
                            if skip_depth == 0 {
                                plain.push(win1252_char(code));
                            }
                        }
                        i += 3;
                    } else {
                        i += 1;
                    }
                    continue;
                }
                if next == b'\r' || next == b'\n' {
                    if skip_depth == 0 {
                        plain.push('\n');
                    }
                    i += 1;
                    continue;
                }

                // Read control word `[a-zA-Z]+` and optional signed numeric parameter
                let word_start = i;
                while i < len && bytes[i].is_ascii_alphabetic() {
                    i += 1;
                }
                let word = std::str::from_utf8(&bytes[word_start..i]).unwrap_or("");
                let mut sign: i32 = 1;
                if i < len && bytes[i] == b'-' {
                    sign = -1;
                    i += 1;
                }
                let num_start = i;
                while i < len && bytes[i].is_ascii_digit() {
                    i += 1;
                }
                let param: Option<i32> = if i > num_start {
                    std::str::from_utf8(&bytes[num_start..i])
                        .ok()
                        .and_then(|s| s.parse::<i32>().ok())
                        .map(|n| n * sign)
                } else {
                    None
                };
                if i < len && bytes[i] == b' ' {
                    i += 1;
                }

                if skip_depth == 0 && (ignorable_next || SKIP_DESTINATIONS.contains(&word)) {
                    skip_depth = depth;
                    ignorable_next = false;
                    continue;
                }
                ignorable_next = false;

                if skip_depth > 0 {
                    continue;
                }

                match word {
                    "par" | "line" | "row" => plain.push('\n'),
                    "tab" | "cell" => plain.push('\t'),
                    "emdash" => plain.push('\u{2014}'),
                    "endash" => plain.push('\u{2013}'),
                    "lquote" => plain.push('\u{2018}'),
                    "rquote" => plain.push('\u{2019}'),
                    "ldblquote" => plain.push('\u{201C}'),
                    "rdblquote" => plain.push('\u{201D}'),
                    "bullet" => plain.push('\u{2022}'),
                    "uc" => {
                        if let Some(n) = param {
                            uc_skip = n.clamp(0, 8) as usize;
                        }
                    }
                    "u" => {
                        if let Some(n) = param {
                            let code = if n < 0 { (n + 65536) as u32 } else { n as u32 };
                            if let Some(ch) = char::from_u32(code) {
                                plain.push(ch);
                            }
                            // Skip uc_skip fallback replacement chars
                            let mut skipped = 0;
                            while skipped < uc_skip && i < len {
                                if bytes[i] == b'\\' && i + 3 < len && bytes[i + 1] == b'\'' {
                                    i += 4;
                                } else {
                                    i += 1;
                                }
                                skipped += 1;
                            }
                        }
                    }
                    _ => {}
                }
            }
            _ => {
                if skip_depth == 0 {
                    plain.push(win1252_char(b));
                }
                i += 1;
            }
        }
    }

    let mut raw_text = String::new();
    let mut utf16_cursor: usize = 0;
    let mut blocks = Vec::new();
    let mut para_index: i32 = 0;

    for raw_line in plain.split('\n') {
        let trimmed = raw_line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if !raw_text.is_empty() {
            raw_text.push_str("\n\n");
            utf16_cursor += 2;
        }
        let start = utf16_cursor;
        utf16_cursor += trimmed.encode_utf16().count();
        raw_text.push_str(trimmed);

        let mut meta = Map::new();
        meta.insert("kind".into(), Value::String("rtf".into()));
        meta.insert("paragraphIndex".into(), Value::from(para_index));
        meta.insert(
            "paragraphId".into(),
            Value::String(format!("p-{para_index}")),
        );
        blocks.push(ExtractedBlock {
            block_type: ExtractedBlockType::Paragraph,
            text: trimmed.to_string(),
            start_offset: start,
            end_offset: utf16_cursor,
            page_number: None,
            heading: None,
            heading_level: None,
            line_start: None,
            line_end: None,
            location_metadata: meta,
        });
        para_index += 1;
    }

    Ok(ExtractedDocument {
        raw_text,
        format: "rtf".into(),
        encoding: "rtf".into(),
        title: None,
        metadata: Map::new(),
        blocks,
    })
}

fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

fn win1252_char(b: u8) -> char {
    match b {
        0x80 => '\u{20AC}',
        0x85 => '\u{2026}',
        0x91 => '\u{2018}',
        0x92 => '\u{2019}',
        0x93 => '\u{201C}',
        0x94 => '\u{201D}',
        0x95 => '\u{2022}',
        0x96 => '\u{2013}',
        0x97 => '\u{2014}',
        _ => b as char,
    }
}
