import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:folio_agent/client/dio_client.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/domain/search/entities/search_mode.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/platform/android/android_saf_adapter.dart';
import 'package:folio_agent/services/search/onnx/onnx_tokenizer.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// User-provided import specification for importing a local ONNX embedding or reranker bundle.
class LocalOnnxImportRequest {
  final String displayName;
  final ModelRole role;
  final DocumentLocator onnxModelLocator;
  final String onnxFileName;
  final DocumentLocator tokenizerLocator;
  final String tokenizerFileName;
  final String architecture;
  final String? quantization;
  final String? license;
  final int? embeddingDimensions;
  final int maxSequenceLength;
  final EmbeddingPoolingStrategy poolingStrategy;
  final String? queryPrefix;
  final String? passagePrefix;
  final String? expectedSha256;
  final bool setAsActive;

  const LocalOnnxImportRequest({
    required this.displayName,
    required this.role,
    required this.onnxModelLocator,
    required this.onnxFileName,
    required this.tokenizerLocator,
    required this.tokenizerFileName,
    this.architecture = 'onnx-transformer',
    this.quantization,
    this.license,
    this.embeddingDimensions,
    this.maxSequenceLength = 256,
    this.poolingStrategy = EmbeddingPoolingStrategy.mean,
    this.queryPrefix,
    this.passagePrefix,
    this.expectedSha256,
    this.setAsActive = true,
  });
}

/// User-provided specification for downloading a custom ONNX embedding or reranker
/// model + tokenizer from direct HTTP(S) URLs.
class CustomUrlOnnxDownloadRequest {
  final String displayName;
  final ModelRole role;
  final String modelUrl;
  final String tokenizerUrl;
  final String architecture;
  final String? queryPrefix;
  final String? passagePrefix;
  final int maxSequenceLength;
  final EmbeddingPoolingStrategy poolingStrategy;
  final String? expectedSha256;
  final String? license;
  final bool setAsActiveIfNone;

  const CustomUrlOnnxDownloadRequest({
    required this.displayName,
    required this.role,
    required this.modelUrl,
    required this.tokenizerUrl,
    this.architecture = 'onnx-transformer',
    this.queryPrefix,
    this.passagePrefix,
    this.maxSequenceLength = 512,
    this.poolingStrategy = EmbeddingPoolingStrategy.mean,
    this.expectedSha256,
    this.license,
    this.setAsActiveIfNone = true,
  });
}

/// Manages local ONNX embedding and reranker model binaries on disk, curated
/// downloads with SHA-256 verification, local bundle imports, and per-role
/// active selection.
///
/// Never initiates any network traffic unless the user explicitly invokes
/// [downloadCatalogModel].
class EmbeddingModelManager implements IModelManager {
  static const Uuid _uuid = Uuid();

  final IModelRepository _modelRepository;
  final IFileSystemAdapter _fileSystem;
  final IOnnxRuntimeBackend? _onnxBackend;
  final Future<Directory> Function() _storageRootProvider;
  final Dio Function()? _dioFactory;

  final StreamController<Map<String, ModelDownloadProgress>> _downloadController =
      StreamController<Map<String, ModelDownloadProgress>>.broadcast();
  final Map<String, ModelDownloadProgress> _downloads = {};
  final Map<String, CancelToken> _activeCancelTokens = {};
  final Set<String> _pauseRequestedIds = {};
  bool _disposed = false;

  EmbeddingModelManager({
    required IModelRepository modelRepository,
    required IFileSystemAdapter fileSystem,
    required Future<Directory> Function() storageRootProvider,
    IOnnxRuntimeBackend? onnxBackend,
    Dio Function()? dioFactory,
  }) : _modelRepository = modelRepository,
       _fileSystem = fileSystem,
       _storageRootProvider = storageRootProvider,
       _onnxBackend = onnxBackend,
       _dioFactory = dioFactory;

  @override
  Map<String, ModelDownloadProgress> get currentDownloads => Map.unmodifiable(_downloads);

  @override
  Stream<Map<String, ModelDownloadProgress>> get downloadStreams => _downloadController.stream;

