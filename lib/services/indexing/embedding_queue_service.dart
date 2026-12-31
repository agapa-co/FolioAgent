import 'dart:async';
import 'dart:collection';

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/progress_math.dart';
import 'package:folio_agent/domain/documents/entities/document_chunk.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/domain/search/entities/document_embedding.dart';
import 'package:folio_agent/domain/search/contracts/i_embedding_repository.dart';
import 'package:folio_agent/domain/search/contracts/i_vector_index.dart';
import 'package:folio_agent/services/indexing/indexing_eta_estimator.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/search/onnx/onnx_embedding_provider.dart';
import 'package:folio_agent/services/search/vector/vector_quantizer.dart';

/// Live progress snapshot published by [EmbeddingQueueService].
class EmbeddingQueueSnapshot {
  final String? modelId;
  final String? modelName;
  final bool isRunning;
  final bool isPaused;
  final int totalChunks;
  final int embeddedChunks;
  final double chunksPerSecond;
  final Duration? estimatedTimeRemaining;
  final String? statusMessage;
  final String? errorMessage;
  final DateTime updatedAt;

  const EmbeddingQueueSnapshot({
    this.modelId,
    this.modelName,
    this.isRunning = false,
    this.isPaused = false,
    this.totalChunks = 0,
    this.embeddedChunks = 0,
    this.chunksPerSecond = 0.0,
    this.estimatedTimeRemaining,
    this.statusMessage,
    this.errorMessage,
    required this.updatedAt,
  });

  int get pendingChunks => (totalChunks - embeddedChunks).clamp(0, totalChunks);

  double get progress => totalChunks <= 0 ? 1.0 : (embeddedChunks / totalChunks).clamp(0.0, 1.0);

  int get progressPercent => totalChunks <= 0 ? 100 : flooredProgressPercentFromCounts(embeddedChunks, totalChunks);

  bool get hasPendingWork => pendingChunks > 0;
}

/// Decoupled parallel embedding worker & chunk-only re-embedding migration engine
///.
///
/// Key guarantees:
/// 1. Runs AFTER `DocumentChunk` persistence so newly indexed documents become
/// FTS5-searchable immediately while embeddings compute asynchronously.
/// 2. Serializes incremental per-document embedding requests into a single
/// coalesced queue emitting live [EmbeddingQueueSnapshot] progress so large
/// libraries never spawn concurrent ONNX bursts or drop background monitoring.
/// 3. Switching the active embedding model re-embeds ONLY persisted `DocumentChunk`
/// rows from SQLite — never re-reading, re-parsing, or re-OCR'ing source files.
/// 4. Supports cooperative pause, resume, cancellation, and incremental [IVectorIndex] sync.
class EmbeddingQueueService {
  final IEmbeddingRepository _embeddingRepository;
  final IVectorIndex _vectorIndex;
  final VectorQuantization quantization;
  final int batchSize;
  final FutureOr<PowerGuardDecision> Function({required bool bypassPowerGuard})? powerGuardCheck;
  final FutureOr<IEmbeddingProvider?> Function()? providerResolver;
  final FutureOr<String?> Function()? activeModelNameResolver;

  final StreamController<EmbeddingQueueSnapshot> _snapshotController = StreamController<EmbeddingQueueSnapshot>.broadcast();
  final EmbeddingEtaEstimator _etaEstimator = EmbeddingEtaEstimator();
  EmbeddingQueueSnapshot _snapshot = EmbeddingQueueSnapshot(updatedAt: DateTime.now().toUtc());

  bool _pauseRequested = false;
  bool _cancelRequested = false;
  bool _disposed = false;
  String? _pauseReason;
  EmbeddingCancellationToken? _activeCancelToken;
  Future<void>? _activeRun;

  // Serialized incremental post-index queue.
  final LinkedHashSet<String> _pendingDocumentIds = LinkedHashSet<String>();
  IEmbeddingProvider? _incrementalProvider;
  String? _incrementalModelName;
  bool _incrementalBypassPowerGuard = false;
  Future<void>? _activeIncrementalRun;

