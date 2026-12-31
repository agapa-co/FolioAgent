import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';

part 'conversations_dao.g.dart';

/// Joined citation row combining [AgentCitations] with source document, folder,
/// and chunk location metadata for direct viewer navigation.
class HydratedCitationRow {
  final String id;
  final String messageId;
  final String documentId;
  final String chunkId;
  final int citationOrder;
  final String? fileName;
  final String? folderName;
  final String? mimeType;
  final String? documentLocator;
  final String? locatorKind;
  final String? rootTreeUri;
  final String? extractedText;
  final int? pageNumber;
  final String? heading;
  final int? startOffset;
  final int? endOffset;
  final String? locationMetadata;

  const HydratedCitationRow({
    required this.id,
    required this.messageId,
    required this.documentId,
    required this.chunkId,
    required this.citationOrder,
    this.fileName,
    this.folderName,
    this.mimeType,
    this.documentLocator,
    this.locatorKind,
    this.rootTreeUri,
    this.extractedText,
    this.pageNumber,
    this.heading,
    this.startOffset,
    this.endOffset,
    this.locationMetadata,
  });
}

@DriftAccessor(tables: [AgentConversations, AgentMessages, AgentCitations, IndexedDocuments, DocumentChunks, IndexedFolders])
class ConversationsDao extends DatabaseAccessor<FolioDatabase> with _$ConversationsDaoMixin {
  ConversationsDao(super.db);

  Stream<List<AgentConversationRow>> watchConversations() {
    return (select(agentConversations)..orderBy([(t) => OrderingTerm.desc(t.isPinned), (t) => OrderingTerm.desc(t.updatedAt)])).watch();
  }

  Future<List<AgentConversationRow>> getConversations() {
    return (select(agentConversations)..orderBy([(t) => OrderingTerm.desc(t.isPinned), (t) => OrderingTerm.desc(t.updatedAt)])).get();
  }

  Future<AgentConversationRow?> getConversationById(String id) {
    return (select(agentConversations)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<void> upsertConversation(AgentConversationsCompanion entry) {
    return into(agentConversations).insertOnConflictUpdate(entry);
  }

  Future<int> deleteConversationById(String id) {
    return (delete(agentConversations)..where((t) => t.id.equals(id))).go();
  }

  Future<int> clearAllConversations() {
    return delete(agentConversations).go();
  }

  Stream<List<AgentMessageRow>> watchMessages(String conversationId) {
    return (select(agentMessages)
          ..where((t) => t.conversationId.equals(conversationId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt), (t) => OrderingTerm.asc(t.sequenceNumber)]))
        .watch();
  }

  Future<List<AgentMessageRow>> getMessages(String conversationId) {
    return (select(agentMessages)
          ..where((t) => t.conversationId.equals(conversationId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt), (t) => OrderingTerm.asc(t.sequenceNumber)]))
        .get();
  }

  Future<void> upsertMessage(AgentMessagesCompanion entry, {List<AgentCitationsCompanion>? citations}) {
    return transaction(() async {
      var effectiveEntry = entry;
      if (entry.conversationId.present && (!entry.sequenceNumber.present || entry.sequenceNumber.value <= 0)) {
        // Preserve existing sequenceNumber on updates; assign next monotonic value on inserts.
        int? existingSeq;
        if (entry.id.present) {
          final existingRow = await (select(agentMessages)..where((t) => t.id.equals(entry.id.value))).getSingleOrNull();
          if (existingRow != null && existingRow.sequenceNumber > 0) {
            existingSeq = existingRow.sequenceNumber;
          }
        }
        if (existingSeq != null) {
          effectiveEntry = entry.copyWith(sequenceNumber: Value(existingSeq));
        } else {
          final maxRow = await customSelect(
            'SELECT COALESCE(MAX(sequence_number), 0) AS max_seq FROM agent_messages WHERE conversation_id = ?',
            variables: [Variable.withString(entry.conversationId.value)],
            readsFrom: {agentMessages},
          ).getSingle();
          final nextSeq = maxRow.read<int>('max_seq') + 1;
          effectiveEntry = entry.copyWith(sequenceNumber: Value(nextSeq));
        }
      }
      await into(agentMessages).insertOnConflictUpdate(effectiveEntry);
      if (citations != null && entry.id.present) {
        await (delete(agentCitations)..where((t) => t.messageId.equals(entry.id.value))).go();
        if (citations.isNotEmpty) {
          await batch((b) => b.insertAll(agentCitations, citations, mode: InsertMode.insertOrReplace));
        }
      }
      if (entry.conversationId.present) {
        await (update(agentConversations)..where((t) => t.id.equals(entry.conversationId.value))).write(
          AgentConversationsCompanion(updatedAt: Value(DateTime.now().toUtc())),
        );
      }
    });
  }

  Future<int> deleteMessageById(String messageId) {
    return (delete(agentMessages)..where((t) => t.id.equals(messageId))).go();
  }

  Future<int> deleteMessagesInConversation(String conversationId) {
    return (delete(agentMessages)..where((t) => t.conversationId.equals(conversationId))).go();
  }

  Future<int> deleteMessagesFrom(String conversationId, DateTime fromInclusive) {
    return (delete(
      agentMessages,
    )..where((t) => t.conversationId.equals(conversationId) & t.createdAt.isBiggerOrEqualValue(fromInclusive.toUtc()))).go();
  }

