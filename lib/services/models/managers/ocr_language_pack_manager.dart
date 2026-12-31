import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:folio_agent/client/dio_client.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/domain/search/entities/search_mode.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:path/path.dart' as p;

/// Manages in-app installable offline Tesseract OCR language packs (`.traineddata`),
/// including Persian/Farsi (`fas`), Arabic (`ara`), English (`eng`), and offline
/// local `.traineddata` imports.
///
/// Never downloads any pack automatically; network requests occur ONLY when the
/// user explicitly taps Install in Models or Settings.
class OcrLanguagePackManager {
  static const String managedSourceLabel = 'FolioAgent in-app pack';

  final IModelRepository _modelRepository;
  final IFileSystemAdapter _fileSystem;
  final Future<Directory> Function() _storageRootProvider;
  final Dio Function()? _dioFactory;

  final StreamController<Map<String, ModelDownloadProgress>> _downloadController =
      StreamController<Map<String, ModelDownloadProgress>>.broadcast();
  final Map<String, ModelDownloadProgress> _downloads = {};
  final Map<String, CancelToken> _activeCancelTokens = {};
  final Set<String> _pauseRequestedIds = {};
  bool _disposed = false;

  OcrLanguagePackManager({
    required IModelRepository modelRepository,
    required IFileSystemAdapter fileSystem,
    required Future<Directory> Function() storageRootProvider,
    Dio Function()? dioFactory,
  }) : _modelRepository = modelRepository,
       _fileSystem = fileSystem,
       _storageRootProvider = storageRootProvider,
       _dioFactory = dioFactory;

  Map<String, ModelDownloadProgress> get currentDownloads => Map.unmodifiable(_downloads);

  Stream<Map<String, ModelDownloadProgress>> get downloadStreams => _downloadController.stream;

