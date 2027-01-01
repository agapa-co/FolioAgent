import 'dart:async';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/common/progress_math.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_background_job_runner.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform/i_local_model_runtime.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/ai/ocr_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/search/search_settings_providers.dart';
import 'package:folio_agent/services/ai/providers/in_app_llama_chat_provider.dart';
import 'package:folio_agent/services/indexing/embedding_queue_service.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/models/managers/embedding_model_manager.dart';
import 'package:folio_agent/services/models/managers/local_llm_model_manager.dart';
import 'package:folio_agent/services/models/model_catalog_service.dart';
import 'package:folio_agent/services/models/model_zip_import_service.dart';
import 'package:folio_agent/services/models/managers/ocr_language_pack_manager.dart';
import 'package:folio_agent/services/models/managers/ocria_nano_model_manager.dart';
import 'package:folio_agent/services/models/managers/vlm_ocr_model_manager.dart';
import 'package:folio_agent/services/platform/common/app_temp_directory.dart';
import 'package:folio_agent/services/platform/runtimes/llama/windows_cuda_pack_manager.dart';
import 'package:folio_agent/services/platform/ocr/composite_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/tesseract_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/windows_ocr_engine.dart';
import 'package:folio_agent/services/platform/runtimes/flutter_onnx_runtime_backend.dart';
import 'package:folio_agent/services/search/onnx/onnx_embedding_provider.dart';
import 'package:folio_agent/services/search/onnx/onnx_reranker_provider.dart';
import 'package:folio_agent/services/search/vector/rust_mmap_vector_index.dart';
import 'package:path/path.dart' as p;

export 'package:folio_agent/providers/core/platform_providers.dart' show modelStorageRootProvider;

/// Native ONNX Runtime backend.
final onnxRuntimeBackendProvider = Provider<IOnnxRuntimeBackend>((ref) {
  final fs = ref.watch(fileSystemAdapterProvider);
  return FlutterOnnxRuntimeBackend(fdAdapter: fs is INativeFileDescriptorAdapter ? fs as INativeFileDescriptorAdapter : null);
});

/// Manages in-app installable offline OCR `.traineddata` language packs (Persian, Arabic, English, etc.).
final ocrLanguagePackManagerProvider = Provider<OcrLanguagePackManager>((ref) {
  final manager = OcrLanguagePackManager(
    modelRepository: ref.watch(modelRepositoryProvider),
    fileSystem: ref.watch(fileSystemAdapterProvider),
    storageRootProvider: ref.watch(modelStorageRootProvider),
  );
  ref.onDispose(() {
    unawaited(manager.dispose());
  });
  return manager;
});

/// Manages opt-in `llamaindex/OCRia-nano` multi-file ONNX OCR bundles.
final ocriaNanoModelManagerProvider = Provider<OcriaNanoModelManager>((ref) {
  final manager = OcriaNanoModelManager(
    modelRepository: ref.watch(modelRepositoryProvider),
    storageRootProvider: ref.watch(modelStorageRootProvider),
  );
  ref.onDispose(() {
    unawaited(manager.dispose());
  });
  return manager;
});

/// Manages opt-in Vision-Language GGUF OCR bundles (e.g. `PaddleOCR-VL-1.8-GGUF`)
/// as well as custom user-imported and custom-URL VLM OCR models.
final vlmOcrModelManagerProvider = Provider<VlmOcrModelManager>((ref) {
  final manager = VlmOcrModelManager(
    modelRepository: ref.watch(modelRepositoryProvider),
    fileSystem: ref.watch(fileSystemAdapterProvider),
    storageRootProvider: ref.watch(modelStorageRootProvider),
    ggufInspector: ref.watch(ggufInspectorProvider),
  );
  ref.onDispose(() {
    unawaited(manager.dispose());
  });
  return manager;
});

/// Manages the curated model catalog with offline disk caching and user/download-triggered
/// remote manifest refreshes (`catalog/models_catalog.json`) so broken URLs or updated
/// SHA-256 hashes can be fixed without requiring an app update.
final modelCatalogServiceProvider = Provider<ModelCatalogService>((ref) {
  final service = ModelCatalogService(storageRootProvider: ref.watch(modelStorageRootProvider));
  unawaited(service.ensureLoaded());
  ref.onDispose(() {
    unawaited(service.dispose());
  });
  return service;
});

/// Reactive stream of all curated [ModelCatalogEntry] items (built-in + persisted/remote updates).
final modelCatalogEntriesProvider = StreamProvider<List<ModelCatalogEntry>>((ref) async* {
  final service = ref.watch(modelCatalogServiceProvider);
  await service.ensureLoaded();
  yield service.allEntries;
  yield* service.catalogStream;
});

/// Manages local ONNX model storage, catalog downloads, SHA-256 validation, and imports.
final embeddingModelManagerProvider = Provider<EmbeddingModelManager>((ref) {
  final manager = EmbeddingModelManager(
    modelRepository: ref.watch(modelRepositoryProvider),
    fileSystem: ref.watch(fileSystemAdapterProvider),
    storageRootProvider: ref.watch(modelStorageRootProvider),
    onnxBackend: ref.watch(onnxRuntimeBackendProvider),
  );
  ref.onDispose(() {
    unawaited(manager.dispose());
  });
  return manager;
});

/// Manages local GGUF Chat LLM catalog/custom-URL downloads, imports, validation,
/// and per-model presets.
final localLlmModelManagerProvider = Provider<LocalLlmModelManager>((ref) {
  final manager = LocalLlmModelManager(
    modelRepository: ref.watch(modelRepositoryProvider),
    fileSystem: ref.watch(fileSystemAdapterProvider),
    hardwareDetector: ref.watch(hardwareDetectorProvider),
    storageRootProvider: ref.watch(modelStorageRootProvider),
    runtime: ref.watch(localModelRuntimeProvider),
    ggufInspector: ref.watch(ggufInspectorProvider),
    liteRtLmInspector: ref.watch(liteRtLmInspectorProvider),
    gpuSafeModeStore: ref.watch(gpuSafeModeStoreProvider),
  );
  ref.onDispose(() {
    unawaited(manager.dispose());
  });
  return manager;
});

/// Imports exported FolioAgent `.zip` model bundles into app-managed model storage
/// across both Android (SAF) and Desktop.
final modelZipImportServiceProvider = Provider<ModelZipImportService>((ref) {
  return ModelZipImportService(
    modelRepository: ref.watch(modelRepositoryProvider),
    fileSystem: ref.watch(fileSystemAdapterProvider),
    storageRootProvider: ref.watch(modelStorageRootProvider),
    onnxBackend: ref.watch(onnxRuntimeBackendProvider),
    ggufInspector: ref.watch(ggufInspectorProvider),
    liteRtLmInspector: ref.watch(liteRtLmInspectorProvider),
    ocriaNanoModelManager: ref.watch(ocriaNanoModelManagerProvider),
    vlmOcrModelManager: ref.watch(vlmOcrModelManagerProvider),
    ocrLanguagePackManager: ref.watch(ocrLanguagePackManagerProvider),
    localLlmModelManager: ref.watch(localLlmModelManagerProvider),
  );
});

