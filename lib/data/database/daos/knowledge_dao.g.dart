// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'knowledge_dao.dart';

// ignore_for_file: type=lint
mixin _$KnowledgeDaoMixin on DatabaseAccessor<FolioDatabase> {
  $TagsTable get tags => attachedDatabase.tags;
  $IndexedFoldersTable get indexedFolders => attachedDatabase.indexedFolders;
  $IndexedDocumentsTable get indexedDocuments => attachedDatabase.indexedDocuments;
  $DocumentTagsTable get documentTags => attachedDatabase.documentTags;
  $CollectionsTable get collections => attachedDatabase.collections;
  $CollectionDocumentsTable get collectionDocuments => attachedDatabase.collectionDocuments;
  $DocumentBookmarksTable get documentBookmarks => attachedDatabase.documentBookmarks;
  $DocumentChunksTable get documentChunks => attachedDatabase.documentChunks;
  $DocumentAnnotationsTable get documentAnnotations => attachedDatabase.documentAnnotations;
  KnowledgeDaoManager get managers => KnowledgeDaoManager(this);
}

class KnowledgeDaoManager {
  final _$KnowledgeDaoMixin _db;
  KnowledgeDaoManager(this._db);
  $$TagsTableTableManager get tags => $$TagsTableTableManager(_db.attachedDatabase, _db.tags);
  $$IndexedFoldersTableTableManager get indexedFolders => $$IndexedFoldersTableTableManager(_db.attachedDatabase, _db.indexedFolders);
  $$IndexedDocumentsTableTableManager get indexedDocuments =>
      $$IndexedDocumentsTableTableManager(_db.attachedDatabase, _db.indexedDocuments);
  $$DocumentTagsTableTableManager get documentTags => $$DocumentTagsTableTableManager(_db.attachedDatabase, _db.documentTags);
  $$CollectionsTableTableManager get collections => $$CollectionsTableTableManager(_db.attachedDatabase, _db.collections);
  $$CollectionDocumentsTableTableManager get collectionDocuments =>
      $$CollectionDocumentsTableTableManager(_db.attachedDatabase, _db.collectionDocuments);
  $$DocumentBookmarksTableTableManager get documentBookmarks =>
      $$DocumentBookmarksTableTableManager(_db.attachedDatabase, _db.documentBookmarks);
  $$DocumentChunksTableTableManager get documentChunks => $$DocumentChunksTableTableManager(_db.attachedDatabase, _db.documentChunks);
  $$DocumentAnnotationsTableTableManager get documentAnnotations =>
      $$DocumentAnnotationsTableTableManager(_db.attachedDatabase, _db.documentAnnotations);
}
