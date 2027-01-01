import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:folio_agent/client/dio_client.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform/i_local_model_runtime.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/models/inspectors/gguf_inspector.dart';
import 'package:folio_agent/services/models/inspectors/litert_lm_inspector.dart';
import 'package:folio_agent/services/platform/android/android_saf_adapter.dart';
import 'package:folio_agent/services/platform/runtimes/llama/gpu_safe_mode_store.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// User-supplied specification for importing a local `.gguf` chat model.
class LocalGgufImportRequest {
  final String displayName;
  final DocumentLocator ggufLocator;
  final String fileName;
  final String? expectedSha256;
  final String? license;
  final bool setAsActive;

  const LocalGgufImportRequest({
    required this.displayName,
    required this.ggufLocator,
    required this.fileName,
    this.expectedSha256,
    this.license,
    this.setAsActive = true,
  });
}

/// User-supplied specification for downloading a custom GGUF URL.
class CustomUrlGgufDownloadRequest {
  final String displayName;
  final String downloadUrl;
  final String? expectedSha256;
  final String? license;
  final bool setAsActiveIfNone;

  const CustomUrlGgufDownloadRequest({
    required this.displayName,
    required this.downloadUrl,
    this.expectedSha256,
    this.license,
    this.setAsActiveIfNone = true,
  });
}

/// Outcome of validating an installed local model binary on disk.
class ModelValidationResult {
  final String modelId;
  final bool isValid;
  final bool fileExists;
  final bool checksumMatches;
  final int actualFileSizeBytes;
  final GgufModelMetadata? ggufMetadata;
  final String message;

  const ModelValidationResult({
    required this.modelId,
    required this.isValid,
    required this.fileExists,
    required this.checksumMatches,
    this.actualFileSizeBytes = 0,
    this.ggufMetadata,
    required this.message,
  });
}

/// Storage consumption summary across all separated local model roles.
class ModelStorageBreakdown {
  final int embeddingBytes;
  final int chatLlmBytes;
  final int rerankerBytes;
  final int ocrBytes;

  /// Total size of externally linked (zero-copy imported) models residing outside app storage.
  final int linkedExternalBytes;

  /// Count of externally linked (zero-copy imported) models.
  final int linkedExternalCount;
  final int? freeDiskBytes;

  const ModelStorageBreakdown({
    this.embeddingBytes = 0,
    this.chatLlmBytes = 0,
    this.rerankerBytes = 0,
    this.ocrBytes = 0,
    this.linkedExternalBytes = 0,
    this.linkedExternalCount = 0,
    this.freeDiskBytes,
  });

  int get totalUsedBytes => embeddingBytes + chatLlmBytes + rerankerBytes + ocrBytes;
}

/// Manages local GGUF Chat LLM models: curated & custom-URL resumable downloads
/// with SHA-256 verification, offline local `.gguf` import, binary GGUF header
/// inspection, per-model presets & advanced configuration, validation, and disk
/// lifecycle.
///
/// Never downloads or loads any model without an explicit user action.
class LocalLlmModelManager implements IModelManager {
  static const Uuid _uuid = Uuid();

  final IModelRepository _modelRepository;
  final IFileSystemAdapter _fileSystem;
  final IHardwareDetector _hardwareDetector;
  final ILocalModelRuntime? _runtime;
  final GgufInspector _ggufInspector;
  final LiteRtLmInspector _liteRtLmInspector;
  final IGpuSafeModeStore _gpuSafeModeStore;
  final Future<Directory> Function() _storageRootProvider;
  final Dio Function()? _dioFactory;
  final bool _isMobile;

  final StreamController<Map<String, ModelDownloadProgress>> _downloadController =
      StreamController<Map<String, ModelDownloadProgress>>.broadcast();
  final Map<String, ModelDownloadProgress> _downloads = {};
  final Map<String, CancelToken> _activeCancelTokens = {};
  final Set<String> _pauseRequestedIds = {};
  bool _disposed = false;

  LocalLlmModelManager({
    required IModelRepository modelRepository,
    required IFileSystemAdapter fileSystem,
    required IHardwareDetector hardwareDetector,
    required Future<Directory> Function() storageRootProvider,
    ILocalModelRuntime? runtime,
    GgufInspector ggufInspector = const GgufInspector(),
    LiteRtLmInspector liteRtLmInspector = const LiteRtLmInspector(),
    IGpuSafeModeStore? gpuSafeModeStore,
    Dio Function()? dioFactory,
    bool? isMobile,
  }) : _modelRepository = modelRepository,
       _fileSystem = fileSystem,
       _hardwareDetector = hardwareDetector,
       _storageRootProvider = storageRootProvider,
       _runtime = runtime,
       _ggufInspector = ggufInspector,
       _liteRtLmInspector = liteRtLmInspector,
       _gpuSafeModeStore = gpuSafeModeStore ?? const SharedPreferencesGpuSafeModeStore(),
       _dioFactory = dioFactory,
       _isMobile = isMobile ?? (isAndroid || isIOS);

  @override
  Map<String, ModelDownloadProgress> get currentDownloads => Map.unmodifiable(_downloads);

  @override
  Stream<Map<String, ModelDownloadProgress>> get downloadStreams => _downloadController.stream;

