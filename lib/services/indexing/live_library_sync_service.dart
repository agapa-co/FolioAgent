import 'dart:async';

import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/i_background_job_runner.dart';
import 'package:folio_agent/domain/platform/i_file_watcher.dart';
import 'package:folio_agent/domain/platform/i_notification_service.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/services/indexing/embedding_queue_service.dart';
import 'package:folio_agent/services/indexing/indexing_eta_estimator.dart';
import 'package:folio_agent/services/indexing/indexing_pipeline.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Coordinates live directory watching ([IFileWatcher]), OS background scheduling
/// ([IBackgroundJobRunner]), completion/progress notifications ([INotificationService]),
/// and incremental re-indexing ([IndexingPipeline]).
///
/// Completely independent of Flutter UI and AI modules (`architecture_boundary_test`).
class LiveLibrarySyncService {
  static const String indexingForegroundTaskId = 'folio_library_indexing';
  static const String embeddingForegroundTaskId = 'folio_library_embedding';
  static const int indexingCompletionNotificationId = 9001;
  static const int watcherWarningNotificationId = 9002;
  static const int embeddingCompletionNotificationId = 9003;

  final IFolderRepository _folderRepository;
  final IndexingPipeline _indexingPipeline;
  final IFileWatcher _fileWatcher;
  final IBackgroundJobRunner _backgroundRunner;
  final INotificationService _notifications;
  final IPowerMonitor? _powerMonitor;
  final EmbeddingQueueService? _embeddingQueue;
  final bool _isDesktop;

  /// Minimum job duration OR file count before emitting an OS completion notification
  /// so routine 1-file background saves never spam desktop toasts.
  final Duration longOperationThreshold;
  final int longOperationFileThreshold;

  StreamSubscription<List<IndexedFolder>>? _foldersSub;
  StreamSubscription<FileWatchBatch>? _batchSub;
  StreamSubscription<FileWatchWarning>? _warningSub;
  StreamSubscription<BackgroundRescanTrigger>? _rescanSub;
  StreamSubscription<String>? _cancelTaskSub;
  StreamSubscription<IndexingPipelineSnapshot>? _pipelineSub;
  StreamSubscription<EmbeddingQueueSnapshot>? _embeddingSub;
  StreamSubscription<BatteryPowerState>? _powerSub;

  BackgroundSyncSettings _settings = const BackgroundSyncSettings();
  List<IndexedFolder> _latestFolders = const [];
  final Set<String> _pendingReindexFolderIds = {};
  final Set<String> _deferredPowerFolderIds = {};
  bool _pausedByPowerGuard = false;
  bool _pausedEmbeddingByPowerGuard = false;
  bool _started = false;
  bool _disposed = false;

  DateTime? _activeRunStartedAt;
  bool _foregroundTaskActive = false;
  int? _runStartProcessedFiles;
  int _peakRunTotalFiles = 0;
  int _lastProcessedFiles = 0;
  int _lastFailedFiles = 0;

  DateTime? _embeddingRunStartedAt;
  bool _embeddingForegroundTaskActive = false;
  int? _embeddingStartEmbeddedChunks;
  int _lastEmbeddedChunks = 0;
  int _lastEmbeddingTotalChunks = 0;
  String? _lastEmbeddingModelName;

  LiveLibrarySyncService({
    required IFolderRepository folderRepository,
    required IndexingPipeline indexingPipeline,
    required IFileWatcher fileWatcher,
    required IBackgroundJobRunner backgroundRunner,
    required INotificationService notifications,
    required bool isDesktop,
    IPowerMonitor? powerMonitor,
    EmbeddingQueueService? embeddingQueue,
    this.longOperationThreshold = const Duration(seconds: 5),
    this.longOperationFileThreshold = 10,
  }) : _folderRepository = folderRepository,
       _indexingPipeline = indexingPipeline,
       _fileWatcher = fileWatcher,
       _backgroundRunner = backgroundRunner,
       _notifications = notifications,
       _powerMonitor = powerMonitor,
       _embeddingQueue = embeddingQueue,
       _isDesktop = isDesktop;

  BackgroundSyncSettings get settings => _settings;

  bool get isStarted => _started;

