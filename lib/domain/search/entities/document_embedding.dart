import 'dart:typed_data';

/// Storage quantization format used in `DocumentEmbedding.vectorData`.
enum VectorQuantization {
  float32,
  int8;

  String get storageKey => name;

  static VectorQuantization fromStorageKey(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return VectorQuantization.int8;
  }
}

/// Persisted embedding vector attached to a [DocumentChunk] for a specific [ModelAsset].
///
/// Decoupled from raw source files so changing an embedding model re-embeds
/// existing persisted chunks without re-parsing or re-OCR'ing documents.
class DocumentEmbeddingRecord {
  final String id;
  final String chunkId;
  final String embeddingModelId;
  final Uint8List vectorData;
  final int vectorDimensions;
  final VectorQuantization quantization;

  /// Symmetric dequantization multiplier for `int8` vectors (`floatVal ≈ int8Val * vectorScale`).
  /// Always `1.0` for `float32` vectors.
  final double vectorScale;
  final DateTime createdAt;

  const DocumentEmbeddingRecord({
    required this.id,
    required this.chunkId,
    required this.embeddingModelId,
    required this.vectorData,
    required this.vectorDimensions,
    this.quantization = VectorQuantization.int8,
    this.vectorScale = 1.0,
    required this.createdAt,
  });
}

/// Lightweight metadata + packed vector row loaded into [IVectorIndex].
class IndexedVectorEntry {
  final String chunkId;
  final String documentId;
  final String folderId;
  final String fileExtension;
  final Uint8List vectorData;
  final int vectorDimensions;
  final VectorQuantization quantization;
  final double vectorScale;
  final int modifiedEpochSec;
  final List<String> tagIds;
  final List<String> collectionIds;
  final bool hasAnnotation;

  const IndexedVectorEntry({
    required this.chunkId,
    required this.documentId,
    required this.folderId,
    required this.fileExtension,
    required this.vectorData,
    required this.vectorDimensions,
    required this.quantization,
    required this.vectorScale,
    this.modifiedEpochSec = 0,
    this.tagIds = const [],
    this.collectionIds = const [],
    this.hasAnnotation = false,
  });
}

/// Ranked candidate returned from [IVectorIndex.search].
class VectorSearchCandidate {
  final String chunkId;
  final String documentId;

  /// Cosine similarity in `[-1.0, 1.0]` used strictly for internal ordering.
  final double similarity;

  const VectorSearchCandidate({required this.chunkId, required this.documentId, required this.similarity});
}

/// Embedding coverage summary for a specific active embedding model.
class EmbeddingCoverageStats {
  final String? modelId;
  final int totalChunks;
  final int embeddedChunks;

  const EmbeddingCoverageStats({this.modelId, this.totalChunks = 0, this.embeddedChunks = 0});

  int get pendingChunks => (totalChunks - embeddedChunks).clamp(0, totalChunks);

  double get fraction => totalChunks <= 0 ? 1.0 : (embeddedChunks / totalChunks).clamp(0.0, 1.0);

  bool get isComplete => totalChunks > 0 && embeddedChunks >= totalChunks;
}
