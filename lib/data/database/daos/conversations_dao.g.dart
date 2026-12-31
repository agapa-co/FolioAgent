// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'conversations_dao.dart';

// ignore_for_file: type=lint
mixin _$ConversationsDaoMixin on DatabaseAccessor<FolioDatabase> {
  $ProviderConfigurationsTable get providerConfigurations => attachedDatabase.providerConfigurations;
  $AgentConversationsTable get agentConversations => attachedDatabase.agentConversations;
  $AgentMessagesTable get agentMessages => attachedDatabase.agentMessages;
  $IndexedFoldersTable get indexedFolders => attachedDatabase.indexedFolders;
  $IndexedDocumentsTable get indexedDocuments => attachedDatabase.indexedDocuments;
  $DocumentChunksTable get documentChunks => attachedDatabase.documentChunks;
  $AgentCitationsTable get agentCitations => attachedDatabase.agentCitations;
  ConversationsDaoManager get managers => ConversationsDaoManager(this);
}

class ConversationsDaoManager {
  final _$ConversationsDaoMixin _db;
  ConversationsDaoManager(this._db);
  $$ProviderConfigurationsTableTableManager get providerConfigurations =>
      $$ProviderConfigurationsTableTableManager(_db.attachedDatabase, _db.providerConfigurations);
  $$AgentConversationsTableTableManager get agentConversations =>
      $$AgentConversationsTableTableManager(_db.attachedDatabase, _db.agentConversations);
  $$AgentMessagesTableTableManager get agentMessages => $$AgentMessagesTableTableManager(_db.attachedDatabase, _db.agentMessages);
  $$IndexedFoldersTableTableManager get indexedFolders => $$IndexedFoldersTableTableManager(_db.attachedDatabase, _db.indexedFolders);
  $$IndexedDocumentsTableTableManager get indexedDocuments =>
      $$IndexedDocumentsTableTableManager(_db.attachedDatabase, _db.indexedDocuments);
  $$DocumentChunksTableTableManager get documentChunks => $$DocumentChunksTableTableManager(_db.attachedDatabase, _db.documentChunks);
  $$AgentCitationsTableTableManager get agentCitations => $$AgentCitationsTableTableManager(_db.attachedDatabase, _db.agentCitations);
}
