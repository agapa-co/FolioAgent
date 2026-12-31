import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:folio_agent/client/dio_client.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/models/inspectors/gguf_inspector.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// User-supplied request for importing a local Vision-Language OCR GGUF model
/// paired with its multimodal projector (`mmproj.gguf`) without copying files.
class LocalVlmOcrImportRequest {
  final String displayName;
  final DocumentLocator modelLocator;
  final String modelFileName;
  final DocumentLocator mmprojLocator;
  final String mmprojFileName;
  final String? expectedSha256;
  final String? license;
  final bool setAsActive;

  const LocalVlmOcrImportRequest({
    required this.displayName,
    required this.modelLocator,
    required this.modelFileName,
    required this.mmprojLocator,
    required this.mmprojFileName,
    this.expectedSha256,
    this.license,
    this.setAsActive = true,
  });
}

/// User-supplied request for downloading a custom Vision-Language OCR GGUF model
/// (`model.gguf` + `mmproj.gguf`) from direct HTTP(S) URLs.
class CustomUrlVlmOcrDownloadRequest {
  final String displayName;
  final String modelUrl;
  final String mmprojUrl;
  final String? expectedModelSha256;
  final String? expectedMmprojSha256;
  final String? license;
  final bool setAsActiveIfNone;

  const CustomUrlVlmOcrDownloadRequest({
    required this.displayName,
    required this.modelUrl,
    required this.mmprojUrl,
    this.expectedModelSha256,
    this.expectedMmprojSha256,
    this.license,
    this.setAsActiveIfNone = true,
  });
}

/// Manages opt-in download, resumable HTTP Range transfer, local import, custom URL
/// download, GGUF header validation, active selection, and deletion of Vision-Language
/// GGUF OCR bundles (e.g. `PaddlePaddle/PaddleOCR-VL-1.8-GGUF`) under
/// `<storageRoot>/models/ocr/vlm/<modelId>/`.
///
/// The primary `.gguf` weight path is persisted in [ModelAsset.modelPath] and the
/// companion visual projector (`mmproj.gguf`) path is persisted in
/// [ModelAsset.tokenizerPath], avoiding database schema migrations.
class VlmOcrModelManager {
  static const Uuid _uuid = Uuid();

  final IModelRepository _modelRepository;
  final IFileSystemAdapter _fileSystem;
  final Future<Directory> Function() _storageRootProvider;
  final GgufInspector _ggufInspector;
  final Dio Function()? _dioFactory;

  final StreamController<Map<String, ModelDownloadProgress>> _downloadController =
      StreamController<Map<String, ModelDownloadProgress>>.broadcast();
  final Map<String, ModelDownloadProgress> _downloads = {};
  final Map<String, CancelToken> _activeCancelTokens = {};
  final Set<String> _pauseRequestedIds = {};
  bool _disposed = false;

  VlmOcrModelManager({
    required IModelRepository modelRepository,
    required IFileSystemAdapter fileSystem,
    required Future<Directory> Function() storageRootProvider,
    GgufInspector ggufInspector = const GgufInspector(),
    Dio Function()? dioFactory,
  }) : _modelRepository = modelRepository,
       _fileSystem = fileSystem,
       _storageRootProvider = storageRootProvider,
       _ggufInspector = ggufInspector,
       _dioFactory = dioFactory;

  Map<String, ModelDownloadProgress> get currentDownloads => Map.unmodifiable(_downloads);

  Stream<Map<String, ModelDownloadProgress>> get downloadStreams => _downloadController.stream;

