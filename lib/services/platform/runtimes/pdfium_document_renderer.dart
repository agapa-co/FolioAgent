import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_document_renderer.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/parsers/pdf/pdf_metadata_reader.dart';
import 'package:pdfrx/pdfrx.dart' show pdfrxFlutterInitialize;
import 'package:pdfrx_engine/pdfrx_engine.dart';

/// PDFium-backed implementation of [IDocumentRenderer] using `pdfrx_engine`
///.
///
/// Runs all native PDFium C calls on `pdfrx_engine`'s dedicated background worker
/// isolate so UI frames and FTS5 queries stay unblocked, and isolates every
/// `pdfrx_engine` type inside this adapter.
class PdfiumDocumentRenderer implements IDocumentRenderer {
  const PdfiumDocumentRenderer();

  @override
  String get engineName => 'PDFium (pdfrx_engine)';

  @override
  bool supportsFormat({required String fileName, required String mimeType}) {
    final lower = fileName.toLowerCase();
    return lower.endsWith('.pdf') || mimeType.toLowerCase() == 'application/pdf' || mimeType.toLowerCase() == 'application/x-pdf';
  }

  @override
  Future<IDocumentRenderSession> openPdfBytes({required Uint8List bytes, required String sourceName, String? password}) async {
    await _ensureInitialized();
    if (bytes.isEmpty) {
      throw DocumentParseException('PDF document is corrupted or unreadable.', locator: sourceName, format: 'pdf');
    }
    final metaInfo = readPdfMetadataFromBytes(bytes);

    try {
      final document = await _openPdfBytesInMemory(bytes: bytes, sourceName: sourceName, password: password);
      return await _buildSession(document, metaInfo);
    } on PdfPasswordException catch (e) {
      if (Platform.isWindows && password == null && !hasPdfEncryptDictionary(bytes)) {
        throw DocumentParseException('PDF document is corrupted or unreadable.', locator: sourceName, format: 'pdf', cause: e);
      }
      throw DocumentParseException(
        'PDF is password-protected and cannot be indexed without unlocking.',
        locator: sourceName,
        format: 'pdf',
        cause: e,
      );
    } on PdfException catch (e) {
      throw _mapPdfException(e, sourceName);
    } catch (e) {
      throw DocumentParseException('PDF document is corrupted or unreadable.', locator: sourceName, format: 'pdf', cause: e);
    }
  }

  @override
  Future<IDocumentRenderSession> openPdfFile({required String filePath, String? password}) async {
    await _ensureInitialized();
    PdfDocumentMetadataInfo metaInfo = const PdfDocumentMetadataInfo();
    bool? hasEncryptEntry;
    try {
      final file = File(filePath);
      if (await file.exists()) {
        final length = await file.length();
        // Read only bounded head/tail bytes for Info/XMP metadata.
        const cap = 512 * 1024;
        if (length <= cap * 2) {
          final sample = await file.readAsBytes();
          metaInfo = readPdfMetadataFromBytes(sample);
          hasEncryptEntry = hasPdfEncryptDictionary(sample);
        } else {
          final raf = await file.open();
          try {
            final head = await raf.read(cap);
            await raf.setPosition(length - cap);
            final tail = await raf.read(cap);
            final combined = Uint8List(head.length + tail.length)
              ..setRange(0, head.length, head)
              ..setRange(head.length, head.length + tail.length, tail);
            metaInfo = readPdfMetadataFromBytes(combined);
            hasEncryptEntry = hasPdfEncryptDictionary(combined);
          } finally {
            await raf.close();
          }
        }
      }
    } catch (_) {
      // Metadata hint failure never prevents opening the PDF via PDFium.
    }

    try {
      final document = await PdfDocument.openFile(
        filePath,
        passwordProvider: password == null ? null : createSimplePasswordProvider(password),
        firstAttemptByEmptyPassword: password == null,
      );
      return await _buildSession(document, metaInfo);
    } on PdfPasswordException catch (e) {
      if (Platform.isWindows) {
        // pdfrx_engine's Windows workaround treats every FPDF_LoadDocument failure as a password
        // error ("Windows does not return error code correctly"), so unreadable paths — non-ASCII
        // or beyond MAX_PATH — masquerade as encryption while the file itself is fine. Retry once
        // via FPDF_LoadMemDocument (avoiding both native path handling and pdfrx_engine's >1MB
        // Win32 custom-reader condition-variable path).
        Log.d('Windows PDF password report may be a path failure; retrying via in-memory buffer: $filePath');
        try {
          final document = await _openPdfFileInMemory(filePath: filePath, password: password);
          return await _buildSession(document, metaInfo);
        } on PdfPasswordException catch (retryError) {
          if (password == null && hasEncryptEntry == false) {
            throw DocumentParseException('PDF document is corrupted or unreadable.', locator: filePath, format: 'pdf', cause: retryError);
          }
          // Same document with an `/Encrypt` dictionary (or explicit password mismatch); genuine password error.
        } catch (retryError) {
          throw DocumentParseException('PDF document is corrupted or unreadable.', locator: filePath, format: 'pdf', cause: retryError);
        }
      }
      throw DocumentParseException(
        'PDF is password-protected and cannot be opened without unlocking.',
        locator: filePath,
        format: 'pdf',
        cause: e,
      );
    } on PdfException catch (e) {
      throw _mapPdfException(e, filePath);
    } catch (e) {
      throw DocumentParseException('PDF document is corrupted or unreadable.', locator: filePath, format: 'pdf', cause: e);
    }
  }

