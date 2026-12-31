import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:folio_agent/client/dio_client.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:path/path.dart' as p;

/// Inspection result of an installed `OCRia-nano` bundle directory on disk.
class OcriaNanoBundleInspection {
  final Directory directory;
  final String version;
  final bool hasDetector;
  final bool hasRouter;
  final Set<String> availableScripts;

  const OcriaNanoBundleInspection({
    required this.directory,
    required this.version,
    required this.hasDetector,
    required this.hasRouter,
    required this.availableScripts,
  });

  bool get isValid => hasDetector && hasRouter && availableScripts.isNotEmpty;

  bool get isFull => availableScripts.containsAll(const {'latin', 'rtl', 'cjk', 'world'});
}

/// Manages opt-in download, resumable HTTP Range transfer, SHA-256 verification,
/// and deletion of `llamaindex/OCRia-nano` multi-file ONNX bundles under
/// `<storageRoot>/models/ocr/ocria-nano/`.
///
/// Never downloads any weights automatically.
class OcriaNanoModelManager {
  final IModelRepository _modelRepository;
  final Future<Directory> Function() _storageRootProvider;
  final Dio Function()? _dioFactory;

  final StreamController<Map<String, ModelDownloadProgress>> _downloadController =
      StreamController<Map<String, ModelDownloadProgress>>.broadcast();
  final Map<String, ModelDownloadProgress> _downloads = {};
  final Map<String, CancelToken> _activeCancelTokens = {};
  final Set<String> _pauseRequestedIds = {};
  bool _disposed = false;

  OcriaNanoModelManager({
    required IModelRepository modelRepository,
    required Future<Directory> Function() storageRootProvider,
    Dio Function()? dioFactory,
  }) : _modelRepository = modelRepository,
       _storageRootProvider = storageRootProvider,
       _dioFactory = dioFactory;

  Map<String, ModelDownloadProgress> get currentDownloads => Map.unmodifiable(_downloads);

  Stream<Map<String, ModelDownloadProgress>> get downloadStreams => _downloadController.stream;

