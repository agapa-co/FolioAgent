import 'package:folio_agent/domain/documents/entities/indexing_job.dart';

/// Persistence contract for background indexing job history and recovery state.
abstract interface class IIndexingJobRepository {
  Stream<List<IndexingJob>> watchRecentJobs({int limit = 25});

  Future<IndexingJob?> getLatestJobForFolder(String folderId);

  Future<IndexingJob?> getJobById(String jobId);

  /// Returns persisted jobs in `queued`, `running`, or `paused` state for crash/restart recovery.
  Future<List<IndexingJob>> getIncompleteJobs();

  Future<IndexingJob> createJob({required String folderId, required int totalFiles});

  Future<void> updateJob(IndexingJob job);
}