/// Compact quantized / SIMD vector similarity index.
final vectorIndexProvider = Provider<IVectorIndex>((ref) {
  final rustEngine = ref.watch(rustEngineServiceProvider);
  final storageRootProvider = ref.watch(modelStorageRootProvider);
  final index = RustMmapVectorIndex(
    embeddingRepository: ref.watch(embeddingRepositoryProvider),
    rustEngine: rustEngine,
    cacheDirectoryProvider: () async {
      try {
        final root = await storageRootProvider();
        final dir = Directory(p.join(root.path, 'cache'));
        if (!dir.existsSync()) {
          dir.createSync(recursive: true);
        }
        return dir;
      } catch (_) {
        return null;
      }
    },
  );
  ref.onDispose(() {
    unawaited(index.clear());
  });
  return index;
});

/// Decoupled chunk-only embedding queue & migration engine.
final embeddingQueueServiceProvider = Provider<EmbeddingQueueService>((ref) {
  final profile = ref.watch(searchSettingsProvider.select((c) => c.profile));
  final resolveProvider = ref.watch(embeddingProviderResolverProvider);
  final modelRepo = ref.watch(modelRepositoryProvider);
  final queue = EmbeddingQueueService(
    embeddingRepository: ref.watch(embeddingRepositoryProvider),
    vectorIndex: ref.watch(vectorIndexProvider),
    batchSize: profile.defaultEmbeddingBatchSize,
    powerGuardCheck: ref.watch(embeddingPowerGuardProvider),
    providerResolver: resolveProvider,
    activeModelNameResolver: () async => (await modelRepo.getActiveModelForRole(ModelRole.embedding))?.name,
  );
  ref.onDispose(() {
    unawaited(queue.dispose());
  });
  return queue;
});

/// Reactive stream of all locally installed [ModelAsset]s.
final installedModelsProvider = StreamProvider<List<ModelAsset>>((ref) {
  return ref.watch(modelRepositoryProvider).watchModels();
});

/// Reactive stream of the active default local embedding model (if any).
final activeEmbeddingModelProvider = StreamProvider<ModelAsset?>((ref) {
  return ref.watch(modelRepositoryProvider).watchActiveModelForRole(ModelRole.embedding);
});

/// Reactive stream of the active default local reranker model (if any).
final activeRerankerModelProvider = StreamProvider<ModelAsset?>((ref) {
  return ref.watch(modelRepositoryProvider).watchActiveModelForRole(ModelRole.reranker);
});

/// Reactive stream of the active default local GGUF Chat LLM model (if any).
final activeChatLlmModelProvider = StreamProvider<ModelAsset?>((ref) {
  return ref.watch(modelRepositoryProvider).watchActiveModelForRole(ModelRole.chatLlm);
});

/// Reactive stream of the active Vision-Language OCR model (if any).
final activeOcrModelProvider = StreamProvider<ModelAsset?>((ref) {
  return ref.watch(modelRepositoryProvider).watchActiveModelForRole(ModelRole.ocr);
});

/// Reactive stream of the active offline Speech-to-Text model (Whisper / Moonshine ONNX), if any.
final activeSpeechToTextModelProvider = StreamProvider<ModelAsset?>((ref) {
  return ref.watch(modelRepositoryProvider).watchActiveModelForRole(ModelRole.speechToText);
});

/// Live lifecycle & backend snapshot of the in-app `llama.cpp` native runtime.
final localRuntimeStateProvider = StreamProvider<LocalRuntimeState>((ref) async* {
  final runtime = ref.watch(localModelRuntimeProvider);
  yield runtime.currentState;
  yield* runtime.stateStream;
});

/// Persisted resumable model download tasks (Drift Schema v5).
final modelDownloadTasksProvider = StreamProvider<List<ModelDownloadTaskRecord>>((ref) {
  return ref.watch(modelRepositoryProvider).watchDownloadTasks();
});

/// Live embedding coverage (`embeddedChunks` / `totalChunks`) for the active embedding model.
final embeddingCoverageProvider = StreamProvider<EmbeddingCoverageStats>((ref) {
  final activeModel = ref.watch(activeEmbeddingModelProvider).asData?.value;
  return ref.watch(embeddingRepositoryProvider).watchCoverageStats(activeModel?.id);
});

/// Live progress stream for chunk-only embedding & re-embedding migrations.
final embeddingQueueSnapshotProvider = StreamProvider<EmbeddingQueueSnapshot>((ref) async* {
  final queue = ref.watch(embeddingQueueServiceProvider);
  yield queue.currentSnapshot;
  yield* queue.snapshots;
});

/// Merged live download progress map keyed by catalog/task ID across ONNX, GGUF, OCRia-nano, VLM OCR, and OCR pack managers.
final modelDownloadsSnapshotProvider = StreamProvider<Map<String, ModelDownloadProgress>>((ref) {
  final onnxManager = ref.watch(embeddingModelManagerProvider);
  final ggufManager = ref.watch(localLlmModelManagerProvider);
  final ocrManager = ref.watch(ocrLanguagePackManagerProvider);
  final ocriaManager = ref.watch(ocriaNanoModelManagerProvider);
  final vlmOcrManager = ref.watch(vlmOcrModelManagerProvider);
  final controller = StreamController<Map<String, ModelDownloadProgress>>();

  Map<String, ModelDownloadProgress> combine() => Map.unmodifiable({
    ...onnxManager.currentDownloads,
    ...ggufManager.currentDownloads,
    ...ocrManager.currentDownloads,
    ...ocriaManager.currentDownloads,
    ...vlmOcrManager.currentDownloads,
  });

  controller.add(combine());
  final sub1 = onnxManager.downloadStreams.listen((_) {
    if (!controller.isClosed) controller.add(combine());
  });
  final sub2 = ggufManager.downloadStreams.listen((_) {
    if (!controller.isClosed) controller.add(combine());
  });
  final sub3 = ocrManager.downloadStreams.listen((_) {
    if (!controller.isClosed) controller.add(combine());
  });
  final sub4 = ocriaManager.downloadStreams.listen((_) {
    if (!controller.isClosed) controller.add(combine());
  });
  final sub5 = vlmOcrManager.downloadStreams.listen((_) {
    if (!controller.isClosed) controller.add(combine());
  });

  ref.onDispose(() {
    unawaited(sub1.cancel());
    unawaited(sub2.cancel());
    unawaited(sub3.cancel());
    unawaited(sub4.cancel());
    unawaited(sub5.cancel());
    unawaited(controller.close());
  });

  return controller.stream;
});

/// Live host hardware capabilities (RAM, disk space, CPU cores/SIMD, GPU backends).
final hardwareCapabilitiesProvider = FutureProvider<HardwareCapabilities>((ref) async {
  String? storagePath;
  try {
    storagePath = (await ref.watch(modelStorageRootProvider)()).path;
  } catch (_) {}
  return ref.watch(hardwareDetectorProvider).detect(storagePath: storagePath);
});

/// Available system RAM estimate in bytes for model hardware suitability tags.
final availableRamBytesProvider = FutureProvider<int>((ref) async {
  final caps = await ref.watch(hardwareCapabilitiesProvider.future);
  return caps.availableRamBytes;
});

/// Storage usage breakdown across all separated model roles + host free storage.
final modelStorageBreakdownProvider = FutureProvider<ModelStorageBreakdown>((ref) {
  // Re-evaluate automatically whenever installed models change.
  ref.watch(installedModelsProvider);
  return ref.watch(localLlmModelManagerProvider).computeStorageBreakdown();
});

