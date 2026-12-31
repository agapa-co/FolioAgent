// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'saved_searches_dao.dart';

// ignore_for_file: type=lint
mixin _$SavedSearchesDaoMixin on DatabaseAccessor<FolioDatabase> {
  $SavedSearchesTable get savedSearches => attachedDatabase.savedSearches;
  SavedSearchesDaoManager get managers => SavedSearchesDaoManager(this);
}

class SavedSearchesDaoManager {
  final _$SavedSearchesDaoMixin _db;
  SavedSearchesDaoManager(this._db);
  $$SavedSearchesTableTableManager get savedSearches => $$SavedSearchesTableTableManager(_db.attachedDatabase, _db.savedSearches);
}