  /// Resolves `<storageRoot>/models/ocr/tessdata`, creating it when [create] is true.
  Future<Directory> resolveTessdataDirectory({bool create = false}) async {
    final root = await _storageRootProvider();
    final dir = Directory(p.join(root.path, 'models', 'ocr', 'tessdata'));
    if (create && !await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Lists all `.traineddata` packs currently stored in app-managed OCR storage
  /// plus any externally linked `.traineddata` packs registered in [_modelRepository].
  Future<List<OcrLanguagePack>> listManagedPacks() async {
    final byCode = <String, OcrLanguagePack>{};
    try {
      final dir = await resolveTessdataDirectory(create: false);
      if (await dir.exists()) {
        for (final pack in scanTessdataDirectory(dir, sourceLabel: managedSourceLabel)) {
          byCode[pack.code] = pack;
        }
      }
    } catch (_) {}

    try {
      final registered = await _modelRepository.getModels(role: ModelRole.ocr);
      for (final asset in registered) {
        if (asset.format != ModelFormat.traineddata) continue;
        if (asset.isAndroidSafModel) continue;
        final file = File(asset.modelPath);
        if (!await file.exists()) continue;
        final code = languageCodeForAsset(asset);
        byCode.putIfAbsent(
          code,
          () => OcrLanguagePack(
            code: code,
            displayName: OcrLanguageCatalog.displayNameFor(code),
            isInstalled: true,
            source: 'Linked local pack',
          ),
        );
      }
    } catch (_) {}
    return byCode.values.toList();
  }

  /// Returns a map of ISO-639-3 language code -> native file path for externally
  /// linked `.traineddata` packs registered via zero-copy local import.
  Future<Map<String, String>> listExternalTrainedDataPaths() async {
    final result = <String, String>{};
    try {
      final managedDir = await resolveTessdataDirectory(create: false);
      final managedRoot = p.normalize(managedDir.path);
      final registered = await _modelRepository.getModels(role: ModelRole.ocr);
      for (final asset in registered) {
        if (asset.format != ModelFormat.traineddata || asset.isAndroidSafModel) continue;
        final normalized = p.normalize(asset.modelPath);
        if (p.isWithin(managedRoot, normalized)) continue;
        if (await File(asset.modelPath).exists()) {
          result[languageCodeForAsset(asset)] = asset.modelPath;
        }
      }
    } catch (_) {}
    return result;
  }

  /// Scans [dir] for valid `.traineddata` files and returns sorted [OcrLanguagePack]s.
  static List<OcrLanguagePack> scanTessdataDirectory(Directory dir, {String sourceLabel = managedSourceLabel}) {
    if (!dir.existsSync()) return const [];
    final packs = <OcrLanguagePack>[];
    final seen = <String>{};
    try {
      for (final entity in dir.listSync(followLinks: true)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!name.toLowerCase().endsWith('.traineddata')) continue;
        final rawCode = name.substring(0, name.length - '.traineddata'.length).trim().toLowerCase();
        if (rawCode.isEmpty || rawCode == 'osd' || rawCode == 'equ') continue;
        final code = OcrLanguageCatalog.normalizeToIso3(rawCode);
        if (!seen.add(code)) continue;
        packs.add(
          OcrLanguagePack(code: code, displayName: OcrLanguageCatalog.displayNameFor(code), isInstalled: true, source: sourceLabel),
        );
      }
    } catch (_) {
      return const [];
    }
    return packs;
  }

  /// Downloads a user-specified `.traineddata` Tesseract OCR pack from a custom HTTP(S) URL.
  Future<ModelAsset?> downloadCustomUrlPack({
    required String url,
    String? languageCodeOverride,
    String? displayName,
    String? expectedSha256,
  }) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http') || uri.host.trim().isEmpty) {
      throw const ModelCompatibilityException('Enter a valid http:// or https:// .traineddata URL.');
    }
    if (uri.userInfo.isNotEmpty) {
      throw const ModelCompatibilityException('URL must not contain embedded credentials.');
    }
    final rawFile = uri.pathSegments.isNotEmpty ? Uri.decodeComponent(uri.pathSegments.last) : 'custom.traineddata';
    final rawCode = (languageCodeOverride != null && languageCodeOverride.trim().isNotEmpty)
        ? languageCodeOverride.trim()
        : rawFile.replaceAll(RegExp(r'\.traineddata$', caseSensitive: false), '');
    final langCode = OcrLanguageCatalog.normalizeToIso3(rawCode);
    if (langCode.isEmpty || langCode.contains('..') || langCode.contains('/') || langCode.contains('\\')) {
      throw const ModelCompatibilityException('Provide a valid ISO-639-3 OCR language code (e.g. fas, eng, ara).');
    }
    final label = (displayName != null && displayName.trim().isNotEmpty)
        ? displayName.trim()
        : '${OcrLanguageCatalog.displayNameFor(langCode)} OCR (Custom URL)';