  // Coalesced follow-up signal when new documents finish indexing while a full pass is already running.
  IEmbeddingProvider? _pendingFollowUpProvider;
  String? _pendingFollowUpModelName;

  // Last pass parameters for cooperative power-restore / external resume.
  IEmbeddingProvider? _lastProvider;
  String? _lastModelName;
  bool _lastRunWasFullMigration = false;

  EmbeddingQueueService({
    required IEmbeddingRepository embeddingRepository,
    required IVectorIndex vectorIndex,
    this.quantization = VectorQuantization.int8,
    this.batchSize = 16,
    this.powerGuardCheck,
    this.providerResolver,
    this.activeModelNameResolver,
  }) : _embeddingRepository = embeddingRepository,
       _vectorIndex = vectorIndex;

  EmbeddingQueueSnapshot get currentSnapshot => _snapshot;

  Stream<EmbeddingQueueSnapshot> get snapshots => _snapshotController.stream;

  /// Removes deleted or excluded [documentIds] from the pending incremental
  /// embedding queue so removed files are never embedded in the background.
  void cancelDocuments(Iterable<String> documentIds) {
    for (final id in documentIds) {
      _pendingDocumentIds.remove(id);
    }
  }

  /// Enqueues incremental embedding for a newly indexed document and drains
  /// queued documents serially without blocking the indexing pipeline.
  Future<void> embedDocumentChunks({
    required String documentId,
    required IEmbeddingProvider provider,
    String? modelName,
    bool bypassPowerGuard = false,
  }) {
    return embedDocumentsBatch(documentIds: [documentId], provider: provider, modelName: modelName, bypassPowerGuard: bypassPowerGuard);
  }

  /// Enqueues a completed indexing batch of [documentIds] together and drains
  /// them in a single coalesced embedding pass after indexing completes.
  Future<void> embedDocumentsBatch({
    required Iterable<String> documentIds,
    required IEmbeddingProvider provider,
    String? modelName,
    bool bypassPowerGuard = false,
  }) async {
    final ids = [
      for (final id in documentIds)
        if (id.isNotEmpty) id,
    ];
    if (_disposed || !provider.isReady || ids.isEmpty) return;
    final guard = powerGuardCheck;
    if (guard != null) {
      final decision = await guard(bypassPowerGuard: bypassPowerGuard);
      if (decision.isBlocked) {
        Log.d('Deferred background embedding for ${ids.length} document(s): ${decision.reason}');
        return;
      }
    }
    if (_activeRun != null) {
      _pendingFollowUpProvider = provider;
      _pendingFollowUpModelName = modelName;
      return;
    }

    _pendingDocumentIds.addAll(ids);
    _incrementalProvider = provider;
    _incrementalModelName = modelName ?? provider.modelId;
    _incrementalBypassPowerGuard = _incrementalBypassPowerGuard || bypassPowerGuard;

    final existing = _activeIncrementalRun;
    if (existing != null) {
      await existing;
      return;
    }

    _pauseRequested = false;
    _cancelRequested = false;
    _pauseReason = null;
    final token = EmbeddingCancellationToken();
    _activeCancelToken = token;

    final drainFuture = _drainIncrementalQueue(cancelToken: token);
    _activeIncrementalRun = drainFuture;
    try {
      await drainFuture;
    } finally {
      if (identical(_activeIncrementalRun, drainFuture)) {
        _activeIncrementalRun = null;
      }
      if (identical(_activeCancelToken, token)) {
        _activeCancelToken = null;
      }
    }
  }

