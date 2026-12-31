use std::collections::HashMap;

use folio_core::{count_utf16_units, FolioError, Utf16OffsetMapper};
use serde_json::{json, Map};

use crate::decoding::decode_document_text;
use crate::types::{ExtractedBlock, ExtractedBlockType, ExtractedDocument};

struct RawLine<'a> {
    line_number: i32,
    start_byte: usize,
    end_byte: usize,
    start_u16: usize,
    end_u16: usize,
    text: &'a str,
}

/// Markdown parser matching Dart `MarkdownDocumentParser` 1:1 (YAML frontmatter, fenced code
/// blocks, ATX/Setext headings, blockquotes, lists, section anchors, headingPath, exact UTF-16 offsets).
pub fn parse_markdown(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let decoded = decode_document_text(bytes, max_bytes, locator, Some("markdown"))?;
    let raw = decoded.text;
    let mapper = Utf16OffsetMapper::new(&raw);
    let lines = split_lines_with_offsets(&raw, &mapper);

    let mut doc_title: Option<String> = None;
    let mut index = 0usize;

    // Optional YAML frontmatter at top of file.
    if !lines.is_empty() && lines[0].text.trim() == "---" {
        for (i, ln) in lines.iter().enumerate().skip(1) {
            let trimmed = ln.text.trim();
            if trimmed == "---" || trimmed == "..." {
                for fm_ln in &lines[1..i] {
                    if let Some(val) = parse_yaml_title(fm_ln.text.trim()) {
                        doc_title = Some(val);
                    }
                }
                index = i + 1;
                break;
            }
        }
    }

    let mut blocks = Vec::new();
    let mut heading_stack: Vec<(i32, String, String)> = Vec::new();
    let mut anchor_counts: HashMap<String, usize> = HashMap::new();

    let register_heading = |level: i32,
                            title: &str,
                            doc_title: &mut Option<String>,
                            heading_stack: &mut Vec<(i32, String, String)>,
                            anchor_counts: &mut HashMap<String, usize>|
     -> String {
        let clean = title.trim().to_string();
        if doc_title.is_none() && level == 1 && !clean.is_empty() {
            *doc_title = Some(clean.clone());
        }
        while heading_stack
            .last()
            .is_some_and(|(lvl, _, _)| *lvl >= level)
        {
            heading_stack.pop();
        }
        let base_slug = slugify_heading(&clean);
        let count = anchor_counts
            .entry(base_slug.clone())
            .and_modify(|c| *c += 1)
            .or_insert(1);
        let anchor = if *count == 1 {
            base_slug
        } else {
            format!("{base_slug}-{count}")
        };
        heading_stack.push((level, clean, anchor.clone()));
        anchor
    };

    let build_meta = |line_start: i32,
                      line_end: i32,
                      code_lang: Option<&str>,
                      stack: &[(i32, String, String)]| {
        let mut m = Map::new();
        m.insert("kind".to_string(), json!("markdown"));
        m.insert("lineStart".to_string(), json!(line_start));
        m.insert("lineEnd".to_string(), json!(line_end));
        if let Some((_, _, anchor)) = stack.last() {
            m.insert("sectionAnchor".to_string(), json!(anchor));
        }
        if !stack.is_empty() {
            let path: Vec<&str> = stack.iter().map(|(_, t, _)| t.as_str()).collect();
            m.insert("headingPath".to_string(), json!(path));
        }
        if let Some(lang) = code_lang {
            if !lang.is_empty() {
                m.insert("language".to_string(), json!(lang));
            }
        }
        m
    };

    while index < lines.len() {
        let line = &lines[index];
        if line.text.trim().is_empty() {
            index += 1;
            continue;
        }

        // 1. Fenced code block (``` or ~~~)
        if let Some((fence_ch, fence_len, lang)) = match_fence_open(line.text) {
            let block_start_b = line.start_byte;
            let block_start_u16 = line.start_u16;
            let start_line_num = line.line_number;
            let mut end_line_idx = index;
            index += 1;
            while index < lines.len() {
                end_line_idx = index;
                let close_trimmed = lines[index].text.trim_start();
                let run_len = close_trimmed.chars().take_while(|&c| c == fence_ch).count();
                let is_closing = run_len >= fence_len
                    && close_trimmed[run_len * fence_ch.len_utf8()..]
                        .trim()
                        .is_empty();
                index += 1;
                if is_closing {
                    break;
                }
            }
            let end_line = &lines[end_line_idx];
            blocks.push(ExtractedBlock {
                block_type: ExtractedBlockType::CodeBlock,
                text: raw[block_start_b..end_line.end_byte].to_string(),
                start_offset: block_start_u16,
                end_offset: end_line.end_u16,
                page_number: None,
                heading: heading_stack.last().map(|(_, t, _)| t.clone()),
                heading_level: None,
                line_start: Some(start_line_num),
                line_end: Some(end_line.line_number),
                location_metadata: build_meta(
                    start_line_num,
                    end_line.line_number,
                    Some(&lang),
                    &heading_stack,
                ),
            });
            continue;
        }

        // 2. ATX Heading (#.. ######)
        if let Some((level, title)) = match_atx_heading(line.text) {
            let anchor = register_heading(
                level,
                &title,
                &mut doc_title,
                &mut heading_stack,
                &mut anchor_counts,
            );
            let mut meta = Map::new();
            meta.insert("kind".to_string(), json!("markdown"));
            meta.insert("lineStart".to_string(), json!(line.line_number));
            meta.insert("lineEnd".to_string(), json!(line.line_number));
            meta.insert("headingLevel".to_string(), json!(level));
            meta.insert("sectionAnchor".to_string(), json!(anchor));
            let path: Vec<&str> = heading_stack.iter().map(|(_, t, _)| t.as_str()).collect();
            meta.insert("headingPath".to_string(), json!(path));

            blocks.push(ExtractedBlock {
                block_type: ExtractedBlockType::Heading,
                text: if title.is_empty() {
                    line.text.trim().to_string()
                } else {
                    title
                },
                start_offset: line.start_u16,
                end_offset: line.end_u16,
                page_number: None,
                heading: heading_stack.last().map(|(_, t, _)| t.clone()),
                heading_level: Some(level),
                line_start: Some(line.line_number),
                line_end: Some(line.line_number),
                location_metadata: meta,
            });
            index += 1;
            continue;
        }

        // 3. Horizontal rule
        if is_horizontal_rule(line.text) {
            index += 1;
            continue;
        }

        // 4. Blockquote
        if is_blockquote(line.text) {
            let start_b = line.start_byte;
            let start_u16 = line.start_u16;
            let start_line = line.line_number;
            let mut end_idx = index;
            index += 1;
            while index < lines.len() && is_blockquote(lines[index].text) {
                end_idx = index;
                index += 1;
            }
            let end_line = &lines[end_idx];
            blocks.push(ExtractedBlock {
                block_type: ExtractedBlockType::Quote,
                text: raw[start_b..end_line.end_byte].to_string(),
                start_offset: start_u16,
                end_offset: end_line.end_u16,
                page_number: None,
                heading: heading_stack.last().map(|(_, t, _)| t.clone()),
                heading_level: None,
                line_start: Some(start_line),
                line_end: Some(end_line.line_number),
                location_metadata: build_meta(
                    start_line,
                    end_line.line_number,
                    None,
                    &heading_stack,
                ),
            });
            continue;
        }

        // 5. List block
        if is_list_line(line.text) {
            let start_b = line.start_byte;
            let start_u16 = line.start_u16;
            let start_line = line.line_number;
            let mut end_idx = index;
            index += 1;
            while index < lines.len() {
                let next = lines[index].text;
                if next.trim().is_empty()
                    || match_atx_heading(next).is_some()
                    || match_fence_open(next).is_some()
                    || is_blockquote(next)
                {
                    break;
                }
                if is_list_line(next) || next.starts_with("  ") || next.starts_with('\t') {
                    end_idx = index;
                    index += 1;
                } else {
                    break;
                }
            }
            let end_line = &lines[end_idx];
            blocks.push(ExtractedBlock {
                block_type: ExtractedBlockType::ListItem,
                text: raw[start_b..end_line.end_byte].to_string(),
                start_offset: start_u16,
                end_offset: end_line.end_u16,
                page_number: None,
                heading: heading_stack.last().map(|(_, t, _)| t.clone()),
                heading_level: None,
                line_start: Some(start_line),
                line_end: Some(end_line.line_number),
                location_metadata: build_meta(
                    start_line,
                    end_line.line_number,
                    None,
                    &heading_stack,
                ),
            });
            continue;
        }

        // 6. Setext heading
        if index + 1 < lines.len() {
            if let Some(level) = match_setext_underline(lines[index + 1].text) {
                let title = line.text.trim().to_string();
                let anchor = register_heading(
                    level,
                    &title,
                    &mut doc_title,
                    &mut heading_stack,
                    &mut anchor_counts,
                );
                let underline = &lines[index + 1];
                let mut meta = Map::new();
                meta.insert("kind".to_string(), json!("markdown"));
                meta.insert("lineStart".to_string(), json!(line.line_number));
                meta.insert("lineEnd".to_string(), json!(underline.line_number));
                meta.insert("headingLevel".to_string(), json!(level));
                meta.insert("sectionAnchor".to_string(), json!(anchor));
                let path: Vec<&str> = heading_stack.iter().map(|(_, t, _)| t.as_str()).collect();
                meta.insert("headingPath".to_string(), json!(path));

                blocks.push(ExtractedBlock {
                    block_type: ExtractedBlockType::Heading,
                    text: title,
                    start_offset: line.start_u16,
                    end_offset: underline.end_u16,
                    page_number: None,
                    heading: heading_stack.last().map(|(_, t, _)| t.clone()),
                    heading_level: Some(level),
                    line_start: Some(line.line_number),
                    line_end: Some(underline.line_number),
                    location_metadata: meta,
                });
                index += 2;
                continue;
            }
        }

        // 7. Standard paragraph
        let start_b = line.start_byte;
        let start_u16 = line.start_u16;
        let start_line = line.line_number;
        let mut end_idx = index;
        index += 1;
        while index < lines.len() {
            let next = lines[index].text;
            if next.trim().is_empty()
                || match_atx_heading(next).is_some()
                || match_fence_open(next).is_some()
                || is_blockquote(next)
                || is_list_line(next)
                || is_horizontal_rule(next)
            {
                break;
            }
            if index + 1 < lines.len() && match_setext_underline(lines[index + 1].text).is_some() {
                break;
            }
            end_idx = index;
            index += 1;
        }
        let end_line = &lines[end_idx];
        blocks.push(ExtractedBlock {
            block_type: ExtractedBlockType::Paragraph,
            text: raw[start_b..end_line.end_byte].to_string(),
            start_offset: start_u16,
            end_offset: end_line.end_u16,
            page_number: None,
            heading: heading_stack.last().map(|(_, t, _)| t.clone()),
            heading_level: None,
            line_start: Some(start_line),
            line_end: Some(end_line.line_number),
            location_metadata: build_meta(start_line, end_line.line_number, None, &heading_stack),
        });
    }

    let heading_count = blocks
        .iter()
        .filter(|b| b.block_type == ExtractedBlockType::Heading)
        .count();
    let mut metadata = Map::new();
    metadata.insert("lineCount".to_string(), json!(lines.len()));
    metadata.insert("characterCount".to_string(), json!(count_utf16_units(&raw)));
    metadata.insert("headingCount".to_string(), json!(heading_count));

    Ok(ExtractedDocument {
        raw_text: raw,
        format: "markdown".to_string(),
        encoding: decoded.encoding,
        title: doc_title,
        metadata,
        blocks,
    })
}

