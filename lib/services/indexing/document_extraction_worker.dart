import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/indexing/structure_aware_chunker.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/android/android_saf_adapter.dart';
import 'package:folio_agent/services/platform/apple/apple_security_scoped_adapter.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_rust/folio_rust.dart';

/// Outcome produced by [DocumentExtractionWorker] for a single document.
enum DocumentExtractionOutcomeKind { unchanged, indexed, skipped, failed }

class DocumentExtractionOutcome {
  final DocumentExtractionOutcomeKind kind;
  final String? contentHash;
  final List<DocumentChunk> chunks;
  final String? message;

  const DocumentExtractionOutcome({required this.kind, this.contentHash, this.chunks = const [], this.message});
}

/// Pure-Dart + worker-isolate extraction engine performing streaming SHA-256
/// hashing, format parsing, normalization, and structure-aware chunking off
/// the UI thread.
///
/// - Pure-Dart parsers (`TXT`, `Markdown`, `CSV`, `DOCX`) execute inside
/// `Isolate.run` for multi-core background indexing.
/// - Native dedicated-worker parsers (`PDF` via PDFium `pdfrx_engine`) compute
/// SHA-256 hashes off the UI thread and delegate PDF parsing to `pdfrx_engine`'s
/// dedicated native worker isolate so PDFium calls remain serialized and safe.
class DocumentExtractionWorker {
  /// Plain-text/Markdown/CSV files at or above this byte size (25 MB) are
  /// streamed line-by-line rather than buffered completely in RAM.
  static const int defaultStreamingTextThresholdBytes = 25 * 1024 * 1024;

  final DocumentParserRegistry parserRegistry;
  final ChunkingConfig chunkingConfig;

  /// Optional explicit file size override (e.g. for tests); defaults to each parser's [IDocumentParser.maxFileBytes].
  final int? maxFileBytesOverride;

  /// Byte threshold above which `txt`, `markdown`, and `csv` files use the
  /// low-memory streaming extractor.
  final int streamingTextThresholdBytes;

  /// When `true` (default in production), runs CPU-heavy hashing, pure-Dart
  /// parsing, normalization, and chunking inside a Dart background isolate (`Isolate.run`).
  final bool useIsolate;

  /// Optional native Rust compute engine bridge for zero-DOM streaming extraction.
  final RustEngineService? rustEngine;

  const DocumentExtractionWorker({
    required this.parserRegistry,
    this.chunkingConfig = const ChunkingConfig(),
    this.maxFileBytesOverride,
    this.streamingTextThresholdBytes = defaultStreamingTextThresholdBytes,
    this.useIsolate = true,
    this.rustEngine,
  });

  static bool _isStreamableTextParser(String parserId) =>
      parserId == 'txt' || parserId == 'markdown' || parserId == 'csv' || parserId == 'code';
  static bool _isRustSupportedParser(String parserId) =>
      parserId == 'txt' ||
      parserId == 'code' ||
      parserId == 'markdown' ||
      parserId == 'csv' ||
      parserId == 'docx' ||
      parserId == 'xlsx' ||
      parserId == 'pptx' ||
      parserId == 'epub' ||
      parserId == 'odt' ||
      parserId == 'ods' ||
      parserId == 'odp' ||
      parserId == 'rtf' ||
      parserId == 'html' ||
      parserId == 'email';