/// Current GPU safe-mode CPU fallback flag & reason.
final gpuSafeModeStatusProvider = FutureProvider<({bool isSafeMode, String? reason})>((ref) async {
  final store = ref.watch(gpuSafeModeStoreProvider);
  final isSafe = await store.isSafeModeCpuOnly();
  final reason = await store.getSafeModeReason();
  return (isSafeMode: isSafe, reason: reason);
});

/// Availability & storage state of the optional external Windows CUDA 12 pack.
final windowsCudaPackStatusProvider = FutureProvider<WindowsCudaPackStatus>((ref) {
  return ref.watch(windowsCudaPackManagerProvider).getStatus();
});

/// Live download / SHA-256 verification / extraction progress for the optional
/// Windows CUDA 12 pack.
final windowsCudaPackProgressProvider = StreamProvider<ModelDownloadProgress?>((ref) async* {
  final manager = ref.watch(windowsCudaPackManagerProvider);
  yield manager.currentProgress;
  yield* manager.progressStream;
});

/// Caches and manages the live [IEmbeddingProvider] & [IRerankerProvider] sessions
/// for the currently active ONNX models, disposing previous sessions cleanly on swap.
class ActiveOnnxRuntimeCoordinator {
  final IModelRepository _modelRepository;
  final EmbeddingModelManager _modelManager;
  final IOnnxRuntimeBackend _backend;

  String? _cachedEmbeddingModelId;
  IEmbeddingProvider? _cachedEmbeddingProvider;

  String? _cachedRerankerModelId;
  IRerankerProvider? _cachedRerankerProvider;

  ActiveOnnxRuntimeCoordinator({
    required IModelRepository modelRepository,
    required EmbeddingModelManager modelManager,
    required IOnnxRuntimeBackend backend,
  }) : _modelRepository = modelRepository,
       _modelManager = modelManager,
       _backend = backend;

  Future<IEmbeddingProvider?> resolveEmbeddingProvider() async {
    final active = await _modelRepository.getActiveModelForRole(ModelRole.embedding);
    if (active == null) {
      await _releaseEmbedding();
      return null;
    }
    if (_cachedEmbeddingProvider != null && _cachedEmbeddingModelId == active.id && _cachedEmbeddingProvider!.isReady) {
      return _cachedEmbeddingProvider;
    }

    await _releaseEmbedding();
    try {
      final tokenizer = await _modelManager.loadTokenizerForModel(active);
      final provider = OnnxEmbeddingProvider(
        asset: active,
        tokenizer: tokenizer,
        backend: _backend,
        batchSize: isAndroid ? 1 : 16,
        intraOpThreads: isAndroid ? 1 : 4,
      );
      _cachedEmbeddingModelId = active.id;
      _cachedEmbeddingProvider = provider;
      return provider;
    } catch (e, st) {
      Log.e('Could not prepare ONNX embedding provider for "${active.name}"', error: e, stackTrace: st);
      return null;
    }
  }

  Future<IRerankerProvider?> resolveRerankerProvider() async {
    final active = await _modelRepository.getActiveModelForRole(ModelRole.reranker);
    if (active == null) {
      await _releaseReranker();
      return null;
    }
    if (_cachedRerankerProvider != null && _cachedRerankerModelId == active.id && _cachedRerankerProvider!.isReady) {
      return _cachedRerankerProvider;
    }

    await _releaseReranker();
    try {
      final tokenizer = await _modelManager.loadTokenizerForModel(active);
      final provider = OnnxCrossEncoderReranker(
        asset: active,
        tokenizer: tokenizer,
        backend: _backend,
        batchSize: isAndroid ? 1 : 8,
        intraOpThreads: isAndroid ? 1 : 4,
      );
      _cachedRerankerModelId = active.id;
      _cachedRerankerProvider = provider;
      return provider;
    } catch (e, st) {
      Log.e('Could not prepare ONNX reranker provider for "${active.name}"', error: e, stackTrace: st);
      return null;
    }
  }

  Future<void> invalidateModel(String modelId) async {
    if (_cachedEmbeddingModelId == modelId) {
      await _releaseEmbedding();
    }
    if (_cachedRerankerModelId == modelId) {
      await _releaseReranker();
    }
  }

  Future<void> _releaseEmbedding() async {
    final prev = _cachedEmbeddingProvider;
    _cachedEmbeddingProvider = null;
    _cachedEmbeddingModelId = null;
    if (prev != null) {
      await prev.dispose();
    }
  }

  Future<void> _releaseReranker() async {
    final prev = _cachedRerankerProvider;
    _cachedRerankerProvider = null;
    _cachedRerankerModelId = null;
    if (prev != null) {
      await prev.dispose();
    }
  }

  /// Releases only the reranker session so active background embedding stays intact
  /// during moderate OS memory pressure.
  Future<void> releaseIdleReranker() => _releaseReranker();

  Future<void> dispose() async {
    await _releaseEmbedding();
    await _releaseReranker();
  }
}

final activeOnnxCoordinatorProvider = Provider<ActiveOnnxRuntimeCoordinator>((ref) {
  final coordinator = ActiveOnnxRuntimeCoordinator(
    modelRepository: ref.watch(modelRepositoryProvider),
    modelManager: ref.watch(embeddingModelManagerProvider),
    backend: ref.watch(onnxRuntimeBackendProvider),
  );
  ref.onDispose(() {
    unawaited(coordinator.dispose());
  });
  return coordinator;
});

/// Overridable active embedding provider resolver used by [HybridSearchEngine] and [EmbeddingQueueService].
final embeddingProviderResolverProvider = Provider<FutureOr<IEmbeddingProvider?> Function()>((ref) {
  final coordinator = ref.watch(activeOnnxCoordinatorProvider);
  return coordinator.resolveEmbeddingProvider;
});

/// Overridable active reranker provider resolver used by [HybridSearchEngine].
final rerankerProviderResolverProvider = Provider<FutureOr<IRerankerProvider?> Function()>((ref) {
  final coordinator = ref.watch(activeOnnxCoordinatorProvider);
  return coordinator.resolveRerankerProvider;
});

/// Tracks an active local file import or export operation across any platform & model role
/// so the Models UI displays an immediate loading & progress state.
class ActiveModelImportState {
  final ModelRole role;
  final String title;
  final String stageMessage;
  final int downloadedBytes;
  final int totalBytes;

  const ActiveModelImportState({
    required this.role,
    required this.title,
    required this.stageMessage,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
  });
}

class ActiveModelImportNotifier extends Notifier<ActiveModelImportState?> {
  @override
  ActiveModelImportState? build() => null;

  void start({required ModelRole role, required String title, required String stageMessage, int totalBytes = 0}) {
    state = ActiveModelImportState(role: role, title: title, stageMessage: stageMessage, totalBytes: totalBytes);
  }

  void updateProgress(int downloadedBytes, {int? totalBytes, String? stageMessage}) {
    final current = state;
    if (current == null) return;
    state = ActiveModelImportState(
      role: current.role,
      title: current.title,
      stageMessage: stageMessage ?? current.stageMessage,
      downloadedBytes: downloadedBytes,
      totalBytes: totalBytes ?? current.totalBytes,
    );
  }

  void clear() {
    state = null;
  }
}

final activeModelImportProvider = NotifierProvider<ActiveModelImportNotifier, ActiveModelImportState?>(ActiveModelImportNotifier.new);

/// Screen-scoped controller for the Models Screen and Settings embedding actions.
class ModelManagerController extends Notifier<ModelRole> {
  @override
  ModelRole build() => ModelRole.embedding;

