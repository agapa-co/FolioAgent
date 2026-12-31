import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_conversation_repository.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/data/repositories/drift_knowledge_repository.dart';
import 'package:folio_agent/data/repositories/drift_memory_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/data/repositories/drift_reading_state_repository.dart';
import 'package:folio_agent/data/repositories/drift_revisions_sync_repository.dart';
import 'package:folio_agent/data/repositories/drift_saved_search_repository.dart';
import 'package:folio_agent/data/repositories/drift_search_history_repository.dart';
import 'package:folio_agent/data/repositories/drift_workflows_study_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/models/i_model_repository.dart';
import 'package:folio_agent/domain/search/contracts/i_embedding_repository.dart';
import 'package:folio_agent/domain/search/entities/saved_search.dart';
import 'package:folio_agent/domain/sync/sync.dart';

/// Singleton [FolioDatabase] instance disposed with the Riverpod container.
final folioDatabaseProvider = Provider<FolioDatabase>((ref) {
  final db = FolioDatabase();
  ref.onDispose(db.close);
  return db;
});

final folderRepositoryProvider = Provider<IFolderRepository>((ref) {
  return DriftFolderRepository(ref.watch(folioDatabaseProvider));
});

final documentRepositoryProvider = Provider<IDocumentRepository>((ref) {
  return DriftDocumentRepository(ref.watch(folioDatabaseProvider));
});

final indexingJobRepositoryProvider = Provider<IIndexingJobRepository>((ref) {
  return DriftIndexingJobRepository(ref.watch(folioDatabaseProvider));
});

final searchHistoryRepositoryProvider = Provider<ISearchHistoryRepository>((ref) {
  return DriftSearchHistoryRepository(ref.watch(folioDatabaseProvider));
});

final savedSearchRepositoryProvider = Provider<ISavedSearchRepository>((ref) {
  return DriftSavedSearchRepository(ref.watch(folioDatabaseProvider));
});

final readingStateRepositoryProvider = Provider<IReadingStateRepository>((ref) {
  return DriftReadingStateRepository(ref.watch(folioDatabaseProvider));
});

final modelRepositoryProvider = Provider<IModelRepository>((ref) {
  return DriftModelRepository(ref.watch(folioDatabaseProvider));
});

final embeddingRepositoryProvider = Provider<IEmbeddingRepository>((ref) {
  return DriftEmbeddingRepository(ref.watch(folioDatabaseProvider));
});

final providerRepositoryProvider = Provider<IProviderRepository>((ref) {
  return DriftProviderRepository(ref.watch(folioDatabaseProvider));
});

final conversationRepositoryProvider = Provider<IConversationRepository>((ref) {
  return DriftConversationRepository(ref.watch(folioDatabaseProvider));
});

final memoryRepositoryProvider = Provider<IMemoryRepository>((ref) {
  return DriftMemoryRepository(ref.watch(folioDatabaseProvider));
});

final knowledgeRepositoryProvider = Provider<IKnowledgeRepository>((ref) {
  return DriftKnowledgeRepository(ref.watch(folioDatabaseProvider));
});

final customWorkflowRepositoryProvider = Provider<ICustomWorkflowRepository>((ref) {
  return DriftCustomWorkflowRepository(ref.watch(folioDatabaseProvider));
});

final studyFlashcardRepositoryProvider = Provider<IStudyFlashcardRepository>((ref) {
  return DriftStudyFlashcardRepository(ref.watch(folioDatabaseProvider));
});

final ephemeralAttachmentRepositoryProvider = Provider<IEphemeralAttachmentRepository>((ref) {
  return DriftEphemeralAttachmentRepository(ref.watch(folioDatabaseProvider));
});

final revisionSnapshotRepositoryProvider = Provider<IRevisionSnapshotRepository>((ref) {
  return DriftRevisionSnapshotRepository(ref.watch(folioDatabaseProvider));
});

final syncRepositoryProvider = Provider<ISyncRepository>((ref) {
  return DriftSyncRepository(ref.watch(folioDatabaseProvider));
});
