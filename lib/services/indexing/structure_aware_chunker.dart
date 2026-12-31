import 'dart:convert';

import 'package:folio_agent/domain/documents/entities/document_chunk.dart';
import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/indexing/text_normalizer.dart';

/// Tunable size and overlap parameters for [StructureAwareChunker].
class ChunkingConfig {
  final int targetChunkChars;
  final int maxChunkChars;
  final int overlapChars;

  const ChunkingConfig({this.targetChunkChars = 900, this.maxChunkChars = 1300, this.overlapChars = 150})
    : assert(targetChunkChars > 0),
      assert(maxChunkChars >= targetChunkChars),
      assert(overlapChars >= 0 && overlapChars < targetChunkChars);
}

class _PreparedBlock {
  final ExtractedBlock source;
  final NormalizedText normalized;

  const _PreparedBlock({required this.source, required this.normalized});
}

/// Structure-aware chunker that respects PDF page boundaries, headings,
/// paragraphs, DOCX tables, code blocks, and CSV table row boundaries while
/// preserving exact original character offsets and format-specific location
/// metadata.
class StructureAwareChunker {
  final ChunkingConfig config;
  final TextNormalizer _normalizer;

  const StructureAwareChunker({this.config = const ChunkingConfig(), TextNormalizer normalizer = const TextNormalizer()})
    : _normalizer = normalizer;

  List<DocumentChunk> chunk({required String documentId, required ExtractedDocument document}) {
    if (document.blocks.isEmpty) return const [];
    if (document.format == 'csv') {
      return _chunkCsvBlocks(documentId: documentId, document: document);
    }
    if (document.format == 'xlsx') {
      return _chunkXlsxBlocks(documentId: documentId, document: document);
    }
    return _chunkStructuredTextBlocks(documentId: documentId, document: document);
  }

  List<DocumentChunk> _chunkXlsxBlocks({required String documentId, required ExtractedDocument document}) {
    final chunks = <DocumentChunk>[];
    final bufferLines = <String>[];
    var bufferLength = 0;
    final currentRows = <ExtractedBlock>[];
    int? activeSheetIndex;

    var activeIsOcr = false;

    void flushSheetRows() {
      if (currentRows.isEmpty) return;
      final first = currentRows.first;
      final last = currentRows.last;
      final chunkIndex = chunks.length;

      final isOcrChunk = activeIsOcr;
      final meta = <String, Object?>{
        'kind': isOcrChunk ? 'xlsx_image_ocr' : 'xlsx',
        if (first.locationMetadata['sheetIndex'] != null) 'sheetIndex': first.locationMetadata['sheetIndex'],
        if (first.locationMetadata['sheetName'] != null) 'sheetName': first.locationMetadata['sheetName'],
      };

      if (isOcrChunk) {
        meta['isOcr'] = true;
        if (first.locationMetadata['mediaPath'] != null) meta['mediaPath'] = first.locationMetadata['mediaPath'];
        if (first.locationMetadata['ocrEngine'] != null) meta['ocrEngine'] = first.locationMetadata['ocrEngine'];
        if (first.locationMetadata['ocrLanguage'] != null) meta['ocrLanguage'] = first.locationMetadata['ocrLanguage'];
        if (first.locationMetadata['ocrBbox'] != null) meta['ocrBbox'] = first.locationMetadata['ocrBbox'];
        if (first.locationMetadata['ocrWords'] != null) meta['ocrWords'] = first.locationMetadata['ocrWords'];
      } else {
        final rowStart = (first.locationMetadata['rowIndex'] as num?)?.toInt() ?? 0;
        final rowEnd = (last.locationMetadata['rowIndex'] as num?)?.toInt() ?? rowStart;
        final rawHeaders = first.locationMetadata['headers'];
        final headers = rawHeaders is List ? rawHeaders.map((e) => '$e').take(32).toList() : const <String>[];
        meta['rowStart'] = rowStart;
        meta['rowEnd'] = rowEnd;
        if (first.locationMetadata['columnCount'] != null) meta['columnCount'] = first.locationMetadata['columnCount'];
        if (headers.isNotEmpty) meta['headers'] = headers;
      }

      chunks.add(
        DocumentChunk(
          id: '${documentId}_c$chunkIndex',
          documentId: documentId,
          chunkIndex: chunkIndex,
          extractedText: bufferLines.join('\n'),
          heading: (first.locationMetadata['sheetName'] as String?) ?? first.heading,
          startOffset: first.startOffset,
          endOffset: last.endOffset,
          locationMetadata: jsonEncode(meta),
        ),
      );

      bufferLines.clear();
      currentRows.clear();
      bufferLength = 0;
      activeSheetIndex = null;
      activeIsOcr = false;
    }

    for (final block in document.blocks) {
      final norm = _normalizer.normalize(block.text, baseOffset: block.startOffset, collapseNewlines: true);
      if (norm.isEmpty) continue;

      final blockSheetIndex = (block.locationMetadata['sheetIndex'] as num?)?.toInt() ?? 0;
      final blockIsOcr = block.locationMetadata['isOcr'] == true;
      // Never merge rows from different worksheets or mix OCR image blocks with cell rows.
      if (currentRows.isNotEmpty && (activeSheetIndex != blockSheetIndex || activeIsOcr != blockIsOcr)) {
        flushSheetRows();
      }

      final addedLen = bufferLines.isEmpty ? norm.text.length : norm.text.length + 1;
      if (currentRows.isNotEmpty && bufferLength + addedLen > config.targetChunkChars) {
        flushSheetRows();
      }

      activeSheetIndex = blockSheetIndex;
      activeIsOcr = blockIsOcr;
      bufferLines.add(norm.text);
      currentRows.add(block);
      bufferLength += bufferLines.length == 1 ? norm.text.length : norm.text.length + 1;

      if (bufferLength >= config.maxChunkChars) {
        flushSheetRows();
      }
    }

    flushSheetRows();
    return chunks;
  }