  void selectRoleTab(ModelRole role) {
    if (state != role) {
      state = role;
    }
  }

  /// Explicitly refreshes the predefined model catalog from the hosted manifest.
  Future<ModelCatalogRefreshResult> refreshCatalog() {
    return ref.read(modelCatalogServiceProvider).refreshFromRemote(force: true);
  }

  Future<ModelAsset?> downloadCatalogModel(ModelCatalogEntry entry) async {
    final catalogService = ref.read(modelCatalogServiceProvider);
    final latestEntry = await catalogService.resolveLatestEntry(entry);

    try {
      return await _downloadResolvedCatalogModel(latestEntry);
    } on ModelCompatibilityException {
      // Self-healing retry: if a cached/built-in entry failed (e.g. stale SHA-256 or
      // moved URL), force-refresh the remote catalog and retry once if the spec changed.
      final refreshedEntry = await catalogService.resolveLatestEntry(latestEntry, forceRefresh: true);
      if (!latestEntry.hasSameDownloadSpec(refreshedEntry)) {
        Log.d('Retrying "${refreshedEntry.name}" download with updated remote catalog entry.');
        return _downloadResolvedCatalogModel(refreshedEntry);
      }
      rethrow;
    }
  }

  Future<ModelAsset?> _downloadResolvedCatalogModel(ModelCatalogEntry entry) async {
    if (entry.role == ModelRole.ocr && entry.format == ModelFormat.gguf) {
      final asset = await ref.read(vlmOcrModelManagerProvider).downloadCatalogModel(entry);
      if (asset != null) {
        await _refreshOcrAfterPackChange();
        unawaited(ref.read(liveLibrarySyncServiceProvider).notifyDownloadFinished(modelName: asset.name, succeeded: true));
      }
      return asset;
    }

    if (entry.role == ModelRole.ocr && entry.format == ModelFormat.onnx && entry.isMultiFileBundle) {
      final asset = await ref.read(ocriaNanoModelManagerProvider).downloadBundle(entry);
      if (asset != null) {
        await _refreshOcrAfterPackChange();
        unawaited(ref.read(liveLibrarySyncServiceProvider).notifyDownloadFinished(modelName: asset.name, succeeded: true));
      }
      return asset;
    }

    if (entry.role == ModelRole.ocr || entry.format == ModelFormat.traineddata) {
      final asset = await ref.read(ocrLanguagePackManagerProvider).downloadCatalogPack(entry);
      if (asset != null) {
        await _refreshOcrAfterPackChange(autoEnableLanguage: entry.ocrLanguageCode);
        unawaited(ref.read(liveLibrarySyncServiceProvider).notifyDownloadFinished(modelName: asset.name, succeeded: true));
      }
      return asset;
    }

    if (entry.role == ModelRole.chatLlm || entry.format.isChatLlmFormat) {
      final asset = await ref.read(localLlmModelManagerProvider).downloadCatalogModel(entry, setAsActiveIfNone: true);
      if (asset != null) {
        final active = await ref.read(modelRepositoryProvider).getActiveModelForRole(ModelRole.chatLlm);
        if (active?.id == asset.id) {
          await _syncInAppLlamaProvider(activeModel: asset);
        }
        unawaited(ref.read(liveLibrarySyncServiceProvider).notifyDownloadFinished(modelName: asset.name, succeeded: true));
      }
      return asset;
    }

    final manager = ref.read(embeddingModelManagerProvider);
    final asset = await manager.downloadCatalogModel(entry, setAsActiveIfNone: true);
    if (asset != null) {
      unawaited(ref.read(liveLibrarySyncServiceProvider).notifyDownloadFinished(modelName: asset.name, succeeded: true));
    }
    if (asset != null && asset.role == ModelRole.embedding) {
      final active = await ref.read(modelRepositoryProvider).getActiveModelForRole(ModelRole.embedding);
      if (active?.id == asset.id) {
        unawaited(reembedActiveLibrary());
      }
    }
    return asset;
  }

  Future<ModelAsset?> downloadCustomUrlGguf(CustomUrlGgufDownloadRequest request) async {
    final asset = await ref.read(localLlmModelManagerProvider).downloadCustomUrlModel(request);
    if (asset != null) {
      final active = await ref.read(modelRepositoryProvider).getActiveModelForRole(ModelRole.chatLlm);
      if (active?.id == asset.id) {
        await _syncInAppLlamaProvider(activeModel: asset);
      }
      unawaited(ref.read(liveLibrarySyncServiceProvider).notifyDownloadFinished(modelName: asset.name, succeeded: true));
    }
    return asset;
  }

  Future<ModelAsset?> downloadCustomUrlOnnx(CustomUrlOnnxDownloadRequest request) async {
    selectRoleTab(request.role);
    final asset = await ref.read(embeddingModelManagerProvider).downloadCustomUrlModel(request);
    if (asset != null) {
      unawaited(ref.read(liveLibrarySyncServiceProvider).notifyDownloadFinished(modelName: asset.name, succeeded: true));
      if (asset.role == ModelRole.embedding) {
        final active = await ref.read(modelRepositoryProvider).getActiveModelForRole(ModelRole.embedding);
        if (active?.id == asset.id) {
          unawaited(reembedActiveLibrary());
        }
      }
    }
    return asset;
  }

  Future<ModelAsset?> downloadCustomUrlVlmOcr(CustomUrlVlmOcrDownloadRequest request) async {
    selectRoleTab(ModelRole.ocr);
    final asset = await ref.read(vlmOcrModelManagerProvider).downloadCustomUrlModel(request);
    if (asset != null) {
      await _refreshOcrAfterPackChange();
      unawaited(ref.read(liveLibrarySyncServiceProvider).notifyDownloadFinished(modelName: asset.name, succeeded: true));
    }
    return asset;
  }

  Future<ModelAsset?> downloadCustomUrlTrainedData({
    required String url,
    String? languageCodeOverride,
    String? displayName,
    String? expectedSha256,
  }) async {
    selectRoleTab(ModelRole.ocr);
    final asset = await ref
        .read(ocrLanguagePackManagerProvider)
        .downloadCustomUrlPack(
          url: url,
          languageCodeOverride: languageCodeOverride,
          displayName: displayName,
          expectedSha256: expectedSha256,
        );
    if (asset != null) {
      final code = OcrLanguagePackManager.languageCodeForAsset(asset);
      await _refreshOcrAfterPackChange(autoEnableLanguage: code);
      unawaited(ref.read(liveLibrarySyncServiceProvider).notifyDownloadFinished(modelName: asset.name, succeeded: true));
    }
    return asset;
  }

  Future<ModelAsset> importLocalVlmOcrModel(LocalVlmOcrImportRequest request) async {
    selectRoleTab(ModelRole.ocr);
    final title = request.displayName.trim().isNotEmpty ? request.displayName.trim() : request.modelFileName;
    ref
        .read(activeModelImportProvider.notifier)
        .start(role: ModelRole.ocr, title: title, stageMessage: 'Validating & linking Vision-Language OCR model...');
    try {
      final asset = await ref.read(vlmOcrModelManagerProvider).importLocalVlmOcrModel(request);
      await _refreshOcrAfterPackChange();
      return asset;
    } finally {
      ref.read(activeModelImportProvider.notifier).clear();
    }
  }

