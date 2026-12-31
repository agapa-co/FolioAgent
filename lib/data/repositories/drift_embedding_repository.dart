import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/daos/embeddings_dao.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/documents/entities/document_chunk.dart';
import 'package:folio_agent/domain/search/entities/document_embedding.dart';
import 'package:folio_agent/domain/search/contracts/i_embedding_repository.dart';

class DriftEmbeddingRepository implements IEmbeddingRepository {
  final FolioDatabase _db;

  DriftEmbeddingRepository(this._db);

  EmbeddingsDao get _dao => _db.embeddingsDao;

  @override
  Future<void> upsertEmbeddings(List<DocumentEmbeddingRecord> records) {
    final companions = [
      for (final record in records)
        DocumentEmbeddingsCompanion.insert(
          id: record.id,
          chunkId: record.chunkId,
          embeddingModelId: record.embeddingModelId,
          vectorData: record.vectorData,
          vectorDimensions: record.vectorDimensions,
          quantization: Value(record.quantization.storageKey),
          vectorScale: Value(record.vectorScale),
          createdAt: record.createdAt.toUtc(),
        ),
    ];
    return _dao.upsertEmbeddings(companions);
  }

  @override
  Future<void> deleteEmbeddingsForModel(String embeddingModelId) async {
    await _dao.deleteEmbeddingsForModel(embeddingModelId);
  }

  @override
  Future<void> deleteEmbeddingsForDocument(String documentId) {
    return _dao.deleteEmbeddingsForDocument(documentId);
  }

  @override
  Future<List<DocumentChunk>> getChunksMissingEmbeddings(String embeddingModelId, {int limit = 64}) async {
    final rows = await _dao.getChunksMissingEmbeddings(embeddingModelId, limit: limit);
    return [for (final row in rows) _mapChunk(row)];
  }

  @override
  Future<List<DocumentChunk>> getDocumentChunksMissingEmbeddings(String documentId, String embeddingModelId) async {
    final rows = await _dao.getDocumentChunksMissingEmbeddings(documentId, embeddingModelId);
    return [for (final row in rows) _mapChunk(row)];
  }

  @override
  Future<List<IndexedVectorEntry>> loadVectorsForModel(String embeddingModelId) {
    return _dao.loadVectorsForModel(embeddingModelId);
  }

  @override
  Future<List<IndexedVectorEntry>> loadVectorsForChunkIds(String embeddingModelId, List<String> chunkIds) {
    return _dao.loadVectorsForChunkIds(embeddingModelId, chunkIds);
  }

  @override
  Future<List<DocumentEmbeddingRecord>> getEmbeddingsForChunkIds(List<String> chunkIds) async {
    final rows = await _dao.getEmbeddingsForChunkIds(chunkIds);
    return [
      for (final row in rows)
        DocumentEmbeddingRecord(
          id: row.id,
          chunkId: row.chunkId,
          embeddingModelId: row.embeddingModelId,
          vectorData: row.vectorData,
          vectorDimensions: row.vectorDimensions,
          quantization: VectorQuantization.fromStorageKey(row.quantization),
          vectorScale: row.vectorScale,
          createdAt: row.createdAt,
        ),
    ];
  }

  @override
  Future<EmbeddingCoverageStats> getCoverageStats(String embeddingModelId) {
    return _dao.getCoverageStats(embeddingModelId);
  }

  @override
  Stream<EmbeddingCoverageStats> watchCoverageStats(String? embeddingModelId) {
    return _dao.watchCoverageStats(embeddingModelId);
  }

  DocumentChunk _mapChunk(DocumentChunkRow row) {
    return DocumentChunk(
      id: row.id,
      documentId: row.documentId,
      chunkIndex: row.chunkIndex,
      extractedText: row.extractedText,
      pageNumber: row.pageNumber,
      heading: row.heading,
      startOffset: row.startOffset,
      endOffset: row.endOffset,
      locationMetadata: row.locationMetadata,
    );
  }
}
