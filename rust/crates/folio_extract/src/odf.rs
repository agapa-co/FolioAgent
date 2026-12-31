use std::io::Cursor;

use folio_core::FolioError;
use quick_xml::events::Event;
use quick_xml::{Reader, XmlVersion};
use serde_json::{Map, Value};

use crate::safe_zip::SafeZipArchive;
use crate::types::{ExtractedBlock, ExtractedBlockType, ExtractedDocument};

fn local_name(raw: &[u8]) -> &[u8] {
    match raw.iter().rposition(|&b| b == b':') {
        Some(idx) => &raw[idx + 1..],
        None => raw,
    }
}

fn attr_value<R>(
    e: &quick_xml::events::BytesStart<'_>,
    target_local: &[u8],
    reader: &Reader<R>,
) -> Option<String> {
    for attr in e.attributes().flatten() {
        if local_name(attr.key.as_ref()) == target_local {
            if let Ok(val) =
                attr.decoded_and_normalized_value(XmlVersion::Implicit1_0, reader.decoder())
            {
                return Some(val.into_owned());
            }
        }
    }
    None
}

/// Parses OpenDocument Text (`.odt`) via `SafeZipArchive` + streaming `quick-xml`.
pub fn parse_odt_bytes(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let mut zip = SafeZipArchive::open_bytes(bytes, "odt", "ODT", max_bytes, locator, None)?;
    let xml_bytes = zip.read_bytes("content.xml")?.ok_or_else(|| {
        FolioError::parse(
            "ODT archive is missing content.xml.",
            locator.map(String::from),
            Some("odt".into()),
        )
    })?;

    let mut reader = Reader::from_reader(Cursor::new(xml_bytes));
    reader.config_mut().trim_text(false);
    let mut buf = Vec::with_capacity(4096);

    let mut raw_text = String::new();
    let mut utf16_cursor: usize = 0;
    let mut blocks = Vec::new();
    let mut current_heading: Option<String> = None;
    let mut title: Option<String> = None;

    let mut in_text_block = false;
    let mut is_heading = false;
    let mut heading_level: i32 = 1;
    let mut in_table = false;
    let mut table_index: i32 = -1;
    let mut row_index: i32 = -1;
    let mut current_cells: Vec<String> = Vec::new();
    let mut current_cell_text = String::new();
    let mut in_cell = false;
    let mut block_text = String::new();
    let mut para_index: i32 = 0;

    loop {
        match reader.read_event_into(&mut buf) {
            Ok(Event::Start(e)) => {
                let name = local_name(e.name().as_ref()).to_vec();
                match name.as_slice() {
                    b"table" => {
                        in_table = true;
                        table_index += 1;
                        row_index = -1;
                    }
                    b"table-row" if in_table => {
                        row_index += 1;
                        current_cells.clear();
                    }
                    b"table-cell" if in_table => {
                        in_cell = true;
                        current_cell_text.clear();
                    }
                    b"h" if !in_table => {
                        in_text_block = true;
                        is_heading = true;
                        heading_level = attr_value(&e, b"outline-level", &reader)
                            .and_then(|s| s.parse::<i32>().ok())
                            .unwrap_or(1)
                            .clamp(1, 6);
                        block_text.clear();
                    }
                    b"p" if !in_table => {
                        in_text_block = true;
                        is_heading = false;
                        block_text.clear();
                    }
                    _ => {}
                }
            }
            Ok(Event::Empty(e)) => {
                let qname = e.name();
                let name = local_name(qname.as_ref());
                if name == b"tab" {
                    if in_cell {
                        current_cell_text.push('\t');
                    } else if in_text_block {
                        block_text.push('\t');
                    }
                } else if name == b"line-break" {
                    if in_cell {
                        current_cell_text.push('\n');
                    } else if in_text_block {
                        block_text.push('\n');
                    }
                } else if name == b"s" {
                    let count = attr_value(&e, b"c", &reader)
                        .and_then(|s| s.parse::<usize>().ok())
                        .unwrap_or(1)
                        .clamp(1, 64);
                    for _ in 0..count {
                        if in_cell {
                            current_cell_text.push(' ');
                        } else if in_text_block {
                            block_text.push(' ');
                        }
                    }
                }
            }
            Ok(Event::Text(t)) => {
                if let Ok(decoded) = t.decode() {
                    if in_cell {
                        current_cell_text.push_str(&decoded);
                    } else if in_text_block {
                        block_text.push_str(&decoded);
                    }
                }
            }
            Ok(Event::End(e)) => {
                let name = local_name(e.name().as_ref()).to_vec();
                match name.as_slice() {
                    b"table-cell" if in_cell => {
                        in_cell = false;
                        current_cells.push(current_cell_text.trim().to_string());
                    }
                    b"table-row" if in_table => {
                        let non_empty: Vec<&str> = current_cells
                            .iter()
                            .map(|s| s.as_str())
                            .filter(|s| !s.is_empty())
                            .collect();
                        if !non_empty.is_empty() {
                            let line = current_cells.join(" | ");
                            if !raw_text.is_empty() {
                                raw_text.push('\n');
                                utf16_cursor += 1;
                            }
                            let start = utf16_cursor;
                            utf16_cursor += line.encode_utf16().count();
                            raw_text.push_str(&line);
                            let mut meta = Map::new();
                            meta.insert("kind".into(), Value::String("odt".into()));
                            meta.insert("tableIndex".into(), Value::from(table_index));
                            meta.insert("rowIndex".into(), Value::from(row_index));
                            blocks.push(ExtractedBlock {
                                block_type: ExtractedBlockType::TableRow,
                                text: line,
                                start_offset: start,
                                end_offset: utf16_cursor,
                                page_number: None,
                                heading: current_heading.clone(),
                                heading_level: None,
                                line_start: None,
                                line_end: None,
                                location_metadata: meta,
                            });
                        }
                    }
                    b"table" => {
                        in_table = false;
                    }
                    b"h" | b"p" if in_text_block => {
                        in_text_block = false;
                        let trimmed = block_text.trim().to_string();
                        if !trimmed.is_empty() {
                            if !raw_text.is_empty() {
                                raw_text.push_str("\n\n");
                                utf16_cursor += 2;
                            }
                            let start = utf16_cursor;
                            utf16_cursor += trimmed.encode_utf16().count();
                            raw_text.push_str(&trimmed);

                            if is_heading {
                                current_heading = Some(trimmed.clone());
                                if title.is_none() {
                                    title = Some(trimmed.clone());
                                }
                            }

                            let mut meta = Map::new();
                            meta.insert("kind".into(), Value::String("odt".into()));
                            meta.insert("paragraphIndex".into(), Value::from(para_index));
                            meta.insert(
                                "paragraphId".into(),
                                Value::String(format!("p-{para_index}")),
                            );
                            blocks.push(ExtractedBlock {
                                block_type: if is_heading {
                                    ExtractedBlockType::Heading
                                } else {
                                    ExtractedBlockType::Paragraph
                                },
                                text: trimmed,
                                start_offset: start,
                                end_offset: utf16_cursor,
                                page_number: None,
                                heading: current_heading.clone(),
                                heading_level: if is_heading {
                                    Some(heading_level)
                                } else {
                                    None
                                },
                                line_start: None,
                                line_end: None,
                                location_metadata: meta,
                            });
                            para_index += 1;
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::Eof) => break,
            Err(e) => {
                return Err(FolioError::parse(
                    format!("Malformed ODT XML: {e}"),
                    locator.map(String::from),
                    Some("odt".into()),
                ))
            }
            _ => {}
        }
        buf.clear();
    }

    Ok(ExtractedDocument {
        raw_text,
        format: "odt".into(),
        encoding: "utf-8".into(),
        title,
        metadata: Map::new(),
        blocks,
    })
}

/// Parses OpenDocument Spreadsheet (`.ods`) via `SafeZipArchive` + streaming `quick-xml`.
pub fn parse_ods_bytes(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let mut zip = SafeZipArchive::open_bytes(bytes, "ods", "ODS", max_bytes, locator, None)?;
    let xml_bytes = zip.read_bytes("content.xml")?.ok_or_else(|| {
        FolioError::parse(
            "ODS archive is missing content.xml.",
            locator.map(String::from),
            Some("ods".into()),
        )
    })?;

    let mut reader = Reader::from_reader(Cursor::new(xml_bytes));
    reader.config_mut().trim_text(false);
    let mut buf = Vec::with_capacity(4096);

    let mut raw_text = String::new();
    let mut utf16_cursor: usize = 0;
    let mut blocks = Vec::new();

    let mut sheet_index: i32 = -1;
    let mut sheet_name = String::new();
    let mut row_index: i32 = -1;
    let mut headers: Vec<String> = Vec::new();
    let mut current_row: Vec<String> = Vec::new();
    let mut in_cell = false;
    let mut cell_repeat: usize = 1;
    let mut cell_text = String::new();
    let mut total_cells: usize = 0;
    const MAX_CELLS: usize = 150_000;

    loop {
        match reader.read_event_into(&mut buf) {
            Ok(Event::Start(e)) => {
                let name = local_name(e.name().as_ref()).to_vec();
                match name.as_slice() {
                    b"table" => {
                        sheet_index += 1;
                        sheet_name = attr_value(&e, b"name", &reader)
                            .unwrap_or_else(|| format!("Sheet {}", sheet_index + 1));
                        row_index = -1;
                        headers.clear();
                    }
                    b"table-row" => {
                        row_index += 1;
                        current_row.clear();
                    }
                    b"table-cell" => {
                        in_cell = true;
                        cell_text.clear();
                        cell_repeat = attr_value(&e, b"number-columns-repeated", &reader)
                            .and_then(|s| s.parse::<usize>().ok())
                            .unwrap_or(1)
                            .clamp(1, 64);
                    }
                    _ => {}
                }
            }
            Ok(Event::Empty(e)) => {
                if local_name(e.name().as_ref()) == b"table-cell" && current_row.len() < 128 {
                    let rep = attr_value(&e, b"number-columns-repeated", &reader)
                        .and_then(|s| s.parse::<usize>().ok())
                        .unwrap_or(1)
                        .clamp(1, 32);
                    for _ in 0..rep {
                        if current_row.len() < 128 {
                            current_row.push(String::new());
                        }
                    }
                }
            }
            Ok(Event::Text(t)) if in_cell => {
                if let Ok(decoded) = t.decode() {
                    if !cell_text.is_empty() && !cell_text.ends_with(' ') {
                        cell_text.push(' ');
                    }
                    cell_text.push_str(&decoded);
                }
            }
            Ok(Event::End(e)) => {
                let name = local_name(e.name().as_ref()).to_vec();
                match name.as_slice() {
                    b"table-cell" if in_cell => {
                        in_cell = false;
                        let val = cell_text.trim().to_string();
                        let repeat = if val.is_empty() {
                            cell_repeat.min(16)
                        } else {
                            cell_repeat
                        };
                        for _ in 0..repeat {
                            if current_row.len() < 128 {
                                current_row.push(val.clone());
                            }
                        }
                    }
                    b"table-row" => {
                        while current_row.last().is_some_and(|s| s.is_empty()) {
                            current_row.pop();
                        }
                        if !current_row.is_empty() && total_cells < MAX_CELLS {
                            total_cells += current_row.len();
                            if headers.is_empty() {
                                headers = current_row.clone();
                            }
                            let formatted: String = current_row
                                .iter()
                                .enumerate()
                                .filter(|(_, v)| !v.is_empty())
                                .map(|(idx, v)| {
                                    let h = headers
                                        .get(idx)
                                        .filter(|s| !s.is_empty())
                                        .map(|s| s.as_str())
                                        .unwrap_or("Col");
                                    format!("{h}: {v}")
                                })
                                .collect::<Vec<_>>()
                                .join(" | ");
                            if !formatted.is_empty() {
                                if !raw_text.is_empty() {
                                    raw_text.push('\n');
                                    utf16_cursor += 1;
                                }
                                let start = utf16_cursor;
                                utf16_cursor += formatted.encode_utf16().count();
                                raw_text.push_str(&formatted);

                                let mut meta = Map::new();
                                meta.insert("kind".into(), Value::String("ods".into()));
                                meta.insert("sheetIndex".into(), Value::from(sheet_index));
                                meta.insert("sheetName".into(), Value::String(sheet_name.clone()));
                                meta.insert("rowStart".into(), Value::from(row_index));
                                meta.insert("rowEnd".into(), Value::from(row_index));
                                blocks.push(ExtractedBlock {
                                    block_type: ExtractedBlockType::TableRow,
                                    text: formatted,
                                    start_offset: start,
                                    end_offset: utf16_cursor,
                                    page_number: None,
                                    heading: Some(sheet_name.clone()),
                                    heading_level: None,
                                    line_start: None,
                                    line_end: None,
                                    location_metadata: meta,
                                });
                            }
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::Eof) => break,
            Err(e) => {
                return Err(FolioError::parse(
                    format!("Malformed ODS XML: {e}"),
                    locator.map(String::from),
                    Some("ods".into()),
                ))
            }
            _ => {}
        }
        buf.clear();
    }

    Ok(ExtractedDocument {
        raw_text,
        format: "ods".into(),
        encoding: "utf-8".into(),
        title: None,
        metadata: Map::new(),
        blocks,
    })
}

/// Parses OpenDocument Presentation (`.odp`) via `SafeZipArchive` + streaming `quick-xml`.
pub fn parse_odp_bytes(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let mut zip = SafeZipArchive::open_bytes(bytes, "odp", "ODP", max_bytes, locator, None)?;
    let xml_bytes = zip.read_bytes("content.xml")?.ok_or_else(|| {
        FolioError::parse(
            "ODP archive is missing content.xml.",
            locator.map(String::from),
            Some("odp".into()),
        )
    })?;

    let mut reader = Reader::from_reader(Cursor::new(xml_bytes));
    reader.config_mut().trim_text(false);
    let mut buf = Vec::with_capacity(4096);

    let mut raw_text = String::new();
    let mut utf16_cursor: usize = 0;
    let mut blocks = Vec::new();
    let mut slide_number: i32 = 0;
    let mut in_notes = false;
    let mut in_para = false;
    let mut para_text = String::new();
    let mut slide_title: Option<String> = None;

    loop {
        match reader.read_event_into(&mut buf) {
            Ok(Event::Start(e)) => {
                let name = local_name(e.name().as_ref()).to_vec();
                match name.as_slice() {
                    b"page" => {
                        slide_number += 1;
                        in_notes = false;
                        slide_title = attr_value(&e, b"name", &reader);
                    }
                    b"notes" => {
                        in_notes = true;
                    }
                    b"p" | b"h" if slide_number > 0 => {
                        in_para = true;
                        para_text.clear();
                    }
                    _ => {}
                }
            }
            Ok(Event::Text(t)) if in_para => {
                if let Ok(decoded) = t.decode() {
                    para_text.push_str(&decoded);
                }
            }
            Ok(Event::End(e)) => {
                let name = local_name(e.name().as_ref()).to_vec();
                match name.as_slice() {
                    b"notes" => {
                        in_notes = false;
                    }
                    b"p" | b"h" if in_para => {
                        in_para = false;
                        let trimmed = para_text.trim().to_string();
                        if !trimmed.is_empty() {
                            if !raw_text.is_empty() {
                                raw_text.push_str("\n\n");
                                utf16_cursor += 2;
                            }
                            let start = utf16_cursor;
                            utf16_cursor += trimmed.encode_utf16().count();
                            raw_text.push_str(&trimmed);
                            let heading = slide_title
                                .clone()
                                .unwrap_or_else(|| format!("Slide {slide_number}"));
                            let mut meta = Map::new();
                            meta.insert("kind".into(), Value::String("odp".into()));
                            meta.insert("slideNumber".into(), Value::from(slide_number));
                            meta.insert(
                                "sectionType".into(),
                                Value::String(if in_notes { "notes" } else { "body" }.into()),
                            );
                            blocks.push(ExtractedBlock {
                                block_type: ExtractedBlockType::Paragraph,
                                text: trimmed,
                                start_offset: start,
                                end_offset: utf16_cursor,
                                page_number: Some(slide_number),
                                heading: Some(heading),
                                heading_level: None,
                                line_start: None,
                                line_end: None,
                                location_metadata: meta,
                            });
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::Eof) => break,
            Err(e) => {
                return Err(FolioError::parse(
                    format!("Malformed ODP XML: {e}"),
                    locator.map(String::from),
                    Some("odp".into()),
                ))
            }
            _ => {}
        }
        buf.clear();
    }

    Ok(ExtractedDocument {
        raw_text,
        format: "odp".into(),
        encoding: "utf-8".into(),
        title: None,
        metadata: Map::new(),
        blocks,
    })
}
