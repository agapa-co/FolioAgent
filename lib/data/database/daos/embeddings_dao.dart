import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';
import 'package:folio_agent/domain/search/entities/document_embedding.dart';

part 'embeddings_dao.g.dart';

@DriftAccessor(tables: [DocumentEmbeddings, DocumentChunks, IndexedDocuments, IndexedFolders])
class EmbeddingsDao extends DatabaseAccessor<FolioDatabase> with _$EmbeddingsDaoMixin {
  EmbeddingsDao(super.db);

  /// Upserts a batch of embedding rows atomically using the unique `(chunk_id, embedding_model_id)` constraint.
  Future<void> upsertEmbeddings(List<DocumentEmbeddingsCompanion> entries) {
    if (entries.isEmpty) return Future.value();
    return transaction(() async {
      for (final entry in entries) {
        await into(documentEmbeddings).insert(
          entry,
          onConflict: DoUpdate(
            (old) => DocumentEmbeddingsCompanion(
              vectorData: entry.vectorData,
              vectorDimensions: entry.vectorDimensions,
              quantization: entry.quantization,
              vectorScale: entry.vectorScale,
              createdAt: entry.createdAt,
            ),
            target: [documentEmbeddings.chunkId, documentEmbeddings.embeddingModelId],
          ),
        );
      }
    });
  }

  Future<int> deleteEmbeddingsForModel(String embeddingModelId) {
    return (delete(documentEmbeddings)..where((t) => t.embeddingModelId.equals(embeddingModelId))).go();
  }

  Future<void> deleteEmbeddingsForDocument(String documentId) async {
    await customStatement('DELETE FROM document_embeddings WHERE chunk_id IN (SELECT id FROM document_chunks WHERE document_id = ?)', [
      documentId,
    ]);
  }

  /// Returns chunks in enabled folders that lack an embedding row for [embeddingModelId].
  ///
  /// Enables chunk-only re-embedding migration without re-parsing source documents.
  Future<List<DocumentChunkRow>> getChunksMissingEmbeddings(String embeddingModelId, {int limit = 64}) async {
    final rows = await customSelect(
      'SELECT c.id, c.document_id, c.chunk_index, c.extracted_text, c.page_number, c.heading, '
      'c.start_offset, c.end_offset, c.location_metadata '
      'FROM document_chunks c '
      'INNER JOIN indexed_documents d ON d.id = c.document_id '
      'INNER JOIN indexed_folders f ON f.id = d.folder_id '
      'LEFT JOIN document_embeddings e ON e.chunk_id = c.id AND e.embedding_model_id = ? '
      'WHERE f.enabled = 1 AND e.id IS NULL '
      'ORDER BY d.id ASC, c.chunk_index ASC '
      'LIMIT ?',
      variables: [Variable.withString(embeddingModelId), Variable.withInt(limit)],
      readsFrom: {documentChunks, indexedDocuments, indexedFolders, documentEmbeddings},
    ).get();

    return [for (final row in rows) _mapChunkRow(row)];
  }

  /// Returns chunks for a specific [documentId] missing an embedding row for [embeddingModelId].
  Future<List<DocumentChunkRow>> getDocumentChunksMissingEmbeddings(String documentId, String embeddingModelId) async {
    final rows = await customSelect(
      'SELECT c.id, c.document_id, c.chunk_index, c.extracted_text, c.page_number, c.heading, '
      'c.start_offset, c.end_offset, c.location_metadata '
      'FROM document_chunks c '
      'LEFT JOIN document_embeddings e ON e.chunk_id = c.id AND e.embedding_model_id = ? '
      'WHERE c.document_id = ? AND e.id IS NULL '
      'ORDER BY c.chunk_index ASC',
      variables: [Variable.withString(embeddingModelId), Variable.withString(documentId)],
      readsFrom: {documentChunks, documentEmbeddings},
    ).get();

    return [for (final row in rows) _mapChunkRow(row)];
  }

