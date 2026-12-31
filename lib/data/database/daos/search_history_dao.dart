import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';

part 'search_history_dao.g.dart';

@DriftAccessor(tables: [SearchHistoryEntries])
class SearchHistoryDao extends DatabaseAccessor<FolioDatabase> with _$SearchHistoryDaoMixin {
  SearchHistoryDao(super.db);

  Stream<List<SearchHistoryRow>> watchRecentQueries({int limit = 20}) {
    return (select(searchHistoryEntries)
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt), (t) => OrderingTerm.desc(t.rowId)])
          ..limit(limit))
        .watch();
  }

  Future<void> insertEntry(SearchHistoryEntriesCompanion entry) {
    return into(searchHistoryEntries).insert(entry);
  }

  Future<int> deleteByQuery(String query) {
    return (delete(searchHistoryEntries)..where((t) => t.query.equals(query))).go();
  }

  Future<int> deleteEntry(String id) {
    return (delete(searchHistoryEntries)..where((t) => t.id.equals(id))).go();
  }

  Future<int> clearAll() => delete(searchHistoryEntries).go();
}
