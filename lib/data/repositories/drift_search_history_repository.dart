import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:uuid/uuid.dart';

class DriftSearchHistoryRepository implements ISearchHistoryRepository {
  final FolioDatabase _db;
  final Uuid _uuid;

  DriftSearchHistoryRepository(this._db, {Uuid uuid = const Uuid()}) : _uuid = uuid;

  @override
  Stream<List<SearchHistoryEntry>> watchRecentQueries({int limit = 20}) {
    return _db.searchHistoryDao
        .watchRecentQueries(limit: limit)
        .map((rows) => [for (final row in rows) SearchHistoryEntry(id: row.id, query: row.query, createdAt: row.createdAt)]);
  }

  @override
  Future<void> recordQuery(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    await _db.transaction(() async {
      await _db.searchHistoryDao.deleteByQuery(trimmed);
      await _db.searchHistoryDao.insertEntry(
        SearchHistoryEntriesCompanion.insert(id: _uuid.v4(), query: trimmed, createdAt: DateTime.now().toUtc()),
      );
    });
  }

  @override
  Future<void> deleteEntry(String id) async {
    await _db.searchHistoryDao.deleteEntry(id);
  }

  @override
  Future<void> clearAll() async {
    await _db.searchHistoryDao.clearAll();
  }
}