fn split_lines_with_offsets<'a>(raw: &'a str, mapper: &Utf16OffsetMapper<'a>) -> Vec<RawLine<'a>> {
    let mut out = Vec::new();
    if raw.is_empty() {
        return out;
    }
    let bytes = raw.as_bytes();
    let len = bytes.len();
    let mut cursor = 0usize;
    let mut line_number = 1i32;

    while cursor < len {
        let start = cursor;
        let mut end = cursor;
        while end < len && bytes[end] != b'\n' && bytes[end] != b'\r' {
            end += 1;
        }
        out.push(RawLine {
            line_number,
            start_byte: start,
            end_byte: end,
            start_u16: mapper.byte_to_utf16(start),
            end_u16: mapper.byte_to_utf16(end),
            text: &raw[start..end],
        });
        line_number += 1;
        cursor = end;
        if cursor < len {
            if bytes[cursor] == b'\r' && cursor + 1 < len && bytes[cursor + 1] == b'\n' {
                cursor += 2;
            } else {
                cursor += 1;
            }
        }
    }
    out
}

fn strip_up_to_3_spaces(s: &str) -> Option<&str> {
    let spaces = s.bytes().take_while(|&b| b == b' ').count();
    if spaces > 3 {
        return None;
    }
    Some(&s[spaces..])
}