  /// Extracts [document] using [fileSystem], honoring incremental SHA-256
  /// content-hash skip when [forceReindex] is `false`.
  Future<DocumentExtractionOutcome> extractDocument({
    required IndexedDocument document,
    required IFileSystemAdapter fileSystem,
    bool forceReindex = false,
  }) async {
    final parser = parserRegistry.resolve(fileName: document.fileName, mimeType: document.mimeType);
    if (parser == null) {
      final ext = document.fileExtension.isEmpty ? document.mimeType : '.${document.fileExtension}';
      return DocumentExtractionOutcome(
        kind: DocumentExtractionOutcomeKind.skipped,
        message: 'Format $ext is not supported for indexing yet.',
      );
    }

    final maxBytes = maxFileBytesOverride ?? parser.maxFileBytes;
    if (maxBytes > 0 && document.fileSize > maxBytes) {
      final limitMb = (maxBytes / (1024 * 1024)).toStringAsFixed(1);
      return DocumentExtractionOutcome(
        kind: DocumentExtractionOutcomeKind.skipped,
        message: 'Skipped: file exceeds the $limitMb MB indexing size limit.',
      );
    }

    final hasIndexedChunks = !forceReindex && document.contentHash != null && document.lastIndexedAt != null;

    // Low-memory streaming path for large plain-text, Markdown, and CSV files so
    // multi-hundred-MB or GB-scale text/log/CSV files never exhaust Dart heap RAM.
    if (_isStreamableTextParser(parser.id) && streamingTextThresholdBytes > 0 && document.fileSize >= streamingTextThresholdBytes) {
      final previousHash = forceReindex ? null : document.contentHash;
      final isNative = fileSystem is DesktopFileSystemAdapter && document.locator.kind == DocumentLocatorKind.nativePath;
      if (isNative) {
        final path = document.locator.rawValue;
        final docId = document.id;
        final fileName = document.fileName;
        final mimeType = document.mimeType;
        final parserId = parser.id;
        final targetChars = chunkingConfig.targetChunkChars;
        final maxChars = chunkingConfig.maxChunkChars;
        final overlapChars = chunkingConfig.overlapChars;
        return useIsolate
            ? Isolate.run(
                () => _streamExtractNativeTextFile(
                  path: path,
                  documentId: docId,
                  fileName: fileName,
                  mimeType: mimeType,
                  parserId: parserId,
                  previousHash: previousHash,
                  hasIndexedChunks: hasIndexedChunks,
                  maxBytes: maxBytes,
                  targetChunkChars: targetChars,
                  maxChunkChars: maxChars,
                  overlapChars: overlapChars,
                ),
              )
            : _streamExtractNativeTextFile(
                path: path,
                documentId: docId,
                fileName: fileName,
                mimeType: mimeType,
                parserId: parserId,
                previousHash: previousHash,
                hasIndexedChunks: hasIndexedChunks,
                maxBytes: maxBytes,
                targetChunkChars: targetChars,
                maxChunkChars: maxChars,
                overlapChars: overlapChars,
              );
      }

      return await _streamExtractByteStreamText(
        byteStream: fileSystem.openReadStream(document.locator),
        documentId: document.id,
        fileName: document.fileName,
        mimeType: document.mimeType,
        parserId: parser.id,
        previousHash: previousHash,
        hasIndexedChunks: hasIndexedChunks,
        maxBytes: maxBytes,
        targetChunkChars: chunkingConfig.targetChunkChars,
        maxChunkChars: chunkingConfig.maxChunkChars,
        overlapChars: chunkingConfig.overlapChars,
      );
    }

    final canOcrEmbeddedImages =
        parserRegistry.ocrEngine != null && parserRegistry.ocrConfig.enabled && parserRegistry.ocrConfig.ocrEmbeddedImages;

    // Zero-DOM streaming Rust extraction (`hash -> early-exit -> parse -> normalize -> chunk`)
    // in a single native call for TXT, Markdown, CSV, DOCX, XLSX, PPTX, and EPUB when embedded-image
    // OCR is not required on OOXML/EPUB containers.
    final nativeEngine = rustEngine?.useRustExtract == true ? rustEngine!.engine : null;
    final needsDartEmbeddedOcr = canOcrEmbeddedImages && !_isStreamableTextParser(parser.id);
    if (nativeEngine != null &&
        !needsDartEmbeddedOcr &&
        _isRustSupportedParser(parser.id) &&
        fileSystem is DesktopFileSystemAdapter &&
        document.locator.kind == DocumentLocatorKind.nativePath) {
      final libPath = nativeEngine.resolvedLibraryPath;
      final path = document.locator.rawValue;
      final docId = document.id;
      final fileName = document.fileName;
      final mimeType = document.mimeType;
      final previousHash = forceReindex ? null : document.contentHash;
      final targetChars = chunkingConfig.targetChunkChars;
      final maxChars = chunkingConfig.maxChunkChars;
      final overlapChars = chunkingConfig.overlapChars;

      final rustOutcome = useIsolate
          ? await Isolate.run(
              () => _extractNativePathInRust(
                libPath: libPath,
                path: path,
                documentId: docId,
                fileName: fileName,
                mimeType: mimeType,
                previousHash: previousHash,
                hasIndexedChunks: hasIndexedChunks,
                maxBytes: maxBytes,
                targetChunkChars: targetChars,
                maxChunkChars: maxChars,
                overlapChars: overlapChars,
              ),
            )
          : _extractNativePathInRust(
              libPath: libPath,
              path: path,
              documentId: docId,
              fileName: fileName,
              mimeType: mimeType,
              previousHash: previousHash,
              hasIndexedChunks: hasIndexedChunks,
              maxBytes: maxBytes,
              targetChunkChars: targetChars,
              maxChunkChars: maxChars,
              overlapChars: overlapChars,
            );
      if (rustOutcome != null) {
        return rustOutcome;
      }
    }

    // Detached POSIX file descriptor fast-path into `folio_extract` for Apple security-scoped
    // bookmarks and Android SAF `detachFd()`, avoiding Dart-side byte buffering.
    if (nativeEngine != null && !needsDartEmbeddedOcr && _isRustSupportedParser(parser.id)) {
      ({int fd, int length})? detached;
      if (document.locator.isAppleSecurityScoped && fileSystem is AppleSecurityScopedFileSystemAdapter) {
        detached = await fileSystem.openReadOnlyDetachedFd(document.locator);
      } else if (document.locator.isAndroidSaf && fileSystem is AndroidSafFileSystemAdapter) {
        detached = await fileSystem.openReadOnlyDetachedFd(document.locator);
      }
      if (detached != null) {
        final libPath = nativeEngine.resolvedLibraryPath;
        final fd = detached.fd;
        final locatorStr = document.locator.rawValue;
        final docId = document.id;
        final fileName = document.fileName;
        final mimeType = document.mimeType;
        final previousHash = forceReindex ? null : document.contentHash;
        final targetChars = chunkingConfig.targetChunkChars;
        final maxChars = chunkingConfig.maxChunkChars;
        final overlapChars = chunkingConfig.overlapChars;

        final fdOutcome = useIsolate
            ? await Isolate.run(
                () => _extractOwnedFdInRust(
                  libPath: libPath,
                  fd: fd,
                  locator: locatorStr,
                  documentId: docId,
                  fileName: fileName,
                  mimeType: mimeType,
                  previousHash: previousHash,
                  hasIndexedChunks: hasIndexedChunks,
                  maxBytes: maxBytes,
                  targetChunkChars: targetChars,
                  maxChunkChars: maxChars,
                  overlapChars: overlapChars,
                ),
              )
            : _extractOwnedFdInRust(
                libPath: libPath,
                fd: fd,
                locator: locatorStr,
                documentId: docId,
                fileName: fileName,
                mimeType: mimeType,
                previousHash: previousHash,
                hasIndexedChunks: hasIndexedChunks,
                maxBytes: maxBytes,
                targetChunkChars: targetChars,
                maxChunkChars: maxChars,
                overlapChars: overlapChars,
              );
        if (fdOutcome != null) {
          return fdOutcome;
        }
      }
    }

    // Fast path for native desktop files handled by pure-Dart parsers (TXT, MD, CSV, DOCX, PPTX, XLSX, EPUB):
    // stream-hash & parse inside a single worker isolate; if embedded images were found and OCR is enabled,
    // run offline OCR on those images on the caller before chunking.
    final canUseDirectNativeIo =
        useIsolate &&
        !parser.runsInDedicatedWorker &&
        fileSystem is DesktopFileSystemAdapter &&
        document.locator.kind == DocumentLocatorKind.nativePath;

    if (canUseDirectNativeIo) {
      final path = document.locator.rawValue;
      final documentId = document.id;
      final fileName = document.fileName;
      final mimeType = document.mimeType;
      final previousHash = forceReindex ? null : document.contentHash;
      final targetChars = chunkingConfig.targetChunkChars;
      final maxChars = chunkingConfig.maxChunkChars;
      final overlapChars = chunkingConfig.overlapChars;

      if (!canOcrEmbeddedImages) {
        return Isolate.run(
          () => _extractNativePathInWorker(
            path: path,
            documentId: documentId,
            fileName: fileName,
            mimeType: mimeType,
            previousHash: previousHash,
            hasIndexedChunks: hasIndexedChunks,
            maxBytes: maxBytes,
            targetChunkChars: targetChars,
            maxChunkChars: maxChars,
            overlapChars: overlapChars,
          ),
        );
      }

      final parseResult = await Isolate.run(
        () => _parseNativePathInWorker(
          path: path,
          fileName: fileName,
          mimeType: mimeType,
          previousHash: previousHash,
          hasIndexedChunks: hasIndexedChunks,
          maxBytes: maxBytes,
        ),
      );
      if (parseResult.earlyOutcome != null) {
        return parseResult.earlyOutcome!;
      }
      final enriched = await _enrichWithEmbeddedImageOcr(
        parseResult.extracted!,
        ocrEngine: parserRegistry.ocrEngine!,
        ocrConfig: parserRegistry.ocrConfig,
      );
      return _chunkExtractedDocument(
        extracted: enriched,
        documentId: documentId,
        contentHash: parseResult.contentHash!,
        targetChunkChars: targetChars,
        maxChunkChars: maxChars,
        overlapChars: overlapChars,
      );
    }

    // Native desktop streaming fast-path for PDFs: stream-hash on a worker isolate
    // without loading up to 250 MB into the Dart heap, then open directly from disk
    // via PDFium's dedicated native worker (`openPdfFile`).
    final canUseDirectNativePdf =
        parser.id == 'pdf' && fileSystem is DesktopFileSystemAdapter && document.locator.kind == DocumentLocatorKind.nativePath;

    if (canUseDirectNativePdf) {
      final path = document.locator.rawValue;
      final previousHash = forceReindex ? null : document.contentHash;
      final hashResult = useIsolate
          ? await Isolate.run(
              () => _hashNativeFileOnly(
                path: path,
                previousHash: previousHash,
                hasIndexedChunks: hasIndexedChunks,
                maxBytes: maxBytes,
                verifyPdfHeader: true,
              ),
            )
          : await _hashNativeFileOnly(
              path: path,
              previousHash: previousHash,
              hasIndexedChunks: hasIndexedChunks,
              maxBytes: maxBytes,
              verifyPdfHeader: true,
            );
      if (hashResult.earlyOutcome != null) {
        return hashResult.earlyOutcome!;
      }

      final contentHash = hashResult.contentHash!;
      final fileSize = hashResult.fileSize!;
      if (fileSize == 0) {
        return DocumentExtractionOutcome(
          kind: DocumentExtractionOutcomeKind.skipped,
          contentHash: contentHash,
          message: 'File contains no extractable text.',
        );
      }

      try {
        final extracted = await parser.parse(
          DocumentParseInput(
            bytes: Uint8List(0),
            fileName: document.fileName,
            mimeType: document.mimeType,
            locator: document.locator.rawValue,
            maxBytes: maxBytes,
            filePath: path,
            fileSizeBytes: fileSize,
          ),
        );
        return _chunkExtractedDocument(
          extracted: extracted,
          documentId: document.id,
          contentHash: contentHash,
          targetChunkChars: chunkingConfig.targetChunkChars,
          maxChunkChars: chunkingConfig.maxChunkChars,
          overlapChars: chunkingConfig.overlapChars,
        );
      } on DocumentParseException catch (e) {
        return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, contentHash: contentHash, message: e.message);
      } catch (e) {
        return DocumentExtractionOutcome(
          kind: DocumentExtractionOutcomeKind.failed,
          contentHash: contentHash,
          message: 'Parsing error: $e',
        );
      }
    }