  /// Starts reactive synchronization across folders, watchers, and background triggers.
  Future<void> start(BackgroundSyncSettings initialSettings) async {
    if (_disposed || _started) return;
    _started = true;
    _settings = initialSettings;
    if (_isDesktop) {
      _indexingPipeline.setMaxConcurrency(initialSettings.clampedDesktopConcurrency);
    }

    _foldersSub = _folderRepository.watchFolders().listen((folders) {
      _latestFolders = folders;
      unawaited(_syncWatchers());
    });

    _batchSub = _fileWatcher.batches.listen((batch) {
      unawaited(_handleWatchBatch(batch));
    });

    _warningSub = _fileWatcher.warnings.listen((warning) {
      unawaited(_handleWatchWarning(warning));
    });

    _rescanSub = _backgroundRunner.rescanTriggers.listen((trigger) {
      unawaited(_handleBackgroundRescan(trigger));
    });

    _cancelTaskSub = _backgroundRunner.cancelledTaskIds.listen((taskId) {
      if (taskId == indexingForegroundTaskId) {
        unawaited(_indexingPipeline.cancelAll());
      } else if (taskId == embeddingForegroundTaskId) {
        unawaited(_embeddingQueue?.cancel() ?? Future<void>.value());
      }
    });

    _pipelineSub = _indexingPipeline.snapshots.listen(_handlePipelineSnapshot);
    if (_embeddingQueue != null) {
      _embeddingSub = _embeddingQueue.snapshots.listen(_handleEmbeddingSnapshot);
    }

    final monitor = _powerMonitor;
    if (monitor != null) {
      _powerSub = monitor.stateStream.listen((powerState) {
        unawaited(_handlePowerStateChanged(powerState));
      });
      unawaited(monitor.refreshState().catchError((_) => BatteryPowerState.unknown()));
    }

    // Perform an initial sync with persisted folders & schedule.
    try {
      _latestFolders = await _folderRepository.getFolders();
      await _syncWatchers();
      await _backgroundRunner.configurePeriodicRescan(initialSettings);
    } catch (e, st) {
      Log.e('LiveLibrarySyncService startup sync failed', error: e, stackTrace: st);
    }
  }

  /// Applies updated [BackgroundSyncSettings] live without restarting the app.
  Future<void> applySettings(BackgroundSyncSettings next) async {
    if (_disposed) return;
    final previous = _settings;
    _settings = next;
    if (_isDesktop) {
      _indexingPipeline.setMaxConcurrency(next.clampedDesktopConcurrency);
    }
    if (!_started || previous == next) return;

    if (previous.liveWatchingEnabled != next.liveWatchingEnabled) {
      await _syncWatchers();
    }
    final scheduleChanged =
        previous.rescanInterval != next.rescanInterval ||
        previous.requireCharging != next.requireCharging ||
        previous.requireBatteryNotLow != next.requireBatteryNotLow;
    if (scheduleChanged) {
      await _backgroundRunner.configurePeriodicRescan(next);
    }
  }

  /// Notifies the user when a long model download completes.
  Future<void> notifyDownloadFinished({
    required String modelName,
    required bool succeeded,
    String? errorMessage,
    int notificationId = 9050,
  }) async {
    if (_disposed || !_settings.notificationsEnabled) return;
    await _notifications.showNotification(
      AppNotification(
        id: notificationId,
        channel: NotificationChannelKind.downloads,
        title: succeeded ? 'Model ready: $modelName' : 'Model download failed',
        body: succeeded ? '"$modelName" finished downloading and verified cleanly.' : (errorMessage ?? 'Could not complete "$modelName".'),
      ),
    );
  }

  Future<void> _syncWatchers() async {
    if (_disposed) return;
    if (!_settings.liveWatchingEnabled) {
      await _fileWatcher.unwatchAll();
      return;
    }
    final enabledFolders = _latestFolders.where((f) => f.enabled).toList();
    await _fileWatcher.syncWatchedFolders(enabledFolders);
  }