  /// Opens [bytes] directly via `FPDF_LoadMemDocument` (`maxSizeToCacheOnMemory: bytes.length`)
  /// so PDFs larger than `pdfrx_engine`'s 1 MB default never hit `PdfiumFileAccessHelperWin32`'s
  /// unsynchronized condition-variable callback path on Windows.
  Future<PdfDocument> _openPdfBytesInMemory({required Uint8List bytes, required String sourceName, String? password}) {
    return PdfDocument.openCustom(
      read: (buffer, position, size) {
        final available = bytes.length - position;
        if (available <= 0) return -1;
        final count = size < available ? size : available;
        buffer.setRange(0, count, bytes, position);
        return count;
      },
      fileSize: bytes.length,
      sourceName: sourceName,
      passwordProvider: password == null ? null : createSimplePasswordProvider(password),
      firstAttemptByEmptyPassword: password == null,
      maxSizeToCacheOnMemory: bytes.length,
    );
  }

  /// Streams [filePath] via Dart's Unicode-safe `RandomAccessFile` directly into
  /// `pdfrx_engine`'s native memory buffer (`FPDF_LoadMemDocument`) without holding
  /// a duplicate Dart-heap copy of the full PDF.
  Future<PdfDocument> _openPdfFileInMemory({required String filePath, String? password}) async {
    final file = File(filePath);
    final length = await file.length();
    if (length <= 0) {
      throw DocumentParseException('PDF document is corrupted or unreadable.', locator: filePath, format: 'pdf');
    }

    return PdfDocument.openCustom(
      read: (buffer, position, size) async {
        final available = length - position;
        if (available <= 0) return -1;
        final count = size < available ? size : available;
        final raf = await file.open();
        try {
          if (position > 0) {
            await raf.setPosition(position);
          }
          var offset = 0;
          while (offset < count) {
            final bytesRead = await raf.readInto(buffer, offset, count);
            if (bytesRead <= 0) break;
            offset += bytesRead;
          }
          return offset;
        } finally {
          await raf.close();
        }
      },
      fileSize: length,
      sourceName: filePath,
      passwordProvider: password == null ? null : createSimplePasswordProvider(password),
      firstAttemptByEmptyPassword: password == null,
      maxSizeToCacheOnMemory: length,
    );
  }

  Future<void> _ensureInitialized() async {
    try {
      Pdfrx.pdfiumModulePath ??= _resolveFlutterTestNativeAssetPdfiumPath();
      if (Pdfrx.cacheDirectoryPath == null && !Platform.environment.containsKey('FLUTTER_TEST')) {
        try {
          await pdfrxFlutterInitialize().timeout(
            const Duration(seconds: 10),
            onTimeout: () => throw TimeoutException('Timed out initializing PDFium Flutter runtime.'),
          );
        } catch (e) {
          Log.w('pdfrxFlutterInitialize deferred inside PdfiumDocumentRenderer: $e');
        }
      }
      final safeCachePath = Pdfrx.cacheDirectoryPath ?? _resolveSafeCachePath();
      await pdfrxInitialize(
        tmpPath: safeCachePath,
      ).timeout(const Duration(seconds: 10), onTimeout: () => throw TimeoutException('Timed out initializing PDFium native library.'));
    } catch (e, st) {
      Log.e('PDFium native engine initialization failed', error: e, stackTrace: st);
      throw DocumentParseException('PDFium native engine could not be initialized on this device.', format: 'pdf', cause: e);
    }
  }