  Future<ModelAsset?> resumeGgufDownloadTask(ModelDownloadTaskRecord task) async {
    final asset = await ref.read(localLlmModelManagerProvider).resumeDownloadTask(task, setAsActiveIfNone: true);
    if (asset != null) {
      final active = await ref.read(modelRepositoryProvider).getActiveModelForRole(ModelRole.chatLlm);
      if (active?.id == asset.id) {
        await _syncInAppLlamaProvider(activeModel: asset);
      }
      unawaited(ref.read(liveLibrarySyncServiceProvider).notifyDownloadFinished(modelName: asset.name, succeeded: true));
    }
    return asset;
  }

  void pauseDownload(String catalogId) {
    ref.read(embeddingModelManagerProvider).pauseDownload(catalogId);
    ref.read(localLlmModelManagerProvider).pauseDownload(catalogId);
    ref.read(ocrLanguagePackManagerProvider).pauseDownload(catalogId);
    ref.read(ocriaNanoModelManagerProvider).pauseDownload(catalogId);
    ref.read(vlmOcrModelManagerProvider).pauseDownload(catalogId);
  }

  Future<void> cancelDownload(String catalogId) async {
    await ref.read(embeddingModelManagerProvider).cancelDownload(catalogId);
    await ref.read(localLlmModelManagerProvider).cancelDownload(catalogId);
    await ref.read(ocrLanguagePackManagerProvider).cancelDownload(catalogId);
    await ref.read(ocriaNanoModelManagerProvider).cancelDownload(catalogId);
    await ref.read(vlmOcrModelManagerProvider).cancelDownload(catalogId);
  }

  /// Links a local `.traineddata` offline OCR pack (e.g. `fas.traineddata`) without copying and enables it.
  Future<ModelAsset> importLocalOcrPack({required DocumentLocator locator, required String fileName, String? languageCodeOverride}) async {
    selectRoleTab(ModelRole.ocr);
    ref
        .read(activeModelImportProvider.notifier)
        .start(role: ModelRole.ocr, title: fileName, stageMessage: 'Validating & linking offline OCR pack...');
    try {
      final asset = await ref
          .read(ocrLanguagePackManagerProvider)
          .importLocalTrainedData(locator: locator, fileName: fileName, languageCodeOverride: languageCodeOverride);
      final code = OcrLanguagePackManager.languageCodeForAsset(asset);
      await _refreshOcrAfterPackChange(autoEnableLanguage: code);
      return asset;
    } finally {
      ref.read(activeModelImportProvider.notifier).clear();
    }
  }

  Future<void> _refreshOcrAfterPackChange({String? autoEnableLanguage}) async {
    final engine = ref.read(ocrEngineProvider);
    if (engine is CompositeOcrEngine) {
      await engine.invalidateCaches();
    } else if (engine is TesseractOcrEngine) {
      engine.invalidateLanguageCache();
    } else if (engine is FallbackOcrEngine) {
      engine.invalidateLanguageCache();
    }
    ref.invalidate(ocrEngineStatusProvider);

    if (autoEnableLanguage != null && autoEnableLanguage.trim().isNotEmpty) {
      final current = ref.read(ocrSettingsProvider).effectiveLanguages;
      if (!current.contains(autoEnableLanguage)) {
        await ref.read(ocrSettingsProvider.notifier).setLanguages([...current, autoEnableLanguage]);
      }
    }
  }

  Future<ModelAsset> importLocalOnnxModel(LocalOnnxImportRequest request) async {
    selectRoleTab(request.role);
    final title = request.displayName.trim().isNotEmpty ? request.displayName.trim() : request.onnxFileName;
    ref
        .read(activeModelImportProvider.notifier)
        .start(role: request.role, title: title, stageMessage: 'Verifying & linking ONNX model bundle...');
    try {
      final asset = await ref.read(embeddingModelManagerProvider).importLocalOnnxModel(request);
      if (request.setAsActive && asset.role == ModelRole.embedding) {
        await ref.read(activeOnnxCoordinatorProvider).invalidateModel(asset.id);
        unawaited(reembedActiveLibrary());
      }
      return asset;
    } finally {
      ref.read(activeModelImportProvider.notifier).clear();
    }
  }

  Future<ModelAsset> importLocalGgufModel(LocalGgufImportRequest request) async {
    selectRoleTab(ModelRole.chatLlm);
    final title = request.displayName.trim().isNotEmpty ? request.displayName.trim() : request.fileName;
    ref
        .read(activeModelImportProvider.notifier)
        .start(role: ModelRole.chatLlm, title: title, stageMessage: 'Verifying & linking local LLM...');
    try {
      final asset = await ref.read(localLlmModelManagerProvider).importLocalChatModel(request);
      if (request.setAsActive) {
        await _syncInAppLlamaProvider(activeModel: asset);
      }
      return asset;
    } finally {
      ref.read(activeModelImportProvider.notifier).clear();
    }
  }

  /// Extracts, validates, and installs an exported FolioAgent model `.zip` bundle
  /// into app-managed model storage (works seamlessly on Android SAF and Desktop).
  Future<ModelAsset> importModelZip({
    required DocumentLocator zipLocator,
    required String fileName,
    ModelRole? preferredRole,
    bool setAsActive = true,
  }) async {
    final initialRole = preferredRole ?? state;
    final progressNotifier = ref.read(activeModelImportProvider.notifier);
    progressNotifier.start(role: initialRole, title: fileName, stageMessage: 'Extracting model bundle...');
    try {
      final asset = await ref
          .read(modelZipImportServiceProvider)
          .importModelZip(
            zipLocator: zipLocator,
            fileName: fileName,
            preferredRole: preferredRole,
            setAsActive: setAsActive,
            onProgress: (stage, {processedBytes, totalBytes}) {
              progressNotifier.start(
                role: initialRole,
                title: fileName,
                stageMessage: stage,
                totalBytes: totalBytes ?? 0,
              );
              if (processedBytes != null && processedBytes > 0) {
                progressNotifier.updateProgress(processedBytes, totalBytes: totalBytes);
              }
            },
          );

      selectRoleTab(asset.role);
      ref.invalidate(modelStorageBreakdownProvider);

      switch (asset.role) {
        case ModelRole.embedding:
          await ref.read(activeOnnxCoordinatorProvider).invalidateModel(asset.id);
          await ref.read(vectorIndexProvider).invalidateModel(asset.id);
          if (setAsActive) {
            unawaited(reembedActiveLibrary());
          }
        case ModelRole.reranker:
          await ref.read(activeOnnxCoordinatorProvider).invalidateModel(asset.id);
        case ModelRole.chatLlm:
          if (setAsActive) {
            await _syncInAppLlamaProvider(activeModel: asset);
          }
        case ModelRole.ocr:
          final autoEnableLang = asset.format == ModelFormat.traineddata ? OcrLanguagePackManager.languageCodeForAsset(asset) : null;
          await _refreshOcrAfterPackChange(autoEnableLanguage: autoEnableLang);
        case ModelRole.speechToText:
          break;
      }

      return asset;
    } finally {
      progressNotifier.clear();
    }
  }