    // Native desktop fast-hash path for dedicated-worker parsers (e.g. Image OCR):
    // hash & read bytes in a worker isolate, then parse on the dedicated worker.
    final Uint8List bytes;
    final String contentHash;
    if (useIsolate &&
        parser.runsInDedicatedWorker &&
        fileSystem is DesktopFileSystemAdapter &&
        document.locator.kind == DocumentLocatorKind.nativePath) {
      final path = document.locator.rawValue;
      final previousHash = forceReindex ? null : document.contentHash;
      final readResult = await Isolate.run(
        () => _readAndHashNativeFile(path: path, previousHash: previousHash, hasIndexedChunks: hasIndexedChunks, maxBytes: maxBytes),
      );
      if (readResult.earlyOutcome != null) {
        return readResult.earlyOutcome!;
      }
      contentHash = readResult.contentHash!;
      bytes = readResult.bytes!;
    } else {
      // Platform-agnostic path (Android SAF streams or test fake IFileSystemAdapter):
      // stream bytes incrementally with SHA-256 accumulator + size guard.
      final digestSink = _SingleDigestSink();
      final hashInput = sha256.startChunkedConversion(digestSink);
      final bytesBuilder = BytesBuilder(copy: false);
      var totalRead = 0;

      try {
        await for (final chunk in fileSystem.openReadStream(document.locator)) {
          totalRead += chunk.length;
          if (maxBytes > 0 && totalRead > maxBytes) {
            hashInput.close();
            final limitMb = (maxBytes / (1024 * 1024)).toStringAsFixed(1);
            return DocumentExtractionOutcome(
              kind: DocumentExtractionOutcomeKind.skipped,
              message: 'Skipped: file exceeds the $limitMb MB indexing size limit.',
            );
          }
          hashInput.add(chunk);
          bytesBuilder.add(chunk);
        }
        hashInput.close();
      } on StorageAccessException catch (e) {
        return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, message: e.message);
      } catch (e) {
        return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, message: 'Failed to read document: $e');
      }

      contentHash = digestSink.digest.toString();
      if (hasIndexedChunks && document.contentHash == contentHash) {
        return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.unchanged, contentHash: contentHash);
      }
      bytes = bytesBuilder.takeBytes();
    }

    if (bytes.isEmpty) {
      return DocumentExtractionOutcome(
        kind: DocumentExtractionOutcomeKind.skipped,
        contentHash: contentHash,
        message: 'File contains no extractable text.',
      );
    }

    final documentId = document.id;
    final fileName = document.fileName;
    final mimeType = document.mimeType;
    final locatorRaw = document.locator.rawValue;
    final targetChars = chunkingConfig.targetChunkChars;
    final maxChars = chunkingConfig.maxChunkChars;
    final overlapChars = chunkingConfig.overlapChars;

    if (useIsolate && !parser.runsInDedicatedWorker) {
      if (!canOcrEmbeddedImages) {
        return Isolate.run(
          () => _parseAndChunkPureDartBytes(
            bytes: bytes,
            documentId: documentId,
            fileName: fileName,
            mimeType: mimeType,
            locatorRaw: locatorRaw,
            contentHash: contentHash,
            maxBytes: maxBytes,
            targetChunkChars: targetChars,
            maxChunkChars: maxChars,
            overlapChars: overlapChars,
          ),
        );
      }

      final parseResult = await Isolate.run(
        () => _parsePureDartBytesOnly(
          bytes: bytes,
          fileName: fileName,
          mimeType: mimeType,
          locatorRaw: locatorRaw,
          contentHash: contentHash,
          maxBytes: maxBytes,
        ),
      );
      if (parseResult.earlyOutcome != null) {
        return parseResult.earlyOutcome!;
      }
      final enriched = await _enrichWithEmbeddedImageOcr(
        parseResult.extracted!,
        ocrEngine: parserRegistry.ocrEngine!,
        ocrConfig: parserRegistry.ocrConfig,
      );
      return _chunkExtractedDocument(
        extracted: enriched,
        documentId: documentId,
        contentHash: contentHash,
        targetChunkChars: targetChars,
        maxChunkChars: maxChars,
        overlapChars: overlapChars,
      );
    }

    // Run async/dedicated-worker parser (PDFium, Image OCR) or synchronous in-process test parser.
    try {
      var extracted = await parser.parse(
        DocumentParseInput(bytes: bytes, fileName: fileName, mimeType: mimeType, locator: locatorRaw, maxBytes: maxBytes),
      );
      if (canOcrEmbeddedImages && extracted.embeddedImages.isNotEmpty) {
        extracted = await _enrichWithEmbeddedImageOcr(extracted, ocrEngine: parserRegistry.ocrEngine!, ocrConfig: parserRegistry.ocrConfig);
      }
      return _chunkExtractedDocument(
        extracted: extracted,
        documentId: documentId,
        contentHash: contentHash,
        targetChunkChars: targetChars,
        maxChunkChars: maxChars,
        overlapChars: overlapChars,
      );
    } on DocumentParseException catch (e) {
      return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, contentHash: contentHash, message: e.message);
    } catch (e) {
      return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, contentHash: contentHash, message: 'Parsing error: $e');
    }
  }
}