  /// Resolves a writable cache path without calling `pdfrx_engine`'s default
  /// `_getPdfrxCacheDirectory()`, which dereferences `Platform.environment['HOME']!`
  /// and throws a null-check error on Android when `HOME` is unset.
  static String _resolveSafeCachePath() {
    final envCache = Platform.environment['PDFRX_CACHE_DIR'];
    if (envCache != null && envCache.trim().isNotEmpty) {
      return envCache.trim();
    }
    final sysTemp = Directory('${Directory.systemTemp.path}/pdfrx.cache');
    if (sysTemp.existsSync()) {
      return sysTemp.path;
    }
    final home = Platform.environment['HOME'];
    if (home != null && home.trim().isNotEmpty) {
      return '$home/.pdfrx';
    }
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData != null && localAppData.trim().isNotEmpty) {
      return '$localAppData/pdfrx';
    }
    return sysTemp.path;
  }

  /// Resolves the native-asset PDFium shared library built by Flutter 3.41+
  /// (`build/native_assets/<os>/native_assets.json` or `libpdfium.so`/`pdfium.dll`)
  /// when running under `flutter test`, where `Platform.resolvedExecutable` points
  /// to `flutter_tester` rather than the compiled app bundle.
  static String? _resolveFlutterTestNativeAssetPdfiumPath() {
    if (!Platform.environment.containsKey('FLUTTER_TEST')) return null;

    final String osDir;
    final String libFileName;
    if (Platform.isLinux) {
      osDir = 'linux';
      libFileName = 'libpdfium.so';
    } else if (Platform.isWindows) {
      osDir = 'windows';
      libFileName = 'pdfium.dll';
    } else if (Platform.isMacOS) {
      osDir = 'macos';
      libFileName = 'libpdfium.dylib';
    } else {
      return null;
    }

    var dir = Directory.current;
    while (true) {
      final manifest = File('${dir.path}/build/native_assets/$osDir/native_assets.json');
      if (manifest.existsSync()) {
        try {
          final parsed = jsonDecode(manifest.readAsStringSync());
          if (parsed is Map<String, Object?>) {
            final assetsMap = parsed['native-assets'];
            if (assetsMap is Map<String, Object?>) {
              for (final targetEntry in assetsMap.values) {
                if (targetEntry is Map<String, Object?>) {
                  final entry = targetEntry['package:pdfium_dart/libpdfium'];
                  if (entry is List && entry.length >= 2 && entry[1] is String) {
                    final candidate = entry[1]! as String;
                    if (File(candidate).existsSync()) return candidate;
                  }
                }
              }
            }
          }
        } catch (_) {
          // Fall through to direct library path check below.
        }
      }

      final directLib = File('${dir.path}/build/native_assets/$osDir/$libFileName');
      if (directLib.existsSync()) return directLib.path;

      final hooksShared = Directory('${dir.path}/.dart_tool/hooks_runner/shared/pdfium_dart/build');
      if (hooksShared.existsSync()) {
        for (final entity in hooksShared.listSync(recursive: true)) {
          if (entity is File && entity.path.endsWith('/$libFileName')) {
            return entity.path;
          }
        }
      }

      final parent = dir.parent;
      if (parent.path == dir.path) return null;
      dir = parent;
    }
  }

  Future<IDocumentRenderSession> _buildSession(PdfDocument document, PdfDocumentMetadataInfo metaInfo) async {
    List<DocumentOutlineEntry> outline = const [];
    try {
      final rawOutline = await document.loadOutline();
      outline = _mapOutline(rawOutline, level: 1);
    } catch (_) {
      // Some PDFs carry malformed outline trees; treat as empty rather than failing extraction.
    }

    final metadata = RenderedDocumentMetadata(
      pageCount: document.pages.length,
      title: metaInfo.title,
      author: metaInfo.author,
      subject: metaInfo.subject,
      creator: metaInfo.creator,
      isEncrypted: document.isEncrypted,
      outline: outline,
    );
    return _PdfiumRenderSession(document: document, metadata: metadata);
  }

  static DocumentParseException _mapPdfException(PdfException e, String sourceName) {
    final msg = e.message.toLowerCase();
    // PDFium FPDF_ERR_PASSWORD == 4
    if (e.errorCode == 4 || msg.contains('password') || msg.contains('encrypted')) {
      return DocumentParseException(
        'PDF is password-protected and cannot be indexed without unlocking.',
        locator: sourceName,
        format: 'pdf',
        cause: e,
      );
    }
    return DocumentParseException('PDF document is corrupted or unreadable.', locator: sourceName, format: 'pdf', cause: e);
  }

  static List<DocumentOutlineEntry> _mapOutline(List<PdfOutlineNode> nodes, {required int level}) {
    final clampedLevel = level.clamp(1, 6);
    return [
      for (final node in nodes)
        if (node.title.trim().isNotEmpty)
          DocumentOutlineEntry(
            title: node.title.trim(),
            pageNumber: node.dest?.pageNumber,
            level: clampedLevel,
            children: _mapOutline(node.children, level: clampedLevel + 1),
          ),
    ];
  }
}

