import 'dart:typed_data';

/// Cooperative cancellation handle passed into embedding and reranking calls.
class EmbeddingCancellationToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
  }
}

/// Pure-Dart contract for local offline embedding inference.
///
/// Strictly decoupled from conversational LLMs and chat providers so semantic
/// document search works completely offline with zero AI agent configured.
abstract interface class IEmbeddingProvider {
  /// Stable identifier of the backing [ModelAsset] (persisted in `DocumentEmbedding.embeddingModelId`).
  String get modelId;

  /// Fixed output vector dimensionality produced by this model (e.g. `384`, `768`).
  int get dimensions;

  /// Maximum sequence length accepted by the tokenizer/model.
  int get maxSequenceLength;

  /// Whether the backing model session is loaded and ready for inference.
  bool get isReady;

  /// Computes L2-normalized dense embeddings for a batch of document passages.
  Future<List<Float32List>> embedPassages(List<String> passages, {EmbeddingCancellationToken? cancelToken});

  /// Computes an L2-normalized dense embedding for a single user search query.
  Future<Float32List> embedQuery(String query, {EmbeddingCancellationToken? cancelToken});

  /// Releases native session resources cleanly.
  Future<void> dispose();
}
