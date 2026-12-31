import 'dart:convert';

import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/domain/search/entities/search_mode.dart';
import 'package:folio_agent/domain/search/entities/search_query.dart';

/// Converts a 0-based spreadsheet column index into Excel column letters (`0 -> A`, `26 -> AA`).
String spreadsheetColumnLabel(int columnIndex) {
  if (columnIndex < 0) return 'A';
  var n = columnIndex + 1;
  final chars = <int>[];
  while (n > 0) {
    final rem = (n - 1) % 26;
    chars.add(0x41 + rem);
    n = (n - 1) ~/ 26;
  }
  return String.fromCharCodes(chars.reversed);
}

/// Inclusive-start, exclusive-end highlight span inside a search excerpt or document line.
class HighlightSpan {
  final int start;
  final int end;

  const HighlightSpan({required this.start, required this.end});

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is HighlightSpan && runtimeType == other.runtimeType && start == other.start && end == other.end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'HighlightSpan($start..$end)';
}

/// Format-aware source location anchor preserved through indexing & chunking.
class SourceAnchor {
  final int? startOffset;
  final int? endOffset;
  final int? pageNumber;
  final int? lineStart;
  final int? lineEnd;
  final String? heading;
  final String? sectionAnchor;
  final String? paragraphId;
  final int? paragraphIndex;
  final int? tableIndex;
  final int? rowStart;
  final int? rowEnd;
  final int? columnIndex;

  /// 0-based spreadsheet sheet index for XLSX workbooks.
  final int? sheetIndex;

  /// Human-readable sheet name for XLSX workbooks.
  final String? sheetName;

  /// 1-based slide number for PPTX presentations.
  final int? slideNumber;

  /// Slide section type (`'title'`, `'body'`, `'table'`, `'notes'`) for PPTX.
  final String? slideSection;

  /// 0-based spine chapter index for EPUB books.
  final int? chapterIndex;

  /// Human-readable chapter title for EPUB books.
  final String? chapterTitle;

  /// Whether this anchor originates from offline OCR.
  final bool isOcr;

  /// Normalized chunk-level OCR bounding box (`0.0..1.0`).
  final OcrBoundingBox? ocrBbox;

  /// Pinpoint normalized OCR highlight boxes for matched terms.
  final List<OcrBoundingBox> ocrHighlightBoxes;

  /// Source image or rendered scanned-PDF page pixel width.
  final int? imageWidth;

  /// Source image or rendered scanned-PDF page pixel height.
  final int? imageHeight;

  /// Audio segment start/end timestamps in milliseconds.
  final int? audioStartMs;
  final int? audioEndMs;

  const SourceAnchor({
    this.startOffset,
    this.endOffset,
    this.pageNumber,
    this.lineStart,
    this.lineEnd,
    this.heading,
    this.sectionAnchor,
    this.paragraphId,
    this.paragraphIndex,
    this.tableIndex,
    this.rowStart,
    this.rowEnd,
    this.columnIndex,
    this.sheetIndex,
    this.sheetName,
    this.slideNumber,
    this.slideSection,
    this.chapterIndex,
    this.chapterTitle,
    this.isOcr = false,
    this.ocrBbox,
    this.ocrHighlightBoxes = const [],
    this.imageWidth,
    this.imageHeight,
    this.audioStartMs,
    this.audioEndMs,
  });

  /// Parses structured anchor metadata from a persisted `DocumentChunk` row.
  factory SourceAnchor.fromChunkMetadata({
    int? startOffset,
    int? endOffset,
    int? pageNumber,
    String? heading,
    String? locationMetadataJson,
  }) {
    Map<String, dynamic> meta = const {};
    if (locationMetadataJson != null && locationMetadataJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(locationMetadataJson);
        if (decoded is Map<String, dynamic>) {
          meta = decoded;
        }
      } catch (_) {
        // Ignore malformed legacy metadata gracefully.
      }
    }

    final ocrBbox = OcrBoundingBox.fromJson(meta['ocrBbox']);
    final isOcr = meta['isOcr'] == true || meta['kind'] == 'image' || meta['kind'] == 'pdf_ocr' || ocrBbox != null;

