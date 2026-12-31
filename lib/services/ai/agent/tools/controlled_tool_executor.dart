import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/ai/agent/agent_evidence.dart';
import 'package:folio_agent/services/ai/agent/tools/document_inspection_tools_handler.dart';
import 'package:folio_agent/services/ai/agent/tools/export_tools_handler.dart';
import 'package:folio_agent/services/ai/agent/tools/knowledge_tools_handler.dart';
import 'package:folio_agent/services/ai/agent/tools/library_tools_handler.dart';
import 'package:folio_agent/services/ai/agent/tools/memory_and_history_tools_handler.dart';
import 'package:folio_agent/services/ai/agent/tools/search_tools_handler.dart';
import 'package:folio_agent/services/ai/agent/tools/tool_execution_context.dart';

export 'package:folio_agent/services/ai/agent/tools/tool_execution_context.dart' show DocumentOpenCallback, MarkdownExportCallback;

/// Allow-listed, permission-gated tool registry implementing all 24
/// FolioAgent AI agent tools.
///
/// Architectural guarantees:
/// - Only the allow-listed tools exist in the registry; shell execution,
/// arbitrary filesystem reads/writes, and unrestricted commands are impossible.
/// - `readOnly` tools execute automatically and transparently.
/// - Non-read-only tools (`export_summary` / `writeExport`, `mutateIndex`,
/// `destructive`) ALWAYS require an explicit [ToolApprovalCallback] returning
/// `true`; omitting the callback or declining throws [ToolPermissionDeniedException].
/// - Path traversal sequences (`..`, `/`, `\`, drive letters, null bytes) and
/// unindexed identifiers are rejected with [ToolPermissionDeniedException].
class ControlledToolExecutor implements IToolExecutor {
  /// Internal payload key carrying [List<RetrievedEvidenceSeed>] from read/search
  /// tools back to the orchestrator's [EvidenceRegistry].
  static const String evidenceSeedsPayloadKey = ToolExecutionContext.evidenceSeedsPayloadKey;

  /// Internal payload key carrying human-readable source names for tool activity UI.
  static const String referencedSourcesPayloadKey = ToolExecutionContext.referencedSourcesPayloadKey;

  /// Internal payload key carrying exact indexed document IDs touched by a tool
  /// so multi-turn conversation document tracking resolves exact IDs without ambiguity.
  static const String referencedDocumentIdsPayloadKey = ToolExecutionContext.referencedDocumentIdsPayloadKey;

  final IHybridSearchEngine hybridSearchEngine;
  final IDocumentRepository documentRepository;
  final IFolderRepository folderRepository;
  final IConversationRepository? conversationRepository;
  final IMemoryRepository? memoryRepository;
  final IKnowledgeRepository? knowledgeRepository;
  final MemorySettings Function() memorySettingsReader;
  final SearchRankingConfig Function() rankingConfigReader;
  final DocumentOpenCallback? onOpenDocument;
  final MarkdownExportCallback? onExportMarkdown;
  final ConversationRetrievalSettings defaultScope;
  final Set<String> lockedDocumentIds;
  final String? activeConversationId;

  final Map<String, AgentToolDefinition> _definitionsByName;
  late final SearchToolsHandler _searchHandler;
  late final DocumentInspectionToolsHandler _documentInspectionHandler;
  late final LibraryToolsHandler _libraryHandler;
  late final MemoryAndHistoryToolsHandler _memoryAndHistoryHandler;
  late final ExportToolsHandler _exportHandler;
  late final KnowledgeToolsHandler _knowledgeHandler;

  ControlledToolExecutor({
    required this.hybridSearchEngine,
    required this.documentRepository,
    required this.folderRepository,
    this.conversationRepository,
    this.memoryRepository,
    this.knowledgeRepository,
    MemorySettings Function()? memorySettingsReader,
    SearchRankingConfig Function()? rankingConfigReader,
    this.onOpenDocument,
    this.onExportMarkdown,
    this.defaultScope = const ConversationRetrievalSettings(),
    this.lockedDocumentIds = const {},
    this.activeConversationId,
  }) : memorySettingsReader = memorySettingsReader ?? _defaultMemorySettings,
       rankingConfigReader = rankingConfigReader ?? _defaultRankingConfig,
       _definitionsByName = {for (final def in allToolDefinitions) def.name: def} {
    final context = ToolExecutionContext(
      hybridSearchEngine: hybridSearchEngine,
      documentRepository: documentRepository,
      folderRepository: folderRepository,
      conversationRepository: conversationRepository,
      memoryRepository: memoryRepository,
      knowledgeRepository: knowledgeRepository,
      memorySettingsReader: this.memorySettingsReader,
      rankingConfigReader: this.rankingConfigReader,
      onOpenDocument: onOpenDocument,
      onExportMarkdown: onExportMarkdown,
      defaultScope: defaultScope,
      lockedDocumentIds: lockedDocumentIds,
      activeConversationId: activeConversationId,
    );
    _searchHandler = SearchToolsHandler(context);
    _documentInspectionHandler = DocumentInspectionToolsHandler(context, searchHandler: _searchHandler);
    _libraryHandler = LibraryToolsHandler(context);
    _memoryAndHistoryHandler = MemoryAndHistoryToolsHandler(context);
    _exportHandler = ExportToolsHandler(context);
    _knowledgeHandler = KnowledgeToolsHandler(context);
  }

