import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';

part 'workflows_study_dao.g.dart';

class JoinedFlashcardRow {
  final StudyFlashcardRow card;
  final String? fileName;

  const JoinedFlashcardRow({required this.card, this.fileName});
}

@DriftAccessor(tables: [EphemeralAttachments, CustomWorkflows, StudyFlashcards, IndexedDocuments])
class WorkflowsStudyDao extends DatabaseAccessor<FolioDatabase> with _$WorkflowsStudyDaoMixin {
  WorkflowsStudyDao(super.db);

  // --- Ephemeral Attachments ---

  Stream<List<EphemeralAttachmentRow>> watchAttachmentsForConversation(String conversationId) {
    return (select(ephemeralAttachments)
          ..where((t) => t.conversationId.equals(conversationId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .watch();
  }

  Future<List<EphemeralAttachmentRow>> getAttachmentsForConversation(String conversationId) {
    return (select(ephemeralAttachments)
          ..where((t) => t.conversationId.equals(conversationId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();
  }

  Future<void> upsertAttachment(EphemeralAttachmentsCompanion entry) {
    return into(ephemeralAttachments).insertOnConflictUpdate(entry);
  }

  Future<int> deleteAttachmentById(String id) {
    return (delete(ephemeralAttachments)..where((t) => t.id.equals(id))).go();
  }

  Future<int> deleteAttachmentsForConversation(String conversationId) {
    return (delete(ephemeralAttachments)..where((t) => t.conversationId.equals(conversationId))).go();
  }

  // --- Custom Workflows ---

  Stream<List<CustomWorkflowRow>> watchCustomWorkflows() {
    return (select(customWorkflows)..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])).watch();
  }

  Future<List<CustomWorkflowRow>> getCustomWorkflows() {
    return (select(customWorkflows)..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])).get();
  }

  Future<void> upsertCustomWorkflow(CustomWorkflowsCompanion entry) {
    return into(customWorkflows).insertOnConflictUpdate(entry);
  }

  Future<int> deleteCustomWorkflowById(String id) {
    return (delete(customWorkflows)..where((t) => t.id.equals(id))).go();
  }

  // --- Study Flashcards ---

  Stream<List<JoinedFlashcardRow>> watchAllFlashcards() {
    final query = select(studyFlashcards).join([leftOuterJoin(indexedDocuments, indexedDocuments.id.equalsExp(studyFlashcards.documentId))])
      ..orderBy([OrderingTerm.asc(studyFlashcards.dueAt)]);
    return query.watch().map(
      (rows) => [
        for (final r in rows)
          JoinedFlashcardRow(card: r.readTable(studyFlashcards), fileName: r.readTableOrNull(indexedDocuments)?.fileName),
      ],
    );
  }

  Future<List<JoinedFlashcardRow>> getAllFlashcards() async {
    final query = select(studyFlashcards).join([leftOuterJoin(indexedDocuments, indexedDocuments.id.equalsExp(studyFlashcards.documentId))])
      ..orderBy([OrderingTerm.asc(studyFlashcards.dueAt)]);
    final rows = await query.get();
    return [
      for (final r in rows) JoinedFlashcardRow(card: r.readTable(studyFlashcards), fileName: r.readTableOrNull(indexedDocuments)?.fileName),
    ];
  }

  Future<List<JoinedFlashcardRow>> getDueFlashcards(DateTime now) async {
    final query = select(studyFlashcards).join([leftOuterJoin(indexedDocuments, indexedDocuments.id.equalsExp(studyFlashcards.documentId))])
      ..where(studyFlashcards.dueAt.isSmallerOrEqualValue(now.toUtc()))
      ..orderBy([OrderingTerm.asc(studyFlashcards.dueAt)]);
    final rows = await query.get();
    return [
      for (final r in rows) JoinedFlashcardRow(card: r.readTable(studyFlashcards), fileName: r.readTableOrNull(indexedDocuments)?.fileName),
    ];
  }

  Future<List<JoinedFlashcardRow>> getFlashcardsForDocument(String documentId) async {
    final query = select(studyFlashcards).join([leftOuterJoin(indexedDocuments, indexedDocuments.id.equalsExp(studyFlashcards.documentId))])
      ..where(studyFlashcards.documentId.equals(documentId))
      ..orderBy([OrderingTerm.asc(studyFlashcards.createdAt)]);
    final rows = await query.get();
    return [
      for (final r in rows) JoinedFlashcardRow(card: r.readTable(studyFlashcards), fileName: r.readTableOrNull(indexedDocuments)?.fileName),
    ];
  }

  Future<void> upsertFlashcards(List<StudyFlashcardsCompanion> entries) {
    if (entries.isEmpty) return Future.value();
    return batch((b) {
      b.insertAll(studyFlashcards, entries, mode: InsertMode.insertOrReplace);
    });
  }

  Future<int> deleteFlashcardById(String id) {
    return (delete(studyFlashcards)..where((t) => t.id.equals(id))).go();
  }
}
