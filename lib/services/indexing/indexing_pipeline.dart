import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:folio_agent/domain/common/progress_math.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/document_extraction_worker.dart';
import 'package:folio_agent/services/indexing/indexing_eta_estimator.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:uuid/uuid.dart';

/// Live per-folder state tracked by [IndexingPipeline].
class FolderIndexingState {
  final String folderId;
  final IndexingJob job;
  final Set<String> activeFileNames;
  final int skippedFiles;
  final int unchangedFiles;
  final int queuedHeavyFiles;
  final int remainingHeavyFiles;
  final int remainingHeavyBytes;
  final bool isIndexingHeavyFiles;
  final String? heavyFilesNotice;
  final Duration? estimatedTimeRemaining;
  final int totalQueuedBytes;
  final int processedQueuedBytes;

  const FolderIndexingState({
    required this.folderId,
    required this.job,
    this.activeFileNames = const {},
    this.skippedFiles = 0,
    this.unchangedFiles = 0,
    this.queuedHeavyFiles = 0,
    this.remainingHeavyFiles = 0,
    this.remainingHeavyBytes = 0,
    this.isIndexingHeavyFiles = false,
    this.heavyFilesNotice,
    this.estimatedTimeRemaining,
    this.totalQueuedBytes = 0,
    this.processedQueuedBytes = 0,
  });

  bool get isRunning => job.status == IndexingJobStatus.running || job.status == IndexingJobStatus.queued;
  bool get isPaused => job.status == IndexingJobStatus.paused;
}

/// Live immutable snapshot published by [IndexingPipeline] for the Indexing UI
/// and Home live status banner.
class IndexingPipelineSnapshot {
  final Map<String, FolderIndexingState> folderStates;
  final DateTime updatedAt;
  final DateTime? heavyPhaseEnteredAt;

  const IndexingPipelineSnapshot({this.folderStates = const {}, required this.updatedAt, this.heavyPhaseEnteredAt});

  bool get isAnyRunning => folderStates.values.any((s) => s.isRunning);
  bool get isAnyPaused => folderStates.values.any((s) => s.isPaused);
  bool get hasActiveWork => isAnyRunning || isAnyPaused;

  int get totalFiles => folderStates.values.where((s) => s.isRunning || s.isPaused).fold<int>(0, (sum, s) => sum + s.job.totalFiles);

  int get processedFiles =>
      folderStates.values.where((s) => s.isRunning || s.isPaused).fold<int>(0, (sum, s) => sum + s.job.processedFiles);

  int get failedFiles => folderStates.values.where((s) => s.isRunning || s.isPaused).fold<int>(0, (sum, s) => sum + s.job.failedFiles);

  double get overallProgress => totalFiles <= 0 ? 0.0 : (processedFiles / totalFiles).clamp(0.0, 1.0);

  int get overallProgressPercent => flooredProgressPercentFromCounts(processedFiles, totalFiles);

  List<String> get activeFileNames => [for (final s in folderStates.values) ...s.activeFileNames];

  bool get isIndexingHeavyFiles => folderStates.values.any((s) => s.isRunning && s.isIndexingHeavyFiles);

  int get remainingHeavyFiles =>
      folderStates.values.where((s) => s.isRunning || s.isPaused).fold<int>(0, (sum, s) => sum + s.remainingHeavyFiles);

  int get remainingHeavyBytes =>
      folderStates.values.where((s) => s.isRunning || s.isPaused).fold<int>(0, (sum, s) => sum + s.remainingHeavyBytes);

  String? get heavyFilesNotice {
    for (final s in folderStates.values) {
      if (s.isRunning && s.isIndexingHeavyFiles && s.heavyFilesNotice != null) {
        return s.heavyFilesNotice;
      }
    }
    for (final s in folderStates.values) {
      if ((s.isRunning || s.isPaused) && s.heavyFilesNotice != null) {
        return s.heavyFilesNotice;
      }
    }
    return null;
  }

  Duration? get estimatedTimeRemaining {
    var totalSeconds = 0;
    var hasAny = false;
    for (final s in folderStates.values) {
      if (!s.isRunning) continue;
      final eta = s.estimatedTimeRemaining;
      if (eta != null) {
        hasAny = true;
        totalSeconds += eta.inSeconds;
      }
    }
    return hasAny ? Duration(seconds: totalSeconds) : null;
  }
}

class _FolderControl {
  bool pauseRequested = false;
  bool cancelRequested = false;
  String? pauseReason;
}

/// Callback invoked before starting and cooperatively between documents to check
/// host battery level & OS Power Saver mode.
typedef IndexingPowerGuardCheck =
    FutureOr<PowerGuardDecision> Function({required int requestedConcurrency, required bool bypassPowerGuard});

