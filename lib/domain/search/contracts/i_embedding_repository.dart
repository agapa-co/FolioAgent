import 'package:folio_agent/domain/documents/entities/document_chunk.dart';
import 'package:folio_agent/domain/search/entities/document_embedding.dart';

/// Persistence contract for `DocumentEmbedding` vectors and chunk-only re-embedding queries.
abstract interface class IEmbeddingRepository {
  Future<void> upsertEmbeddings(List<DocumentEmbeddingRecord> records);

  Future<void> deleteEmbeddingsForModel(String embeddingModelId);

  Future<void> deleteEmbeddingsForDocument(String documentId);

  /// Returns persisted chunks (from enabled folders) that do not yet have an
  /// embedding row for [embeddingModelId]. Powers chunk-only re-embedding without re-parsing!
  Future<List<DocumentChunk>> getChunksMissingEmbeddings(String embeddingModelId, {int limit = 64});

  /// Returns all persisted chunks for a single document that need embedding for [embeddingModelId].
  Future<List<DocumentChunk>> getDocumentChunksMissingEmbeddings(String documentId, String embeddingModelId);

  /// Loads compact vector + filter metadata rows for warming [IVectorIndex].
  Future<List<IndexedVectorEntry>> loadVectorsForModel(String embeddingModelId);

  /// Loads indexed vector entries for specific [chunkIds] and [embeddingModelId].
  Future<List<IndexedVectorEntry>> loadVectorsForChunkIds(String embeddingModelId, List<String> chunkIds);

  /// Loads all persisted embedding records attached to [chunkIds] across any embedding model.
  Future<List<DocumentEmbeddingRecord>> getEmbeddingsForChunkIds(List<String> chunkIds);

  Future<EmbeddingCoverageStats> getCoverageStats(String embeddingModelId);

  Stream<EmbeddingCoverageStats> watchCoverageStats(String? embeddingModelId);
}