  List<DocumentChunk> _chunkCsvBlocks({required String documentId, required ExtractedDocument document}) {
    final chunks = <DocumentChunk>[];
    final bufferLines = <String>[];
    var bufferLength = 0;
    final currentRows = <ExtractedBlock>[];

    final rawHeaders = document.metadata['headers'];
    final headers = rawHeaders is List ? rawHeaders.map((e) => '$e').take(24).toList() : const <String>[];

    void flushRows() {
      if (currentRows.isEmpty) return;
      final first = currentRows.first;
      final last = currentRows.last;
      final chunkIndex = chunks.length;

      final rowStart = (first.locationMetadata['rowIndex'] as num?)?.toInt() ?? 0;
      final rowEnd = (last.locationMetadata['rowIndex'] as num?)?.toInt() ?? rowStart;

      final meta = <String, Object?>{
        'kind': 'csv',
        'rowStart': rowStart,
        'rowEnd': rowEnd,
        if (first.lineStart != null) 'lineStart': first.lineStart,
        if (last.lineEnd != null) 'lineEnd': last.lineEnd,
        if (document.metadata['delimiter'] != null) 'delimiter': document.metadata['delimiter'],
        if (document.metadata['columnCount'] != null) 'columnCount': document.metadata['columnCount'],
        if (headers.isNotEmpty) 'headers': headers,
      };

      chunks.add(
        DocumentChunk(
          id: '${documentId}_c$chunkIndex',
          documentId: documentId,
          chunkIndex: chunkIndex,
          extractedText: bufferLines.join('\n'),
          heading: first.heading,
          startOffset: first.startOffset,
          endOffset: last.endOffset,
          locationMetadata: jsonEncode(meta),
        ),
      );

      bufferLines.clear();
      currentRows.clear();
      bufferLength = 0;
    }

    for (final block in document.blocks) {
      // Collapse internal newlines inside a single CSV row so 1 line in the chunk == 1 CSV row.
      final norm = _normalizer.normalize(block.text, baseOffset: block.startOffset, collapseNewlines: true);
      if (norm.isEmpty) continue;

      final addedLen = bufferLines.isEmpty ? norm.text.length : norm.text.length + 1;
      if (currentRows.isNotEmpty && bufferLength + addedLen > config.targetChunkChars) {
        flushRows();
      }

      bufferLines.add(norm.text);
      currentRows.add(block);
      bufferLength += bufferLines.length == 1 ? norm.text.length : norm.text.length + 1;

      if (bufferLength >= config.maxChunkChars) {
        flushRows();
      }
    }

    flushRows();
    return chunks;
  }