  Future<void> _handlePowerStateChanged(BatteryPowerState powerState) async {
    if (_disposed) return;
    final decision = PowerGuardEvaluator.evaluateIndexing(
      state: powerState,
      policy: _settings.powerPolicy,
      requestedConcurrency: _settings.clampedDesktopConcurrency,
    );

    if (decision.isBlocked) {
      if (_indexingPipeline.currentSnapshot.isAnyRunning) {
        Log.w('Pausing active indexing due to power constraint: ${decision.reason}');
        _pausedByPowerGuard = true;
        await _indexingPipeline.pauseAll(reason: decision.reason);
      }
      if (_embeddingQueue != null && _embeddingQueue.currentSnapshot.isRunning) {
        Log.w('Pausing active embedding due to power constraint: ${decision.reason}');
        _pausedEmbeddingByPowerGuard = true;
        _embeddingQueue.pause(reason: decision.reason);
      }
      return;
    }

    // Power restored (plugged in / Power Saver off): resume deferred or power-paused indexing & embedding.
    if (_pausedByPowerGuard) {
      _pausedByPowerGuard = false;
      if (_indexingPipeline.currentSnapshot.isAnyPaused) {
        Log.d('Power restored — automatically resuming indexing paused by power guard.');
        unawaited(_indexingPipeline.resumeAll());
      }
    }
    if (_pausedEmbeddingByPowerGuard) {
      _pausedEmbeddingByPowerGuard = false;
      if (_embeddingQueue != null && _embeddingQueue.currentSnapshot.isPaused) {
        Log.d('Power restored — automatically resuming embedding paused by power guard.');
        unawaited(_embeddingQueue.resumePaused());
      }
    }
    if (_deferredPowerFolderIds.isNotEmpty) {
      final deferred = _deferredPowerFolderIds.toList();
      _deferredPowerFolderIds.clear();
      for (final folderId in deferred) {
        if (_disposed) break;
        unawaited(_runIncrementalFolderUpdate(folderId));
      }
    }
  }

  Future<bool> _isIndexingBlockedByPower() async {
    final monitor = _powerMonitor;
    if (monitor == null) return false;
    final powerState = await monitor.refreshState();
    final decision = PowerGuardEvaluator.evaluateIndexing(
      state: powerState,
      policy: _settings.powerPolicy,
      requestedConcurrency: _settings.clampedDesktopConcurrency,
    );
    return decision.isBlocked;
  }

  Future<void> _handleWatchBatch(FileWatchBatch batch) async {
    if (_disposed || !_settings.liveWatchingEnabled) return;
    Log.d('File watcher batch for folder ${batch.folderId}: ${batch.events.length} coalesced event(s)');

    if (await _isIndexingBlockedByPower()) {
      _deferredPowerFolderIds.add(batch.folderId);
      Log.d('Deferred live watcher reindex for folder ${batch.folderId} while low battery / Power Saver is active.');
      return;
    }

    // If an indexing run for this folder is already in flight, mark it dirty so a
    // trailing incremental pass reconciles late writes cleanly.
    final isRunning = _indexingPipeline.currentSnapshot.folderStates[batch.folderId]?.isRunning ?? false;
    if (isRunning) {
      _pendingReindexFolderIds.add(batch.folderId);
      return;
    }

    await _runIncrementalFolderUpdate(batch.folderId);
  }

  Future<void> _runIncrementalFolderUpdate(String folderId) async {
    if (_disposed) return;
    try {
      await _indexingPipeline.indexFolder(folderId);
    } catch (e, st) {
      Log.e('Live watcher incremental indexing failed for folder $folderId', error: e, stackTrace: st);
    }

    if (!_disposed && _pendingReindexFolderIds.remove(folderId)) {
      await _runIncrementalFolderUpdate(folderId);
    }
  }

  Future<void> _handleWatchWarning(FileWatchWarning warning) async {
    if (_disposed || !_settings.notificationsEnabled) return;
    if (warning.kind != FileWatchWarningKind.inotifyWatchLimitReached) return;
    await _notifications.showNotification(
      AppNotification(
        id: watcherWarningNotificationId,
        channel: NotificationChannelKind.watcherWarnings,
        title: 'Live watching limit reached',
        body: warning.message,
      ),
    );
  }