    final entry = ModelCatalogEntry(
      id: 'ocr-tesseract-$langCode-custom',
      name: label,
      description: 'User-added offline Tesseract LSTM language pack.',
      role: ModelRole.ocr,
      format: ModelFormat.traineddata,
      architecture: 'tesseract-lstm-custom',
      quantization: 'LSTM',
      license: 'Custom',
      languagesSummary: '${OcrLanguageCatalog.displayNameFor(langCode)} ($langCode)',
      sizeBytes: 0,
      estimatedRamBytes: 64 * 1024 * 1024,
      maxSequenceLength: 0,
      recommendedProfile: SearchPerformanceProfile.balanced,
      downloadUrl: url.trim(),
      expectedSha256: expectedSha256?.trim().isEmpty == true ? null : expectedSha256?.trim().toLowerCase(),
      ocrLanguageCode: langCode,
    );
    return downloadCatalogPack(entry);
  }

  /// Downloads a curated Apache-2.0 `.traineddata` pack into app-managed `tessdata/`
  /// on explicit user request, supporting HTTP Range resume, pause/cancel, and
  /// binary header + SHA-256 verification.
  Future<ModelAsset?> downloadCatalogPack(ModelCatalogEntry entry) async {
    if (_disposed) return null;
    if (entry.role != ModelRole.ocr || entry.format != ModelFormat.traineddata) {
      throw ModelCompatibilityException('Catalog entry "${entry.name}" is not an offline OCR language pack.', modelId: entry.id);
    }
    if (_activeCancelTokens.containsKey(entry.id)) return null;

    final langCode = _resolveLanguageCode(entry);
    final tessdataDir = await resolveTessdataDirectory(create: true);
    final finalFile = File(p.join(tessdataDir.path, '$langCode.traineddata'));
    final partFile = File(p.join(tessdataDir.path, '${entry.id}.traineddata.part'));

    final cancelToken = CancelToken();
    _activeCancelTokens[entry.id] = cancelToken;
    _pauseRequestedIds.remove(entry.id);

    final existingPartial = await partFile.exists() ? await partFile.length() : 0;
    _updateDownload(
      ModelDownloadProgress(
        catalogId: entry.id,
        modelName: entry.name,
        status: ModelDownloadStatus.downloading,
        downloadedBytes: existingPartial,
        totalBytes: entry.sizeBytes,
        stageMessage: existingPartial > 0 ? 'Resuming OCR pack download...' : 'Downloading offline OCR pack...',
      ),
    );

    final dio =
        _dioFactory?.call() ?? DioClient.createDio(connectTimeout: const Duration(seconds: 30), receiveTimeout: const Duration(minutes: 5));

    try {
      await _downloadFileResumable(
        dio: dio,
        url: entry.downloadUrl,
        partFile: partFile,
        finalFile: finalFile,
        cancelToken: cancelToken,
        fallbackTotalBytes: entry.sizeBytes,
        onProgress: (received, total) {
          _updateDownload(
            ModelDownloadProgress(
              catalogId: entry.id,
              modelName: entry.name,
              status: ModelDownloadStatus.downloading,
              downloadedBytes: received,
              totalBytes: total > 0 ? total : entry.sizeBytes,
              stageMessage: 'Downloading ${OcrLanguageCatalog.displayNameFor(langCode)} OCR pack...',
            ),
          );
        },
      );

      _updateDownload(_downloads[entry.id]!.copyWith(status: ModelDownloadStatus.verifying, stageMessage: 'Verifying OCR pack...'));

      await _validateTrainedDataFile(finalFile, fileName: '$langCode.traineddata');
      final sha = await computeFileSha256(finalFile);
      if (entry.expectedSha256 != null && entry.expectedSha256!.trim().isNotEmpty) {
        if (sha.toLowerCase() != entry.expectedSha256!.trim().toLowerCase()) {
          await _safeDelete(finalFile);
          throw ModelCompatibilityException(
            'OCR pack "${entry.name}" failed SHA-256 verification.',
            modelId: entry.id,
            architecture: entry.architecture,
          );
        }
      }

      // Remove any previous DB record targeting the same `<langCode>.traineddata` path (e.g. Fast -> Best upgrade).
      await _removeReplacedPackRecords(targetPath: finalFile.path, keepId: entry.id);

      final actualSize = await finalFile.length();
      final asset = ModelAsset(
        id: entry.id,
        name: entry.name,
        role: ModelRole.ocr,
        format: ModelFormat.traineddata,
        modelPath: finalFile.path,
        modelSize: actualSize,
        modelArchitecture: entry.architecture,
        quantization: entry.quantization,
        license: entry.license,
        checksum: sha,
        downloadSource: entry.downloadUrl,
        queryPrefix: langCode, // Stores canonical ISO-639-3 code without requiring a DB schema bump.
        installedAt: DateTime.now().toUtc(),
      );
      await _modelRepository.upsertModel(asset);

      _updateDownload(
        ModelDownloadProgress(
          catalogId: entry.id,
          modelName: entry.name,
          status: ModelDownloadStatus.completed,
          downloadedBytes: actualSize,
          totalBytes: actualSize,
          stageMessage: 'Installed offline',
        ),
      );
      return asset;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        final wasPaused = _pauseRequestedIds.remove(entry.id);
        final partialSize = await partFile.exists() ? await partFile.length() : 0;
        if (wasPaused) {
          _updateDownload(
            ModelDownloadProgress(
              catalogId: entry.id,
              modelName: entry.name,
              status: ModelDownloadStatus.paused,
              downloadedBytes: partialSize,
              totalBytes: entry.sizeBytes,
              stageMessage: 'Download paused',
            ),
          );
        } else {
          await _safeDelete(partFile);
          _updateDownload(
            ModelDownloadProgress(
              catalogId: entry.id,
              modelName: entry.name,
              status: ModelDownloadStatus.cancelled,
              stageMessage: 'Download cancelled',
            ),
          );
        }
        return null;
      }
      final msg = e.error is UserFacingException ? (e.error! as UserFacingException).message : (e.message ?? 'OCR pack download failed.');
      _updateDownload(
        ModelDownloadProgress(
          catalogId: entry.id,
          modelName: entry.name,
          status: ModelDownloadStatus.failed,
          downloadedBytes: _downloads[entry.id]?.downloadedBytes ?? 0,
          totalBytes: entry.sizeBytes,
          errorMessage: msg,
        ),
      );
      throw ModelCompatibilityException('Could not download "${entry.name}": $msg', modelId: entry.id);
    } on ModelCompatibilityException catch (e) {
      _updateDownload(
        ModelDownloadProgress(catalogId: entry.id, modelName: entry.name, status: ModelDownloadStatus.failed, errorMessage: e.message),
      );
      rethrow;
    } catch (e, st) {
      Log.e('Unexpected error installing OCR pack ${entry.id}', error: e, stackTrace: st);
      _updateDownload(
        ModelDownloadProgress(catalogId: entry.id, modelName: entry.name, status: ModelDownloadStatus.failed, errorMessage: '$e'),
      );
      throw ModelCompatibilityException('Could not install "${entry.name}": $e', modelId: entry.id);
    } finally {
      _activeCancelTokens.remove(entry.id);
    }
  }

  /// Links a local `.traineddata` file completely offline in place without copying
  /// it into app-managed `tessdata/`.
  Future<ModelAsset> importLocalTrainedData({
    required DocumentLocator locator,
    required String fileName,
    String? languageCodeOverride,
  }) async {
    final trimmedName = fileName.trim();
    if (!trimmedName.toLowerCase().endsWith('.traineddata')) {
      throw const ModelCompatibilityException('Selected OCR pack must have a .traineddata file extension (e.g. fas.traineddata).');
    }

    final rawBase = languageCodeOverride?.trim().isNotEmpty == true
        ? languageCodeOverride!.trim().toLowerCase()
        : trimmedName.substring(0, trimmedName.length - '.traineddata'.length).trim().toLowerCase();
    final safeCode = OcrLanguageCatalog.normalizeToIso3(rawBase.replaceAll(RegExp(r'[^a-z0-9_]+'), ''));
    if (safeCode.isEmpty || safeCode.length > 16) {
      throw const ModelCompatibilityException('Could not determine a valid ISO language code from the .traineddata filename.');
    }

    final availability = await _fileSystem.checkFileAvailability(locator);
    if (availability != FileAvailabilityStatus.accessible) {
      throw StorageAccessException('Selected .traineddata file is not accessible.', locator: locator.rawValue);
    }

    try {
      final digestSink = _DigestSink();
      final shaConv = sha256.startChunkedConversion(digestSink);
      final leading = <int>[];
      var bytesRead = 0;
      await for (final chunk in _fileSystem.openReadStream(locator)) {
        if (leading.length < 32) {
          final take = (32 - leading.length).clamp(0, chunk.length);
          leading.addAll(chunk.sublist(0, take));
        }
        shaConv.add(chunk);
        bytesRead += chunk.length;
      }
      shaConv.close();

      if (bytesRead == 0) {
        throw const ModelCompatibilityException('Selected .traineddata file is empty.');
      }

      _validateTrainedDataHeader(leading, size: bytesRead, fileName: trimmedName);

      final modelId = 'local_ocr_$safeCode';
      await _removeReplacedPackRecords(targetPath: locator.rawValue, keepId: modelId, languageCode: safeCode);

      final displayLang = OcrLanguageCatalog.displayNameFor(safeCode);
      final asset = ModelAsset(
        id: modelId,
        name: '$displayLang OCR (Local import)',
        role: ModelRole.ocr,
        format: ModelFormat.traineddata,
        modelPath: locator.rawValue,
        modelSize: bytesRead,
        modelArchitecture: 'tesseract-lstm',
        quantization: 'TrainedData',
        license: 'Local import',
        checksum: digestSink.digest.toString().toLowerCase(),
        downloadSource: 'local_import',
        queryPrefix: safeCode,
        installedAt: DateTime.now().toUtc(),
      );
      await _modelRepository.upsertModel(asset);
      return asset;
    } catch (e) {
      if (e is ModelCompatibilityException || e is StorageAccessException) rethrow;
      throw ModelCompatibilityException('Failed to import .traineddata OCR pack: $e');
    }
  }

  /// Pauses an active OCR pack download, preserving `.part` for HTTP Range resume.
  void pauseDownload(String catalogId) {
    final token = _activeCancelTokens[catalogId];
    if (token == null || token.isCancelled) return;
    _pauseRequestedIds.add(catalogId);
    token.cancel('paused');
  }

  /// Cancels an active or paused OCR pack download and removes partial files.
  Future<void> cancelDownload(String catalogId) async {
    _pauseRequestedIds.remove(catalogId);
    final token = _activeCancelTokens[catalogId];
    if (token != null && !token.isCancelled) {
      token.cancel('cancelled');
    }
    final existing = _downloads[catalogId];
    if (existing != null) {
      _updateDownload(
        ModelDownloadProgress(
          catalogId: catalogId,
          modelName: existing.modelName,
          status: ModelDownloadStatus.cancelled,
          stageMessage: 'Cancelled',
        ),
      );
    }
    try {
      final dir = await resolveTessdataDirectory(create: false);
      await _safeDelete(File(p.join(dir.path, '$catalogId.traineddata.part')));
    } catch (_) {}
  }

  /// Deletes an installed in-app OCR language pack from DB and managed `tessdata/`.
  Future<void> deletePack(String modelId) async {
    final asset = await _modelRepository.getModelById(modelId);
    await _modelRepository.deleteModel(modelId);
    if (asset != null) {
      try {
        final dir = await resolveTessdataDirectory(create: false);
        final normalizedRoot = p.normalize(dir.path);
        final normalizedPath = p.normalize(asset.modelPath);
        if (p.isWithin(normalizedRoot, normalizedPath)) {
          await _safeDelete(File(asset.modelPath));
        }
      } catch (e) {
        Log.w('Could not remove OCR traineddata file for $modelId: $e');
      }
    }
  }

  /// Extracts canonical ISO-639-3 language code for an installed OCR [ModelAsset].
  static String languageCodeForAsset(ModelAsset asset) {
    if (asset.queryPrefix != null && asset.queryPrefix!.trim().isNotEmpty) {
      return OcrLanguageCatalog.normalizeToIso3(asset.queryPrefix!);
    }
    final base = p.basenameWithoutExtension(asset.modelPath);
    return OcrLanguageCatalog.normalizeToIso3(base);
  }

  static Future<String> computeFileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  static String _resolveLanguageCode(ModelCatalogEntry entry) {
    if (entry.ocrLanguageCode != null && entry.ocrLanguageCode!.trim().isNotEmpty) {
      return OcrLanguageCatalog.normalizeToIso3(entry.ocrLanguageCode!);
    }
    final fileName = Uri.tryParse(entry.downloadUrl)?.pathSegments.last ?? 'eng.traineddata';
    return OcrLanguageCatalog.normalizeToIso3(fileName.replaceAll(RegExp(r'\.traineddata$', caseSensitive: false), ''));
  }

  Future<void> _removeReplacedPackRecords({required String targetPath, required String keepId, String? languageCode}) async {
    final existing = await _modelRepository.getModels(role: ModelRole.ocr);
    final normalizedTarget = p.normalize(targetPath);
    for (final item in existing) {
      if (item.id == keepId || item.format != ModelFormat.traineddata) continue;
      final samePath = p.normalize(item.modelPath) == normalizedTarget;
      final sameLang = languageCode != null && languageCodeForAsset(item) == languageCode;
      if (samePath || sameLang) {
        await _modelRepository.deleteModel(item.id);
      }
    }
  }

  static void _validateTrainedDataHeader(List<int> header, {required int size, required String fileName}) {
    if (size < 64) {
      throw ModelCompatibilityException('File "$fileName" is too small ($size bytes) to be a valid Tesseract .traineddata pack.');
    }
    final ascii = latin1.decode(header, allowInvalid: true).trimLeft().toLowerCase();
    if (ascii.startsWith('<!doctype') || ascii.startsWith('<html') || ascii.startsWith('{')) {
      throw ModelCompatibilityException('File "$fileName" appears to be HTML/JSON rather than a binary Tesseract .traineddata pack.');
    }
    if (header.length >= 4 && header[0] == 0x47 && header[1] == 0x47 && header[2] == 0x55 && header[3] == 0x46) {
      throw const ModelCompatibilityException('This file is a GGUF Chat LLM, not a Tesseract .traineddata OCR pack.');
    }
  }

  static Future<void> _validateTrainedDataFile(File file, {required String fileName}) async {
    final size = await file.length();
    if (size < 64) {
      throw ModelCompatibilityException('File "$fileName" is too small ($size bytes) to be a valid Tesseract .traineddata pack.');
    }

    final raf = await file.open();
    try {
      final header = await raf.read(32);
      _validateTrainedDataHeader(header, size: size, fileName: fileName);
    } finally {
      await raf.close();
    }
  }

  Future<void> _downloadFileResumable({
    required Dio dio,
    required String url,
    required File partFile,
    required File finalFile,
    required CancelToken cancelToken,
    required int fallbackTotalBytes,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    var existingLength = await partFile.exists() ? await partFile.length() : 0;

    final response = await dio.get<ResponseBody>(
      url,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        headers: existingLength > 0 ? {'Range': 'bytes=$existingLength-'} : null,
        validateStatus: (status) => status != null && (status == 200 || status == 206),
      ),
    );

    final isPartial = response.statusCode == 206;
    if (!isPartial) {
      existingLength = 0;
    }
    final contentLen = int.tryParse(response.headers.value(Headers.contentLengthHeader) ?? '') ?? 0;
    final totalBytes = contentLen > 0 ? (existingLength + contentLen) : fallbackTotalBytes;
    final body = response.data;
    if (body == null) {
      throw const ModelCompatibilityException('Download response stream was empty.');
    }

    final sink = partFile.openWrite(mode: isPartial ? FileMode.append : FileMode.write);
    var received = existingLength;
    try {
      await for (final chunk in body.stream) {
        if (cancelToken.isCancelled) {
          throw DioException.requestCancelled(requestOptions: response.requestOptions, reason: cancelToken.cancelError?.error);
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, totalBytes);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    if (await finalFile.exists()) {
      await finalFile.delete();
    }
    await partFile.rename(finalFile.path);
  }

  Future<void> _safeDelete(File? file) async {
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  void _updateDownload(ModelDownloadProgress progress) {
    if (_disposed || _downloadController.isClosed) return;
    _downloads[progress.catalogId] = progress;
    _downloadController.add(Map.unmodifiable(_downloads));
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final token in _activeCancelTokens.values) {
      if (!token.isCancelled) token.cancel('disposed');
    }
    _activeCancelTokens.clear();
    await _downloadController.close();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? _digest;

  Digest get digest => _digest ?? Digest(const []);

  @override
  void add(Digest data) => _digest = data;

  @override
  void close() {}
}