/// Incremental, resumable, bounded-concurrency document indexing pipeline
///.
///
/// Discovers files via [FolderDiscoveryService], skips unchanged files via
/// metadata + streaming SHA-256 comparison, parses & chunks modified files
/// inside a worker isolate, replaces only affected chunks, persists [IndexingJob]
/// progress for pause/resume/cancel/crash recovery, and captures per-file errors
/// without aborting the folder job.
class IndexingPipeline {
  /// Files at or above this size (25 MB) are classified as heavy, indexed last,
  /// and processed sequentially (`concurrency = 1`) with an explicit UI notice.
  static const int defaultHeavyFileThresholdBytes = 25 * 1024 * 1024;

  final IFolderRepository _folderRepository;
  final IDocumentRepository _documentRepository;
  final IIndexingJobRepository _jobRepository;
  final IFileSystemAdapter _fileSystem;
  final FolderDiscoveryService _discoveryService;
  final DocumentExtractionWorker _worker;
  final IRevisionSnapshotRepository? _revisionSnapshotRepository;
  final int maxRevisionSnapshotsPerDocument;
  final int heavyFileThresholdBytes;
  final IndexingEtaEstimator _etaEstimator;
  int _maxConcurrency;
  DateTime? _heavyPhaseEnteredAt;

  int get maxConcurrency => _maxConcurrency;

  /// Optional callback notified whenever worker concurrency changes so native
  /// pools (e.g., Rust `rayon` via `folio_rust_set_rayon_threads`) stay aligned.
  final void Function(int maxConcurrency)? onConcurrencyChanged;

  /// Updates the bounded worker concurrency dynamically (1..8).
  void setMaxConcurrency(int value) {
    final clamped = value.clamp(1, 8);
    _maxConcurrency = clamped;
    onConcurrencyChanged?.call(clamped);
  }

  /// Optional decoupled callback invoked after indexing finishes completely
  /// (per document, legacy compatibility) when [onIndexingBatchCompleted] is not set.
  final FutureOr<void> Function(String documentId)? onDocumentChunksPersisted;

  /// Optional decoupled batch callback invoked once all active indexing jobs
  /// finish completely, receiving all document IDs whose chunks were persisted
  /// during the run so background embedding never competes with active indexing.
  final FutureOr<void> Function(List<String> documentIds)? onIndexingBatchCompleted;

  /// Optional host battery & Power Saver policy check evaluated before starting
  /// and cooperatively between documents.
  final IndexingPowerGuardCheck? powerGuardCheck;

  final StreamController<IndexingPipelineSnapshot> _snapshotController = StreamController<IndexingPipelineSnapshot>.broadcast();
  final Map<String, FolderIndexingState> _folderStates = {};
  final Map<String, Future<IndexingJob?>> _activeRuns = {};
  final Map<String, _FolderControl> _controls = {};
  final LinkedHashSet<String> _pendingPostIndexDocumentIds = LinkedHashSet<String>();
  int _batchRunDepth = 0;
  bool _disposed = false;

  IndexingPipelineSnapshot _currentSnapshot = IndexingPipelineSnapshot(updatedAt: DateTime.now().toUtc());

  IndexingPipeline({
    required IFolderRepository folderRepository,
    required IDocumentRepository documentRepository,
    required IIndexingJobRepository jobRepository,
    required IFileSystemAdapter fileSystem,
    required FolderDiscoveryService discoveryService,
    required DocumentExtractionWorker worker,
    IRevisionSnapshotRepository? revisionSnapshotRepository,
    this.maxRevisionSnapshotsPerDocument = 5,
    int maxConcurrency = 2,
    this.heavyFileThresholdBytes = defaultHeavyFileThresholdBytes,
    IndexingEtaEstimator? etaEstimator,
    this.onDocumentChunksPersisted,
    this.onIndexingBatchCompleted,
    this.powerGuardCheck,
    this.onConcurrencyChanged,
  }) : _folderRepository = folderRepository,
       _documentRepository = documentRepository,
       _jobRepository = jobRepository,
       _fileSystem = fileSystem,
       _discoveryService = discoveryService,
       _worker = worker,
       _revisionSnapshotRepository = revisionSnapshotRepository,
       _etaEstimator = etaEstimator ?? IndexingEtaEstimator(),
       _maxConcurrency = maxConcurrency.clamp(1, 8);

  IndexingPipelineSnapshot get currentSnapshot => _currentSnapshot;

  Stream<IndexingPipelineSnapshot> get snapshots => _snapshotController.stream;

