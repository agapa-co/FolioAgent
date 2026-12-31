use folio_core::{count_utf16_units, FolioError};
use serde::{Deserialize, Serialize};
use serde_json::{json, Map};

use crate::decoding::{decode_document_text, LineOffsetIndex};
use crate::types::{ExtractedBlock, ExtractedBlockType, ExtractedDocument};

pub const MAX_CSV_ROWS: usize = 200_000;
pub const MAX_CSV_COLUMNS: usize = 1_000;
pub const MAX_CSV_CELL_LENGTH: usize = 512 * 1024;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CsvRowDto {
    pub row_index: usize,
    pub cells: Vec<String>,
    pub start_offset: usize,
    pub end_offset: usize,
    pub line_start: i32,
    pub line_end: i32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CsvTableDto {
    pub delimiter: String,
    pub headers: Vec<String>,
    pub rows: Vec<CsvRowDto>,
    pub column_count: usize,
}

/// RFC-4180 streaming CSV/TSV parser matching Dart `CsvDocumentParser` 1:1 (delimiter detection,
/// quoted multiline fields, `""` escaping, safety caps, exact UTF-16 offsets & line numbers).
pub fn parse_csv(
    bytes: &[u8],
    file_name: &str,
    mime_type: &str,
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let decoded = decode_document_text(bytes, max_bytes, locator, Some("csv"))?;
    let raw = decoded.text;
    let is_tsv = file_name.to_ascii_lowercase().ends_with(".tsv")
        || mime_type.eq_ignore_ascii_case("text/tab-separated-values");
    let preferred = if is_tsv { Some('\t') } else { None };

    let table = parse_table(&raw, preferred, locator)?;
    let mut blocks = Vec::with_capacity(table.rows.len());

    let heading_summary = if table.headers.is_empty() {
        None
    } else {
        Some(
            table
                .headers
                .iter()
                .take(6)
                .cloned()
                .collect::<Vec<_>>()
                .join(" · "),
        )
    };

    for row in &table.rows {
        let mut parts = Vec::new();
        for (col, raw_cell) in row.cells.iter().enumerate() {
            let cell = raw_cell.trim();
            if cell.is_empty() {
                continue;
            }
            let header = table
                .headers
                .get(col)
                .map(|h| h.trim())
                .filter(|h| !h.is_empty())
                .map(|h| h.to_string())
                .unwrap_or_else(|| format!("Column {}", col + 1));
            parts.push(format!("{header}: {cell}"));
        }
        if parts.is_empty() {
            continue;
        }
        let mut meta = Map::new();
        meta.insert("kind".to_string(), json!("csv"));
        meta.insert("rowIndex".to_string(), json!(row.row_index));
        meta.insert("rowStart".to_string(), json!(row.row_index));
        meta.insert("rowEnd".to_string(), json!(row.row_index));
        meta.insert("lineStart".to_string(), json!(row.line_start));
        meta.insert("lineEnd".to_string(), json!(row.line_end));
        meta.insert("delimiter".to_string(), json!(table.delimiter));
        meta.insert("columnCount".to_string(), json!(table.column_count));

        blocks.push(ExtractedBlock {
            block_type: ExtractedBlockType::TableRow,
            text: parts.join(" | "),
            start_offset: row.start_offset,
            end_offset: row.end_offset,
            page_number: None,
            heading: heading_summary.clone(),
            heading_level: None,
            line_start: Some(row.line_start),
            line_end: Some(row.line_end),
            location_metadata: meta,
        });
    }

    if blocks.is_empty() && table.headers.iter().any(|h| !h.trim().is_empty()) {
        let mut meta = Map::new();
        meta.insert("kind".to_string(), json!("csv"));
        meta.insert("rowIndex".to_string(), json!(0));
        meta.insert("rowStart".to_string(), json!(0));
        meta.insert("rowEnd".to_string(), json!(0));
        meta.insert("lineStart".to_string(), json!(1));
        meta.insert("lineEnd".to_string(), json!(1));
        meta.insert("delimiter".to_string(), json!(table.delimiter));
        meta.insert("columnCount".to_string(), json!(table.column_count));

        blocks.push(ExtractedBlock {
            block_type: ExtractedBlockType::Heading,
            text: table.headers.join(" | "),
            start_offset: 0,
            end_offset: count_utf16_units(&raw),
            page_number: None,
            heading: None,
            heading_level: None,
            line_start: Some(1),
            line_end: Some(1),
            location_metadata: meta,
        });
    }

    let mut metadata = Map::new();
    metadata.insert("delimiter".to_string(), json!(table.delimiter));
    metadata.insert("headers".to_string(), json!(table.headers));
    metadata.insert("rowCount".to_string(), json!(table.rows.len()));
    metadata.insert("columnCount".to_string(), json!(table.column_count));

    Ok(ExtractedDocument {
        raw_text: raw,
        format: "csv".to_string(),
        encoding: decoded.encoding,
        title: None,
        metadata,
        blocks,
    })
}

pub fn parse_table(
    raw: &str,
    preferred_delimiter: Option<char>,
    locator: Option<&str>,
) -> Result<CsvTableDto, FolioError> {
    if raw.trim().is_empty() {
        return Ok(CsvTableDto {
            delimiter: preferred_delimiter.unwrap_or(',').to_string(),
            headers: Vec::new(),
            rows: Vec::new(),
            column_count: 0,
        });
    }

    let delimiter = preferred_delimiter.unwrap_or_else(|| detect_delimiter(raw));
    let delim_u16 = delimiter as u16;
    let line_index = LineOffsetIndex::build(raw);

    let units: Vec<u16> = raw.encode_utf16().collect();
    let len = units.len();
    let mut i = 0usize;

    let mut parsed_records: Vec<(Vec<String>, usize, usize)> = Vec::new();
    let mut cell_units: Vec<u16> = Vec::with_capacity(128);

    while i < len {
        if parsed_records.len() >= MAX_CSV_ROWS {
            return Err(FolioError::parse(
                format!("CSV exceeds maximum supported row limit ({MAX_CSV_ROWS} rows)."),
                locator.map(|s| s.to_string()),
                Some("csv".to_string()),
            ));
        }

        let record_start = i;
        let mut cells: Vec<String> = Vec::new();
        cell_units.clear();
        let mut in_quotes = false;
        let mut field_started = false;
        let mut record_end = i;

        while i < len {
            let code = units[i];
            if in_quotes {
                if code == 0x22 {
                    if i + 1 < len && units[i + 1] == 0x22 {
                        cell_units.push(0x22);
                        i += 2;
                    } else {
                        in_quotes = false;
                        i += 1;
                    }
                } else {
                    if cell_units.len() >= MAX_CSV_CELL_LENGTH {
                        return Err(FolioError::parse(
                            "CSV cell exceeds maximum supported length.",
                            locator.map(|s| s.to_string()),
                            Some("csv".to_string()),
                        ));
                    }
                    cell_units.push(code);
                    i += 1;
                }
                record_end = i;
                continue;
            }

            if !field_started && code == 0x22 {
                in_quotes = true;
                field_started = true;
                i += 1;
                record_end = i;
                continue;
            }

            if code == delim_u16 {
                if cells.len() >= MAX_CSV_COLUMNS {
                    return Err(FolioError::parse(
                        format!("CSV exceeds maximum supported column limit ({MAX_CSV_COLUMNS})."),
                        locator.map(|s| s.to_string()),
                        Some("csv".to_string()),
                    ));
                }
                cells.push(String::from_utf16_lossy(&cell_units));
                cell_units.clear();
                field_started = false;
                i += 1;
                record_end = i;
                continue;
            }

            if code == 0x0D || code == 0x0A {
                record_end = i;
                if code == 0x0D && i + 1 < len && units[i + 1] == 0x0A {
                    i += 2;
                } else {
                    i += 1;
                }
                break;
            }

            field_started = true;
            if cell_units.len() >= MAX_CSV_CELL_LENGTH {
                return Err(FolioError::parse(
                    "CSV cell exceeds maximum supported length.",
                    locator.map(|s| s.to_string()),
                    Some("csv".to_string()),
                ));
            }
            cell_units.push(code);
            i += 1;
            record_end = i;
        }

        cells.push(String::from_utf16_lossy(&cell_units));
        let is_blank = cells.len() == 1 && cells[0].trim().is_empty();
        if !is_blank {
            parsed_records.push((cells, record_start, record_end));
        }
    }

    if parsed_records.is_empty() {
        return Ok(CsvTableDto {
            delimiter: delimiter.to_string(),
            headers: Vec::new(),
            rows: Vec::new(),
            column_count: 0,
        });
    }

    let column_count = parsed_records
        .iter()
        .map(|(c, _, _)| c.len())
        .max()
        .unwrap_or(0);
    let raw_headers = &parsed_records[0].0;
    let headers: Vec<String> = (0..column_count)
        .map(|col| {
            raw_headers
                .get(col)
                .map(|s| s.trim())
                .filter(|s| !s.is_empty())
                .map(|s| s.to_string())
                .unwrap_or_else(|| format!("Column {}", col + 1))
        })
        .collect();

    let mut rows = Vec::with_capacity(parsed_records.len().saturating_sub(1));
    for (r_idx, (cells, start, end)) in parsed_records.into_iter().skip(1).enumerate() {
        let mut padded = cells;
        padded.resize(column_count, String::new());
        let line_start = line_index.line_number_at(start);
        let line_end = line_index.line_number_at(if end > start { end - 1 } else { start });
        rows.push(CsvRowDto {
            row_index: r_idx,
            cells: padded,
            start_offset: start,
            end_offset: end,
            line_start,
            line_end,
        });
    }

    Ok(CsvTableDto {
        delimiter: delimiter.to_string(),
        headers,
        rows,
        column_count,
    })
}

pub fn detect_delimiter(raw: &str) -> char {
    const CANDIDATES: [char; 4] = [',', ';', '\t', '|'];
    let mut sample_lines = Vec::new();
    for line in raw.lines() {
        if !line.trim().is_empty() {
            sample_lines.push(line);
            if sample_lines.len() >= 10 {
                break;
            }
        }
    }
    if sample_lines.is_empty() {
        return ',';
    }

    let mut best = ',';
    let mut best_score = -1.0f64;
    for candidate in CANDIDATES {
        let counts: Vec<usize> = sample_lines
            .iter()
            .map(|l| count_unquoted_delimiter(l, candidate))
            .collect();
        let total: usize = counts.iter().sum();
        if total == 0 {
            continue;
        }
        let first = counts[0];
        let consistent = counts.iter().filter(|&&c| c == first && c > 0).count();
        let score = (consistent as f64) * 100.0 + (total as f64);
        if score > best_score {
            best_score = score;
            best = candidate;
        }
    }
    best
}

fn count_unquoted_delimiter(line: &str, delim: char) -> usize {
    let mut in_quotes = false;
    let mut count = 0usize;
    let mut chars = line.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '"' {
            if in_quotes && chars.peek() == Some(&'"') {
                chars.next();
            } else {
                in_quotes = !in_quotes;
            }
        } else if !in_quotes && c == delim {
            count += 1;
        }
    }
    count
}
