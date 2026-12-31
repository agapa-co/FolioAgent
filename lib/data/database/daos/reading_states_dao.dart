import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';

part 'reading_states_dao.g.dart';

@DriftAccessor(tables: [DocumentReadingStates])
class ReadingStatesDao extends DatabaseAccessor<FolioDatabase> with _$ReadingStatesDaoMixin {
  ReadingStatesDao(super.db);

  Future<DocumentReadingStateRow?> getReadingState(String documentId) {
    return (select(documentReadingStates)..where((t) => t.documentId.equals(documentId))).getSingleOrNull();
  }

  Stream<DocumentReadingStateRow?> watchReadingState(String documentId) {
    return (select(documentReadingStates)..where((t) => t.documentId.equals(documentId))).watchSingleOrNull();
  }

  Future<void> upsertReadingState(DocumentReadingStatesCompanion entry) {
    return into(documentReadingStates).insertOnConflictUpdate(entry);
  }

  Future<int> deleteReadingState(String documentId) {
    return (delete(documentReadingStates)..where((t) => t.documentId.equals(documentId))).go();
  }
}