  @override
  Future<int> estimateAvailableRamBytes() => _hardwareDetector.getAvailableRamBytes();

  @override
  Future<ModelHardwareSuitability> evaluateSuitability(ModelCatalogEntry entry) async {
    final storageRoot = await _storageRootProvider();
    final hardware = await _hardwareDetector.detect(storagePath: storageRoot.path);
    return ModelMemoryGuard.evaluateCatalogEntry(hardware: hardware, entry: entry, isMobile: _isMobile).suitability;
  }

  /// Downloads a curated catalog local Chat LLM (`.gguf` or `.litertlm`) on explicit user action.
  Future<ModelAsset?> downloadCatalogModel(ModelCatalogEntry entry, {bool setAsActiveIfNone = true}) {
    final format = entry.format.isChatLlmFormat ? entry.format : _inferFormatFromUrlOrName(entry.downloadUrl);
    return _downloadChatModelInternal(
      taskId: entry.id,
      displayName: entry.name,
      url: entry.downloadUrl,
      format: format,
      expectedSha256: entry.expectedSha256,
      fallbackSizeBytes: entry.sizeBytes,
      license: entry.license,
      fallbackArchitecture: entry.architecture,
      fallbackQuantization: entry.quantization,
      fallbackMaxContext: entry.maxSequenceLength,
      setAsActiveIfNone: setAsActiveIfNone,
    );
  }

  /// Downloads a Chat LLM (`.gguf` or `.litertlm`) from a user-provided HTTP(S) URL with
  /// resumable range support, optional SHA-256 verification, and post-download header inspection.
  Future<ModelAsset?> downloadCustomUrlModel(CustomUrlGgufDownloadRequest request) {
    final normalizedUrl = _validateDownloadUrl(request.downloadUrl);
    final format = _inferFormatFromUrlOrName(normalizedUrl);
    final derivedName = request.displayName.trim().isNotEmpty ? request.displayName.trim() : _deriveNameFromUrl(normalizedUrl);
    final prefix = format == ModelFormat.litertlm ? 'custom_litertlm' : 'custom_gguf';
    final taskId = '${prefix}_${_uuid.v4().substring(0, 8)}';

    final trimmedSha = request.expectedSha256?.trim();
    final trimmedLicense = request.license?.trim();

    return _downloadChatModelInternal(
      taskId: taskId,
      displayName: derivedName,
      url: normalizedUrl,
      format: format,
      expectedSha256: (trimmedSha == null || trimmedSha.isEmpty) ? null : trimmedSha,
      fallbackSizeBytes: 0,
      license: (trimmedLicense == null || trimmedLicense.isEmpty) ? 'Custom URL' : trimmedLicense,
      fallbackArchitecture: format == ModelFormat.litertlm ? 'litertlm' : 'llama',
      fallbackQuantization: GgufFileType.inferFromFileName(normalizedUrl),
      fallbackMaxContext: GgufModelMetadata.defaultContextFallback,
      setAsActiveIfNone: request.setAsActiveIfNone,
    );
  }

  /// Resumes a previously paused or interrupted persisted [ModelDownloadTaskRecord].
  Future<ModelAsset?> resumeDownloadTask(ModelDownloadTaskRecord task, {bool setAsActiveIfNone = true}) {
    final catalogEntry = LocalLlmCatalog.findById(task.id);
    final format = task.format.isChatLlmFormat
        ? task.format
        : (catalogEntry?.format.isChatLlmFormat == true ? catalogEntry!.format : _inferFormatFromUrlOrName(task.sourceUrl));
    return _downloadChatModelInternal(
      taskId: task.id,
      displayName: task.displayName,
      url: task.sourceUrl,
      format: format,
      expectedSha256: task.expectedSha256,
      fallbackSizeBytes: task.totalBytes > 0 ? task.totalBytes : (catalogEntry?.sizeBytes ?? 0),
      license: catalogEntry?.license ?? 'Custom URL',
      fallbackArchitecture: catalogEntry?.architecture ?? (format == ModelFormat.litertlm ? 'litertlm' : 'llama'),
      fallbackQuantization: catalogEntry?.quantization ?? GgufFileType.inferFromFileName(task.sourceUrl),
      fallbackMaxContext: catalogEntry?.maxSequenceLength ?? GgufModelMetadata.defaultContextFallback,
      setAsActiveIfNone: setAsActiveIfNone,
    );
  }

