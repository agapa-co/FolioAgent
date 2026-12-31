import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/daos/workflows_study_dao.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/ai/ai.dart';

class DriftCustomWorkflowRepository implements ICustomWorkflowRepository {
  final FolioDatabase _db;
  DriftCustomWorkflowRepository(this._db);

  WorkflowsStudyDao get _dao => _db.workflowsStudyDao;

  @override
  Stream<List<CustomAgentWorkflow>> watchWorkflows() => _dao.watchCustomWorkflows().map((rows) => [for (final r in rows) _mapWorkflow(r)]);

  @override
  Future<List<CustomAgentWorkflow>> getWorkflows() async {
    final rows = await _dao.getCustomWorkflows();
    return [for (final r in rows) _mapWorkflow(r)];
  }

  @override
  Future<void> upsertWorkflow(CustomAgentWorkflow workflow) {
    return _dao.upsertCustomWorkflow(
      CustomWorkflowsCompanion(
        id: Value(workflow.id),
        title: Value(workflow.title.trim()),
        description: Value(workflow.description.trim()),
        iconName: Value(workflow.iconName),
        promptTemplate: Value(workflow.promptTemplate),
        agentMode: Value(workflow.agentMode.storageKey),
        scopeJson: Value(workflow.retrievalSettings.toJsonString()),
        outputFormat: Value(workflow.outputFormat.storageKey),
        createdAt: Value(workflow.createdAt.toUtc()),
        updatedAt: Value(workflow.updatedAt.toUtc()),
      ),
    );
  }

  @override
  Future<void> deleteWorkflow(String id) async {
    await _dao.deleteCustomWorkflowById(id);
  }

  CustomAgentWorkflow _mapWorkflow(CustomWorkflowRow row) => CustomAgentWorkflow(
    id: row.id,
    title: row.title,
    description: row.description,
    iconName: row.iconName,
    promptTemplate: row.promptTemplate,
    agentMode: AgentMode.fromStorageKey(row.agentMode),
    retrievalSettings: ConversationRetrievalSettings.fromJsonString(row.scopeJson),
    outputFormat: WorkflowOutputFormat.fromStorageKey(row.outputFormat),
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  );
}

class DriftStudyFlashcardRepository implements IStudyFlashcardRepository {
  final FolioDatabase _db;
  DriftStudyFlashcardRepository(this._db);

  WorkflowsStudyDao get _dao => _db.workflowsStudyDao;

  @override
  Stream<List<StudyFlashcard>> watchAllFlashcards() => _dao.watchAllFlashcards().map((rows) => [for (final r in rows) _mapCard(r)]);

  @override
  Future<List<StudyFlashcard>> getAllFlashcards() async {
    final rows = await _dao.getAllFlashcards();
    return [for (final r in rows) _mapCard(r)];
  }

  @override
  Future<List<StudyFlashcard>> getDueFlashcards({DateTime? now}) async {
    final rows = await _dao.getDueFlashcards(now ?? DateTime.now().toUtc());
    return [for (final r in rows) _mapCard(r)];
  }

  @override
  Future<List<StudyFlashcard>> getFlashcardsForDocument(String documentId) async {
    final rows = await _dao.getFlashcardsForDocument(documentId);
    return [for (final r in rows) _mapCard(r)];
  }

  @override
  Future<void> upsertFlashcards(List<StudyFlashcard> cards) {
    return _dao.upsertFlashcards([
      for (final c in cards)
        StudyFlashcardsCompanion(
          id: Value(c.id),
          documentId: Value(c.documentId),
          chunkId: Value(c.chunkId),
          front: Value(c.front.trim()),
          back: Value(c.back.trim()),
          hint: Value(c.hint?.trim()),
          dueAt: Value(c.dueAt.toUtc()),
          easeFactor: Value(c.easeFactor),
          intervalDays: Value(c.intervalDays),
          repetitions: Value(c.repetitions),
          createdAt: Value(c.createdAt.toUtc()),
          updatedAt: Value(c.updatedAt.toUtc()),
        ),
    ]);
  }

  @override
  Future<void> deleteFlashcard(String id) async {
    await _dao.deleteFlashcardById(id);
  }

  StudyFlashcard _mapCard(JoinedFlashcardRow joined) {
    final row = joined.card;
    return StudyFlashcard(
      id: row.id,
      documentId: row.documentId,
      chunkId: row.chunkId,
      front: row.front,
      back: row.back,
      hint: row.hint,
      dueAt: row.dueAt,
      easeFactor: row.easeFactor,
      intervalDays: row.intervalDays,
      repetitions: row.repetitions,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
      documentFileName: joined.fileName,
    );
  }
}

class DriftEphemeralAttachmentRepository implements IEphemeralAttachmentRepository {
  final FolioDatabase _db;
  DriftEphemeralAttachmentRepository(this._db);

  WorkflowsStudyDao get _dao => _db.workflowsStudyDao;

  @override
  Stream<List<EphemeralAttachment>> watchForConversation(String conversationId) =>
      _dao.watchAttachmentsForConversation(conversationId).map((rows) => [for (final r in rows) _mapAttachment(r)]);

  @override
  Future<List<EphemeralAttachment>> getForConversation(String conversationId) async {
    final rows = await _dao.getAttachmentsForConversation(conversationId);
    return [for (final r in rows) _mapAttachment(r)];
  }

  @override
  Future<void> upsertAttachment(EphemeralAttachment attachment) {
    return _dao.upsertAttachment(
      EphemeralAttachmentsCompanion(
        id: Value(attachment.id),
        conversationId: Value(attachment.conversationId),
        fileName: Value(attachment.fileName),
        mimeType: Value(attachment.mimeType),
        scratchPath: Value(attachment.scratchPath),
        fileSizeBytes: Value(attachment.fileSizeBytes),
        chunkCount: Value(attachment.chunkCount),
        isImage: Value(attachment.isImage),
        imageWidth: Value(attachment.imageWidth),
        imageHeight: Value(attachment.imageHeight),
        createdAt: Value(attachment.createdAt.toUtc()),
      ),
    );
  }

  @override
  Future<void> deleteAttachment(String id) async {
    await _dao.deleteAttachmentById(id);
  }

  @override
  Future<void> deleteForConversation(String conversationId) async {
    await _dao.deleteAttachmentsForConversation(conversationId);
  }

  EphemeralAttachment _mapAttachment(EphemeralAttachmentRow row) => EphemeralAttachment(
    id: row.id,
    conversationId: row.conversationId,
    fileName: row.fileName,
    mimeType: row.mimeType,
    scratchPath: row.scratchPath,
    fileSizeBytes: row.fileSizeBytes,
    chunkCount: row.chunkCount,
    isImage: row.isImage,
    imageWidth: row.imageWidth,
    imageHeight: row.imageHeight,
    createdAt: row.createdAt,
  );
}
