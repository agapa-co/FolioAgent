use std::collections::HashMap;
use std::io::{Read, Seek};

use folio_core::{count_utf16_units, FolioError};
use quick_xml::events::{BytesStart, Event};
use quick_xml::{Reader, XmlVersion};
use serde::{Deserialize, Serialize};
use serde_json::{json, Map};

use crate::markdown::slugify_heading;
use crate::safe_zip::{decode_xml_entity, parse_core_properties, xml_local_name, SafeZipArchive};
use crate::types::{ExtractedBlock, ExtractedBlockType, ExtractedDocument};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DocxTextRunDto {
    pub text: String,
    pub bold: bool,
    pub italic: bool,
    pub underline: bool,
    pub monospace: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum DocxBlockNodeDto {
    Paragraph {
        id: String,
        paragraph_index: usize,
        text: String,
        runs: Vec<DocxTextRunDto>,
        heading_level: Option<i32>,
        is_list_item: bool,
        list_indent_level: i32,
        section_anchor: Option<String>,
        heading_path: Option<String>,
        start_offset: usize,
        end_offset: usize,
    },
    Table {
        id: String,
        table_index: usize,
        rows: Vec<DocxTableRowDto>,
        column_count: usize,
        heading_path: Option<String>,
        start_offset: usize,
        end_offset: usize,
    },
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DocxTableRowDto {
    pub id: String,
    pub row_index: usize,
    pub cells: Vec<String>,
    pub row_text: String,
    pub start_offset: usize,
    pub end_offset: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DocxOutlineItemDto {
    pub paragraph_id: String,
    pub title: String,
    pub level: i32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DocxDocumentModelDto {
    pub title: Option<String>,
    pub author: Option<String>,
    pub subject: Option<String>,
    pub keywords: Option<String>,
    pub raw_text: String,
    pub nodes: Vec<DocxBlockNodeDto>,
    pub outline: Vec<DocxOutlineItemDto>,
}

/// Zero-DOM streaming OOXML `.docx` parser matching Dart `DocxDocumentParser` 1:1.
pub fn parse_docx_bytes(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let mut zip = SafeZipArchive::open_bytes(
        bytes,
        "docx",
        "DOCX",
        max_bytes,
        locator,
        Some("Document is password-protected or uses the legacy binary .doc format, which cannot be indexed."),
    )?;
    let model = parse_docx_model_from_zip(&mut zip, locator)?;
    Ok(docx_model_to_extracted(model))
}

pub fn parse_docx_model_bytes(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<DocxDocumentModelDto, FolioError> {
    let mut zip = SafeZipArchive::open_bytes(
        bytes,
        "docx",
        "DOCX",
        max_bytes,
        locator,
        Some("Document is password-protected or uses the legacy binary .doc format, which cannot be indexed."),
    )?;
    parse_docx_model_from_zip(&mut zip, locator)
}

pub fn parse_docx_model_from_zip<R: Read + Seek>(
    zip: &mut SafeZipArchive<R>,
    locator: Option<&str>,
) -> Result<DocxDocumentModelDto, FolioError> {
    let loc = locator.map(|s| s.to_string());
    if !zip.contains_path("word/document.xml") {
        return Err(FolioError::parse(
            "DOCX archive is missing word/document.xml.",
            loc,
            Some("docx".to_string()),
        ));
    }

    let core_xml = zip.read_utf8("docProps/core.xml")?;
    let styles_xml = zip.read_utf8("word/styles.xml")?;
    let doc_xml = zip.read_utf8("word/document.xml")?.ok_or_else(|| {
        FolioError::parse(
            "DOCX word/document.xml is empty.",
            loc.clone(),
            Some("docx".to_string()),
        )
    })?;
    if doc_xml.trim().is_empty() {
        return Err(FolioError::parse(
            "DOCX word/document.xml is empty.",
            loc,
            Some("docx".to_string()),
        ));
    }

    let core = parse_core_properties(core_xml.as_deref());
    let heading_styles = parse_heading_style_levels(styles_xml.as_deref());

    let mut raw_text = String::new();
    let mut raw_u16_len = 0usize;
    let mut nodes: Vec<DocxBlockNodeDto> = Vec::new();
    let mut outline: Vec<DocxOutlineItemDto> = Vec::new();
    let mut heading_stack: Vec<(i32, String)> = Vec::new();
    let mut para_counter = 0usize;
    let mut table_counter = 0usize;

    let mut reader = Reader::from_str(&doc_xml);
    let mut found_body = false;
    let mut in_body = false;

    // Streaming parser state for current body paragraph or table.
    let mut table_depth = 0usize;
    let mut cur_table_rows: Vec<Vec<String>> = Vec::new();
    let mut cur_row_cells: Vec<String> = Vec::new();
    let mut cur_cell_paras: Vec<String> = Vec::new();
    let mut in_tc = false;
    let mut in_tr = false;

    let mut in_p = false;
    let mut p_text = String::new();
    let mut p_runs: Vec<DocxTextRunDto> = Vec::new();
    let mut p_heading_level: Option<i32> = None;
    let mut p_is_list = false;
    let mut p_list_indent = 0i32;

    let mut in_ppr = false;
    let mut in_r = false;
    let mut in_rpr = false;
    let mut in_t = false;
    let mut r_bold = false;
    let mut r_italic = false;
    let mut r_underline = false;
    let mut r_mono = false;
    let mut r_text = String::new();
    let mut in_deleted = false;

    let push_paragraph = |text: &str,
                          runs: Vec<DocxTextRunDto>,
                          heading_level: Option<i32>,
                          is_list_item: bool,
                          list_indent_level: i32,
                          raw_text: &mut String,
                          raw_u16_len: &mut usize,
                          nodes: &mut Vec<DocxBlockNodeDto>,
                          outline: &mut Vec<DocxOutlineItemDto>,
                          heading_stack: &mut Vec<(i32, String)>,
                          para_counter: &mut usize| {
        let cleaned = text.trim();
        if cleaned.is_empty() {
            return;
        }
        let pid = format!("p-{para_counter}");
        let p_idx = *para_counter;
        *para_counter += 1;

        if !raw_text.is_empty() {
            raw_text.push_str("\n\n");
            *raw_u16_len += 2;
        }
        let start_offset = *raw_u16_len;
        raw_text.push_str(cleaned);
        *raw_u16_len += count_utf16_units(cleaned);
        let end_offset = *raw_u16_len;

        let mut section_anchor = None;
        if let Some(lvl) = heading_level {
            while heading_stack.last().is_some_and(|(l, _)| *l >= lvl) {
                heading_stack.pop();
            }
            heading_stack.push((lvl, cleaned.to_string()));
            section_anchor = Some(slugify_heading(cleaned));
            outline.push(DocxOutlineItemDto {
                paragraph_id: pid.clone(),
                title: cleaned.to_string(),
                level: lvl,
            });
        }

        let heading_path = if heading_stack.is_empty() {
            None
        } else {
            Some(
                heading_stack
                    .iter()
                    .map(|(_, t)| t.as_str())
                    .collect::<Vec<_>>()
                    .join(" > "),
            )
        };

        nodes.push(DocxBlockNodeDto::Paragraph {
            id: pid,
            paragraph_index: p_idx,
            text: cleaned.to_string(),
            runs,
            heading_level,
            is_list_item,
            list_indent_level,
            section_anchor,
            heading_path,
            start_offset,
            end_offset,
        });
    };

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = xml_local_name(e.name().into_inner());
                if !in_body {
                    if local == b"body" {
                        found_body = true;
                        in_body = true;
                    }
                    continue;
                }
                match local {
                    b"del" | b"delText" => in_deleted = true,
                    b"tbl" => {
                        table_depth += 1;
                        if table_depth == 1 {
                            cur_table_rows.clear();
                        }
                    }
                    b"tr" if table_depth == 1 => {
                        in_tr = true;
                        cur_row_cells.clear();
                    }
                    b"tc" if table_depth == 1 && in_tr => {
                        in_tc = true;
                        cur_cell_paras.clear();
                    }
                    b"p" => {
                        in_p = true;
                        p_text.clear();
                        p_runs.clear();
                        p_heading_level = None;
                        p_is_list = false;
                        p_list_indent = 0;
                    }
                    b"pPr" if in_p => in_ppr = true,
                    b"pStyle" if in_ppr => {
                        if let Some(val) = attr_val(&e, b"val", &reader) {
                            if let Some(lvl) = resolve_heading_level(&val, &heading_styles) {
                                p_heading_level = Some(lvl);
                            }
                        }
                    }
                    b"outlineLvl" if in_ppr => {
                        if let Some(val) = attr_val(&e, b"val", &reader) {
                            if let Ok(n) = val.parse::<i32>() {
                                if (0..=5).contains(&n) && p_heading_level.is_none() {
                                    p_heading_level = Some(n + 1);
                                }
                            }
                        }
                    }
                    b"numPr" if in_ppr => {
                        p_is_list = true;
                    }
                    b"ilvl" if in_ppr => {
                        if let Some(val) = attr_val(&e, b"val", &reader) {
                            if let Ok(n) = val.parse::<i32>() {
                                p_list_indent = n.clamp(0, 8);
                            }
                        }
                    }
                    b"r" if in_p && !in_deleted => {
                        in_r = true;
                        r_bold = false;
                        r_italic = false;
                        r_underline = false;
                        r_mono = false;
                        r_text.clear();
                    }
                    b"rPr" if in_r => in_rpr = true,
                    b"b" if in_rpr => r_bold = !is_attr_false(&e, &reader),
                    b"i" if in_rpr => r_italic = !is_attr_false(&e, &reader),
                    b"u" if in_rpr => {
                        r_underline = attr_val(&e, b"val", &reader)
                            .map(|v| !v.eq_ignore_ascii_case("none"))
                            .unwrap_or(true);
                    }
                    b"rFonts" if in_rpr => {
                        if let Some(font) = attr_val(&e, b"ascii", &reader)
                            .or_else(|| attr_val(&e, b"hAnsi", &reader))
                        {
                            let lower = font.to_ascii_lowercase();
                            if lower.contains("mono")
                                || lower.contains("courier")
                                || lower.contains("consolas")
                                || lower.contains("code")
                            {
                                r_mono = true;
                            }
                        }
                    }
                    b"t" if in_r => in_t = true,
                    b"tab" if in_r => r_text.push('\t'),
                    b"br" | b"cr" if in_r => r_text.push('\n'),
                    _ => {}
                }
            }
            Ok(Event::Empty(e)) => {
                if !in_body {
                    continue;
                }
                let local = xml_local_name(e.name().into_inner());
                match local {
                    b"pStyle" if in_ppr => {
                        if let Some(val) = attr_val(&e, b"val", &reader) {
                            if let Some(lvl) = resolve_heading_level(&val, &heading_styles) {
                                p_heading_level = Some(lvl);
                            }
                        }
                    }
                    b"outlineLvl" if in_ppr => {
                        if let Some(val) = attr_val(&e, b"val", &reader) {
                            if let Ok(n) = val.parse::<i32>() {
                                if (0..=5).contains(&n) && p_heading_level.is_none() {
                                    p_heading_level = Some(n + 1);
                                }
                            }
                        }
                    }
                    b"numPr" if in_ppr => p_is_list = true,
                    b"ilvl" if in_ppr => {
                        if let Some(val) = attr_val(&e, b"val", &reader) {
                            if let Ok(n) = val.parse::<i32>() {
                                p_list_indent = n.clamp(0, 8);
                            }
                        }
                    }
                    b"b" if in_rpr => r_bold = !is_attr_false(&e, &reader),
                    b"i" if in_rpr => r_italic = !is_attr_false(&e, &reader),
                    b"u" if in_rpr => {
                        r_underline = attr_val(&e, b"val", &reader)
                            .map(|v| !v.eq_ignore_ascii_case("none"))
                            .unwrap_or(true);
                    }
                    b"rFonts" if in_rpr => {
                        if let Some(font) = attr_val(&e, b"ascii", &reader)
                            .or_else(|| attr_val(&e, b"hAnsi", &reader))
                        {
                            let lower = font.to_ascii_lowercase();
                            if lower.contains("mono")
                                || lower.contains("courier")
                                || lower.contains("consolas")
                                || lower.contains("code")
                            {
                                r_mono = true;
                            }
                        }
                    }
                    b"tab" if in_r => r_text.push('\t'),
                    b"br" | b"cr" if in_r => r_text.push('\n'),
                    _ => {}
                }
            }
            Ok(Event::Text(e)) => {
                if in_t && !in_deleted {
                    if let Ok(t) = e.decode() {
                        r_text.push_str(&t);
                    }
                }
            }
            Ok(Event::GeneralRef(e)) => {
                if in_t && !in_deleted {
                    if let Some(ch) = decode_xml_entity(e.as_ref()) {
                        r_text.push_str(&ch);
                    }
                }
            }
            Ok(Event::End(e)) => {
                let local = xml_local_name(e.name().into_inner());
                if !in_body {
                    continue;
                }
                match local {
                    b"body" => {
                        in_body = false;
                    }
                    b"del" | b"delText" => in_deleted = false,
                    b"t" => in_t = false,
                    b"rPr" => in_rpr = false,
                    b"r" if in_r => {
                        in_r = false;
                        if !r_text.is_empty() {
                            p_text.push_str(&r_text);
                            p_runs.push(DocxTextRunDto {
                                text: std::mem::take(&mut r_text),
                                bold: r_bold,
                                italic: r_italic,
                                underline: r_underline,
                                monospace: r_mono,
                            });
                        }
                    }
                    b"pPr" => in_ppr = false,
                    b"p" if in_p => {
                        in_p = false;
                        if table_depth > 0 && in_tc {
                            let trimmed = p_text.trim();
                            if !trimmed.is_empty() {
                                cur_cell_paras.push(trimmed.to_string());
                            }
                        } else if table_depth == 0 {
                            push_paragraph(
                                &p_text,
                                std::mem::take(&mut p_runs),
                                p_heading_level,
                                p_is_list,
                                p_list_indent,
                                &mut raw_text,
                                &mut raw_u16_len,
                                &mut nodes,
                                &mut outline,
                                &mut heading_stack,
                                &mut para_counter,
                            );
                        }
                        p_text.clear();
                        p_runs.clear();
                    }
                    b"tc" if table_depth == 1 && in_tc => {
                        in_tc = false;
                        cur_row_cells.push(cur_cell_paras.join(" "));
                        cur_cell_paras.clear();
                    }
                    b"tr" if table_depth == 1 && in_tr => {
                        in_tr = false;
                        if cur_row_cells.iter().any(|c| !c.trim().is_empty()) {
                            cur_table_rows.push(std::mem::take(&mut cur_row_cells));
                        } else {
                            cur_row_cells.clear();
                        }
                    }
                    b"tbl" if table_depth > 0 => {
                        table_depth -= 1;
                        if table_depth == 0 && !cur_table_rows.is_empty() {
                            let t_idx = table_counter;
                            table_counter += 1;
                            let col_count = cur_table_rows.iter().map(Vec::len).max().unwrap_or(0);
                            let heading_path = if heading_stack.is_empty() {
                                None
                            } else {
                                Some(
                                    heading_stack
                                        .iter()
                                        .map(|(_, t)| t.as_str())
                                        .collect::<Vec<_>>()
                                        .join(" > "),
                                )
                            };

                            let mut table_start = raw_u16_len;
                            let mut row_dtos = Vec::with_capacity(cur_table_rows.len());
                            for (r_idx, mut cells) in
                                std::mem::take(&mut cur_table_rows).into_iter().enumerate()
                            {
                                cells.resize(col_count, String::new());
                                let row_text = cells
                                    .iter()
                                    .map(|c| c.trim())
                                    .filter(|c| !c.is_empty())
                                    .collect::<Vec<_>>()
                                    .join(" | ");
                                if !raw_text.is_empty() {
                                    raw_text.push_str(if r_idx == 0 { "\n\n" } else { "\n" });
                                    raw_u16_len += if r_idx == 0 { 2 } else { 1 };
                                }
                                let r_start = raw_u16_len;
                                if r_idx == 0 {
                                    table_start = r_start;
                                }
                                raw_text.push_str(&row_text);
                                raw_u16_len += count_utf16_units(&row_text);
                                let r_end = raw_u16_len;
                                row_dtos.push(DocxTableRowDto {
                                    id: format!("t-{t_idx}-r-{r_idx}"),
                                    row_index: r_idx,
                                    cells,
                                    row_text,
                                    start_offset: r_start,
                                    end_offset: r_end,
                                });
                            }
                            let table_end = raw_u16_len;
                            nodes.push(DocxBlockNodeDto::Table {
                                id: format!("t-{t_idx}"),
                                table_index: t_idx,
                                rows: row_dtos,
                                column_count: col_count,
                                heading_path,
                                start_offset: table_start,
                                end_offset: table_end,
                            });
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::Eof) => break,
            Err(e) => {
                return Err(FolioError::parse(
                    format!("DOCX document XML is malformed: {e}"),
                    loc,
                    Some("docx".to_string()),
                ));
            }
            _ => {}
        }
    }

    if !found_body {
        return Err(FolioError::parse(
            "DOCX document XML is missing its body element.",
            loc,
            Some("docx".to_string()),
        ));
    }

    Ok(DocxDocumentModelDto {
        title: core.title,
        author: core.author,
        subject: core.subject,
        keywords: core.keywords,
        raw_text,
        nodes,
        outline,
    })
}

pub fn docx_model_to_extracted(model: DocxDocumentModelDto) -> ExtractedDocument {
    let mut blocks = Vec::new();
    let mut para_count = 0usize;
    let mut table_count = 0usize;

    for node in &model.nodes {
        match node {
            DocxBlockNodeDto::Paragraph {
                id,
                paragraph_index,
                text,
                heading_level,
                is_list_item,
                section_anchor,
                heading_path,
                start_offset,
                end_offset,
                ..
            } => {
                para_count += 1;
                let block_type = if heading_level.is_some() {
                    ExtractedBlockType::Heading
                } else if *is_list_item {
                    ExtractedBlockType::ListItem
                } else {
                    ExtractedBlockType::Paragraph
                };
                let mut meta = Map::new();
                meta.insert("paragraphId".to_string(), json!(id));
                meta.insert("paragraphIndex".to_string(), json!(paragraph_index));
                if let Some(anchor) = section_anchor {
                    meta.insert("sectionAnchor".to_string(), json!(anchor));
                }
                if let Some(hp) = heading_path {
                    meta.insert("headingPath".to_string(), json!(hp));
                }
                let heading = if heading_level.is_some() {
                    Some(text.clone())
                } else {
                    leaf_heading(heading_path.as_deref())
                };
                blocks.push(ExtractedBlock {
                    block_type,
                    text: text.clone(),
                    start_offset: *start_offset,
                    end_offset: *end_offset,
                    page_number: None,
                    heading,
                    heading_level: *heading_level,
                    line_start: None,
                    line_end: None,
                    location_metadata: meta,
                });
            }
            DocxBlockNodeDto::Table {
                table_index,
                rows,
                heading_path,
                ..
            } => {
                table_count += 1;
                for row in rows {
                    if row.row_text.trim().is_empty() {
                        continue;
                    }
                    let mut meta = Map::new();
                    meta.insert("paragraphId".to_string(), json!(row.id));
                    meta.insert("tableIndex".to_string(), json!(table_index));
                    meta.insert("rowIndex".to_string(), json!(row.row_index));
                    if let Some(hp) = heading_path {
                        meta.insert("headingPath".to_string(), json!(hp));
                    }
                    blocks.push(ExtractedBlock {
                        block_type: ExtractedBlockType::TableRow,
                        text: row.row_text.clone(),
                        start_offset: row.start_offset,
                        end_offset: row.end_offset,
                        page_number: None,
                        heading: leaf_heading(heading_path.as_deref()),
                        heading_level: None,
                        line_start: None,
                        line_end: None,
                        location_metadata: meta,
                    });
                }
            }
        }
    }

    let mut metadata = Map::new();
    if let Some(ref v) = model.title {
        metadata.insert("title".to_string(), json!(v));
    }
    if let Some(ref v) = model.author {
        metadata.insert("author".to_string(), json!(v));
    }
    if let Some(ref v) = model.subject {
        metadata.insert("subject".to_string(), json!(v));
    }
    if let Some(ref v) = model.keywords {
        metadata.insert("keywords".to_string(), json!(v));
    }
    metadata.insert("paragraphCount".to_string(), json!(para_count));
    metadata.insert("tableCount".to_string(), json!(table_count));
    metadata.insert("headingCount".to_string(), json!(model.outline.len()));

    ExtractedDocument {
        raw_text: model.raw_text,
        format: "docx".to_string(),
        encoding: "ooxml-utf-8".to_string(),
        title: model.title,
        metadata,
        blocks,
    }
}

fn parse_heading_style_levels(styles_xml: Option<&str>) -> HashMap<String, i32> {
    let mut map = HashMap::new();
    let Some(xml) = styles_xml else {
        return map;
    };
    let mut reader = Reader::from_str(xml);
    let mut cur_style_id: Option<String> = None;
    let mut cur_level: Option<i32> = None;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = xml_local_name(e.name().into_inner());
                if local == b"style" {
                    cur_style_id = attr_val(&e, b"styleId", &reader);
                    cur_level = cur_style_id.as_deref().and_then(parse_heading_name_level);
                } else if cur_style_id.is_some() {
                    if local == b"name" {
                        if let Some(val) = attr_val(&e, b"val", &reader) {
                            if let Some(lvl) = parse_heading_name_level(&val) {
                                cur_level = Some(lvl);
                            }
                        }
                    } else if local == b"outlineLvl" {
                        if let Some(val) = attr_val(&e, b"val", &reader) {
                            if let Ok(n) = val.parse::<i32>() {
                                if (0..=5).contains(&n) {
                                    cur_level = Some(n + 1);
                                }
                            }
                        }
                    }
                }
            }
            Ok(Event::Empty(e)) => {
                if cur_style_id.is_some() {
                    let local = xml_local_name(e.name().into_inner());
                    if local == b"name" {
                        if let Some(val) = attr_val(&e, b"val", &reader) {
                            if let Some(lvl) = parse_heading_name_level(&val) {
                                cur_level = Some(lvl);
                            }
                        }
                    } else if local == b"outlineLvl" {
                        if let Some(val) = attr_val(&e, b"val", &reader) {
                            if let Ok(n) = val.parse::<i32>() {
                                if (0..=5).contains(&n) {
                                    cur_level = Some(n + 1);
                                }
                            }
                        }
                    }
                }
            }
            Ok(Event::End(e)) => {
                if xml_local_name(e.name().into_inner()) == b"style" {
                    if let (Some(id), Some(lvl)) = (cur_style_id.take(), cur_level.take()) {
                        map.insert(id.to_ascii_lowercase(), lvl);
                    }
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    map
}

fn resolve_heading_level(style_val: &str, styles: &HashMap<String, i32>) -> Option<i32> {
    if let Some(&lvl) = styles.get(&style_val.to_ascii_lowercase()) {
        return Some(lvl);
    }
    parse_heading_name_level(style_val)
}

fn parse_heading_name_level(name: &str) -> Option<i32> {
    let lower = name.trim().to_ascii_lowercase();
    if lower == "title" {
        return Some(1);
    }
    let digits = lower
        .strip_prefix("heading")
        .map(|s| s.trim())
        .or_else(|| lower.strip_prefix('h'))?;
    if digits.len() == 1 {
        let n = digits.parse::<i32>().ok()?;
        if (1..=6).contains(&n) {
            return Some(n);
        }
    }
    None
}

fn leaf_heading(heading_path: Option<&str>) -> Option<String> {
    let hp = heading_path?;
    let trimmed = hp.rsplit(" > ").next()?.trim();
    if trimmed.is_empty() {
        None
    } else {
        Some(trimmed.to_string())
    }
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

fn is_attr_false(e: &BytesStart<'_>, reader: &Reader<&[u8]>) -> bool {
    attr_val(e, b"val", reader)
        .map(|v| v == "0" || v.eq_ignore_ascii_case("false") || v.eq_ignore_ascii_case("off"))
        .unwrap_or(false)
}
