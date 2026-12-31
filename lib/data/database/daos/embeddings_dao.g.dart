// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'embeddings_dao.dart';

// ignore_for_file: type=lint
mixin _$EmbeddingsDaoMixin on DatabaseAccessor<FolioDatabase> {
  $IndexedFoldersTable get indexedFolders => attachedDatabase.indexedFolders;
  $IndexedDocumentsTable get indexedDocuments => attachedDatabase.indexedDocuments;
  $DocumentChunksTable get documentChunks => attachedDatabase.documentChunks;
  $ModelAssetsTable get modelAssets => attachedDatabase.modelAssets;
  $DocumentEmbeddingsTable get documentEmbeddings => attachedDatabase.documentEmbeddings;
  EmbeddingsDaoManager get managers => EmbeddingsDaoManager(this);
}

class EmbeddingsDaoManager {
  final _$EmbeddingsDaoMixin _db;
  EmbeddingsDaoManager(this._db);
  $$IndexedFoldersTableTableManager get indexedFolders => $$IndexedFoldersTableTableManager(_db.attachedDatabase, _db.indexedFolders);
  $$IndexedDocumentsTableTableManager get indexedDocuments =>
      $$IndexedDocumentsTableTableManager(_db.attachedDatabase, _db.indexedDocuments);
  $$DocumentChunksTableTableManager get documentChunks => $$DocumentChunksTableTableManager(_db.attachedDatabase, _db.documentChunks);
  $$ModelAssetsTableTableManager get modelAssets => $$ModelAssetsTableTableManager(_db.attachedDatabase, _db.modelAssets);
  $$DocumentEmbeddingsTableTableManager get documentEmbeddings =>
      $$DocumentEmbeddingsTableTableManager(_db.attachedDatabase, _db.documentEmbeddings);
}
