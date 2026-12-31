// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'reading_states_dao.dart';

// ignore_for_file: type=lint
mixin _$ReadingStatesDaoMixin on DatabaseAccessor<FolioDatabase> {
  $IndexedFoldersTable get indexedFolders => attachedDatabase.indexedFolders;
  $IndexedDocumentsTable get indexedDocuments => attachedDatabase.indexedDocuments;
  $DocumentReadingStatesTable get documentReadingStates => attachedDatabase.documentReadingStates;
  ReadingStatesDaoManager get managers => ReadingStatesDaoManager(this);
}

class ReadingStatesDaoManager {
  final _$ReadingStatesDaoMixin _db;
  ReadingStatesDaoManager(this._db);
  $$IndexedFoldersTableTableManager get indexedFolders => $$IndexedFoldersTableTableManager(_db.attachedDatabase, _db.indexedFolders);
  $$IndexedDocumentsTableTableManager get indexedDocuments =>
      $$IndexedDocumentsTableTableManager(_db.attachedDatabase, _db.indexedDocuments);
  $$DocumentReadingStatesTableTableManager get documentReadingStates =>
      $$DocumentReadingStatesTableTableManager(_db.attachedDatabase, _db.documentReadingStates);
}