  /// Recovers any jobs interrupted by a prior app restart or crash.
  ///
  /// Resets orphaned `indexing` documents back to `pending` and marks
  /// interrupted `queued`/`running` jobs as `paused` so the user can resume
  /// them cleanly without losing progress.
  Future<void> recoverInterruptedJobs() async {
    if (_disposed) return;
    await _documentRepository.resetInterruptedIndexingDocuments();
    final incomplete = await _jobRepository.getIncompleteJobs();
    for (final job in incomplete) {
      var recovered = job;
      if (job.status == IndexingJobStatus.running || job.status == IndexingJobStatus.queued) {
        recovered = job.copyWith(
          status: IndexingJobStatus.paused,
          errorMessage: 'Interrupted before completion. Resume to continue indexing.',
        );
        await _jobRepository.updateJob(recovered);
      }
      _folderStates[recovered.folderId] = FolderIndexingState(folderId: recovered.folderId, job: recovered);
    }
    if (incomplete.isNotEmpty) {
      _emitSnapshot();
    }
  }

  /// Indexes (or resumes indexing for) a single folder incrementally.
  ///
  /// When [forceFullReindex] is `true`, every supported file is re-parsed and
  /// re-chunked even if its size, mtime, and SHA-256 hash are unchanged.
  /// When [skipDiscovery] is `true`, uses already-reconciled database entries
  /// instead of re-walking the folder tree immediately.
  Future<IndexingJob?> indexFolder(
    String folderId, {
    bool forceFullReindex = false,
    String? resumeJobId,
    bool skipDiscovery = false,
    bool bypassPowerGuard = false,
    bool throwOnPowerConstraint = false,
  }) {
    if (_disposed) return Future.value(null);
    final existingRun = _activeRuns[folderId];
    if (existingRun != null) return existingRun;

    final control = _FolderControl();
    _controls[folderId] = control;

    final future =
        _runFolderJob(
          folderId: folderId,
          forceFullReindex: forceFullReindex,
          resumeJobId: resumeJobId,
          skipDiscovery: skipDiscovery,
          bypassPowerGuard: bypassPowerGuard,
          throwOnPowerConstraint: throwOnPowerConstraint,
          control: control,
        ).whenComplete(() {
          _activeRuns.remove(folderId);
          _controls.remove(folderId);
          _flushPostIndexHooksIfIdle();
        });

    _activeRuns[folderId] = future;
    return future;
  }

  /// Returns `true` when [doc] was previously marked `skipped` due to OCR
  /// unavailability, disabled OCR, or a scanned PDF lacking an extracted text layer.
  static bool isOcrSkippedDocument(IndexedDocument doc) {
    if (doc.extractionStatus != ExtractionStatus.skipped) return false;
    final ext = doc.fileExtension.toLowerCase();
    final isOcrEligibleFormat =
        ext == 'pdf' || ext == 'png' || ext == 'jpg' || ext == 'jpeg' || ext == 'webp' || ext == 'bmp' || ext == 'tif' || ext == 'tiff';
    final msg = (doc.errorMessage ?? '').toLowerCase();
    if (msg.contains('size limit') || msg.contains('not supported')) return false;
    return isOcrEligibleFormat || msg.contains('ocr') || msg.contains('scanned');
  }

  /// Resets previously OCR-skipped documents across all enabled folders back to
  /// `pending` so the next incremental indexing run processes them with the active
  /// offline OCR engine. Returns the number of requeued documents.
  Future<int> requeueSkippedOcrDocuments() async {
    if (_disposed) return 0;
    final folders = await _folderRepository.getFolders();
    var requeued = 0;
    for (final folder in folders) {
      if (!folder.enabled) continue;
      final docs = await _documentRepository.getDocumentsByFolder(folder.id);
      for (final doc in docs) {
        if (!isOcrSkippedDocument(doc)) continue;
        await _documentRepository.updateExtractionStatus(doc.id, status: ExtractionStatus.pending, errorMessage: null);
        requeued += 1;
      }
    }
    return requeued;
  }

  /// Incrementally indexes all currently enabled folders.
  Future<List<IndexingJob>> indexAllEnabledFolders({
    bool forceFullReindex = false,
    bool bypassPowerGuard = false,
    bool throwOnPowerConstraint = false,
  }) async {
    if (_disposed) return const [];
    _batchRunDepth += 1;
    try {
      final folders = await _folderRepository.getFolders();
      final enabledFolders = folders.where((f) => f.enabled).toList();
      final results = <IndexingJob>[];
      for (final folder in enabledFolders) {
        if (_disposed) break;
        final job = await indexFolder(
          folder.id,
          forceFullReindex: forceFullReindex,
          bypassPowerGuard: bypassPowerGuard,
          throwOnPowerConstraint: throwOnPowerConstraint,
        );
        if (job != null) results.add(job);
      }
      return results;
    } finally {
      _batchRunDepth = (_batchRunDepth - 1).clamp(0, 1000);
      _flushPostIndexHooksIfIdle();
    }
  }

