use std::collections::HashSet;
use std::io::{Read, Seek};

use folio_core::{count_utf16_units, FolioError};
use quick_xml::events::{BytesStart, Event};
use quick_xml::{Reader, XmlVersion};
use serde::{Deserialize, Serialize};
use serde_json::{json, Map};

use crate::safe_zip::{
    decode_xml_entity, parse_core_properties, parse_relationships, resolve_relative_path,
    xml_local_name, SafeZipArchive,
};
use crate::types::{ExtractedBlock, ExtractedBlockType, ExtractedDocument};

pub const DEFAULT_MAX_XLSX_CELLS: usize = 250_000;
pub const MAX_XLSX_SHEETS: usize = 100;
pub const MAX_XLSX_ROWS_PER_SHEET: usize = 100_000;
pub const MAX_XLSX_COLS_PER_SHEET: usize = 1_000;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SpreadsheetRowDto {
    pub row_index: usize,
    pub worksheet_row_number: Option<usize>,
    pub cells: Vec<String>,
    pub start_offset: usize,
    pub end_offset: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SpreadsheetSheetDto {
    pub sheet_index: usize,
    pub name: String,
    pub headers: Vec<String>,
    pub rows: Vec<SpreadsheetRowDto>,
    pub column_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SpreadsheetWorkbookDto {
    pub format: String,
    pub title: Option<String>,
    pub author: Option<String>,
    pub raw_text: String,
    pub sheets: Vec<SpreadsheetSheetDto>,
    pub total_cells_extracted: usize,
    pub truncated: bool,
}

/// Zero-DOM streaming OOXML `.xlsx`/`.xlsm` parser matching Dart `XlsxDocumentParser` 1:1.
pub fn parse_xlsx_bytes(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let mut zip = SafeZipArchive::open_bytes(
        bytes,
        "xlsx",
        "XLSX",
        max_bytes,
        locator,
        Some("Spreadsheet is password-protected or uses the legacy binary .xls format."),
    )?;
    let wb = parse_xlsx_workbook_from_zip(&mut zip, DEFAULT_MAX_XLSX_CELLS, locator)?;
    Ok(xlsx_workbook_to_extracted(wb))
}

pub fn parse_xlsx_workbook_from_zip<R: Read + Seek>(
    zip: &mut SafeZipArchive<R>,
    max_cells: usize,
    locator: Option<&str>,
) -> Result<SpreadsheetWorkbookDto, FolioError> {
    let loc = locator.map(|s| s.to_string());
    let wb_xml = zip.read_utf8("xl/workbook.xml")?.ok_or_else(|| {
        FolioError::parse(
            "XLSX archive is missing xl/workbook.xml.",
            loc.clone(),
            Some("xlsx".to_string()),
        )
    })?;

    let core_xml = zip.read_utf8("docProps/core.xml")?;
    let core = parse_core_properties(core_xml.as_deref());
    let rels = parse_relationships(zip.read_utf8("xl/_rels/workbook.xml.rels")?.as_deref());
    let shared_strings = parse_shared_strings(zip.read_utf8("xl/sharedStrings.xml")?.as_deref());
    let date_style_indices = parse_date_style_indices(zip.read_utf8("xl/styles.xml")?.as_deref());

    let sheet_defs = parse_workbook_sheets(&wb_xml, &rels, zip)?;
    if sheet_defs.is_empty() {
        return Err(FolioError::parse(
            "XLSX workbook contains no readable worksheets.",
            loc,
            Some("xlsx".to_string()),
        ));
    }

    let mut raw_text = String::new();
    let mut raw_u16_len = 0usize;
    let mut sheets = Vec::new();
    let mut total_cells = 0usize;
    let mut truncated = false;

    for (sheet_idx, (name, path)) in sheet_defs.into_iter().take(MAX_XLSX_SHEETS).enumerate() {
        let Some(sheet_xml) = zip.read_utf8(&path)? else {
            continue;
        };
        let (raw_rows, sheet_truncated) = parse_worksheet_rows(
            &sheet_xml,
            &shared_strings,
            &date_style_indices,
            max_cells.saturating_sub(total_cells),
        );
        if sheet_truncated {
            truncated = true;
        }
        if raw_rows.is_empty() {
            continue;
        }

        let col_count = raw_rows
            .iter()
            .map(|(_, cells)| cells.len())
            .max()
            .unwrap_or(0)
            .min(MAX_XLSX_COLS_PER_SHEET);
        if col_count == 0 {
            continue;
        }

        let first_row_cells = &raw_rows[0].1;
        let headers: Vec<String> = (0..col_count)
            .map(|c| {
                first_row_cells
                    .get(c)
                    .map(|s| s.trim())
                    .filter(|s| !s.is_empty())
                    .map(|s| s.to_string())
                    .unwrap_or_else(|| excel_col_name(c))
            })
            .collect();

        if !raw_text.is_empty() {
            raw_text.push_str("\n\n");
            raw_u16_len += 2;
        }
        raw_text.push_str(&name);
        raw_u16_len += count_utf16_units(&name);

        let mut rows = Vec::new();
        for (data_idx, (ws_row_num, mut cells)) in raw_rows.into_iter().skip(1).enumerate() {
            cells.truncate(col_count);
            cells.resize(col_count, String::new());
            total_cells += cells.iter().filter(|c| !c.trim().is_empty()).count();
            let formatted = format_row_text(&headers, &cells);
            if formatted.is_empty() {
                continue;
            }
            raw_text.push('\n');
            raw_u16_len += 1;
            let start_offset = raw_u16_len;
            raw_text.push_str(&formatted);
            raw_u16_len += count_utf16_units(&formatted);
            let end_offset = raw_u16_len;

            rows.push(SpreadsheetRowDto {
                row_index: data_idx,
                worksheet_row_number: Some(ws_row_num),
                cells,
                start_offset,
                end_offset,
            });
        }

        sheets.push(SpreadsheetSheetDto {
            sheet_index: sheet_idx,
            name,
            headers,
            rows,
            column_count: col_count,
        });

        if total_cells >= max_cells {
            truncated = true;
            break;
        }
    }

    Ok(SpreadsheetWorkbookDto {
        format: "xlsx".to_string(),
        title: core.title,
        author: core.author,
        raw_text,
        sheets,
        total_cells_extracted: total_cells,
        truncated,
    })
}

pub fn xlsx_workbook_to_extracted(wb: SpreadsheetWorkbookDto) -> ExtractedDocument {
    let mut blocks = Vec::new();
    for sheet in &wb.sheets {
        let headers_capped: Vec<&str> = sheet.headers.iter().take(32).map(String::as_str).collect();
        for row in &sheet.rows {
            let formatted = format_row_text(&sheet.headers, &row.cells);
            if formatted.is_empty() {
                continue;
            }
            let mut meta = Map::new();
            meta.insert("kind".to_string(), json!("xlsx"));
            meta.insert("sheetIndex".to_string(), json!(sheet.sheet_index));
            meta.insert("sheetName".to_string(), json!(sheet.name));
            meta.insert("rowIndex".to_string(), json!(row.row_index));
            meta.insert("rowStart".to_string(), json!(row.row_index));
            meta.insert("rowEnd".to_string(), json!(row.row_index));
            if let Some(ws_row) = row.worksheet_row_number {
                meta.insert("worksheetRowNumber".to_string(), json!(ws_row));
            }
            meta.insert("columnCount".to_string(), json!(sheet.column_count));
            meta.insert("headers".to_string(), json!(headers_capped));

            blocks.push(ExtractedBlock {
                block_type: ExtractedBlockType::TableRow,
                text: formatted,
                start_offset: row.start_offset,
                end_offset: row.end_offset,
                page_number: None,
                heading: Some(sheet.name.clone()),
                heading_level: None,
                line_start: None,
                line_end: None,
                location_metadata: meta,
            });
        }
    }

    let mut metadata = Map::new();
    if let Some(ref v) = wb.title {
        metadata.insert("title".to_string(), json!(v));
    }
    if let Some(ref v) = wb.author {
        metadata.insert("author".to_string(), json!(v));
    }
    metadata.insert("sheetCount".to_string(), json!(wb.sheets.len()));
    metadata.insert(
        "sheetNames".to_string(),
        json!(wb
            .sheets
            .iter()
            .map(|s| s.name.as_str())
            .collect::<Vec<_>>()),
    );
    metadata.insert(
        "totalCellsExtracted".to_string(),
        json!(wb.total_cells_extracted),
    );
    metadata.insert("truncated".to_string(), json!(wb.truncated));

    ExtractedDocument {
        raw_text: wb.raw_text,
        format: "xlsx".to_string(),
        encoding: "ooxml-utf-8".to_string(),
        title: wb.title,
        metadata,
        blocks,
    }
}

fn format_row_text(headers: &[String], cells: &[String]) -> String {
    let mut parts = Vec::new();
    for (col, raw) in cells.iter().enumerate() {
        let cell = raw.trim();
        if cell.is_empty() {
            continue;
        }
        let header = headers
            .get(col)
            .map(|h| h.trim())
            .filter(|h| !h.is_empty())
            .map(|h| h.to_string())
            .unwrap_or_else(|| excel_col_name(col));
        parts.push(format!("{header}: {cell}"));
    }
    parts.join(" | ")
}

fn parse_workbook_sheets<R: Read + Seek>(
    wb_xml: &str,
    rels: &std::collections::HashMap<String, crate::safe_zip::OoxmlRel>,
    zip: &SafeZipArchive<R>,
) -> Result<Vec<(String, String)>, FolioError> {
    let mut sheets = Vec::new();
    let mut reader = Reader::from_str(wb_xml);
    let mut fallback_idx = 1usize;

    loop {
        match reader.read_event() {
            Ok(Event::Empty(e)) | Ok(Event::Start(e)) => {
                if xml_local_name(e.name().into_inner()) == b"sheet" {
                    let name = attr_val(&e, b"name", &reader)
                        .unwrap_or_else(|| format!("Sheet{fallback_idx}"));
                    let r_id = attr_val(&e, b"id", &reader);
                    let path = r_id
                        .as_deref()
                        .and_then(|id| rels.get(id))
                        .and_then(|rel| resolve_relative_path("xl/workbook.xml", &rel.target))
                        .filter(|p| zip.contains_path(p))
                        .unwrap_or_else(|| format!("xl/worksheets/sheet{fallback_idx}.xml"));
                    if zip.contains_path(&path) {
                        sheets.push((name, path));
                    }
                    fallback_idx += 1;
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    Ok(sheets)
}

fn parse_shared_strings(xml: Option<&str>) -> Vec<String> {
    let mut out = Vec::new();
    let Some(xml) = xml else {
        return out;
    };
    let mut reader = Reader::from_str(xml);
    let mut in_si = false;
    let mut in_t = false;
    let mut cur = String::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = xml_local_name(e.name().into_inner());
                if local == b"si" {
                    in_si = true;
                    cur.clear();
                } else if in_si && local == b"t" {
                    in_t = true;
                }
            }
            Ok(Event::Text(e)) if in_t => {
                if let Ok(t) = e.decode() {
                    cur.push_str(&t);
                }
            }
            Ok(Event::GeneralRef(e)) if in_t => {
                if let Some(ch) = decode_xml_entity(e.as_ref()) {
                    cur.push_str(&ch);
                }
            }
            Ok(Event::End(e)) => {
                let local = xml_local_name(e.name().into_inner());
                if local == b"t" {
                    in_t = false;
                } else if local == b"si" && in_si {
                    in_si = false;
                    out.push(std::mem::take(&mut cur));
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    out
}

fn parse_date_style_indices(xml: Option<&str>) -> HashSet<usize> {
    let mut date_styles = HashSet::new();
    let Some(xml) = xml else {
        return date_styles;
    };
    let mut custom_date_fmt_ids = HashSet::new();
    let mut reader = Reader::from_str(xml);
    let mut in_cell_xfs = false;
    let mut xf_index = 0usize;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = xml_local_name(e.name().into_inner());
                if local == b"cellXfs" {
                    in_cell_xfs = true;
                    xf_index = 0;
                } else if local == b"numFmt" {
                    if let (Some(id), Some(code)) = (
                        attr_val(&e, b"numFmtId", &reader).and_then(|v| v.parse::<u32>().ok()),
                        attr_val(&e, b"formatCode", &reader),
                    ) {
                        if looks_like_excel_date_format(&code) {
                            custom_date_fmt_ids.insert(id);
                        }
                    }
                } else if in_cell_xfs && local == b"xf" {
                    if let Some(id) =
                        attr_val(&e, b"numFmtId", &reader).and_then(|v| v.parse::<u32>().ok())
                    {
                        if is_builtin_excel_date_id(id) || custom_date_fmt_ids.contains(&id) {
                            date_styles.insert(xf_index);
                        }
                    }
                    xf_index += 1;
                }
            }
            Ok(Event::Empty(e)) => {
                let local = xml_local_name(e.name().into_inner());
                if local == b"numFmt" {
                    if let (Some(id), Some(code)) = (
                        attr_val(&e, b"numFmtId", &reader).and_then(|v| v.parse::<u32>().ok()),
                        attr_val(&e, b"formatCode", &reader),
                    ) {
                        if looks_like_excel_date_format(&code) {
                            custom_date_fmt_ids.insert(id);
                        }
                    }
                } else if in_cell_xfs && local == b"xf" {
                    if let Some(id) =
                        attr_val(&e, b"numFmtId", &reader).and_then(|v| v.parse::<u32>().ok())
                    {
                        if is_builtin_excel_date_id(id) || custom_date_fmt_ids.contains(&id) {
                            date_styles.insert(xf_index);
                        }
                    }
                    xf_index += 1;
                }
            }
            Ok(Event::End(e)) => {
                if xml_local_name(e.name().into_inner()) == b"cellXfs" {
                    in_cell_xfs = false;
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    date_styles
}

fn is_builtin_excel_date_id(id: u32) -> bool {
    matches!(id, 14..=22 | 45..=47)
}

fn looks_like_excel_date_format(code: &str) -> bool {
    let lower = code.to_ascii_lowercase();
    (lower.contains("yy") || lower.contains("dd") || lower.contains("mm"))
        && !lower.contains("0.0")
        && !lower.contains('#')
}

fn parse_worksheet_rows(
    sheet_xml: &str,
    shared_strings: &[String],
    date_styles: &HashSet<usize>,
    cell_budget: usize,
) -> (Vec<(usize, Vec<String>)>, bool) {
    let mut rows: Vec<(usize, Vec<String>)> = Vec::new();
    let mut reader = Reader::from_str(sheet_xml);
    let mut cells_used = 0usize;
    let mut truncated = false;

    let mut in_row = false;
    let mut cur_ws_row_num = 0usize;
    let mut cur_cells: Vec<String> = Vec::new();
    let mut next_col = 0usize;

    let mut in_cell = false;
    let mut cell_col = 0usize;
    let mut cell_type = String::new();
    let mut cell_style: Option<usize> = None;
    let mut in_v = false;
    let mut in_is = false;
    let mut in_t = false;
    let mut in_f = false;
    let mut val_buf = String::new();
    let mut formula_buf = String::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = xml_local_name(e.name().into_inner());
                match local {
                    b"row" => {
                        if rows.len() >= MAX_XLSX_ROWS_PER_SHEET {
                            truncated = true;
                            break;
                        }
                        in_row = true;
                        cur_ws_row_num = attr_val(&e, b"r", &reader)
                            .and_then(|v| v.parse::<usize>().ok())
                            .unwrap_or(rows.len() + 1);
                        cur_cells.clear();
                        next_col = 0;
                    }
                    b"c" if in_row => {
                        in_cell = true;
                        cell_col = attr_val(&e, b"r", &reader)
                            .and_then(|r| parse_cell_col(&r))
                            .unwrap_or(next_col);
                        next_col = cell_col + 1;
                        cell_type = attr_val(&e, b"t", &reader).unwrap_or_default();
                        cell_style =
                            attr_val(&e, b"s", &reader).and_then(|v| v.parse::<usize>().ok());
                        val_buf.clear();
                        formula_buf.clear();
                    }
                    b"v" if in_cell => in_v = true,
                    b"is" if in_cell => in_is = true,
                    b"t" if in_cell && in_is => in_t = true,
                    b"f" if in_cell => in_f = true,
                    _ => {}
                }
            }
            Ok(Event::Text(e)) => {
                if let Ok(t) = e.decode() {
                    if in_v || in_t {
                        val_buf.push_str(&t);
                    } else if in_f {
                        formula_buf.push_str(&t);
                    }
                }
            }
            Ok(Event::GeneralRef(e)) => {
                if let Some(ch) = decode_xml_entity(e.as_ref()) {
                    if in_v || in_t {
                        val_buf.push_str(&ch);
                    } else if in_f {
                        formula_buf.push_str(&ch);
                    }
                }
            }
            Ok(Event::End(e)) => {
                let local = xml_local_name(e.name().into_inner());
                match local {
                    b"v" => in_v = false,
                    b"t" => in_t = false,
                    b"is" => in_is = false,
                    b"f" => in_f = false,
                    b"c" if in_cell => {
                        in_cell = false;
                        if cell_col < MAX_XLSX_COLS_PER_SHEET {
                            let resolved = resolve_cell_value(
                                &cell_type,
                                cell_style,
                                &val_buf,
                                &formula_buf,
                                shared_strings,
                                date_styles,
                            );
                            if !resolved.is_empty() {
                                if cur_cells.len() <= cell_col {
                                    cur_cells.resize(cell_col + 1, String::new());
                                }
                                cur_cells[cell_col] = resolved;
                                cells_used += 1;
                                if cells_used >= cell_budget {
                                    truncated = true;
                                }
                            }
                        }
                    }
                    b"row" if in_row => {
                        in_row = false;
                        if cur_cells.iter().any(|c| !c.trim().is_empty()) {
                            rows.push((cur_ws_row_num, std::mem::take(&mut cur_cells)));
                        }
                        if truncated {
                            break;
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }

    (rows, truncated)
}

fn resolve_cell_value(
    cell_type: &str,
    style: Option<usize>,
    raw_val: &str,
    formula: &str,
    shared_strings: &[String],
    date_styles: &HashSet<usize>,
) -> String {
    let trimmed = raw_val.trim();
    match cell_type {
        "s" => trimmed
            .parse::<usize>()
            .ok()
            .and_then(|idx| shared_strings.get(idx))
            .cloned()
            .unwrap_or_default(),
        "inlineStr" | "str" | "e" => raw_val.to_string(),
        "b" => if trimmed == "1" { "TRUE" } else { "FALSE" }.to_string(),
        _ => {
            if !trimmed.is_empty() {
                if let Some(s_idx) = style {
                    if date_styles.contains(&s_idx) {
                        if let Ok(serial) = trimmed.parse::<f64>() {
                            if let Some(iso) = excel_serial_to_iso_date(serial) {
                                return iso;
                            }
                        }
                    }
                }
                trimmed.to_string()
            } else if !formula.trim().is_empty() {
                format!("={}", formula.trim())
            } else {
                String::new()
            }
        }
    }
}

fn excel_serial_to_iso_date(serial: f64) -> Option<String> {
    if !serial.is_finite() || serial < 1.0 || serial > 2_958_465.0 {
        return None;
    }
    // Excel epoch: 1899-12-30 (accounts for Excel 1900 leap-year bug).
    let days = serial.floor() as i64;
    let unix_days = days - 25569; // 1970-01-01 is serial 25569
    let (y, m, d) = civil_from_days(unix_days);
    Some(format!("{y:04}-{m:02}-{d:02}"))
}

/// Howard Hinnant's civil-from-days algorithm (zero external chrono dependency!).
fn civil_from_days(z: i64) -> (i64, u32, u32) {
    let z = z + 719468;
    let era = if z >= 0 { z } else { z - 146096 } / 146097;
    let doe = (z - era * 146097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y = (yoe as i64) + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = if m <= 2 { y + 1 } else { y };
    (y, m as u32, d as u32)
}

fn parse_cell_col(cell_ref: &str) -> Option<usize> {
    let mut col = 0usize;
    let mut seen = false;
    for b in cell_ref.bytes() {
        if b.is_ascii_alphabetic() {
            seen = true;
            col = col * 26 + ((b.to_ascii_uppercase() - b'A') as usize + 1);
        } else {
            break;
        }
    }
    if seen {
        Some(col - 1)
    } else {
        None
    }
}

fn excel_col_name(mut col: usize) -> String {
    let mut chars = Vec::new();
    loop {
        chars.push((b'A' + (col % 26) as u8) as char);
        if col < 26 {
            break;
        }
        col = (col / 26) - 1;
    }
    chars.reverse();
    chars.into_iter().collect()
}

fn attr_val(e: &BytesStart<'_>, target: &[u8], reader: &Reader<&[u8]>) -> Option<String> {
    for attr in e.attributes().flatten() {
        if xml_local_name(attr.key.as_ref()) == target {
            return attr
                .decoded_and_normalized_value(XmlVersion::Implicit1_0, reader.decoder())
                .ok()
                .map(|c| c.into_owned());
        }
    }
    None
}
