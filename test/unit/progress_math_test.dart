import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/common/progress_math.dart';
import 'package:folio_agent/domain/documents/entities/indexing_job.dart';
import 'package:folio_agent/domain/models/model_download_progress.dart';
import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/domain/platform/i_background_job_runner.dart';
import 'package:folio_agent/services/indexing/embedding_queue_service.dart';

void main() {
  group('flooredProgressPercent helpers', () {
    test('floors incomplete progress so 2497/2500 and 2499/2500 stay at 99%', () {
      expect(flooredProgressPercentFromCounts(0, 2500), 0);
      expect(flooredProgressPercentFromCounts(1, 2500), 0);
      expect(flooredProgressPercentFromCounts(24, 2500), 0);
      expect(flooredProgressPercentFromCounts(25, 2500), 1);
      expect(flooredProgressPercentFromCounts(2497, 2500), 99);
      expect(flooredProgressPercentFromCounts(2499, 2500), 99);
      expect(flooredProgressPercentFromCounts(2500, 2500), 100);
      expect(flooredProgressPercentFromCounts(2505, 2500), 100);
      expect(flooredProgressPercentFromCounts(10, 0), 0);
    });

    test('preserves exact percentages without IEEE-754 downward drift', () {
      for (var pct = 0; pct <= 100; pct++) {
        expect(flooredProgressPercentFromCounts(pct, 100), pct);
        expect(flooredProgressPercent(pct / 100.0), pct);
      }
      expect(flooredProgressPercent(0.9988), 99);
      expect(flooredProgressPercent(0.999999), 99);
      expect(flooredProgressPercent(double.nan), 0);
      expect(flooredProgressPercent(-0.2), 0);
      expect(flooredProgressPercent(1.2), 100);
    });

    test('handles multi-GB byte totals safely and caps incomplete scaled progress at scale - 1', () {
      const fourGiB = 4 * 1024 * 1024 * 1024;
      expect(flooredProgressPercentFromCounts(fourGiB - 1, fourGiB), 99);
      expect(flooredScaledProgress(fourGiB - 1, fourGiB, scale: 1000), 999);
      expect(flooredScaledProgress(fourGiB, fourGiB, scale: 1000), 1000);
    });

    test('domain descriptors and snapshots expose floored percentages', () {
      const task = BackgroundTaskDescriptor(
        taskId: 'idx',
        kind: BackgroundTaskKind.indexing,
        title: 'Indexing local documents',
        detail: '2497/2500',
        progress: 2497,
        maxProgress: 2500,
      );
      expect(task.percent, 99);

      final job = IndexingJob(
        id: 'job-1',
        folderId: 'folder-1',
        status: IndexingJobStatus.running,
        totalFiles: 2500,
        processedFiles: 2497,
        failedFiles: 0,
        startedAt: DateTime.utc(2026, 12, 12),
      );
      expect(job.progressPercent, 99);

      final embedding = EmbeddingQueueSnapshot(
        isRunning: true,
        totalChunks: 2500,
        embeddedChunks: 2497,
        updatedAt: DateTime.utc(2026, 12, 12),
      );
      expect(embedding.progressPercent, 99);

      const download = ModelDownloadProgress(
        catalogId: 'qwen',
        modelName: 'Qwen',
        status: ModelDownloadStatus.downloading,
        downloadedBytes: 999,
        totalBytes: 1000,
      );
      expect(download.percent, 99);
    });
  });
}
