use folio_core::Utf16OffsetMapper;
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};

use crate::normalizer::{NormalizedText, TextNormalizer};
use crate::types::{DocumentChunkDto, ExtractedBlock, ExtractedBlockType, ExtractedDocument};

/// Tunable size and overlap parameters mirroring Dart `ChunkingConfig`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct ChunkingConfig {
    pub target_chunk_chars: usize,
    pub max_chunk_chars: usize,
    pub overlap_chars: usize,
}

impl Default for ChunkingConfig {
    fn default() -> Self {
        Self {
            target_chunk_chars: 900,
            max_chunk_chars: 1300,
            overlap_chars: 150,
        }
    }
}

struct PreparedBlock<'a> {
    source: &'a ExtractedBlock,
    normalized: NormalizedText,
}

/// Exact Rust port of Dart `StructureAwareChunker` preserving page/slide/chapter/sheet/notes/OCR/table
/// boundaries, sentence-aware split points, overlap word-snapping, `paragraphs` sub-offset maps,
/// and exact UTF-16 offsets.
pub struct StructureAwareChunker {
    pub config: ChunkingConfig,
    normalizer: TextNormalizer,
}

impl Default for StructureAwareChunker {
    fn default() -> Self {
        Self::new(ChunkingConfig::default())
    }
}

impl StructureAwareChunker {
    pub fn new(config: ChunkingConfig) -> Self {
        Self {
            config,
            normalizer: TextNormalizer,
        }
    }

    pub fn chunk(&self, document_id: &str, document: &ExtractedDocument) -> Vec<DocumentChunkDto> {
        if document.blocks.is_empty() {
            return Vec::new();
        }
        match document.format.as_str() {
            "csv" => self.chunk_csv_blocks(document_id, document),
            "xlsx" => self.chunk_xlsx_blocks(document_id, document),
            _ => self.chunk_structured_text_blocks(document_id, document),
        }
    }

