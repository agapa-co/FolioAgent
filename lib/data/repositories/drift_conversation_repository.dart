import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/daos/conversations_dao.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/search/entities/search_hit.dart';
import 'package:uuid/uuid.dart';

/// Drift-backed implementation of [IConversationRepository].
class DriftConversationRepository implements IConversationRepository {
  static const Uuid _uuid = Uuid();

  final FolioDatabase _db;

  DriftConversationRepository(this._db);

  ConversationsDao get _dao => _db.conversationsDao;

  @override
  Stream<List<AgentConversation>> watchConversations() {
    return _dao.watchConversations().map((rows) => [for (final r in rows) _mapConversation(r)]);
  }

  @override
  Future<List<AgentConversation>> getConversations() async {
    final rows = await _dao.getConversations();
    return [for (final r in rows) _mapConversation(r)];
  }

  @override
  Future<AgentConversation?> getConversationById(String id) async {
    final row = await _dao.getConversationById(id);
    return row == null ? null : _mapConversation(row);
  }

  @override
  Future<AgentConversation> createConversation({
    required String title,
    String? providerId,
    String? modelId,
    AgentMode agentMode = AgentMode.hybrid,
    ConversationRetrievalSettings retrievalSettings = const ConversationRetrievalSettings(),
  }) async {
    final now = DateTime.now().toUtc();
    final conversation = AgentConversation(
      id: _uuid.v4(),
      title: title.trim().isEmpty ? 'New conversation' : title.trim(),
      providerId: providerId,
      modelId: modelId,
      agentMode: agentMode,
      retrievalSettings: retrievalSettings,
      createdAt: now,
      updatedAt: now,
    );
    await _dao.upsertConversation(
      AgentConversationsCompanion(
        id: Value(conversation.id),
        title: Value(conversation.title),
        providerId: Value(conversation.providerId),
        modelId: Value(conversation.modelId),
        agentMode: Value(conversation.agentMode.storageKey),
        retrievalSettingsJson: Value(conversation.retrievalSettings.toJsonString()),
        contextClearedAt: Value(conversation.contextClearedAt),
        isPinned: Value(conversation.isPinned),
        createdAt: Value(conversation.createdAt),
        updatedAt: Value(conversation.updatedAt),
      ),
    );
    return conversation;
  }

  @override
  Future<void> updateConversation(AgentConversation conversation) {
    return _dao.upsertConversation(
      AgentConversationsCompanion(
        id: Value(conversation.id),
        title: Value(conversation.title),
        providerId: Value(conversation.providerId),
        modelId: Value(conversation.modelId),
        agentMode: Value(conversation.agentMode.storageKey),
        retrievalSettingsJson: Value(conversation.retrievalSettings.toJsonString()),
        contextClearedAt: Value(conversation.contextClearedAt?.toUtc()),
        memorySummary: Value(conversation.memorySummary),
        memorySummaryUpdatedAt: Value(conversation.memorySummaryUpdatedAt?.toUtc()),
        memorySummaryUpToSequence: Value(conversation.memorySummaryUpToSequence),
        isPinned: Value(conversation.isPinned),
        createdAt: Value(conversation.createdAt.toUtc()),
        updatedAt: Value(conversation.updatedAt.toUtc()),
      ),
    );
  }

  @override
  Future<void> deleteConversation(String conversationId) async {
    await _dao.deleteConversationById(conversationId);
  }

  @override
  Future<void> clearAllConversations() async {
    await _dao.clearAllConversations();
  }

  @override
  Stream<List<AgentMessage>> watchMessages(String conversationId) {
    return _dao.watchMessages(conversationId).asyncMap((rows) => _hydrateMessages(rows));
  }

  @override
  Future<List<AgentMessage>> getMessages(String conversationId) async {
    final rows = await _dao.getMessages(conversationId);
    return _hydrateMessages(rows);
  }

  @override
  Future<void> upsertMessage(AgentMessage message) async {
    final citationCompanions = message.citations.isEmpty
        ? null
        : [
            for (final c in message.citations)
              AgentCitationsCompanion(
                id: Value(c.id),
                messageId: Value(message.id),
                documentId: Value(c.documentId),
                chunkId: Value(c.chunkId),
                citationOrder: Value(c.citationOrder),
              ),
          ];
    await _dao.upsertMessage(
      AgentMessagesCompanion(
        id: Value(message.id),
        conversationId: Value(message.conversationId),
        role: Value(message.role.storageKey),
        content: Value(message.content),
        createdAt: Value(message.createdAt.toUtc()),
        sequenceNumber: Value(message.sequenceNumber),
        parentMessageId: Value(message.parentMessageId),
        branchLabel: Value(message.branchLabel),
        tokenUsageMetadata: Value(message.tokenUsage?.toJsonString()),
        toolActivityJson: Value(AgentToolActivityRecord.listToJsonString(message.toolActivities)),
        isError: Value(message.isError),
      ),
      citations: citationCompanions,
    );
  }

  @override
  Future<void> deleteMessage(String messageId) async {
    await _dao.deleteMessageById(messageId);
  }

  @override
  Future<void> deleteMessagesInConversation(String conversationId) async {
    await _dao.deleteMessagesInConversation(conversationId);
  }