  List<DocumentChunk> _chunkStructuredTextBlocks({required String documentId, required ExtractedDocument document}) {
    final chunks = <DocumentChunk>[];
    final activeBlocks = <_PreparedBlock>[];
    var activeChars = 0;

    void flushActive() {
      if (activeBlocks.isEmpty) return;
      final first = activeBlocks.first;
      final last = activeBlocks.last;
      final text = activeBlocks.map((b) => b.normalized.text).join('\n\n');
      final origRangeStart = first.normalized.mapRangeToOriginal(0, first.normalized.text.length).start;
      final origRangeEnd = last.normalized.mapRangeToOriginal(0, last.normalized.text.length).end;

      final heading = _pickHeading(activeBlocks);
      final meta = _mergeLocationMeta(document.format, activeBlocks);

      final chunkIndex = chunks.length;
      chunks.add(
        DocumentChunk(
          id: '${documentId}_c$chunkIndex',
          documentId: documentId,
          chunkIndex: chunkIndex,
          extractedText: text,
          pageNumber: first.source.pageNumber,
          heading: heading,
          startOffset: origRangeStart,
          endOffset: origRangeEnd,
          locationMetadata: jsonEncode(meta),
        ),
      );

      activeBlocks.clear();
      activeChars = 0;
    }

    for (final block in document.blocks) {
      final norm = _normalizer.normalize(block.text, baseOffset: block.startOffset);
      if (norm.isEmpty) continue;

      final prepared = _PreparedBlock(source: block, normalized: norm);

      // Never merge blocks from different PDF pages or PPTX slides into a single chunk.
      if (activeBlocks.isNotEmpty && block.pageNumber != null && activeBlocks.last.source.pageNumber != block.pageNumber) {
        flushActive();
      }

      // Never merge blocks from different EPUB chapters into a single chunk.
      final prevChapter = activeBlocks.isNotEmpty ? activeBlocks.last.source.locationMetadata['chapterIndex'] : null;
      final nextChapter = block.locationMetadata['chapterIndex'];
      if (activeBlocks.isNotEmpty && (prevChapter != null || nextChapter != null) && prevChapter != nextChapter) {
        flushActive();
      }

      // Keep PPTX speaker notes separate from slide body text so slideSection anchors stay exact.
      if (activeBlocks.isNotEmpty &&
          ((block.locationMetadata['sectionType'] == 'notes') != (activeBlocks.last.source.locationMetadata['sectionType'] == 'notes'))) {
        flushActive();
      }

      // Separate OCR blocks from native selectable text blocks.
      if (activeBlocks.isNotEmpty &&
          ((block.locationMetadata['isOcr'] == true) != (activeBlocks.last.source.locationMetadata['isOcr'] == true))) {
        flushActive();
      }

      // Separate table rows from prose blocks so table/paragraph anchors stay exact.
      if (activeBlocks.isNotEmpty &&
          ((block.type == ExtractedBlockType.tableRow) != (activeBlocks.last.source.type == ExtractedBlockType.tableRow))) {
        flushActive();
      }

      // Start a fresh section chunk at heading boundaries when existing buffer already has body text.
      if (block.type == ExtractedBlockType.heading && activeBlocks.isNotEmpty) {
        final onlyHeadings = activeBlocks.every((b) => b.source.type == ExtractedBlockType.heading);
        if (!onlyHeadings) {
          flushActive();
        }
      }

      // Oversized single block: flush pending buffer first, then split cleanly with overlap.
      if (norm.text.length > config.maxChunkChars) {
        flushActive();
        _appendOversizedBlock(chunks: chunks, documentId: documentId, format: document.format, block: prepared);
        continue;
      }

      final separatorChars = activeBlocks.isEmpty ? 0 : 2;
      if (activeBlocks.isNotEmpty && activeChars + separatorChars + norm.text.length > config.targetChunkChars) {
        flushActive();
      }

      activeBlocks.add(prepared);
      activeChars += separatorChars + norm.text.length;
    }

    flushActive();
    return chunks;
  }