class _PdfiumRenderSession implements IDocumentRenderSession {
  final PdfDocument _document;
  @override
  final RenderedDocumentMetadata metadata;

  bool _disposed = false;

  _PdfiumRenderSession({required PdfDocument document, required this.metadata}) : _document = document;

  PdfPage _pageFor(int pageNumber) {
    if (_disposed) {
      throw StateError('Cannot access a disposed PDF render session.');
    }
    if (pageNumber < 1 || pageNumber > _document.pages.length) {
      throw RangeError.range(pageNumber, 1, _document.pages.length, 'pageNumber');
    }
    return _document.pages[pageNumber - 1];
  }

  @override
  Future<RenderedPageSize> getPageSize(int pageNumber) async {
    final page = _pageFor(pageNumber);
    return RenderedPageSize(pageNumber: page.pageNumber, width: page.width, height: page.height);
  }

  @override
  Future<RenderedPageBitmap> renderPage(int pageNumber, {double scale = 1.5}) async {
    final page = _pageFor(pageNumber);
    final clampedScale = scale.clamp(0.25, 4.0);
    final fullWidth = math.max(1.0, page.width * clampedScale);
    final fullHeight = math.max(1.0, page.height * clampedScale);
    final img = await page.render(
      fullWidth: fullWidth,
      fullHeight: fullHeight,
      width: fullWidth.round(),
      height: fullHeight.round(),
      backgroundColor: 0xFFFFFFFF,
    );
    if (img == null) {
      throw DocumentParseException('Failed to render PDF page $pageNumber.', locator: _document.sourceName, format: 'pdf');
    }
    try {
      // Copy BGRA bytes before disposing native PdfImage memory.
      final copy = Uint8List.fromList(img.pixels);
      return RenderedPageBitmap(pageNumber: pageNumber, width: img.width, height: img.height, bgraPixels: copy);
    } finally {
      img.dispose();
    }
  }

  @override
  Future<String> extractPageText(int pageNumber) async {
    final page = _pageFor(pageNumber);
    final raw = await page.loadText();
    return raw?.fullText ?? '';
  }

  @override
  Future<RenderedPageTextLayout> extractPageTextLayout(int pageNumber) async {
    final page = _pageFor(pageNumber);
    final structured = await page.loadStructuredText();
    final fullText = structured.fullText;
    if (fullText.isEmpty) {
      return const RenderedPageTextLayout(fullText: '');
    }

    final pw = page.width <= 0 ? 1.0 : page.width;
    final ph = page.height <= 0 ? 1.0 : page.height;
    final rects = <RenderedTextRect>[];

    for (final fragment in structured.fragments) {
      if (fragment.text.trim().isEmpty) continue;
      final r = fragment.bounds;
      final rawLeft = (r.left / pw).clamp(0.0, 1.0);
      final rawRight = (r.right / pw).clamp(0.0, 1.0);
      final rawTop = ((ph - r.top) / ph).clamp(0.0, 1.0);
      final rawBottom = ((ph - r.bottom) / ph).clamp(0.0, 1.0);
      final left = math.min(rawLeft, rawRight);
      final right = math.max(rawLeft, rawRight);
      final top = math.min(rawTop, rawBottom);
      final bottom = math.max(rawTop, rawBottom);
      if (right > left && bottom > top) {
        rects.add(RenderedTextRect(left: left, top: top, right: right, bottom: bottom));
      }
    }

    return RenderedPageTextLayout(fullText: fullText, textRects: rects);
  }

  @override
  Future<List<RenderedTextMatch>> searchText(String query, {bool caseSensitive = false}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || _disposed) return const [];

    final matches = <RenderedTextMatch>[];
    for (final page in _document.pages) {
      final pageText = await page.loadStructuredText();
      if (pageText.fullText.isEmpty) continue;
      final pw = page.width <= 0 ? 1.0 : page.width;
      final ph = page.height <= 0 ? 1.0 : page.height;

      await for (final m in pageText.allMatches(trimmed, caseInsensitive: !caseSensitive)) {
        final rect = m.bounds;
        final normalized = RenderedTextRect(
          left: (rect.left / pw).clamp(0.0, 1.0),
          top: ((ph - rect.top) / ph).clamp(0.0, 1.0),
          right: (rect.right / pw).clamp(0.0, 1.0),
          bottom: ((ph - rect.bottom) / ph).clamp(0.0, 1.0),
        );
        matches.add(
          RenderedTextMatch(
            pageNumber: page.pageNumber,
            startOffset: m.start,
            endOffset: m.end,
            matchedText: pageText.fullText.substring(m.start, m.end),
            bounds: [normalized],
          ),
        );
      }
    }
    return matches;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _document.dispose();
  }
}