  /// Loads all active-folder vectors for [embeddingModelId] along with filter metadata.
  Future<List<IndexedVectorEntry>> loadVectorsForModel(String embeddingModelId) async {
    final rows = await customSelect(
      'SELECT e.chunk_id, c.document_id, d.folder_id, d.file_name, d.last_modified, '
      'e.vector_data, e.vector_dimensions, e.quantization, e.vector_scale '
      'FROM document_embeddings e '
      'INNER JOIN document_chunks c ON c.id = e.chunk_id '
      'INNER JOIN indexed_documents d ON d.id = c.document_id '
      'INNER JOIN indexed_folders f ON f.id = d.folder_id '
      'WHERE e.embedding_model_id = ? AND f.enabled = 1',
      variables: [Variable.withString(embeddingModelId)],
      readsFrom: {documentEmbeddings, documentChunks, indexedDocuments, indexedFolders},
    ).get();

    final tagLookup = await db.knowledgeDao.getAllDocumentTagLookup();
    final colLookup = await db.knowledgeDao.getAllDocumentCollectionLookup();
    final annotatedDocs = await db.knowledgeDao.getAnnotatedDocumentIds();

    return [for (final row in rows) _mapVectorEntry(row, tagLookup: tagLookup, colLookup: colLookup, annotatedDocs: annotatedDocs)];
  }

  /// Loads compact vector entries for specific [chunkIds] for incremental vector index updates.
  Future<List<IndexedVectorEntry>> loadVectorsForChunkIds(String embeddingModelId, List<String> chunkIds) async {
    if (chunkIds.isEmpty) return const [];
    final placeholders = List.filled(chunkIds.length, '?').join(', ');
    final variables = <Variable<Object>>[Variable.withString(embeddingModelId), for (final id in chunkIds) Variable.withString(id)];

    final rows = await customSelect(
      'SELECT e.chunk_id, c.document_id, d.folder_id, d.file_name, d.last_modified, '
      'e.vector_data, e.vector_dimensions, e.quantization, e.vector_scale '
      'FROM document_embeddings e '
      'INNER JOIN document_chunks c ON c.id = e.chunk_id '
      'INNER JOIN indexed_documents d ON d.id = c.document_id '
      'INNER JOIN indexed_folders f ON f.id = d.folder_id '
      'WHERE e.embedding_model_id = ? AND f.enabled = 1 AND e.chunk_id IN ($placeholders)',
      variables: variables,
      readsFrom: {documentEmbeddings, documentChunks, indexedDocuments, indexedFolders},
    ).get();

    final tagLookup = await db.knowledgeDao.getAllDocumentTagLookup();
    final colLookup = await db.knowledgeDao.getAllDocumentCollectionLookup();
    final annotatedDocs = await db.knowledgeDao.getAnnotatedDocumentIds();

    return [for (final row in rows) _mapVectorEntry(row, tagLookup: tagLookup, colLookup: colLookup, annotatedDocs: annotatedDocs)];
  }

  /// Loads full persisted embedding records for the specified [chunkIds] across all embedding models.
  Future<List<DocumentEmbeddingRow>> getEmbeddingsForChunkIds(List<String> chunkIds) async {
    if (chunkIds.isEmpty) return const [];
    final results = <DocumentEmbeddingRow>[];
    const batchSize = 500;
    for (var i = 0; i < chunkIds.length; i += batchSize) {
      final slice = chunkIds.sublist(i, (i + batchSize).clamp(0, chunkIds.length));
      final rows = await (select(documentEmbeddings)..where((t) => t.chunkId.isIn(slice))).get();
      results.addAll(rows);
    }
    return results;
  }

  Future<EmbeddingCoverageStats> getCoverageStats(String embeddingModelId) async {
    final row = await customSelect(
      'SELECT '
      'COUNT(c.id) AS total_chunks, '
      'COUNT(e.id) AS embedded_chunks '
      'FROM document_chunks c '
      'INNER JOIN indexed_documents d ON d.id = c.document_id '
      'INNER JOIN indexed_folders f ON f.id = d.folder_id '
      'LEFT JOIN document_embeddings e ON e.chunk_id = c.id AND e.embedding_model_id = ? '
      'WHERE f.enabled = 1',
      variables: [Variable.withString(embeddingModelId)],
      readsFrom: {documentChunks, indexedDocuments, indexedFolders, documentEmbeddings},
    ).getSingle();

    return EmbeddingCoverageStats(
      modelId: embeddingModelId,
      totalChunks: row.read<int>('total_chunks'),
      embeddedChunks: row.read<int>('embedded_chunks'),
    );
  }

