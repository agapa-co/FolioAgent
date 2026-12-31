import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:uuid/uuid.dart';

class DriftSavedSearchRepository implements ISavedSearchRepository {
  static const Uuid _uuid = Uuid();

  final FolioDatabase _db;

  const DriftSavedSearchRepository(this._db);

  @override
  Stream<List<SavedSearch>> watchSavedSearches() {
    return _db.savedSearchesDao.watchAll().map((rows) => [for (final row in rows) _toDomain(row)]);
  }

  @override
  Future<List<SavedSearch>> getSavedSearches() async {
    final rows = await _db.savedSearchesDao.getAll();
    return [for (final row in rows) _toDomain(row)];
  }

  @override
  Future<SavedSearch> saveSearch({
    String? id,
    required String name,
    required String rawQuery,
    required SearchFilter filter,
    required SearchMode mode,
  }) async {
    final now = DateTime.now().toUtc();
    final existing = id != null ? await _db.savedSearchesDao.getById(id) : null;
    final resolvedId = existing?.id ?? id ?? _uuid.v4();
    final createdAt = existing?.createdAt.toUtc() ?? now;
    final trimmedName = name.trim().isEmpty ? (rawQuery.trim().isEmpty ? 'Filtered Search' : rawQuery.trim()) : name.trim();

    await _db.savedSearchesDao.upsert(
      SavedSearchesCompanion(
        id: Value(resolvedId),
        name: Value(trimmedName),
        rawQuery: Value(rawQuery.trim()),
        filterJson: Value(jsonEncode(filter.toJson())),
        searchMode: Value(mode.storageKey),
        createdAt: Value(createdAt),
        updatedAt: Value(now),
      ),
    );

    return SavedSearch(
      id: resolvedId,
      name: trimmedName,
      rawQuery: rawQuery.trim(),
      filter: filter,
      mode: mode,
      createdAt: createdAt,
      updatedAt: now,
    );
  }

  @override
  Future<void> deleteSavedSearch(String id) => _db.savedSearchesDao.deleteById(id);

  static SavedSearch _toDomain(SavedSearchRow row) {
    SearchFilter filter = const SearchFilter();
    try {
      final decoded = jsonDecode(row.filterJson);
      if (decoded is Map<String, dynamic>) {
        filter = SearchFilter.fromJson(decoded);
      }
    } catch (_) {
      filter = const SearchFilter();
    }
    return SavedSearch(
      id: row.id,
      name: row.name,
      rawQuery: row.rawQuery,
      filter: filter,
      mode: SearchMode.fromStorageKey(row.searchMode),
      createdAt: row.createdAt.toUtc(),
      updatedAt: row.updatedAt.toUtc(),
    );
  }
}