  Future<ModelAsset?> _downloadChatModelInternal({
    required String taskId,
    required String displayName,
    required String url,
    required ModelFormat format,
    required String? expectedSha256,
    required int fallbackSizeBytes,
    required String? license,
    required String fallbackArchitecture,
    required String? fallbackQuantization,
    required int fallbackMaxContext,
    required bool setAsActiveIfNone,
  }) async {
    if (_disposed) return null;
    if (_activeCancelTokens.containsKey(taskId)) return null;

    final normalizedUrl = _validateDownloadUrl(url);
    final storageRoot = await _storageRootProvider();
    final hardware = await _hardwareDetector.detect(storagePath: storageRoot.path);
    if (fallbackSizeBytes > 0) {
      ModelMemoryGuard.assertSufficientDiskSpace(hardware: hardware, requiredBytes: fallbackSizeBytes, modelName: displayName);
    }

    final modelDir = Directory(p.join(storageRoot.path, 'models', ModelRole.chatLlm.storageKey, taskId));
    await modelDir.create(recursive: true);

    final ext = format == ModelFormat.litertlm ? 'litertlm' : 'gguf';
    final formatLabel = format.displayLabel;
    final modelFile = File(p.join(modelDir.path, 'model.$ext'));
    final partFile = File(p.join(modelDir.path, 'model.$ext.part'));

    final cancelToken = CancelToken();
    _activeCancelTokens[taskId] = cancelToken;
    _pauseRequestedIds.remove(taskId);

    final now = DateTime.now().toUtc();
    final existingPartial = await partFile.exists() ? await partFile.length() : 0;

    final existingTask = await _modelRepository.getDownloadTaskById(taskId);
    final createdAt = existingTask?.createdAt ?? now;
    await _modelRepository.upsertDownloadTask(
      ModelDownloadTaskRecord(
        id: taskId,
        displayName: displayName,
        role: ModelRole.chatLlm,
        format: format,
        sourceUrl: normalizedUrl,
        destinationPath: modelFile.path,
        expectedSha256: expectedSha256,
        downloadedBytes: existingPartial,
        totalBytes: fallbackSizeBytes,
        status: ModelDownloadStatus.downloading,
        createdAt: createdAt,
        updatedAt: now,
      ),
    );

    _updateDownload(
      ModelDownloadProgress(
        catalogId: taskId,
        modelName: displayName,
        status: ModelDownloadStatus.downloading,
        downloadedBytes: existingPartial,
        totalBytes: fallbackSizeBytes,
        stageMessage: existingPartial > 0 ? 'Resuming $formatLabel download...' : 'Downloading $formatLabel model...',
      ),
    );

    final dio =
        _dioFactory?.call() ?? DioClient.createDio(connectTimeout: const Duration(seconds: 30), receiveTimeout: const Duration(hours: 2));

    var lastPersistedBytes = existingPartial;
    var lastTotalBytes = fallbackSizeBytes;

    try {
      await _downloadFileResumable(
        dio: dio,
        url: normalizedUrl,
        partFile: partFile,
        finalFile: modelFile,
        cancelToken: cancelToken,
        fallbackTotalBytes: fallbackSizeBytes,
        onProgress: (received, total) {
          lastTotalBytes = total > 0 ? total : fallbackSizeBytes;
          _updateDownload(
            ModelDownloadProgress(
              catalogId: taskId,
              modelName: displayName,
              status: ModelDownloadStatus.downloading,
              downloadedBytes: received,
              totalBytes: lastTotalBytes,
              stageMessage: 'Downloading $formatLabel model...',
            ),
          );
          if (received - lastPersistedBytes >= 1024 * 1024) {
            lastPersistedBytes = received;
            unawaited(
              _modelRepository.upsertDownloadTask(
                ModelDownloadTaskRecord(
                  id: taskId,
                  displayName: displayName,
                  role: ModelRole.chatLlm,
                  format: format,
                  sourceUrl: normalizedUrl,
                  destinationPath: modelFile.path,
                  expectedSha256: expectedSha256,
                  downloadedBytes: received,
                  totalBytes: lastTotalBytes,
                  status: ModelDownloadStatus.downloading,
                  createdAt: createdAt,
                  updatedAt: DateTime.now().toUtc(),
                ),
              ),
            );
          }
        },
      );

      _updateDownload(
        _downloads[taskId]!.copyWith(
          status: ModelDownloadStatus.verifying,
          stageMessage: 'Verifying SHA-256 & inspecting $formatLabel header...',
        ),
      );

      final sha256Hex = await computeFileSha256(modelFile);
      if (expectedSha256 != null && expectedSha256.trim().isNotEmpty) {
        if (sha256Hex.toLowerCase() != expectedSha256.trim().toLowerCase()) {
          await _safeDelete(modelFile);
          throw ModelCompatibilityException(
            'Downloaded $formatLabel failed SHA-256 verification for "$displayName". Expected $expectedSha256, got $sha256Hex.',
            modelId: taskId,
          );
        }
      }

      final GgufModelMetadata metadata;
      try {
        metadata = format == ModelFormat.litertlm
            ? await _liteRtLmInspector.inspectFile(modelFile, fileName: Uri.tryParse(normalizedUrl)?.pathSegments.lastOrNull ?? displayName)
            : await _ggufInspector.inspectFile(modelFile);
      } catch (e) {
        await _safeDelete(modelFile);
        rethrow;
      }

      final actualSize = await modelFile.length();
      final asset = ModelAsset(
        id: taskId,
        name: displayName,
        role: ModelRole.chatLlm,
        format: format,
        modelPath: modelFile.path,
        modelSize: actualSize,
        modelArchitecture: metadata.architecture != 'unknown' ? metadata.architecture : fallbackArchitecture,
        quantization: metadata.quantization != 'Unknown' ? metadata.quantization : (fallbackQuantization ?? formatLabel),
        license: metadata.license ?? license,
        checksum: sha256Hex,
        downloadSource: normalizedUrl,
        maxSequenceLength: metadata.maxContextLength > 0 ? metadata.maxContextLength : fallbackMaxContext,
        metadataJson: metadata.toJsonString(),
        installedAt: DateTime.now().toUtc(),
      );

      await _modelRepository.upsertModel(asset);
      await _ensureDefaultConfigPersisted(asset: asset, metadata: metadata, hardware: hardware);
      await _modelRepository.deleteDownloadTask(taskId);

      if (setAsActiveIfNone) {
        final currentActive = await _modelRepository.getActiveModelForRole(ModelRole.chatLlm);
        if (currentActive == null) {
          await _modelRepository.setActiveModelForRole(ModelRole.chatLlm, asset.id);
        }
      }

      _updateDownload(
        ModelDownloadProgress(
          catalogId: taskId,
          modelName: displayName,
          status: ModelDownloadStatus.completed,
          downloadedBytes: actualSize,
          totalBytes: actualSize,
          stageMessage: 'Installed & verified',
        ),
      );
      return asset;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        final wasPaused = _pauseRequestedIds.remove(taskId);
        final partialSize = await partFile.exists() ? await partFile.length() : 0;
        if (wasPaused) {
          await _modelRepository.upsertDownloadTask(
            ModelDownloadTaskRecord(
              id: taskId,
              displayName: displayName,
              role: ModelRole.chatLlm,
              format: ModelFormat.gguf,
              sourceUrl: normalizedUrl,
              destinationPath: modelFile.path,
              expectedSha256: expectedSha256,
              downloadedBytes: partialSize,
              totalBytes: lastTotalBytes,
              status: ModelDownloadStatus.paused,
              createdAt: createdAt,
              updatedAt: DateTime.now().toUtc(),
            ),
          );
          _updateDownload(
            ModelDownloadProgress(
              catalogId: taskId,
              modelName: displayName,
              status: ModelDownloadStatus.paused,
              downloadedBytes: partialSize,
              totalBytes: lastTotalBytes,
              stageMessage: 'Download paused',
            ),
          );
        } else {
          await _safeDelete(partFile);
          await _modelRepository.deleteDownloadTask(taskId);
          _updateDownload(
            ModelDownloadProgress(
              catalogId: taskId,
              modelName: displayName,
              status: ModelDownloadStatus.cancelled,
              stageMessage: 'Download cancelled',
            ),
          );
        }
        return null;
      }

      final msg = e.error is UserFacingException ? (e.error! as UserFacingException).message : (e.message ?? 'Model download failed.');
      final partialSize = await partFile.exists() ? await partFile.length() : 0;
      await _modelRepository.upsertDownloadTask(
        ModelDownloadTaskRecord(
          id: taskId,
          displayName: displayName,
          role: ModelRole.chatLlm,
          format: ModelFormat.gguf,
          sourceUrl: normalizedUrl,
          destinationPath: modelFile.path,
          expectedSha256: expectedSha256,
          downloadedBytes: partialSize,
          totalBytes: lastTotalBytes,
          status: ModelDownloadStatus.failed,
          errorMessage: msg,
          createdAt: createdAt,
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      _updateDownload(
        ModelDownloadProgress(
          catalogId: taskId,
          modelName: displayName,
          status: ModelDownloadStatus.failed,
          downloadedBytes: partialSize,
          totalBytes: lastTotalBytes,
          errorMessage: msg,
        ),
      );
      throw ModelCompatibilityException('Could not download "$displayName": $msg', modelId: taskId);
    } on UserFacingException catch (e) {
      await _modelRepository.deleteDownloadTask(taskId);
      _updateDownload(
        ModelDownloadProgress(catalogId: taskId, modelName: displayName, status: ModelDownloadStatus.failed, errorMessage: e.message),
      );
      rethrow;
    } catch (e, st) {
      Log.e('Unexpected error downloading GGUF model $taskId', error: e, stackTrace: st);
      _updateDownload(
        ModelDownloadProgress(catalogId: taskId, modelName: displayName, status: ModelDownloadStatus.failed, errorMessage: '$e'),
      );
      throw ModelCompatibilityException('Could not install "$displayName": $e', modelId: taskId);
    } finally {
      _activeCancelTokens.remove(taskId);
    }
  }

  /// Imports a user-selected local `.gguf` or `.litertlm` file via [IFileSystemAdapter]
  /// (Android SAF or desktop filesystem) in place without copying it into app storage,
  /// computes SHA-256, inspects header metadata, and registers the model 100% offline.
  Future<ModelAsset> importLocalChatModel(LocalGgufImportRequest request) async {
    final lowerName = request.fileName.toLowerCase();
    final ModelFormat format;
    if (lowerName.endsWith('.litertlm')) {
      format = ModelFormat.litertlm;
    } else if (lowerName.endsWith('.gguf')) {
      format = ModelFormat.gguf;
    } else {
      throw const ModelCompatibilityException('Selected model file must have a .gguf or .litertlm extension.');
    }

    final availability = await _fileSystem.checkFileAvailability(request.ggufLocator);
    if (availability != FileAvailabilityStatus.accessible) {
      throw StorageAccessException('Selected ${format.displayLabel} model file is not accessible.', locator: request.ggufLocator.rawValue);
    }

    final fs = _fileSystem;
    if (request.ggufLocator.isAndroidSaf && fs is INativeFileDescriptorAdapter) {
      final fdAdapter = fs as INativeFileDescriptorAdapter;
      final hasPersisted = await fdAdapter.hasPersistedReadPermission(request.ggufLocator);
      if (!hasPersisted) {
        throw StorageAccessException(
          'This file picker only granted temporary access. Select the model using Android\'s Files / Documents picker so FolioAgent can link it without copying it.',
          locator: request.ggufLocator.rawValue,
        );
      }
    }

    final storageRoot = await _storageRootProvider();
    final hardware = await _hardwareDetector.detect(storagePath: storageRoot.path);
    final srcMeta = await _fileSystem.getFileMetadata(request.ggufLocator);

    final prefix = format == ModelFormat.litertlm ? 'local_litertlm' : 'local_gguf';
    final modelId = '${prefix}_${_uuid.v4().substring(0, 8)}';
    final importTaskId = 'local_import_$modelId';
    final displayTitle = request.displayName.trim().isNotEmpty ? request.displayName.trim() : p.basenameWithoutExtension(request.fileName);
    final totalBytes = srcMeta?.fileSize ?? 0;

    _updateDownload(
      ModelDownloadProgress(
        catalogId: importTaskId,
        modelName: displayTitle,
        status: ModelDownloadStatus.verifying,
        downloadedBytes: 0,
        totalBytes: totalBytes,
        stageMessage: 'Verifying SHA-256 & inspecting ${format.displayLabel} header...',
      ),
    );

    try {
      final hashResult = await _hashLocatorWithoutCopy(
        request.ggufLocator,
        knownSizeBytes: totalBytes,
        onProgress: (processedBytes) {
          _updateDownload(
            ModelDownloadProgress(
              catalogId: importTaskId,
              modelName: displayTitle,
              status: ModelDownloadStatus.verifying,
              downloadedBytes: processedBytes,
              totalBytes: totalBytes > 0 ? totalBytes : processedBytes,
              stageMessage: 'Verifying SHA-256 (linking without copy)...',
            ),
          );
        },
      );
      final sha256Hex = hashResult.sha256;
      final actualSize = hashResult.byteSize > 0 ? hashResult.byteSize : totalBytes;

      if (request.expectedSha256 != null && request.expectedSha256!.trim().isNotEmpty) {
        if (sha256Hex.toLowerCase() != request.expectedSha256!.trim().toLowerCase()) {
          throw ModelCompatibilityException(
            'Imported ${format.displayLabel} failed SHA-256 verification. Expected ${request.expectedSha256}, got $sha256Hex.',
            modelId: modelId,
          );
        }
      }

      final metadata = format == ModelFormat.litertlm
          ? await _liteRtLmInspector.inspectLocator(
              request.ggufLocator,
              _fileSystem,
              fileName: request.fileName,
              knownSizeBytes: actualSize,
            )
          : await _ggufInspector.inspectLocator(request.ggufLocator, _fileSystem, fileName: request.fileName, knownSizeBytes: actualSize);
      final resolvedQuant = metadata.quantization != 'Unknown'
          ? metadata.quantization
          : (GgufFileType.inferFromFileName(request.fileName) ?? format.displayLabel);
      final resolvedName = request.displayName.trim().isNotEmpty
          ? request.displayName.trim()
          : (metadata.modelName ?? p.basenameWithoutExtension(request.fileName));

      final asset = ModelAsset(
        id: modelId,
        name: resolvedName,
        role: ModelRole.chatLlm,
        format: format,
        modelPath: request.ggufLocator.rawValue,
        modelSize: actualSize,
        modelArchitecture: metadata.architecture,
        quantization: resolvedQuant,
        license: request.license?.trim().isNotEmpty == true ? request.license!.trim() : (metadata.license ?? 'Local import'),
        checksum: sha256Hex,
        downloadSource: 'local_import',
        maxSequenceLength: metadata.maxContextLength,
        metadataJson: metadata.toJsonString(),
        installedAt: DateTime.now().toUtc(),
      );

      await _modelRepository.upsertModel(asset);
      await _ensureDefaultConfigPersisted(asset: asset, metadata: metadata, hardware: hardware);

      if (request.setAsActive) {
        await _modelRepository.setActiveModelForRole(ModelRole.chatLlm, asset.id);
      }

      return asset;
    } catch (e) {
      if (e is UserFacingException) rethrow;
      throw ModelCompatibilityException('Failed to import local ${format.displayLabel} model: $e', modelId: modelId);
    } finally {
      _removeDownload(importTaskId);
    }
  }

  /// Backward-compatible alias for [importLocalChatModel] supporting `.gguf` and `.litertlm`.
  Future<ModelAsset> importLocalGgufModel(LocalGgufImportRequest request) => importLocalChatModel(request);

  /// Validates an installed or linked local model binary (existence, header magic/KV,
  /// and optional SHA-256 integrity verification).
  Future<ModelValidationResult> validateInstalledModel(ModelAsset asset, {bool verifyChecksum = true}) async {
    final locator = asset.isAndroidSafModel
        ? DocumentLocator.androidSafDocument(asset.modelPath)
        : DocumentLocator.nativePath(asset.modelPath);

    int size = asset.modelSize;
    var resolvedFromVirtualFs = false;
    if (asset.isAndroidSafModel) {
      final availability = await _fileSystem.checkFileAvailability(locator);
      if (availability != FileAvailabilityStatus.accessible) {
        return ModelValidationResult(
          modelId: asset.id,
          isValid: false,
          fileExists: false,
          checksumMatches: false,
          message: availability == FileAvailabilityStatus.permissionRevoked
              ? 'Read permission for this linked model was revoked. Re-import it from Android Files.'
              : 'Linked model file is missing from storage (${asset.modelPath}).',
        );
      }
      final meta = await _fileSystem.getFileMetadata(locator);
      if (meta != null && meta.fileSize > 0) {
        size = meta.fileSize;
      }
    } else {
      final file = File(asset.modelPath);
      if (await file.exists()) {
        size = await file.length();
      } else {
        final availability = await _fileSystem.checkFileAvailability(locator);
        if (availability != FileAvailabilityStatus.accessible) {
          return ModelValidationResult(
            modelId: asset.id,
            isValid: false,
            fileExists: false,
            checksumMatches: false,
            message: 'Model file is missing from storage (${asset.modelPath}).',
          );
        }
        resolvedFromVirtualFs = true;
        final meta = await _fileSystem.getFileMetadata(locator);
        if (meta != null && meta.fileSize > 0) {
          size = meta.fileSize;
        }
      }
    }

    GgufModelMetadata? parsedMeta;
    if (asset.format.isChatLlmFormat) {
      try {
        parsedMeta = asset.format == ModelFormat.litertlm
            ? await _liteRtLmInspector.inspectLocator(locator, _fileSystem, fileName: asset.name, knownSizeBytes: size)
            : await _ggufInspector.inspectLocator(locator, _fileSystem, fileName: asset.name, knownSizeBytes: size);
      } on ModelCompatibilityException catch (e) {
        return ModelValidationResult(
          modelId: asset.id,
          isValid: false,
          fileExists: true,
          checksumMatches: false,
          actualFileSizeBytes: size,
          message: e.message,
        );
      }
    }

    var checksumOk = true;
    if (verifyChecksum && asset.isChecksumVerified) {
      final String actualSha;
      if (asset.isAndroidSafModel || resolvedFromVirtualFs) {
        actualSha = (await _hashLocatorWithoutCopy(locator, knownSizeBytes: size)).sha256;
      } else {
        actualSha = await computeFileSha256(File(asset.modelPath));
      }
      checksumOk = actualSha.toLowerCase() == asset.checksum!.toLowerCase();
      if (!checksumOk) {
        return ModelValidationResult(
          modelId: asset.id,
          isValid: false,
          fileExists: true,
          checksumMatches: false,
          actualFileSizeBytes: size,
          ggufMetadata: parsedMeta,
          message: 'SHA-256 checksum mismatch — model file may be corrupted or modified on disk.',
        );
      }
    }

    if (parsedMeta != null && asset.metadataJson == null) {
      await _modelRepository.upsertModel(asset.copyWith(metadataJson: parsedMeta.toJsonString(), modelSize: size));
    }

    return ModelValidationResult(
      modelId: asset.id,
      isValid: true,
      fileExists: true,
      checksumMatches: checksumOk,
      actualFileSizeBytes: size,
      ggufMetadata: parsedMeta,
      message: asset.isChecksumVerified
          ? 'Valid ${asset.format.displayLabel} binary · SHA-256 verified'
          : 'Valid ${asset.format.displayLabel} binary',
    );
  }

  /// Resolves the saved [LocalModelConfig] for [asset], falling back to safe
  /// hardware-aware preset defaults when not yet customized.
  Future<LocalModelConfig> getConfigForModel(ModelAsset asset, {HardwareCapabilities? hardware}) async {
    final saved = await _modelRepository.getConfigurationForModel(asset.id, asset.role);
    final parsed = LocalModelConfig.tryParseJsonString(saved?.configurationJson);
    if (parsed != null) return parsed;

    final hw = hardware ?? await _hardwareDetector.detect();
    final safeMode = await _gpuSafeModeStore.isSafeModeCpuOnly();
    return LocalModelConfig.forPreset(
      _isMobile ? LocalModelPreset.lowMemory : LocalModelPreset.balanced,
      hardware: hw,
      metadata: asset.ggufMetadata,
      format: asset.format,
      isMobile: _isMobile,
      gpuSafeModeCpuOnly: safeMode,
    );
  }

  /// Persists custom or preset [config] for [asset] without altering active selection.
  Future<void> saveConfigForModel(ModelAsset asset, LocalModelConfig config) async {
    final existing = await _modelRepository.getConfigurationForModel(asset.id, asset.role);
    await _modelRepository.upsertModelConfiguration(
      ModelConfiguration(
        id: existing?.id ?? 'cfg_${asset.role.storageKey}_${asset.id}',
        modelAssetId: asset.id,
        role: asset.role,
        configurationJson: config.toJsonString(),
        isDefault: existing?.isDefault ?? false,
      ),
    );
  }

  /// Computes storage usage breakdown per model role (app-managed copies only)
  /// plus externally linked model stats and host free disk space.
  Future<ModelStorageBreakdown> computeStorageBreakdown() async {
    final all = await _modelRepository.getModels();
    String? modelsRoot;
    int? freeDisk;
    try {
      final root = await _storageRootProvider();
      modelsRoot = p.normalize(p.join(root.path, 'models'));
      freeDisk = await _hardwareDetector.getFreeDiskSpaceBytes(root.path);
    } catch (_) {
      // Headless VM tests may not register path_provider plugins.
    }

    var emb = 0;
    var chat = 0;
    var rerank = 0;
    var ocr = 0;
    var linkedBytes = 0;
    var linkedCount = 0;
    for (final m in all) {
      final isExternal = m.isAndroidSafModel || (modelsRoot != null && !p.isWithin(modelsRoot, p.normalize(m.modelPath)));
      if (isExternal) {
        linkedBytes += m.modelSize;
        linkedCount += 1;
        continue;
      }
      switch (m.role) {
        case ModelRole.embedding:
          emb += m.modelSize;
        case ModelRole.chatLlm:
          chat += m.modelSize;
        case ModelRole.reranker:
          rerank += m.modelSize;
        case ModelRole.ocr:
          ocr += m.modelSize;
        case ModelRole.speechToText:
          ocr += m.modelSize;
      }
    }
    return ModelStorageBreakdown(
      embeddingBytes: emb,
      chatLlmBytes: chat,
      rerankerBytes: rerank,
      ocrBytes: ocr,
      linkedExternalBytes: linkedBytes,
      linkedExternalCount: linkedCount,
      freeDiskBytes: freeDisk,
    );
  }

  @override
  Future<void> setActiveModel(ModelRole role, String? modelAssetId) {
    return _modelRepository.setActiveModelForRole(role, modelAssetId);
  }

  @override
  void pauseDownload(String modelId) {
    final token = _activeCancelTokens[modelId];
    if (token == null || token.isCancelled) return;
    _pauseRequestedIds.add(modelId);
    token.cancel('paused');
  }

  @override
  Future<void> cancelDownload(String modelId) async {
    _pauseRequestedIds.remove(modelId);
    final token = _activeCancelTokens[modelId];
    if (token != null && !token.isCancelled) {
      token.cancel('cancelled');
    }

    final existingTask = await _modelRepository.getDownloadTaskById(modelId);
    if (existingTask != null) {
      await _safeDelete(File(existingTask.partFilePath));
      await _modelRepository.deleteDownloadTask(modelId);
    } else {
      final root = await _storageRootProvider();
      final modelDir = Directory(p.join(root.path, 'models', ModelRole.chatLlm.storageKey, modelId));
      await _safeDelete(File(p.join(modelDir.path, 'model.gguf.part')));
      await _safeDelete(File(p.join(modelDir.path, 'model.litertlm.part')));
    }

    final existing = _downloads[modelId];
    if (existing != null) {
      _updateDownload(
        ModelDownloadProgress(
          catalogId: modelId,
          modelName: existing.modelName,
          status: ModelDownloadStatus.cancelled,
          stageMessage: 'Cancelled',
        ),
      );
    }
  }

  @override
  Future<void> deleteModel(String modelId) async {
    if (_runtime != null && _runtime.loadedModelId == modelId) {
      await _runtime.unloadModel();
    }

    final asset = await _modelRepository.getModelById(modelId);
    await _modelRepository.deleteModel(modelId);
    await _modelRepository.deleteDownloadTask(modelId);

    if (asset != null) {
      if (asset.isAndroidSafModel) {
        final fs = _fileSystem;
        if (fs case final INativeFileDescriptorAdapter fdAdapter) {
          final remaining = await _modelRepository.getModels();
          final stillReferenced = remaining.any((m) => m.modelPath == asset.modelPath);
          if (!stillReferenced) {
            await fdAdapter.releaseDocumentPermission(DocumentLocator.androidSafDocument(asset.modelPath));
          }
        }
      } else {
        try {
          final modelFile = File(asset.modelPath);
          final parentDir = modelFile.parent;
          final root = await _storageRootProvider();
          final modelsRoot = p.normalize(p.join(root.path, 'models'));
          // Only delete files strictly inside app-managed `models/` storage; never touch externally linked user files.
          if (p.isWithin(modelsRoot, p.normalize(asset.modelPath)) &&
              p.isWithin(modelsRoot, p.normalize(parentDir.path)) &&
              await parentDir.exists()) {
            await parentDir.delete(recursive: true);
          }
        } catch (e) {
          Log.w('Could not remove GGUF model files from disk for $modelId: $e');
        }
      }
    }
  }

  /// Computes lowercase hex SHA-256 digest of [file] using streaming chunks.
  static Future<String> computeFileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  /// Persists a hardware-appropriate default [LocalModelConfig] for [asset] when
  /// none has been saved yet (used by local and ZIP model imports).
  Future<void> ensureDefaultConfigForAsset({required ModelAsset asset, required GgufModelMetadata metadata}) async {
    final storageRoot = await _storageRootProvider();
    final hardware = await _hardwareDetector.detect(storagePath: storageRoot.path);
    await _ensureDefaultConfigPersisted(asset: asset, metadata: metadata, hardware: hardware);
  }

  Future<void> _ensureDefaultConfigPersisted({
    required ModelAsset asset,
    required GgufModelMetadata metadata,
    required HardwareCapabilities hardware,
  }) async {
    final existing = await _modelRepository.getConfigurationForModel(asset.id, asset.role);
    if (existing != null && LocalModelConfig.tryParseJsonString(existing.configurationJson) != null) {
      return;
    }
    final safeMode = await _gpuSafeModeStore.isSafeModeCpuOnly();
    final defaultCfg = LocalModelConfig.forPreset(
      _isMobile ? LocalModelPreset.lowMemory : LocalModelPreset.balanced,
      hardware: hardware,
      metadata: metadata,
      format: asset.format,
      isMobile: _isMobile,
      gpuSafeModeCpuOnly: safeMode,
    );
    await saveConfigForModel(asset, defaultCfg);
  }

  Future<({String sha256, int byteSize})> _hashLocatorWithoutCopy(
    DocumentLocator locator, {
    int knownSizeBytes = 0,
    void Function(int bytesProcessed)? onProgress,
  }) async {
    final fs = _fileSystem;
    if (fs is AndroidSafFileSystemAdapter && locator.isAndroidSaf) {
      final nativeSha = await fs.computeSha256(locator);
      if (nativeSha != null && nativeSha.isNotEmpty) {
        final resolvedSize = knownSizeBytes > 0 ? knownSizeBytes : ((await fs.getFileMetadata(locator))?.fileSize ?? 0);
        if (resolvedSize == 0) {
          throw const ModelCompatibilityException('Imported model file is empty.');
        }
        onProgress?.call(resolvedSize);
        return (sha256: nativeSha, byteSize: resolvedSize);
      }
    }

    final digestSink = _DigestSink();
    final byteConversionSink = sha256.startChunkedConversion(digestSink);
    var bytesRead = 0;
    var lastReportedBytes = 0;

    await for (final chunk in _fileSystem.openReadStream(locator)) {
      byteConversionSink.add(chunk);
      bytesRead += chunk.length;
      if (onProgress != null && bytesRead - lastReportedBytes >= 256 * 1024) {
        lastReportedBytes = bytesRead;
        onProgress(bytesRead);
      }
    }
    byteConversionSink.close();

    if (bytesRead == 0) {
      throw const ModelCompatibilityException('Imported model file is empty.');
    }
    onProgress?.call(bytesRead);
    return (sha256: digestSink.digest.toString().toLowerCase(), byteSize: bytesRead);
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
      if (cancelToken.isCancelled) {
        throw DioException.requestCancelled(requestOptions: response.requestOptions, reason: cancelToken.cancelError?.error);
      }

      final streamDone = Completer<void>();
      late final StreamSubscription<Uint8List> sub;
      sub = body.stream.listen(
        (chunk) {
          if (cancelToken.isCancelled) {
            if (!streamDone.isCompleted) {
              streamDone.completeError(
                DioException.requestCancelled(requestOptions: response.requestOptions, reason: cancelToken.cancelError?.error),
              );
            }
            return;
          }
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(received, totalBytes);
        },
        onError: (Object err, StackTrace st) {
          if (!streamDone.isCompleted) streamDone.completeError(err, st);
        },
        onDone: () {
          if (!streamDone.isCompleted) streamDone.complete();
        },
        cancelOnError: true,
      );

      unawaited(
        cancelToken.whenCancel.then((cancelError) {
          if (!streamDone.isCompleted) {
            streamDone.completeError(cancelError);
          }
        }),
      );

      try {
        await streamDone.future;
      } finally {
        await sub.cancel();
      }
      await sink.flush();
    } finally {
      try {
        await sink.flush();
      } catch (_) {}
      await sink.close();
    }

    if (await finalFile.exists()) {
      await finalFile.delete();
    }
    await partFile.rename(finalFile.path);
  }

