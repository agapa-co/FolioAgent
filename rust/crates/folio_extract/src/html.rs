use folio_core::FolioError;
use serde_json::{Map, Value};

use crate::decoding::decode_document_text;
use crate::types::{ExtractedBlock, ExtractedBlockType, ExtractedDocument};

/// Offline reader-mode HTML / XHTML / MHTML extractor & sanitizer.
///
/// Strictly strips `<script>`, `<style>`, `<iframe>`, `<object>`, `<embed>`, `<svg>`,
/// `<noscript>`, HTML comments, and all remote URLs (`http://`, `https://`, `//`) so
/// zero outbound network requests can ever occur.
pub fn parse_html_bytes(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let decoded = decode_document_text(bytes, max_bytes, locator, Some("html"))?;
    let input = extract_mhtml_html_part(&decoded.text).unwrap_or(&decoded.text);
    Ok(extract_reader_document(input, &decoded.encoding, "html"))
}

/// Converts raw HTML into clean plain text offline (used by both HTML & Email extractors).
pub fn strip_html_offline(html: &str) -> String {
    extract_reader_document(html, "utf-8", "html").raw_text
}

fn extract_mhtml_html_part(raw: &str) -> Option<&str> {
    if !raw.contains("MIME-Version:") && !raw.contains("Content-Type: multipart/") {
        return None;
    }
    let idx = raw
        .find("<html")
        .or_else(|| raw.find("<HTML"))
        .or_else(|| raw.find("<!DOCTYPE"))?;
    Some(&raw[idx..])
}

pub fn extract_reader_document(html: &str, encoding: &str, format: &str) -> ExtractedDocument {
    let mut raw_text = String::new();
    let mut utf16_cursor: usize = 0;
    let mut blocks = Vec::new();
    let mut title: Option<String> = None;
    let mut current_heading: Option<String> = None;

    let bytes = html.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    let mut skip_tag: Option<String> = None;
    let mut in_title = false;
    let mut title_buf = String::new();
    let mut cur_heading_level: Option<i32> = None;
    let mut is_list_item = false;
    let mut is_quote = false;
    let mut block_buf = String::new();

    let flush_block = |block_buf: &mut String,
                       raw_text: &mut String,
                       utf16_cursor: &mut usize,
                       blocks: &mut Vec<ExtractedBlock>,
                       current_heading: &mut Option<String>,
                       heading_level: Option<i32>,
                       list_item: bool,
                       quote: bool| {
        let cleaned = normalize_ws(block_buf);
        block_buf.clear();
        if cleaned.is_empty() {
            return;
        }
        if !raw_text.is_empty() {
            raw_text.push_str("\n\n");
            *utf16_cursor += 2;
        }
        let start = *utf16_cursor;
        *utf16_cursor += cleaned.encode_utf16().count();
        raw_text.push_str(&cleaned);

        let block_type = if heading_level.is_some() {
            *current_heading = Some(cleaned.clone());
            ExtractedBlockType::Heading
        } else if list_item {
            ExtractedBlockType::ListItem
        } else if quote {
            ExtractedBlockType::Quote
        } else {
            ExtractedBlockType::Paragraph
        };

        let mut meta = Map::new();
        meta.insert("kind".into(), Value::String(format.into()));
        blocks.push(ExtractedBlock {
            block_type,
            text: cleaned,
            start_offset: start,
            end_offset: *utf16_cursor,
            page_number: None,
            heading: current_heading.clone(),
            heading_level,
            line_start: None,
            line_end: None,
            location_metadata: meta,
        });
    };

    while i < len {
        if bytes[i] == b'<' {
            // HTML comment <!--... -->
            if html[i..].starts_with("<!--") {
                if let Some(end) = html[i + 4..].find("-->") {
                    i += 4 + end + 3;
                    continue;
                } else {
                    break;
                }
            }
            if let Some(close_rel) = html[i..].find('>') {
                let tag_raw = &html[i + 1..i + close_rel];
                i += close_rel + 1;

                let trimmed = tag_raw.trim();
                let is_closing = trimmed.starts_with('/');
                let name_slice = trimmed
                    .trim_start_matches('/')
                    .split(|c: char| c.is_whitespace() || c == '/')
                    .next()
                    .unwrap_or("")
                    .to_ascii_lowercase();

                if let Some(ref skipping) = skip_tag {
                    if is_closing && &name_slice == skipping {
                        skip_tag = None;
                    }
                    continue;
                }

                if !is_closing
                    && matches!(
                        name_slice.as_str(),
                        "script"
                            | "style"
                            | "iframe"
                            | "object"
                            | "embed"
                            | "noscript"
                            | "svg"
                            | "template"
                            | "nav"
                    )
                {
                    if !trimmed.ends_with('/') {
                        skip_tag = Some(name_slice);
                    }
                    continue;
                }

                if name_slice == "title" {
                    if is_closing {
                        in_title = false;
                        let t = normalize_ws(&title_buf);
                        if !t.is_empty() {
                            title = Some(t);
                        }
                        title_buf.clear();
                    } else {
                        in_title = true;
                        title_buf.clear();
                    }
                    continue;
                }

                match name_slice.as_str() {
                    "h1" | "h2" | "h3" | "h4" | "h5" | "h6" => {
                        flush_block(
                            &mut block_buf,
                            &mut raw_text,
                            &mut utf16_cursor,
                            &mut blocks,
                            &mut current_heading,
                            cur_heading_level,
                            is_list_item,
                            is_quote,
                        );
                        cur_heading_level = if is_closing {
                            None
                        } else {
                            name_slice[1..].parse::<i32>().ok()
                        };
                        is_list_item = false;
                        is_quote = false;
                    }
                    "p" | "div" | "section" | "article" | "li" | "blockquote" | "tr" | "pre"
                    | "br" | "hr" => {
                        flush_block(
                            &mut block_buf,
                            &mut raw_text,
                            &mut utf16_cursor,
                            &mut blocks,
                            &mut current_heading,
                            cur_heading_level,
                            is_list_item,
                            is_quote,
                        );
                        cur_heading_level = None;
                        is_list_item = !is_closing && name_slice == "li";
                        is_quote = !is_closing && name_slice == "blockquote";
                    }
                    "td" | "th" if is_closing => {
                        block_buf.push_str(" | ");
                    }
                    _ => {}
                }
                continue;
            }
        }

        if skip_tag.is_some() {
            i += 1;
            continue;
        }

        // Accumulate text until next '<'
        let next_lt = html[i..].find('<').map(|rel| i + rel).unwrap_or(len);
        let decoded_chunk = decode_html_entities(&html[i..next_lt]);
        if in_title {
            title_buf.push_str(&decoded_chunk);
        } else {
            block_buf.push_str(&decoded_chunk);
        }
        i = next_lt;
    }

    flush_block(
        &mut block_buf,
        &mut raw_text,
        &mut utf16_cursor,
        &mut blocks,
        &mut current_heading,
        cur_heading_level,
        is_list_item,
        is_quote,
    );

    let mut metadata = Map::new();
    if let Some(ref t) = title {
        metadata.insert("title".into(), Value::String(t.clone()));
    }
    metadata.insert("sanitizedOffline".into(), Value::Bool(true));

    ExtractedDocument {
        raw_text,
        format: format.into(),
        encoding: encoding.into(),
        title,
        metadata,
        blocks,
    }
}