  static SearchRankingConfig _defaultRankingConfig() => const SearchRankingConfig();
  static MemorySettings _defaultMemorySettings() => const MemorySettings();

  /// Returns a scoped copy bound to a specific conversation's retrieval scope.
  ControlledToolExecutor withDefaultScope(ConversationRetrievalSettings scope) {
    return withScopeAndContext(scope: scope);
  }

  /// Returns a scoped copy bound to a conversation's retrieval scope, optional
  /// strict single/multi-file [lockedDocumentIds], and [activeConversationId].
  ControlledToolExecutor withScopeAndContext({
    ConversationRetrievalSettings? scope,
    Set<String>? lockedDocumentIds,
    String? activeConversationId,
  }) {
    return ControlledToolExecutor(
      hybridSearchEngine: hybridSearchEngine,
      documentRepository: documentRepository,
      folderRepository: folderRepository,
      conversationRepository: conversationRepository,
      memoryRepository: memoryRepository,
      knowledgeRepository: knowledgeRepository,
      memorySettingsReader: memorySettingsReader,
      rankingConfigReader: rankingConfigReader,
      onOpenDocument: onOpenDocument,
      onExportMarkdown: onExportMarkdown,
      defaultScope: scope ?? defaultScope,
      lockedDocumentIds: lockedDocumentIds ?? this.lockedDocumentIds,
      activeConversationId: activeConversationId ?? this.activeConversationId,
    );
  }

  /// Extracts typed [RetrievedEvidenceSeed] records attached to [result], if any.
  static List<RetrievedEvidenceSeed> extractEvidenceSeeds(AgentToolResult result) {
    final raw = result.payload[evidenceSeedsPayloadKey];
    if (raw is List<RetrievedEvidenceSeed>) return raw;
    if (raw is List) {
      return [
        for (final item in raw)
          if (item is RetrievedEvidenceSeed) item,
      ];
    }
    return const [];
  }

  /// Extracts referenced document/folder names attached to [result] for Tool Activity UI.
  static List<String> extractReferencedSources(AgentToolResult result) {
    final raw = result.payload[referencedSourcesPayloadKey];
    if (raw is List) {
      return [
        for (final item in raw)
          if (item != null && item.toString().trim().isNotEmpty) item.toString().trim(),
      ];
    }
    return const [];
  }

  /// Extracts exact referenced indexed document IDs attached to [result] for
  /// conversation-wide document context tracking across turns.
  static List<String> extractReferencedDocumentIds(AgentToolResult result) {
    final seen = <String>{};
    final out = <String>[];
    void addId(Object? raw) {
      final id = raw?.toString().trim() ?? '';
      if (id.isNotEmpty && seen.add(id)) out.add(id);
    }

    final explicit = result.payload[referencedDocumentIdsPayloadKey];
    if (explicit is List) {
      for (final item in explicit) {
        addId(item);
      }
    }
    addId(result.payload['document_id']);
    for (final seed in extractEvidenceSeeds(result)) {
      addId(seed.documentId);
    }
    final docs = result.payload['documents'];
    if (docs is List) {
      for (final item in docs) {
        if (item is Map) addId(item['document_id']);
      }
    }
    final results = result.payload['results'];
    if (results is List) {
      for (final item in results) {
        if (item is Map) addId(item['document_id']);
      }
    }
    return List.unmodifiable(out);
  }

  /// Strips internal Dart-only keys (such as `_evidenceSeeds`) before serializing
  /// a tool result payload into JSON for an LLM tool-observation message.
  static Map<String, Object?> toWireJsonPayload(AgentToolResult result) {
    return {
      for (final entry in result.payload.entries)
        if (!entry.key.startsWith('_')) entry.key: entry.value,
    };
  }

  /// Validates that [rawName] is a plain basename free of path traversal (`..`),
  /// directory separators (`/`, `\`), Windows drive letters (`:`), and control bytes.
  static String validateSafeExportFilename(String rawName) => ToolExecutionContext.validateSafeExportFilename(rawName);

  /// Rejects path-traversal or shell-injection patterns passed as document/folder IDs.
  static String validateSafeIdentifier(String rawId, {required String fieldName, required String toolName}) =>
      ToolExecutionContext.validateSafeIdentifier(rawId, fieldName: fieldName, toolName: toolName);

