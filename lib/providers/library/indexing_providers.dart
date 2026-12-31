import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/domain/platform/i_speech_to_text_engine.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/ai/ocr_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/runtimes/onnx_speech_to_text_engine.dart';

/// Opt-in offline Speech-to-Text engine backed by the active `ModelRole.speechToText` ONNX pack.
final speechToTextEngineProvider = Provider<ISpeechToTextEngine>((ref) {
  final activeModel = ref.watch(activeSpeechToTextModelProvider).asData?.value;
  final engine = OnnxSpeechToTextEngine(activeModel: activeModel);
  ref.onDispose(() {
    unawaited(engine.dispose());
  });
  return engine;
});

/// Replaceable document parser registry covering all supported offline formats.
final parserRegistryProvider = Provider<DocumentParserRegistry>((ref) {
  return DocumentParserRegistry.defaults(
    pdfRenderer: ref.watch(documentRendererProvider),
    ocrEngine: ref.watch(ocrEngineProvider),
    ocrConfig: ref.watch(ocrSettingsProvider),
    speechToTextEngine: ref.watch(speechToTextEngineProvider),
  );
});

/// Isolate-backed document extraction worker with optional native Rust acceleration.
final documentExtractionWorkerProvider = Provider<DocumentExtractionWorker>((ref) {
  return DocumentExtractionWorker(parserRegistry: ref.watch(parserRegistryProvider), rustEngine: ref.watch(rustEngineServiceProvider));
});

/// Bounded-concurrency incremental indexing pipeline.
final indexingPipelineProvider = Provider<IndexingPipeline>((ref) {
  final embeddingQueue = ref.watch(embeddingQueueServiceProvider);
  final resolveEmbeddingProvider = ref.watch(embeddingProviderResolverProvider);
  final modelRepo = ref.watch(modelRepositoryProvider);

  final rustEngine = ref.watch(rustEngineServiceProvider);
  final initialConcurrency = isAndroid ? 2 : ref.read(backgroundSyncSettingsProvider).clampedDesktopConcurrency;
  rustEngine.setRayonThreads(initialConcurrency);

  final pipeline = IndexingPipeline(
    folderRepository: ref.watch(folderRepositoryProvider),
    documentRepository: ref.watch(documentRepositoryProvider),
    jobRepository: ref.watch(indexingJobRepositoryProvider),
    fileSystem: ref.watch(fileSystemAdapterProvider),
    discoveryService: ref.watch(folderDiscoveryServiceProvider),
    worker: ref.watch(documentExtractionWorkerProvider),
    revisionSnapshotRepository: ref.watch(revisionSnapshotRepositoryProvider),
    maxConcurrency: initialConcurrency,
    powerGuardCheck: ref.watch(indexingPowerGuardProvider),
    onConcurrencyChanged: rustEngine.setRayonThreads,
    onIndexingBatchCompleted: (documentIds) async {
      if (documentIds.isEmpty) return;
      final activeModel = await modelRepo.getActiveModelForRole(ModelRole.embedding);
      if (activeModel == null) return;
      final provider = await resolveEmbeddingProvider();
      if (provider == null || !provider.isReady) return;
      await embeddingQueue.embedDocumentsBatch(documentIds: documentIds, provider: provider, modelName: activeModel.name);
    },
  );
  ref.onDispose(() {
    unawaited(pipeline.dispose());
  });
  return pipeline;
});

/// Live stream of active/paused indexing progress across all folders.
final indexingSnapshotProvider = StreamProvider<IndexingPipelineSnapshot>((ref) async* {
  final pipeline = ref.watch(indexingPipelineProvider);
  yield pipeline.currentSnapshot;
  yield* pipeline.snapshots;
});

/// Persisted indexing job history from Drift.
final recentIndexingJobsProvider = StreamProvider<List<IndexingJob>>((ref) {
  return ref.watch(indexingJobRepositoryProvider).watchRecentJobs(limit: 40);
});

/// Unfiltered reactive stream of all discovered documents for the Indexing Activity screen.
final allDocumentsStreamProvider = StreamProvider<List<IndexedDocument>>((ref) {
  return ref.watch(documentRepositoryProvider).watchDocuments();
});

/// Live SQL-backed count stream of previously skipped OCR-eligible documents.
final skippedOcrDocumentsCountStreamProvider = StreamProvider<int>((ref) {
  return ref.watch(documentRepositoryProvider).watchSkippedOcrDocumentCount();
});

/// Count of previously skipped OCR-eligible documents (scanned PDFs / images)
/// that can be re-indexed once offline OCR is enabled or installed.
final skippedOcrDocumentsCountProvider = Provider<int>((ref) {
  return ref.watch(skippedOcrDocumentsCountStreamProvider).asData?.value ?? 0;
});

/// UI state tracking active single-document re-index operations & filter chips.
class IndexingUiState {
  final Set<String> reindexingDocumentIds;
  final ExtractionStatus? statusFilter;
  final bool recoveryChecked;

