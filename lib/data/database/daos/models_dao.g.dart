// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'models_dao.dart';

// ignore_for_file: type=lint
mixin _$ModelsDaoMixin on DatabaseAccessor<FolioDatabase> {
  $ModelAssetsTable get modelAssets => attachedDatabase.modelAssets;
  $ModelConfigurationsTable get modelConfigurations => attachedDatabase.modelConfigurations;
  $ModelDownloadTasksTable get modelDownloadTasks => attachedDatabase.modelDownloadTasks;
  ModelsDaoManager get managers => ModelsDaoManager(this);
}

class ModelsDaoManager {
  final _$ModelsDaoMixin _db;
  ModelsDaoManager(this._db);
  $$ModelAssetsTableTableManager get modelAssets => $$ModelAssetsTableTableManager(_db.attachedDatabase, _db.modelAssets);
  $$ModelConfigurationsTableTableManager get modelConfigurations =>
      $$ModelConfigurationsTableTableManager(_db.attachedDatabase, _db.modelConfigurations);
  $$ModelDownloadTasksTableTableManager get modelDownloadTasks =>
      $$ModelDownloadTasksTableTableManager(_db.attachedDatabase, _db.modelDownloadTasks);
}