  @override
  Future<void> deleteMessagesFrom(String conversationId, DateTime fromInclusive) async {
    await _dao.deleteMessagesFrom(conversationId, fromInclusive);
  }

  @override
  Future<List<AgentMessage>> searchMessagesInConversation(String conversationId, String query) async {
    final rows = await _dao.searchMessagesInConversation(conversationId, query);
    return _hydrateMessages(rows);
  }

  @override
  Future<List<ConversationSearchMatch>> searchMessagesAcrossConversations(
    String query, {
    String? excludeConversationId,
    int limit = 15,
  }) async {
    final rows = await _dao.searchMessagesAcrossConversations(query, excludeConversationId: excludeConversationId, limit: limit);
    return [
      for (final r in rows)
        ConversationSearchMatch(
          conversationId: r.conversationId,
          conversationTitle: r.conversationTitle,
          messageId: r.messageId,
          role: ChatMessageRole.fromStorageKey(r.role),
          content: r.content,
          createdAt: r.createdAt,
        ),
    ];
  }

  @override
  Future<void> upsertCitations(String messageId, List<AgentCitation> citations) {
    return _dao.replaceCitationsForMessage(messageId, [
      for (final c in citations)
        AgentCitationsCompanion(
          id: Value(c.id),
          messageId: Value(messageId),
          documentId: Value(c.documentId),
          chunkId: Value(c.chunkId),
          citationOrder: Value(c.citationOrder),
        ),
    ]);
  }

  @override
  Future<List<AgentCitation>> getCitationsForMessage(String messageId) async {
    final rows = await _dao.getHydratedCitationsForMessages([messageId]);
    return [for (final r in rows) _mapHydratedCitation(r)];
  }

  Future<List<AgentMessage>> _hydrateMessages(List<AgentMessageRow> rows) async {
    if (rows.isEmpty) return const [];
    final messageIds = [for (final r in rows) r.id];
    final citationRows = await _dao.getHydratedCitationsForMessages(messageIds);
    final citationsByMsg = <String, List<AgentCitation>>{};
    for (final c in citationRows) {
      citationsByMsg.putIfAbsent(c.messageId, () => []).add(_mapHydratedCitation(c));
    }
    return [for (final r in rows) _mapMessage(r, citationsByMsg[r.id] ?? const [])];
  }

  AgentConversation _mapConversation(AgentConversationRow row) {
    return AgentConversation(
      id: row.id,
      title: row.title,
      providerId: row.providerId,
      modelId: row.modelId,
      agentMode: AgentMode.fromStorageKey(row.agentMode),
      retrievalSettings: ConversationRetrievalSettings.fromJsonString(row.retrievalSettingsJson),
      contextClearedAt: row.contextClearedAt,
      memorySummary: row.memorySummary,
      memorySummaryUpdatedAt: row.memorySummaryUpdatedAt,
      memorySummaryUpToSequence: row.memorySummaryUpToSequence,
      isPinned: row.isPinned,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
    );
  }

  AgentMessage _mapMessage(AgentMessageRow row, List<AgentCitation> citations) {
    return AgentMessage(
      id: row.id,
      conversationId: row.conversationId,
      role: ChatMessageRole.fromStorageKey(row.role),
      content: row.content,
      createdAt: row.createdAt,
      sequenceNumber: row.sequenceNumber,
      parentMessageId: row.parentMessageId,
      branchLabel: row.branchLabel,
      tokenUsage: TokenUsage.fromJsonString(row.tokenUsageMetadata),
      isError: row.isError,
      citations: List.unmodifiable(citations),
      toolActivities: AgentToolActivityRecord.listFromJsonString(row.toolActivityJson),
    );
  }

  AgentCitation _mapHydratedCitation(HydratedCitationRow row) {
    final anchor =
        (row.startOffset != null || row.endOffset != null || row.pageNumber != null || row.heading != null || row.locationMetadata != null)
        ? SourceAnchor.fromChunkMetadata(
            startOffset: row.startOffset,
            endOffset: row.endOffset,
            pageNumber: row.pageNumber,
            heading: row.heading,
            locationMetadataJson: row.locationMetadata,
          )
        : null;

    final rawText = row.extractedText?.replaceAll(RegExp(r'\s+'), ' ').trim();
    final excerpt = (rawText == null || rawText.isEmpty)
        ? null
        : (rawText.length <= 220 ? rawText : '${rawText.substring(0, 217).trimRight()}...');

    final rawLoc = row.documentLocator;
    DocumentLocator? locator;
    if (rawLoc != null && rawLoc.isNotEmpty) {
      final kind = DocumentLocatorKind.values.firstWhere((k) => k.name == row.locatorKind, orElse: () => DocumentLocatorKind.nativePath);
      locator = DocumentLocator(kind: kind, rawValue: rawLoc, rootTreeUri: row.rootTreeUri);
    }

    return AgentCitation(
      id: row.id,
      messageId: row.messageId,
      documentId: row.documentId,
      chunkId: row.chunkId,
      citationOrder: row.citationOrder,
      fileName: row.fileName,
      folderName: row.folderName,
      mimeType: row.mimeType,
      locator: locator,
      heading: anchor?.heading ?? row.heading,
      excerpt: excerpt,
      anchor: anchor,
    );
  }
}
