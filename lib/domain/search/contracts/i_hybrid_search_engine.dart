import 'package:folio_agent/domain/ai/contracts/i_embedding_provider.dart';
import 'package:folio_agent/domain/search/entities/search_hit.dart';
import 'package:folio_agent/domain/search/entities/search_mode.dart';
import 'package:folio_agent/domain/search/entities/search_query.dart';

/// Unified offline Keyword + Semantic + Hybrid search engine contract.
///
/// Works completely offline with zero conversational LLM installed.
abstract interface class IHybridSearchEngine {
  Future<SearchResultSet> search(SearchQuery query, {SearchRankingConfig? rankingConfig, EmbeddingCancellationToken? cancelToken});
}
