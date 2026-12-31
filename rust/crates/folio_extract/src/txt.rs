use folio_core::{count_utf16_units, FolioError, Utf16OffsetMapper};
use serde_json::{json, Map};

use crate::decoding::{decode_document_text, LineOffsetIndex};
use crate::types::{ExtractedBlock, ExtractedBlockType, ExtractedDocument};

/// Plain-text parser (`TXT`, `LOG`, `TEXT`) matching Dart `TxtDocumentParser` 1:1 with exact
/// UTF-16 character offsets and 1-based line numbers.
pub fn parse_txt(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let decoded = decode_document_text(bytes, max_bytes, locator, Some("txt"))?;
    let raw = decoded.text;
    let line_index = LineOffsetIndex::build(&raw);
    let mapper = Utf16OffsetMapper::new(&raw);

    let mut blocks = Vec::new();
    let raw_bytes = raw.as_bytes();
    let len = raw_bytes.len();
    let mut cursor = 0usize;

    let mut para_start_byte: Option<usize> = None;
    let mut para_end_byte: Option<usize> = None;

    let flush = |blocks: &mut Vec<ExtractedBlock>,
                 para_start_byte: &mut Option<usize>,
                 para_end_byte: &mut Option<usize>| {
        if let (Some(sb), Some(eb)) = (*para_start_byte, *para_end_byte) {
            if eb > sb {
                let slice = &raw[sb..eb];
                if !slice.trim().is_empty() {
                    let start_u16 = mapper.byte_to_utf16(sb);
                    let end_u16 = mapper.byte_to_utf16(eb);
                    let line_start = line_index.line_number_at(start_u16);
                    let line_end = line_index.line_number_at(if end_u16 > start_u16 {
                        end_u16 - 1
                    } else {
                        start_u16
                    });
                    let mut meta = Map::new();
                    meta.insert("kind".to_string(), json!("txt"));
                    meta.insert("lineStart".to_string(), json!(line_start));
                    meta.insert("lineEnd".to_string(), json!(line_end));
                    blocks.push(ExtractedBlock {
                        block_type: ExtractedBlockType::Paragraph,
                        text: slice.to_string(),
                        start_offset: start_u16,
                        end_offset: end_u16,
                        page_number: None,
                        heading: None,
                        heading_level: None,
                        line_start: Some(line_start),
                        line_end: Some(line_end),
                        location_metadata: meta,
                    });
                }
            }
        }
        *para_start_byte = None;
        *para_end_byte = None;
    };

    while cursor < len {
        let line_start = cursor;
        let mut line_content_end = cursor;
        while line_content_end < len
            && raw_bytes[line_content_end] != b'\n'
            && raw_bytes[line_content_end] != b'\r'
        {
            line_content_end += 1;
        }
        let mut next_cursor = line_content_end;
        if next_cursor < len {
            if raw_bytes[next_cursor] == b'\r'
                && next_cursor + 1 < len
                && raw_bytes[next_cursor + 1] == b'\n'
            {
                next_cursor += 2;
            } else {
                next_cursor += 1;
            }
        }

        let line_text = &raw[line_start..line_content_end];
        if line_text.trim().is_empty() {
            flush(&mut blocks, &mut para_start_byte, &mut para_end_byte);
        } else {
            if para_start_byte.is_none() {
                para_start_byte = Some(line_start);
            }
            para_end_byte = Some(line_content_end);
        }

        cursor = next_cursor;
    }
    flush(&mut blocks, &mut para_start_byte, &mut para_end_byte);

    let mut metadata = Map::new();
    metadata.insert("lineCount".to_string(), json!(line_index.line_count()));
    metadata.insert("characterCount".to_string(), json!(count_utf16_units(&raw)));
    metadata.insert("paragraphCount".to_string(), json!(blocks.len()));

    Ok(ExtractedDocument {
        raw_text: raw,
        format: "txt".to_string(),
        encoding: decoded.encoding,
        title: None,
        metadata,
        blocks,
    })
}
