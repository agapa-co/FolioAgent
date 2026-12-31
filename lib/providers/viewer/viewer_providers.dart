import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/search/entities/search_hit.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';

/// Persisted OCR text block with normalized bounding boxes for visual overlays
/// in [ImageViewerScreen] and scanned-PDF mode in [PdfViewerScreen].
class OcrOverlayBlock {
  final String text;
  final int? pageNumber;
  final OcrBoundingBox? boundingBox;
  final List<OcrWordBox> words;
  final String? engineName;
  final String? languageCode;
  final int? imageWidth;
  final int? imageHeight;

  const OcrOverlayBlock({
    required this.text,
    this.pageNumber,
    this.boundingBox,
    this.words = const [],
    this.engineName,
    this.languageCode,
    this.imageWidth,
    this.imageHeight,
  });
}

/// Parses persisted OCR blocks from a document's [DocumentChunk] rows.
List<OcrOverlayBlock> parseOcrOverlayBlocksFromChunks(List<DocumentChunk> chunks) {
  final blocks = <OcrOverlayBlock>[];
  for (final chunk in chunks) {
    final rawMeta = chunk.locationMetadata;
    if (rawMeta == null || rawMeta.isEmpty) continue;
    Map<String, dynamic>? meta;
    try {
      final decoded = jsonDecode(rawMeta);
      if (decoded is Map<String, dynamic>) meta = decoded;
    } catch (_) {
      continue;
    }
    if (meta == null) continue;
    final isOcr = meta['isOcr'] == true || meta['kind'] == 'image' || meta['kind'] == 'pdf_ocr';
    if (!isOcr) continue;

    final bbox = OcrBoundingBox.fromJson(meta['ocrBbox']);
    final words = <OcrWordBox>[];
    final rawWords = meta['ocrWords'];
    if (rawWords is List) {
      for (final item in rawWords) {
        final w = OcrWordBox.fromJson(item);
        if (w != null) words.add(w);
      }
    }

    blocks.add(
      OcrOverlayBlock(
        text: chunk.extractedText,
        pageNumber: chunk.pageNumber ?? (meta['pageNumber'] as num?)?.toInt(),
        boundingBox: bbox,
        words: words,
        engineName: meta['ocrEngine'] as String?,
        languageCode: meta['ocrLanguage'] as String?,
        imageWidth: (meta['imageWidth'] as num?)?.toInt(),
        imageHeight: (meta['imageHeight'] as num?)?.toInt(),
      ),
    );
  }
  return blocks;
}

/// Groups persisted OCR blocks by 1-based page number for scanned-PDF overlays.
Map<int, List<OcrOverlayBlock>> parseOcrOverlayBlocksByPage(List<DocumentChunk> chunks) {
  final byPage = <int, List<OcrOverlayBlock>>{};
  for (final block in parseOcrOverlayBlocksFromChunks(chunks)) {
    final page = block.pageNumber;
    if (page == null || page < 1) continue;
    (byPage[page] ??= []).add(block);
  }
  return byPage;
}

/// Finds pinpoint normalized [OcrBoundingBox] regions in [blocks] matching any
/// term in [needles], falling back to the containing block box when needed.
List<OcrBoundingBox> findMatchingOcrBoxes(List<OcrOverlayBlock> blocks, List<String> needles) {
  if (blocks.isEmpty || needles.isEmpty) return const [];
  final tokens = <String>[];
  for (final raw in needles) {
    for (final token in raw.toLowerCase().split(RegExp(r'\s+'))) {
      final cleaned = token.replaceAll(RegExp(r'''^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$''', unicode: true), '');
      if (cleaned.isNotEmpty && !tokens.contains(cleaned)) {
        tokens.add(cleaned);
      }
    }
  }
  if (tokens.isEmpty) return const [];

  final matches = <OcrBoundingBox>[];
  for (final block in blocks) {
    var matchedWordInBlock = false;
    for (final word in block.words) {
      final norm = word.text.toLowerCase().replaceAll(RegExp(r'''^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$''', unicode: true), '');
      if (norm.isNotEmpty && tokens.any((t) => norm == t || norm.contains(t))) {
        matches.add(word.boundingBox);
        matchedWordInBlock = true;
      }
    }
    if (!matchedWordInBlock && block.boundingBox != null) {
      final lowerText = block.text.toLowerCase();
      if (tokens.any(lowerText.contains)) {
        matches.add(block.boundingBox!);
      }
    }
  }
  return matches;
}

