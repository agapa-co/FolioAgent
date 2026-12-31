import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';

part 'saved_searches_dao.g.dart';

@DriftAccessor(tables: [SavedSearches])
class SavedSearchesDao extends DatabaseAccessor<FolioDatabase> with _$SavedSearchesDaoMixin {
  SavedSearchesDao(super.db);

  Stream<List<SavedSearchRow>> watchAll() {
    return (select(savedSearches)..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])).watch();
  }

  Future<List<SavedSearchRow>> getAll() {
    return (select(savedSearches)..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])).get();
  }

  Future<SavedSearchRow?> getById(String id) {
    return (select(savedSearches)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<void> upsert(SavedSearchesCompanion entry) {
    return into(savedSearches).insertOnConflictUpdate(entry);
  }

  Future<void> deleteById(String id) {
    return (delete(savedSearches)..where((t) => t.id.equals(id))).go();
  }
}