  /// Runs a full or resumable chunk-only re-embedding pass for [provider.modelId].
  ///
  /// When [forceResetExisting] is `true`, clears existing embeddings for [provider.modelId]
  /// before recomputing every persisted `DocumentChunk` from SQLite (zero source file I/O!).
  Future<EmbeddingQueueSnapshot> reembedLibrary({
    required IEmbeddingProvider provider,
    String? modelName,
    bool forceResetExisting = false,
    bool bypassPowerGuard = false,
  }) async {
    if (_disposed) return _snapshot;

    // Cancel any existing pass cleanly before starting the new pass.
    if (_activeRun != null || _activeIncrementalRun != null) {
      await cancel();
    }

    _pauseRequested = false;
    _cancelRequested = false;
    _pauseReason = null;
    final token = EmbeddingCancellationToken();
    _activeCancelToken = token;

    final label = modelName ?? provider.modelId;
    _lastProvider = provider;
    _lastModelName = label;
    _lastRunWasFullMigration = true;

    final runFuture = _executeLibraryMigration(
      provider: provider,
      modelName: label,
      forceResetExisting: forceResetExisting,
      bypassPowerGuard: bypassPowerGuard,
      cancelToken: token,
    );
    _activeRun = runFuture;

    try {
      await runFuture;
    } finally {
      if (identical(_activeRun, runFuture)) {
        _activeRun = null;
      }
      if (identical(_activeCancelToken, token)) {
        _activeCancelToken = null;
      }
    }

    // Drain any newly persisted documents that arrived while this run was active.
    if (!_disposed && !_pauseRequested && !_cancelRequested && _pendingFollowUpProvider != null) {
      final nextProvider = _pendingFollowUpProvider!;
      final nextName = _pendingFollowUpModelName;
      _pendingFollowUpProvider = null;
      _pendingFollowUpModelName = null;
      if (nextProvider.isReady) {
        return reembedLibrary(provider: nextProvider, modelName: nextName);
      }
    }

    return _snapshot;
  }

  /// Resumes a paused embedding run (e.g. after device charging resumes).
  Future<EmbeddingQueueSnapshot?> resumePaused({bool bypassPowerGuard = false}) async {
    if (_disposed || _activeRun != null || _activeIncrementalRun != null) return null;
    if (!_snapshot.isPaused && _pendingDocumentIds.isEmpty) return null;

    var provider = _lastProvider ?? _incrementalProvider;
    if (provider == null || !provider.isReady) {
      final resolver = providerResolver;
      if (resolver != null) {
        provider = await resolver();
      }
    }
    if (provider == null || !provider.isReady) return null;

    var label = _lastModelName ?? _incrementalModelName;
    if ((label == null || label.isEmpty) && activeModelNameResolver != null) {
      label = await activeModelNameResolver!();
    }
    label ??= provider.modelId;

    if (_lastRunWasFullMigration || _pendingDocumentIds.isEmpty) {
      return reembedLibrary(provider: provider, modelName: label, bypassPowerGuard: bypassPowerGuard);
    }

    final seedDocId = _pendingDocumentIds.first;
    await embedDocumentChunks(documentId: seedDocId, provider: provider, modelName: label, bypassPowerGuard: bypassPowerGuard);
    return _snapshot;
  }

  void pause({String? reason}) {
    _pauseRequested = true;
    _pauseReason = reason;
    _activeCancelToken?.cancel();
  }

  Future<void> cancel() async {
    _cancelRequested = true;
    _pauseRequested = false;
    _pendingDocumentIds.clear();
    _pendingFollowUpProvider = null;
    _pendingFollowUpModelName = null;
    _activeCancelToken?.cancel();
    final run = _activeRun;
    if (run != null) {
      try {
        await run;
      } catch (_) {}
    }
    final incRun = _activeIncrementalRun;
    if (incRun != null) {
      try {
        await incRun;
      } catch (_) {}
    }
  }

