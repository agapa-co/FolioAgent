// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'folders_dao.dart';

// ignore_for_file: type=lint
mixin _$FoldersDaoMixin on DatabaseAccessor<FolioDatabase> {
  $IndexedFoldersTable get indexedFolders => attachedDatabase.indexedFolders;
  $FolderExclusionsTable get folderExclusions => attachedDatabase.folderExclusions;
  $IndexedDocumentsTable get indexedDocuments => attachedDatabase.indexedDocuments;
  FoldersDaoManager get managers => FoldersDaoManager(this);
}

class FoldersDaoManager {
  final _$FoldersDaoMixin _db;
  FoldersDaoManager(this._db);
  $$IndexedFoldersTableTableManager get indexedFolders => $$IndexedFoldersTableTableManager(_db.attachedDatabase, _db.indexedFolders);
  $$FolderExclusionsTableTableManager get folderExclusions =>
      $$FolderExclusionsTableTableManager(_db.attachedDatabase, _db.folderExclusions);
  $$IndexedDocumentsTableTableManager get indexedDocuments =>
      $$IndexedDocumentsTableTableManager(_db.attachedDatabase, _db.indexedDocuments);
}