    fn chunk_xlsx_blocks(
        &self,
        document_id: &str,
        document: &ExtractedDocument,
    ) -> Vec<DocumentChunkDto> {
        let mut chunks = Vec::new();
        let mut buffer_lines: Vec<String> = Vec::new();
        let mut buffer_len_u16 = 0usize;
        let mut current_rows: Vec<&ExtractedBlock> = Vec::new();
        let mut active_sheet_index: Option<i64> = None;
        let mut active_is_ocr = false;

        let flush = |chunks: &mut Vec<DocumentChunkDto>,
                     buffer_lines: &mut Vec<String>,
                     current_rows: &mut Vec<&ExtractedBlock>,
                     buffer_len_u16: &mut usize,
                     active_sheet_index: &mut Option<i64>,
                     active_is_ocr: &mut bool| {
            if current_rows.is_empty() {
                return;
            }
            let first = current_rows[0];
            let last = *current_rows.last().unwrap();
            let chunk_index = chunks.len();
            let is_ocr = *active_is_ocr;

            let mut meta = Map::new();
            meta.insert(
                "kind".to_string(),
                Value::String(if is_ocr { "xlsx_image_ocr" } else { "xlsx" }.to_string()),
            );
            if let Some(v) = first.location_metadata.get("sheetIndex") {
                meta.insert("sheetIndex".to_string(), v.clone());
            }
            if let Some(v) = first.location_metadata.get("sheetName") {
                meta.insert("sheetName".to_string(), v.clone());
            }

            if is_ocr {
                meta.insert("isOcr".to_string(), Value::Bool(true));
                for k in [
                    "mediaPath",
                    "ocrEngine",
                    "ocrLanguage",
                    "ocrBbox",
                    "ocrWords",
                ] {
                    if let Some(v) = first.location_metadata.get(k) {
                        meta.insert(k.to_string(), v.clone());
                    }
                }
            } else {
                let row_start = first
                    .location_metadata
                    .get("rowIndex")
                    .and_then(Value::as_i64)
                    .unwrap_or(0);
                let row_end = last
                    .location_metadata
                    .get("rowIndex")
                    .and_then(Value::as_i64)
                    .unwrap_or(row_start);
                meta.insert("rowStart".to_string(), json!(row_start));
                meta.insert("rowEnd".to_string(), json!(row_end));
                if let Some(v) = first.location_metadata.get("columnCount") {
                    meta.insert("columnCount".to_string(), v.clone());
                }
                if let Some(Value::Array(arr)) = first.location_metadata.get("headers") {
                    let headers: Vec<Value> = arr.iter().take(32).cloned().collect();
                    if !headers.is_empty() {
                        meta.insert("headers".to_string(), Value::Array(headers));
                    }
                }
            }

            let heading = first
                .location_metadata
                .get("sheetName")
                .and_then(Value::as_str)
                .map(|s| s.to_string())
                .or_else(|| first.heading.clone());

            chunks.push(DocumentChunkDto {
                id: format!("{document_id}_c{chunk_index}"),
                document_id: document_id.to_string(),
                chunk_index,
                extracted_text: buffer_lines.join("\n"),
                page_number: None,
                heading,
                start_offset: first.start_offset,
                end_offset: last.end_offset,
                location_metadata: Value::Object(meta).to_string(),
            });

            buffer_lines.clear();
            current_rows.clear();
            *buffer_len_u16 = 0;
            *active_sheet_index = None;
            *active_is_ocr = false;
        };

        for block in &document.blocks {
            let norm = self
                .normalizer
                .normalize(&block.text, block.start_offset, true);
            if norm.is_empty() {
                continue;
            }
            let block_sheet = block
                .location_metadata
                .get("sheetIndex")
                .and_then(Value::as_i64)
                .unwrap_or(0);
            let block_ocr = block
                .location_metadata
                .get("isOcr")
                .and_then(Value::as_bool)
                .unwrap_or(false);

            if !current_rows.is_empty()
                && (active_sheet_index != Some(block_sheet) || active_is_ocr != block_ocr)
            {
                flush(
                    &mut chunks,
                    &mut buffer_lines,
                    &mut current_rows,
                    &mut buffer_len_u16,
                    &mut active_sheet_index,
                    &mut active_is_ocr,
                );
            }

            let added_len = if buffer_lines.is_empty() {
                norm.utf16_len
            } else {
                norm.utf16_len + 1
            };
            if !current_rows.is_empty()
                && buffer_len_u16 + added_len > self.config.target_chunk_chars
            {
                flush(
                    &mut chunks,
                    &mut buffer_lines,
                    &mut current_rows,
                    &mut buffer_len_u16,
                    &mut active_sheet_index,
                    &mut active_is_ocr,
                );
            }

            active_sheet_index = Some(block_sheet);
            active_is_ocr = block_ocr;
            buffer_lines.push(norm.text);
            current_rows.push(block);
            buffer_len_u16 += if buffer_lines.len() == 1 {
                norm.utf16_len
            } else {
                norm.utf16_len + 1
            };

            if buffer_len_u16 >= self.config.max_chunk_chars {
                flush(
                    &mut chunks,
                    &mut buffer_lines,
                    &mut current_rows,
                    &mut buffer_len_u16,
                    &mut active_sheet_index,
                    &mut active_is_ocr,
                );
            }
        }

        flush(
            &mut chunks,
            &mut buffer_lines,
            &mut current_rows,
            &mut buffer_len_u16,
            &mut active_sheet_index,
            &mut active_is_ocr,
        );
        chunks
    }

