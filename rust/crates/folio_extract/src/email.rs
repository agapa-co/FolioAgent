use std::collections::HashMap;

use folio_core::FolioError;
use serde_json::{Map, Value};

use crate::decoding::decode_document_text;
use crate::html::strip_html_offline;
use crate::types::{ExtractedBlock, ExtractedBlockType, ExtractedDocument};

/// Offline RFC-5322 `.eml` and `.mbox` email archive parser.
///
/// Indexes headers (`From`, `To`, `Cc`, `Subject`, `Date`, `Message-ID`, `In-Reply-To`,
/// `References`), thread IDs, text/plain & sanitized HTML bodies, and attachment listings.
pub fn parse_email_bytes(
    bytes: &[u8],
    file_name: &str,
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let decoded = decode_document_text(bytes, max_bytes, locator, Some("email"))?;
    let is_mbox = file_name.to_ascii_lowercase().ends_with(".mbox");
    let raw_messages: Vec<&str> = if is_mbox {
        split_mbox_messages(&decoded.text)
    } else {
        vec![decoded.text.as_str()]
    };

    let mut raw_text = String::new();
    let mut utf16_cursor: usize = 0;
    let mut blocks = Vec::new();
    let mut first_subject: Option<String> = None;
    let mut thread_ids: Vec<String> = Vec::new();
    let mut attachment_names: Vec<String> = Vec::new();

    for (msg_idx, msg_raw) in raw_messages.iter().enumerate() {
        let (headers, body_raw) = split_headers_and_body(msg_raw);
        let subject = headers
            .get("subject")
            .cloned()
            .unwrap_or_else(|| format!("Message {}", msg_idx + 1));
        if first_subject.is_none() {
            first_subject = Some(subject.clone());
        }
        let from = headers.get("from").cloned().unwrap_or_default();
        let to = headers.get("to").cloned().unwrap_or_default();
        let cc = headers.get("cc").cloned().unwrap_or_default();
        let date = headers.get("date").cloned().unwrap_or_default();
        let message_id = headers.get("message-id").cloned().unwrap_or_default();
        let in_reply_to = headers.get("in-reply-to").cloned().unwrap_or_default();
        if !message_id.is_empty() {
            thread_ids.push(message_id.clone());
        }
        if !in_reply_to.is_empty() {
            thread_ids.push(in_reply_to.clone());
        }

        let content_type = headers
            .get("content-type")
            .map(|s| s.as_str())
            .unwrap_or("text/plain");
        let transfer_enc = headers
            .get("content-transfer-encoding")
            .map(|s| s.as_str())
            .unwrap_or("");

        let mut msg_attachments = Vec::new();
        let body_text =
            extract_mime_body(body_raw, content_type, transfer_enc, &mut msg_attachments);
        attachment_names.extend(msg_attachments.iter().cloned());

        let mut header_lines = vec![format!("Subject: {subject}")];
        if !from.is_empty() {
            header_lines.push(format!("From: {from}"));
        }
        if !to.is_empty() {
            header_lines.push(format!("To: {to}"));
        }
        if !cc.is_empty() {
            header_lines.push(format!("Cc: {cc}"));
        }
        if !date.is_empty() {
            header_lines.push(format!("Date: {date}"));
        }
        if !msg_attachments.is_empty() {
            header_lines.push(format!("Attachments: {}", msg_attachments.join(", ")));
        }

        let header_block = header_lines.join("\n");
        if !raw_text.is_empty() {
            raw_text.push_str("\n\n---\n\n");
            utf16_cursor += 7;
        }
        let h_start = utf16_cursor;
        utf16_cursor += header_block.encode_utf16().count();
        raw_text.push_str(&header_block);

        let mut h_meta = Map::new();
        h_meta.insert("kind".into(), Value::String("email".into()));
        h_meta.insert("messageIndex".into(), Value::from(msg_idx as i32));
        if !message_id.is_empty() {
            h_meta.insert("messageId".into(), Value::String(message_id.clone()));
        }
        if !in_reply_to.is_empty() {
            h_meta.insert("inReplyTo".into(), Value::String(in_reply_to.clone()));
        }

        blocks.push(ExtractedBlock {
            block_type: ExtractedBlockType::Heading,
            text: header_block,
            start_offset: h_start,
            end_offset: utf16_cursor,
            page_number: None,
            heading: Some(subject.clone()),
            heading_level: Some(1),
            line_start: None,
            line_end: None,
            location_metadata: h_meta,
        });

        for para in body_text.split("\n\n") {
            let trimmed = para.trim();
            if trimmed.is_empty() {
                continue;
            }
            raw_text.push_str("\n\n");
            utf16_cursor += 2;
            let start = utf16_cursor;
            utf16_cursor += trimmed.encode_utf16().count();
            raw_text.push_str(trimmed);

            let mut meta = Map::new();
            meta.insert("kind".into(), Value::String("email".into()));
            meta.insert("messageIndex".into(), Value::from(msg_idx as i32));
            blocks.push(ExtractedBlock {
                block_type: ExtractedBlockType::Paragraph,
                text: trimmed.to_string(),
                start_offset: start,
                end_offset: utf16_cursor,
                page_number: None,
                heading: Some(subject.clone()),
                heading_level: None,
                line_start: None,
                line_end: None,
                location_metadata: meta,
            });
        }
    }

    let mut metadata = Map::new();
    metadata.insert("messageCount".into(), Value::from(raw_messages.len()));
    if !thread_ids.is_empty() {
        metadata.insert(
            "threadIds".into(),
            Value::Array(thread_ids.into_iter().map(Value::String).collect()),
        );
    }
    if !attachment_names.is_empty() {
        metadata.insert(
            "attachments".into(),
            Value::Array(attachment_names.into_iter().map(Value::String).collect()),
        );
    }

    Ok(ExtractedDocument {
        raw_text,
        format: if is_mbox { "mbox".into() } else { "eml".into() },
        encoding: decoded.encoding,
        title: first_subject,
        metadata,
        blocks,
    })
}

