import 'package:folio_agent/domain/search/entities/search_hit.dart';
import 'package:folio_agent/domain/search/entities/search_query.dart';

/// Offline SQLite FTS5 keyword search engine contract.
abstract interface class IKeywordSearchEngine {
  Future<SearchResultSet> search(SearchQuery query);
}
