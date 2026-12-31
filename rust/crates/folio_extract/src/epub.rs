use std::collections::HashMap;
use std::io::{Read, Seek};

use folio_core::{count_utf16_units, FolioError};
use quick_xml::events::{BytesStart, Event};
use quick_xml::{Reader, XmlVersion};
use serde::{Deserialize, Serialize};
use serde_json::{json, Map};

use crate::safe_zip::{decode_xml_entity, resolve_relative_path, xml_local_name, SafeZipArchive};
use crate::types::{ExtractedBlock, ExtractedBlockType, ExtractedDocument};

pub const MAX_EPUB_CHAPTERS: usize = 500;

const FONT_OBFUSCATION_ALGORITHMS: [&str; 2] = [
    "http://www.idpf.org/2008/embedding",
    "http://ns.adobe.com/pdf/enc#rc",
];

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum EpubBlockKind {
    Heading,
    Paragraph,
    ListItem,
    Quote,
    CodeBlock,
    TableRow,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EpubBlockDto {
    pub id: String,
    pub chapter_index: usize,
    pub paragraph_index: usize,
    pub kind: EpubBlockKind,
    pub text: String,
    pub heading_level: Option<i32>,
    pub start_offset: usize,
    pub end_offset: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EpubChapterDto {
    pub chapter_index: usize,
    pub href: String,
    pub title: String,
    pub blocks: Vec<EpubBlockDto>,
    pub start_offset: usize,
    pub end_offset: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EpubTocItemDto {
    pub title: String,
    pub chapter_index: usize,
    pub level: i32,
    pub href: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EpubBookDto {
    pub title: Option<String>,
    pub author: Option<String>,
    pub language: Option<String>,
    pub description: Option<String>,
    pub raw_text: String,
    pub chapters: Vec<EpubChapterDto>,
    pub toc: Vec<EpubTocItemDto>,
}

/// Zero-DOM streaming EPUB 2 & 3 parser matching Dart `EpubDocumentParser` 1:1 (including DRM
/// checks, font-obfuscation allowlist, Dublin Core metadata, spine order, and XHTML extraction).
pub fn parse_epub_bytes(
    bytes: &[u8],
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let mut zip = SafeZipArchive::open_bytes(
        bytes,
        "epub",
        "EPUB",
        max_bytes,
        locator,
        Some("EPUB file uses an unsupported binary format."),
    )?;
    let book = parse_epub_book_from_zip(&mut zip, locator)?;
    Ok(epub_book_to_extracted(book))
}

pub fn parse_epub_book_from_zip<R: Read + Seek>(
    zip: &mut SafeZipArchive<R>,
    locator: Option<&str>,
) -> Result<EpubBookDto, FolioError> {
    let loc = locator.map(|s| s.to_string());

    // 1. DRM check (`META-INF/encryption.xml`): allow IDPF/Adobe font obfuscation, reject encrypted content.
    if let Some(enc_xml) = zip.read_utf8("META-INF/encryption.xml")? {
        if has_drm_content_encryption(&enc_xml) {
            return Err(FolioError::parse(
                "EPUB book is DRM-encrypted and cannot be indexed.",
                loc,
                Some("epub".to_string()),
            ));
        }
    }

    // 2. Locate OPF package document from `META-INF/container.xml`.
    let container_xml = zip.read_utf8("META-INF/container.xml")?.ok_or_else(|| {
        FolioError::parse(
            "EPUB archive is missing META-INF/container.xml.",
            loc.clone(),
            Some("epub".to_string()),
        )
    })?;
    let opf_path = parse_container_rootfile(&container_xml).ok_or_else(|| {
        FolioError::parse(
            "EPUB container.xml does not specify a valid OPF package path.",
            loc.clone(),
            Some("epub".to_string()),
        )
    })?;
    let opf_xml = zip.read_utf8(&opf_path)?.ok_or_else(|| {
        FolioError::parse(
            format!("EPUB OPF package \"{opf_path}\" is missing."),
            loc.clone(),
            Some("epub".to_string()),
        )
    })?;

    let opf = parse_opf(&opf_xml);

    let mut raw_text = String::new();
    let mut raw_u16_len = 0usize;
    let mut chapters = Vec::new();
    let mut href_to_chapter_index: HashMap<String, usize> = HashMap::new();

    for idref in opf.spine_idrefs.iter().take(MAX_EPUB_CHAPTERS) {
        let Some(item) = opf.manifest.get(idref) else {
            continue;
        };
        if !item.media_type.contains("html") && !item.media_type.contains("xml") {
            continue;
        }
        let Some(chapter_path) = resolve_relative_path(&opf_path, &item.href) else {
            continue;
        };
        let Some(xhtml) = zip.read_utf8(&chapter_path)? else {
            continue;
        };

        let chapter_idx = chapters.len();
        let start_offset = raw_u16_len;
        let (detected_title, blocks) =
            extract_xhtml_blocks(&xhtml, chapter_idx, &mut raw_text, &mut raw_u16_len);
        if blocks.is_empty() {
            continue;
        }
        let title = detected_title.unwrap_or_else(|| format!("Chapter {}", chapter_idx + 1));
        let end_offset = raw_u16_len;
        href_to_chapter_index.insert(chapter_path.to_ascii_lowercase(), chapter_idx);
        href_to_chapter_index.insert(item.href.to_ascii_lowercase(), chapter_idx);

        chapters.push(EpubChapterDto {
            chapter_index: chapter_idx,
            href: item.href.clone(),
            title,
            blocks,
            start_offset,
            end_offset,
        });
    }

    let toc: Vec<EpubTocItemDto> = chapters
        .iter()
        .map(|ch| EpubTocItemDto {
            title: ch.title.clone(),
            chapter_index: ch.chapter_index,
            level: 1,
            href: ch.href.clone(),
        })
        .collect();

    Ok(EpubBookDto {
        title: opf.title,
        author: opf.author,
        language: opf.language,
        description: opf.description,
        raw_text,
        chapters,
        toc,
    })
}

pub fn epub_book_to_extracted(book: EpubBookDto) -> ExtractedDocument {
    let mut blocks = Vec::new();
    let chapter_count = book.chapters.len();

    for chapter in &book.chapters {
        for node in &chapter.blocks {
            let block_type = match node.kind {
                EpubBlockKind::Heading => ExtractedBlockType::Heading,
                EpubBlockKind::Paragraph => ExtractedBlockType::Paragraph,
                EpubBlockKind::ListItem => ExtractedBlockType::ListItem,
                EpubBlockKind::Quote => ExtractedBlockType::Quote,
                EpubBlockKind::CodeBlock => ExtractedBlockType::CodeBlock,
                EpubBlockKind::TableRow => ExtractedBlockType::TableRow,
            };
            let mut meta = Map::new();
            meta.insert("kind".to_string(), json!("epub"));
            meta.insert("chapterIndex".to_string(), json!(chapter.chapter_index));
            meta.insert(
                "chapterNumber".to_string(),
                json!(chapter.chapter_index + 1),
            );
            meta.insert("chapterTitle".to_string(), json!(chapter.title));
            meta.insert("chapterCount".to_string(), json!(chapter_count));
            meta.insert("paragraphId".to_string(), json!(node.id));
            meta.insert("paragraphIndex".to_string(), json!(node.paragraph_index));
            meta.insert("headingPath".to_string(), json!(chapter.title));

            blocks.push(ExtractedBlock {
                block_type,
                text: node.text.clone(),
                start_offset: node.start_offset,
                end_offset: node.end_offset,
                page_number: None,
                heading: Some(if node.kind == EpubBlockKind::Heading {
                    node.text.clone()
                } else {
                    chapter.title.clone()
                }),
                heading_level: node.heading_level,
                line_start: None,
                line_end: None,
                location_metadata: meta,
            });
        }
    }

    let mut metadata = Map::new();
    if let Some(ref v) = book.title {
        metadata.insert("title".to_string(), json!(v));
    }
    if let Some(ref v) = book.author {
        metadata.insert("author".to_string(), json!(v));
    }
    if let Some(ref v) = book.language {
        metadata.insert("language".to_string(), json!(v));
    }
    metadata.insert("chapterCount".to_string(), json!(chapter_count));

    ExtractedDocument {
        raw_text: book.raw_text,
        format: "epub".to_string(),
        encoding: "utf-8".to_string(),
        title: book.title,
        metadata,
        blocks,
    }
}

fn has_drm_content_encryption(enc_xml: &str) -> bool {
    let mut reader = Reader::from_str(enc_xml);
    let mut in_encrypted_data = false;
    let mut is_font_obfuscation = false;
    let mut found_encrypted = false;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = xml_local_name(e.name().into_inner());
                if local == b"EncryptedData" {
                    in_encrypted_data = true;
                    is_font_obfuscation = false;
                    found_encrypted = true;
                } else if in_encrypted_data && local == b"EncryptionMethod" {
                    if let Some(alg) = attr_val(&e, b"Algorithm", &reader) {
                        if FONT_OBFUSCATION_ALGORITHMS
                            .iter()
                            .any(|allowed| allowed.eq_ignore_ascii_case(&alg))
                        {
                            is_font_obfuscation = true;
                        }
                    }
                }
            }
            Ok(Event::Empty(e)) => {
                if in_encrypted_data && xml_local_name(e.name().into_inner()) == b"EncryptionMethod"
                {
                    if let Some(alg) = attr_val(&e, b"Algorithm", &reader) {
                        if FONT_OBFUSCATION_ALGORITHMS
                            .iter()
                            .any(|allowed| allowed.eq_ignore_ascii_case(&alg))
                        {
                            is_font_obfuscation = true;
                        }
                    }
                }
            }
            Ok(Event::End(e)) => {
                if xml_local_name(e.name().into_inner()) == b"EncryptedData" && in_encrypted_data {
                    in_encrypted_data = false;
                    if !is_font_obfuscation {
                        return true;
                    }
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    found_encrypted && in_encrypted_data && !is_font_obfuscation
}

fn parse_container_rootfile(xml: &str) -> Option<String> {
    let mut reader = Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(Event::Empty(e)) | Ok(Event::Start(e)) => {
                if xml_local_name(e.name().into_inner()) == b"rootfile" {
                    if let Some(path) = attr_val(&e, b"full-path", &reader) {
                        if !path.trim().is_empty() {
                            return Some(path.trim().to_string());
                        }
                    }
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    None
}

struct ManifestItem {
    href: String,
    media_type: String,
}

#[derive(Default)]
struct ParsedOpf {
    title: Option<String>,
    author: Option<String>,
    language: Option<String>,
    description: Option<String>,
    manifest: HashMap<String, ManifestItem>,
    spine_idrefs: Vec<String>,
}

fn parse_opf(xml: &str) -> ParsedOpf {
    let mut opf = ParsedOpf::default();
    let mut reader = Reader::from_str(xml);
    let mut current_meta: Option<&'static str> = None;
    let mut text_buf = String::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = xml_local_name(e.name().into_inner());
                match local {
                    b"title" => {
                        current_meta = Some("title");
                        text_buf.clear();
                    }
                    b"creator" => {
                        current_meta = Some("creator");
                        text_buf.clear();
                    }
                    b"language" => {
                        current_meta = Some("language");
                        text_buf.clear();
                    }
                    b"description" => {
                        current_meta = Some("description");
                        text_buf.clear();
                    }
                    b"item" => register_manifest_item(&e, &reader, &mut opf),
                    b"itemref" => {
                        if let Some(idref) = attr_val(&e, b"idref", &reader) {
                            opf.spine_idrefs.push(idref);
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::Empty(e)) => {
                let local = xml_local_name(e.name().into_inner());
                if local == b"item" {
                    register_manifest_item(&e, &reader, &mut opf);
                } else if local == b"itemref" {
                    if let Some(idref) = attr_val(&e, b"idref", &reader) {
                        opf.spine_idrefs.push(idref);
                    }
                }
            }
            Ok(Event::Text(e)) if current_meta.is_some() => {
                if let Ok(t) = e.decode() {
                    text_buf.push_str(&t);
                }
            }
            Ok(Event::GeneralRef(e)) if current_meta.is_some() => {
                if let Some(ch) = decode_xml_entity(e.as_ref()) {
                    text_buf.push_str(&ch);
                }
            }
            Ok(Event::End(_)) => {
                if let Some(field) = current_meta.take() {
                    let trimmed = text_buf.trim().to_string();
                    if !trimmed.is_empty() {
                        match field {
                            "title" if opf.title.is_none() => opf.title = Some(trimmed),
                            "creator" if opf.author.is_none() => opf.author = Some(trimmed),
                            "language" if opf.language.is_none() => opf.language = Some(trimmed),
                            "description" if opf.description.is_none() => {
                                opf.description = Some(trimmed)
                            }
                            _ => {}
                        }
                    }
                    text_buf.clear();
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    opf
}

fn register_manifest_item(e: &BytesStart<'_>, reader: &Reader<&[u8]>, opf: &mut ParsedOpf) {
    if let (Some(id), Some(href)) = (attr_val(e, b"id", reader), attr_val(e, b"href", reader)) {
        let media_type = attr_val(e, b"media-type", reader).unwrap_or_default();
        opf.manifest.insert(id, ManifestItem { href, media_type });
    }
}

fn extract_xhtml_blocks(
    xhtml: &str,
    chapter_index: usize,
    raw_text: &mut String,
    raw_u16_len: &mut usize,
) -> (Option<String>, Vec<EpubBlockDto>) {
    let mut blocks = Vec::new();
    let mut chapter_title: Option<String> = None;
    let mut reader = Reader::from_str(xhtml);
    // Tolerate HTML5 void tags and unclosed tags gracefully.
    reader.config_mut().check_end_names = false;

    let mut in_skip = 0usize; // <script>, <style>, <head>
    let mut in_title_tag = false;
    let mut title_buf = String::new();
    let mut active_block: Option<(EpubBlockKind, Option<i32>, String)> = None;
    let mut para_idx = 0usize;

    let flush_block = |active: &mut Option<(EpubBlockKind, Option<i32>, String)>,
                       chapter_title: &mut Option<String>,
                       blocks: &mut Vec<EpubBlockDto>,
                       raw_text: &mut String,
                       raw_u16_len: &mut usize,
                       para_idx: &mut usize| {
        if let Some((kind, h_lvl, buf)) = active.take() {
            let cleaned = collapse_ws(&buf);
            if cleaned.is_empty() {
                return;
            }
            if kind == EpubBlockKind::Heading && chapter_title.is_none() {
                *chapter_title = Some(cleaned.clone());
            }
            if !raw_text.is_empty() {
                raw_text.push_str("\n\n");
                *raw_u16_len += 2;
            }
            let start_offset = *raw_u16_len;
            raw_text.push_str(&cleaned);
            *raw_u16_len += count_utf16_units(&cleaned);
            let end_offset = *raw_u16_len;
            let idx = *para_idx;
            *para_idx += 1;
            blocks.push(EpubBlockDto {
                id: format!("ch{chapter_index}-p{idx}"),
                chapter_index,
                paragraph_index: idx,
                kind,
                text: cleaned,
                heading_level: h_lvl,
                start_offset,
                end_offset,
            });
        }
    };

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(xml_local_name(e.name().into_inner()))
                    .to_ascii_lowercase();
                if tag == "title" {
                    in_title_tag = true;
                    title_buf.clear();
                    continue;
                }
                if matches!(tag.as_str(), "script" | "style" | "head" | "svg") {
                    in_skip += 1;
                    continue;
                }
                if in_skip > 0 {
                    continue;
                }
                if let Some((kind, h_lvl)) = map_block_tag(&tag) {
                    flush_block(
                        &mut active_block,
                        &mut chapter_title,
                        &mut blocks,
                        raw_text,
                        raw_u16_len,
                        &mut para_idx,
                    );
                    active_block = Some((kind, h_lvl, String::new()));
                } else if tag == "td" || tag == "th" {
                    if let Some((_, _, ref mut buf)) = active_block {
                        if !buf.is_empty() && !buf.ends_with(" | ") {
                            buf.push_str(" | ");
                        }
                    }
                }
            }
            Ok(Event::Empty(e)) => {
                if in_skip > 0 {
                    continue;
                }
                let tag = String::from_utf8_lossy(xml_local_name(e.name().into_inner()))
                    .to_ascii_lowercase();
                if tag == "br" {
                    if let Some((_, _, ref mut buf)) = active_block {
                        buf.push('\n');
                    }
                }
            }
            Ok(Event::Text(e)) => {
                if let Ok(t) = e.decode() {
                    if in_title_tag {
                        title_buf.push_str(&t);
                    } else if in_skip == 0 {
                        if active_block.is_none() && !t.trim().is_empty() {
                            active_block = Some((EpubBlockKind::Paragraph, None, String::new()));
                        }
                        if let Some((_, _, ref mut buf)) = active_block {
                            buf.push_str(&t);
                        }
                    }
                }
            }
            Ok(Event::GeneralRef(e)) => {
                if let Some(ch) = decode_xml_entity(e.as_ref()) {
                    if in_title_tag {
                        title_buf.push_str(&ch);
                    } else if in_skip == 0 {
                        if let Some((_, _, ref mut buf)) = active_block {
                            buf.push_str(&ch);
                        }
                    }
                }
            }
            Ok(Event::End(e)) => {
                let tag = String::from_utf8_lossy(xml_local_name(e.name().into_inner()))
                    .to_ascii_lowercase();
                if tag == "title" {
                    in_title_tag = false;
                    let cleaned = collapse_ws(&title_buf);
                    if !cleaned.is_empty() && chapter_title.is_none() {
                        chapter_title = Some(cleaned);
                    }
                    continue;
                }
                if matches!(tag.as_str(), "script" | "style" | "head" | "svg") {
                    in_skip = in_skip.saturating_sub(1);
                    continue;
                }
                if in_skip > 0 {
                    continue;
                }
                if map_block_tag(&tag).is_some() {
                    flush_block(
                        &mut active_block,
                        &mut chapter_title,
                        &mut blocks,
                        raw_text,
                        raw_u16_len,
                        &mut para_idx,
                    );
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }

    flush_block(
        &mut active_block,
        &mut chapter_title,
        &mut blocks,
        raw_text,
        raw_u16_len,
        &mut para_idx,
    );

    (chapter_title, blocks)
}

fn map_block_tag(tag: &str) -> Option<(EpubBlockKind, Option<i32>)> {
    match tag {
        "h1" => Some((EpubBlockKind::Heading, Some(1))),
        "h2" => Some((EpubBlockKind::Heading, Some(2))),
        "h3" => Some((EpubBlockKind::Heading, Some(3))),
        "h4" => Some((EpubBlockKind::Heading, Some(4))),
        "h5" => Some((EpubBlockKind::Heading, Some(5))),
        "h6" => Some((EpubBlockKind::Heading, Some(6))),
        "p" | "div" => Some((EpubBlockKind::Paragraph, None)),
        "li" => Some((EpubBlockKind::ListItem, None)),
        "blockquote" => Some((EpubBlockKind::Quote, None)),
        "pre" => Some((EpubBlockKind::CodeBlock, None)),
        "tr" => Some((EpubBlockKind::TableRow, None)),
        _ => None,
    }
}

fn collapse_ws(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut prev_ws = true;
    for ch in input.chars() {
        if ch == '\n' {
            if !out.is_empty() && !out.ends_with('\n') {
                out.push('\n');
            }
            prev_ws = true;
        } else if ch.is_whitespace() && ch != '\u{200C}' && ch != '\u{200D}' {
            if !prev_ws {
                out.push(' ');
                prev_ws = true;
            }
        } else {
            out.push(ch);
            prev_ws = false;
        }
    }
    out.trim().to_string()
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
