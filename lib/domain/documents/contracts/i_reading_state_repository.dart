import 'package:folio_agent/domain/documents/entities/document_reading_state.dart';

/// Persistence port for per-document reading position (Drift Schema v2).
abstract interface class IReadingStateRepository {
  Future<DocumentReadingState?> getReadingState(String documentId);

  Stream<DocumentReadingState?> watchReadingState(String documentId);

  Future<void> saveReadingState(DocumentReadingState state);

  Future<void> deleteReadingState(String documentId);
}
