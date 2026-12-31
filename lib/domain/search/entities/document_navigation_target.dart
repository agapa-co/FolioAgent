import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/domain/search/entities/search_hit.dart';

/// Deep-link navigation payload instructing an internal document viewer to jump
/// directly to an exact matched location.
class DocumentNavigationTarget {
  final String documentId;
  final String? highlightQuery;
  final List<String> matchedTerms;
  final int? pageNumber;
  final String? paragraphId;
  final int? startOffset;
  final int? endOffset;
  final int? lineNumber;
  final int? rowIndex;
  final int? columnIndex;
  final String? heading;
  final int? sheetIndex;
  final String? sheetName;
  final int? slideNumber;
  final int? chapterIndex;
  final bool isOcr;
  final List<OcrBoundingBox> ocrHighlightBoxes;
  final int? audioStartMs;
  final int? audioEndMs;

  const DocumentNavigationTarget({
    required this.documentId,
    this.highlightQuery,
    this.matchedTerms = const [],
    this.pageNumber,
    this.paragraphId,
    this.startOffset,
    this.endOffset,
    this.lineNumber,
    this.rowIndex,
    this.columnIndex,
    this.heading,
    this.sheetIndex,
    this.sheetName,
    this.slideNumber,
    this.chapterIndex,
    this.isOcr = false,
    this.ocrHighlightBoxes = const [],
    this.audioStartMs,
    this.audioEndMs,
  });

  factory DocumentNavigationTarget.fromSearchHit(SearchHit hit, {String? rawQuery}) {
    return DocumentNavigationTarget.fromSourceAnchor(
      documentId: hit.documentId,
      anchor: hit.anchor,
      heading: hit.heading,
      highlightQuery: rawQuery,
      matchedTerms: hit.matchedTerms,
    );
  }

  /// Constructs an exact deep-link navigation target from any persisted
  /// [SourceAnchor] (used by search results and clickable AI citations).
  factory DocumentNavigationTarget.fromSourceAnchor({
    required String documentId,
    required SourceAnchor anchor,
    String? heading,
    String? highlightQuery,
    List<String> matchedTerms = const [],
  }) {
    final boxes = anchor.ocrHighlightBoxes.isNotEmpty
        ? anchor.ocrHighlightBoxes
        : (anchor.ocrBbox != null ? [anchor.ocrBbox!] : const <OcrBoundingBox>[]);
    return DocumentNavigationTarget(
      documentId: documentId,
      highlightQuery: highlightQuery,
      matchedTerms: matchedTerms,
      pageNumber: anchor.pageNumber,
      paragraphId: anchor.paragraphId,
      startOffset: anchor.startOffset,
      endOffset: anchor.endOffset,
      lineNumber: anchor.lineStart,
      rowIndex: anchor.rowStart,
      columnIndex: anchor.columnIndex,
      heading: heading ?? anchor.heading,
      sheetIndex: anchor.sheetIndex,
      sheetName: anchor.sheetName,
      slideNumber: anchor.slideNumber,
      chapterIndex: anchor.chapterIndex,
      isOcr: anchor.isOcr,
      ocrHighlightBoxes: boxes,
      audioStartMs: anchor.audioStartMs,
      audioEndMs: anchor.audioEndMs,
    );
  }
}