  /// Switches the active model for its role. Embedding switches trigger chunk-only
  /// re-embedding; Chat LLM switches sync the built-in On-device AI provider
  /// without ever invalidating embeddings.
  Future<void> activateModel(ModelAsset asset) async {
    if (asset.role == ModelRole.ocr) {
      await ref.read(vlmOcrModelManagerProvider).setActiveVlmOcrModel(asset.id);
      await _refreshOcrAfterPackChange();
      return;
    }
    if (asset.role == ModelRole.chatLlm) {
      await ref.read(localLlmModelManagerProvider).setActiveModel(ModelRole.chatLlm, asset.id);
      await _syncInAppLlamaProvider(activeModel: asset);
      return;
    }

    final manager = ref.read(embeddingModelManagerProvider);
    await manager.setActiveModel(asset.role, asset.id);
    await ref.read(activeOnnxCoordinatorProvider).invalidateModel(asset.id);

    if (asset.role == ModelRole.embedding) {
      await ref.read(vectorIndexProvider).invalidateModel(asset.id);
      unawaited(reembedActiveLibrary());
    }
  }

  Future<void> deactivateRole(ModelRole role) async {
    if (role == ModelRole.ocr) {
      await ref.read(vlmOcrModelManagerProvider).setActiveVlmOcrModel(null);
      await _refreshOcrAfterPackChange();
      return;
    }
    if (role == ModelRole.chatLlm) {
      await ref.read(localModelRuntimeProvider).unloadModel();
      await ref.read(localLlmModelManagerProvider).setActiveModel(ModelRole.chatLlm, null);
      await _syncInAppLlamaProvider(activeModel: null);
      return;
    }

    final prev = await ref.read(modelRepositoryProvider).getActiveModelForRole(role);
    await ref.read(embeddingModelManagerProvider).setActiveModel(role, null);
    if (prev != null) {
      await ref.read(activeOnnxCoordinatorProvider).invalidateModel(prev.id);
    }
  }

  /// Explicitly loads [asset] into the in-app `llama.cpp` / `LiteRT-LM` runtime.
  ///
  /// Evaluates device RAM and surfaces a non-blocking warning if oversized.
  Future<void> loadChatModel(ModelAsset asset, {bool bypassPowerGuard = false}) async {
    await assertLocalModelPowerAllowed(ref, operationName: 'the local model "${asset.name}"', bypass: bypassPowerGuard);
    final manager = ref.read(localLlmModelManagerProvider);
    final config = await manager.getConfigForModel(asset);
    await ref.read(localModelRuntimeProvider).loadModel(asset: asset, config: config, metadata: asset.ggufMetadata);
    ref.invalidate(gpuSafeModeStatusProvider);
  }

  /// Explicitly unloads the active in-app GGUF model to reclaim system RAM.
  Future<void> unloadChatModel() {
    return ref.read(localModelRuntimeProvider).unloadModel();
  }

  Future<ModelValidationResult> validateModel(ModelAsset asset) {
    return ref.read(localLlmModelManagerProvider).validateInstalledModel(asset);
  }

  Future<LocalModelConfig> getLocalModelConfig(ModelAsset asset) {
    return ref.read(localLlmModelManagerProvider).getConfigForModel(asset);
  }

  Future<void> saveLocalModelConfig(ModelAsset asset, LocalModelConfig config) async {
    await ref.read(localLlmModelManagerProvider).saveConfigForModel(asset, config);
    // Keep built-in provider context/output metadata aligned when active.
    final activeChat = await ref.read(modelRepositoryProvider).getActiveModelForRole(ModelRole.chatLlm);
    if (activeChat?.id == asset.id) {
      await _syncInAppLlamaProvider(activeModel: asset, configOverride: config);
    }

    // If this model is currently loaded in native memory, reload it with the updated
    // context/thread/GPU parameters so subsequent chats immediately use the new n_ctx.
    final runtime = ref.read(localModelRuntimeProvider);
    if (runtime.isModelLoaded && runtime.loadedModelId == asset.id) {
      try {
        await runtime.loadModel(asset: asset, config: config, metadata: asset.ggufMetadata);
        ref.invalidate(gpuSafeModeStatusProvider);
      } catch (e) {
        await runtime.unloadModel();
        rethrow;
      }
    }
  }

  Future<void> clearGpuSafeMode() async {
    await ref.read(gpuSafeModeStoreProvider).clearSafeMode();
    ref.invalidate(gpuSafeModeStatusProvider);
  }

  /// Downloads, SHA-256 verifies, and activates the optional Windows x64 CUDA 12
  /// native backend pack stored outside the app install folder.
  Future<WindowsCudaPackStatus> installWindowsCudaPack() async {
    final status = await ref.read(windowsCudaPackManagerProvider).installPack();
    if (status.isInstalled) {
      await ref.read(localModelRuntimeProvider).unloadModel();
      final store = ref.read(gpuSafeModeStoreProvider);
      final reason = await store.getSafeModeReason();
      if (reason != null && (reason.toLowerCase().contains('not bundled') || reason.toLowerCase().contains('llamadart_native_backends'))) {
        await store.clearSafeMode();
      }
    }
    ref.invalidate(windowsCudaPackStatusProvider);
    ref.invalidate(hardwareCapabilitiesProvider);
    ref.invalidate(gpuSafeModeStatusProvider);
    return status;
  }

  void cancelWindowsCudaPackDownload() {
    ref.read(windowsCudaPackManagerProvider).cancelInstall();
  }

  Future<WindowsCudaPackStatus> uninstallWindowsCudaPack() async {
    await ref.read(localModelRuntimeProvider).unloadModel();
    final status = await ref.read(windowsCudaPackManagerProvider).uninstallPack();
    ref.invalidate(windowsCudaPackStatusProvider);
    ref.invalidate(hardwareCapabilitiesProvider);
    return status;
  }

  Future<void> refreshHardware() async {
    ref.invalidate(hardwareCapabilitiesProvider);
    ref.invalidate(modelStorageBreakdownProvider);
    ref.invalidate(modelStorageDirectoryPathProvider);
    ref.invalidate(gpuSafeModeStatusProvider);
    ref.invalidate(windowsCudaPackStatusProvider);
  }

  /// Opens the app's model storage directory in the OS file manager on desktop.
  Future<void> openModelsFolder() async {
    final path = await ref.read(modelStorageDirectoryPathProvider.future);
    await ref.read(openDirectoryInOsProvider)(path);
  }