  void _appendOversizedBlock({
    required List<DocumentChunk> chunks,
    required String documentId,
    required String format,
    required _PreparedBlock block,
  }) {
    final text = block.normalized.text;
    final len = text.length;
    var start = 0;

    while (start < len) {
      var targetEnd = start + config.targetChunkChars;
      if (targetEnd >= len) {
        targetEnd = len;
      } else {
        targetEnd = _findCleanSplitPoint(text, start: start, targetEnd: targetEnd, maxEnd: (start + config.maxChunkChars).clamp(0, len));
      }

      // Trim slice boundaries while preserving exact original character offsets.
      var trimmedStart = start;
      var trimmedEnd = targetEnd;
      while (trimmedStart < trimmedEnd && _isWhitespace(text.codeUnitAt(trimmedStart))) {
        trimmedStart += 1;
      }
      while (trimmedEnd > trimmedStart && _isWhitespace(text.codeUnitAt(trimmedEnd - 1))) {
        trimmedEnd -= 1;
      }

      if (trimmedEnd > trimmedStart) {
        final origRange = block.normalized.mapRangeToOriginal(trimmedStart, trimmedEnd);
        final chunkIndex = chunks.length;
        final meta = <String, Object?>{
          'kind': format,
          ...block.source.locationMetadata,
          if (block.source.pageNumber != null) 'pageNumber': block.source.pageNumber,
          if (block.source.lineStart != null) 'lineStart': block.source.lineStart,
          if (block.source.lineEnd != null) 'lineEnd': block.source.lineEnd,
        };
        chunks.add(
          DocumentChunk(
            id: '${documentId}_c$chunkIndex',
            documentId: documentId,
            chunkIndex: chunkIndex,
            extractedText: text.substring(trimmedStart, trimmedEnd),
            pageNumber: block.source.pageNumber,
            heading: block.source.heading,
            startOffset: origRange.start,
            endOffset: origRange.end,
            locationMetadata: jsonEncode(meta),
          ),
        );
      }

      if (targetEnd >= len) break;
      final nextStart = targetEnd - config.overlapChars;
      start = nextStart > start ? _advanceToWordStart(text, nextStart, targetEnd) : targetEnd;
    }
  }

  int _findCleanSplitPoint(String text, {required int start, required int targetEnd, required int maxEnd}) {
    final minBreak = start + (config.targetChunkChars ~/ 2);

    // 1. Prefer newline boundary near targetEnd.
    final nlAfter = text.indexOf('\n', targetEnd);
    if (nlAfter != -1 && nlAfter <= maxEnd) return nlAfter;
    final nlBefore = text.lastIndexOf('\n', targetEnd);
    if (nlBefore >= minBreak) return nlBefore;

    // 2. Prefer sentence ending ('. ', '! ', '? ', '؟ ', '۔ ') near targetEnd.
    for (var i = targetEnd; i >= minBreak; i--) {
      final c = text.codeUnitAt(i);
      if ((c == 0x2E || c == 0x21 || c == 0x3F || c == 0x061F) && i + 1 < text.length && _isWhitespace(text.codeUnitAt(i + 1))) {
        return i + 1;
      }
    }

    // 3. Prefer whitespace boundary so we never split mid-word.
    for (var i = targetEnd; i >= minBreak; i--) {
      if (_isWhitespace(text.codeUnitAt(i))) {
        return i;
      }
    }

    return targetEnd;
  }

  int _advanceToWordStart(String text, int candidate, int limit) {
    if (candidate <= 0 || candidate >= limit) return candidate;
    if (_isWhitespace(text.codeUnitAt(candidate - 1))) return candidate;
    final nextSpace = text.indexOf(' ', candidate);
    if (nextSpace != -1 && nextSpace + 1 < limit) {
      return nextSpace + 1;
    }
    return candidate;
  }

  static String? _pickHeading(List<_PreparedBlock> blocks) {
    for (final b in blocks) {
      if (b.source.heading != null && b.source.heading!.isNotEmpty) {
        return b.source.heading;
      }
    }
    return null;
  }

