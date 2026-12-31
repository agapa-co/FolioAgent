import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/ai/agent/agent_evidence.dart';
import 'package:folio_agent/services/ai/agent/tools/tool_execution_context.dart';

/// Handles hybrid, FTS5 keyword, semantic, and single-file-locked search tools
/// (`search_documents`, `search_by_keyword`, `search_by_semantic_similarity`).
class SearchToolsHandler {
  final ToolExecutionContext context;

  const SearchToolsHandler(this.context);

  Future<AgentToolResult> executeSearch(AgentToolInvocation invocation, {required SearchMode? forcedMode}) async {
    final query = (invocation.arguments['query'] ?? '').toString().trim();
    if (query.isEmpty) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Search query was empty.',
        errorMessage: 'Provide a non-empty "query" string.',
      );
    }

    final limit = ToolExecutionContext.parseInt(invocation.arguments['limit'], fallback: context.defaultScope.maxChunks, min: 1, max: 15);

    // Strict single/multi-file lock: when explicit file(s) were named in the prompt,
    // never search outside lockedDocumentIds.
    if (context.lockedDocumentIds.isNotEmpty) {
      return _searchStrictlyWithinLockedDocuments(invocation: invocation, query: query, limit: limit);
    }

    final folderIds = context.resolveScopedFolders(invocation.arguments['folder_ids'], toolName: invocation.toolName);
    final fileTypes = context.resolveScopedFileTypes(invocation.arguments['file_types']);
    final requestedMode =
        forcedMode ?? ToolExecutionContext.parseSearchMode(invocation.arguments['mode']) ?? context.defaultScope.searchMode;

    final baseConfig = context.rankingConfigReader();
    final effectiveConfig = baseConfig.copyWith(
      preferredMode: requestedMode,
      enableReranker: context.defaultScope.enableReranker ?? baseConfig.enableReranker,
    );

    final resultSet = await context.hybridSearchEngine.search(
      SearchQuery(
        rawText: query,
        filter: SearchFilter(folderIds: folderIds, fileTypes: fileTypes, limit: limit),
        mode: requestedMode,
      ),
      rankingConfig: effectiveConfig,
    );

    final evidenceSeeds = <RetrievedEvidenceSeed>[];
    final resultsJson = <Map<String, Object?>>[];
    final sourceNames = <String>{};

    for (final hit in resultSet.hits.take(limit)) {
      String? fullChunkText;
      if (hit.chunkId != null && hit.chunkId!.isNotEmpty) {
        final chunk = await context.documentRepository.getChunkById(hit.chunkId!);
        fullChunkText = chunk?.extractedText;
      }
      final seed = RetrievedEvidence.fromSearchHit(hit, fullChunkText: fullChunkText);
      if (seed.isValid) {
        evidenceSeeds.add(seed);
      }
      sourceNames.add(hit.fileName);
      resultsJson.add({
        'chunk_id': hit.chunkId,
        'document_id': hit.documentId,
        'file_name': hit.fileName,
        'folder_name': hit.folderName,
        'location': hit.anchor.displayLabel,
        if (hit.heading != null && hit.heading!.isNotEmpty) 'heading': hit.heading,
        'excerpt': hit.excerpt,
        'match_origin': hit.matchOrigin.name,
        if (hit.reranked) 'reranked': true,
      });
    }

    final docCount = {for (final h in resultSet.hits) h.documentId}.length;
    final summary = resultsJson.isEmpty
        ? 'No indexed matches found for "$query".'
        : 'Found ${resultsJson.length} passage${resultsJson.length == 1 ? '' : 's'} across $docCount document${docCount == 1 ? '' : 's'} (${resultSet.executedMode.label}).';

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: summary,
      payload: {
        'query': query,
        'executed_mode': resultSet.executedMode.storageKey,
        if (resultSet.fallbackNotice != null) 'fallback_notice': resultSet.fallbackNotice,
        'total_matches': resultSet.totalMatches,
        'results': resultsJson,
        if (resultsJson.isEmpty)
          'hint': 'Try broader/fewer keywords, search_by_semantic_similarity, or list_documents to inspect available files.',
        ToolExecutionContext.referencedSourcesPayloadKey: sourceNames.toList(),
        ToolExecutionContext.evidenceSeedsPayloadKey: evidenceSeeds,
      },
    );
  }

  Future<AgentToolResult> _searchStrictlyWithinLockedDocuments({
    required AgentToolInvocation invocation,
    required String query,
    required int limit,
  }) async {
    final scoredAll = <({DocumentChunk chunk, IndexedDocument doc, String folderName, double score})>[];
    final sourceNames = <String>{};

    for (final docId in context.lockedDocumentIds) {
      final doc = await context.documentRepository.getDocumentById(docId);
      if (doc == null) continue;
      final folder = await context.folderRepository.getFolderById(doc.folderId);
      final folderName = folder?.displayName ?? 'Folder';
      final chunks = await context.documentRepository.getDocumentChunks(doc.id);
      final ranked = ToolExecutionContext.rankChunksLocally(chunks, query: query, limit: limit);
      for (final entry in ranked) {
        scoredAll.add((chunk: entry.chunk, doc: doc, folderName: folderName, score: entry.score));
      }
    }

    scoredAll.sort((a, b) => b.score.compareTo(a.score));
    final picked = scoredAll.take(limit).toList();
    final seeds = <RetrievedEvidenceSeed>[];
    final resultsJson = <Map<String, Object?>>[];

    for (final item in picked) {
      final seed = RetrievedEvidence.fromDocumentChunk(
        chunk: item.chunk,
        document: item.doc,
        folderName: item.folderName,
        relevanceScore: item.score,
      );
      seeds.add(seed);
      sourceNames.add(item.doc.fileName);
      resultsJson.add({
        'chunk_id': seed.chunkId,
        'document_id': seed.documentId,
        'file_name': seed.fileName,
        'folder_name': seed.folderName,
        'location': seed.anchor.displayLabel,
        if (seed.heading != null && seed.heading!.isNotEmpty) 'heading': seed.heading,
        'excerpt': ToolExecutionContext.truncateText(seed.extractedText, 900),
      });
    }

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: resultsJson.isEmpty
          ? 'No passages matched "$query" inside the requested file(s).'
          : 'Found ${resultsJson.length} passage${resultsJson.length == 1 ? '' : 's'} inside ${sourceNames.join(', ')}.',
      payload: {
        'query': query,
        'executed_mode': 'single_file_locked',
        'total_matches': resultsJson.length,
        'results': resultsJson,
        ToolExecutionContext.referencedSourcesPayloadKey: sourceNames.toList(),
        ToolExecutionContext.evidenceSeedsPayloadKey: seeds,
      },
    );
  }

  static const List<AgentToolDefinition> toolDefinitions = [
    AgentToolDefinition(
      name: 'search_documents',
      description: 'Search indexed local documents using hybrid (keyword + semantic) retrieval.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'query': {'type': 'string', 'description': 'Search query or natural-language question.'},
          'folder_ids': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': 'Optional folder IDs to restrict search.',
          },
          'file_types': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': 'Optional lowercase file extensions (e.g. pdf, docx, md).',
          },
          'mode': {
            'type': 'string',
            'enum': ['hybrid', 'keyword', 'semantic'],
            'description': 'Optional retrieval mode override.',
          },
          'limit': {'type': 'integer', 'minimum': 1, 'maximum': 15},
        },
        'required': ['query'],
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'executed_mode': {'type': 'string'},
          'total_matches': {'type': 'integer'},
          'results': {'type': 'array'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'search_by_keyword',
      description: 'Search indexed local documents using exact SQLite FTS5 keyword & phrase matching.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'query': {'type': 'string', 'description': 'Exact keywords, identifiers, or quoted phrase.'},
          'folder_ids': {
            'type': 'array',
            'items': {'type': 'string'},
          },
          'file_types': {
            'type': 'array',
            'items': {'type': 'string'},
          },
          'limit': {'type': 'integer', 'minimum': 1, 'maximum': 15},
        },
        'required': ['query'],
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'total_matches': {'type': 'integer'},
          'results': {'type': 'array'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'search_by_semantic_similarity',
      description: 'Search indexed local documents by conceptual/multilingual semantic similarity.',
      permissionLevel: ToolPermissionLevel.readOnly,
      inputSchema: {
        'type': 'object',
        'properties': {
          'query': {'type': 'string', 'description': 'Natural-language concept or paraphrased question.'},
          'folder_ids': {
            'type': 'array',
            'items': {'type': 'string'},
          },
          'file_types': {
            'type': 'array',
            'items': {'type': 'string'},
          },
          'limit': {'type': 'integer', 'minimum': 1, 'maximum': 15},
        },
        'required': ['query'],
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'executed_mode': {'type': 'string'},
          'total_matches': {'type': 'integer'},
          'results': {'type': 'array'},
        },
      },
    ),
  ];
}