class _NativeReadHashResult {
  final DocumentExtractionOutcome? earlyOutcome;
  final String? contentHash;
  final Uint8List? bytes;
  final int? fileSize;

  const _NativeReadHashResult({this.earlyOutcome, this.contentHash, this.bytes, this.fileSize});
}

/// Streams a native file to compute its SHA-256 hash and enforce [maxBytes]
/// using O(1) memory, avoiding multi-hundred-megabyte heap copies for disk-streamable
/// parsers like PDFium.
Future<_NativeReadHashResult> _hashNativeFileOnly({
  required String path,
  required String? previousHash,
  required bool hasIndexedChunks,
  required int maxBytes,
  bool verifyPdfHeader = false,
}) async {
  final file = File(path);
  try {
    if (!await file.exists()) {
      return const _NativeReadHashResult(
        earlyOutcome: DocumentExtractionOutcome(
          kind: DocumentExtractionOutcomeKind.failed,
          message: 'Original file no longer exists at its stored path.',
        ),
      );
    }

    final stat = await file.stat();
    if (maxBytes > 0 && stat.size > maxBytes) {
      final limitMb = (maxBytes / (1024 * 1024)).toStringAsFixed(1);
      return _NativeReadHashResult(
        earlyOutcome: DocumentExtractionOutcome(
          kind: DocumentExtractionOutcomeKind.skipped,
          message: 'Skipped: file exceeds the $limitMb MB indexing size limit.',
        ),
      );
    }

    final digestSink = _SingleDigestSink();
    final hashInput = sha256.startChunkedConversion(digestSink);
    final headerProbe = <int>[];
    var totalRead = 0;

    await for (final chunk in file.openRead()) {
      totalRead += chunk.length;
      if (maxBytes > 0 && totalRead > maxBytes) {
        hashInput.close();
        final limitMb = (maxBytes / (1024 * 1024)).toStringAsFixed(1);
        return _NativeReadHashResult(
          earlyOutcome: DocumentExtractionOutcome(
            kind: DocumentExtractionOutcomeKind.skipped,
            message: 'Skipped: file exceeds the $limitMb MB indexing size limit.',
          ),
        );
      }
      if (verifyPdfHeader && headerProbe.length < 1024) {
        final take = (1024 - headerProbe.length).clamp(0, chunk.length);
        headerProbe.addAll(chunk.sublist(0, take));
      }
      hashInput.add(chunk);
    }
    hashInput.close();

    final contentHash = digestSink.digest.toString();
    if (hasIndexedChunks && previousHash != null && previousHash == contentHash) {
      return _NativeReadHashResult(
        earlyOutcome: DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.unchanged, contentHash: contentHash),
      );
    }

    if (verifyPdfHeader && totalRead > 0 && !_probeHasPdfHeader(headerProbe)) {
      return _NativeReadHashResult(
        earlyOutcome: DocumentExtractionOutcome(
          kind: DocumentExtractionOutcomeKind.failed,
          contentHash: contentHash,
          message: 'File does not contain a valid PDF header.',
        ),
      );
    }

    return _NativeReadHashResult(contentHash: contentHash, fileSize: totalRead);
  } on FileSystemException catch (e) {
    return _NativeReadHashResult(
      earlyOutcome: DocumentExtractionOutcome(
        kind: DocumentExtractionOutcomeKind.failed,
        message: 'Unable to read original file: ${e.message}',
      ),
    );
  } catch (e) {
    return _NativeReadHashResult(
      earlyOutcome: DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, message: 'Unexpected error reading file: $e'),
    );
  }
}

bool _probeHasPdfHeader(List<int> bytes) {
  if (bytes.length < 5) return false;
  final limit = bytes.length - 5;
  for (var i = 0; i <= limit; i++) {
    if (bytes[i] == 0x25 && bytes[i + 1] == 0x50 && bytes[i + 2] == 0x44 && bytes[i + 3] == 0x46 && bytes[i + 4] == 0x2D) {
      return true;
    }
  }
  return false;
}

Future<_NativeReadHashResult> _readAndHashNativeFile({
  required String path,
  required String? previousHash,
  required bool hasIndexedChunks,
  required int maxBytes,
}) async {
  final file = File(path);
  try {
    if (!await file.exists()) {
      return const _NativeReadHashResult(
        earlyOutcome: DocumentExtractionOutcome(
          kind: DocumentExtractionOutcomeKind.failed,
          message: 'Original file no longer exists at its stored path.',
        ),
      );
    }

    final stat = await file.stat();
    if (maxBytes > 0 && stat.size > maxBytes) {
      final limitMb = (maxBytes / (1024 * 1024)).toStringAsFixed(1);
      return _NativeReadHashResult(
        earlyOutcome: DocumentExtractionOutcome(
          kind: DocumentExtractionOutcomeKind.skipped,
          message: 'Skipped: file exceeds the $limitMb MB indexing size limit.',
        ),
      );
    }

    final digestSink = _SingleDigestSink();
    final hashInput = sha256.startChunkedConversion(digestSink);
    final bytesBuilder = BytesBuilder(copy: false);
    var totalRead = 0;

    await for (final chunk in file.openRead()) {
      totalRead += chunk.length;
      if (maxBytes > 0 && totalRead > maxBytes) {
        hashInput.close();
        final limitMb = (maxBytes / (1024 * 1024)).toStringAsFixed(1);
        return _NativeReadHashResult(
          earlyOutcome: DocumentExtractionOutcome(
            kind: DocumentExtractionOutcomeKind.skipped,
            message: 'Skipped: file exceeds the $limitMb MB indexing size limit.',
          ),
        );
      }
      hashInput.add(chunk);
      bytesBuilder.add(chunk);
    }
    hashInput.close();

    final contentHash = digestSink.digest.toString();
    if (hasIndexedChunks && previousHash != null && previousHash == contentHash) {
      return _NativeReadHashResult(
        earlyOutcome: DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.unchanged, contentHash: contentHash),
      );
    }

    return _NativeReadHashResult(contentHash: contentHash, bytes: bytesBuilder.takeBytes());
  } on FileSystemException catch (e) {
    return _NativeReadHashResult(
      earlyOutcome: DocumentExtractionOutcome(
        kind: DocumentExtractionOutcomeKind.failed,
        message: 'Unable to read original file: ${e.message}',
      ),
    );
  } catch (e) {
    return _NativeReadHashResult(
      earlyOutcome: DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, message: 'Unexpected error reading file: $e'),
    );
  }
}