    return SourceAnchor(
      startOffset: startOffset,
      endOffset: endOffset,
      pageNumber: pageNumber ?? (meta['pageNumber'] as num?)?.toInt(),
      lineStart: (meta['lineStart'] as num?)?.toInt(),
      lineEnd: (meta['lineEnd'] as num?)?.toInt(),
      heading: heading ?? meta['heading'] as String?,
      sectionAnchor: meta['sectionAnchor'] as String?,
      paragraphId: meta['paragraphId'] as String?,
      paragraphIndex: (meta['paragraphIndex'] as num?)?.toInt(),
      tableIndex: (meta['tableIndex'] as num?)?.toInt(),
      rowStart: (meta['rowStart'] as num?)?.toInt() ?? (meta['rowIndex'] as num?)?.toInt(),
      rowEnd: (meta['rowEnd'] as num?)?.toInt(),
      columnIndex: (meta['columnIndex'] as num?)?.toInt(),
      sheetIndex: (meta['sheetIndex'] as num?)?.toInt(),
      sheetName: meta['sheetName'] as String?,
      slideNumber: (meta['slideNumber'] as num?)?.toInt(),
      slideSection: meta['sectionType'] as String?,
      chapterIndex: (meta['chapterIndex'] as num?)?.toInt(),
      chapterTitle: meta['chapterTitle'] as String?,
      isOcr: isOcr,
      ocrBbox: ocrBbox,
      ocrHighlightBoxes: ocrBbox != null ? [ocrBbox] : const [],
      imageWidth: (meta['imageWidth'] as num?)?.toInt(),
      imageHeight: (meta['imageHeight'] as num?)?.toInt(),
      audioStartMs: (meta['audioStartMs'] as num?)?.toInt(),
      audioEndMs: (meta['audioEndMs'] as num?)?.toInt(),
    );
  }

  /// Concise human-readable anchor label shown in search result cards.
  String get displayLabel {
    if (audioStartMs != null) {
      final totalSec = (audioStartMs! < 0 ? 0 : audioStartMs!) ~/ 1000;
      final mm = (totalSec ~/ 60).toString().padLeft(2, '0');
      final ss = (totalSec % 60).toString().padLeft(2, '0');
      return '[$mm:$ss]';
    }
    if (slideNumber != null) {
      return slideSection == 'notes' ? 'Slide $slideNumber · Notes' : 'Slide $slideNumber';
    }
    if (chapterIndex != null) {
      if (paragraphIndex != null) {
        return 'Ch. ${chapterIndex! + 1} · ¶ ${paragraphIndex! + 1}';
      }
      return 'Chapter ${chapterIndex! + 1}';
    }
    if (sheetName != null && rowStart != null) {
      final rowLabel = (rowEnd != null && rowEnd! > rowStart!) ? 'Rows ${rowStart! + 1}–${rowEnd! + 1}' : 'Row ${rowStart! + 1}';
      if (columnIndex != null) {
        return '$sheetName · $rowLabel · Col ${spreadsheetColumnLabel(columnIndex!)}';
      }
      return '$sheetName · $rowLabel';
    }
    if (pageNumber != null) {
      return isOcr ? 'Page $pageNumber · OCR' : 'Page $pageNumber';
    }
    if (isOcr) {
      return 'OCR text';
    }
    if (tableIndex != null && rowStart != null) {
      return 'Table ${tableIndex! + 1} · Row ${rowStart! + 1}';
    }
    if (paragraphIndex != null) {
      return '¶ ${paragraphIndex! + 1}';
    }
    if (paragraphId != null && paragraphId!.isNotEmpty) {
      return 'Section';
    }
    if (rowStart != null) {
      final rowLabel = (rowEnd != null && rowEnd! > rowStart!) ? 'Rows ${rowStart! + 1}–${rowEnd! + 1}' : 'Row ${rowStart! + 1}';
      if (columnIndex != null) {
        return '$rowLabel · Col ${columnIndex! + 1}';
      }
      return rowLabel;
    }
    if (lineStart != null) {
      return (lineEnd != null && lineEnd! > lineStart!) ? 'Lines $lineStart–$lineEnd' : 'Line $lineStart';
    }
    if (startOffset != null) {
      return 'Offset $startOffset';
    }
    return 'Filename match';
  }
}

/// Single ranked search hit linking directly to an original document and exact source anchor.
class SearchHit {
  final String? chunkId;
  final String documentId;
  final String folderId;
  final String folderName;
  final DocumentLocator locator;
  final String fileName;
  final String relativePath;
  final String mimeType;
  final int fileSize;
  final DateTime lastModified;
  final String? heading;
  final String excerpt;
  final List<HighlightSpan> highlightSpans;
  final List<String> matchedTerms;
  final SourceAnchor anchor;

  /// Internal ranking score (higher is more relevant). Never displayed as a "% confidence" meter.
  final double score;
  final bool matchedFilename;

  /// Which search signal(s) surfaced this hit.
  final SearchMatchOrigin matchOrigin;

  /// Whether a local cross-encoder reranker re-scored this hit.
  final bool reranked;

