// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'workflows_study_dao.dart';

// ignore_for_file: type=lint
mixin _$WorkflowsStudyDaoMixin on DatabaseAccessor<FolioDatabase> {
  $ProviderConfigurationsTable get providerConfigurations => attachedDatabase.providerConfigurations;
  $AgentConversationsTable get agentConversations => attachedDatabase.agentConversations;
  $EphemeralAttachmentsTable get ephemeralAttachments => attachedDatabase.ephemeralAttachments;
  $CustomWorkflowsTable get customWorkflows => attachedDatabase.customWorkflows;
  $IndexedFoldersTable get indexedFolders => attachedDatabase.indexedFolders;
  $IndexedDocumentsTable get indexedDocuments => attachedDatabase.indexedDocuments;
  $DocumentChunksTable get documentChunks => attachedDatabase.documentChunks;
  $StudyFlashcardsTable get studyFlashcards => attachedDatabase.studyFlashcards;
  WorkflowsStudyDaoManager get managers => WorkflowsStudyDaoManager(this);
}

class WorkflowsStudyDaoManager {
  final _$WorkflowsStudyDaoMixin _db;
  WorkflowsStudyDaoManager(this._db);
  $$ProviderConfigurationsTableTableManager get providerConfigurations =>
      $$ProviderConfigurationsTableTableManager(_db.attachedDatabase, _db.providerConfigurations);
  $$AgentConversationsTableTableManager get agentConversations =>
      $$AgentConversationsTableTableManager(_db.attachedDatabase, _db.agentConversations);
  $$EphemeralAttachmentsTableTableManager get ephemeralAttachments =>
      $$EphemeralAttachmentsTableTableManager(_db.attachedDatabase, _db.ephemeralAttachments);
  $$CustomWorkflowsTableTableManager get customWorkflows => $$CustomWorkflowsTableTableManager(_db.attachedDatabase, _db.customWorkflows);
  $$IndexedFoldersTableTableManager get indexedFolders => $$IndexedFoldersTableTableManager(_db.attachedDatabase, _db.indexedFolders);
  $$IndexedDocumentsTableTableManager get indexedDocuments =>
      $$IndexedDocumentsTableTableManager(_db.attachedDatabase, _db.indexedDocuments);
  $$DocumentChunksTableTableManager get documentChunks => $$DocumentChunksTableTableManager(_db.attachedDatabase, _db.documentChunks);
  $$StudyFlashcardsTableTableManager get studyFlashcards => $$StudyFlashcardsTableTableManager(_db.attachedDatabase, _db.studyFlashcards);
}
