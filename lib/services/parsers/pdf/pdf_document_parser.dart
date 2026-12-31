import 'dart:typed_data';

import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_document_renderer.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/parsers/pdf/pdf_visual_region_detector.dart';
import 'package:folio_agent/services/platform/runtimes/pdfium_document_renderer.dart';

class _OutlineBookmark {
  final int pageNumber;
  final String heading;
  final String headingPath;

  const _OutlineBookmark({required this.pageNumber, required this.heading, required this.headingPath});
}

/// Replaceable PDFium-backed PDF parser with offline OCR fallback for
/// scanned pages.
///
/// Extracts per-page text, 1-based page numbers, document metadata (title,
/// author, subject, creator), outline/bookmark headings, document-global and
/// per-page character offsets, and routes low/zero text-layer scanned pages
/// through [IOcrEngine] when enabled.
class PdfDocumentParser implements IDocumentParser {
  static const int maxOcrWordsPerBlock = 160;

  final IDocumentRenderer _renderer;
  final IOcrEngine? _ocrEngine;
  final OcrConfig _ocrConfig;

  const PdfDocumentParser({
    IDocumentRenderer renderer = const PdfiumDocumentRenderer(),
    IOcrEngine? ocrEngine,
    OcrConfig ocrConfig = const OcrConfig(),
  }) : _renderer = renderer,
       _ocrEngine = ocrEngine,
       _ocrConfig = ocrConfig;

  @override
  String get id => 'pdf';

  @override
  String get formatName => 'PDF';

  @override
  Set<String> get supportedExtensions => const {'pdf'};

  @override
  Set<String> get supportedMimeTypes => const {'application/pdf', 'application/x-pdf'};

  @override
  int get maxFileBytes => DocumentParseInput.unlimitedMaxBytes;

