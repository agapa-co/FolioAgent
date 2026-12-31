import 'dart:typed_data';

/// Entry in a document's table of contents / bookmark outline.
class DocumentOutlineEntry {
  final String title;

  /// 1-based target page number when known (PDF bookmarks).
  final int? pageNumber;

  /// Optional section/paragraph anchor (DOCX/Markdown/EPUB).
  final String? sectionAnchor;

  /// Heading depth (`1..6`) when hierarchical.
  final int level;

  final List<DocumentOutlineEntry> children;

  const DocumentOutlineEntry({required this.title, this.pageNumber, this.sectionAnchor, this.level = 1, this.children = const []});
}

/// Physical dimensions of a single rendered document page in points (1/72 inch).
class RenderedPageSize {
  final int pageNumber;
  final double width;
  final double height;

  const RenderedPageSize({required this.pageNumber, required this.width, required this.height});
}

/// Rendered BGRA8888 bitmap of a single page (reused by viewers and offline OCR).
class RenderedPageBitmap {
  final int pageNumber;
  final int width;
  final int height;
  final Uint8List bgraPixels;

  const RenderedPageBitmap({required this.pageNumber, required this.width, required this.height, required this.bgraPixels});
}

/// Normalized bounding box (`0.0..1.0`, origin top-left) on a rendered page.
class RenderedTextRect {
  final double left;
  final double top;
  final double right;
  final double bottom;

  const RenderedTextRect({required this.left, required this.top, required this.right, required this.bottom});
}

/// Search match with bounding coordinates inside a rendered page.
class RenderedTextMatch {
  final int pageNumber;
  final int startOffset;
  final int endOffset;
  final String matchedText;
  final List<RenderedTextRect> bounds;

  const RenderedTextMatch({
    required this.pageNumber,
    required this.startOffset,
    required this.endOffset,
    required this.matchedText,
    this.bounds = const [],
  });
}

/// Format-agnostic metadata returned by an [IDocumentRenderSession].
class RenderedDocumentMetadata {
  final int pageCount;
  final String? title;
  final String? author;
  final String? subject;
  final String? creator;
  final bool isEncrypted;
  final List<DocumentOutlineEntry> outline;

  const RenderedDocumentMetadata({
    required this.pageCount,
    this.title,
    this.author,
    this.subject,
    this.creator,
    this.isEncrypted = false,
    this.outline = const [],
  });
}

/// Selectable page text together with normalized `[0..1]` top-left bounding
/// rectangles of every native text fragment on the page.
class RenderedPageTextLayout {
  final String fullText;
  final List<RenderedTextRect> textRects;

  /// Optional hint indicating whether this page is known to contain embedded
  /// raster/visual image regions in addition to selectable text.
  ///
  /// When `null`, callers may inspect a rendered page thumbnail to detect
  /// non-text visual regions automatically.
  final bool? hasEmbeddedImagesHint;

  const RenderedPageTextLayout({required this.fullText, this.textRects = const [], this.hasEmbeddedImagesHint});
}

/// Open rendering & extraction handle to a native document (`IDocumentRenderer`).
///
/// Always call [dispose] when finished so native PDFium handles are freed cleanly.
abstract interface class IDocumentRenderSession {
  RenderedDocumentMetadata get metadata;

  Future<RenderedPageSize> getPageSize(int pageNumber);

  /// Renders [pageNumber] (1-based) to a BGRA8888 bitmap at [scale] (1.0 = 72 DPI).
  Future<RenderedPageBitmap> renderPage(int pageNumber, {double scale = 1.5});

  /// Extracts selectable text from [pageNumber] (1-based), or empty string if scanned.
  Future<String> extractPageText(int pageNumber);

  /// Extracts selectable text together with normalized fragment bounding boxes
  /// on [pageNumber] (1-based) so mixed text+image pages can mask native text
  /// and OCR embedded images without duplicating text.
  Future<RenderedPageTextLayout> extractPageTextLayout(int pageNumber);

  /// Searches selectable text across all pages, returning match bounding rectangles.
  Future<List<RenderedTextMatch>> searchText(String query, {bool caseSensitive = false});

  Future<void> dispose();
}

/// Platform abstraction #5: replaceable native document renderer.
///
/// Wraps PDFium (`pdfrx_engine`) strictly behind pure-Dart contracts so domain,
/// indexing, and viewer layers remain decoupled from any single third-party library.
abstract interface class IDocumentRenderer {
  String get engineName;

  bool supportsFormat({required String fileName, required String mimeType});

  /// Opens a PDF document from in-memory [bytes] (Android SAF streams, tests).
  Future<IDocumentRenderSession> openPdfBytes({required Uint8List bytes, required String sourceName, String? password});

  /// Opens a PDF document directly from a native filesystem [filePath] (Windows/Linux).
  Future<IDocumentRenderSession> openPdfFile({required String filePath, String? password});
}