/// Sealed viewer load result guaranteeing that original documents are ALWAYS
/// read from their live OS source and never silently replaced by
/// cached database chunks.
sealed class ViewerLoadState {
  const ViewerLoadState();
}

/// Original plain-text or Markdown document loaded directly from source storage.
final class ViewerLoadedText extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;
  final String rawText;
  final String encoding;
  final bool isMarkdown;
  final DocumentReadingState? readingState;

  const ViewerLoadedText({
    required this.document,
    required this.folderName,
    required this.rawText,
    required this.encoding,
    required this.isMarkdown,
    this.readingState,
  });
}

/// Original source-code or structured-config file loaded directly from source storage.
final class ViewerLoadedCode extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;
  final String rawText;
  final String encoding;
  final SourceCodeLanguage language;
  final DocumentReadingState? readingState;

  const ViewerLoadedCode({
    required this.document,
    required this.folderName,
    required this.rawText,
    required this.encoding,
    required this.language,
    this.readingState,
  });
}

/// Original CSV/TSV document loaded directly from source storage and parsed into a table.
final class ViewerLoadedCsv extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;
  final String rawText;
  final String encoding;
  final CsvTableData table;
  final DocumentReadingState? readingState;

  const ViewerLoadedCsv({
    required this.document,
    required this.folderName,
    required this.rawText,
    required this.encoding,
    required this.table,
    this.readingState,
  });
}

/// Original PDF document verified on disk/SAF and ready for PDFium rendering.
final class ViewerLoadedPdf extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;

  /// Native filesystem path on Windows/Linux (streamed directly by PDFium without full heap copy).
  final String? filePath;

  /// Streamed original PDF bytes for Android SAF `content://` URIs or in-memory test adapters.
  final Uint8List? pdfBytes;

  /// Persisted OCR text & bounding-box overlays keyed by 1-based page number for scanned pages.
  final Map<int, List<OcrOverlayBlock>> ocrBlocksByPage;

  final DocumentReadingState? readingState;

  const ViewerLoadedPdf({
    required this.document,
    required this.folderName,
    this.filePath,
    this.pdfBytes,
    this.ocrBlocksByPage = const {},
    this.readingState,
  }) : assert(filePath != null || pdfBytes != null);
}

/// Original DOCX document loaded directly from source storage and parsed into structured blocks.
final class ViewerLoadedDocx extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;
  final DocxDocumentModel model;
  final DocumentReadingState? readingState;

  const ViewerLoadedDocx({required this.document, required this.folderName, required this.model, this.readingState});
}

/// Original multi-sheet XLSX workbook loaded directly from source storage.
final class ViewerLoadedXlsx extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;
  final SpreadsheetWorkbook workbook;
  final DocumentReadingState? readingState;

  const ViewerLoadedXlsx({required this.document, required this.folderName, required this.workbook, this.readingState});
}

/// Original PPTX presentation loaded directly from source storage.
final class ViewerLoadedPptx extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;
  final PptxPresentationModel model;
  final DocumentReadingState? readingState;

  const ViewerLoadedPptx({required this.document, required this.folderName, required this.model, this.readingState});
}

/// Original EPUB book loaded directly from source storage.
final class ViewerLoadedEpub extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;
  final EpubBookModel book;
  final DocumentReadingState? readingState;

  const ViewerLoadedEpub({required this.document, required this.folderName, required this.book, this.readingState});
}