Future<DocumentExtractionOutcome> _extractNativePathInWorker({
  required String path,
  required String documentId,
  required String fileName,
  required String mimeType,
  required String? previousHash,
  required bool hasIndexedChunks,
  required int maxBytes,
  required int targetChunkChars,
  required int maxChunkChars,
  required int overlapChars,
}) async {
  final readResult = await _readAndHashNativeFile(
    path: path,
    previousHash: previousHash,
    hasIndexedChunks: hasIndexedChunks,
    maxBytes: maxBytes,
  );
  if (readResult.earlyOutcome != null) {
    return readResult.earlyOutcome!;
  }

  return _parseAndChunkPureDartBytes(
    bytes: readResult.bytes!,
    documentId: documentId,
    fileName: fileName,
    mimeType: mimeType,
    locatorRaw: path,
    contentHash: readResult.contentHash!,
    maxBytes: maxBytes,
    targetChunkChars: targetChunkChars,
    maxChunkChars: maxChunkChars,
    overlapChars: overlapChars,
  );
}

DocumentExtractionOutcome _parseAndChunkPureDartBytes({
  required Uint8List bytes,
  required String documentId,
  required String fileName,
  required String mimeType,
  required String locatorRaw,
  required String contentHash,
  required int maxBytes,
  required int targetChunkChars,
  required int maxChunkChars,
  required int overlapChars,
}) {
  const pureDartRegistry = DocumentParserRegistry([
    DocxDocumentParser(),
    XlsxDocumentParser(),
    PptxDocumentParser(),
    EpubDocumentParser(),
    MarkdownDocumentParser(),
    CsvDocumentParser(),
    CodeDocumentParser(),
    TxtDocumentParser(),
  ]);
  final parser = pureDartRegistry.resolve(fileName: fileName, mimeType: mimeType);
  if (parser == null) {
    return DocumentExtractionOutcome(
      kind: DocumentExtractionOutcomeKind.skipped,
      contentHash: contentHash,
      message: 'Unsupported file format.',
    );
  }

  try {
    final extracted = parser.parse(
      DocumentParseInput(bytes: bytes, fileName: fileName, mimeType: mimeType, locator: locatorRaw, maxBytes: maxBytes),
    );
    if (extracted is Future<ExtractedDocument>) {
      throw StateError('Pure-Dart worker isolate invoked an async parser (${parser.id}).');
    }
    return _chunkExtractedDocument(
      extracted: extracted,
      documentId: documentId,
      contentHash: contentHash,
      targetChunkChars: targetChunkChars,
      maxChunkChars: maxChunkChars,
      overlapChars: overlapChars,
    );
  } on DocumentParseException catch (e) {
    return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, contentHash: contentHash, message: e.message);
  } catch (e) {
    return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, contentHash: contentHash, message: 'Parsing error: $e');
  }
}

class _IsolateParseResult {
  final DocumentExtractionOutcome? earlyOutcome;
  final ExtractedDocument? extracted;
  final String? contentHash;

  const _IsolateParseResult({this.earlyOutcome, this.extracted, this.contentHash});
}

Future<_IsolateParseResult> _parseNativePathInWorker({
  required String path,
  required String fileName,
  required String mimeType,
  required String? previousHash,
  required bool hasIndexedChunks,
  required int maxBytes,
}) async {
  final readResult = await _readAndHashNativeFile(
    path: path,
    previousHash: previousHash,
    hasIndexedChunks: hasIndexedChunks,
    maxBytes: maxBytes,
  );
  if (readResult.earlyOutcome != null) {
    return _IsolateParseResult(earlyOutcome: readResult.earlyOutcome);
  }
  return _parsePureDartBytesOnly(
    bytes: readResult.bytes!,
    fileName: fileName,
    mimeType: mimeType,
    locatorRaw: path,
    contentHash: readResult.contentHash!,
    maxBytes: maxBytes,
  );
}

_IsolateParseResult _parsePureDartBytesOnly({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
  required String locatorRaw,
  required String contentHash,
  required int maxBytes,
}) {
  const pureDartRegistry = DocumentParserRegistry([
    DocxDocumentParser(),
    XlsxDocumentParser(),
    PptxDocumentParser(),
    EpubDocumentParser(),
    MarkdownDocumentParser(),
    CsvDocumentParser(),
    CodeDocumentParser(),
    TxtDocumentParser(),
  ]);
  final parser = pureDartRegistry.resolve(fileName: fileName, mimeType: mimeType);
  if (parser == null) {
    return _IsolateParseResult(
      earlyOutcome: DocumentExtractionOutcome(
        kind: DocumentExtractionOutcomeKind.skipped,
        contentHash: contentHash,
        message: 'Unsupported file format.',
      ),
    );
  }

  try {
    final extracted = parser.parse(
      DocumentParseInput(bytes: bytes, fileName: fileName, mimeType: mimeType, locator: locatorRaw, maxBytes: maxBytes),
    );
    if (extracted is Future<ExtractedDocument>) {
      throw StateError('Pure-Dart worker isolate invoked an async parser (${parser.id}).');
    }
    return _IsolateParseResult(extracted: extracted, contentHash: contentHash);
  } on DocumentParseException catch (e) {
    return _IsolateParseResult(
      earlyOutcome: DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, contentHash: contentHash, message: e.message),
    );
  } catch (e) {
    return _IsolateParseResult(
      earlyOutcome: DocumentExtractionOutcome(
        kind: DocumentExtractionOutcomeKind.failed,
        contentHash: contentHash,
        message: 'Parsing error: $e',
      ),
    );
  }
}