  Stream<EmbeddingCoverageStats> watchCoverageStats(String? embeddingModelId) {
    if (embeddingModelId == null || embeddingModelId.isEmpty) {
      return customSelect(
        'SELECT COUNT(c.id) AS total_chunks '
        'FROM document_chunks c '
        'INNER JOIN indexed_documents d ON d.id = c.document_id '
        'INNER JOIN indexed_folders f ON f.id = d.folder_id '
        'WHERE f.enabled = 1',
        readsFrom: {documentChunks, indexedDocuments, indexedFolders},
      ).watchSingle().map((row) => EmbeddingCoverageStats(modelId: null, totalChunks: row.read<int>('total_chunks'), embeddedChunks: 0));
    }

    return customSelect(
      'SELECT '
      'COUNT(c.id) AS total_chunks, '
      'COUNT(e.id) AS embedded_chunks '
      'FROM document_chunks c '
      'INNER JOIN indexed_documents d ON d.id = c.document_id '
      'INNER JOIN indexed_folders f ON f.id = d.folder_id '
      'LEFT JOIN document_embeddings e ON e.chunk_id = c.id AND e.embedding_model_id = ? '
      'WHERE f.enabled = 1',
      variables: [Variable.withString(embeddingModelId)],
      readsFrom: {documentChunks, indexedDocuments, indexedFolders, documentEmbeddings},
    ).watchSingle().map(
      (row) => EmbeddingCoverageStats(
        modelId: embeddingModelId,
        totalChunks: row.read<int>('total_chunks'),
        embeddedChunks: row.read<int>('embedded_chunks'),
      ),
    );
  }

  DocumentChunkRow _mapChunkRow(QueryRow row) {
    return DocumentChunkRow(
      id: row.read<String>('id'),
      documentId: row.read<String>('document_id'),
      chunkIndex: row.read<int>('chunk_index'),
      extractedText: row.read<String>('extracted_text'),
      pageNumber: row.readNullable<int>('page_number'),
      heading: row.readNullable<String>('heading'),
      startOffset: row.readNullable<int>('start_offset'),
      endOffset: row.readNullable<int>('end_offset'),
      locationMetadata: row.readNullable<String>('location_metadata'),
    );
  }

  IndexedVectorEntry _mapVectorEntry(
    QueryRow row, {
    Map<String, Set<String>> tagLookup = const {},
    Map<String, Set<String>> colLookup = const {},
    Set<String> annotatedDocs = const {},
  }) {
    final documentId = row.read<String>('document_id');
    final fileName = row.read<String>('file_name');
    final dot = fileName.lastIndexOf('.');
    final ext = (dot > 0 && dot < fileName.length - 1) ? fileName.substring(dot + 1).toLowerCase() : '';
    final rawMod = row.data['last_modified'];
    final modifiedEpochSec = switch (rawMod) {
      int v => v,
      String s => (DateTime.tryParse(s)?.toUtc().millisecondsSinceEpoch ?? 0) ~/ 1000,
      DateTime dt => dt.toUtc().millisecondsSinceEpoch ~/ 1000,
      _ => 0,
    };
    return IndexedVectorEntry(
      chunkId: row.read<String>('chunk_id'),
      documentId: documentId,
      folderId: row.read<String>('folder_id'),
      fileExtension: ext,
      vectorData: row.read<Uint8List>('vector_data'),
      vectorDimensions: row.read<int>('vector_dimensions'),
      quantization: VectorQuantization.fromStorageKey(row.read<String>('quantization')),
      vectorScale: row.read<double>('vector_scale'),
      modifiedEpochSec: modifiedEpochSec,
      tagIds: tagLookup[documentId]?.toList(growable: false) ?? const [],
      collectionIds: colLookup[documentId]?.toList(growable: false) ?? const [],
      hasAnnotation: annotatedDocs.contains(documentId),
    );
  }
}