fn match_fence_open(line: &str) -> Option<(char, usize, String)> {
    let rest = strip_up_to_3_spaces(line)?;
    let ch = rest.chars().next()?;
    if ch != '`' && ch != '~' {
        return None;
    }
    let count = rest.chars().take_while(|&c| c == ch).count();
    if count < 3 {
        return None;
    }
    let lang = rest[count..].trim().to_string();
    Some((ch, count, lang))
}

fn match_atx_heading(line: &str) -> Option<(i32, String)> {
    let rest = strip_up_to_3_spaces(line)?;
    let hashes = rest.bytes().take_while(|&b| b == b'#').count();
    if !(1..=6).contains(&hashes) {
        return None;
    }
    let after = &rest[hashes..];
    if !after.is_empty() && !after.starts_with(' ') && !after.starts_with('\t') {
        return None;
    }
    let mut content = after.trim();
    // Strip optional trailing `#` sequence preceded by whitespace (or entire content).
    let trimmed_hashes = content.trim_end_matches('#');
    if trimmed_hashes.is_empty() || trimmed_hashes.ends_with(' ') || trimmed_hashes.ends_with('\t')
    {
        content = trimmed_hashes.trim();
    }
    Some((hashes as i32, content.to_string()))
}

fn match_setext_underline(line: &str) -> Option<i32> {
    let rest = strip_up_to_3_spaces(line)?.trim_end_matches([' ', '\t']);
    if rest.len() >= 2 && rest.bytes().all(|b| b == b'=') {
        return Some(1);
    }
    if rest.len() >= 2 && rest.bytes().all(|b| b == b'-') {
        return Some(2);
    }
    None
}

