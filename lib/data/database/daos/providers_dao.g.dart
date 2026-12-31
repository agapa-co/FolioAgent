// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'providers_dao.dart';

// ignore_for_file: type=lint
mixin _$ProvidersDaoMixin on DatabaseAccessor<FolioDatabase> {
  $ProviderConfigurationsTable get providerConfigurations => attachedDatabase.providerConfigurations;
  ProvidersDaoManager get managers => ProvidersDaoManager(this);
}

class ProvidersDaoManager {
  final _$ProvidersDaoMixin _db;
  ProvidersDaoManager(this._db);
  $$ProviderConfigurationsTableTableManager get providerConfigurations =>
      $$ProviderConfigurationsTableTableManager(_db.attachedDatabase, _db.providerConfigurations);
}
