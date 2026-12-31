import 'dart:typed_data';

import 'package:folio_agent/domain/search/entities/document_embedding.dart';

/// Vector similarity retrieval contract.
///
/// Supports pre-filtered cosine similarity lookup over compact quantized or
/// float32 chunk embeddings for a specific [embeddingModelId].
abstract interface class IVectorIndex {
  /// Ensures the vector index for [embeddingModelId] is warmed from persistent storage.
  Future<void> warmModel(String embeddingModelId);

  /// Incrementally inserts or replaces vectors for chunks belonging to [embeddingModelId].
  Future<void> upsertEntries(String embeddingModelId, List<IndexedVectorEntry> entries);

  /// Removes deleted or modified chunk vectors from the index cache.
  Future<void> removeChunks(List<String> chunkIds, {String? embeddingModelId});

  /// Evicts cached vectors for [embeddingModelId] (e.g. when deleting or switching models).
  Future<void> invalidateModel(String embeddingModelId);

  /// Evicts all cached vectors to reclaim RAM cleanly.
  Future<void> clear();

  /// Returns up to [topK] highest cosine-similarity chunk candidates matching optional filters.
  Future<List<VectorSearchCandidate>> search({
    required Float32List queryVector,
    required String embeddingModelId,
    Set<String> folderIds = const {},
    Set<String> fileTypes = const {},
    int? modifiedAfterEpochSec,
    int? modifiedBeforeEpochSec,
    Set<String> tagIds = const {},
    Set<String> collectionIds = const {},
    bool requireAnnotation = false,
    int topK = 100,
    double minSimilarity = 0.0,
  });
}