  Future<void> _drainIncrementalQueue({required EmbeddingCancellationToken cancelToken}) async {
    final stopwatch = Stopwatch()..start();
    var processedThisRun = 0;
    _etaEstimator.reset();

    var activeProvider = _incrementalProvider;
    var activeLabel = _incrementalModelName ?? activeProvider?.modelId ?? '';
    if (activeProvider == null) return;

    _lastProvider = activeProvider;
    _lastModelName = activeLabel;
    _lastRunWasFullMigration = false;

    final safeBatch = batchSize.clamp(1, 64);

    try {
      while (!_disposed && !_pauseRequested && !_cancelRequested && !cancelToken.isCancelled && _pendingDocumentIds.isNotEmpty) {
        final guard = powerGuardCheck;
        if (!_incrementalBypassPowerGuard && guard != null) {
          final decision = await guard(bypassPowerGuard: false);
          if (decision.isBlocked) {
            _pauseRequested = true;
            _pauseReason = decision.reason ?? 'Embedding paused to preserve battery';
            break;
          }
        }

        if (!activeProvider!.isReady) {
          final resolver = providerResolver;
          final refreshed = resolver != null ? await resolver() : null;
          if (refreshed == null || !refreshed.isReady) {
            _pauseRequested = true;
            _pauseReason = 'Embedding paused — model session released.';
            break;
          }
          activeProvider = refreshed;
          _incrementalProvider = refreshed;
          _lastProvider = refreshed;
          if (activeModelNameResolver != null) {
            activeLabel = (await activeModelNameResolver!()) ?? activeLabel;
            _incrementalModelName = activeLabel;
            _lastModelName = activeLabel;
          }
        }

        final batch = <DocumentChunk>[];
        while (batch.length < safeBatch && _pendingDocumentIds.isNotEmpty) {
          final docId = _pendingDocumentIds.first;
          final missing = await _embeddingRepository.getDocumentChunksMissingEmbeddings(docId, activeProvider.modelId);
          if (missing.isEmpty) {
            _pendingDocumentIds.remove(docId);
            continue;
          }
          final remainingSpace = safeBatch - batch.length;
          if (missing.length <= remainingSpace) {
            batch.addAll(missing);
            _pendingDocumentIds.remove(docId);
          } else {
            // Keep docId in _pendingDocumentIds so remaining chunks of this large document drain next.
            batch.addAll(missing.take(remainingSpace));
            break;
          }
        }

        if (batch.isEmpty) {
          continue;
        }

        if (!_snapshot.isRunning) {
          final initialCoverage = await _embeddingRepository.getCoverageStats(activeProvider.modelId);
          _emit(
            EmbeddingQueueSnapshot(
              modelId: activeProvider.modelId,
              modelName: activeLabel,
              isRunning: true,
              totalChunks: initialCoverage.totalChunks,
              embeddedChunks: initialCoverage.embeddedChunks,
              statusMessage: 'Embedding ${initialCoverage.pendingChunks} passages...',
              updatedAt: DateTime.now().toUtc(),
            ),
          );
        }

        final batchSw = Stopwatch()..start();
        await _runChunksBatch(chunks: batch, provider: activeProvider, modelName: activeLabel, cancelToken: cancelToken);
        batchSw.stop();
        processedThisRun += batch.length;
        _etaEstimator.recordBatch(chunkCount: batch.length, elapsed: batchSw.elapsed);

        final coverage = await _embeddingRepository.getCoverageStats(activeProvider.modelId);
        final elapsedSec = stopwatch.elapsedMilliseconds / 1000.0;
        final rawRate = elapsedSec > 0.05 ? processedThisRun / elapsedSec : 0.0;
        final rate = _etaEstimator.smoothedChunksPerSecond > 0 ? _etaEstimator.smoothedChunksPerSecond : rawRate;
        final eta = _etaEstimator.estimateRemaining(coverage.pendingChunks);

        _emit(
          EmbeddingQueueSnapshot(
            modelId: activeProvider.modelId,
            modelName: activeLabel,
            isRunning: true,
            totalChunks: coverage.totalChunks,
            embeddedChunks: coverage.embeddedChunks,
            chunksPerSecond: rate,
            estimatedTimeRemaining: eta,
            statusMessage: 'Embedded ${coverage.embeddedChunks} of ${coverage.totalChunks} passages',
            updatedAt: DateTime.now().toUtc(),
          ),
        );

        if (_pendingDocumentIds.isNotEmpty) {
          await Future<void>.delayed(Duration.zero);
        }
      }

      if (processedThisRun == 0 && !_pauseRequested && !_cancelRequested && !_snapshot.isRunning) {
        return;
      }

      final modelId = activeProvider!.modelId;
      final coverage = await _embeddingRepository.getCoverageStats(modelId);
      final elapsedSec = stopwatch.elapsedMilliseconds / 1000.0;
      final rate = elapsedSec > 0.05 ? processedThisRun / elapsedSec : 0.0;

      if (_pauseRequested) {
        _emit(
          EmbeddingQueueSnapshot(
            modelId: modelId,
            modelName: activeLabel,
            isRunning: false,
            isPaused: true,
            totalChunks: coverage.totalChunks,
            embeddedChunks: coverage.embeddedChunks,
            chunksPerSecond: rate,
            statusMessage: _pauseReason ?? 'Embedding paused (${coverage.embeddedChunks}/${coverage.totalChunks})',
            updatedAt: DateTime.now().toUtc(),
          ),
        );
      } else if (_cancelRequested) {
        _emit(
          EmbeddingQueueSnapshot(
            modelId: modelId,
            modelName: activeLabel,
            isRunning: false,
            isPaused: false,
            totalChunks: coverage.totalChunks,
            embeddedChunks: coverage.embeddedChunks,
            chunksPerSecond: rate,
            statusMessage: 'Embedding cancelled',
            updatedAt: DateTime.now().toUtc(),
          ),
        );
      } else {
        _emit(
          EmbeddingQueueSnapshot(
            modelId: modelId,
            modelName: activeLabel,
            isRunning: false,
            isPaused: false,
            totalChunks: coverage.totalChunks,
            embeddedChunks: coverage.embeddedChunks,
            chunksPerSecond: rate,
            statusMessage: 'Embeddings up to date',
            updatedAt: DateTime.now().toUtc(),
          ),
        );
      }
    } on EmbeddingCancelledException {
      final modelId = activeProvider!.modelId;
      final coverage = await _embeddingRepository.getCoverageStats(modelId);
      final wasExternalAbort = !_pauseRequested && !_cancelRequested && !cancelToken.isCancelled;
      _emit(
        EmbeddingQueueSnapshot(
          modelId: modelId,
          modelName: activeLabel,
          isRunning: false,
          isPaused: _pauseRequested || wasExternalAbort,
          totalChunks: coverage.totalChunks,
          embeddedChunks: coverage.embeddedChunks,
          statusMessage: (_pauseRequested || wasExternalAbort) ? (_pauseReason ?? 'Embedding paused') : 'Embedding cancelled',
          updatedAt: DateTime.now().toUtc(),
        ),
      );
    } catch (e, st) {
      Log.e('Incremental embedding failed', error: e, stackTrace: st);
      final modelId = activeProvider?.modelId;
      final coverage = modelId != null ? await _embeddingRepository.getCoverageStats(modelId) : const EmbeddingCoverageStats();
      _emit(
        EmbeddingQueueSnapshot(
          modelId: modelId,
          modelName: activeLabel,
          isRunning: false,
          isPaused: false,
          totalChunks: coverage.totalChunks,
          embeddedChunks: coverage.embeddedChunks,
          errorMessage: '$e',
          statusMessage: 'Embedding paused due to error',
          updatedAt: DateTime.now().toUtc(),
        ),
      );
    } finally {
      _incrementalBypassPowerGuard = false;
    }
  }