/// Offline sanitized web page or email archive loaded directly from source storage.
final class ViewerLoadedWebEmail extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;
  final WebEmailDocumentModel model;
  final DocumentReadingState? readingState;

  const ViewerLoadedWebEmail({required this.document, required this.folderName, required this.model, this.readingState});
}

/// Audio / voice memo loaded with waveform peaks and indexed timestamped transcript segments.
final class ViewerLoadedAudio extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;
  final int durationMs;
  final List<double> waveformPeaks;
  final List<AudioTranscriptSegment> segments;
  final DocumentReadingState? readingState;

  const ViewerLoadedAudio({
    required this.document,
    required this.folderName,
    required this.durationMs,
    required this.waveformPeaks,
    required this.segments,
    this.readingState,
  });
}

/// Original image loaded directly from source storage paired with persisted OCR overlays.
final class ViewerLoadedImage extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;
  final Uint8List imageBytes;
  final String imageFormat;
  final int imageWidth;
  final int imageHeight;
  final List<OcrOverlayBlock> ocrBlocks;
  final DocumentReadingState? readingState;

  const ViewerLoadedImage({
    required this.document,
    required this.folderName,
    required this.imageBytes,
    required this.imageFormat,
    required this.imageWidth,
    required this.imageHeight,
    this.ocrBlocks = const [],
    this.readingState,
  });
}

/// Original file cannot be opened (moved, deleted, permission revoked, or I/O error).
final class ViewerSourceUnavailable extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;
  final FileAvailabilityStatus status;
  final String message;

  /// Optional moved/renamed candidate discovered by SHA-256 content-hash matching.
  final MovedFileHint? movedHint;

  const ViewerSourceUnavailable({
    required this.document,
    required this.folderName,
    required this.status,
    required this.message,
    this.movedHint,
  });
}

/// Document exists on disk/SAF, but its format has no internal viewer yet;
/// user can open it via OS external app.
final class ViewerUnsupportedFormat extends ViewerLoadState {
  final IndexedDocument document;
  final String folderName;
  final String message;

  const ViewerUnsupportedFormat({required this.document, required this.folderName, required this.message});
}

/// Document record was deleted from the local index.
final class ViewerDocumentNotFound extends ViewerLoadState {
  final String documentId;

  const ViewerDocumentNotFound(this.documentId);
}

/// Decoupled controller interface allowing [PdfViewerScreen] controls (page jump,
/// zoom, in-document find) to operate identically over production `pdfrx` PDFium
/// rendering and deterministic widget-test doubles.
abstract interface class PdfViewerSurfaceHandle {
  Future<void> goToPage(int pageNumber);

  Future<void> zoomIn();

  Future<void> zoomOut();

  Future<void> fitWidth();

  void startSearch(String query, {int? preferredPageNumber});

  void clearSearch();

  Future<void> goToNextMatch();

  Future<void> goToPrevMatch();
}

/// Configuration passed into an injectable [PdfViewerSurfaceBuilder].
class PdfViewerSurfaceConfig {
  final IndexedDocument document;
  final String? filePath;
  final Uint8List? pdfBytes;
  final int initialPageNumber;
  final double? initialZoom;
  final String? initialSearchQuery;
  final String? password;

  /// Normalized OCR highlight boxes (`0.0..1.0`) keyed by 1-based page number
  /// for scanned PDF pages.
  final Map<int, List<OcrBoundingBox>> ocrHighlightBoxesByPage;

  final ValueChanged<PdfViewerSurfaceHandle> onHandleReady;
  final void Function({required int pageCount, required List<DocumentOutlineEntry> outline}) onDocumentReady;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<double> onZoomChanged;
  final void Function({required int totalMatches, required int? activeMatchIndex, required bool isSearching}) onSearchUpdated;
  final VoidCallback onPasswordRequired;
  final ValueChanged<String> onRenderError;