/// Runs offline OCR over any [ExtractedDocument.embeddedImages] discovered inside
/// rich container documents (`DOCX`, `PPTX`, `XLSX`, `EPUB`) and appends the
/// recognized blocks with accurate offsets and source metadata.
Future<ExtractedDocument> _enrichWithEmbeddedImageOcr(
  ExtractedDocument document, {
  required IOcrEngine ocrEngine,
  required OcrConfig ocrConfig,
}) async {
  if (document.embeddedImages.isEmpty || !ocrConfig.enabled || !ocrConfig.ocrEmbeddedImages) {
    return document;
  }

  final maxImages = ocrConfig.maxEmbeddedImagesPerDocument;
  final imagesToProcess = (maxImages > 0 && document.embeddedImages.length > maxImages)
      ? document.embeddedImages.take(maxImages).toList()
      : document.embeddedImages;

  final rawBuffer = StringBuffer(document.rawText);
  final blocks = List<ExtractedBlock>.of(document.blocks);
  var ocrImageSuccessCount = 0;
  var ocrImageFailCount = 0;
  String? firstOcrError;

  for (var imgIdx = 0; imgIdx < imagesToProcess.length; imgIdx++) {
    final img = imagesToProcess[imgIdx];
    try {
      final ocrResult = await ocrEngine.recognize(
        OcrImageInput.encoded(
          bytes: img.bytes,
          sourceName: img.sourceName,
          mimeType: img.mimeType,
          width: img.width > 0 ? img.width : null,
          height: img.height > 0 ? img.height : null,
        ),
        languages: ocrConfig.effectiveLanguages,
      );
      if (ocrResult.isEmpty) continue;

      var addedForThisImage = false;
      for (var bIdx = 0; bIdx < ocrResult.blocks.length; bIdx++) {
        final ocrBlock = ocrResult.blocks[bIdx];
        final cleaned = ocrBlock.text.trim();
        if (cleaned.isEmpty) continue;

        addedForThisImage = true;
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
            heading: img.heading,
            pageNumber: img.pageNumber,
            locationMetadata: {
              ...img.locationMetadata,
              'isOcr': true,
              'ocrSource': 'embedded_media',
              'embeddedImageIndex': imgIdx,
              'ocrBlockIndex': bIdx,
              'ocrEngine': ocrResult.engineName,
              'ocrLanguage': ocrResult.languageCode,
              'imageWidth': ocrResult.imageWidth,
              'imageHeight': ocrResult.imageHeight,
              'ocrBbox': ocrBlock.boundingBox.toJson(),
              if (ocrBlock.words.isNotEmpty)
                'ocrWords': [for (final w in ocrBlock.words.take(ImageOcrDocumentParser.maxWordsStoredPerBlock)) w.toCompactJson()],
            },
          ),
        );
      }
      if (addedForThisImage) {
        ocrImageSuccessCount += 1;
      }
    } on OcrException catch (e) {
      ocrImageFailCount += 1;
      firstOcrError ??= e.message;
      Log.w('Embedded image OCR skipped for ${img.sourceName}: ${e.message}');
    } catch (e) {
      ocrImageFailCount += 1;
      firstOcrError ??= e.toString();
      Log.w('Embedded image OCR failed for ${img.sourceName}: $e');
    }
  }

  return ExtractedDocument(
    rawText: rawBuffer.toString(),
    format: document.format,
    encoding: document.encoding,
    title: document.title,
    metadata: {
      ...document.metadata,
      'embeddedImagesOcrCount': ocrImageSuccessCount,
      if (ocrImageFailCount > 0) 'embeddedImagesOcrFailedCount': ocrImageFailCount,
      'ocrError': ?firstOcrError,
    },
    blocks: blocks,
    embeddedImages: const [],
  );
}

DocumentExtractionOutcome _chunkExtractedDocument({
  required ExtractedDocument extracted,
  required String documentId,
  required String contentHash,
  required int targetChunkChars,
  required int maxChunkChars,
  required int overlapChars,
}) {
  final chunker = StructureAwareChunker(
    config: ChunkingConfig(targetChunkChars: targetChunkChars, maxChunkChars: maxChunkChars, overlapChars: overlapChars),
  );
  final chunks = chunker.chunk(documentId: documentId, document: extracted);
  if (chunks.isEmpty) {
    if (extracted.metadata['ocrDisabled'] == true) {
      return DocumentExtractionOutcome(
        kind: DocumentExtractionOutcomeKind.skipped,
        contentHash: contentHash,
        message: 'Offline OCR is disabled in Settings.',
      );
    }
    final isScannedPdf = extracted.format == 'pdf' && extracted.metadata['isScannedOnly'] == true;
    final ocrError = extracted.metadata['ocrError'] as String?;
    final message = isScannedPdf
        ? (ocrError != null ? 'Scanned PDF could not be OCR-indexed: $ocrError' : 'Scanned PDF contains no extractable text layer.')
        : (extracted.format == 'image' ? 'No readable text detected in image.' : 'File contains no extractable text.');
    return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.skipped, contentHash: contentHash, message: message);
  }

  return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.indexed, contentHash: contentHash, chunks: chunks);
}

class _SingleDigestSink implements Sink<Digest> {
  Digest? _digest;

  Digest get digest {
    final value = _digest;
    if (value == null) throw StateError('SHA-256 digest was not finalized.');
    return value;
  }

  @override
  void add(Digest data) {
    _digest = data;
  }

  @override
  void close() {}
}

Future<DocumentExtractionOutcome> _streamExtractNativeTextFile({
  required String path,
  required String documentId,
  required String fileName,
  required String mimeType,
  required String parserId,
  required String? previousHash,
  required bool hasIndexedChunks,
  required int maxBytes,
  required int targetChunkChars,
  required int maxChunkChars,
  required int overlapChars,
}) async {
  final file = File(path);
  try {
    if (!await file.exists()) {
      return const DocumentExtractionOutcome(
        kind: DocumentExtractionOutcomeKind.failed,
        message: 'Original file no longer exists at its stored path.',
      );
    }
    return await _streamExtractByteStreamText(
      byteStream: file.openRead(),
      documentId: documentId,
      fileName: fileName,
      mimeType: mimeType,
      parserId: parserId,
      previousHash: previousHash,
      hasIndexedChunks: hasIndexedChunks,
      maxBytes: maxBytes,
      targetChunkChars: targetChunkChars,
      maxChunkChars: maxChunkChars,
      overlapChars: overlapChars,
    );
  } on FileSystemException catch (e) {
    return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, message: 'Unable to read original file: ${e.message}');
  } catch (e) {
    return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, message: 'Unexpected error reading file: $e');
  }
}