  Future<void> _executeLibraryMigration({
    required IEmbeddingProvider provider,
    required String modelName,
    required bool forceResetExisting,
    required bool bypassPowerGuard,
    required EmbeddingCancellationToken cancelToken,
  }) async {
    var activeProvider = provider;
    final modelId = activeProvider.modelId;
    final stopwatch = Stopwatch()..start();
    var processedThisRun = 0;
    _etaEstimator.reset();

    try {
      final guard = powerGuardCheck;
      if (guard != null) {
        final preDecision = await guard(bypassPowerGuard: bypassPowerGuard);
        if (preDecision.isBlocked) {
          final coverage = await _embeddingRepository.getCoverageStats(modelId);
          _pauseRequested = true;
          _pauseReason = preDecision.reason ?? 'Embedding paused to preserve battery';
          _emit(
            EmbeddingQueueSnapshot(
              modelId: modelId,
              modelName: modelName,
              isRunning: false,
              isPaused: true,
              totalChunks: coverage.totalChunks,
              embeddedChunks: coverage.embeddedChunks,
              statusMessage: _pauseReason,
              updatedAt: DateTime.now().toUtc(),
            ),
          );
          return;
        }
      }

      if (forceResetExisting) {
        await _embeddingRepository.deleteEmbeddingsForModel(modelId);
        await _vectorIndex.invalidateModel(modelId);
      }

      var coverage = await _embeddingRepository.getCoverageStats(modelId);
      _emit(
        EmbeddingQueueSnapshot(
          modelId: modelId,
          modelName: modelName,
          isRunning: coverage.pendingChunks > 0,
          totalChunks: coverage.totalChunks,
          embeddedChunks: coverage.embeddedChunks,
          statusMessage: coverage.pendingChunks > 0 ? 'Embedding ${coverage.pendingChunks} passages...' : 'All passages embedded',
          updatedAt: DateTime.now().toUtc(),
        ),
      );

      if (coverage.pendingChunks == 0) {
        return;
      }

      final safeBatch = batchSize.clamp(1, 64);

      while (!_disposed && !_pauseRequested && !_cancelRequested && !cancelToken.isCancelled) {
        if (!bypassPowerGuard && guard != null) {
          final midDecision = await guard(bypassPowerGuard: false);
          if (midDecision.isBlocked) {
            _pauseRequested = true;
            _pauseReason = midDecision.reason ?? 'Embedding paused to preserve battery';
            break;
          }
        }
        if (!activeProvider.isReady) {
          final resolver = providerResolver;
          final refreshed = resolver != null ? await resolver() : null;
          if (refreshed == null || !refreshed.isReady) {
            _pauseRequested = true;
            _pauseReason = 'Embedding paused — model session released.';
            break;
          }
          activeProvider = refreshed;
          _lastProvider = refreshed;
        }
        final batch = await _embeddingRepository.getChunksMissingEmbeddings(modelId, limit: safeBatch);
        if (batch.isEmpty) break;

        final batchSw = Stopwatch()..start();
        await _runChunksBatch(chunks: batch, provider: activeProvider, modelName: modelName, cancelToken: cancelToken);
        batchSw.stop();
        processedThisRun += batch.length;
        _etaEstimator.recordBatch(chunkCount: batch.length, elapsed: batchSw.elapsed);

        coverage = await _embeddingRepository.getCoverageStats(modelId);
        final elapsedSec = stopwatch.elapsedMilliseconds / 1000.0;
        final rawRate = elapsedSec > 0.05 ? processedThisRun / elapsedSec : 0.0;
        final rate = _etaEstimator.smoothedChunksPerSecond > 0 ? _etaEstimator.smoothedChunksPerSecond : rawRate;
        final eta = _etaEstimator.estimateRemaining(coverage.pendingChunks);

        _emit(
          EmbeddingQueueSnapshot(
            modelId: modelId,
            modelName: modelName,
            isRunning: true,
            totalChunks: coverage.totalChunks,
            embeddedChunks: coverage.embeddedChunks,
            chunksPerSecond: rate,
            estimatedTimeRemaining: eta,
            statusMessage: 'Embedded ${coverage.embeddedChunks} of ${coverage.totalChunks} passages',
            updatedAt: DateTime.now().toUtc(),
          ),
        );

        // Yield between SQLite batches when more chunks remain so concurrent FTS5 queries stay snappy.
        if (coverage.pendingChunks > 0) {
          await Future<void>.delayed(Duration.zero);
        }
      }

      coverage = await _embeddingRepository.getCoverageStats(modelId);
      final elapsedSec = stopwatch.elapsedMilliseconds / 1000.0;
      final rate = elapsedSec > 0.05 ? processedThisRun / elapsedSec : 0.0;

      if (_pauseRequested) {
        _emit(
          EmbeddingQueueSnapshot(
            modelId: modelId,
            modelName: modelName,
            isRunning: false,
            isPaused: true,
            totalChunks: coverage.totalChunks,
            embeddedChunks: coverage.embeddedChunks,
            chunksPerSecond: rate,
            statusMessage: _pauseReason ?? 'Embedding paused (${coverage.embeddedChunks}/${coverage.totalChunks})',
            updatedAt: DateTime.now().toUtc(),
          ),
        );
      } else if (_cancelRequested) {
        _emit(
          EmbeddingQueueSnapshot(
            modelId: modelId,
            modelName: modelName,
            isRunning: false,
            isPaused: false,
            totalChunks: coverage.totalChunks,
            embeddedChunks: coverage.embeddedChunks,
            chunksPerSecond: rate,
            statusMessage: 'Embedding cancelled',
            updatedAt: DateTime.now().toUtc(),
          ),
        );
      } else {
        _emit(
          EmbeddingQueueSnapshot(
            modelId: modelId,
            modelName: modelName,
            isRunning: false,
            isPaused: false,
            totalChunks: coverage.totalChunks,
            embeddedChunks: coverage.embeddedChunks,
            chunksPerSecond: rate,
            statusMessage: 'Embeddings up to date',
            updatedAt: DateTime.now().toUtc(),
          ),
        );
      }
    } on EmbeddingCancelledException {
      final coverage = await _embeddingRepository.getCoverageStats(modelId);
      final wasExternalAbort = !_pauseRequested && !_cancelRequested && !cancelToken.isCancelled;
      _emit(
        EmbeddingQueueSnapshot(
          modelId: modelId,
          modelName: modelName,
          isRunning: false,
          isPaused: _pauseRequested || wasExternalAbort,
          totalChunks: coverage.totalChunks,
          embeddedChunks: coverage.embeddedChunks,
          statusMessage: (_pauseRequested || wasExternalAbort) ? (_pauseReason ?? 'Embedding paused') : 'Embedding cancelled',
          updatedAt: DateTime.now().toUtc(),
        ),
      );
    } catch (e, st) {
      Log.e('Embedding migration failed for model $modelId', error: e, stackTrace: st);
      final coverage = await _embeddingRepository.getCoverageStats(modelId);
      _emit(
        EmbeddingQueueSnapshot(
          modelId: modelId,
          modelName: modelName,
          isRunning: false,
          isPaused: false,
          totalChunks: coverage.totalChunks,
          embeddedChunks: coverage.embeddedChunks,
          errorMessage: '$e',
          statusMessage: 'Embedding paused due to error',
          updatedAt: DateTime.now().toUtc(),
        ),
      );
    }
  }