    fn chunk_csv_blocks(
        &self,
        document_id: &str,
        document: &ExtractedDocument,
    ) -> Vec<DocumentChunkDto> {
        let mut chunks = Vec::new();
        let mut buffer_lines: Vec<String> = Vec::new();
        let mut buffer_len_u16 = 0usize;
        let mut current_rows: Vec<&ExtractedBlock> = Vec::new();

        let headers: Vec<Value> = document
            .metadata
            .get("headers")
            .and_then(Value::as_array)
            .map(|arr| arr.iter().take(24).cloned().collect())
            .unwrap_or_default();

        let flush = |chunks: &mut Vec<DocumentChunkDto>,
                     buffer_lines: &mut Vec<String>,
                     current_rows: &mut Vec<&ExtractedBlock>,
                     buffer_len_u16: &mut usize| {
            if current_rows.is_empty() {
                return;
            }
            let first = current_rows[0];
            let last = *current_rows.last().unwrap();
            let chunk_index = chunks.len();

            let row_start = first
                .location_metadata
                .get("rowIndex")
                .and_then(Value::as_i64)
                .unwrap_or(0);
            let row_end = last
                .location_metadata
                .get("rowIndex")
                .and_then(Value::as_i64)
                .unwrap_or(row_start);

            let mut meta = Map::new();
            meta.insert("kind".to_string(), Value::String("csv".to_string()));
            meta.insert("rowStart".to_string(), json!(row_start));
            meta.insert("rowEnd".to_string(), json!(row_end));
            if let Some(ls) = first.line_start {
                meta.insert("lineStart".to_string(), json!(ls));
            }
            if let Some(le) = last.line_end {
                meta.insert("lineEnd".to_string(), json!(le));
            }
            if let Some(v) = document.metadata.get("delimiter") {
                meta.insert("delimiter".to_string(), v.clone());
            }
            if let Some(v) = document.metadata.get("columnCount") {
                meta.insert("columnCount".to_string(), v.clone());
            }
            if !headers.is_empty() {
                meta.insert("headers".to_string(), Value::Array(headers.clone()));
            }

            chunks.push(DocumentChunkDto {
                id: format!("{document_id}_c{chunk_index}"),
                document_id: document_id.to_string(),
                chunk_index,
                extracted_text: buffer_lines.join("\n"),
                page_number: None,
                heading: first.heading.clone(),
                start_offset: first.start_offset,
                end_offset: last.end_offset,
                location_metadata: Value::Object(meta).to_string(),
            });

            buffer_lines.clear();
            current_rows.clear();
            *buffer_len_u16 = 0;
        };

        for block in &document.blocks {
            let norm = self
                .normalizer
                .normalize(&block.text, block.start_offset, true);
            if norm.is_empty() {
                continue;
            }

            let added_len = if buffer_lines.is_empty() {
                norm.utf16_len
            } else {
                norm.utf16_len + 1
            };
            if !current_rows.is_empty()
                && buffer_len_u16 + added_len > self.config.target_chunk_chars
            {
                flush(
                    &mut chunks,
                    &mut buffer_lines,
                    &mut current_rows,
                    &mut buffer_len_u16,
                );
            }

            buffer_lines.push(norm.text);
            current_rows.push(block);
            buffer_len_u16 += if buffer_lines.len() == 1 {
                norm.utf16_len
            } else {
                norm.utf16_len + 1
            };

            if buffer_len_u16 >= self.config.max_chunk_chars {
                flush(
                    &mut chunks,
                    &mut buffer_lines,
                    &mut current_rows,
                    &mut buffer_len_u16,
                );
            }
        }

        flush(
            &mut chunks,
            &mut buffer_lines,
            &mut current_rows,
            &mut buffer_len_u16,
        );
        chunks
    }