  @override
  bool get runsInDedicatedWorker => true;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final ext = _extensionOf(fileName);
    if (supportedExtensions.contains(ext)) return true;
    return supportedMimeTypes.contains(mimeType.toLowerCase());
  }

  @override
  Future<ExtractedDocument> parse(DocumentParseInput input) async {
    final bytes = input.bytes;
    final effectiveLimit = input.maxBytes > 0 ? input.maxBytes : maxFileBytes;
    final useNativeFilePath = bytes.isEmpty && input.filePath != null && input.filePath!.trim().isNotEmpty;

    final IDocumentRenderSession session;
    if (useNativeFilePath) {
      final declaredSize = input.fileSizeBytes;
      if (declaredSize != null && declaredSize <= 0) {
        throw DocumentParseException('PDF file is empty.', locator: input.locator, format: id);
      }
      if (effectiveLimit > 0 && declaredSize != null && declaredSize > effectiveLimit) {
        final limitMb = (effectiveLimit / (1024 * 1024)).toStringAsFixed(1);
        throw DocumentParseException('PDF exceeds the $limitMb MB indexing size limit.', locator: input.locator, format: id);
      }
      session = await _renderer.openPdfFile(filePath: input.filePath!);
    } else {
      if (bytes.isEmpty) {
        throw DocumentParseException('PDF file is empty.', locator: input.locator, format: id);
      }
      if (effectiveLimit > 0 && bytes.length > effectiveLimit) {
        final limitMb = (effectiveLimit / (1024 * 1024)).toStringAsFixed(1);
        throw DocumentParseException('PDF exceeds the $limitMb MB indexing size limit.', locator: input.locator, format: id);
      }
      if (!_hasPdfHeader(bytes)) {
        throw DocumentParseException('File does not contain a valid PDF header.', locator: input.locator, format: id);
      }
      session = await _renderer.openPdfBytes(bytes: bytes, sourceName: input.locator ?? input.fileName);
    }

    try {
      final meta = session.metadata;
      final pageCount = meta.pageCount;
      final bookmarks = _flattenOutline(meta.outline);

      final rawBuffer = StringBuffer();
      final blocks = <ExtractedBlock>[];
      final emptyTextPages = <int>[];
      final ocrPages = <int>[];
      final mixedOcrPages = <int>[];
      var ocrAttemptedPages = 0;
      var ocrFailedPages = 0;
      String? ocrFailureMessage;

      for (var pageNumber = 1; pageNumber <= pageCount; pageNumber++) {
        final pageLayout = await session.extractPageTextLayout(pageNumber);
        final normalizedPage = pageLayout.fullText.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
        final nonWsCount = _countNonWhitespace(normalizedPage);
        final activeBookmark = _bookmarkForPage(bookmarks, pageNumber);

        // 1. Always preserve native selectable text when present (never discard it when OCR also runs).
        final hasNativeText = normalizedPage.trim().isNotEmpty;
        if (hasNativeText) {
          if (rawBuffer.isNotEmpty) {
            rawBuffer.write('\n\n');
          }
          final pageGlobalBaseOffset = rawBuffer.length;
          rawBuffer.write(normalizedPage);

          final pageParagraphs = _splitPageParagraphs(normalizedPage);
          for (final para in pageParagraphs) {
            blocks.add(
              ExtractedBlock(
                type: ExtractedBlockType.paragraph,
                text: para.text,
                startOffset: pageGlobalBaseOffset + para.start,
                endOffset: pageGlobalBaseOffset + para.end,
                heading: activeBookmark?.heading,
                pageNumber: pageNumber,
                locationMetadata: {
                  'pageNumber': pageNumber,
                  'pageCount': pageCount,
                  'pageStartOffset': para.start,
                  'pageEndOffset': para.end,
                  'hasTextLayer': true,
                  if (activeBookmark != null) 'headingPath': activeBookmark.headingPath,
                },
              ),
            );
          }
        }

        // 2. Determine whether OCR should run on this page:
        // - Path A: Low/zero selectable text (scanned page) when autoOcrScannedPdfs is enabled.
        // - Path B: Mixed text + embedded images/visual regions when ocrEmbeddedImages is enabled.
        final withinPageCap = _ocrConfig.maxScannedPdfPages <= 0 || ocrPages.length < _ocrConfig.maxScannedPdfPages;
        final isScannedPage = nonWsCount < _ocrConfig.scannedPageMinTextChars;
        final canRunScannedOcr =
            _ocrEngine != null && _ocrConfig.enabled && _ocrConfig.autoOcrScannedPdfs && withinPageCap && isScannedPage;
        final canCheckEmbeddedImages =
            _ocrEngine != null &&
            _ocrConfig.enabled &&
            _ocrConfig.ocrEmbeddedImages &&
            withinPageCap &&
            !isScannedPage &&
            pageLayout.hasEmbeddedImagesHint != false;

        var addedOcrOnPage = false;

        if (canRunScannedOcr) {
          ocrAttemptedPages += 1;
          try {
            final bitmap = await session.renderPage(pageNumber, scale: _ocrConfig.pdfRenderScale);
            final ocrResult = await _ocrEngine.recognize(
              OcrImageInput.bgraBitmap(
                pixels: bitmap.bgraPixels,
                width: bitmap.width,
                height: bitmap.height,
                sourceName: '${input.locator ?? input.fileName}#page=$pageNumber',
              ),
              languages: _ocrConfig.effectiveLanguages,
            );
            final deduped = hasNativeText
                ? PdfVisualRegionDetector.deduplicateOcrBlocks(
                    ocrResult.blocks,
                    nativeTextRects: pageLayout.textRects,
                    nativePageText: normalizedPage,
                  )
                : ocrResult.blocks;
            addedOcrOnPage = _appendOcrBlocks(
              ocrBlocks: deduped,
              ocrResult: ocrResult,
              rawBuffer: rawBuffer,
              blocks: blocks,
              pageNumber: pageNumber,
              pageCount: pageCount,
              hasTextLayer: hasNativeText,
              ocrSource: 'scanned_page',
              activeBookmark: activeBookmark,
            );
            if (addedOcrOnPage) {
              ocrPages.add(pageNumber);
            }
          } on OcrException catch (e) {
            ocrFailedPages += 1;
            ocrFailureMessage ??= e.message;
          } catch (e) {
            ocrFailedPages += 1;
            ocrFailureMessage ??= e.toString();
          }
        } else if (canCheckEmbeddedImages) {
          try {
            // Fast low-res visual check: only invoke full-res OCR if non-text image regions exist.
            final List<OcrBoundingBox> regions;
            if (pageLayout.hasEmbeddedImagesHint == true) {
              regions = const [OcrBoundingBox(x: 0.0, y: 0.0, width: 1.0, height: 1.0)];
            } else {
              final thumb = await session.renderPage(pageNumber, scale: 0.4);
              regions = PdfVisualRegionDetector.detectNonTextRegions(thumb, nativeTextRects: pageLayout.textRects);
            }

            if (regions.isNotEmpty) {
              ocrAttemptedPages += 1;
              final fullBitmap = await session.renderPage(pageNumber, scale: _ocrConfig.pdfRenderScale);
              final totalCoverage = regions.fold<double>(0.0, (sum, r) => sum + r.width * r.height);
              final targetRegions = (regions.length > PdfVisualRegionDetector.maxRegionsPerPage || totalCoverage >= 0.55)
                  ? const [OcrBoundingBox(x: 0.0, y: 0.0, width: 1.0, height: 1.0)]
                  : regions;

              final collectedBlocks = <OcrTextBlock>[];
              OcrResult? lastResult;

              for (var rIdx = 0; rIdx < targetRegions.length; rIdx++) {
                final region = targetRegions[rIdx];
                final cropped = PdfVisualRegionDetector.maskNativeTextAndCrop(
                  fullBitmap,
                  nativeTextRects: pageLayout.textRects,
                  region: region,
                );
                final cropResult = await _ocrEngine.recognize(
                  OcrImageInput.bgraBitmap(
                    pixels: cropped.cropBitmap.bgraPixels,
                    width: cropped.cropBitmap.width,
                    height: cropped.cropBitmap.height,
                    sourceName: '${input.locator ?? input.fileName}#page=$pageNumber&region=${rIdx + 1}',
                  ),
                  languages: _ocrConfig.effectiveLanguages,
                );
                if (cropResult.isEmpty) continue;
                final remapped = PdfVisualRegionDetector.remapOcrResultToFullPage(
                  cropResult,
                  cropRegion: cropped.effectiveRegion,
                  fullPageWidth: fullBitmap.width,
                  fullPageHeight: fullBitmap.height,
                );
                lastResult = remapped;
                collectedBlocks.addAll(remapped.blocks);
              }

              if (collectedBlocks.isNotEmpty && lastResult != null) {
                final deduped = PdfVisualRegionDetector.deduplicateOcrBlocks(
                  collectedBlocks,
                  nativeTextRects: pageLayout.textRects,
                  nativePageText: normalizedPage,
                );
                addedOcrOnPage = _appendOcrBlocks(
                  ocrBlocks: deduped,
                  ocrResult: lastResult,
                  rawBuffer: rawBuffer,
                  blocks: blocks,
                  pageNumber: pageNumber,
                  pageCount: pageCount,
                  hasTextLayer: true,
                  ocrSource: 'embedded_image',
                  activeBookmark: activeBookmark,
                );
                if (addedOcrOnPage) {
                  ocrPages.add(pageNumber);
                  mixedOcrPages.add(pageNumber);
                }
              }
            }
          } on OcrException catch (e) {
            ocrFailedPages += 1;
            ocrFailureMessage ??= e.message;
          } catch (e) {
            ocrFailedPages += 1;
            ocrFailureMessage ??= e.toString();
          }
        }

        if (!hasNativeText && !addedOcrOnPage) {
          emptyTextPages.add(pageNumber);
        }
      }

      final isScannedOnly = pageCount > 0 && emptyTextPages.length == pageCount && ocrPages.isEmpty;

      return ExtractedDocument(
        rawText: rawBuffer.toString(),
        format: id,
        encoding: 'pdf',
        title: meta.title,
        metadata: {
          'pageCount': pageCount,
          if (meta.title != null) 'title': meta.title,
          if (meta.author != null) 'author': meta.author,
          if (meta.subject != null) 'subject': meta.subject,
          if (meta.creator != null) 'creator': meta.creator,
          'isEncrypted': meta.isEncrypted,
          'emptyTextPages': emptyTextPages,
          'hasEmptyTextPages': emptyTextPages.isNotEmpty,
          'ocrPages': ocrPages,
          'mixedOcrPages': mixedOcrPages,
          'hasOcrPages': ocrPages.isNotEmpty,
          'ocrAttemptedPages': ocrAttemptedPages,
          'ocrFailedPages': ocrFailedPages,
          'ocrError': ?ocrFailureMessage,
          'isScannedOnly': isScannedOnly,
          'outlineCount': bookmarks.length,
        },
        blocks: blocks,
      );
    } finally {
      await session.dispose();
    }
  }

  static bool _appendOcrBlocks({
    required List<OcrTextBlock> ocrBlocks,
    required OcrResult ocrResult,
    required StringBuffer rawBuffer,
    required List<ExtractedBlock> blocks,
    required int pageNumber,
    required int pageCount,
    required bool hasTextLayer,
    required String ocrSource,
    required _OutlineBookmark? activeBookmark,
  }) {
    var addedAny = false;
    for (var bIdx = 0; bIdx < ocrBlocks.length; bIdx++) {
      final ocrBlock = ocrBlocks[bIdx];
      final cleaned = ocrBlock.text.trim();
      if (cleaned.isEmpty) continue;
      addedAny = true;
      if (rawBuffer.isNotEmpty) {
        rawBuffer.write('\n\n');
      }
      final startOffset = rawBuffer.length;
      rawBuffer.write(cleaned);
      final endOffset = rawBuffer.length;

      final blockType = switch (ocrBlock.role) {
        OcrBlockRole.heading => ExtractedBlockType.heading,
        OcrBlockRole.tableRow => ExtractedBlockType.tableRow,
        OcrBlockRole.listItem => ExtractedBlockType.listItem,
        OcrBlockRole.text || OcrBlockRole.caption => ExtractedBlockType.paragraph,
      };

      blocks.add(
        ExtractedBlock(
          type: blockType,
          text: cleaned,
          startOffset: startOffset,
          endOffset: endOffset,
          heading: activeBookmark?.heading,
          pageNumber: pageNumber,
          locationMetadata: {
            'kind': 'pdf_ocr',
            'pageNumber': pageNumber,
            'pageCount': pageCount,
            'hasTextLayer': hasTextLayer,
            'isOcr': true,
            'ocrSource': ocrSource,
            'ocrBlockIndex': bIdx,
            'ocrEngine': ocrResult.engineName,
            'ocrLanguage': ocrResult.languageCode,
            'imageWidth': ocrResult.imageWidth,
            'imageHeight': ocrResult.imageHeight,
            'ocrBbox': ocrBlock.boundingBox.toJson(),
            if (ocrBlock.words.isNotEmpty) 'ocrWords': [for (final w in ocrBlock.words.take(maxOcrWordsPerBlock)) w.toCompactJson()],
            if (activeBookmark != null) 'headingPath': activeBookmark.headingPath,
          },
        ),
      );
    }
    return addedAny;
  }

  /// PDF 1.7 §7.5.2 allows `%PDF-` to appear anywhere within the first 1024 bytes.
  static bool _hasPdfHeader(Uint8List bytes) {
    final limit = bytes.length < 1024 ? bytes.length : 1024;
    // ASCII for `%PDF-` = [0x25, 0x50, 0x44, 0x46, 0x2D]
    for (var i = 0; i <= limit - 5; i++) {
      if (bytes[i] == 0x25 && bytes[i + 1] == 0x50 && bytes[i + 2] == 0x44 && bytes[i + 3] == 0x46 && bytes[i + 4] == 0x2D) {
        return true;
      }
    }
    return false;
  }

  static List<_OutlineBookmark> _flattenOutline(List<DocumentOutlineEntry> entries) {
    final result = <_OutlineBookmark>[];

    void walk(List<DocumentOutlineEntry> nodes, List<String> trail) {
      for (final node in nodes) {
        final nextTrail = [...trail, node.title];
        if (node.pageNumber != null && node.pageNumber! >= 1) {
          result.add(_OutlineBookmark(pageNumber: node.pageNumber!, heading: node.title, headingPath: nextTrail.join(' > ')));
        }
        if (node.children.isNotEmpty) {
          walk(node.children, nextTrail);
        }
      }
    }

    walk(entries, const []);
    result.sort((a, b) => a.pageNumber.compareTo(b.pageNumber));
    return result;
  }

  static _OutlineBookmark? _bookmarkForPage(List<_OutlineBookmark> sortedBookmarks, int pageNumber) {
    _OutlineBookmark? active;
    for (final b in sortedBookmarks) {
      if (b.pageNumber <= pageNumber) {
        active = b;
      } else {
        break;
      }
    }
    return active;
  }

  static List<({String text, int start, int end})> _splitPageParagraphs(String pageText) {
    final results = <({String text, int start, int end})>[];
    final len = pageText.length;
    var cursor = 0;

    while (cursor < len) {
      // Skip leading blank lines / whitespace.
      while (cursor < len && _isWhitespace(pageText.codeUnitAt(cursor))) {
        cursor += 1;
      }
      if (cursor >= len) break;

      final paraStart = cursor;
      var paraEnd = cursor;
      var newlineRun = 0;

      while (cursor < len) {
        final c = pageText.codeUnitAt(cursor);
        if (c == 0x0A) {
          newlineRun += 1;
          cursor += 1;
          if (newlineRun >= 2) {
            break;
          }
          continue;
        }
        if (c == 0x20 || c == 0x09) {
          cursor += 1;
          continue;
        }
        newlineRun = 0;
        cursor += 1;
        paraEnd = cursor;
      }

      if (paraEnd > paraStart) {
        final slice = pageText.substring(paraStart, paraEnd);
        if (slice.trim().isNotEmpty) {
          results.add((text: slice, start: paraStart, end: paraEnd));
        }
      }
    }

    return results;
  }

  static bool _isWhitespace(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;

  static int _countNonWhitespace(String text) {
    var count = 0;
    for (var i = 0; i < text.length; i++) {
      if (!_isWhitespace(text.codeUnitAt(i))) count += 1;
    }
    return count;
  }

  static String _extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }
}