  Future<void> _runChunksBatch({
    required List<DocumentChunk> chunks,
    required IEmbeddingProvider provider,
    required String modelName,
    required EmbeddingCancellationToken cancelToken,
  }) async {
    final texts = [
      for (final chunk in chunks)
        (chunk.heading != null && chunk.heading!.trim().isNotEmpty)
            ? '${chunk.heading!.trim()}\n${chunk.extractedText}'
            : chunk.extractedText,
    ];

    final vectors = await provider.embedPassages(texts, cancelToken: cancelToken);
    if (vectors.length != chunks.length) {
      throw StateError('Embedding provider "$modelName" returned ${vectors.length} vectors for ${chunks.length} chunks.');
    }

    final now = DateTime.now().toUtc();
    final records = <DocumentEmbeddingRecord>[];
    final chunkIds = <String>[];

    for (var i = 0; i < chunks.length; i++) {
      final chunk = chunks[i];
      final normalized = VectorQuantizer.l2Normalize(vectors[i]);
      final encoded = VectorQuantizer.encode(normalized, quantization: quantization);
      records.add(
        DocumentEmbeddingRecord(
          id: 'emb_${provider.modelId}_${chunk.id}',
          chunkId: chunk.id,
          embeddingModelId: provider.modelId,
          vectorData: encoded.bytes,
          vectorDimensions: encoded.dimensions,
          quantization: encoded.quantization,
          vectorScale: encoded.scale,
          createdAt: now,
        ),
      );
      chunkIds.add(chunk.id);
    }

    await _embeddingRepository.upsertEmbeddings(records);
    final entries = await _embeddingRepository.loadVectorsForChunkIds(provider.modelId, chunkIds);
    if (entries.isNotEmpty) {
      await _vectorIndex.upsertEntries(provider.modelId, entries);
    }
  }

  void _emit(EmbeddingQueueSnapshot next) {
    if (_disposed || _snapshotController.isClosed) return;
    _snapshot = next;
    _snapshotController.add(next);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await cancel();
    await _snapshotController.close();
  }
}
