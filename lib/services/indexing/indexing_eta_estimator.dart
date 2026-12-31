import 'dart:math' as math;

import 'package:folio_agent/domain/documents/entities/indexed_document.dart';

/// Format throughput classes for byte-and-format-weighted indexing ETA estimation.
enum IndexingFormatBucket {
  text,
  office,
  pdf,
  imageOcr,
  other;

  static IndexingFormatBucket classify(IndexedDocument doc) {
    final ext = doc.fileExtension.toLowerCase();
    return switch (ext) {
      'txt' || 'text' || 'log' || 'md' || 'markdown' || 'mdown' || 'mkd' || 'csv' || 'tsv' => IndexingFormatBucket.text,
      'docx' || 'xlsx' || 'xlsm' || 'pptx' || 'epub' => IndexingFormatBucket.office,
      'pdf' => IndexingFormatBucket.pdf,
      'png' || 'jpg' || 'jpeg' || 'webp' || 'bmp' || 'tif' || 'tiff' => IndexingFormatBucket.imageOcr,
      _ => IndexingFormatBucket.other,
    };
  }
}

/// Pure-Dart byte-and-format-weighted EWMA ETA estimator for [IndexingPipeline].
///
/// Accounts for sorting documents smallest-to-largest by tracking throughput
/// separately per format class (fast plain text vs Office archives vs PDFs vs
/// OCR images) plus per-file fixed overhead, and respecting single-worker
/// throttling during the heavy-file phase.
class IndexingEtaEstimator {
  static const double _alpha = 0.30;

  /// Conservative initial throughput priors (bytes per second) before samples arrive.
  final Map<IndexingFormatBucket, double> _bytesPerSec = {
    IndexingFormatBucket.text: 8 * 1024 * 1024, // 8 MB/s
    IndexingFormatBucket.office: 2.5 * 1024 * 1024, // 2.5 MB/s
    IndexingFormatBucket.pdf: 1.2 * 1024 * 1024, // 1.2 MB/s
    IndexingFormatBucket.imageOcr: 300 * 1024, // 300 KB/s (OCR)
    IndexingFormatBucket.other: 4 * 1024 * 1024, // 4 MB/s
  };

  /// Conservative per-file base overhead (hashing, DB writes, isolate dispatch) in seconds.
  double _baseSecondsPerFile = 0.06;
  int _completedSamples = 0;

  int get completedSamples => _completedSamples;

  /// Records a completed document extraction sample to calibrate future ETAs.
  void recordSample({required IndexedDocument document, required Duration elapsed}) {
    final elapsedSec = elapsed.inMicroseconds / 1e6;
    if (elapsedSec <= 0.001) return;

    final bucket = IndexingFormatBucket.classify(document);
    final bytes = math.max(document.fileSize, 1024);

    if (bytes < 64 * 1024) {
      // Small files primarily calibrate fixed per-file overhead.
      _baseSecondsPerFile = (_alpha * elapsedSec) + ((1 - _alpha) * _baseSecondsPerFile);
      _baseSecondsPerFile = _baseSecondsPerFile.clamp(0.01, 2.0);
    } else {
      final variableSec = math.max(0.005, elapsedSec - _baseSecondsPerFile);
      final observedRate = (bytes / variableSec).clamp(16 * 1024.0, 250 * 1024 * 1024.0);
      final prev = _bytesPerSec[bucket] ?? (2 * 1024 * 1024.0);
      _bytesPerSec[bucket] = (_alpha * observedRate) + ((1 - _alpha) * prev);
    }

    _completedSamples += 1;
  }