  @override
  List<AgentToolDefinition> get registeredTools {
    final memoryEnabled = memoryRepository != null && memorySettingsReader().enabled;
    return [
      for (final def in allToolDefinitions)
        if (def.name == 'search_conversations')
          if (conversationRepository != null) def else ...[]
        else if (MemoryAndHistoryToolsHandler.memoryToolNames.contains(def.name))
          if (memoryEnabled) def else ...[]
        else if (KnowledgeToolsHandler.knowledgeToolNames.contains(def.name))
          if (knowledgeRepository != null) def else ...[]
        else
          def,
    ];
  }

  @override
  AgentToolDefinition? findTool(String toolName) {
    final name = toolName.trim();
    final def = _definitionsByName[name];
    if (def == null) return null;
    if (name == 'search_conversations' && conversationRepository == null) return null;
    if (MemoryAndHistoryToolsHandler.memoryToolNames.contains(name) && (memoryRepository == null || !memorySettingsReader().enabled)) {
      return null;
    }
    if (KnowledgeToolsHandler.knowledgeToolNames.contains(name) && knowledgeRepository == null) {
      return null;
    }
    return def;
  }

  @override
  Future<AgentToolResult> execute(AgentToolInvocation invocation, {ToolApprovalCallback? onApprovalRequired}) async {
    final name = invocation.toolName.trim();
    final definition = findTool(name);
    if (definition == null) {
      throw ToolPermissionDeniedException('Tool "$name" is not registered in FolioAgent\'s allow-listed tool registry.', toolName: name);
    }

    // Security validation BEFORE permission prompt for writeExport so malformed
    // traversal arguments are rejected immediately.
    if (name == 'export_summary') {
      ExportToolsHandler.validateExportArguments(invocation.arguments);
    } else if (name == 'export_structured_data') {
      ExportToolsHandler.validateStructuredExportArguments(invocation.arguments);
    }

    // Enforce permission model.
    if (definition.permissionLevel != ToolPermissionLevel.readOnly) {
      if (onApprovalRequired == null) {
        throw ToolPermissionDeniedException(
          'Tool "${definition.name}" requires explicit user approval (${definition.permissionLevel.name}) before execution.',
          toolName: definition.name,
        );
      }
      final approved = await onApprovalRequired(definition, invocation);
      if (!approved) {
        throw ToolPermissionDeniedException('User declined approval for "${definition.name}".', toolName: definition.name);
      }
    }

    return switch (name) {
      'search_documents' => _searchHandler.executeSearch(invocation, forcedMode: null),
      'search_by_keyword' => _searchHandler.executeSearch(invocation, forcedMode: SearchMode.keyword),
      'search_by_semantic_similarity' => _searchHandler.executeSearch(invocation, forcedMode: SearchMode.semantic),
      'get_document_metadata' => _documentInspectionHandler.executeGetDocumentMetadata(invocation),
      'get_document_content' => _documentInspectionHandler.executeGetDocumentContent(invocation),
      'get_relevant_chunks' => _documentInspectionHandler.executeGetRelevantChunks(invocation),
      'get_document_outline' => _documentInspectionHandler.executeGetDocumentOutline(invocation),
      'search_within_document' => _documentInspectionHandler.executeSearchWithinDocument(invocation),
      'list_indexed_folders' => _libraryHandler.executeListIndexedFolders(invocation),
      'list_documents' => _libraryHandler.executeListDocuments(invocation),
      'get_library_stats' => _libraryHandler.executeGetLibraryStats(invocation),
      'open_document' => _documentInspectionHandler.executeOpenDocument(invocation),
      'get_document_summary' => _documentInspectionHandler.executeGetDocumentSummary(invocation),
      'compare_documents' => _documentInspectionHandler.executeCompareDocuments(invocation),
      'export_summary' => _exportHandler.executeExportSummary(invocation),
      'export_structured_data' => _exportHandler.executeExportStructuredData(invocation),
      'search_conversations' => _memoryAndHistoryHandler.executeSearchConversations(invocation),
      'list_memories' => _memoryAndHistoryHandler.executeListMemories(invocation),
      'save_memory' => _memoryAndHistoryHandler.executeSaveMemory(invocation),
      'update_memory' => _memoryAndHistoryHandler.executeUpdateMemory(invocation),
      'delete_memory' => _memoryAndHistoryHandler.executeDeleteMemory(invocation),
      'search_annotations' => _knowledgeHandler.executeSearchAnnotations(invocation),
      'list_collections' => _knowledgeHandler.executeListCollections(invocation),
      'create_note' => _knowledgeHandler.executeCreateNote(invocation),
      _ => throw ToolPermissionDeniedException('Tool "$name" is not allow-listed.', toolName: name),
    };
  }

  /// Complete documented JSON input/output schemas for all allow-listed tools
  ///.
  static const List<AgentToolDefinition> allToolDefinitions = [
    ...SearchToolsHandler.toolDefinitions,
    ...DocumentInspectionToolsHandler.toolDefinitions,
    ...LibraryToolsHandler.toolDefinitions,
    ...ExportToolsHandler.toolDefinitions,
    ...MemoryAndHistoryToolsHandler.toolDefinitions,
    ...KnowledgeToolsHandler.toolDefinitions,
  ];
}