/// Streams a large plain-text, Markdown, or CSV byte stream incrementally with
/// O(1) read buffering, computing SHA-256 and emitting bounded [DocumentChunk]s
/// line-by-line while preserving exact character offsets and line numbers.
Future<DocumentExtractionOutcome> _streamExtractByteStreamText({
  required Stream<List<int>> byteStream,
  required String documentId,
  required String fileName,
  required String mimeType,
  required String parserId,
  required String? previousHash,
  required bool hasIndexedChunks,
  required int maxBytes,
  required int targetChunkChars,
  required int maxChunkChars,
  required int overlapChars,
}) async {
  final digestSink = _SingleDigestSink();
  final hashInput = sha256.startChunkedConversion(digestSink);
  final probe = <int>[];
  var binaryChecked = false;
  var totalRead = 0;

  final chunks = <DocumentChunk>[];
  final buffer = StringBuffer();
  var chunkStartOffset = 0;
  var chunkStartLine = 1;
  var currentCharOffset = 0;
  var currentLine = 1;
  String? currentHeading;
  List<String>? csvHeaders;
  final isCsv = parserId == 'csv';
  final isMarkdown = parserId == 'markdown';
  final csvDelimiter = (fileName.toLowerCase().endsWith('.tsv') || mimeType.toLowerCase() == 'text/tab-separated-values') ? '\t' : ',';
  final headingPattern = RegExp(r'^\s{0,3}(#{1,6})\s+(.+?)\s*#*\s*$');
  var pendingLine = '';

  void flushChunk({required int endOffset, required int endLine}) {
    final text = buffer.toString().trim();
    if (text.isEmpty) {
      buffer.clear();
      return;
    }
    final chunkIdx = chunks.length;
    final meta = <String, Object?>{
      'kind': isCsv ? 'csv' : (isMarkdown ? 'markdown' : 'txt'),
      'lineStart': chunkStartLine,
      'lineEnd': endLine,
      if (isCsv && csvHeaders != null && csvHeaders!.isNotEmpty) 'headers': csvHeaders!.take(32).toList(),
      'streamed': true,
    };
    chunks.add(
      DocumentChunk(
        id: '${documentId}_c$chunkIdx',
        documentId: documentId,
        chunkIndex: chunkIdx,
        extractedText: text,
        heading: currentHeading,
        startOffset: chunkStartOffset,
        endOffset: endOffset,
        locationMetadata: jsonEncode(meta),
      ),
    );
    buffer.clear();
    if (overlapChars > 0 && text.length > overlapChars) {
      final tail = text.substring(text.length - overlapChars).trimLeft();
      if (tail.isNotEmpty && tail.length < targetChunkChars) {
        buffer.write(tail);
      }
    }
  }

  void processLine(String rawLine, int lineRawLen) {
    final lineStart = currentCharOffset;
    final lineEnd = currentCharOffset + lineRawLen;
    final cleanLine = rawLine.replaceAll('\r', '');
    final trimmed = cleanLine.trim();

    if (isCsv && csvHeaders == null && trimmed.isNotEmpty) {
      csvHeaders = cleanLine.split(csvDelimiter).map((c) => c.trim().replaceAll('"', '')).toList();
      currentCharOffset = lineEnd;
      currentLine += 1;
      return;
    }

    if (isMarkdown) {
      final hMatch = headingPattern.firstMatch(cleanLine);
      if (hMatch != null) {
        if (buffer.isNotEmpty) {
          flushChunk(endOffset: lineStart, endLine: currentLine > 1 ? currentLine - 1 : 1);
        }
        currentHeading = hMatch.group(2)?.trim();
        chunkStartOffset = lineStart;
        chunkStartLine = currentLine;
      }
    }

    String formattedLine = trimmed;
    if (isCsv && trimmed.isNotEmpty && csvHeaders != null && csvHeaders!.isNotEmpty) {
      final cells = cleanLine.split(csvDelimiter);
      final parts = <String>[];
      for (var col = 0; col < cells.length; col++) {
        final cell = cells[col].trim().replaceAll('"', '');
        if (cell.isEmpty) continue;
        final header = col < csvHeaders!.length && csvHeaders![col].isNotEmpty ? csvHeaders![col] : 'Column ${col + 1}';
        parts.add('$header: $cell');
      }
      formattedLine = parts.join(' | ');
    }

    if (formattedLine.isNotEmpty) {
      if (buffer.isEmpty) {
        chunkStartOffset = lineStart;
        chunkStartLine = currentLine;
      } else {
        buffer.write('\n');
      }

      // Split oversized single lines safely so no chunk exceeds maxChunkChars.
      if (formattedLine.length > maxChunkChars) {
        var pos = 0;
        while (pos < formattedLine.length) {
          final take = (pos + targetChunkChars <= formattedLine.length) ? targetChunkChars : (formattedLine.length - pos);
          if (buffer.isNotEmpty && buffer.length + take > maxChunkChars) {
            flushChunk(endOffset: lineStart + pos, endLine: currentLine);
            chunkStartOffset = lineStart + pos;
            chunkStartLine = currentLine;
          }
          buffer.write(formattedLine.substring(pos, pos + take));
          pos += take;
          if (buffer.length >= targetChunkChars) {
            flushChunk(endOffset: lineStart + pos, endLine: currentLine);
            chunkStartOffset = lineStart + pos;
            chunkStartLine = currentLine;
          }
        }
      } else {
        if (buffer.length + formattedLine.length > maxChunkChars && buffer.isNotEmpty) {
          flushChunk(endOffset: lineStart, endLine: currentLine > 1 ? currentLine - 1 : 1);
          chunkStartOffset = lineStart;
          chunkStartLine = currentLine;
        }
        buffer.write(formattedLine);
        if (buffer.length >= targetChunkChars) {
          flushChunk(endOffset: lineEnd, endLine: currentLine);
        }
      }
    }

    currentCharOffset = lineEnd;
    currentLine += 1;
  }

  final utf8Chunks = <String>[];
  final utf8Decoder = const Utf8Decoder(allowMalformed: true);
  final stringSink = _StreamingStringSink(utf8Chunks.add);
  final byteSink = utf8Decoder.startChunkedConversion(stringSink);

  try {
    await for (final rawBytes in byteStream) {
      totalRead += rawBytes.length;
      if (maxBytes > 0 && totalRead > maxBytes) {
        hashInput.close();
        byteSink.close();
        final limitMb = (maxBytes / (1024 * 1024)).toStringAsFixed(1);
        return DocumentExtractionOutcome(
          kind: DocumentExtractionOutcomeKind.skipped,
          message: 'Skipped: file exceeds the $limitMb MB indexing size limit.',
        );
      }

      hashInput.add(rawBytes);

      if (!binaryChecked) {
        final need = 8192 - probe.length;
        if (need > 0) {
          probe.addAll(rawBytes.length <= need ? rawBytes : rawBytes.sublist(0, need));
        }
        if (probe.length >= 8192) {
          binaryChecked = true;
          if (_looksLikeBinarySample(probe)) {
            hashInput.close();
            byteSink.close();
            return const DocumentExtractionOutcome(
              kind: DocumentExtractionOutcomeKind.failed,
              message: 'File appears to be binary rather than plain text.',
            );
          }
        }
      }

      // Strip UTF-8 BOM on very first bytes if present.
      var slice = rawBytes;
      if (totalRead == rawBytes.length && slice.length >= 3 && slice[0] == 0xEF && slice[1] == 0xBB && slice[2] == 0xBF) {
        slice = slice.sublist(3);
      }

      utf8Chunks.clear();
      byteSink.add(slice);
      for (final decodedPart in utf8Chunks) {
        final combined = pendingLine.isEmpty ? decodedPart : '$pendingLine$decodedPart';
        var start = 0;
        var nl = combined.indexOf('\n');
        while (nl != -1) {
          final line = combined.substring(start, nl);
          processLine(line, (nl - start) + 1);
          start = nl + 1;
          nl = combined.indexOf('\n', start);
        }
        pendingLine = combined.substring(start);
      }
    }

    hashInput.close();
    utf8Chunks.clear();
    byteSink.close();
    for (final decodedPart in utf8Chunks) {
      pendingLine += decodedPart;
    }

    if (!binaryChecked && probe.isNotEmpty && _looksLikeBinarySample(probe)) {
      return const DocumentExtractionOutcome(
        kind: DocumentExtractionOutcomeKind.failed,
        message: 'File appears to be binary rather than plain text.',
      );
    }

    final contentHash = digestSink.digest.toString();
    if (hasIndexedChunks && previousHash != null && previousHash == contentHash) {
      return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.unchanged, contentHash: contentHash);
    }

    if (totalRead == 0) {
      return DocumentExtractionOutcome(
        kind: DocumentExtractionOutcomeKind.skipped,
        contentHash: contentHash,
        message: 'File contains no extractable text.',
      );
    }

    if (pendingLine.isNotEmpty) {
      processLine(pendingLine, pendingLine.length);
    }
    if (buffer.isNotEmpty) {
      flushChunk(endOffset: currentCharOffset, endLine: currentLine > 1 ? currentLine - 1 : 1);
    }

    if (chunks.isEmpty) {
      return DocumentExtractionOutcome(
        kind: DocumentExtractionOutcomeKind.skipped,
        contentHash: contentHash,
        message: 'File contains no extractable text.',
      );
    }

    return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.indexed, contentHash: contentHash, chunks: chunks);
  } on StorageAccessException catch (e) {
    return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, message: e.message);
  } catch (e) {
    return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, message: 'Failed to read document: $e');
  }
}