  Future<Directory> resolveModelDirectory(String modelId, {bool create = false}) async {
    final root = await _storageRootProvider();
    final safeId = modelId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_');
    final dir = Directory(p.join(root.path, 'models', 'ocr', 'vlm', safeId));
    if (create && !await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Returns `true` when [asset] is a registered GGUF VLM OCR asset with both
  /// primary model and companion `mmproj` paths present.
  static bool isVlmOcrAsset(ModelAsset asset) {
    return asset.role == ModelRole.ocr &&
        asset.format == ModelFormat.gguf &&
        asset.modelPath.trim().isNotEmpty &&
        asset.tokenizerPath != null &&
        asset.tokenizerPath!.trim().isNotEmpty;
  }

  /// Downloads a curated catalog Vision-Language GGUF OCR bundle (`model.gguf` +
  /// `mmproj.gguf`) with HTTP Range pause/resume and GGUF header validation.
  Future<ModelAsset?> downloadCatalogModel(ModelCatalogEntry entry, {bool setAsActiveIfNone = true}) async {
    if (_disposed) return null;
    final files = entry.bundleFiles;
    if (entry.role != ModelRole.ocr || entry.format != ModelFormat.gguf || files == null || files.length < 2) {
      throw ModelCompatibilityException('Catalog entry "${entry.name}" is not a valid Vision-Language GGUF OCR bundle.', modelId: entry.id);
    }

    final modelSpec = files.firstWhere((f) => !f.relativePath.toLowerCase().contains('mmproj'), orElse: () => files.first);
    final mmprojSpec = files.firstWhere(
      (f) => f.relativePath.toLowerCase().contains('mmproj'),
      orElse: () => files.length > 1 ? files[1] : files.first,
    );

    return _downloadPair(
      catalogId: entry.id,
      displayName: entry.name,
      architecture: entry.architecture,
      quantization: entry.quantization,
      license: entry.license,
      maxSequenceLength: entry.maxSequenceLength,
      modelFileName: p.basename(modelSpec.relativePath),
      modelUrl: modelSpec.downloadUrl,
      modelExpectedBytes: modelSpec.sizeBytes,
      modelExpectedSha256: modelSpec.expectedSha256,
      mmprojFileName: p.basename(mmprojSpec.relativePath),
      mmprojUrl: mmprojSpec.downloadUrl,
      mmprojExpectedBytes: mmprojSpec.sizeBytes,
      mmprojExpectedSha256: mmprojSpec.expectedSha256,
      setAsActiveIfNone: setAsActiveIfNone,
    );
  }

  /// Downloads a custom user-specified Vision-Language OCR GGUF model + `mmproj`
  /// projector from direct HTTP(S) URLs.
  Future<ModelAsset?> downloadCustomUrlModel(CustomUrlVlmOcrDownloadRequest request) async {
    if (_disposed) return null;
    final modelUri = _validateHttpUrl(request.modelUrl, fieldName: 'model .gguf URL');
    final mmprojUri = _validateHttpUrl(request.mmprojUrl, fieldName: 'projector mmproj .gguf URL');

    final rawModelName = modelUri.pathSegments.isNotEmpty ? Uri.decodeComponent(modelUri.pathSegments.last) : 'ocr-model.gguf';
    final rawMmprojName = mmprojUri.pathSegments.isNotEmpty ? Uri.decodeComponent(mmprojUri.pathSegments.last) : 'ocr-mmproj.gguf';
    final modelFileName = rawModelName.toLowerCase().endsWith('.gguf') ? rawModelName : '$rawModelName.gguf';
    final mmprojFileName = rawMmprojName.toLowerCase().endsWith('.gguf') ? rawMmprojName : '$rawMmprojName.gguf';
    final displayName = request.displayName.trim().isNotEmpty
        ? request.displayName.trim()
        : modelFileName.replaceAll(RegExp(r'\.gguf$', caseSensitive: false), '');
    final id = 'ocr_vlm_${_uuid.v4().substring(0, 12)}';

    return _downloadPair(
      catalogId: id,
      displayName: displayName,
      architecture: 'vlm-ocr-gguf',
      quantization: 'GGUF',
      license: request.license,
      maxSequenceLength: 8192,
      modelFileName: modelFileName,
      modelUrl: request.modelUrl.trim(),
      modelExpectedBytes: 0,
      modelExpectedSha256: request.expectedModelSha256,
      mmprojFileName: mmprojFileName,
      mmprojUrl: request.mmprojUrl.trim(),
      mmprojExpectedBytes: 0,
      mmprojExpectedSha256: request.expectedMmprojSha256,
      setAsActiveIfNone: request.setAsActiveIfNone,
    );
  }

  /// Links a local Vision-Language OCR `.gguf` + `mmproj.gguf` pair without copying
  /// model weights into app storage, validating GGUF headers on both files.
  Future<ModelAsset> importLocalVlmOcrModel(LocalVlmOcrImportRequest request) async {
    if (!request.modelFileName.toLowerCase().endsWith('.gguf') || !request.mmprojFileName.toLowerCase().endsWith('.gguf')) {
      throw const ModelCompatibilityException('Vision-Language OCR imports require both a .gguf model file and a .gguf mmproj file.');
    }

    final modelMeta = await _ggufInspector.inspectLocator(request.modelLocator, _fileSystem, fileName: request.modelFileName);
    final mmprojMeta = await _ggufInspector.inspectLocator(request.mmprojLocator, _fileSystem, fileName: request.mmprojFileName);

    String? verifiedSha;
    if (request.expectedSha256 != null && request.expectedSha256!.trim().isNotEmpty) {
      final expected = request.expectedSha256!.trim().toLowerCase();
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(expected)) {
        throw const ModelCompatibilityException('Expected SHA-256 checksum must be a 64-character hexadecimal digest.');
      }
      final actual = await _computeLocatorSha256(request.modelLocator);
      if (actual != expected) {
        throw ModelCompatibilityException('SHA-256 mismatch for "${request.modelFileName}": expected $expected, got $actual.');
      }
      verifiedSha = actual;
    }

    final displayName = request.displayName.trim().isNotEmpty
        ? request.displayName.trim()
        : (modelMeta.modelName?.trim().isNotEmpty == true
              ? modelMeta.modelName!.trim()
              : request.modelFileName.replaceAll(RegExp(r'\.gguf$', caseSensitive: false), ''));

    final modelPath = request.modelLocator.rawValue;
    final mmprojPath = request.mmprojLocator.rawValue;
    final totalBytes = modelMeta.fileSizeBytes + mmprojMeta.fileSizeBytes;
    final id = 'ocr_vlm_local_${_uuid.v4().substring(0, 12)}';

    final asset = ModelAsset(
      id: id,
      name: displayName,
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      modelPath: modelPath,
      tokenizerPath: mmprojPath,
      modelSize: totalBytes,
      modelArchitecture: modelMeta.architecture.isNotEmpty ? modelMeta.architecture : 'vlm-ocr-gguf',
      quantization: modelMeta.quantization,
      license: request.license?.trim().isNotEmpty == true ? request.license!.trim() : 'Local import',
      checksum: verifiedSha,
      downloadSource: 'local_import',
      maxSequenceLength: modelMeta.maxContextLength,
      metadataJson: modelMeta.toJsonString(),
      installedAt: DateTime.now().toUtc(),
    );

    await _modelRepository.upsertModel(asset);
    if (request.setAsActive) {
      await _modelRepository.setActiveModelForRole(ModelRole.ocr, asset.id);
    }
    return asset;
  }

  Future<void> setActiveVlmOcrModel(String? modelId) async {
    await _modelRepository.setActiveModelForRole(ModelRole.ocr, modelId);
  }

  void pauseDownload(String catalogId) {
    final token = _activeCancelTokens[catalogId];
    if (token == null || token.isCancelled) return;
    _pauseRequestedIds.add(catalogId);
    token.cancel('paused');
  }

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
      final dir = await resolveModelDirectory(catalogId, create: false);
      if (await dir.exists()) {
        await _cleanupPartFiles(dir);
      }
    } catch (_) {}
  }

  Future<void> deleteModel(ModelAsset asset) async {
    final active = await _modelRepository.getActiveModelForRole(ModelRole.ocr);
    if (active?.id == asset.id) {
      await _modelRepository.setActiveModelForRole(ModelRole.ocr, null);
    }
    await _modelRepository.deleteModel(asset.id);
    if (asset.isImportedLocally || asset.isAndroidSafModel) return;
    try {
      final dir = await resolveModelDirectory(asset.id, create: false);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (e) {
      Log.w('Could not remove VLM OCR directory for ${asset.id}: $e');
    }
  }

  Future<ModelAsset?> _downloadPair({
    required String catalogId,
    required String displayName,
    required String architecture,
    required String quantization,
    required String? license,
    required int maxSequenceLength,
    required String modelFileName,
    required String modelUrl,
    required int modelExpectedBytes,
    required String? modelExpectedSha256,
    required String mmprojFileName,
    required String mmprojUrl,
    required int mmprojExpectedBytes,
    required String? mmprojExpectedSha256,
    required bool setAsActiveIfNone,
  }) async {
    if (_activeCancelTokens.containsKey(catalogId)) return null;

    final dir = await resolveModelDirectory(catalogId, create: true);
    final cancelToken = CancelToken();
    _activeCancelTokens[catalogId] = cancelToken;
    _pauseRequestedIds.remove(catalogId);

    final totalExpectedBytes = modelExpectedBytes + mmprojExpectedBytes;
    var completedBytes = 0;

    _updateDownload(
      ModelDownloadProgress(
        catalogId: catalogId,
        modelName: displayName,
        status: ModelDownloadStatus.downloading,
        downloadedBytes: 0,
        totalBytes: totalExpectedBytes,
        stageMessage: 'Preparing Vision-Language OCR download...',
      ),
    );

    final dio =
        _dioFactory?.call() ??
        DioClient.createDio(connectTimeout: const Duration(seconds: 30), receiveTimeout: const Duration(minutes: 30));

    final specs = [
      (name: modelFileName, url: modelUrl, expectedBytes: modelExpectedBytes, expectedSha: modelExpectedSha256),
      (name: mmprojFileName, url: mmprojUrl, expectedBytes: mmprojExpectedBytes, expectedSha: mmprojExpectedSha256),
    ];

    try {
      final finalFiles = <File>[];
      for (var i = 0; i < specs.length; i++) {
        final spec = specs[i];
        final finalFile = File(p.join(dir.path, spec.name));
        final partFile = File(p.join(dir.path, '${spec.name}.part'));

        if (await finalFile.exists()) {
          final existingLen = await finalFile.length();
          if (spec.expectedSha != null && spec.expectedSha!.trim().isNotEmpty) {
            final existingSha = await _computeFileSha256(finalFile);
            if (existingSha == spec.expectedSha!.trim().toLowerCase()) {
              completedBytes += existingLen;
              finalFiles.add(finalFile);
              continue;
            }
          } else if (existingLen > 1024 && (spec.expectedBytes <= 0 || (existingLen - spec.expectedBytes).abs() < 64 * 1024 * 1024)) {
            completedBytes += existingLen;
            finalFiles.add(finalFile);
            continue;
          }
        }

        final baseCompleted = completedBytes;
        await _downloadFileResumable(
          dio: dio,
          url: spec.url,
          partFile: partFile,
          finalFile: finalFile,
          cancelToken: cancelToken,
          onProgress: (received, fileTotal) {
            final combinedTotal = totalExpectedBytes > 0 ? totalExpectedBytes : (baseCompleted + fileTotal);
            _updateDownload(
              ModelDownloadProgress(
                catalogId: catalogId,
                modelName: displayName,
                status: ModelDownloadStatus.downloading,
                downloadedBytes: baseCompleted + received,
                totalBytes: combinedTotal,
                stageMessage: 'Downloading ${spec.name} (${i + 1}/2)...',
              ),
            );
          },
        );

        if (spec.expectedSha != null && spec.expectedSha!.trim().isNotEmpty) {
          _updateDownload(
            _downloads[catalogId]!.copyWith(status: ModelDownloadStatus.verifying, stageMessage: 'Verifying ${spec.name}...'),
          );
          final actualSha = await _computeFileSha256(finalFile);
          final expectedSha = spec.expectedSha!.trim().toLowerCase();
          if (actualSha != expectedSha) {
            await _safeDelete(finalFile);
            await _safeDelete(partFile);
            throw ModelCompatibilityException('VLM OCR file "${spec.name}" failed SHA-256 verification.', modelId: catalogId);
          }
        }

        completedBytes += await finalFile.length();
        finalFiles.add(finalFile);
      }

      _updateDownload(
        _downloads[catalogId]!.copyWith(status: ModelDownloadStatus.verifying, stageMessage: 'Inspecting GGUF & projector headers...'),
      );

      final modelFile = finalFiles[0];
      final mmprojFile = finalFiles[1];
      final modelMeta = await _ggufInspector.inspectFile(modelFile);
      await _ggufInspector.inspectFile(mmprojFile);
      final actualTotalBytes = (await modelFile.length()) + (await mmprojFile.length());
      final checksum = modelExpectedSha256?.trim().toLowerCase();

      final asset = ModelAsset(
        id: catalogId,
        name: displayName,
        role: ModelRole.ocr,
        format: ModelFormat.gguf,
        modelPath: modelFile.path,
        tokenizerPath: mmprojFile.path,
        modelSize: actualTotalBytes,
        modelArchitecture: modelMeta.architecture.isNotEmpty ? modelMeta.architecture : architecture,
        quantization: modelMeta.quantization.isNotEmpty ? modelMeta.quantization : quantization,
        license: license,
        checksum: checksum != null && checksum.length == 64 ? checksum : null,
        downloadSource: modelUrl,
        maxSequenceLength: modelMeta.maxContextLength > 0 ? modelMeta.maxContextLength : maxSequenceLength,
        metadataJson: modelMeta.toJsonString(),
        installedAt: DateTime.now().toUtc(),
      );
      await _modelRepository.upsertModel(asset);

      if (setAsActiveIfNone) {
        final existingActive = await _modelRepository.getActiveModelForRole(ModelRole.ocr);
        if (existingActive == null) {
          await _modelRepository.setActiveModelForRole(ModelRole.ocr, asset.id);
        }
      }

      _updateDownload(
        ModelDownloadProgress(
          catalogId: catalogId,
          modelName: displayName,
          status: ModelDownloadStatus.completed,
          downloadedBytes: actualTotalBytes,
          totalBytes: actualTotalBytes,
          stageMessage: 'Installed offline',
        ),
      );
      return asset;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        final wasPaused = _pauseRequestedIds.remove(catalogId);
        final currentBytes = _downloads[catalogId]?.downloadedBytes ?? completedBytes;
        if (wasPaused) {
          _updateDownload(
            ModelDownloadProgress(
              catalogId: catalogId,
              modelName: displayName,
              status: ModelDownloadStatus.paused,
              downloadedBytes: currentBytes,
              totalBytes: totalExpectedBytes,
              stageMessage: 'Download paused',
            ),
          );
        } else {
          await _cleanupPartFiles(dir);
          _updateDownload(
            ModelDownloadProgress(
              catalogId: catalogId,
              modelName: displayName,
              status: ModelDownloadStatus.cancelled,
              stageMessage: 'Download cancelled',
            ),
          );
        }
        return null;
      }
      final msg = e.error is UserFacingException ? (e.error! as UserFacingException).message : (e.message ?? 'Download failed.');
      _updateDownload(
        ModelDownloadProgress(
          catalogId: catalogId,
          modelName: displayName,
          status: ModelDownloadStatus.failed,
          downloadedBytes: _downloads[catalogId]?.downloadedBytes ?? completedBytes,
          totalBytes: totalExpectedBytes,
          errorMessage: msg,
        ),
      );
      throw ModelCompatibilityException('Could not download "$displayName": $msg', modelId: catalogId);
    } on ModelCompatibilityException catch (e) {
      _updateDownload(
        ModelDownloadProgress(catalogId: catalogId, modelName: displayName, status: ModelDownloadStatus.failed, errorMessage: e.message),
      );
      rethrow;
    } catch (e, st) {
      Log.e('Unexpected error installing VLM OCR model $catalogId', error: e, stackTrace: st);
      _updateDownload(
        ModelDownloadProgress(catalogId: catalogId, modelName: displayName, status: ModelDownloadStatus.failed, errorMessage: '$e'),
      );
      throw ModelCompatibilityException('Could not install "$displayName": $e', modelId: catalogId);
    } finally {
      _activeCancelTokens.remove(catalogId);
    }
  }

  Future<void> _downloadFileResumable({
    required Dio dio,
    required String url,
    required File partFile,
    required File finalFile,
    required CancelToken cancelToken,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    var existingLength = await partFile.exists() ? await partFile.length() : 0;

    Response<ResponseBody> response = await dio.get<ResponseBody>(
      url,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        headers: existingLength > 0 ? {'Range': 'bytes=$existingLength-'} : null,
        validateStatus: (status) => status != null && (status == 200 || status == 206 || status == 416),
      ),
    );

    if (response.statusCode == 416) {
      await _safeDelete(partFile);
      existingLength = 0;
      response = await dio.get<ResponseBody>(
        url,
        cancelToken: cancelToken,
        options: Options(responseType: ResponseType.stream, validateStatus: (status) => status != null && (status == 200 || status == 206)),
      );
    }

    final isPartial = response.statusCode == 206;
    if (!isPartial) existingLength = 0;

    final contentLen = int.tryParse(response.headers.value(Headers.contentLengthHeader) ?? '') ?? 0;
    final totalBytes = contentLen > 0 ? (existingLength + contentLen) : 0;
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

    if (await finalFile.exists()) await finalFile.delete();
    await partFile.rename(finalFile.path);
  }

  static Uri _validateHttpUrl(String rawUrl, {required String fieldName}) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http') || uri.host.trim().isEmpty) {
      throw ModelCompatibilityException('Enter a valid http:// or https:// $fieldName.');
    }
    if (uri.userInfo.isNotEmpty) {
      throw ModelCompatibilityException('The $fieldName must not contain embedded credentials.');
    }
    return uri;
  }

  Future<String> _computeLocatorSha256(DocumentLocator locator) async {
    final stream = _fileSystem.openReadStream(locator);
    final digest = await sha256.bind(stream).first;
    return digest.toString().toLowerCase();
  }

  static Future<String> _computeFileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  Future<void> _cleanupPartFiles(Directory dir) async {
    if (!await dir.exists()) return;
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.part')) {
        await _safeDelete(entity);
      }
    }
  }

  Future<void> _safeDelete(File file) async {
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