  const IndexingUiState({this.reindexingDocumentIds = const {}, this.statusFilter, this.recoveryChecked = false});

  IndexingUiState copyWith({
    Set<String>? reindexingDocumentIds,
    ExtractionStatus? statusFilter,
    bool clearStatusFilter = false,
    bool? recoveryChecked,
  }) {
    return IndexingUiState(
      reindexingDocumentIds: reindexingDocumentIds ?? this.reindexingDocumentIds,
      statusFilter: clearStatusFilter ? null : (statusFilter ?? this.statusFilter),
      recoveryChecked: recoveryChecked ?? this.recoveryChecked,
    );
  }
}

/// Controller exposing indexing lifecycle commands to UI screens.
class IndexingController extends Notifier<IndexingUiState> {
  @override
  IndexingUiState build() => const IndexingUiState();

  Future<void> recoverInterruptedJobsIfNeeded() async {
    if (state.recoveryChecked) return;
    state = state.copyWith(recoveryChecked: true);
    try {
      await ref.read(indexingPipelineProvider).recoverInterruptedJobs();
    } catch (e, st) {
      Log.e('Failed to recover interrupted indexing jobs', error: e, stackTrace: st);
    }
  }

  void setStatusFilter(ExtractionStatus? status) {
    if (status == null) {
      state = state.copyWith(clearStatusFilter: true);
    } else {
      state = state.copyWith(statusFilter: status);
    }
  }

  /// Starts indexing for [folderId]. Throws [PowerConstraintException] on low battery / Power Saver
  /// unless [bypassPowerGuard] is true (explicit user override).
  Future<IndexingJob?> indexFolder(
    String folderId, {
    bool forceFullReindex = false,
    bool skipDiscovery = false,
    bool bypassPowerGuard = false,
  }) {
    return ref
        .read(indexingPipelineProvider)
        .indexFolder(
          folderId,
          forceFullReindex: forceFullReindex,
          skipDiscovery: skipDiscovery,
          bypassPowerGuard: bypassPowerGuard,
          throwOnPowerConstraint: !bypassPowerGuard,
        );
  }

  Future<List<IndexingJob>> indexAllEnabledFolders({bool forceFullReindex = false, bool bypassPowerGuard = false}) {
    return ref
        .read(indexingPipelineProvider)
        .indexAllEnabledFolders(
          forceFullReindex: forceFullReindex,
          bypassPowerGuard: bypassPowerGuard,
          throwOnPowerConstraint: !bypassPowerGuard,
        );
  }

  /// Resets previously OCR-skipped documents to `pending` and immediately starts
  /// incremental indexing across all enabled folders.
  Future<int> reindexSkippedOcrDocuments({bool bypassPowerGuard = false}) async {
    final pipeline = ref.read(indexingPipelineProvider);
    final requeued = await pipeline.requeueSkippedOcrDocuments();
    if (requeued > 0) {
      await pipeline.indexAllEnabledFolders(
        forceFullReindex: false,
        bypassPowerGuard: bypassPowerGuard,
        throwOnPowerConstraint: !bypassPowerGuard,
      );
    }
    return requeued;
  }

  Future<void> pauseFolder(String folderId) => ref.read(indexingPipelineProvider).pauseFolder(folderId);

  Future<void> pauseAll() => ref.read(indexingPipelineProvider).pauseAll();

  Future<IndexingJob?> resumeFolder(String folderId, {bool bypassPowerGuard = false}) => ref
      .read(indexingPipelineProvider)
      .resumeFolder(folderId, bypassPowerGuard: bypassPowerGuard, throwOnPowerConstraint: !bypassPowerGuard);

  Future<void> resumeAll({bool bypassPowerGuard = false}) =>
      ref.read(indexingPipelineProvider).resumeAll(bypassPowerGuard: bypassPowerGuard, throwOnPowerConstraint: !bypassPowerGuard);

  Future<void> cancelFolder(String folderId) => ref.read(indexingPipelineProvider).cancelFolder(folderId);

  Future<void> cancelAll() => ref.read(indexingPipelineProvider).cancelAll();

  Future<IndexedDocument> reindexDocument(String documentId) async {
    if (state.reindexingDocumentIds.contains(documentId)) {
      final existing = await ref.read(documentRepositoryProvider).getDocumentById(documentId);
      if (existing != null) return existing;
    }
    state = state.copyWith(reindexingDocumentIds: {...state.reindexingDocumentIds, documentId});
    try {
      return await ref.read(indexingPipelineProvider).reindexDocument(documentId);
    } finally {
      final next = Set<String>.of(state.reindexingDocumentIds)..remove(documentId);
      state = state.copyWith(reindexingDocumentIds: next);
    }
  }
}

final indexingControllerProvider = NotifierProvider<IndexingController, IndexingUiState>(IndexingController.new);