    fn chunk_structured_text_blocks(
        &self,
        document_id: &str,
        document: &ExtractedDocument,
    ) -> Vec<DocumentChunkDto> {
        let mut chunks = Vec::new();
        let mut active_blocks: Vec<PreparedBlock<'_>> = Vec::new();
        let mut active_chars_u16 = 0usize;

        let flush_active = |chunks: &mut Vec<DocumentChunkDto>,
                            active_blocks: &mut Vec<PreparedBlock<'_>>,
                            active_chars_u16: &mut usize| {
            if active_blocks.is_empty() {
                return;
            }
            let first = &active_blocks[0];
            let last = active_blocks.last().unwrap();
            let text = active_blocks
                .iter()
                .map(|b| b.normalized.text.as_str())
                .collect::<Vec<_>>()
                .join("\n\n");
            let (orig_start, _) = first
                .normalized
                .map_range_to_original(0, first.normalized.utf16_len);
            let (_, orig_end) = last
                .normalized
                .map_range_to_original(0, last.normalized.utf16_len);

            let heading = pick_heading(active_blocks);
            let meta = merge_location_meta(&document.format, active_blocks);
            let chunk_index = chunks.len();

            chunks.push(DocumentChunkDto {
                id: format!("{document_id}_c{chunk_index}"),
                document_id: document_id.to_string(),
                chunk_index,
                extracted_text: text,
                page_number: first.source.page_number,
                heading,
                start_offset: orig_start,
                end_offset: orig_end,
                location_metadata: Value::Object(meta).to_string(),
            });

            active_blocks.clear();
            *active_chars_u16 = 0;
        };

        for block in &document.blocks {
            let norm = self
                .normalizer
                .normalize(&block.text, block.start_offset, false);
            if norm.is_empty() {
                continue;
            }
            let prepared = PreparedBlock {
                source: block,
                normalized: norm,
            };

            if let Some(last) = active_blocks.last() {
                // Never merge blocks from different PDF pages or PPTX slides.
                if block.page_number.is_some() && last.source.page_number != block.page_number {
                    flush_active(&mut chunks, &mut active_blocks, &mut active_chars_u16);
                }
            }

            if let Some(last) = active_blocks.last() {
                // Never merge blocks from different EPUB chapters.
                let prev_ch = last.source.location_metadata.get("chapterIndex");
                let next_ch = block.location_metadata.get("chapterIndex");
                if (prev_ch.is_some() || next_ch.is_some()) && prev_ch != next_ch {
                    flush_active(&mut chunks, &mut active_blocks, &mut active_chars_u16);
                }
            }

            if let Some(last) = active_blocks.last() {
                // Keep PPTX speaker notes separate from slide body text.
                let prev_notes = last
                    .source
                    .location_metadata
                    .get("sectionType")
                    .and_then(Value::as_str)
                    == Some("notes");
                let next_notes = block
                    .location_metadata
                    .get("sectionType")
                    .and_then(Value::as_str)
                    == Some("notes");
                if prev_notes != next_notes {
                    flush_active(&mut chunks, &mut active_blocks, &mut active_chars_u16);
                }
            }

            if let Some(last) = active_blocks.last() {
                // Separate OCR blocks from native selectable text blocks.
                let prev_ocr = last
                    .source
                    .location_metadata
                    .get("isOcr")
                    .and_then(Value::as_bool)
                    == Some(true);
                let next_ocr = block
                    .location_metadata
                    .get("isOcr")
                    .and_then(Value::as_bool)
                    == Some(true);
                if prev_ocr != next_ocr {
                    flush_active(&mut chunks, &mut active_blocks, &mut active_chars_u16);
                }
            }

            if let Some(last) = active_blocks.last() {
                // Separate table rows from prose blocks.
                if (block.block_type == ExtractedBlockType::TableRow)
                    != (last.source.block_type == ExtractedBlockType::TableRow)
                {
                    flush_active(&mut chunks, &mut active_blocks, &mut active_chars_u16);
                }
            }

            if block.block_type == ExtractedBlockType::Heading && !active_blocks.is_empty() {
                let only_headings = active_blocks
                    .iter()
                    .all(|b| b.source.block_type == ExtractedBlockType::Heading);
                if !only_headings {
                    flush_active(&mut chunks, &mut active_blocks, &mut active_chars_u16);
                }
            }

            if prepared.normalized.utf16_len > self.config.max_chunk_chars {
                flush_active(&mut chunks, &mut active_blocks, &mut active_chars_u16);
                self.append_oversized_block(&mut chunks, document_id, &document.format, &prepared);
                continue;
            }

            let sep = if active_blocks.is_empty() { 0 } else { 2 };
            if !active_blocks.is_empty()
                && active_chars_u16 + sep + prepared.normalized.utf16_len
                    > self.config.target_chunk_chars
            {
                flush_active(&mut chunks, &mut active_blocks, &mut active_chars_u16);
            }

            let sep_now = if active_blocks.is_empty() { 0 } else { 2 };
            active_chars_u16 += sep_now + prepared.normalized.utf16_len;
            active_blocks.push(prepared);
        }

        flush_active(&mut chunks, &mut active_blocks, &mut active_chars_u16);
        chunks
    }

