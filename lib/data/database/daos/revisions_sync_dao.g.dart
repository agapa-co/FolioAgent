// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'revisions_sync_dao.dart';

// ignore_for_file: type=lint
mixin _$RevisionsSyncDaoMixin on DatabaseAccessor<FolioDatabase> {
  $IndexedFoldersTable get indexedFolders => attachedDatabase.indexedFolders;
  $IndexedDocumentsTable get indexedDocuments => attachedDatabase.indexedDocuments;
  $DocumentRevisionSnapshotsTable get documentRevisionSnapshots => attachedDatabase.documentRevisionSnapshots;
  $SyncPeersTable get syncPeers => attachedDatabase.syncPeers;
  $SyncCrdtOplogTable get syncCrdtOplog => attachedDatabase.syncCrdtOplog;
  RevisionsSyncDaoManager get managers => RevisionsSyncDaoManager(this);
}

class RevisionsSyncDaoManager {
  final _$RevisionsSyncDaoMixin _db;
  RevisionsSyncDaoManager(this._db);
  $$IndexedFoldersTableTableManager get indexedFolders => $$IndexedFoldersTableTableManager(_db.attachedDatabase, _db.indexedFolders);
  $$IndexedDocumentsTableTableManager get indexedDocuments =>
      $$IndexedDocumentsTableTableManager(_db.attachedDatabase, _db.indexedDocuments);
  $$DocumentRevisionSnapshotsTableTableManager get documentRevisionSnapshots =>
      $$DocumentRevisionSnapshotsTableTableManager(_db.attachedDatabase, _db.documentRevisionSnapshots);
  $$SyncPeersTableTableManager get syncPeers => $$SyncPeersTableTableManager(_db.attachedDatabase, _db.syncPeers);
  $$SyncCrdtOplogTableTableManager get syncCrdtOplog => $$SyncCrdtOplogTableTableManager(_db.attachedDatabase, _db.syncCrdtOplog);
}