  /// Estimates available system RAM in bytes for model suitability tagging without
  /// assuming any external server or chipset.
  @override
  Future<int> estimateAvailableRamBytes() async {
    try {
      if (isLinux) {
        final meminfo = File('/proc/meminfo');
        if (meminfo.existsSync()) {
          final lines = meminfo.readAsLinesSync();
          for (final line in lines) {
            if (line.startsWith('MemAvailable:') || line.startsWith('MemTotal:')) {
              final parts = line.split(RegExp(r'\s+'));
              if (parts.length >= 2) {
                final kb = int.tryParse(parts[1]);
                if (kb != null && kb > 0) {
                  return kb * 1024;
                }
              }
            }
          }
        }
      }
    } catch (_) {
      // Fall through to conservative platform baseline.
    }
    // Conservative fallback defaults when host hardware telemetry is unavailable.
    return isAndroid ? 3 * 1024 * 1024 * 1024 : 8 * 1024 * 1024 * 1024;
  }

  /// Evaluates suitability of a [ModelCatalogEntry] on the current device.
  @override
  Future<ModelHardwareSuitability> evaluateSuitability(ModelCatalogEntry entry) async {
    final available = await estimateAvailableRamBytes();
    return entry.evaluateSuitability(availableRamBytes: available);
  }

  /// Downloads a user-specified ONNX embedding or reranker model + companion
  /// tokenizer from custom HTTP(S) URLs with resumable transfer and optional SHA-256.
  Future<ModelAsset?> downloadCustomUrlModel(CustomUrlOnnxDownloadRequest request) async {
    if (request.role != ModelRole.embedding && request.role != ModelRole.reranker) {
      throw const ModelCompatibilityException('Custom ONNX URL downloads only support Embedding or Reranker roles.');
    }
    final modelUri = Uri.tryParse(request.modelUrl.trim());
    final tokUri = Uri.tryParse(request.tokenizerUrl.trim());
    if (modelUri == null || (modelUri.scheme != 'https' && modelUri.scheme != 'http') || modelUri.host.trim().isEmpty) {
      throw const ModelCompatibilityException('Enter a valid http:// or https:// .onnx model URL.');
    }
    if (tokUri == null || (tokUri.scheme != 'https' && tokUri.scheme != 'http') || tokUri.host.trim().isEmpty) {
      throw const ModelCompatibilityException('Enter a valid http:// or https:// tokenizer.json URL.');
    }
    if (modelUri.userInfo.isNotEmpty || tokUri.userInfo.isNotEmpty) {
      throw const ModelCompatibilityException('URLs must not contain embedded credentials.');
    }

    final rawFileName = modelUri.pathSegments.isNotEmpty ? Uri.decodeComponent(modelUri.pathSegments.last) : 'custom_model.onnx';
    final displayName = request.displayName.trim().isNotEmpty
        ? request.displayName.trim()
        : rawFileName.replaceAll(RegExp(r'\.onnx$', caseSensitive: false), '');
    final id = 'onnx_custom_${request.role.storageKey}_${_uuid.v4().substring(0, 10)}';

    final entry = ModelCatalogEntry(
      id: id,
      name: displayName,
      description: 'User-added ONNX ${request.role.displayName} model.',
      role: request.role,
      format: ModelFormat.onnx,
      architecture: request.architecture,
      quantization: 'Custom ONNX',
      license: request.license?.trim().isNotEmpty == true ? request.license!.trim() : 'Custom',
      languagesSummary: 'Custom URL model',
      sizeBytes: 0,
      estimatedRamBytes: 256 * 1024 * 1024,
      maxSequenceLength: request.maxSequenceLength,
      poolingStrategy: request.role == ModelRole.reranker ? EmbeddingPoolingStrategy.cls : request.poolingStrategy,
      queryPrefix: request.role == ModelRole.embedding ? request.queryPrefix : null,
      passagePrefix: request.role == ModelRole.embedding ? request.passagePrefix : null,
      recommendedProfile: SearchPerformanceProfile.balanced,
      downloadUrl: request.modelUrl.trim(),
      tokenizerUrl: request.tokenizerUrl.trim(),
      expectedSha256: request.expectedSha256?.trim().isEmpty == true ? null : request.expectedSha256?.trim().toLowerCase(),
    );
    return downloadCatalogModel(entry, setAsActiveIfNone: request.setAsActiveIfNone);
  }

