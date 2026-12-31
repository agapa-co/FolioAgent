import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/daos/reading_states_dao.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/documents/entities/document_reading_state.dart';
import 'package:folio_agent/domain/documents/contracts/i_reading_state_repository.dart';

class DriftReadingStateRepository implements IReadingStateRepository {
  final FolioDatabase _db;

  DriftReadingStateRepository(this._db);

  ReadingStatesDao get _dao => _db.readingStatesDao;

  @override
  Future<DocumentReadingState?> getReadingState(String documentId) async {
    final row = await _dao.getReadingState(documentId);
    return row == null ? null : _map(row);
  }

  @override
  Stream<DocumentReadingState?> watchReadingState(String documentId) {
    return _dao.watchReadingState(documentId).map((row) => row == null ? null : _map(row));
  }

  @override
  Future<void> saveReadingState(DocumentReadingState state) {
    return _dao.upsertReadingState(
      DocumentReadingStatesCompanion(
        documentId: Value(state.documentId),
        pageNumber: Value(state.pageNumber),
        scrollOffset: Value(state.scrollOffset),
        paragraphId: Value(state.paragraphId),
        zoomScale: Value(state.zoomScale),
        updatedAt: Value(state.updatedAt.toUtc()),
      ),
    );
  }

  @override
  Future<void> deleteReadingState(String documentId) async {
    await _dao.deleteReadingState(documentId);
  }

  DocumentReadingState _map(DocumentReadingStateRow row) {
    return DocumentReadingState(
      documentId: row.documentId,
      pageNumber: row.pageNumber,
      scrollOffset: row.scrollOffset,
      paragraphId: row.paragraphId,
      zoomScale: row.zoomScale,
      updatedAt: row.updatedAt,
    );
  }
}