  /// Exports an installed local model binary (`.gguf`, `.traineddata`, or ONNX bundle `.zip`)
  /// to a user-selected file destination on Android (SAF) or Desktop.
  Future<String?> exportInstalledModel(ModelAsset asset) async {
    if (asset.isAndroidSafModel) {
      throw UserFacingException('"${asset.name}" is already linked directly from your device storage and does not need to be exported.');
    }
    final modelFile = File(asset.modelPath);
    if (!await modelFile.exists()) {
      throw UserFacingException('Model file for "${asset.name}" is missing on disk (${asset.modelPath}).');
    }

    final safeSlug = asset.name.trim().replaceAll(RegExp(r'[^\w.\-]+'), '_').replaceAll(RegExp(r'_+'), '_');
    final baseName = safeSlug.isEmpty ? asset.id : safeSlug;

    final progressNotifier = ref.read(activeModelImportProvider.notifier);
    File? tempZipFile;
    try {
      File sourceToExport = modelFile;
      String suggestedName;
      String mimeType;
      List<String> extensions;

      if (asset.role == ModelRole.ocr && asset.format == ModelFormat.gguf) {
        final mmprojPath = asset.tokenizerPath;
        final mmprojFile = mmprojPath != null ? File(mmprojPath) : null;
        if (mmprojFile != null && await mmprojFile.exists()) {
          progressNotifier.start(role: asset.role, title: asset.name, stageMessage: 'Packaging VLM OCR GGUF & projector...');
          final tmpDir = await createAppTempDirectory('folio_export_vlm_ocr_');
          tempZipFile = File(p.join(tmpDir.path, '${baseName}_vlm_ocr.zip'));
          final manifestFile = File(p.join(tmpDir.path, ModelBundleManifest.fileName));
          await manifestFile.writeAsString(
            ModelBundleManifest.fromAsset(
              asset,
              modelFile: p.basename(modelFile.path),
              tokenizerFile: p.basename(mmprojFile.path),
            ).toJsonString(),
          );
          final encoder = ZipFileEncoder();
          encoder.create(tempZipFile.path);
          await encoder.addFile(modelFile, p.basename(modelFile.path));
          await encoder.addFile(mmprojFile, p.basename(mmprojFile.path));
          await encoder.addFile(manifestFile, ModelBundleManifest.fileName);
          await encoder.close();
          sourceToExport = tempZipFile;
          suggestedName = '${baseName}_vlm_ocr.zip';
          mimeType = 'application/zip';
          extensions = const ['zip'];
        } else {
          suggestedName = baseName.toLowerCase().endsWith('.gguf') ? baseName : '$baseName.gguf';
          mimeType = 'application/octet-stream';
          extensions = const ['gguf'];
        }
      } else if (asset.role == ModelRole.chatLlm || asset.format.isChatLlmFormat) {
        final ext = asset.format == ModelFormat.litertlm ? 'litertlm' : 'gguf';
        suggestedName = baseName.toLowerCase().endsWith('.$ext') ? baseName : '$baseName.$ext';
        mimeType = 'application/octet-stream';
        extensions = [ext];
      } else if (asset.role == ModelRole.ocr && asset.format == ModelFormat.onnx) {
        final bundleDir = modelFile.parent;
        progressNotifier.start(role: asset.role, title: asset.name, stageMessage: 'Packaging OCRia-nano ONNX bundle...');
        final tmpDir = await createAppTempDirectory('folio_export_ocria_');
        tempZipFile = File(p.join(tmpDir.path, '${baseName}_onnx.zip'));
        final manifestFile = File(p.join(tmpDir.path, ModelBundleManifest.fileName));
        await manifestFile.writeAsString(
          ModelBundleManifest.fromAsset(asset, modelFile: p.basename(modelFile.path)).toJsonString(),
        );
        final encoder = ZipFileEncoder();
        encoder.create(tempZipFile.path);
        await for (final entity in bundleDir.list()) {
          if (entity is File && !entity.path.endsWith('.part') && p.basename(entity.path) != ModelBundleManifest.fileName) {
            await encoder.addFile(entity, p.basename(entity.path));
          }
        }
        await encoder.addFile(manifestFile, ModelBundleManifest.fileName);
        await encoder.close();
        sourceToExport = tempZipFile;
        suggestedName = '${baseName}_onnx.zip';
        mimeType = 'application/zip';
        extensions = const ['zip'];
      } else if (asset.role == ModelRole.ocr || asset.format == ModelFormat.traineddata) {
        final lang = OcrLanguagePackManager.languageCodeForAsset(asset);
        suggestedName = '$lang.traineddata';
        mimeType = 'application/octet-stream';
        extensions = const ['traineddata'];
      } else {
        final tokenizerPath = asset.tokenizerPath;
        final tokenizerFile = tokenizerPath != null ? File(tokenizerPath) : null;
        if (tokenizerFile != null && await tokenizerFile.exists()) {
          progressNotifier.start(role: asset.role, title: asset.name, stageMessage: 'Packaging ONNX model and tokenizer...');
          final tmpDir = await createAppTempDirectory('folio_export_onnx_');
          tempZipFile = File(p.join(tmpDir.path, '${baseName}_onnx.zip'));
          final manifestFile = File(p.join(tmpDir.path, ModelBundleManifest.fileName));
          await manifestFile.writeAsString(
            ModelBundleManifest.fromAsset(
              asset,
              modelFile: 'model.onnx',
              tokenizerFile: p.basename(tokenizerFile.path),
            ).toJsonString(),
          );
          final encoder = ZipFileEncoder();
          encoder.create(tempZipFile.path);
          await encoder.addFile(modelFile, 'model.onnx');
          await encoder.addFile(tokenizerFile, p.basename(tokenizerFile.path));
          await encoder.addFile(manifestFile, ModelBundleManifest.fileName);
          await encoder.close();
          sourceToExport = tempZipFile;
          suggestedName = '${baseName}_onnx.zip';
          mimeType = 'application/zip';
          extensions = const ['zip'];
        } else {
          suggestedName = baseName.toLowerCase().endsWith('.onnx') ? baseName : '$baseName.onnx';
          mimeType = 'application/octet-stream';
          extensions = const ['onnx'];
        }
      }

      final totalBytes = await sourceToExport.length();
      progressNotifier.start(role: asset.role, title: asset.name, stageMessage: 'Exporting ${asset.name}...', totalBytes: totalBytes);

      final saver = ref.read(localFileExportSaverProvider);
      return await saver(
        sourceFile: sourceToExport,
        suggestedName: suggestedName,
        mimeType: mimeType,
        extensions: extensions,
        onProgress: (written) => progressNotifier.updateProgress(written, totalBytes: totalBytes),
      );
    } finally {
      progressNotifier.clear();
      if (tempZipFile != null) {
        try {
          if (await tempZipFile.parent.exists()) {
            await tempZipFile.parent.delete(recursive: true);
          }
        } catch (_) {}
      }
    }
  }

  Future<void> deleteModel(ModelAsset asset) async {
    if (asset.role == ModelRole.ocr && asset.format == ModelFormat.gguf) {
      await ref.read(vlmOcrModelManagerProvider).deleteModel(asset);
      await _refreshOcrAfterPackChange();
      return;
    }
    if (asset.role == ModelRole.ocr && asset.format == ModelFormat.onnx) {
      await ref.read(ocriaNanoModelManagerProvider).deleteBundle(asset.id);
      await _refreshOcrAfterPackChange();
      return;
    }
    if (asset.role == ModelRole.ocr) {
      await ref.read(ocrLanguagePackManagerProvider).deletePack(asset.id);
      await _refreshOcrAfterPackChange();
      return;
    }
    if (asset.role == ModelRole.chatLlm) {
      await ref.read(localLlmModelManagerProvider).deleteModel(asset.id);
      final nextActive = await ref.read(modelRepositoryProvider).getActiveModelForRole(ModelRole.chatLlm);
      await _syncInAppLlamaProvider(activeModel: nextActive);
      return;
    }

    if (asset.role == ModelRole.embedding) {
      await ref.read(embeddingQueueServiceProvider).cancel();
      await ref.read(vectorIndexProvider).invalidateModel(asset.id);
    }
    await ref.read(activeOnnxCoordinatorProvider).invalidateModel(asset.id);
    await ref.read(embeddingModelManagerProvider).deleteModel(asset.id);
  }

