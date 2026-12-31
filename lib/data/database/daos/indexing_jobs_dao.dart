import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';

part 'indexing_jobs_dao.g.dart';

@DriftAccessor(tables: [IndexingJobs])
class IndexingJobsDao extends DatabaseAccessor<FolioDatabase> with _$IndexingJobsDaoMixin {
  IndexingJobsDao(super.db);

  Stream<List<IndexingJobRow>> watchRecentJobs({int limit = 25}) {
    return (select(indexingJobs)
          ..orderBy([(t) => OrderingTerm.desc(t.startedAt)])
          ..limit(limit))
        .watch();
  }

  Future<IndexingJobRow?> getLatestJobForFolder(String folderId) {
    return (select(indexingJobs)
          ..where((t) => t.folderId.equals(folderId))
          ..orderBy([(t) => OrderingTerm.desc(t.startedAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<IndexingJobRow?> getJobById(String jobId) {
    return (select(indexingJobs)..where((t) => t.id.equals(jobId))).getSingleOrNull();
  }

  Future<List<IndexingJobRow>> getIncompleteJobs() {
    return (select(indexingJobs)
          ..where((t) => t.status.isIn(const ['queued', 'running', 'paused']))
          ..orderBy([(t) => OrderingTerm.desc(t.startedAt)]))
        .get();
  }

  Future<void> insertJob(IndexingJobsCompanion entry) {
    return into(indexingJobs).insert(entry);
  }

  Future<bool> updateJob(IndexingJobsCompanion entry) {
    return update(indexingJobs).replace(entry);
  }
}
