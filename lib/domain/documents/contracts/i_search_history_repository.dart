import 'package:folio_agent/domain/documents/entities/search_history_entry.dart';

/// Persistence contract for recent local search queries.
abstract interface class ISearchHistoryRepository {
  Stream<List<SearchHistoryEntry>> watchRecentQueries({int limit = 20});

  Future<void> recordQuery(String query);

  Future<void> deleteEntry(String id);

  Future<void> clearAll();
}