    fn append_oversized_block(
        &self,
        chunks: &mut Vec<DocumentChunkDto>,
        document_id: &str,
        format: &str,
        block: &PreparedBlock<'_>,
    ) {
        let text = &block.normalized.text;
        let units: Vec<u16> = text.encode_utf16().collect();
        let mapper = Utf16OffsetMapper::new(text);
        let len = units.len();
        let mut start = 0usize;

        while start < len {
            let mut target_end = start + self.config.target_chunk_chars;
            if target_end >= len {
                target_end = len;
            } else {
                let max_end = (start + self.config.max_chunk_chars).min(len);
                target_end = self.find_clean_split_point(&units, start, target_end, max_end);
            }

            let mut trimmed_start = start;
            let mut trimmed_end = target_end;
            while trimmed_start < trimmed_end && is_whitespace_u16(units[trimmed_start]) {
                trimmed_start += 1;
            }
            while trimmed_end > trimmed_start && is_whitespace_u16(units[trimmed_end - 1]) {
                trimmed_end -= 1;
            }

            if trimmed_end > trimmed_start {
                let (orig_start, orig_end) = block
                    .normalized
                    .map_range_to_original(trimmed_start, trimmed_end);
                let byte_start = mapper.utf16_to_byte(trimmed_start);
                let byte_end = mapper.utf16_to_byte(trimmed_end);
                let slice = text[byte_start..byte_end].to_string();

                let chunk_index = chunks.len();
                let mut meta = Map::new();
                meta.insert("kind".to_string(), Value::String(format.to_string()));
                for (k, v) in &block.source.location_metadata {
                    meta.insert(k.clone(), v.clone());
                }
                if let Some(p) = block.source.page_number {
                    meta.insert("pageNumber".to_string(), json!(p));
                }
                if let Some(ls) = block.source.line_start {
                    meta.insert("lineStart".to_string(), json!(ls));
                }
                if let Some(le) = block.source.line_end {
                    meta.insert("lineEnd".to_string(), json!(le));
                }

                chunks.push(DocumentChunkDto {
                    id: format!("{document_id}_c{chunk_index}"),
                    document_id: document_id.to_string(),
                    chunk_index,
                    extracted_text: slice,
                    page_number: block.source.page_number,
                    heading: block.source.heading.clone(),
                    start_offset: orig_start,
                    end_offset: orig_end,
                    location_metadata: Value::Object(meta).to_string(),
                });
            }

            if target_end >= len {
                break;
            }
            let next_start = target_end.saturating_sub(self.config.overlap_chars);
            start = if next_start > start {
                advance_to_word_start(&units, next_start, target_end)
            } else {
                target_end
            };
        }
    }

    fn find_clean_split_point(
        &self,
        units: &[u16],
        start: usize,
        target_end: usize,
        max_end: usize,
    ) -> usize {
        let min_break = start + (self.config.target_chunk_chars / 2);

        // 1. Prefer newline boundary near target_end.
        for (i, &u) in units
            .iter()
            .enumerate()
            .take(max_end.min(units.len()))
            .skip(target_end)
        {
            if u == 0x0A {
                return i;
            }
        }
        for i in (min_break..=target_end.min(units.len().saturating_sub(1))).rev() {
            if units[i] == 0x0A {
                return i;
            }
        }

        // 2. Prefer sentence ending ('. ', '! ', '? ', '؟ ', '۔ ') near target_end.
        for i in (min_break..=target_end.min(units.len().saturating_sub(1))).rev() {
            let c = units[i];
            if (c == 0x2E || c == 0x21 || c == 0x3F || c == 0x061F || c == 0x06D4)
                && i + 1 < units.len()
                && is_whitespace_u16(units[i + 1])
            {
                return i + 1;
            }
        }

        // 3. Prefer whitespace boundary so we never split mid-word.
        for i in (min_break..=target_end.min(units.len().saturating_sub(1))).rev() {
            if is_whitespace_u16(units[i]) {
                return i;
            }
        }

        target_end
    }
}