  /// Re-indexes a single document on demand, updating its metadata and chunks.
  Future<IndexedDocument> reindexDocument(String documentId) async {
    final doc = await _documentRepository.getDocumentById(documentId);
    if (doc == null) {
      throw StorageAccessException('Document is no longer in the index.', locator: documentId);
    }

    final availability = await _fileSystem.checkFileAvailability(doc.locator);
    if (availability != FileAvailabilityStatus.accessible) {
      final message = switch (availability) {
        FileAvailabilityStatus.missing => 'Original file is missing at its stored location.',
        FileAvailabilityStatus.permissionRevoked => 'Read permission for this file was revoked.',
        _ => 'Unable to access original document.',
      };
      await _documentRepository.updateExtractionStatus(doc.id, status: ExtractionStatus.missing, errorMessage: message);
      return (await _documentRepository.getDocumentById(doc.id)) ??
          doc.copyWith(extractionStatus: ExtractionStatus.missing, errorMessage: message);
    }

    // Refresh metadata if available so size/mtime stay accurate.
    var targetDoc = doc;
    final freshMeta = await _fileSystem.getFileMetadata(doc.locator);
    if (freshMeta != null) {
      targetDoc = doc.copyWith(
        fileName: freshMeta.fileName,
        mimeType: freshMeta.mimeType,
        fileSize: freshMeta.fileSize,
        lastModified: freshMeta.lastModified,
        extractionStatus: ExtractionStatus.indexing,
        clearErrorMessage: true,
      );
      await _documentRepository.upsertDocuments([targetDoc]);
    } else {
      await _documentRepository.updateExtractionStatus(doc.id, status: ExtractionStatus.indexing);
    }

    final outcome = await _worker.extractDocument(document: targetDoc, fileSystem: _fileSystem, forceReindex: true);
    await _persistOutcome(targetDoc, outcome);
    return (await _documentRepository.getDocumentById(doc.id)) ?? targetDoc;
  }

  /// Requests graceful pause for [folderId]'s active indexing job.
  Future<void> pauseFolder(String folderId, {String? reason}) async {
    final control = _controls[folderId];
    if (control != null) {
      control.pauseRequested = true;
      if (reason != null && reason.isNotEmpty) {
        control.pauseReason = reason;
      }
    }
  }

  /// Requests graceful pause for all running indexing jobs.
  Future<void> pauseAll({String? reason}) async {
    for (final control in _controls.values) {
      control.pauseRequested = true;
      if (reason != null && reason.isNotEmpty) {
        control.pauseReason = reason;
      }
    }
  }

  /// Resumes a paused folder indexing job.
  Future<IndexingJob?> resumeFolder(String folderId, {bool bypassPowerGuard = false, bool throwOnPowerConstraint = false}) async {
    if (_disposed) return null;
    final existingState = _folderStates[folderId];
    final latestJob = existingState?.job ?? await _jobRepository.getLatestJobForFolder(folderId);
    final resumeId = (latestJob != null && latestJob.status == IndexingJobStatus.paused) ? latestJob.id : null;
    return indexFolder(folderId, resumeJobId: resumeId, bypassPowerGuard: bypassPowerGuard, throwOnPowerConstraint: throwOnPowerConstraint);
  }

  /// Resumes all paused folder indexing jobs.
  Future<void> resumeAll({bool bypassPowerGuard = false, bool throwOnPowerConstraint = false}) async {
    if (_disposed) return;
    _batchRunDepth += 1;
    try {
      final pausedIds = [
        for (final entry in _folderStates.entries)
          if (entry.value.isPaused) entry.key,
      ];
      for (final folderId in pausedIds) {
        await resumeFolder(folderId, bypassPowerGuard: bypassPowerGuard, throwOnPowerConstraint: throwOnPowerConstraint);
      }
    } finally {
      _batchRunDepth = (_batchRunDepth - 1).clamp(0, 1000);
      _flushPostIndexHooksIfIdle();
    }
  }

  /// Cancels an active or paused indexing job for [folderId].
  Future<void> cancelFolder(String folderId) async {
    final control = _controls[folderId];
    if (control != null) {
      control.cancelRequested = true;
      return;
    }

    final state = _folderStates[folderId];
    if (state != null && !state.job.status.isTerminal) {
      final cancelled = state.job.copyWith(
        status: IndexingJobStatus.cancelled,
        completedAt: DateTime.now().toUtc(),
        clearErrorMessage: true,
      );
      await _jobRepository.updateJob(cancelled);
      _folderStates[folderId] = FolderIndexingState(folderId: folderId, job: cancelled);
      _emitSnapshot();
    }
  }

  /// Cancels all active and paused indexing jobs.
  Future<void> cancelAll() async {
    final ids = {..._controls.keys, ..._folderStates.keys};
    for (final id in ids) {
      await cancelFolder(id);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final control in _controls.values) {
      control.cancelRequested = true;
    }
    await Future.wait(_activeRuns.values.toList());
    await _snapshotController.close();
  }

