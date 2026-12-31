import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/services/ai/agent/tools/tool_execution_context.dart';

/// Handles Active Reading & Personal Knowledge Organization AI tools:
/// - `search_annotations` (`readOnly`)
/// - `list_collections` (`readOnly`)
/// - `create_note` (`mutateIndex` — permission-gated write to SQLite annotations ONLY)
class KnowledgeToolsHandler {
  static const Set<String> knowledgeToolNames = {'search_annotations', 'list_collections', 'create_note'};

  final ToolExecutionContext _context;

  const KnowledgeToolsHandler(this._context);

  Future<AgentToolResult> executeSearchAnnotations(AgentToolInvocation invocation) async {
    final repo = _context.knowledgeRepository;
    if (repo == null) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Annotations repository is unavailable.',
        errorMessage: 'Annotations storage is not configured.',
      );
    }

    final query = invocation.arguments['query']?.toString().trim() ?? '';
    final docIdRaw = invocation.arguments['document_id']?.toString().trim();
    final limit = ((invocation.arguments['limit'] as num?)?.toInt() ?? 15).clamp(1, 50);

    String? safeDocId;
    if (docIdRaw != null && docIdRaw.isNotEmpty) {
      safeDocId = ToolExecutionContext.validateSafeIdentifier(docIdRaw, fieldName: 'document_id', toolName: invocation.toolName);
    }

    final hits = query.isEmpty
        ? [
            for (final ann
                in (safeDocId != null ? await repo.getAnnotationsForDocument(safeDocId) : await repo.getAllAnnotations(limit: limit)).take(
                  limit,
                ))
              AnnotationSearchHit(annotation: ann, documentFileName: ann.documentId, folderName: ''),
          ]
        : await repo.searchAnnotations(query, documentId: safeDocId, limit: limit);

    final serialized = [
      for (final h in hits)
        {
          'annotation_id': h.annotation.id,
          'document_id': h.annotation.documentId,
          'file_name': h.documentFileName,
          'kind': h.annotation.kind.storageKey,
          'quote': h.annotation.quoteText,
          'note_markdown': h.annotation.noteMarkdown,
          'location': h.annotation.anchor.displayLabel,
          'color': h.annotation.colorToken.storageKey,
          'updated_at': h.annotation.updatedAt.toUtc().toIso8601String(),
        },
    ];

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: hits.isEmpty ? 'No matching annotations found.' : 'Found ${hits.length} matching annotation(s).',
      payload: {
        'query': query,
        'count': serialized.length,
        'results': serialized,
        ToolExecutionContext.referencedSourcesPayloadKey: {for (final h in hits) h.documentFileName}.toList(),
        ToolExecutionContext.referencedDocumentIdsPayloadKey: {for (final h in hits) h.annotation.documentId}.toList(),
      },
    );
  }

  Future<AgentToolResult> executeListCollections(AgentToolInvocation invocation) async {
    final repo = _context.knowledgeRepository;
    if (repo == null) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Collections repository is unavailable.',
        errorMessage: 'Collections storage is not configured.',
      );
    }

    final collections = await repo.getCollections();
    final tags = await repo.getTags();

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Listed ${collections.length} collection(s) and ${tags.length} tag(s).',
      payload: {
        'collections': [
          for (final c in collections)
            {'collection_id': c.id, 'name': c.name, 'description': c.description, 'document_count': c.documentCount},
        ],
        'tags': [
          for (final t in tags) {'tag_id': t.id, 'name': t.name, 'color': t.colorToken.storageKey, 'document_count': t.documentCount},
        ],
      },
    );
  }

  Future<AgentToolResult> executeCreateNote(AgentToolInvocation invocation) async {
    final repo = _context.knowledgeRepository;
    if (repo == null) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Annotations repository is unavailable.',
        errorMessage: 'Annotations storage is not configured.',
      );
    }

    final resolved = await _context.resolveDocumentRef(invocation);
    if (resolved.error != null) return resolved.error!;
    final doc = resolved.document!;

    final noteMarkdown = invocation.arguments['note_markdown']?.toString().trim() ?? '';
    final quoteText = invocation.arguments['quote_text']?.toString().trim() ?? '';
    if (noteMarkdown.isEmpty && quoteText.isEmpty) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Cannot create empty note.',
        errorMessage: 'Provide "note_markdown" or "quote_text".',
      );
    }

    final pageNumber = (invocation.arguments['page_number'] as num?)?.toInt();
    final lineNumber = (invocation.arguments['line_number'] as num?)?.toInt();
    final colorToken = TagColorToken.fromStorageKey(invocation.arguments['color']?.toString());

    final created = await repo.createAnnotation(
      documentId: doc.id,
      kind: quoteText.isNotEmpty && noteMarkdown.isEmpty ? AnnotationKind.highlight : AnnotationKind.note,
      quoteText: quoteText,
      noteMarkdown: noteMarkdown,
      colorToken: colorToken,
      anchor: AnnotationAnchor(pageNumber: pageNumber, lineNumber: lineNumber),
    );

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Saved note on "${doc.fileName}" in local SQLite annotations (original file untouched).',
      payload: {
        'annotation_id': created.id,
        'document_id': doc.id,
        'file_name': doc.fileName,
        'location': created.anchor.displayLabel,
        'deep_link': created.anchor.toDeepLink(doc.id),
        ToolExecutionContext.referencedSourcesPayloadKey: [doc.fileName],
        ToolExecutionContext.referencedDocumentIdsPayloadKey: [doc.id],
      },
    );
  }

  static const List<AgentToolDefinition> toolDefinitions = [
    AgentToolDefinition(
      name: 'search_annotations',
      description: 'Search the user\'s saved highlights and Markdown notes across indexed documents via annotations_fts.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'query': {'type': 'string', 'description': 'Full-text query to match highlights or note commentary (optional).'},
          'document_id': {'type': 'string', 'description': 'Optional indexed document ID to filter annotations.'},
          'limit': {'type': 'integer', 'description': 'Maximum results (1-50).', 'default': 15},
        },
      },
      outputSchema: {'type': 'object'},
    ),
    AgentToolDefinition(
      name: 'list_collections',
      description: 'List all curated virtual document collections and hierarchical tags with document counts.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {'type': 'object', 'properties': {}},
      outputSchema: {'type': 'object'},
    ),
    AgentToolDefinition(
      name: 'create_note',
      description:
          'Save a new personal note or highlight anchored to an indexed document in SQLite (requires user approval; never modifies original files).',
      permissionLevel: ToolPermissionLevel.mutateIndex,
      inputSchema: {
        'type': 'object',
        'required': ['note_markdown'],
        'properties': {
          'document_id': {'type': 'string', 'description': 'Indexed document ID to attach the note to.'},
          'file_name': {'type': 'string', 'description': 'File name fallback if document_id is unknown.'},
          'note_markdown': {'type': 'string', 'description': 'Markdown note body to store in SQLite annotations.'},
          'quote_text': {'type': 'string', 'description': 'Optional excerpt quoted from the document.'},
          'page_number': {'type': 'integer', 'description': 'Optional 1-based page number anchor.'},
          'line_number': {'type': 'integer', 'description': 'Optional 1-based line number anchor.'},
          'color': {'type': 'string', 'description': 'Optional tone token: neutral, amber, emerald, cobalt, rose, violet, teal.'},
        },
      },
      outputSchema: {'type': 'object'},
    ),
  ];
}