fn advance_to_word_start(units: &[u16], candidate: usize, limit: usize) -> usize {
    if candidate == 0 || candidate >= limit {
        return candidate;
    }
    if is_whitespace_u16(units[candidate - 1]) {
        return candidate;
    }
    for (i, &u) in units.iter().enumerate().take(limit).skip(candidate) {
        if u == 0x20 && i + 1 < limit {
            return i + 1;
        }
    }
    candidate
}

#[inline]
fn is_whitespace_u16(code: u16) -> bool {
    code == 0x20 || code == 0x0A || code == 0x09 || code == 0x0D
}

fn pick_heading(blocks: &[PreparedBlock<'_>]) -> Option<String> {
    for b in blocks {
        if let Some(ref h) = b.source.heading {
            if !h.is_empty() {
                return Some(h.clone());
            }
        }
    }
    None
}

fn merge_location_meta(format: &str, blocks: &[PreparedBlock<'_>]) -> Map<String, Value> {
    let first = blocks[0].source;
    let last = blocks.last().unwrap().source;
    let is_ocr = blocks.iter().any(|b| {
        b.source
            .location_metadata
            .get("isOcr")
            .and_then(Value::as_bool)
            == Some(true)
    });
    let kind = if is_ocr && format == "pdf" {
        "pdf_ocr"
    } else {
        format
    };

    let mut result = Map::new();
    result.insert("kind".to_string(), Value::String(kind.to_string()));

    if let Some(p) = first.page_number {
        result.insert("pageNumber".to_string(), json!(p));
    }
    for k in [
        "pageCount",
        "pageStartOffset",
        "paragraphId",
        "paragraphIndex",
        "tableIndex",
        "rowIndex",
        "slideNumber",
        "slideIndex",
        "slideCount",
        "sectionType",
        "chapterIndex",
        "chapterNumber",
        "chapterTitle",
        "chapterCount",
    ] {
        if let Some(v) = first.location_metadata.get(k) {
            result.insert(k.to_string(), v.clone());
        }
    }
    if let Some(v) = last.location_metadata.get("pageEndOffset") {
        result.insert("pageEndOffset".to_string(), v.clone());
    }
    if let Some(ls) = first.line_start {
        result.insert("lineStart".to_string(), json!(ls));
    }
    if let Some(le) = last.line_end {
        result.insert("lineEnd".to_string(), json!(le));
    }

    // Per-paragraph relative UTF-16 offsets inside multi-block chunks.
    let mut paragraph_map = Vec::new();
    let mut cursor_u16 = 0usize;
    for b in blocks {
        if let Some(pid) = b.source.location_metadata.get("paragraphId") {
            let mut entry = Map::new();
            entry.insert("id".to_string(), pid.clone());
            entry.insert("offset".to_string(), json!(cursor_u16));
            for k in ["paragraphIndex", "tableIndex", "rowIndex", "sectionType"] {
                if let Some(v) = b.source.location_metadata.get(k) {
                    entry.insert(k.to_string(), v.clone());
                }
            }
            if let Some(ref h) = b.source.heading {
                entry.insert("heading".to_string(), Value::String(h.clone()));
            }
            paragraph_map.push(Value::Object(entry));
        }
        cursor_u16 += b.normalized.utf16_len + 2; // matches `.join("\n\n")`
    }
    if paragraph_map.len() > 1 {
        result.insert("paragraphs".to_string(), Value::Array(paragraph_map));
    }

    for b in blocks {
        if let Some(v) = b.source.location_metadata.get("sectionAnchor") {
            result.insert("sectionAnchor".to_string(), v.clone());
            break;
        }
    }
    for b in blocks {
        if let Some(v) = b.source.location_metadata.get("headingPath") {
            result.insert("headingPath".to_string(), v.clone());
            break;
        }
    }

    result
}