  Future<IndexingJob?> _runFolderJob({
    required String folderId,
    required bool forceFullReindex,
    required String? resumeJobId,
    required bool skipDiscovery,
    required bool bypassPowerGuard,
    required bool throwOnPowerConstraint,
    required _FolderControl control,
  }) async {
    final folder = await _folderRepository.getFolderById(folderId);
    if (folder == null || !folder.enabled) return null;

    var effectiveConcurrency = maxConcurrency;
    final guard = powerGuardCheck;
    if (guard != null) {
      final decision = await guard(requestedConcurrency: maxConcurrency, bypassPowerGuard: bypassPowerGuard);
      if (decision.isBlocked) {
        final reason = decision.reason ?? 'Indexing paused to preserve battery.';
        if (throwOnPowerConstraint) {
          throw PowerConstraintException(
            reason,
            operationName: 'indexing',
            batteryPercent: decision.state?.batteryPercent,
            isPowerSaveMode: decision.state?.isPowerSaveMode ?? false,
            isCharging: decision.state?.isCharging ?? false,
          );
        }
        final existingJob = resumeJobId != null ? await _jobRepository.getJobById(resumeJobId) : null;
        final docs = await _documentRepository.getDocumentsByFolder(folderId);
        final pausedJob = (existingJob ?? await _jobRepository.createJob(folderId: folderId, totalFiles: docs.length)).copyWith(
          status: IndexingJobStatus.paused,
          clearCompletedAt: true,
          errorMessage: reason,
        );
        await _jobRepository.updateJob(pausedJob);
        _folderStates[folderId] = FolderIndexingState(folderId: folderId, job: pausedJob);
        _emitSnapshot();
        return pausedJob;
      }
      if (decision.isThrottled && decision.recommendedMaxConcurrency != null) {
        effectiveConcurrency = decision.recommendedMaxConcurrency!.clamp(1, maxConcurrency);
      }
    }

    IndexingJob? job;
    if (resumeJobId != null) {
      job = await _jobRepository.getJobById(resumeJobId);
    }

    if (!skipDiscovery) {
      try {
        // 1. Reconcile filesystem additions, metadata changes, exclusions, and deletions.
        await _discoveryService.scanFolder(folderId);
      } on StorageAccessException catch (e) {
        final failedJob = (job ?? await _jobRepository.createJob(folderId: folderId, totalFiles: 0)).copyWith(
          status: IndexingJobStatus.failed,
          completedAt: DateTime.now().toUtc(),
          errorMessage: e.message,
        );
        await _jobRepository.updateJob(failedJob);
        _folderStates[folderId] = FolderIndexingState(folderId: folderId, job: failedJob);
        _emitSnapshot();
        return failedJob;
      }
    }

    final docs = await _documentRepository.getDocumentsByFolder(folderId);

    // Determine which files need work vs already up-to-date.
    final queue = <IndexedDocument>[];
    var alreadyComplete = 0;
    var alreadyFailed = 0;
    var skippedFiles = 0;
    var unchangedFiles = 0;

    for (final doc in docs) {
      if (forceFullReindex) {
        queue.add(doc);
        continue;
      }
      if (doc.extractionStatus == ExtractionStatus.indexed) {
        alreadyComplete += 1;
        unchangedFiles += 1;
      } else if (doc.extractionStatus == ExtractionStatus.skipped) {
        alreadyComplete += 1;
        skippedFiles += 1;
      } else if (doc.extractionStatus == ExtractionStatus.failed && resumeJobId != null) {
        // Preserve prior failed count when resuming the same job rather than looping forever.
        alreadyComplete += 1;
        alreadyFailed += 1;
      } else {
        queue.add(doc);
      }
    }

    final totalFiles = docs.length;
    var processedFiles = alreadyComplete;
    var failedFiles = alreadyFailed;

    if (queue.isEmpty) {
      final now = DateTime.now().toUtc();
      final IndexingJob completed;
      if (job != null) {
        completed = job.copyWith(
          status: IndexingJobStatus.completed,
          totalFiles: totalFiles,
          processedFiles: totalFiles,
          failedFiles: failedFiles,
          completedAt: now,
          clearErrorMessage: true,
        );
        await _jobRepository.updateJob(completed);
      } else {
        completed = IndexingJob(
          id: 'noop_${folderId}_${now.microsecondsSinceEpoch}',
          folderId: folderId,
          status: IndexingJobStatus.completed,
          totalFiles: totalFiles,
          processedFiles: totalFiles,
          failedFiles: failedFiles,
          startedAt: now,
          completedAt: now,
        );
      }
      _folderStates[folderId] = FolderIndexingState(
        folderId: folderId,
        job: completed,
        skippedFiles: skippedFiles,
        unchangedFiles: unchangedFiles,
      );
      _emitSnapshot();
      return completed;
    }

    // Sort queued documents ascending by file size so small files become
    // searchable immediately and heavy files (`>= heavyFileThresholdBytes`)
    // are indexed last.
    queue.sort((a, b) {
      final bySize = a.fileSize.compareTo(b.fileSize);
      return bySize != 0 ? bySize : a.fileName.compareTo(b.fileName);
    });

    final normalQueue = <IndexedDocument>[];
    final heavyQueue = <IndexedDocument>[];
    for (final doc in queue) {
      if (heavyFileThresholdBytes > 0 && doc.fileSize >= heavyFileThresholdBytes) {
        heavyQueue.add(doc);
      } else {
        normalQueue.add(doc);
      }
    }

    final totalQueuedBytes = queue.fold<int>(0, (sum, d) => sum + (d.fileSize > 0 ? d.fileSize : 0));
    var processedQueuedBytes = 0;
    final totalHeavyCount = heavyQueue.length;
    var remainingHeavyFiles = totalHeavyCount;
    var remainingHeavyBytes = heavyQueue.fold<int>(0, (sum, d) => sum + (d.fileSize > 0 ? d.fileSize : 0));
    var inHeavyPhase = false;
    var activeNormalInFlight = 0;
    var activeHeavyInFlight = 0;

    final pendingNormal = List<IndexedDocument>.of(normalQueue);
    final pendingHeavy = List<IndexedDocument>.of(heavyQueue);

    String? buildHeavyNotice() {
      if (remainingHeavyFiles <= 0) return null;
      final sizeLabel = formatCompactBytes(remainingHeavyBytes);
      final noun = remainingHeavyFiles == 1 ? 'heavy file' : 'heavy files';
      if (inHeavyPhase) {
        return 'Indexing $remainingHeavyFiles $noun ($sizeLabel) — large files may take some time.';
      }
      return '$remainingHeavyFiles $noun ($sizeLabel) will be indexed last.';
    }

    Duration? computeCurrentEta() {
      final remaining = <IndexedDocument>[...pendingNormal, ...pendingHeavy];
      return _etaEstimator.estimateRemaining(
        remainingDocs: remaining,
        normalConcurrency: effectiveConcurrency,
        heavyThresholdBytes: heavyFileThresholdBytes,
        activeNormalInFlight: activeNormalInFlight,
        activeHeavyInFlight: activeHeavyInFlight,
      );
    }

    job ??= await _jobRepository.createJob(folderId: folderId, totalFiles: totalFiles);
    job = job.copyWith(
      status: IndexingJobStatus.running,
      totalFiles: totalFiles,
      processedFiles: processedFiles,
      failedFiles: failedFiles,
      clearCompletedAt: true,
      clearErrorMessage: true,
    );
    await _jobRepository.updateJob(job);

    final activeFileNames = <String>{};
    void publishFolderState() {
      _folderStates[folderId] = FolderIndexingState(
        folderId: folderId,
        job: job!,
        activeFileNames: Set.of(activeFileNames),
        skippedFiles: skippedFiles,
        unchangedFiles: unchangedFiles,
        queuedHeavyFiles: totalHeavyCount,
        remainingHeavyFiles: remainingHeavyFiles,
        remainingHeavyBytes: remainingHeavyBytes,
        isIndexingHeavyFiles: inHeavyPhase,
        heavyFilesNotice: buildHeavyNotice(),
        estimatedTimeRemaining: computeCurrentEta(),
        totalQueuedBytes: totalQueuedBytes,
        processedQueuedBytes: processedQueuedBytes,
      );
      _emitSnapshot();
    }

    publishFolderState();

    var writesSincePersist = 0;
    final persistInterval = queue.length > 50 ? 5 : 1;

    Future<void> processDocument(IndexedDocument doc, {required bool isHeavy}) async {
      activeFileNames.add(doc.fileName);
      if (isHeavy) {
        activeHeavyInFlight += 1;
      } else {
        activeNormalInFlight += 1;
      }
      publishFolderState();

      final docSw = Stopwatch()..start();
      try {
        await _documentRepository.updateExtractionStatus(doc.id, status: ExtractionStatus.indexing);
        final outcome = await _worker.extractDocument(document: doc, fileSystem: _fileSystem, forceReindex: forceFullReindex);
        await _persistOutcome(doc, outcome);

        switch (outcome.kind) {
          case DocumentExtractionOutcomeKind.unchanged:
            unchangedFiles += 1;
          case DocumentExtractionOutcomeKind.skipped:
            skippedFiles += 1;
          case DocumentExtractionOutcomeKind.failed:
            failedFiles += 1;
          case DocumentExtractionOutcomeKind.indexed:
            break;
        }
      } catch (e, st) {
        Log.e('Indexing failed for ${doc.fileName}', error: e, stackTrace: st);
        failedFiles += 1;
        await _documentRepository.updateExtractionStatus(
          doc.id,
          status: ExtractionStatus.failed,
          errorMessage: e is UserFacingException ? e.message : 'Unexpected indexing error: $e',
        );
      } finally {
        docSw.stop();
        _etaEstimator.recordSample(document: doc, elapsed: docSw.elapsed);
        activeFileNames.remove(doc.fileName);
        if (isHeavy) {
          activeHeavyInFlight = (activeHeavyInFlight - 1).clamp(0, 100);
          remainingHeavyFiles = (remainingHeavyFiles - 1).clamp(0, totalHeavyCount);
          remainingHeavyBytes = (remainingHeavyBytes - (doc.fileSize > 0 ? doc.fileSize : 0)).clamp(0, totalQueuedBytes);
        } else {
          activeNormalInFlight = (activeNormalInFlight - 1).clamp(0, 100);
        }
        processedQueuedBytes += doc.fileSize > 0 ? doc.fileSize : 0;
        processedFiles += 1;
        writesSincePersist += 1;
        job = job!.copyWith(processedFiles: processedFiles, failedFiles: failedFiles);
        if (writesSincePersist >= persistInterval || processedFiles >= totalFiles) {
          writesSincePersist = 0;
          if (!_disposed) {
            await _jobRepository.updateJob(job!);
          }
        }
        publishFolderState();
      }
    }

    var completedNormalCount = 0;
    var completedHeavyCount = 0;

    // Phase A: Normal files (`< heavyFileThresholdBytes`) with bounded concurrency.
    if (normalQueue.isNotEmpty) {
      var nextNormalIdx = 0;
      Future<void> normalWorkerLoop() async {
        while (!_disposed && !control.pauseRequested && !control.cancelRequested) {
          if (!bypassPowerGuard && guard != null) {
            final midDecision = await guard(requestedConcurrency: maxConcurrency, bypassPowerGuard: false);
            if (midDecision.isBlocked) {
              control.pauseRequested = true;
              control.pauseReason = midDecision.reason ?? 'Indexing paused due to low battery or Power Saver mode.';
              break;
            }
          }
          final idx = nextNormalIdx;
          if (idx >= normalQueue.length) break;
          nextNormalIdx += 1;

          final doc = normalQueue[idx];
          pendingNormal.remove(doc);
          await processDocument(doc, isHeavy: false);
          completedNormalCount += 1;
        }
      }

      final workerCount = normalQueue.length < effectiveConcurrency ? normalQueue.length : effectiveConcurrency;
      await Future.wait([for (var w = 0; w < workerCount; w++) normalWorkerLoop()]);
    }

    // Phase B: Heavy files (`>= heavyFileThresholdBytes`) processed last, sequentially (concurrency = 1).
    if (heavyQueue.isNotEmpty && !_disposed && !control.pauseRequested && !control.cancelRequested) {
      inHeavyPhase = true;
      _heavyPhaseEnteredAt = DateTime.now().toUtc();
      publishFolderState();

      for (final doc in heavyQueue) {
        if (_disposed || control.pauseRequested || control.cancelRequested) break;
        if (!bypassPowerGuard && guard != null) {
          final midDecision = await guard(requestedConcurrency: 1, bypassPowerGuard: false);
          if (midDecision.isBlocked) {
            control.pauseRequested = true;
            control.pauseReason = midDecision.reason ?? 'Indexing paused due to low battery or Power Saver mode.';
            break;
          }
        }
        pendingHeavy.remove(doc);
        await processDocument(doc, isHeavy: true);
        completedHeavyCount += 1;
      }
      inHeavyPhase = false;
    }

    if (_disposed) return job;

    final completedCount = completedNormalCount + completedHeavyCount;
    final finalStatus = control.cancelRequested
        ? IndexingJobStatus.cancelled
        : control.pauseRequested && completedCount < queue.length
        ? IndexingJobStatus.paused
        : IndexingJobStatus.completed;

    final finalized = job!.copyWith(
      status: finalStatus,
      totalFiles: totalFiles,
      processedFiles: processedFiles,
      failedFiles: failedFiles,
      completedAt: finalStatus.isTerminal ? DateTime.now().toUtc() : null,
      clearCompletedAt: !finalStatus.isTerminal,
      errorMessage: finalStatus == IndexingJobStatus.paused ? control.pauseReason : null,
      clearErrorMessage: finalStatus != IndexingJobStatus.paused,
    );
    await _jobRepository.updateJob(finalized);

    _folderStates[folderId] = FolderIndexingState(
      folderId: folderId,
      job: finalized,
      skippedFiles: skippedFiles,
      unchangedFiles: unchangedFiles,
      queuedHeavyFiles: totalHeavyCount,
      remainingHeavyFiles: finalStatus == IndexingJobStatus.paused ? remainingHeavyFiles : 0,
      remainingHeavyBytes: finalStatus == IndexingJobStatus.paused ? remainingHeavyBytes : 0,
      isIndexingHeavyFiles: false,
      heavyFilesNotice: finalStatus == IndexingJobStatus.paused ? buildHeavyNotice() : null,
      estimatedTimeRemaining: null,
      totalQueuedBytes: totalQueuedBytes,
      processedQueuedBytes: processedQueuedBytes,
    );
    _emitSnapshot();
    return finalized;
  }