fn is_horizontal_rule(line: &str) -> bool {
    let Some(rest) = strip_up_to_3_spaces(line) else {
        return false;
    };
    let mut ch = None;
    let mut count = 0usize;
    for c in rest.chars() {
        if c == ' ' || c == '\t' {
            continue;
        }
        if c == '*' || c == '-' || c == '_' {
            match ch {
                None => {
                    ch = Some(c);
                    count = 1;
                }
                Some(prev) if prev == c => count += 1,
                _ => return false,
            }
        } else {
            return false;
        }
    }
    count >= 3
}

fn is_blockquote(line: &str) -> bool {
    strip_up_to_3_spaces(line).is_some_and(|r| r.starts_with('>'))
}

fn is_list_line(line: &str) -> bool {
    let Some(rest) = strip_up_to_3_spaces(line) else {
        return false;
    };
    let bytes = rest.as_bytes();
    if bytes.len() >= 2
        && matches!(bytes[0], b'-' | b'*' | b'+')
        && matches!(bytes[1], b' ' | b'\t')
    {
        return true;
    }
    let digits = bytes.iter().take_while(|b| b.is_ascii_digit()).count();
    digits > 0
        && digits + 1 < bytes.len()
        && matches!(bytes[digits], b'.' | b')')
        && matches!(bytes[digits + 1], b' ' | b'\t')
}

fn parse_yaml_title(trimmed_line: &str) -> Option<String> {
    let colon = trimmed_line.find(':')?;
    let key = trimmed_line[..colon].trim();
    if !key.eq_ignore_ascii_case("title") {
        return None;
    }
    let mut val = trimmed_line[colon + 1..].trim();
    if val.len() >= 2
        && ((val.starts_with('"') && val.ends_with('"'))
            || (val.starts_with('\'') && val.ends_with('\'')))
    {
        val = &val[1..val.len() - 1];
    }
    if val.is_empty() {
        None
    } else {
        Some(val.to_string())
    }
}

pub fn slugify_heading(heading: &str) -> String {
    let mut filtered = String::with_capacity(heading.len());
    for ch in heading.to_lowercase().chars() {
        if ch.is_alphanumeric() || ch.is_whitespace() || ch == '_' || ch == '-' {
            filtered.push(ch);
        }
    }
    let mut out = String::with_capacity(filtered.len());
    let mut in_sep = false;
    for ch in filtered.trim().chars() {
        if ch.is_whitespace() || ch == '_' {
            if !in_sep {
                out.push('-');
                in_sep = true;
            }
        } else {
            out.push(ch);
            in_sep = false;
        }
    }
    if out.is_empty() {
        "section".to_string()
    } else {
        out
    }
}