bool _looksLikeBinarySample(List<int> sample) {
  if (sample.isEmpty) return false;
  var controlBytes = 0;
  for (var i = 0; i < sample.length; i++) {
    final b = sample[i];
    if (b == 0x00) return true;
    if (b < 0x20 && b != 0x09 && b != 0x0A && b != 0x0D && b != 0x0C) {
      controlBytes += 1;
    }
  }
  return controlBytes / sample.length > 0.10;
}

class _StreamingStringSink extends StringConversionSinkBase {
  final void Function(String chunk) _onChunk;

  _StreamingStringSink(this._onChunk);

  @override
  void add(String str) {
    if (str.isNotEmpty) _onChunk(str);
  }

  @override
  void addSlice(String str, int start, int end, bool isLast) {
    if (end > start) _onChunk(str.substring(start, end));
  }

  @override
  void close() {}
}

DocumentExtractionOutcome? _extractNativePathInRust({
  required String libPath,
  required String path,
  required String documentId,
  required String fileName,
  required String mimeType,
  required String? previousHash,
  required bool hasIndexedChunks,
  required int maxBytes,
  required int targetChunkChars,
  required int maxChunkChars,
  required int overlapChars,
}) {
  final engine = FolioRustEngine.tryLoad(overridePath: libPath);
  if (engine == null) return null;
  try {
    final extract = FolioRustExtract(engine);
    final outcome = extract.extractPath(
      path,
      RustExtractionRequest(
        documentId: documentId,
        fileName: fileName,
        mimeType: mimeType,
        locator: path,
        previousHash: previousHash,
        hasIndexedChunks: hasIndexedChunks,
        maxBytes: maxBytes,
        targetChunkChars: targetChunkChars,
        maxChunkChars: maxChunkChars,
        overlapChars: overlapChars,
      ),
    );
    final kind = switch (outcome.kind) {
      'unchanged' => DocumentExtractionOutcomeKind.unchanged,
      'indexed' => DocumentExtractionOutcomeKind.indexed,
      'skipped' => DocumentExtractionOutcomeKind.skipped,
      _ => DocumentExtractionOutcomeKind.failed,
    };
    return DocumentExtractionOutcome(
      kind: kind,
      contentHash: outcome.contentHash,
      chunks: [
        for (final c in outcome.chunks)
          DocumentChunk(
            id: c.id,
            documentId: c.documentId,
            chunkIndex: c.chunkIndex,
            extractedText: c.extractedText,
            pageNumber: c.pageNumber,
            heading: c.heading,
            startOffset: c.startOffset,
            endOffset: c.endOffset,
            locationMetadata: c.locationMetadata,
          ),
      ],
      message: outcome.message,
    );
  } on RustFfiException catch (e) {
    return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, message: e.message);
  } catch (_) {
    return null;
  }
}

DocumentExtractionOutcome? _extractOwnedFdInRust({
  required String libPath,
  required int fd,
  required String locator,
  required String documentId,
  required String fileName,
  required String mimeType,
  required String? previousHash,
  required bool hasIndexedChunks,
  required int maxBytes,
  required int targetChunkChars,
  required int maxChunkChars,
  required int overlapChars,
}) {
  final engine = FolioRustEngine.tryLoad(overridePath: libPath);
  if (engine == null) return null;
  try {
    final extract = FolioRustExtract(engine);
    if (!extract.supportsOwnedFdExtraction) return null;
    final outcome = extract.extractOwnedFd(
      fd,
      RustExtractionRequest(
        documentId: documentId,
        fileName: fileName,
        mimeType: mimeType,
        locator: locator,
        previousHash: previousHash,
        hasIndexedChunks: hasIndexedChunks,
        maxBytes: maxBytes,
        targetChunkChars: targetChunkChars,
        maxChunkChars: maxChunkChars,
        overlapChars: overlapChars,
      ),
    );
    final kind = switch (outcome.kind) {
      'unchanged' => DocumentExtractionOutcomeKind.unchanged,
      'indexed' => DocumentExtractionOutcomeKind.indexed,
      'skipped' => DocumentExtractionOutcomeKind.skipped,
      _ => DocumentExtractionOutcomeKind.failed,
    };
    return DocumentExtractionOutcome(
      kind: kind,
      contentHash: outcome.contentHash,
      chunks: [
        for (final c in outcome.chunks)
          DocumentChunk(
            id: c.id,
            documentId: c.documentId,
            chunkIndex: c.chunkIndex,
            extractedText: c.extractedText,
            pageNumber: c.pageNumber,
            heading: c.heading,
            startOffset: c.startOffset,
            endOffset: c.endOffset,
            locationMetadata: c.locationMetadata,
          ),
      ],
      message: outcome.message,
    );
  } on RustFfiException catch (e) {
    return DocumentExtractionOutcome(kind: DocumentExtractionOutcomeKind.failed, message: e.message);
  } catch (_) {
    return null;
  }
}