  Future<void> _persistOutcome(IndexedDocument doc, DocumentExtractionOutcome outcome) async {
    final now = DateTime.now().toUtc();
    switch (outcome.kind) {
      case DocumentExtractionOutcomeKind.unchanged:
        await _documentRepository.updateExtractionStatus(
          doc.id,
          status: ExtractionStatus.indexed,
          contentHash: outcome.contentHash,
          lastIndexedAt: now,
        );
      case DocumentExtractionOutcomeKind.indexed:
        // Capture a bounded compressed revision snapshot before overwriting chunks of a previously indexed file.
        if (_revisionSnapshotRepository != null &&
            doc.contentHash != null &&
            doc.contentHash!.isNotEmpty &&
            outcome.contentHash != null &&
            doc.contentHash != outcome.contentHash) {
          try {
            final previousChunks = await _documentRepository.getDocumentChunks(doc.id);
            if (previousChunks.isNotEmpty) {
              final prevText = [for (final c in previousChunks) c.extractedText].join('\n\n');
              final compressed = Uint8List.fromList(zlib.encode(utf8.encode(prevText)));
              await _revisionSnapshotRepository.saveSnapshot(
                DocumentRevisionSnapshot(
                  id: const Uuid().v4(),
                  documentId: doc.id,
                  contentHash: doc.contentHash!,
                  compressedText: compressed,
                  capturedAt: now,
                ),
                maxSnapshotsPerDocument: maxRevisionSnapshotsPerDocument,
              );
            }
          } catch (e) {
            Log.w('Failed to capture revision snapshot for ${doc.fileName}: $e');
          }
        }
        await _documentRepository.replaceDocumentChunks(doc.id, outcome.chunks);
        await _documentRepository.updateExtractionStatus(
          doc.id,
          status: ExtractionStatus.indexed,
          contentHash: outcome.contentHash,
          lastIndexedAt: now,
        );
        _pendingPostIndexDocumentIds.add(doc.id);
        if (_activeRuns.isEmpty && _batchRunDepth == 0) {
          _flushPostIndexHooksIfIdle();
        }
      case DocumentExtractionOutcomeKind.skipped:
        await _documentRepository.replaceDocumentChunks(doc.id, const []);
        await _documentRepository.updateExtractionStatus(
          doc.id,
          status: ExtractionStatus.skipped,
          errorMessage: outcome.message,
          lastIndexedAt: now,
        );
      case DocumentExtractionOutcomeKind.failed:
        await _documentRepository.updateExtractionStatus(
          doc.id,
          status: ExtractionStatus.failed,
          errorMessage: outcome.message,
          contentHash: outcome.contentHash,
        );
    }
  }

