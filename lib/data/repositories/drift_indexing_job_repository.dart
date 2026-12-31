import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:uuid/uuid.dart';

class DriftIndexingJobRepository implements IIndexingJobRepository {
  final FolioDatabase _db;
  final Uuid _uuid;

  DriftIndexingJobRepository(this._db, {Uuid uuid = const Uuid()}) : _uuid = uuid;

  @override
  Stream<List<IndexingJob>> watchRecentJobs({int limit = 25}) {
    return _db.indexingJobsDao.watchRecentJobs(limit: limit).map((rows) => rows.map(_mapJob).toList());
  }

  @override
  Future<IndexingJob?> getLatestJobForFolder(String folderId) async {
    final row = await _db.indexingJobsDao.getLatestJobForFolder(folderId);
    return row == null ? null : _mapJob(row);
  }

  @override
  Future<IndexingJob?> getJobById(String jobId) async {
    final row = await _db.indexingJobsDao.getJobById(jobId);
    return row == null ? null : _mapJob(row);
  }

  @override
  Future<List<IndexingJob>> getIncompleteJobs() async {
    final rows = await _db.indexingJobsDao.getIncompleteJobs();
    return rows.map(_mapJob).toList();
  }

  @override
  Future<IndexingJob> createJob({required String folderId, required int totalFiles}) async {
    final now = DateTime.now().toUtc();
    final id = _uuid.v4();
    await _db.indexingJobsDao.insertJob(
      IndexingJobsCompanion.insert(
        id: id,
        folderId: folderId,
        status: IndexingJobStatus.queued.name,
        totalFiles: Value(totalFiles),
        processedFiles: const Value(0),
        failedFiles: const Value(0),
        startedAt: now,
      ),
    );
    return IndexingJob(
      id: id,
      folderId: folderId,
      status: IndexingJobStatus.queued,
      totalFiles: totalFiles,
      processedFiles: 0,
      failedFiles: 0,
      startedAt: now,
    );
  }

  @override
  Future<void> updateJob(IndexingJob job) async {
    await _db.indexingJobsDao.updateJob(
      IndexingJobsCompanion(
        id: Value(job.id),
        folderId: Value(job.folderId),
        status: Value(job.status.name),
        totalFiles: Value(job.totalFiles),
        processedFiles: Value(job.processedFiles),
        failedFiles: Value(job.failedFiles),
        startedAt: Value(job.startedAt.toUtc()),
        completedAt: Value(job.completedAt?.toUtc()),
        errorMessage: Value(job.errorMessage),
      ),
    );
  }

  IndexingJob _mapJob(IndexingJobRow row) {
    return IndexingJob(
      id: row.id,
      folderId: row.folderId,
      status: IndexingJobStatus.fromStorageKey(row.status),
      totalFiles: row.totalFiles,
      processedFiles: row.processedFiles,
      failedFiles: row.failedFiles,
      startedAt: row.startedAt,
      completedAt: row.completedAt,
      errorMessage: row.errorMessage,
    );
  }
}
