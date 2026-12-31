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

pub const MAX_PPTX_SLIDES: usize = 500;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PptxSectionType {
    Title,
    Subtitle,
    Body,
    Table,
    Notes,
}

impl PptxSectionType {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Title => "title",
            Self::Subtitle => "subtitle",
            Self::Body => "body",
            Self::Table => "table",
            Self::Notes => "notes",
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PptxSlideBlockDto {
    pub id: String,
    pub slide_number: i32,
    pub section_type: PptxSectionType,
    pub text: String,
    pub is_list_item: bool,
    pub indent_level: i32,
    pub start_offset: usize,
    pub end_offset: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PptxSlideTableRowDto {
    pub id: String,
    pub row_index: usize,
    pub cells: Vec<String>,
    pub row_text: String,
    pub start_offset: usize,
    pub end_offset: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PptxSlideTableDto {
    pub id: String,
    pub table_index: usize,
    pub rows: Vec<PptxSlideTableRowDto>,
    pub column_count: usize,
    pub start_offset: usize,
    pub end_offset: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PptxSlideDto {
    pub slide_number: i32,
    pub slide_index: usize,
    pub title: Option<String>,
    pub blocks: Vec<PptxSlideBlockDto>,
    pub tables: Vec<PptxSlideTableDto>,
    pub notes: Vec<PptxSlideBlockDto>,
    pub start_offset: usize,
    pub end_offset: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PptxPresentationDto {
    pub title: Option<String>,
    pub author: Option<String>,
    pub subject: Option<String>,
    pub raw_text: String,
    pub slides: Vec<PptxSlideDto>,
}

/// Zero-DOM streaming OOXML `.pptx` parser matching Dart `PptxDocumentParser` 1:1.
pub fn parse_pptx_bytes(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let mut zip = SafeZipArchive::open_bytes(
        bytes,
        "pptx",
        "PPTX",
        max_bytes,
        locator,
        Some("Presentation is password-protected or uses the legacy binary .ppt format."),
    )?;
    let pres = parse_pptx_presentation_from_zip(&mut zip, locator)?;
    Ok(pptx_presentation_to_extracted(pres))
}

pub fn parse_pptx_presentation_from_zip<R: Read + Seek>(
    zip: &mut SafeZipArchive<R>,
    locator: Option<&str>,
) -> Result<PptxPresentationDto, FolioError> {
    let loc = locator.map(|s| s.to_string());
    let pres_xml = zip.read_utf8("ppt/presentation.xml")?.ok_or_else(|| {
        FolioError::parse(
            "PPTX archive is missing ppt/presentation.xml.",
            loc.clone(),
            Some("pptx".to_string()),
        )
    })?;

    let core = parse_core_properties(zip.read_utf8("docProps/core.xml")?.as_deref());
    let pres_rels =
        parse_relationships(zip.read_utf8("ppt/_rels/presentation.xml.rels")?.as_deref());
    let slide_paths = parse_ordered_slide_paths(&pres_xml, &pres_rels, zip);

    let mut raw_text = String::new();
    let mut raw_u16_len = 0usize;
    let mut slides = Vec::new();

    for (slide_idx, slide_path) in slide_paths.into_iter().take(MAX_PPTX_SLIDES).enumerate() {
        let slide_number = (slide_idx + 1) as i32;
        let Some(slide_xml) = zip.read_utf8(&slide_path)? else {
            continue;
        };

        let slide_start = raw_u16_len;
        let (mut title, blocks, tables) =
            parse_slide_xml(&slide_xml, slide_number, &mut raw_text, &mut raw_u16_len);

        // Linked speaker notes (`ppt/slides/_rels/slideN.xml.rels` -> `notesSlide*.xml`).
        let mut notes = Vec::new();
        if let Some(rels_path) = slide_rels_path(&slide_path) {
            let slide_rels = parse_relationships(zip.read_utf8(&rels_path)?.as_deref());
            for rel in slide_rels.values() {
                if rel.rel_type.to_ascii_lowercase().contains("notesslide")
                    || rel.target.to_ascii_lowercase().contains("notesslide")
                {
                    if let Some(notes_path) = resolve_relative_path(&slide_path, &rel.target) {
                        if let Some(notes_xml) = zip.read_utf8(&notes_path)? {
                            notes = parse_notes_xml(
                                &notes_xml,
                                slide_number,
                                &mut raw_text,
                                &mut raw_u16_len,
                            );
                        }
                    }
                    break;
                }
            }
        }

        if title.is_none() {
            title = blocks
                .iter()
                .find(|b| b.section_type == PptxSectionType::Title)
                .map(|b| b.text.clone());
        }

        let slide_end = raw_u16_len;
        slides.push(PptxSlideDto {
            slide_number,
            slide_index: slide_idx,
            title,
            blocks,
            tables,
            notes,
            start_offset: slide_start,
            end_offset: slide_end,
        });
    }

    Ok(PptxPresentationDto {
        title: core.title,
        author: core.author,
        subject: core.subject,
        raw_text,
        slides,
    })
}

pub fn pptx_presentation_to_extracted(pres: PptxPresentationDto) -> ExtractedDocument {
    let mut blocks = Vec::new();
    let slide_count = pres.slides.len();

    for slide in &pres.slides {
        let heading = slide
            .title
            .clone()
            .unwrap_or_else(|| format!("Slide {}", slide.slide_number));

        for blk in &slide.blocks {
            let block_type = match blk.section_type {
                PptxSectionType::Title | PptxSectionType::Subtitle => ExtractedBlockType::Heading,
                PptxSectionType::Body => {
                    if blk.is_list_item {
                        ExtractedBlockType::ListItem
                    } else {
                        ExtractedBlockType::Paragraph
                    }
                }
                PptxSectionType::Table => ExtractedBlockType::TableRow,
                PptxSectionType::Notes => ExtractedBlockType::Quote,
            };
            let heading_level = match blk.section_type {
                PptxSectionType::Title => Some(1),
                PptxSectionType::Subtitle => Some(2),
                _ => None,
            };
            let mut meta = Map::new();
            meta.insert("kind".to_string(), json!("pptx"));
            meta.insert("slideNumber".to_string(), json!(slide.slide_number));
            meta.insert("slideIndex".to_string(), json!(slide.slide_index));
            meta.insert("slideCount".to_string(), json!(slide_count));
            meta.insert("paragraphId".to_string(), json!(blk.id));
            meta.insert("sectionType".to_string(), json!(blk.section_type.as_str()));

            blocks.push(ExtractedBlock {
                block_type,
                text: blk.text.clone(),
                start_offset: blk.start_offset,
                end_offset: blk.end_offset,
                page_number: Some(slide.slide_number),
                heading: Some(heading.clone()),
                heading_level,
                line_start: None,
                line_end: None,
                location_metadata: meta,
            });
        }

        for table in &slide.tables {
            for row in &table.rows {
                if row.row_text.trim().is_empty() {
                    continue;
                }
                let mut meta = Map::new();
                meta.insert("kind".to_string(), json!("pptx"));
                meta.insert("slideNumber".to_string(), json!(slide.slide_number));
                meta.insert("slideIndex".to_string(), json!(slide.slide_index));
                meta.insert("slideCount".to_string(), json!(slide_count));
                meta.insert("paragraphId".to_string(), json!(row.id));
                meta.insert("tableIndex".to_string(), json!(table.table_index));
                meta.insert("rowIndex".to_string(), json!(row.row_index));
                meta.insert("sectionType".to_string(), json!("table"));

                blocks.push(ExtractedBlock {
                    block_type: ExtractedBlockType::TableRow,
                    text: row.row_text.clone(),
                    start_offset: row.start_offset,
                    end_offset: row.end_offset,
                    page_number: Some(slide.slide_number),
                    heading: Some(heading.clone()),
                    heading_level: None,
                    line_start: None,
                    line_end: None,
                    location_metadata: meta,
                });
            }
        }

        for note in &slide.notes {
            let mut meta = Map::new();
            meta.insert("kind".to_string(), json!("pptx"));
            meta.insert("slideNumber".to_string(), json!(slide.slide_number));
            meta.insert("slideIndex".to_string(), json!(slide.slide_index));
            meta.insert("slideCount".to_string(), json!(slide_count));
            meta.insert("paragraphId".to_string(), json!(note.id));
            meta.insert("sectionType".to_string(), json!("notes"));

            blocks.push(ExtractedBlock {
                block_type: ExtractedBlockType::Quote,
                text: note.text.clone(),
                start_offset: note.start_offset,
                end_offset: note.end_offset,
                page_number: Some(slide.slide_number),
                heading: Some(format!("{heading} · Speaker Notes")),
                heading_level: None,
                line_start: None,
                line_end: None,
                location_metadata: meta,
            });
        }
    }

    let mut metadata = Map::new();
    if let Some(ref v) = pres.title {
        metadata.insert("title".to_string(), json!(v));
    }
    if let Some(ref v) = pres.author {
        metadata.insert("author".to_string(), json!(v));
    }
    if let Some(ref v) = pres.subject {
        metadata.insert("subject".to_string(), json!(v));
    }
    metadata.insert("slideCount".to_string(), json!(slide_count));

    ExtractedDocument {
        raw_text: pres.raw_text,
        format: "pptx".to_string(),
        encoding: "ooxml-utf-8".to_string(),
        title: pres.title,
        metadata,
        blocks,
    }
}

fn parse_ordered_slide_paths<R: Read + Seek>(
    pres_xml: &str,
    rels: &std::collections::HashMap<String, crate::safe_zip::OoxmlRel>,
    zip: &SafeZipArchive<R>,
) -> Vec<String> {
    let mut paths = Vec::new();
    let mut reader = Reader::from_str(pres_xml);
    loop {
        match reader.read_event() {
            Ok(Event::Empty(e)) | Ok(Event::Start(e)) => {
                if xml_local_name(e.name().into_inner()) == b"sldId" {
                    if let Some(r_id) = attr_val(&e, b"id", &reader) {
                        if let Some(rel) = rels.get(&r_id) {
                            if let Some(resolved) =
                                resolve_relative_path("ppt/presentation.xml", &rel.target)
                            {
                                if zip.contains_path(&resolved) {
                                    paths.push(resolved);
                                }
                            }
                        }
                    }
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }

    if paths.is_empty() {
        let mut fallback: Vec<String> = zip
            .paths()
            .iter()
            .filter(|p| {
                let lower = p.to_ascii_lowercase();
                lower.starts_with("ppt/slides/slide") && lower.ends_with(".xml")
            })
            .cloned()
            .collect();
        fallback.sort();
        paths = fallback;
    }
    paths
}

fn slide_rels_path(slide_path: &str) -> Option<String> {
    let (dir, file) = slide_path.rsplit_once('/')?;
    Some(format!("{dir}/_rels/{file}.rels"))
}

fn parse_slide_xml(
    xml: &str,
    slide_number: i32,
    raw_text: &mut String,
    raw_u16_len: &mut usize,
) -> (
    Option<String>,
    Vec<PptxSlideBlockDto>,
    Vec<PptxSlideTableDto>,
) {
    let mut blocks = Vec::new();
    let mut tables = Vec::new();
    let mut title: Option<String> = None;
    let mut block_counter = 0usize;
    let mut table_counter = 0usize;

    let mut reader = Reader::from_str(xml);
    let mut shape_role = PptxSectionType::Body;
    let mut in_tbl = false;
    let mut in_tr = false;
    let mut in_tc = false;
    let mut cur_table_rows: Vec<Vec<String>> = Vec::new();
    let mut cur_row_cells: Vec<String> = Vec::new();
    let mut cur_cell_paras: Vec<String> = Vec::new();

    let mut in_p = false;
    let mut p_text = String::new();
    let mut p_indent = 0i32;
    let mut p_is_list = false;
    let mut in_t = false;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = xml_local_name(e.name().into_inner());
                match local {
                    b"sp" => shape_role = PptxSectionType::Body,
                    b"ph" => {
                        if let Some(ph_type) = attr_val(&e, b"type", &reader) {
                            shape_role = match ph_type.to_ascii_lowercase().as_str() {
                                "title" | "ctrtitle" => PptxSectionType::Title,
                                "subtitle" => PptxSectionType::Subtitle,
                                _ => PptxSectionType::Body,
                            };
                        }
                    }
                    b"tbl" => {
                        in_tbl = true;
                        cur_table_rows.clear();
                    }
                    b"tr" if in_tbl => {
                        in_tr = true;
                        cur_row_cells.clear();
                    }
                    b"tc" if in_tbl && in_tr => {
                        in_tc = true;
                        cur_cell_paras.clear();
                    }
                    b"p" => {
                        in_p = true;
                        p_text.clear();
                        p_indent = 0;
                        p_is_list = false;
                    }
                    b"pPr" if in_p => {
                        if let Some(lvl) =
                            attr_val(&e, b"lvl", &reader).and_then(|v| v.parse::<i32>().ok())
                        {
                            p_indent = lvl.clamp(0, 8);
                            if lvl > 0 {
                                p_is_list = true;
                            }
                        }
                    }
                    b"buChar" | b"buAutoNum" if in_p => p_is_list = true,
                    b"t" if in_p => in_t = true,
                    b"br" if in_p => p_text.push('\n'),
                    _ => {}
                }
            }
            Ok(Event::Empty(e)) => {
                let local = xml_local_name(e.name().into_inner());
                match local {
                    b"ph" => {
                        if let Some(ph_type) = attr_val(&e, b"type", &reader) {
                            shape_role = match ph_type.to_ascii_lowercase().as_str() {
                                "title" | "ctrtitle" => PptxSectionType::Title,
                                "subtitle" => PptxSectionType::Subtitle,
                                _ => PptxSectionType::Body,
                            };
                        }
                    }
                    b"pPr" if in_p => {
                        if let Some(lvl) =
                            attr_val(&e, b"lvl", &reader).and_then(|v| v.parse::<i32>().ok())
                        {
                            p_indent = lvl.clamp(0, 8);
                            if lvl > 0 {
                                p_is_list = true;
                            }
                        }
                    }
                    b"buChar" | b"buAutoNum" if in_p => p_is_list = true,
                    b"br" if in_p => p_text.push('\n'),
                    _ => {}
                }
            }
            Ok(Event::Text(e)) if in_t => {
                if let Ok(t) = e.decode() {
                    p_text.push_str(&t);
                }
            }
            Ok(Event::GeneralRef(e)) if in_t => {
                if let Some(ch) = decode_xml_entity(e.as_ref()) {
                    p_text.push_str(&ch);
                }
            }
            Ok(Event::End(e)) => {
                let local = xml_local_name(e.name().into_inner());
                match local {
                    b"t" => in_t = false,
                    b"p" if in_p => {
                        in_p = false;
                        let cleaned = p_text.trim().to_string();
                        if !cleaned.is_empty() {
                            if in_tbl && in_tc {
                                cur_cell_paras.push(cleaned);
                            } else if !in_tbl {
                                if !raw_text.is_empty() {
                                    raw_text.push_str("\n\n");
                                    *raw_u16_len += 2;
                                }
                                let start_offset = *raw_u16_len;
                                raw_text.push_str(&cleaned);
                                *raw_u16_len += count_utf16_units(&cleaned);
                                let end_offset = *raw_u16_len;

                                if shape_role == PptxSectionType::Title && title.is_none() {
                                    title = Some(cleaned.clone());
                                }
                                let id = format!("s{slide_number}-b{block_counter}");
                                block_counter += 1;
                                blocks.push(PptxSlideBlockDto {
                                    id,
                                    slide_number,
                                    section_type: shape_role,
                                    text: cleaned,
                                    is_list_item: p_is_list,
                                    indent_level: p_indent,
                                    start_offset,
                                    end_offset,
                                });
                            }
                        }
                        p_text.clear();
                    }
                    b"tc" if in_tbl && in_tc => {
                        in_tc = false;
                        cur_row_cells.push(cur_cell_paras.join(" "));
                        cur_cell_paras.clear();
                    }
                    b"tr" if in_tbl && in_tr => {
                        in_tr = false;
                        if cur_row_cells.iter().any(|c| !c.trim().is_empty()) {
                            cur_table_rows.push(std::mem::take(&mut cur_row_cells));
                        } else {
                            cur_row_cells.clear();
                        }
                    }
                    b"tbl" if in_tbl => {
                        in_tbl = false;
                        if !cur_table_rows.is_empty() {
                            let t_idx = table_counter;
                            table_counter += 1;
                            let col_count = cur_table_rows.iter().map(Vec::len).max().unwrap_or(0);
                            let mut t_start = *raw_u16_len;
                            let mut rows = Vec::new();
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
                                    *raw_u16_len += if r_idx == 0 { 2 } else { 1 };
                                }
                                let r_start = *raw_u16_len;
                                if r_idx == 0 {
                                    t_start = r_start;
                                }
                                raw_text.push_str(&row_text);
                                *raw_u16_len += count_utf16_units(&row_text);
                                let r_end = *raw_u16_len;
                                rows.push(PptxSlideTableRowDto {
                                    id: format!("s{slide_number}-t{t_idx}-r{r_idx}"),
                                    row_index: r_idx,
                                    cells,
                                    row_text,
                                    start_offset: r_start,
                                    end_offset: r_end,
                                });
                            }
                            let t_end = *raw_u16_len;
                            tables.push(PptxSlideTableDto {
                                id: format!("s{slide_number}-t{t_idx}"),
                                table_index: t_idx,
                                rows,
                                column_count: col_count,
                                start_offset: t_start,
                                end_offset: t_end,
                            });
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }

    (title, blocks, tables)
}

fn parse_notes_xml(
    xml: &str,
    slide_number: i32,
    raw_text: &mut String,
    raw_u16_len: &mut usize,
) -> Vec<PptxSlideBlockDto> {
    let mut notes = Vec::new();
    let mut reader = Reader::from_str(xml);
    let mut in_p = false;
    let mut in_t = false;
    let mut p_text = String::new();
    let mut note_idx = 0usize;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = xml_local_name(e.name().into_inner());
                if local == b"p" {
                    in_p = true;
                    p_text.clear();
                } else if in_p && local == b"t" {
                    in_t = true;
                }
            }
            Ok(Event::Text(e)) if in_t => {
                if let Ok(t) = e.decode() {
                    p_text.push_str(&t);
                }
            }
            Ok(Event::GeneralRef(e)) if in_t => {
                if let Some(ch) = decode_xml_entity(e.as_ref()) {
                    p_text.push_str(&ch);
                }
            }
            Ok(Event::End(e)) => {
                let local = xml_local_name(e.name().into_inner());
                if local == b"t" {
                    in_t = false;
                } else if local == b"p" && in_p {
                    in_p = false;
                    let cleaned = p_text.trim().to_string();
                    // Skip lone slide-number fields inside notes placeholders.
                    if !cleaned.is_empty() && cleaned != slide_number.to_string() {
                        if !raw_text.is_empty() {
                            raw_text.push_str("\n\n");
                            *raw_u16_len += 2;
                        }
                        let start_offset = *raw_u16_len;
                        raw_text.push_str(&cleaned);
                        *raw_u16_len += count_utf16_units(&cleaned);
                        let end_offset = *raw_u16_len;
                        notes.push(PptxSlideBlockDto {
                            id: format!("s{slide_number}-n{note_idx}"),
                            slide_number,
                            section_type: PptxSectionType::Notes,
                            text: cleaned,
                            is_list_item: false,
                            indent_level: 0,
                            start_offset,
                            end_offset,
                        });
                        note_idx += 1;
                    }
                    p_text.clear();
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    notes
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