  const SearchHit({
    this.chunkId,
    required this.documentId,
    required this.folderId,
    required this.folderName,
    required this.locator,
    required this.fileName,
    required this.relativePath,
    required this.mimeType,
    required this.fileSize,
    required this.lastModified,
    this.heading,
    required this.excerpt,
    this.highlightSpans = const [],
    this.matchedTerms = const [],
    required this.anchor,
    required this.score,
    this.matchedFilename = false,
    this.matchOrigin = SearchMatchOrigin.keyword,
    this.reranked = false,
  });

  SearchHit copyWith({
    double? score,
    bool? matchedFilename,
    SearchMatchOrigin? matchOrigin,
    bool? reranked,
    String? excerpt,
    List<HighlightSpan>? highlightSpans,
    List<String>? matchedTerms,
  }) {
    return SearchHit(
      chunkId: chunkId,
      documentId: documentId,
      folderId: folderId,
      folderName: folderName,
      locator: locator,
      fileName: fileName,
      relativePath: relativePath,
      mimeType: mimeType,
      fileSize: fileSize,
      lastModified: lastModified,
      heading: heading,
      excerpt: excerpt ?? this.excerpt,
      highlightSpans: highlightSpans ?? this.highlightSpans,
      matchedTerms: matchedTerms ?? this.matchedTerms,
      anchor: anchor,
      score: score ?? this.score,
      matchedFilename: matchedFilename ?? this.matchedFilename,
      matchOrigin: matchOrigin ?? this.matchOrigin,
      reranked: reranked ?? this.reranked,
    );
  }
}

/// Multiple ranked passages grouped under a single document card.
///
/// Prevents flooding the Search UI with duplicate cards for the same document
/// while allowing direct navigation to any matching passage's exact anchor.
class SearchDocumentGroup {
  final String documentId;
  final String folderId;
  final String folderName;
  final DocumentLocator locator;
  final String fileName;
  final String relativePath;
  final String mimeType;
  final int fileSize;
  final DateTime lastModified;
  final bool matchedFilename;
  final double topScore;

  /// Non-empty ranked list of passages from this document (`passages.first` is the top match).
  final List<SearchHit> passages;

  const SearchDocumentGroup({
    required this.documentId,
    required this.folderId,
    required this.folderName,
    required this.locator,
    required this.fileName,
    required this.relativePath,
    required this.mimeType,
    required this.fileSize,
    required this.lastModified,
    required this.matchedFilename,
    required this.topScore,
    required this.passages,
  });

  SearchHit get primaryHit => passages.first;

  List<SearchHit> get additionalPassages => passages.length > 1 ? passages.sublist(1) : const [];

  bool get hasMultiplePassages => passages.length > 1;

  /// Groups a flat ordered list of [SearchHit]s by `documentId`, preserving
  /// document encounter order and ordering passages within each document by score.
  static List<SearchDocumentGroup> groupHits(List<SearchHit> hits) {
    if (hits.isEmpty) return <SearchDocumentGroup>[];
    final buckets = <String, List<SearchHit>>{};
    final order = <String>[];
    for (final hit in hits) {
      final list = buckets[hit.documentId];
      if (list == null) {
        order.add(hit.documentId);
        buckets[hit.documentId] = [hit];
      } else {
        list.add(hit);
      }
    }

    return [
      for (final docId in order)
        () {
          final passages = buckets[docId]!..sort((a, b) => b.score.compareTo(a.score));
          final first = passages.first;
          return SearchDocumentGroup(
            documentId: first.documentId,
            folderId: first.folderId,
            folderName: first.folderName,
            locator: first.locator,
            fileName: first.fileName,
            relativePath: first.relativePath,
            mimeType: first.mimeType,
            fileSize: first.fileSize,
            lastModified: first.lastModified,
            matchedFilename: passages.any((p) => p.matchedFilename),
            topScore: first.score,
            passages: List.unmodifiable(passages),
          );
        }(),
    ];
  }
}

/// Complete output of a keyword, semantic, or hybrid search execution.
class SearchResultSet {
  final SearchQuery query;
  final List<SearchHit> hits;
  final List<SearchDocumentGroup> groups;
  final int totalMatches;
  final Duration elapsed;

  /// Actual mode executed (may differ from [query.mode] when falling back gracefully to keyword search).
  final SearchMode executedMode;

  /// Non-null informational notice when the engine fell back (e.g. no embedding model installed yet).
  final String? fallbackNotice;

  /// Whether a local cross-encoder reranker re-scored the returned passages.
  final bool rerankerApplied;

  SearchResultSet({
    required this.query,
    required this.hits,
    List<SearchDocumentGroup>? groups,
    required this.totalMatches,
    required this.elapsed,
    SearchMode? executedMode,
    this.fallbackNotice,
    this.rerankerApplied = false,
  }) : groups = groups ?? SearchDocumentGroup.groupHits(hits),
       executedMode = executedMode ?? query.mode;
}