  /// Downloads a curated catalog ONNX model + companion tokenizer on explicit user
  /// action, supporting resumable HTTP range downloads, pause/resume/cancel, and
  /// mandatory SHA-256 verification whenever published.
  Future<ModelAsset?> downloadCatalogModel(ModelCatalogEntry entry, {bool setAsActiveIfNone = true}) async {
    if (_disposed) return null;
    if (_activeCancelTokens.containsKey(entry.id)) return null;

    final storageRoot = await _storageRootProvider();
    final modelDir = Directory(p.join(storageRoot.path, 'models', entry.role.storageKey, entry.id));
    await modelDir.create(recursive: true);

    final modelFile = File(p.join(modelDir.path, 'model.onnx'));
    final modelPartFile = File(p.join(modelDir.path, 'model.onnx.part'));
    final tokenizerFile = entry.tokenizerUrl != null ? File(p.join(modelDir.path, 'tokenizer.json')) : null;
    final tokenizerPartFile = entry.tokenizerUrl != null ? File(p.join(modelDir.path, 'tokenizer.json.part')) : null;

    final cancelToken = CancelToken();
    _activeCancelTokens[entry.id] = cancelToken;
    _pauseRequestedIds.remove(entry.id);

    final existingPartial = await modelPartFile.exists() ? await modelPartFile.length() : 0;
    _updateDownload(
      ModelDownloadProgress(
        catalogId: entry.id,
        modelName: entry.name,
        status: ModelDownloadStatus.downloading,
        downloadedBytes: existingPartial,
        totalBytes: entry.sizeBytes,
        stageMessage: existingPartial > 0 ? 'Resuming download...' : 'Downloading ONNX model...',
      ),
    );

    final dio =
        _dioFactory?.call() ??
        DioClient.createDio(connectTimeout: const Duration(seconds: 30), receiveTimeout: const Duration(minutes: 15));

    try {
      await _downloadFileResumable(
        dio: dio,
        url: entry.downloadUrl,
        partFile: modelPartFile,
        finalFile: modelFile,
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
              stageMessage: 'Downloading ONNX model...',
            ),
          );
        },
      );

      if (entry.tokenizerUrl != null && tokenizerFile != null && tokenizerPartFile != null) {
        _updateDownload(_downloads[entry.id]!.copyWith(status: ModelDownloadStatus.downloading, stageMessage: 'Downloading tokenizer...'));
        await _downloadFileResumable(
          dio: dio,
          url: entry.tokenizerUrl!,
          partFile: tokenizerPartFile,
          finalFile: tokenizerFile,
          cancelToken: cancelToken,
          fallbackTotalBytes: 0,
          onProgress: (received, total) {
            _updateDownload(
              ModelDownloadProgress(
                catalogId: entry.id,
                modelName: entry.name,
                status: ModelDownloadStatus.downloading,
                downloadedBytes: received,
                totalBytes: total > 0 ? total : received,
                stageMessage: 'Downloading tokenizer...',
              ),
            );
          },
        );
      }

      _updateDownload(_downloads[entry.id]!.copyWith(status: ModelDownloadStatus.verifying, stageMessage: 'Verifying SHA-256 checksum...'));

      final modelSha256 = await computeFileSha256(modelFile);
      if (entry.expectedSha256 != null && entry.expectedSha256!.trim().isNotEmpty) {
        if (modelSha256.toLowerCase() != entry.expectedSha256!.trim().toLowerCase()) {
          await _safeDelete(modelFile);
          throw ModelCompatibilityException(
            'Downloaded model failed SHA-256 checksum verification for "${entry.name}". Expected ${entry.expectedSha256}, got $modelSha256.',
            modelId: entry.id,
            architecture: entry.architecture,
          );
        }
      }

      if (tokenizerFile != null) {
        if (entry.tokenizerSha256 != null && entry.tokenizerSha256!.trim().isNotEmpty) {
          final tokSha = await computeFileSha256(tokenizerFile);
          if (tokSha.toLowerCase() != entry.tokenizerSha256!.trim().toLowerCase()) {
            await _safeDelete(tokenizerFile);
            throw ModelCompatibilityException(
              'Downloaded tokenizer failed SHA-256 checksum verification for "${entry.name}".',
              modelId: entry.id,
            );
          }
        }
        // Validate tokenizer parses cleanly before registering the model.
        OnnxTokenizer.fromTokenizerJson(await tokenizerFile.readAsString());
      }

      await _validateOnnxFile(modelFile);
      final totalSize =
          await modelFile.length() + (tokenizerFile != null && await tokenizerFile.exists() ? await tokenizerFile.length() : 0);

      final asset = ModelAsset(
        id: entry.id,
        name: entry.name,
        role: entry.role,
        format: entry.format,
        modelPath: modelFile.path,
        tokenizerPath: tokenizerFile?.path,
        modelSize: totalSize,
        modelArchitecture: entry.architecture,
        quantization: entry.quantization,
        license: entry.license,
        checksum: modelSha256,
        downloadSource: entry.downloadUrl,
        embeddingDimensions: entry.embeddingDimensions,
        maxSequenceLength: entry.maxSequenceLength,
        poolingStrategy: entry.poolingStrategy,
        queryPrefix: entry.queryPrefix,
        passagePrefix: entry.passagePrefix,
        installedAt: DateTime.now().toUtc(),
      );

      await _modelRepository.upsertModel(asset);

      if (setAsActiveIfNone) {
        final currentActive = await _modelRepository.getActiveModelForRole(entry.role);
        if (currentActive == null) {
          await _modelRepository.setActiveModelForRole(entry.role, asset.id);
        }
      }

      _updateDownload(
        ModelDownloadProgress(
          catalogId: entry.id,
          modelName: entry.name,
          status: ModelDownloadStatus.completed,
          downloadedBytes: totalSize,
          totalBytes: totalSize,
          stageMessage: 'Installed & verified',
        ),
      );
      return asset;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        final wasPaused = _pauseRequestedIds.remove(entry.id);
        final partialSize = await modelPartFile.exists() ? await modelPartFile.length() : 0;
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
          await _safeDelete(modelPartFile);
          await _safeDelete(tokenizerPartFile);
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
      final msg = e.error is UserFacingException ? (e.error! as UserFacingException).message : (e.message ?? 'Model download failed.');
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
      Log.e('Unexpected error downloading model ${entry.id}', error: e, stackTrace: st);
      _updateDownload(
        ModelDownloadProgress(catalogId: entry.id, modelName: entry.name, status: ModelDownloadStatus.failed, errorMessage: '$e'),
      );
      throw ModelCompatibilityException('Could not install "${entry.name}": $e', modelId: entry.id);
    } finally {
      _activeCancelTokens.remove(entry.id);
    }
  }

  /// Pauses an active catalog download, preserving the `.part` file for HTTP Range resume.
  @override
  void pauseDownload(String catalogId) {
    final token = _activeCancelTokens[catalogId];
    if (token == null || token.isCancelled) return;
    _pauseRequestedIds.add(catalogId);
    token.cancel('paused');
  }

  /// Cancels an active or paused catalog download and removes any partial files on disk.
  @override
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
    final entry = EmbeddingModelCatalog.findById(catalogId);
    if (entry != null) {
      final root = await _storageRootProvider();
      final modelDir = Directory(p.join(root.path, 'models', entry.role.storageKey, entry.id));
      await _safeDelete(File(p.join(modelDir.path, 'model.onnx.part')));
      await _safeDelete(File(p.join(modelDir.path, 'tokenizer.json.part')));
    }
  }

  /// Imports a user-selected local `.onnx` + tokenizer (`tokenizer.json` or `vocab.txt`)
  /// bundle in place without copying files into app storage, verifies checksum & format,
  /// and registers it completely offline.
  Future<ModelAsset> importLocalOnnxModel(LocalOnnxImportRequest request) async {
    final lowerModelName = request.onnxFileName.toLowerCase();
    if (!lowerModelName.endsWith('.onnx')) {
      throw const ModelCompatibilityException('Selected model file must have a .onnx extension.');
    }

    final lowerTokName = request.tokenizerFileName.toLowerCase();
    final isJsonTokenizer = lowerTokName.endsWith('.json');
    final isVocabTxt = lowerTokName.endsWith('.txt');
    if (!isJsonTokenizer && !isVocabTxt) {
      throw const ModelCompatibilityException('Tokenizer file must be a HuggingFace tokenizer.json or BERT vocab.txt file.');
    }

    final modelAvailability = await _fileSystem.checkFileAvailability(request.onnxModelLocator);
    if (modelAvailability != FileAvailabilityStatus.accessible) {
      throw StorageAccessException('Selected ONNX model file is not accessible.', locator: request.onnxModelLocator.rawValue);
    }
    final tokAvailability = await _fileSystem.checkFileAvailability(request.tokenizerLocator);
    if (tokAvailability != FileAvailabilityStatus.accessible) {
      throw StorageAccessException('Selected tokenizer file is not accessible.', locator: request.tokenizerLocator.rawValue);
    }

    final fs = _fileSystem;
    if (fs case final INativeFileDescriptorAdapter fdAdapter) {
      if (request.onnxModelLocator.isAndroidSaf && !await fdAdapter.hasPersistedReadPermission(request.onnxModelLocator)) {
        throw StorageAccessException(
          'This file picker only granted temporary access to the ONNX file. Select it via Android Files / Documents so FolioAgent can link it without copying.',
          locator: request.onnxModelLocator.rawValue,
        );
      }
      if (request.tokenizerLocator.isAndroidSaf && !await fdAdapter.hasPersistedReadPermission(request.tokenizerLocator)) {
        throw StorageAccessException(
          'This file picker only granted temporary access to the tokenizer file. Select it via Android Files / Documents so FolioAgent can link it without copying.',
          locator: request.tokenizerLocator.rawValue,
        );
      }
    }

    final modelId = 'local_${request.role.storageKey}_${_uuid.v4().substring(0, 8)}';

    try {
      final modelInfo = await _hashAndPeekLocator(request.onnxModelLocator);
      final modelSha = modelInfo.sha256;
      if (request.expectedSha256 != null && request.expectedSha256!.trim().isNotEmpty) {
        if (modelSha.toLowerCase() != request.expectedSha256!.trim().toLowerCase()) {
          throw ModelCompatibilityException(
            'Imported ONNX file failed SHA-256 verification. Expected ${request.expectedSha256}, got $modelSha.',
            modelId: modelId,
          );
        }
      }

      final tokText = await _readLocatorAsString(request.tokenizerLocator);
      if (tokText.isEmpty) {
        throw const ModelCompatibilityException('Imported tokenizer file is empty.');
      }
      if (isJsonTokenizer) {
        OnnxTokenizer.fromTokenizerJson(tokText);
      } else {
        OnnxTokenizer.fromVocabTxt(tokText);
      }

      final inspection = await _validateOnnxHeaderAndGraph(
        locator: request.onnxModelLocator,
        headerBytes: modelInfo.leadingBytes,
        fileSize: modelInfo.byteSize,
      );
      final totalSize = modelInfo.byteSize + utf8.encode(tokText).length;
      final resolvedDims = request.role == ModelRole.embedding
          ? (request.embeddingDimensions ?? inspection?.inferredOutputDimensions ?? 384)
          : null;

      final asset = ModelAsset(
        id: modelId,
        name: request.displayName.trim().isEmpty ? p.basenameWithoutExtension(request.onnxFileName) : request.displayName.trim(),
        role: request.role,
        format: ModelFormat.onnx,
        modelPath: request.onnxModelLocator.rawValue,
        tokenizerPath: request.tokenizerLocator.rawValue,
        modelSize: totalSize,
        modelArchitecture: request.architecture,
        quantization: request.quantization ?? 'ONNX',
        license: request.license ?? 'Local import',
        checksum: modelSha,
        downloadSource: 'local_import',
        embeddingDimensions: resolvedDims,
        maxSequenceLength: request.maxSequenceLength,
        poolingStrategy: request.poolingStrategy,
        queryPrefix: request.queryPrefix,
        passagePrefix: request.passagePrefix,
        installedAt: DateTime.now().toUtc(),
      );

      await _modelRepository.upsertModel(asset);

      if (request.setAsActive) {
        await _modelRepository.setActiveModelForRole(request.role, asset.id);
      }

      return asset;
    } catch (e) {
      if (e is ModelCompatibilityException || e is StorageAccessException) rethrow;
      throw ModelCompatibilityException('Failed to import local ONNX bundle: $e', modelId: modelId);
    }
  }

  /// Loads and parses the companion [OnnxTokenizer] for an installed or linked [ModelAsset].
  Future<OnnxTokenizer> loadTokenizerForModel(ModelAsset asset) async {
    final tokPath = asset.tokenizerPath;
    if (tokPath == null || tokPath.trim().isEmpty) {
      throw ModelCompatibilityException('Model "${asset.name}" is missing a tokenizer file path.', modelId: asset.id);
    }
    final String content;
    if (asset.isAndroidSafTokenizer) {
      final locator = DocumentLocator.androidSafDocument(tokPath);
      final availability = await _fileSystem.checkFileAvailability(locator);
      if (availability != FileAvailabilityStatus.accessible) {
        throw ModelCompatibilityException('Linked tokenizer file is not accessible for "${asset.name}".', modelId: asset.id);
      }
      content = await _readLocatorAsString(locator);
    } else {
      final tokFile = File(tokPath);
      if (await tokFile.exists()) {
        content = await tokFile.readAsString();
      } else {
        final locator = DocumentLocator.nativePath(tokPath);
        final availability = await _fileSystem.checkFileAvailability(locator);
        if (availability != FileAvailabilityStatus.accessible) {
          throw ModelCompatibilityException('Tokenizer file not found on disk for "${asset.name}".', modelId: asset.id);
        }
        content = await _readLocatorAsString(locator);
      }
    }
    if (tokPath.toLowerCase().endsWith('.txt')) {
      return OnnxTokenizer.fromVocabTxt(content);
    }
    return OnnxTokenizer.fromTokenizerJson(content);
  }

  /// Switches the active model for [role]. Callers trigger chunk-only re-embedding when [role] is [ModelRole.embedding].
  @override
  Future<void> setActiveModel(ModelRole role, String? modelAssetId) {
    return _modelRepository.setActiveModelForRole(role, modelAssetId);
  }

  /// Deletes an installed model's DB row (cascading configs & embeddings), removing
  /// app-managed files from disk while never touching externally linked user files.
  @override
  Future<void> deleteModel(String modelId) async {
    final asset = await _modelRepository.getModelById(modelId);
    await _modelRepository.deleteModel(modelId);
    if (asset != null) {
      if (asset.isAndroidSafModel || asset.isAndroidSafTokenizer) {
        final fs = _fileSystem;
        if (fs case final INativeFileDescriptorAdapter fdAdapter) {
          final remaining = await _modelRepository.getModels();
          if (asset.isAndroidSafModel && !remaining.any((m) => m.modelPath == asset.modelPath)) {
            await fdAdapter.releaseDocumentPermission(DocumentLocator.androidSafDocument(asset.modelPath));
          }
          if (asset.isAndroidSafTokenizer && !remaining.any((m) => m.tokenizerPath == asset.tokenizerPath)) {
            await fdAdapter.releaseDocumentPermission(DocumentLocator.androidSafDocument(asset.tokenizerPath!));
          }
        }
        return;
      }

      try {
        final modelFile = File(asset.modelPath);
        final parentDir = modelFile.parent;
        final root = await _storageRootProvider();
        final modelsRoot = p.normalize(p.join(root.path, 'models'));
        // Only recursively delete directories strictly inside app-managed `models/` storage.
        if (p.isWithin(modelsRoot, p.normalize(asset.modelPath)) &&
            p.isWithin(modelsRoot, p.normalize(parentDir.path)) &&
            await parentDir.exists()) {
          await parentDir.delete(recursive: true);
        }
      } catch (e) {
        Log.w('Could not remove model files from disk for $modelId: $e');
      }
    }
  }

  /// Computes lowercase hex SHA-256 digest of [file] using streaming chunks.
  static Future<String> computeFileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  Future<({String sha256, int byteSize, List<int> leadingBytes})> _hashAndPeekLocator(DocumentLocator locator) async {
    final fs = _fileSystem;
    if (fs is AndroidSafFileSystemAdapter && locator.isAndroidSaf) {
      final nativeSha = await fs.computeSha256(locator);
      if (nativeSha != null && nativeSha.isNotEmpty) {
        final meta = await fs.getFileMetadata(locator);
        final header = await fs.readChunkAt(locator, offset: 0, length: 32);
        final size = meta?.fileSize ?? header.length;
        if (size == 0) {
          throw const ModelCompatibilityException('Imported model or tokenizer file is empty.');
        }
        return (sha256: nativeSha, byteSize: size, leadingBytes: header);
      }
    }

    final digestSink = _DigestAccumulatorSink();
    final byteConversionSink = sha256.startChunkedConversion(digestSink);
    final leading = <int>[];
    var bytesRead = 0;

    await for (final chunk in _fileSystem.openReadStream(locator)) {
      if (leading.length < 32) {
        final take = (32 - leading.length).clamp(0, chunk.length);
        leading.addAll(chunk.sublist(0, take));
      }
      byteConversionSink.add(chunk);
      bytesRead += chunk.length;
    }
    byteConversionSink.close();

    if (bytesRead == 0) {
      throw const ModelCompatibilityException('Imported model or tokenizer file is empty.');
    }
    return (sha256: digestSink.digest.toString().toLowerCase(), byteSize: bytesRead, leadingBytes: leading);
  }

  Future<String> _readLocatorAsString(DocumentLocator locator) async {
    final chunks = <int>[];
    await for (final chunk in _fileSystem.openReadStream(locator)) {
      chunks.addAll(chunk);
    }
    return utf8.decode(chunks);
  }

  Future<OnnxModelInspection?> _validateOnnxHeaderAndGraph({
    required DocumentLocator locator,
    required List<int> headerBytes,
    required int fileSize,
  }) async {
    if (fileSize < 16) {
      throw const ModelCompatibilityException('Model file is too small to be a valid ONNX protobuf.');
    }
    _validateOnnxLeadingBytes(headerBytes);

    if (_onnxBackend != null) {
      final canInspectPath = locator.isAndroidSaf || await File(locator.rawValue).exists();
      if (canInspectPath) {
        try {
          return await _onnxBackend.inspectModel(locator.rawValue);
        } catch (e) {
          if (e is ModelCompatibilityException) rethrow;
          final text = '$e';
          if (!text.contains('MissingPluginException')) {
            throw ModelCompatibilityException('ONNX Runtime rejected model file: $e');
          }
        }
      }
    }
    return null;
  }

  static void _validateOnnxLeadingBytes(List<int> header) {
    if (header.length >= 4 && header[0] == 0x47 && header[1] == 0x47 && header[2] == 0x55 && header[3] == 0x46) {
      throw const ModelCompatibilityException(
        'This file is a GGUF chat model, not an ONNX embedding/reranker model. Import GGUF files in the Chat LLM section.',
      );
    }
    final asciiStart = latin1.decode(header, allowInvalid: true).trimLeft().toLowerCase();
    if (asciiStart.startsWith('<!doctype') || asciiStart.startsWith('<html')) {
      throw const ModelCompatibilityException('Downloaded file is an HTML page rather than a binary ONNX model.');
    }
  }

  Future<OnnxModelInspection?> _validateOnnxFile(File file) async {
    final size = await file.length();
    if (size < 16) {
      throw const ModelCompatibilityException('Model file is too small to be a valid ONNX protobuf.');
    }

    // Read leading bytes to reject obviously wrong file formats (e.g. HTML error page, plain JSON, GGUF magic).
    final raf = await file.open();
    try {
      final header = await raf.read(16);
      _validateOnnxLeadingBytes(header);
    } finally {
      await raf.close();
    }

    // When a live native ONNX backend is available, verify the graph opens cleanly too.
    if (_onnxBackend != null) {
      try {
        return await _onnxBackend.inspectModel(file.path);
      } catch (e) {
        // Re-throw genuine compatibility errors; ignore MissingPluginException in headless VM tests.
        if (e is ModelCompatibilityException) rethrow;
        final text = '$e';
        if (!text.contains('MissingPluginException')) {
          throw ModelCompatibilityException('ONNX Runtime rejected model file: $e');
        }
      }
    }
    return null;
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

    final isPartialResponse = response.statusCode == 206;
    if (!isPartialResponse) {
      existingLength = 0;
    }

    final contentLengthHeader = int.tryParse(response.headers.value(Headers.contentLengthHeader) ?? '') ?? 0;
    final totalBytes = contentLengthHeader > 0 ? (existingLength + contentLengthHeader) : fallbackTotalBytes;

    final body = response.data;
    if (body == null) {
      throw const ModelCompatibilityException('Download response stream was empty.');
    }

    final sink = partFile.openWrite(mode: isPartialResponse ? FileMode.append : FileMode.write);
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

  @override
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

class _DigestAccumulatorSink implements Sink<Digest> {
  Digest? _digest;

  Digest get digest => _digest ?? Digest(const []);

  @override
  void add(Digest data) {
    _digest = data;
  }

  @override
  void close() {}
}