fn normalize_ws(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn decode_html_entities(s: &str) -> String {
    if !s.contains('&') {
        return s.to_string();
    }
    let mut out = String::with_capacity(s.len());
    let mut rest = s;
    while let Some(amp) = rest.find('&') {
        out.push_str(&rest[..amp]);
        let after = &rest[amp + 1..];
        if let Some(semi) = after.find(';') {
            if semi <= 12 {
                let entity = &after[..semi];
                let decoded = match entity {
                    "amp" => Some("&".to_string()),
                    "lt" => Some("<".to_string()),
                    "gt" => Some(">".to_string()),
                    "quot" => Some("\"".to_string()),
                    "apos" | "#39" => Some("'".to_string()),
                    "nbsp" => Some(" ".to_string()),
                    "mdash" => Some("\u{2014}".to_string()),
                    "ndash" => Some("\u{2013}".to_string()),
                    _ if entity.starts_with("#x") || entity.starts_with("#X") => {
                        u32::from_str_radix(&entity[2..], 16)
                            .ok()
                            .and_then(char::from_u32)
                            .map(|c| c.to_string())
                    }
                    _ if entity.starts_with('#') => entity[1..]
                        .parse::<u32>()
                        .ok()
                        .and_then(char::from_u32)
                        .map(|c| c.to_string()),
                    _ => None,
                };
                if let Some(ch) = decoded {
                    out.push_str(&ch);
                    rest = &after[semi + 1..];
                    continue;
                }
            }
        }
        out.push('&');
        rest = after;
    }
    out.push_str(rest);
    out
}