fn split_mbox_messages(raw: &str) -> Vec<&str> {
    let mut slices = Vec::new();
    let mut start = 0;
    let bytes = raw.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        if (i == 0 || bytes[i - 1] == b'\n') && raw[i..].starts_with("From ") {
            if i > start {
                let segment = raw[start..i].trim();
                if !segment.is_empty() {
                    slices.push(segment);
                }
            }
            if let Some(nl) = raw[i..].find('\n') {
                start = i + nl + 1;
                i = start;
                continue;
            }
        }
        i += 1;
    }
    if start < raw.len() {
        let tail = raw[start..].trim();
        if !tail.is_empty() {
            slices.push(tail);
        }
    }
    if slices.is_empty() {
        slices.push(raw);
    }
    slices
}

fn split_headers_and_body(raw: &str) -> (HashMap<String, String>, &str) {
    let normalized_split = raw
        .find("\r\n\r\n")
        .map(|i| (i, 4))
        .or_else(|| raw.find("\n\n").map(|i| (i, 2)));
    let (header_part, body_part) = match normalized_split {
        Some((idx, sep_len)) => (&raw[..idx], &raw[idx + sep_len..]),
        None => (raw, ""),
    };

    let mut headers: HashMap<String, String> = HashMap::new();
    let mut current_key: Option<String> = None;
    for line in header_part.lines() {
        if (line.starts_with(' ') || line.starts_with('\t')) && current_key.is_some() {
            if let Some(ref key) = current_key {
                if let Some(val) = headers.get_mut(key) {
                    val.push(' ');
                    val.push_str(line.trim());
                }
            }
            continue;
        }
        if let Some(colon) = line.find(':') {
            let key = line[..colon].trim().to_ascii_lowercase();
            let val = line[colon + 1..].trim().to_string();
            headers.insert(key.clone(), val);
            current_key = Some(key);
        }
    }
    (headers, body_part)
}