  void _flushPostIndexHooksIfIdle() {
    if (_disposed || _activeRuns.isNotEmpty || _batchRunDepth > 0) return;
    if (_currentSnapshot.isAnyRunning || _currentSnapshot.isAnyPaused) return;
    if (_pendingPostIndexDocumentIds.isEmpty) return;

    final batchIds = List<String>.unmodifiable(_pendingPostIndexDocumentIds);
    _pendingPostIndexDocumentIds.clear();

    final batchHook = onIndexingBatchCompleted;
    if (batchHook != null) {
      unawaited(
        Future<void>.sync(() => batchHook(batchIds)).catchError((Object e, StackTrace st) {
          Log.w('Post-index batch embedding hook failed for ${batchIds.length} documents: $e');
        }),
      );
      return;
    }

    final singleHook = onDocumentChunksPersisted;
    if (singleHook != null) {
      unawaited(() async {
        for (final docId in batchIds) {
          if (_disposed) break;
          try {
            await singleHook(docId);
          } catch (e) {
            Log.w('Post-index embedding hook failed for $docId: $e');
          }
        }
      }());
    }
  }

  void _emitSnapshot() {
    if (_disposed || _snapshotController.isClosed) return;
    _currentSnapshot = IndexingPipelineSnapshot(
      folderStates: Map.unmodifiable(_folderStates),
      updatedAt: DateTime.now().toUtc(),
      heavyPhaseEnteredAt: _heavyPhaseEnteredAt,
    );
    _snapshotController.add(_currentSnapshot);
  }
}