  Future<void> _handleBackgroundRescan(BackgroundRescanTrigger trigger) async {
    if (_disposed) return;
    if (await _isIndexingBlockedByPower()) {
      Log.d('Skipped background rescan (${trigger.reason}) due to low battery / Power Saver mode.');
      return;
    }
    Log.d('Background rescan triggered (${trigger.reason})');
    try {
      if (trigger.folderId != null && trigger.folderId!.isNotEmpty) {
        await _indexingPipeline.indexFolder(trigger.folderId!);
      } else {
        await _indexingPipeline.indexAllEnabledFolders();
      }
    } catch (e, st) {
      Log.e('Background scheduled rescan failed', error: e, stackTrace: st);
    }
  }

  void _handlePipelineSnapshot(IndexingPipelineSnapshot snapshot) {
    if (_disposed) return;
    final now = DateTime.now().toUtc();

    if (snapshot.isAnyRunning) {
      _activeRunStartedAt ??= now;
      _runStartProcessedFiles ??= snapshot.processedFiles;
      if (snapshot.totalFiles > _peakRunTotalFiles) {
        _peakRunTotalFiles = snapshot.totalFiles;
      }
      _lastProcessedFiles = snapshot.processedFiles;
      _lastFailedFiles = snapshot.failedFiles;

      final etaPart = snapshot.estimatedTimeRemaining != null ? ' · ${formatCompactEta(snapshot.estimatedTimeRemaining)}' : '';
      final heavyPrefix = snapshot.isIndexingHeavyFiles ? 'Heavy files · ' : '';
      final baseDetail = snapshot.activeFileNames.isNotEmpty
          ? '$heavyPrefix${snapshot.processedFiles}/${snapshot.totalFiles}$etaPart · ${snapshot.activeFileNames.first}'
          : '$heavyPrefix${snapshot.processedFiles} of ${snapshot.totalFiles} files processed$etaPart';
      final descriptor = BackgroundTaskDescriptor(
        taskId: indexingForegroundTaskId,
        kind: BackgroundTaskKind.indexing,
        title: snapshot.isIndexingHeavyFiles ? 'Indexing heavy documents' : 'Indexing local documents',
        detail: baseDetail,
        progress: snapshot.processedFiles,
        maxProgress: snapshot.totalFiles > 0 ? snapshot.totalFiles : 100,
        indeterminate: snapshot.totalFiles <= 0,
      );

      if (!_foregroundTaskActive) {
        _foregroundTaskActive = true;
        unawaited(_backgroundRunner.startForegroundTask(descriptor));
      } else {
        unawaited(_backgroundRunner.updateForegroundTask(descriptor));
      }
      return;
    }

    // Transition from running -> idle/completed/paused.
    if (_activeRunStartedAt != null) {
      final elapsed = now.difference(_activeRunStartedAt!);
      final totalFiles = _peakRunTotalFiles;
      final startProcessed = _runStartProcessedFiles ?? 0;
      final processed = _lastProcessedFiles;
      final processedDelta = (processed - startProcessed).clamp(0, totalFiles);
      final failed = _lastFailedFiles;
      final isPaused = snapshot.isAnyPaused;

      _activeRunStartedAt = null;
      _runStartProcessedFiles = null;
      _peakRunTotalFiles = 0;
      _lastProcessedFiles = 0;
      _lastFailedFiles = 0;

      if (_foregroundTaskActive) {
        _foregroundTaskActive = false;
        unawaited(
          _backgroundRunner.finishForegroundTask(
            indexingForegroundTaskId,
            completionMessage: isPaused ? 'Indexing paused' : 'Indexed $processedDelta files',
          ),
        );
      }

      final qualifiesForNotice =
          !isPaused && processedDelta > 0 && (elapsed >= longOperationThreshold || processedDelta >= longOperationFileThreshold);
      if (qualifiesForNotice && _settings.notificationsEnabled) {
        final failedPart = failed > 0 ? ' ($failed failed)' : '';
        unawaited(
          _notifications.showNotification(
            AppNotification(
              id: indexingCompletionNotificationId,
              channel: NotificationChannelKind.indexing,
              title: 'Library indexing complete',
              body: 'Processed $processedDelta ${processedDelta == 1 ? 'document' : 'documents'}$failedPart.',
            ),
          ),
        );
      }
    }
  }