  /// Resolves `<storageRoot>/models/ocr/ocria-nano`, creating it when [create] is true.
  Future<Directory> resolveBundleDirectory({bool create = false}) async {
    final root = await _storageRootProvider();
    final dir = Directory(p.join(root.path, 'models', 'ocr', 'ocria-nano'));
    if (create && !await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Inspects whether a valid `OCRia-nano` ONNX bundle exists inside [dir].
  static OcriaNanoBundleInspection? inspectBundleDirectory(Directory dir) {
    if (!dir.existsSync()) return null;
    final detFile = File(p.join(dir.path, 'det.onnx'));
    final routerFile = File(p.join(dir.path, 'router.onnx'));
    final hasDet = detFile.existsSync() && detFile.lengthSync() > 16;
    final hasRouter = routerFile.existsSync() && routerFile.lengthSync() > 16;

    final scripts = <String>{};
    for (final script in const ['latin', 'rtl', 'cjk', 'world']) {
      final onnx = File(p.join(dir.path, 'rec_$script.onnx'));
      final charset = File(p.join(dir.path, 'rec_$script.charset.json'));
      if (onnx.existsSync() && onnx.lengthSync() > 16 && charset.existsSync() && charset.lengthSync() > 2) {
        scripts.add(script);
      }
    }

    var version = '1.5.0';
    final cfgFile = File(p.join(dir.path, 'config.json'));
    if (cfgFile.existsSync()) {
      try {
        final decoded = jsonDecode(cfgFile.readAsStringSync());
        if (decoded is Map && decoded['version'] is String) {
          version = decoded['version'] as String;
        }
      } catch (_) {}
    }

    final inspection = OcriaNanoBundleInspection(
      directory: dir,
      version: version,
      hasDetector: hasDet,
      hasRouter: hasRouter,
      availableScripts: Set<String>.unmodifiable(scripts),
    );
    return inspection.isValid ? inspection : null;
  }

  /// Downloads an opt-in `OCRia-nano` catalog bundle (Core or Full) with resumable
  /// per-file transfers and SHA-256 verification on ONNX binaries.
  Future<ModelAsset?> downloadBundle(ModelCatalogEntry entry) async {
    if (_disposed) return null;
    final files = entry.bundleFiles;
    if (entry.role != ModelRole.ocr || entry.format != ModelFormat.onnx || files == null || files.isEmpty) {
      throw ModelCompatibilityException('Catalog entry "${entry.name}" is not a valid OCRia-nano ONNX bundle.', modelId: entry.id);
    }
    if (_activeCancelTokens.containsKey(entry.id)) return null;

    final bundleDir = await resolveBundleDirectory(create: true);
    final cancelToken = CancelToken();
    _activeCancelTokens[entry.id] = cancelToken;
    _pauseRequestedIds.remove(entry.id);

    final totalExpectedBytes = files.fold<int>(0, (sum, f) => sum + f.sizeBytes);
    var completedBytes = 0;

    _updateDownload(
      ModelDownloadProgress(
        catalogId: entry.id,
        modelName: entry.name,
        status: ModelDownloadStatus.downloading,
        downloadedBytes: 0,
        totalBytes: totalExpectedBytes > 0 ? totalExpectedBytes : entry.sizeBytes,
        stageMessage: 'Preparing OCRia-nano download...',
      ),
    );

    final dio =
        _dioFactory?.call() ??
        DioClient.createDio(connectTimeout: const Duration(seconds: 30), receiveTimeout: const Duration(minutes: 10));

    try {
      for (var i = 0; i < files.length; i++) {
        final spec = files[i];
        final finalFile = File(p.join(bundleDir.path, spec.relativePath));
        final partFile = File(p.join(bundleDir.path, '${spec.relativePath}.part'));

        // Skip files already downloaded & matching checksum (e.g. upgrading Core -> Full or resuming).
        if (await finalFile.exists()) {
          final existingLen = await finalFile.length();
          if (spec.expectedSha256 != null && spec.expectedSha256!.isNotEmpty) {
            final existingSha = await _computeSha256(finalFile);
            if (existingSha == spec.expectedSha256!.toLowerCase()) {
              completedBytes += existingLen;
              continue;
            }
          } else if (existingLen > 0 && (spec.sizeBytes <= 0 || existingLen == spec.sizeBytes)) {
            completedBytes += existingLen;
            continue;
          }
        }

        final baseCompleted = completedBytes;
        await _downloadFileResumable(
          dio: dio,
          url: spec.downloadUrl,
          partFile: partFile,
          finalFile: finalFile,
          expectedSizeBytes: spec.sizeBytes,
          cancelToken: cancelToken,
          onProgress: (received, _) {
            _updateDownload(
              ModelDownloadProgress(
                catalogId: entry.id,
                modelName: entry.name,
                status: ModelDownloadStatus.downloading,
                downloadedBytes: baseCompleted + received,
                totalBytes: totalExpectedBytes > 0 ? totalExpectedBytes : entry.sizeBytes,
                stageMessage: 'Downloading ${spec.relativePath} (${i + 1}/${files.length})...',
              ),
            );
          },
        );

        if (spec.expectedSha256 != null && spec.expectedSha256!.trim().isNotEmpty) {
          _updateDownload(
            _downloads[entry.id]!.copyWith(status: ModelDownloadStatus.verifying, stageMessage: 'Verifying ${spec.relativePath}...'),
          );
          final actualSha = await _computeSha256(finalFile);
          final expectedSha = spec.expectedSha256!.trim().toLowerCase();
          if (actualSha != expectedSha) {
            Log.w('OCRia-nano SHA-256 mismatch for ${spec.relativePath}: expected=$expectedSha, actual=$actualSha');
            await _safeDelete(finalFile);
            await _safeDelete(partFile);
            throw ModelCompatibilityException(
              'OCRia-nano file "${spec.relativePath}" failed SHA-256 verification.',
              modelId: entry.id,
              architecture: entry.architecture,
            );
          }
        }

        completedBytes += await finalFile.length();
      }

      _updateDownload(_downloads[entry.id]!.copyWith(status: ModelDownloadStatus.verifying, stageMessage: 'Validating ONNX bundle...'));

      final inspection = inspectBundleDirectory(bundleDir);
      if (inspection == null) {
        throw ModelCompatibilityException('Downloaded OCRia-nano bundle is incomplete.', modelId: entry.id);
      }

      // Remove any superseded OCRia-nano DB record (e.g. Core replaced by Full in the same directory).
      final existingOcr = await _modelRepository.getModels(role: ModelRole.ocr);
      for (final item in existingOcr) {
        if (item.format == ModelFormat.onnx && item.id != entry.id) {
          await _modelRepository.deleteModel(item.id);
        }
      }

      final manifestPath = p.join(bundleDir.path, 'config.json');
      var actualTotalBytes = 0;
      for (final spec in files) {
        final f = File(p.join(bundleDir.path, spec.relativePath));
        if (await f.exists()) actualTotalBytes += await f.length();
      }

      final detSha = await _computeSha256(File(p.join(bundleDir.path, 'det.onnx')));
      final asset = ModelAsset(
        id: entry.id,
        name: entry.name,
        role: ModelRole.ocr,
        format: ModelFormat.onnx,
        modelPath: manifestPath,
        modelSize: actualTotalBytes,
        modelArchitecture: entry.architecture,
        quantization: entry.quantization,
        license: entry.license,
        checksum: detSha,
        downloadSource: entry.downloadUrl,
        installedAt: DateTime.now().toUtc(),
      );
      await _modelRepository.upsertModel(asset);

      _updateDownload(
        ModelDownloadProgress(
          catalogId: entry.id,
          modelName: entry.name,
          status: ModelDownloadStatus.completed,
          downloadedBytes: actualTotalBytes,
          totalBytes: actualTotalBytes,
          stageMessage: 'Installed offline',
        ),
      );
      return asset;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        final wasPaused = _pauseRequestedIds.remove(entry.id);
        final currentBytes = _downloads[entry.id]?.downloadedBytes ?? completedBytes;
        if (wasPaused) {
          _updateDownload(
            ModelDownloadProgress(
              catalogId: entry.id,
              modelName: entry.name,
              status: ModelDownloadStatus.paused,
              downloadedBytes: currentBytes,
              totalBytes: totalExpectedBytes > 0 ? totalExpectedBytes : entry.sizeBytes,
              stageMessage: 'Download paused',
            ),
          );
        } else {
          await _cleanupPartFiles(bundleDir);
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
      final msg = e.error is UserFacingException ? (e.error! as UserFacingException).message : (e.message ?? 'Download failed.');
      _updateDownload(
        ModelDownloadProgress(
          catalogId: entry.id,
          modelName: entry.name,
          status: ModelDownloadStatus.failed,
          downloadedBytes: _downloads[entry.id]?.downloadedBytes ?? completedBytes,
          totalBytes: totalExpectedBytes > 0 ? totalExpectedBytes : entry.sizeBytes,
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
      Log.e('Unexpected error installing OCRia-nano bundle ${entry.id}', error: e, stackTrace: st);
      _updateDownload(
        ModelDownloadProgress(catalogId: entry.id, modelName: entry.name, status: ModelDownloadStatus.failed, errorMessage: '$e'),
      );
      throw ModelCompatibilityException('Could not install "${entry.name}": $e', modelId: entry.id);
    } finally {
      _activeCancelTokens.remove(entry.id);
    }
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
      final dir = await resolveBundleDirectory(create: false);
      await _cleanupPartFiles(dir);
    } catch (_) {}
  }

  /// Deletes the installed `OCRia-nano` bundle from DB and app-managed storage.
  Future<void> deleteBundle(String modelId) async {
    await _modelRepository.deleteModel(modelId);
    try {
      final dir = await resolveBundleDirectory(create: false);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (e) {
      Log.w('Could not remove OCRia-nano bundle directory for $modelId: $e');
    }
  }

  Future<void> _downloadFileResumable({
    required Dio dio,
    required String url,
    required File partFile,
    required File finalFile,
    int expectedSizeBytes = 0,
    required CancelToken cancelToken,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    var existingLength = await partFile.exists() ? await partFile.length() : 0;
    if (existingLength > 0 && expectedSizeBytes > 0 && existingLength >= expectedSizeBytes) {
      await _safeDelete(partFile);
      existingLength = 0;
    }

    Response<ResponseBody> response = await dio.get<ResponseBody>(
      url,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        headers: existingLength > 0 ? {'Range': 'bytes=$existingLength-'} : null,
        validateStatus: (status) => status != null && (status == 200 || status == 206 || status == 416),
      ),
    );

    // If a stale partial file caused 416 Range Not Satisfiable, discard it and restart cleanly.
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
    if (!isPartial) {
      existingLength = 0;
    }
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

    if (await finalFile.exists()) {
      await finalFile.delete();
    }
    await partFile.rename(finalFile.path);
  }

  Future<void> _cleanupPartFiles(Directory dir) async {
    if (!await dir.exists()) return;
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.part')) {
        await _safeDelete(entity);
      }
    }
  }

  static Future<String> _computeSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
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