  /// Keeps the built-in `in_app_local_llama` [ProviderConfiguration] synchronized
  /// with the active local GGUF Chat LLM so users can chat offline immediately
  /// in the AI Assistant without setting up any server.
  Future<void> _syncInAppLlamaProvider({required ModelAsset? activeModel, LocalModelConfig? configOverride}) async {
    final providerRepo = ref.read(providerRepositoryProvider);
    final existing = await providerRepo.getProviderById(InAppLlamaChatProvider.builtInProviderId);
    final now = DateTime.now().toUtc();

    if (activeModel == null) {
      if (existing != null && existing.enabled) {
        await providerRepo.upsertProvider(existing.copyWith(enabled: false, updatedAt: now));
      }
      return;
    }

    final cfg = configOverride ?? await ref.read(localLlmModelManagerProvider).getConfigForModel(activeModel);
    final allProviders = await providerRepo.getProviders();
    final hasAnyDefault = allProviders.any((p) => p.isDefault && p.enabled);

    final nextProvider = ProviderConfiguration(
      id: InAppLlamaChatProvider.builtInProviderId,
      providerType: AiProviderType.inAppLlama,
      name: activeModel.format == ModelFormat.litertlm ? 'On-device LiteRT-LM' : 'On-device GGUF',
      endpoint: InAppLlamaChatProvider.builtInEndpoint,
      modelIdentifier: activeModel.id,
      settings: ProviderSettings(
        contextLength: cfg.contextSize,
        maxOutputTokens: cfg.maxOutputTokens,
        temperature: cfg.temperature,
        streamingEnabled: true,
      ),
      enabled: true,
      isDefault: existing?.isDefault ?? !hasAnyDefault,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    );
    await providerRepo.upsertProvider(nextProvider);
  }

  /// Re-embeds missing (or all, when [forceResetExisting] is true) persisted chunks
  /// for the active embedding model with zero source file re-parsing.
  Future<EmbeddingQueueSnapshot?> reembedActiveLibrary({bool forceResetExisting = false, bool bypassPowerGuard = false}) async {
    final activeModel = await ref.read(modelRepositoryProvider).getActiveModelForRole(ModelRole.embedding);
    if (activeModel == null) return null;

    final provider = await ref.read(embeddingProviderResolverProvider)();
    if (provider == null || !provider.isReady) return null;

    return ref
        .read(embeddingQueueServiceProvider)
        .reembedLibrary(
          provider: provider,
          modelName: activeModel.name,
          forceResetExisting: forceResetExisting,
          bypassPowerGuard: bypassPowerGuard,
        );
  }

  void pauseEmbedding() => ref.read(embeddingQueueServiceProvider).pause();

  Future<void> cancelEmbedding() => ref.read(embeddingQueueServiceProvider).cancel();
}

final modelManagerControllerProvider = NotifierProvider<ModelManagerController, ModelRole>(ModelManagerController.new);

/// Coordinates active model downloads and local model imports with [IBackgroundJobRunner]
/// so large downloads stay alive across Android app switches and inhibit desktop sleep.
class BackgroundModelTaskBridge {
  static const String downloadTaskPrefix = 'folio_model_dl_';
  static const String importTaskId = 'folio_model_import';

  final Set<String> _activeDownloadIds = {};
  bool _importTaskActive = false;
  StreamSubscription<String>? _cancelSub;

  BackgroundModelTaskBridge({required IBackgroundJobRunner runner, required Future<void> Function(String catalogId) onCancelDownload}) {
    _cancelSub = runner.cancelledTaskIds.listen((taskId) {
      if (taskId.startsWith(downloadTaskPrefix)) {
        final catalogId = taskId.substring(downloadTaskPrefix.length);
        if (catalogId.isNotEmpty) {
          unawaited(onCancelDownload(catalogId));
        }
      }
    });
  }

  void syncDownloads(IBackgroundJobRunner runner, Map<String, ModelDownloadProgress> downloads) {
    final nextActiveIds = <String>{};
    for (final entry in downloads.entries) {
      final progress = entry.value;
      if (!progress.isActive) continue;
      nextActiveIds.add(entry.key);
      final taskId = '$downloadTaskPrefix${entry.key}';
      // Scale large multi-GB byte totals to permille (0..1000) so Android Intent Int extras never overflow.
      final hasTotal = progress.totalBytes > 0;
      final scaledProgress = hasTotal ? flooredScaledProgress(progress.downloadedBytes, progress.totalBytes) : 0;
      final descriptor = BackgroundTaskDescriptor(
        taskId: taskId,
        kind: BackgroundTaskKind.modelDownload,
        title: progress.modelName,
        detail: progress.stageMessage ?? (hasTotal ? '${progress.percent}% downloaded' : 'Downloading...'),
        progress: scaledProgress,
        maxProgress: 1000,
        indeterminate: !hasTotal || progress.status == ModelDownloadStatus.verifying,
      );
      if (_activeDownloadIds.contains(entry.key)) {
        unawaited(runner.updateForegroundTask(descriptor));
      } else {
        _activeDownloadIds.add(entry.key);
        unawaited(runner.startForegroundTask(descriptor));
      }
    }

    for (final prevId in _activeDownloadIds.toList()) {
      if (!nextActiveIds.contains(prevId)) {
        _activeDownloadIds.remove(prevId);
        unawaited(runner.finishForegroundTask('$downloadTaskPrefix$prevId'));
      }
    }
  }

  void syncImport(IBackgroundJobRunner runner, ActiveModelImportState? importState) {
    if (importState == null) {
      if (_importTaskActive) {
        _importTaskActive = false;
        unawaited(runner.finishForegroundTask(importTaskId));
      }
      return;
    }

    final hasTotal = importState.totalBytes > 0;
    final scaledProgress = hasTotal ? flooredScaledProgress(importState.downloadedBytes, importState.totalBytes) : 0;
    final descriptor = BackgroundTaskDescriptor(
      taskId: importTaskId,
      kind: BackgroundTaskKind.modelDownload,
      title: 'Importing ${importState.title}',
      detail: importState.stageMessage,
      progress: scaledProgress,
      maxProgress: 1000,
      indeterminate: !hasTotal,
      cancellable: false,
    );
    if (_importTaskActive) {
      unawaited(runner.updateForegroundTask(descriptor));
    } else {
      _importTaskActive = true;
      unawaited(runner.startForegroundTask(descriptor));
    }
  }

  Future<void> dispose() async {
    await _cancelSub?.cancel();
  }
}

final backgroundModelTaskBridgeProvider = Provider<BackgroundModelTaskBridge>((ref) {
  final runner = ref.watch(backgroundJobRunnerProvider);
  final bridge = BackgroundModelTaskBridge(
    runner: runner,
    onCancelDownload: (catalogId) async {
      await ref.read(embeddingModelManagerProvider).cancelDownload(catalogId);
      await ref.read(localLlmModelManagerProvider).cancelDownload(catalogId);
      await ref.read(ocrLanguagePackManagerProvider).cancelDownload(catalogId);
      await ref.read(ocriaNanoModelManagerProvider).cancelDownload(catalogId);
      await ref.read(vlmOcrModelManagerProvider).cancelDownload(catalogId);
    },
  );

  ref.listen<AsyncValue<Map<String, ModelDownloadProgress>>>(modelDownloadsSnapshotProvider, (_, next) {
    final map = next.asData?.value;
    if (map != null) {
      bridge.syncDownloads(runner, map);
    }
  }, fireImmediately: true);

  ref.listen<ActiveModelImportState?>(activeModelImportProvider, (_, next) {
    bridge.syncImport(runner, next);
  }, fireImmediately: true);

  ref.onDispose(() {
    unawaited(bridge.dispose());
  });
  return bridge;
});