  static String _validateDownloadUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http') || uri.host.trim().isEmpty) {
      throw const UserFacingException('Enter a valid http:// or https:// GGUF or LiteRT-LM model download URL.');
    }
    if (uri.userInfo.isNotEmpty) {
      throw const UserFacingException('Download URL must not embed credentials.');
    }
    return uri.toString();
  }

  static ModelFormat _inferFormatFromUrlOrName(String urlOrName) {
    final uri = Uri.tryParse(urlOrName);
    final candidate = (uri?.path.isNotEmpty == true ? uri!.path : urlOrName).toLowerCase();
    return candidate.endsWith('.litertlm') ? ModelFormat.litertlm : ModelFormat.gguf;
  }

  static String _deriveNameFromUrl(String url) {
    final uri = Uri.tryParse(url);
    final seg = uri != null && uri.pathSegments.isNotEmpty ? uri.pathSegments.last : 'local-model.gguf';
    final clean = seg.replaceAll(RegExp(r'\.(gguf|litertlm)$', caseSensitive: false), '').trim();
    return clean.isEmpty ? 'Custom local LLM' : clean;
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

  void _removeDownload(String catalogId) {
    if (_downloads.remove(catalogId) != null && !_disposed && !_downloadController.isClosed) {
      _downloadController.add(Map.unmodifiable(_downloads));
    }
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

class _DigestSink implements Sink<Digest> {
  Digest? _digest;

  Digest get digest => _digest ?? Digest(const []);

  @override
  void add(Digest data) {
    _digest = data;
  }

  @override
  void close() {}
}