fn extract_mime_body(
    body: &str,
    content_type: &str,
    transfer_encoding: &str,
    attachments: &mut Vec<String>,
) -> String {
    let lower_ct = content_type.to_ascii_lowercase();
    if lower_ct.contains("multipart/") {
        if let Some(boundary) = extract_param(content_type, "boundary") {
            let delim = format!("--{boundary}");
            let mut plain_parts = Vec::new();
            let mut html_parts = Vec::new();
            for part in body.split(&delim).skip(1) {
                let trimmed = part.trim_start();
                if trimmed.starts_with("--") || trimmed.is_empty() {
                    continue;
                }
                let (p_headers, p_body) = split_headers_and_body(trimmed);
                let disp = p_headers
                    .get("content-disposition")
                    .map(|s| s.as_str())
                    .unwrap_or("");
                let p_ct = p_headers
                    .get("content-type")
                    .map(|s| s.as_str())
                    .unwrap_or("text/plain");
                let p_enc = p_headers
                    .get("content-transfer-encoding")
                    .map(|s| s.as_str())
                    .unwrap_or("");

                if disp.to_ascii_lowercase().contains("attachment") {
                    if let Some(name) =
                        extract_param(disp, "filename").or_else(|| extract_param(p_ct, "name"))
                    {
                        attachments.push(name);
                    }
                    continue;
                }
                if p_ct.to_ascii_lowercase().contains("multipart/") {
                    plain_parts.push(extract_mime_body(p_body, p_ct, p_enc, attachments));
                } else if p_ct.to_ascii_lowercase().contains("text/plain") {
                    plain_parts.push(decode_transfer(p_body, p_enc));
                } else if p_ct.to_ascii_lowercase().contains("text/html") {
                    html_parts.push(strip_html_offline(&decode_transfer(p_body, p_enc)));
                }
            }
            if !plain_parts.is_empty() {
                return plain_parts.join("\n\n");
            }
            return html_parts.join("\n\n");
        }
    }

    let decoded = decode_transfer(body, transfer_encoding);
    if lower_ct.contains("text/html") {
        strip_html_offline(&decoded)
    } else {
        decoded
    }
}

fn extract_param(header: &str, key: &str) -> Option<String> {
    let lower = header.to_ascii_lowercase();
    let needle = format!("{key}=");
    let pos = lower.find(&needle)?;
    let rest = header[pos + needle.len()..].trim_start();
    if let Some(stripped) = rest.strip_prefix('"') {
        let end = stripped.find('"').unwrap_or(stripped.len());
        Some(stripped[..end].to_string())
    } else {
        let end = rest.find(';').unwrap_or(rest.len());
        Some(rest[..end].trim().to_string())
    }
}

fn decode_transfer(raw: &str, encoding: &str) -> String {
    match encoding.trim().to_ascii_lowercase().as_str() {
        "quoted-printable" => decode_quoted_printable(raw),
        "base64" => decode_base64_utf8(raw),
        _ => raw.to_string(),
    }
}

fn decode_quoted_printable(raw: &str) -> String {
    let bytes = raw.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'=' && i + 1 < bytes.len() {
            if bytes[i + 1] == b'\n' {
                i += 2;
                continue;
            }
            if bytes[i + 1] == b'\r' && i + 2 < bytes.len() && bytes[i + 2] == b'\n' {
                i += 3;
                continue;
            }
            if i + 2 < bytes.len() {
                if let (Some(h), Some(l)) = (hex_nibble(bytes[i + 1]), hex_nibble(bytes[i + 2])) {
                    out.push((h << 4) | l);
                    i += 3;
                    continue;
                }
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn decode_base64_utf8(raw: &str) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut rev = [255u8; 256];
    for (idx, &ch) in TABLE.iter().enumerate() {
        rev[ch as usize] = idx as u8;
    }
    let mut out = Vec::with_capacity(raw.len() * 3 / 4);
    let mut buf: u32 = 0;
    let mut bits: u8 = 0;
    for b in raw.bytes() {
        let v = rev[b as usize];
        if v == 255 {
            continue;
        }
        buf = (buf << 6) | (v as u32);
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push(((buf >> bits) & 0xFF) as u8);
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex_nibble(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}
