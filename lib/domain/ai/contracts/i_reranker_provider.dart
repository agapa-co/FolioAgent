import 'package:folio_agent/domain/ai/contracts/i_embedding_provider.dart';

/// Pure-Dart contract for an optional local cross-encoder reranker (`ModelRole.reranker`).
///
/// Evaluates `(query, passage)` pairs offline to refine the relative ordering of
/// top hybrid search candidates in the `High quality` search profile.
abstract interface class IRerankerProvider {
  /// Stable identifier of the backing reranker [ModelAsset].
  String get modelId;

  /// Whether the reranker runtime session is loaded and ready.
  bool get isReady;

  /// Returns one relevance logit/score per passage in the same order as [passages].
  ///
  /// Higher scores indicate stronger relevance; scores are strictly for relative
  /// ranking and must never be rendered as confidence percentages.
  Future<List<double>> scorePairs(String query, List<String> passages, {EmbeddingCancellationToken? cancelToken});

  /// Releases native session resources cleanly.
  Future<void> dispose();
}