  static Map<String, Object?> _mergeLocationMeta(String format, List<_PreparedBlock> blocks) {
    final first = blocks.first.source;
    final last = blocks.last.source;
    final isOcr = blocks.any((b) => b.source.locationMetadata['isOcr'] == true);
    final kind = (isOcr && format == 'pdf') ? 'pdf_ocr' : format;
    final result = <String, Object?>{'kind': kind};

    if (first.pageNumber != null) result['pageNumber'] = first.pageNumber;
    if (first.locationMetadata['pageCount'] != null) result['pageCount'] = first.locationMetadata['pageCount'];
    if (first.locationMetadata['pageStartOffset'] != null) result['pageStartOffset'] = first.locationMetadata['pageStartOffset'];
    if (last.locationMetadata['pageEndOffset'] != null) result['pageEndOffset'] = last.locationMetadata['pageEndOffset'];

    if (first.lineStart != null) result['lineStart'] = first.lineStart;
    if (last.lineEnd != null) result['lineEnd'] = last.lineEnd;

    if (first.locationMetadata['paragraphId'] != null) result['paragraphId'] = first.locationMetadata['paragraphId'];
    if (first.locationMetadata['paragraphIndex'] != null) result['paragraphIndex'] = first.locationMetadata['paragraphIndex'];
    if (first.locationMetadata['tableIndex'] != null) result['tableIndex'] = first.locationMetadata['tableIndex'];
    if (first.locationMetadata['rowIndex'] != null) result['rowIndex'] = first.locationMetadata['rowIndex'];

    // PPTX slide & EPUB chapter anchors.
    if (first.locationMetadata['slideNumber'] != null) result['slideNumber'] = first.locationMetadata['slideNumber'];
    if (first.locationMetadata['slideIndex'] != null) result['slideIndex'] = first.locationMetadata['slideIndex'];
    if (first.locationMetadata['slideCount'] != null) result['slideCount'] = first.locationMetadata['slideCount'];
    if (first.locationMetadata['sectionType'] != null) result['sectionType'] = first.locationMetadata['sectionType'];
    if (first.locationMetadata['chapterIndex'] != null) result['chapterIndex'] = first.locationMetadata['chapterIndex'];
    if (first.locationMetadata['chapterNumber'] != null) result['chapterNumber'] = first.locationMetadata['chapterNumber'];
    if (first.locationMetadata['chapterTitle'] != null) result['chapterTitle'] = first.locationMetadata['chapterTitle'];
    if (first.locationMetadata['chapterCount'] != null) result['chapterCount'] = first.locationMetadata['chapterCount'];

    // Offline OCR metadata & merged bounding boxes.
    if (isOcr) {
      result['isOcr'] = true;
      if (first.locationMetadata['ocrEngine'] != null) result['ocrEngine'] = first.locationMetadata['ocrEngine'];
      if (first.locationMetadata['ocrLanguage'] != null) result['ocrLanguage'] = first.locationMetadata['ocrLanguage'];
      if (first.locationMetadata['imageWidth'] != null) result['imageWidth'] = first.locationMetadata['imageWidth'];
      if (first.locationMetadata['imageHeight'] != null) result['imageHeight'] = first.locationMetadata['imageHeight'];

      OcrBoundingBox? mergedBox;
      final mergedWords = <Object>[];
      for (final b in blocks) {
        final box = OcrBoundingBox.fromJson(b.source.locationMetadata['ocrBbox']);
        if (box != null) {
          mergedBox = mergedBox == null ? box : mergedBox.union(box);
        }
        final rawWords = b.source.locationMetadata['ocrWords'];
        if (rawWords is List) {
          for (final w in rawWords) {
            if (mergedWords.length >= 220) break;
            if (w != null) mergedWords.add(w);
          }
        }
      }
      if (mergedBox != null) {
        result['ocrBbox'] = mergedBox.toJson();
      }
      if (mergedWords.isNotEmpty) {
        result['ocrWords'] = mergedWords;
      }
    }

    // Record per-paragraph relative offsets inside multi-block chunks so search
    // anchor refinement can jump directly to the exact matched paragraph or table row.
    final paragraphMap = <Map<String, Object?>>[];
    var cursor = 0;
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      final pId = b.source.locationMetadata['paragraphId'];
      if (pId != null) {
        paragraphMap.add({
          'id': pId,
          'offset': cursor,
          if (b.source.locationMetadata['paragraphIndex'] != null) 'paragraphIndex': b.source.locationMetadata['paragraphIndex'],
          if (b.source.locationMetadata['tableIndex'] != null) 'tableIndex': b.source.locationMetadata['tableIndex'],
          if (b.source.locationMetadata['rowIndex'] != null) 'rowIndex': b.source.locationMetadata['rowIndex'],
          if (b.source.locationMetadata['sectionType'] != null) 'sectionType': b.source.locationMetadata['sectionType'],
          if (b.source.heading != null) 'heading': b.source.heading,
        });
      }
      cursor += b.normalized.text.length + 2; // matches `.join('\n\n')`
    }
    if (paragraphMap.length > 1) {
      result['paragraphs'] = paragraphMap;
    }

    for (final b in blocks) {
      final anchor = b.source.locationMetadata['sectionAnchor'];
      if (anchor != null) {
        result['sectionAnchor'] = anchor;
        break;
      }
    }
    for (final b in blocks) {
      final path = b.source.locationMetadata['headingPath'];
      if (path != null) {
        result['headingPath'] = path;
        break;
      }
    }
    return result;
  }

  static bool _isWhitespace(int code) => code == 0x20 || code == 0x0A || code == 0x09 || code == 0x0D;
}
