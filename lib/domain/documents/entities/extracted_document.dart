import 'dart:typed_data';

/// Structural category of an extracted block inside a document.
enum ExtractedBlockType { heading, paragraph, codeBlock, tableRow, listItem, quote }

/// A single structural block extracted from a source document with exact
/// character offsets into [ExtractedDocument.rawText].
class ExtractedBlock {
  final ExtractedBlockType type;
  final String text;

  /// Inclusive character start offset in [ExtractedDocument.rawText].
  final int startOffset;

  /// Exclusive character end offset in [ExtractedDocument.rawText].
  final int endOffset;

  /// Nearest enclosing heading or heading breadcrumb, if any.
  final String? heading;

  /// Heading level `1..6` when [type] is [ExtractedBlockType.heading].
  final int? headingLevel;

  /// 1-based starting line number in the raw document when line-oriented.
  final int? lineStart;

  /// 1-based ending line number in the raw document when line-oriented.
  final int? lineEnd;

  /// 1-based page number when available (`null` for plain text/MD/CSV).
  final int? pageNumber;

  /// Format-specific location metadata (section anchors, CSV row/headers, etc.).
  final Map<String, Object?> locationMetadata;

  const ExtractedBlock({
    required this.type,
    required this.text,
    required this.startOffset,
    required this.endOffset,
    this.heading,
    this.headingLevel,
    this.lineStart,
    this.lineEnd,
    this.pageNumber,
    this.locationMetadata = const {},
  });
}

/// An embedded raster image discovered inside a container document
/// (e.g. DOCX `word/media/*`, PPTX `ppt/media/*`, XLSX `xl/media/*`, EPUB images)
/// ready for optional offline OCR enrichment.
class EmbeddedImageAsset {
  final Uint8List bytes;
  final String sourceName;
  final String mimeType;
  final int width;
  final int height;
  final String? altText;
  final int? pageNumber;
  final String? heading;
  final Map<String, Object?> locationMetadata;

  const EmbeddedImageAsset({
    required this.bytes,
    required this.sourceName,
    required this.mimeType,
    this.width = 0,
    this.height = 0,
    this.altText,
    this.pageNumber,
    this.heading,
    this.locationMetadata = const {},
  });
}

/// Complete structured output produced by an [IDocumentParser].
class ExtractedDocument {
  /// Decoded full source text whose character indices match every block's
  /// [ExtractedBlock.startOffset] and [ExtractedBlock.endOffset].
  final String rawText;

  /// Canonical format identifier (e.g. `'txt'`, `'markdown'`, `'csv'`).
  final String format;

  /// Detected source character encoding (e.g. `'utf-8'`, `'utf-16le'`, `'windows-1252'`).
  final String encoding;

  /// Optional extracted document title (e.g. first Markdown H1 or frontmatter title).
  final String? title;

  /// Format-level metadata (line count, CSV headers/delimiter, row count, etc.).
  final Map<String, Object?> metadata;

  /// Ordered structural blocks preserving source locations.
  final List<ExtractedBlock> blocks;

  /// Optional embedded raster images extracted alongside text so the extraction
  /// worker can run offline OCR on pictures inside rich files.
  final List<EmbeddedImageAsset> embeddedImages;

  const ExtractedDocument({
    required this.rawText,
    required this.format,
    required this.encoding,
    this.title,
    this.metadata = const {},
    required this.blocks,
    this.embeddedImages = const [],
  });
}

/// Input payload passed to an [IDocumentParser].
class DocumentParseInput {
  /// Sentinel value (`0`) indicating no per-file byte size cap during indexing.
  static const int unlimitedMaxBytes = 0;

  /// Default plain-text/CSV/image in-memory viewer cap (250 MB) guarding against viewer OOM.
  static const int defaultMaxBytes = 250 * 1024 * 1024;

  /// Default rich office/PDF in-memory viewer cap (250 MB) guarding against viewer OOM.
  static const int defaultRichDocumentMaxBytes = 250 * 1024 * 1024;

  final Uint8List bytes;
  final String fileName;
  final String mimeType;
  final String? locator;

  /// Optional maximum byte limit. Values `<= 0` ([unlimitedMaxBytes]) disable
  /// the per-file size limit.
  final int maxBytes;

  /// Optional native filesystem path for streaming disk-backed parsers (e.g.
  /// PDFium on Windows/Linux and streaming text extraction) so large files do
  /// not need to be buffered completely in the Dart heap before parsing.
  final String? filePath;

  /// Optional verified byte length when [filePath] is used without in-memory [bytes].
  final int? fileSizeBytes;

  const DocumentParseInput({
    required this.bytes,
    required this.fileName,
    required this.mimeType,
    this.locator,
    this.maxBytes = unlimitedMaxBytes,
    this.filePath,
    this.fileSizeBytes,
  });
}