  void _handleEmbeddingSnapshot(EmbeddingQueueSnapshot snapshot) {
    if (_disposed) return;
    final now = DateTime.now().toUtc();

    if (snapshot.isRunning) {
      _embeddingRunStartedAt ??= now;
      _embeddingStartEmbeddedChunks ??= snapshot.embeddedChunks;
      _lastEmbeddedChunks = snapshot.embeddedChunks;
      if (snapshot.totalChunks > _lastEmbeddingTotalChunks) {
        _lastEmbeddingTotalChunks = snapshot.totalChunks;
      }
      _lastEmbeddingModelName = snapshot.modelName;

      final total = snapshot.totalChunks;
      final embedded = snapshot.embeddedChunks;
      final modelLabel = (snapshot.modelName != null && snapshot.modelName!.isNotEmpty) ? snapshot.modelName! : 'Local ONNX';
      final etaLabel = snapshot.estimatedTimeRemaining != null ? ' · ${formatCompactEta(snapshot.estimatedTimeRemaining)}' : '';
      final descriptor = BackgroundTaskDescriptor(
        taskId: embeddingForegroundTaskId,
        kind: BackgroundTaskKind.embedding,
        title: 'Computing embeddings',
        detail: total > 0 ? '$embedded/$total passages$etaLabel · $modelLabel' : (snapshot.statusMessage ?? 'Preparing embeddings...'),
        progress: embedded,
        maxProgress: total > 0 ? total : 100,
        indeterminate: total <= 0,
      );

      if (!_embeddingForegroundTaskActive) {
        _embeddingForegroundTaskActive = true;
        unawaited(_backgroundRunner.startForegroundTask(descriptor));
      } else {
        unawaited(_backgroundRunner.updateForegroundTask(descriptor));
      }
      return;
    }

    if (_embeddingRunStartedAt != null) {
      final elapsed = now.difference(_embeddingRunStartedAt!);
      final startEmbedded = _embeddingStartEmbeddedChunks ?? 0;
      final embeddedDelta = (_lastEmbeddedChunks - startEmbedded).clamp(0, _lastEmbeddingTotalChunks);
      final totalChunks = _lastEmbeddingTotalChunks;
      final modelName = _lastEmbeddingModelName;
      final isPaused = snapshot.isPaused;
      final hasError = snapshot.errorMessage != null && snapshot.errorMessage!.isNotEmpty;

      _embeddingRunStartedAt = null;
      _embeddingStartEmbeddedChunks = null;
      _lastEmbeddedChunks = 0;
      _lastEmbeddingTotalChunks = 0;
      _lastEmbeddingModelName = null;

      if (_embeddingForegroundTaskActive) {
        _embeddingForegroundTaskActive = false;
        unawaited(
          _backgroundRunner.finishForegroundTask(
            embeddingForegroundTaskId,
            completionMessage: isPaused ? 'Embedding paused' : 'Embeddings up to date',
          ),
        );
      }

      final qualifiesForNotice =
          !isPaused &&
          !hasError &&
          (elapsed >= longOperationThreshold || embeddedDelta >= longOperationFileThreshold || totalChunks >= longOperationFileThreshold);
      if (qualifiesForNotice && _settings.notificationsEnabled) {
        final countLabel = embeddedDelta > 0 ? embeddedDelta : snapshot.embeddedChunks;
        final modelLabel = (modelName != null && modelName.isNotEmpty) ? ' for $modelName' : '';
        unawaited(
          _notifications.showNotification(
            AppNotification(
              id: embeddingCompletionNotificationId,
              channel: NotificationChannelKind.embedding,
              title: 'Semantic embeddings ready',
              body: 'Embedded $countLabel ${countLabel == 1 ? 'passage' : 'passages'}$modelLabel.',
            ),
          ),
        );
      }
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _foldersSub?.cancel();
    await _batchSub?.cancel();
    await _warningSub?.cancel();
    await _rescanSub?.cancel();
    await _cancelTaskSub?.cancel();
    await _pipelineSub?.cancel();
    await _embeddingSub?.cancel();
    await _powerSub?.cancel();
    if (_foregroundTaskActive) {
      _foregroundTaskActive = false;
      await _backgroundRunner.finishForegroundTask(indexingForegroundTaskId);
    }
    if (_embeddingForegroundTaskActive) {
      _embeddingForegroundTaskActive = false;
      await _backgroundRunner.finishForegroundTask(embeddingForegroundTaskId);
    }
    await _fileWatcher.unwatchAll();
  }
}
