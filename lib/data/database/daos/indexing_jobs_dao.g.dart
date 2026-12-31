// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'indexing_jobs_dao.dart';

// ignore_for_file: type=lint
mixin _$IndexingJobsDaoMixin on DatabaseAccessor<FolioDatabase> {
  $IndexedFoldersTable get indexedFolders => attachedDatabase.indexedFolders;
  $IndexingJobsTable get indexingJobs => attachedDatabase.indexingJobs;
  IndexingJobsDaoManager get managers => IndexingJobsDaoManager(this);
}

class IndexingJobsDaoManager {
  final _$IndexingJobsDaoMixin _db;
  IndexingJobsDaoManager(this._db);
  $$IndexedFoldersTableTableManager get indexedFolders => $$IndexedFoldersTableTableManager(_db.attachedDatabase, _db.indexedFolders);
  $$IndexingJobsTableTableManager get indexingJobs => $$IndexingJobsTableTableManager(_db.attachedDatabase, _db.indexingJobs);
}