  const PdfViewerSurfaceConfig({
    required this.document,
    this.filePath,
    this.pdfBytes,
    required this.initialPageNumber,
    this.initialZoom,
    this.initialSearchQuery,
    this.password,
    this.ocrHighlightBoxesByPage = const {},
    required this.onHandleReady,
    required this.onDocumentReady,
    required this.onPageChanged,
    required this.onZoomChanged,
    required this.onSearchUpdated,
    required this.onPasswordRequired,
    required this.onRenderError,
  });
}

typedef PdfViewerSurfaceBuilder = Widget Function(BuildContext context, PdfViewerSurfaceConfig config);

/// Optional test override for the live PDF rendering surface (`PdfViewerScreen`).
///
/// Defaults to `null`, instructing [PdfViewerScreen] to render with the real
/// PDFium-backed `pdfrx` widget.
final pdfViewerSurfaceBuilderProvider = Provider<PdfViewerSurfaceBuilder?>((ref) => null);

/// Loads an original document from [IFileSystemAdapter] for internal viewing.
final documentViewerDataProvider = FutureProvider.autoDispose.family<ViewerLoadState, String>((ref, documentId) async {
  final docRepo = ref.watch(documentRepositoryProvider);
  final folderRepo = ref.watch(folderRepositoryProvider);
  final readingStateRepo = ref.watch(readingStateRepositoryProvider);
  final fileSystem = ref.watch(fileSystemAdapterProvider);
  final discoveryService = ref.watch(folderDiscoveryServiceProvider);
  final registry = ref.watch(parserRegistryProvider);

  final document = await docRepo.getDocumentById(documentId);
  if (document == null) {
    return ViewerDocumentNotFound(documentId);
  }

  final folder = await folderRepo.getFolderById(document.folderId);
  final folderName = folder?.displayName ?? 'Folder';

  final availability = await fileSystem.checkFileAvailability(document.locator);
  if (availability != FileAvailabilityStatus.accessible) {
    final movedHint = availability == FileAvailabilityStatus.missing ? await discoveryService.findMovedFileHint(document) : null;
    final message = switch (availability) {
      FileAvailabilityStatus.missing =>
        'The original file could not be found at its stored location. It may have been moved, renamed, or deleted outside FolioAgent.',
      FileAvailabilityStatus.permissionRevoked =>
        'Read permission for this file or its parent folder was revoked by the operating system. Re-grant folder access to open the original file.',
      _ => 'FolioAgent could not read the original file due to a storage access error.',
    };
    return ViewerSourceUnavailable(
      document: document,
      folderName: folderName,
      status: availability,
      message: message,
      movedHint: movedHint,
    );
  }

  final readingState = await readingStateRepo.getReadingState(document.id);
  final parser = registry.resolve(fileName: document.fileName, mimeType: document.mimeType);
  final isImageDoc = parser?.id == 'image' || _isImageExtensionOrMime(document.fileExtension, document.mimeType);

  if (parser == null && !isImageDoc) {
    final ext = document.fileExtension.isEmpty ? document.mimeType : '.${document.fileExtension}';
    return ViewerUnsupportedFormat(
      document: document,
      folderName: folderName,
      message: 'Internal viewing for $ext files is not available yet. You can open the original file in an installed system app.',
    );
  }

  // Image internal viewer with persisted offline OCR overlays.
  if (isImageDoc) {
    final Uint8List? bytes;
    try {
      bytes = await _readBoundedBytes(fileSystem: fileSystem, locator: document.locator, maxBytes: DocumentParseInput.defaultMaxBytes);
    } on StorageAccessException catch (e) {
      return ViewerSourceUnavailable(document: document, folderName: folderName, status: FileAvailabilityStatus.error, message: e.message);
    }

    if (bytes == null) {
      final limitMb = (DocumentParseInput.defaultMaxBytes / (1024 * 1024)).round();
      return ViewerUnsupportedFormat(
        document: document,
        folderName: folderName,
        message: 'This image is larger than $limitMb MB. Open it in an external image viewer for best performance.',
      );
    }

    final header = ImageCodecUtils.inspectHeader(bytes);
    if (header == null) {
      return ViewerUnsupportedFormat(
        document: document,
        folderName: folderName,
        message: 'This image format could not be verified. Open it in an external application.',
      );
    }

    final chunks = await docRepo.getDocumentChunks(document.id);
    final ocrBlocks = parseOcrOverlayBlocksFromChunks(chunks);
    final resolvedW = header.width > 0 ? header.width : (ocrBlocks.firstOrNull?.imageWidth ?? 0);
    final resolvedH = header.height > 0 ? header.height : (ocrBlocks.firstOrNull?.imageHeight ?? 0);

    return ViewerLoadedImage(
      document: document,
      folderName: folderName,
      imageBytes: bytes,
      imageFormat: header.format,
      imageWidth: resolvedW,
      imageHeight: resolvedH,
      ocrBlocks: ocrBlocks,
      readingState: readingState,
    );
  }

  final resolvedParser = parser!;

  // PDF fast-path on desktop native paths: stream directly from disk via PDFium.
  if (resolvedParser.id == 'pdf') {
    final chunks = await docRepo.getDocumentChunks(document.id);
    final ocrBlocksByPage = parseOcrOverlayBlocksByPage(chunks);

    final isDirectNativePath = fileSystem is DesktopFileSystemAdapter && document.locator.kind == DocumentLocatorKind.nativePath;
    if (isDirectNativePath) {
      return ViewerLoadedPdf(
        document: document,
        folderName: folderName,
        filePath: document.locator.rawValue,
        ocrBlocksByPage: ocrBlocksByPage,
        readingState: readingState,
      );
    }

    final bytes = await _readBoundedBytes(
      fileSystem: fileSystem,
      locator: document.locator,
      maxBytes: DocumentParseInput.defaultRichDocumentMaxBytes,
    );
    if (bytes == null) {
      final limitMb = (DocumentParseInput.defaultRichDocumentMaxBytes / (1024 * 1024)).round();
      return ViewerUnsupportedFormat(
        document: document,
        folderName: folderName,
        message: 'This PDF is larger than $limitMb MB over SAF streaming. Open it in an external application for best performance.',
      );
    }
    return ViewerLoadedPdf(
      document: document,
      folderName: folderName,
      pdfBytes: bytes,
      ocrBlocksByPage: ocrBlocksByPage,
      readingState: readingState,
    );
  }

  // Audio / Voice Memo Transcript Viewer.
  if (resolvedParser.id == 'audio') {
    final Uint8List? bytes;
    try {
      bytes = await _readBoundedBytes(fileSystem: fileSystem, locator: document.locator, maxBytes: 200 * 1024 * 1024);
    } on StorageAccessException catch (e) {
      return ViewerSourceUnavailable(document: document, folderName: folderName, status: FileAvailabilityStatus.error, message: e.message);
    }
    final wavInfo = bytes != null ? AudioDocumentParser.inspectWavHeader(bytes) : null;
    final peaks =
        wavInfo?.waveformPeaks ?? (bytes != null ? AudioDocumentParser.estimateByteEnvelopePeaks(bytes, bins: 64) : const <double>[]);
    final chunks = await docRepo.getDocumentChunks(document.id);
    final segments = <AudioTranscriptSegment>[];
    var maxEnd = wavInfo?.durationMs ?? 0;
    for (final c in chunks) {
      final anchor = SourceAnchor.fromChunkMetadata(
        startOffset: c.startOffset,
        endOffset: c.endOffset,
        heading: c.heading,
        locationMetadataJson: c.locationMetadata,
      );
      final sMs = anchor.audioStartMs ?? 0;
      final eMs = anchor.audioEndMs ?? (sMs + 5000);
      if (eMs > maxEnd) maxEnd = eMs;
      if (c.extractedText.trim().isNotEmpty) {
        segments.add(AudioTranscriptSegment(startMs: sMs, endMs: eMs, text: c.extractedText.trim()));
      }
    }
    return ViewerLoadedAudio(
      document: document,
      folderName: folderName,
      durationMs: maxEnd,
      waveformPeaks: peaks,
      segments: segments,
      readingState: readingState,
    );
  }

  // DOCX / XLSX / PPTX / EPUB / ODT / ODS / ODP / RTF / HTML / Email rich document viewers.
  if (resolvedParser.id == 'docx' ||
      resolvedParser.id == 'xlsx' ||
      resolvedParser.id == 'pptx' ||
      resolvedParser.id == 'epub' ||
      resolvedParser.id == 'odt' ||
      resolvedParser.id == 'ods' ||
      resolvedParser.id == 'odp' ||
      resolvedParser.id == 'rtf' ||
      resolvedParser.id == 'html' ||
      resolvedParser.id == 'email') {
    final Uint8List? bytes;
    try {
      bytes = await _readBoundedBytes(
        fileSystem: fileSystem,
        locator: document.locator,
        maxBytes: DocumentParseInput.defaultRichDocumentMaxBytes,
      );
    } on StorageAccessException catch (e) {
      return ViewerSourceUnavailable(document: document, folderName: folderName, status: FileAvailabilityStatus.error, message: e.message);
    }

    if (bytes == null) {
      final limitMb = (DocumentParseInput.defaultRichDocumentMaxBytes / (1024 * 1024)).round();
      return ViewerUnsupportedFormat(
        document: document,
        folderName: folderName,
        message: 'This file is larger than $limitMb MB. Open it in an external application for best performance.',
      );
    }

    try {
      switch (resolvedParser.id) {
        case 'docx':
          final model = DocxDocumentParser.parseDocumentModel(
            bytes,
            maxBytes: DocumentParseInput.defaultRichDocumentMaxBytes,
            locator: document.locator.rawValue,
          );
          return ViewerLoadedDocx(document: document, folderName: folderName, model: model, readingState: readingState);
        case 'xlsx':
          final workbook = XlsxDocumentParser.parseWorkbook(
            bytes,
            maxBytes: DocumentParseInput.defaultRichDocumentMaxBytes,
            locator: document.locator.rawValue,
          );
          return ViewerLoadedXlsx(document: document, folderName: folderName, workbook: workbook, readingState: readingState);
        case 'pptx':
          final model = PptxDocumentParser.parsePresentation(
            bytes,
            maxBytes: DocumentParseInput.defaultRichDocumentMaxBytes,
            locator: document.locator.rawValue,
          );
          return ViewerLoadedPptx(document: document, folderName: folderName, model: model, readingState: readingState);
        case 'epub':
          final book = EpubDocumentParser.parseBook(
            bytes,
            maxBytes: DocumentParseInput.defaultRichDocumentMaxBytes,
            locator: document.locator.rawValue,
          );
          return ViewerLoadedEpub(document: document, folderName: folderName, book: book, readingState: readingState);
        case 'odt':
          final model = OdtDocumentParser.parseModel(
            bytes,
            maxBytes: DocumentParseInput.defaultRichDocumentMaxBytes,
            locator: document.locator.rawValue,
          );
          return ViewerLoadedDocx(document: document, folderName: folderName, model: model, readingState: readingState);
        case 'rtf':
          final model = RtfDocumentParser.parseModel(
            bytes,
            maxBytes: DocumentParseInput.defaultRichDocumentMaxBytes,
            locator: document.locator.rawValue,
          );
          return ViewerLoadedDocx(document: document, folderName: folderName, model: model, readingState: readingState);
        case 'ods':
          final workbook = OdsDocumentParser.parseWorkbook(
            bytes,
            maxBytes: DocumentParseInput.defaultRichDocumentMaxBytes,
            locator: document.locator.rawValue,
          );
          return ViewerLoadedXlsx(document: document, folderName: folderName, workbook: workbook, readingState: readingState);
        case 'odp':
          final model = OdpDocumentParser.parsePresentation(
            bytes,
            maxBytes: DocumentParseInput.defaultRichDocumentMaxBytes,
            locator: document.locator.rawValue,
          );
          return ViewerLoadedPptx(document: document, folderName: folderName, model: model, readingState: readingState);
        case 'html':
          final model = WebPageDocumentParser.parseModel(
            bytes,
            fileName: document.fileName,
            maxBytes: DocumentParseInput.defaultRichDocumentMaxBytes,
            locator: document.locator.rawValue,
          );
          return ViewerLoadedWebEmail(document: document, folderName: folderName, model: model, readingState: readingState);
        case 'email':
          final model = EmailArchiveDocumentParser.parseModel(
            bytes,
            fileName: document.fileName,
            maxBytes: DocumentParseInput.defaultRichDocumentMaxBytes,
            locator: document.locator.rawValue,
          );
          return ViewerLoadedWebEmail(document: document, folderName: folderName, model: model, readingState: readingState);
      }
    } on DocumentParseException catch (e) {
      return ViewerUnsupportedFormat(document: document, folderName: folderName, message: e.message);
    }
  }

  // Plain-text / Markdown / CSV internal viewers.
  final Uint8List? bytes;
  try {
    bytes = await _readBoundedBytes(fileSystem: fileSystem, locator: document.locator, maxBytes: DocumentParseInput.defaultMaxBytes);
  } on StorageAccessException catch (e) {
    return ViewerSourceUnavailable(document: document, folderName: folderName, status: FileAvailabilityStatus.error, message: e.message);
  }

  if (bytes == null) {
    final limitMb = (DocumentParseInput.defaultMaxBytes / (1024 * 1024)).round();
    return ViewerUnsupportedFormat(
      document: document,
      folderName: folderName,
      message: 'This file is larger than $limitMb MB. Open it in an external application for best performance.',
    );
  }

  try {
    final decoded = decodeDocumentText(
      bytes,
      maxBytes: DocumentParseInput.defaultMaxBytes,
      locator: document.locator.rawValue,
      format: resolvedParser.id,
    );

    if (resolvedParser.id == 'csv') {
      final preferredDelimiter = document.fileExtension == 'tsv' || document.mimeType.toLowerCase() == 'text/tab-separated-values'
          ? '\t'
          : null;
      final table = CsvDocumentParser.parseTable(decoded.text, preferredDelimiter: preferredDelimiter, locator: document.locator.rawValue);
      return ViewerLoadedCsv(
        document: document,
        folderName: folderName,
        rawText: decoded.text,
        encoding: decoded.encoding,
        table: table,
        readingState: readingState,
      );
    }

    if (resolvedParser.id == 'code') {
      final language =
          SourceCodeLanguageRegistry.detect(fileName: document.fileName, mimeType: document.mimeType) ??
          const SourceCodeLanguage(id: 'code', displayName: 'Source Code', extensions: {});
      return ViewerLoadedCode(
        document: document,
        folderName: folderName,
        rawText: decoded.text,
        encoding: decoded.encoding,
        language: language,
        readingState: readingState,
      );
    }

    return ViewerLoadedText(
      document: document,
      folderName: folderName,
      rawText: decoded.text,
      encoding: decoded.encoding,
      isMarkdown: resolvedParser.id == 'markdown',
      readingState: readingState,
    );
  } on DocumentParseException catch (e) {
    return ViewerUnsupportedFormat(document: document, folderName: folderName, message: e.message);
  }
});

bool _isImageExtensionOrMime(String extension, String mimeType) {
  const imageExts = {'png', 'jpg', 'jpeg', 'webp', 'bmp', 'tif', 'tiff'};
  return imageExts.contains(extension.toLowerCase()) || mimeType.toLowerCase().startsWith('image/');
}

Future<Uint8List?> _readBoundedBytes({
  required IFileSystemAdapter fileSystem,
  required DocumentLocator locator,
  required int maxBytes,
}) async {
  final bytesBuilder = BytesBuilder(copy: false);
  var totalRead = 0;
  await for (final chunk in fileSystem.openReadStream(locator)) {
    totalRead += chunk.length;
    if (totalRead > maxBytes) {
      return null;
    }
    bytesBuilder.add(chunk);
  }
  return bytesBuilder.takeBytes();
}
