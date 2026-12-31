// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'chunks_dao.dart';

// ignore_for_file: type=lint
mixin _$ChunksDaoMixin on DatabaseAccessor<FolioDatabase> {
  $IndexedFoldersTable get indexedFolders => attachedDatabase.indexedFolders;
  $IndexedDocumentsTable get indexedDocuments => attachedDatabase.indexedDocuments;
  $DocumentChunksTable get documentChunks => attachedDatabase.documentChunks;
  ChunksDaoManager get managers => ChunksDaoManager(this);
}

class ChunksDaoManager {
  final _$ChunksDaoMixin _db;
  ChunksDaoManager(this._db);
  $$IndexedFoldersTableTableManager get indexedFolders => $$IndexedFoldersTableTableManager(_db.attachedDatabase, _db.indexedFolders);
  $$IndexedDocumentsTableTableManager get indexedDocuments =>
      $$IndexedDocumentsTableTableManager(_db.attachedDatabase, _db.indexedDocuments);
  $$DocumentChunksTableTableManager get documentChunks => $$DocumentChunksTableTableManager(_db.attachedDatabase, _db.documentChunks);
}
