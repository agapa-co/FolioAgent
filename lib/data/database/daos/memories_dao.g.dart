// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'memories_dao.dart';

// ignore_for_file: type=lint
mixin _$MemoriesDaoMixin on DatabaseAccessor<FolioDatabase> {
  $ProviderConfigurationsTable get providerConfigurations => attachedDatabase.providerConfigurations;
  $AgentConversationsTable get agentConversations => attachedDatabase.agentConversations;
  $AgentMemoriesTable get agentMemories => attachedDatabase.agentMemories;
  MemoriesDaoManager get managers => MemoriesDaoManager(this);
}

class MemoriesDaoManager {
  final _$MemoriesDaoMixin _db;
  MemoriesDaoManager(this._db);
  $$ProviderConfigurationsTableTableManager get providerConfigurations =>
      $$ProviderConfigurationsTableTableManager(_db.attachedDatabase, _db.providerConfigurations);
  $$AgentConversationsTableTableManager get agentConversations =>
      $$AgentConversationsTableTableManager(_db.attachedDatabase, _db.agentConversations);
  $$AgentMemoriesTableTableManager get agentMemories => $$AgentMemoriesTableTableManager(_db.attachedDatabase, _db.agentMemories);
}