  /// Estimates remaining duration for [remainingDocs].
  ///
  /// Splits normal files (parallelized across [normalConcurrency]) from heavy
  /// files (`fileSize >= heavyThresholdBytes`, executed sequentially at
  /// concurrency 1) so ETA stays realistic before and during the heavy phase.
  Duration? estimateRemaining({
    required Iterable<IndexedDocument> remainingDocs,
    required int normalConcurrency,
    required int heavyThresholdBytes,
    int activeNormalInFlight = 0,
    int activeHeavyInFlight = 0,
  }) {
    final effConcurrency = math.max(1, normalConcurrency);
    var normalSeconds = 0.0;
    var heavySeconds = 0.0;
    var count = 0;

    for (final doc in remainingDocs) {
      count += 1;
      final bucket = IndexingFormatBucket.classify(doc);
      final rate = _bytesPerSec[bucket] ?? (2 * 1024 * 1024.0);
      final docSec = _baseSecondsPerFile + (math.max(doc.fileSize, 0) / rate);
      if (heavyThresholdBytes > 0 && doc.fileSize >= heavyThresholdBytes) {
        heavySeconds += docSec;
      } else {
        normalSeconds += docSec;
      }
    }

    if (count == 0 && activeNormalInFlight == 0 && activeHeavyInFlight == 0) {
      return Duration.zero;
    }

    // Account for in-flight work conservatively (half-completed on average).
    final inFlightSeconds = (activeNormalInFlight * _baseSecondsPerFile * 0.5) + (activeHeavyInFlight * 2.0);
    final totalSec = (normalSeconds / effConcurrency) + heavySeconds + inFlightSeconds;
    if (!totalSec.isFinite || totalSec <= 0) return null;

    return Duration(seconds: totalSec.ceil().clamp(1, 365 * 24 * 3600));
  }
}

/// Pure-Dart EWMA throughput smoother and ETA calculator for [EmbeddingQueueService].
class EmbeddingEtaEstimator {
  static const double _alpha = 0.35;

  double _smoothedChunksPerSecond = 0.0;
  int _batchesRecorded = 0;

  double get smoothedChunksPerSecond => _smoothedChunksPerSecond;
  int get batchesRecorded => _batchesRecorded;

  void reset() {
    _smoothedChunksPerSecond = 0.0;
    _batchesRecorded = 0;
  }

  /// Records a completed embedding batch of [chunkCount] taking [elapsed].
  void recordBatch({required int chunkCount, required Duration elapsed}) {
    if (chunkCount <= 0) return;
    final elapsedSec = elapsed.inMicroseconds / 1e6;
    if (elapsedSec <= 0.005) return;

    final batchRate = chunkCount / elapsedSec;
    if (_batchesRecorded == 0 || _smoothedChunksPerSecond <= 0) {
      _smoothedChunksPerSecond = batchRate;
    } else {
      _smoothedChunksPerSecond = (_alpha * batchRate) + ((1 - _alpha) * _smoothedChunksPerSecond);
    }
    _batchesRecorded += 1;
  }

  /// Estimates remaining duration for [pendingChunks], or `null` if no valid
  /// rate sample has been recorded yet.
  Duration? estimateRemaining(int pendingChunks) {
    if (pendingChunks <= 0) return Duration.zero;
    if (_smoothedChunksPerSecond <= 0.001) return null;
    final seconds = pendingChunks / _smoothedChunksPerSecond;
    if (!seconds.isFinite) return null;
    return Duration(seconds: seconds.ceil().clamp(1, 365 * 24 * 3600));
  }
}

/// Pure-Dart concise ETA formatter usable across services and UI without Flutter imports.
String formatCompactEta(Duration? eta) {
  if (eta == null) return 'Estimating...';
  final secs = eta.inSeconds;
  if (secs <= 0) return '< 5s left';
  if (secs < 10) return '< 10s left';
  if (secs < 60) return '~${secs}s left';
  final minutes = secs ~/ 60;
  final remSecs = secs % 60;
  if (minutes < 60) {
    return remSecs == 0 ? '~${minutes}m left' : '~${minutes}m ${remSecs}s left';
  }
  final hours = minutes ~/ 60;
  final remMins = minutes % 60;
  return remMins == 0 ? '~${hours}h left' : '~${hours}h ${remMins}m left';
}

/// Pure-Dart byte size helper usable in background services (avoids Flutter imports).
String formatCompactBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