  Future<List<AgentMessageRow>> searchMessagesInConversation(String conversationId, String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return Future.value(const []);
    final escaped = trimmed.replaceAll('%', r'\%').replaceAll('_', r'\_');
    return (select(agentMessages)
          ..where((t) => t.conversationId.equals(conversationId) & t.content.lower().like('%${escaped.toLowerCase()}%'))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt), (t) => OrderingTerm.asc(t.sequenceNumber)]))
        .get();
  }

  Future<List<({String conversationId, String conversationTitle, String messageId, String role, String content, DateTime createdAt})>>
  searchMessagesAcrossConversations(String query, {String? excludeConversationId, int limit = 15}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final pattern = '%${trimmed.toLowerCase()}%';
    final vars = <Variable<Object>>[
      Variable.withString(pattern),
      Variable.withString(pattern),
      if (excludeConversationId != null && excludeConversationId.isNotEmpty) Variable.withString(excludeConversationId),
      Variable.withInt(limit.clamp(1, 50)),
    ];
    final excludeClause = (excludeConversationId != null && excludeConversationId.isNotEmpty) ? 'AND m.conversation_id != ? ' : '';
    final sql =
        'SELECT m.conversation_id, c.title AS conversation_title, m.id AS message_id, m.role, m.content, m.created_at '
        'FROM agent_messages m '
        'INNER JOIN agent_conversations c ON c.id = m.conversation_id '
        'WHERE m.is_error = 0 '
        'AND (LOWER(m.content) LIKE ? OR LOWER(c.title) LIKE ?) '
        '$excludeClause'
        'ORDER BY m.created_at DESC, m.sequence_number DESC '
        'LIMIT ?';

    final rows = await customSelect(sql, variables: vars, readsFrom: {agentMessages, agentConversations}).get();
    return [
      for (final row in rows)
        (
          conversationId: row.read<String>('conversation_id'),
          conversationTitle: row.read<String>('conversation_title'),
          messageId: row.read<String>('message_id'),
          role: row.read<String>('role'),
          content: row.read<String>('content'),
          createdAt: DateTime.fromMillisecondsSinceEpoch(row.read<int>('created_at') * 1000, isUtc: true),
        ),
    ];
  }

  Future<List<AgentCitationRow>> getCitationsForMessage(String messageId) {
    return (select(agentCitations)
          ..where((t) => t.messageId.equals(messageId))
          ..orderBy([(t) => OrderingTerm.asc(t.citationOrder)]))
        .get();
  }

  Future<List<AgentCitationRow>> getCitationsForMessages(List<String> messageIds) {
    if (messageIds.isEmpty) return Future.value(const []);
    return (select(agentCitations)
          ..where((t) => t.messageId.isIn(messageIds))
          ..orderBy([(t) => OrderingTerm.asc(t.citationOrder)]))
        .get();
  }

  /// Hydrates persisted citations for [messageIds] with original document,
  /// folder, and chunk location anchors in one SQL query.
  Future<List<HydratedCitationRow>> getHydratedCitationsForMessages(List<String> messageIds) async {
    if (messageIds.isEmpty) return const [];
    final placeholders = List.filled(messageIds.length, '?').join(', ');
    final variables = <Variable<Object>>[for (final id in messageIds) Variable.withString(id)];

    final sql =
        'SELECT '
        'ac.id, '
        'ac.message_id, '
        'ac.document_id, '
        'ac.chunk_id, '
        'ac.citation_order, '
        'd.file_name, '
        'f.display_name AS folder_name, '
        'd.mime_type, '
        'd.document_locator, '
        'd.locator_kind, '
        'd.root_tree_uri, '
        'c.extracted_text, '
        'c.page_number, '
        'c.heading, '
        'c.start_offset, '
        'c.end_offset, '
        'c.location_metadata '
        'FROM agent_citations ac '
        'LEFT JOIN indexed_documents d ON d.id = ac.document_id '
        'LEFT JOIN indexed_folders f ON f.id = d.folder_id '
        'LEFT JOIN document_chunks c ON c.id = ac.chunk_id '
        'WHERE ac.message_id IN ($placeholders) '
        'ORDER BY ac.citation_order ASC';

    final rows = await customSelect(
      sql,
      variables: variables,
      readsFrom: {agentCitations, indexedDocuments, indexedFolders, documentChunks},
    ).get();

    return [
      for (final row in rows)
        HydratedCitationRow(
          id: row.read<String>('id'),
          messageId: row.read<String>('message_id'),
          documentId: row.read<String>('document_id'),
          chunkId: row.read<String>('chunk_id'),
          citationOrder: row.read<int>('citation_order'),
          fileName: row.readNullable<String>('file_name'),
          folderName: row.readNullable<String>('folder_name'),
          mimeType: row.readNullable<String>('mime_type'),
          documentLocator: row.readNullable<String>('document_locator'),
          locatorKind: row.readNullable<String>('locator_kind'),
          rootTreeUri: row.readNullable<String>('root_tree_uri'),
          extractedText: row.readNullable<String>('extracted_text'),
          pageNumber: row.readNullable<int>('page_number'),
          heading: row.readNullable<String>('heading'),
          startOffset: row.readNullable<int>('start_offset'),
          endOffset: row.readNullable<int>('end_offset'),
          locationMetadata: row.readNullable<String>('location_metadata'),
        ),
    ];
  }

  Future<void> replaceCitationsForMessage(String messageId, List<AgentCitationsCompanion> rows) {
    return transaction(() async {
      await (delete(agentCitations)..where((t) => t.messageId.equals(messageId))).go();
      if (rows.isNotEmpty) {
        await batch((b) => b.insertAll(agentCitations, rows, mode: InsertMode.insertOrReplace));
      }
    });
  }
}
