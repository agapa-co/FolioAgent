import 'dart:convert';

import 'package:folio_agent/domain/ai/entities/chat_models.dart';
import 'package:folio_agent/domain/ai/contracts/i_tool_executor.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/search/entities/document_navigation_target.dart';
import 'package:folio_agent/domain/search/entities/search_hit.dart';
import 'package:folio_agent/domain/search/entities/search_mode.dart';
import 'package:folio_agent/domain/search/entities/search_query.dart';

/// Per-conversation scoped RAG retrieval settings.
///
/// Controls which indexed folders, file types, retrieval mode, and passage count
/// the AI agent searches when grounding answers in this conversation.
class ConversationRetrievalSettings {
  static const int defaultMaxChunks = 8;

  /// Restricts retrieval to these folder IDs. Empty set searches all enabled folders.
  final Set<String> folderIds;

  /// Restricts retrieval to lowercase extensions (`pdf`, `docx`, `md`, `txt`, `csv`, etc.).
  final Set<String> fileTypes;

  /// Restricts retrieval to documents belonging to these virtual collections.
  final Set<String> collectionIds;

  /// Restricts retrieval to documents carrying these hierarchical tags.
  final Set<String> tagIds;

  /// Preferred retrieval mode (`hybrid` automatically falls back to `keyword` offline
  /// if no local ONNX embedding model is installed).
  final SearchMode searchMode;

  /// Maximum grounded chunks assembled into context per turn (clamped `1..20`).
  final int maxChunks;

  /// Optional per-conversation reranker override (`null` inherits global Search Settings).
  final bool? enableReranker;

  const ConversationRetrievalSettings({
    this.folderIds = const {},
    this.fileTypes = const {},
    this.collectionIds = const {},
    this.tagIds = const {},
    this.searchMode = SearchMode.hybrid,
    this.maxChunks = defaultMaxChunks,
    this.enableReranker,
  });

  bool get hasCustomScope => folderIds.isNotEmpty || fileTypes.isNotEmpty || collectionIds.isNotEmpty || tagIds.isNotEmpty;

  SearchFilter toSearchFilter({int? limitOverride}) {
    return SearchFilter(
      folderIds: folderIds,
      fileTypes: fileTypes,
      collections: collectionIds,
      tags: tagIds,
      sortOrder: SearchSortOrder.relevance,
      limit: (limitOverride ?? maxChunks).clamp(1, 30),
    );
  }

  ConversationRetrievalSettings copyWith({
    Set<String>? folderIds,
    Set<String>? fileTypes,
    Set<String>? collectionIds,
    Set<String>? tagIds,
    SearchMode? searchMode,
    int? maxChunks,
    bool? enableReranker,
    bool clearEnableReranker = false,
  }) {
    return ConversationRetrievalSettings(
      folderIds: folderIds ?? this.folderIds,
      fileTypes: fileTypes ?? this.fileTypes,
      collectionIds: collectionIds ?? this.collectionIds,
      tagIds: tagIds ?? this.tagIds,
      searchMode: searchMode ?? this.searchMode,
      maxChunks: (maxChunks ?? this.maxChunks).clamp(1, 20),
      enableReranker: clearEnableReranker ? null : (enableReranker ?? this.enableReranker),
    );
  }

  Map<String, Object?> toJson() => {
    if (folderIds.isNotEmpty) 'folderIds': folderIds.toList()..sort(),
    if (fileTypes.isNotEmpty) 'fileTypes': fileTypes.toList()..sort(),
    if (collectionIds.isNotEmpty) 'collectionIds': collectionIds.toList()..sort(),
    if (tagIds.isNotEmpty) 'tagIds': tagIds.toList()..sort(),
    'searchMode': searchMode.storageKey,
    'maxChunks': maxChunks,
    if (enableReranker != null) 'enableReranker': enableReranker,
  };

  String toJsonString() => jsonEncode(toJson());

  static ConversationRetrievalSettings fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const ConversationRetrievalSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const ConversationRetrievalSettings();
      final folders = <String>{};
      final rawFolders = decoded['folderIds'];
      if (rawFolders is List) {
        for (final item in rawFolders) {
          final id = item?.toString().trim() ?? '';
          if (id.isNotEmpty) folders.add(id);
        }
      }
      final types = <String>{};
      final rawTypes = decoded['fileTypes'];
      if (rawTypes is List) {
        for (final item in rawTypes) {
          final ext = item?.toString().trim().toLowerCase() ?? '';
          if (ext.isNotEmpty) types.add(ext);
        }
      }
      final collections = <String>{};
      final rawCollections = decoded['collectionIds'];
      if (rawCollections is List) {
        for (final item in rawCollections) {
          final id = item?.toString().trim() ?? '';
          if (id.isNotEmpty) collections.add(id);
        }
      }
      final tags = <String>{};
      final rawTags = decoded['tagIds'];
      if (rawTags is List) {
        for (final item in rawTags) {
          final id = item?.toString().trim() ?? '';
          if (id.isNotEmpty) tags.add(id);
        }
      }
      final modeRaw = decoded['searchMode']?.toString();
      final maxChunks = ((decoded['maxChunks'] as num?)?.toInt() ?? defaultMaxChunks).clamp(1, 20);
      final reranker = decoded['enableReranker'] is bool ? decoded['enableReranker'] as bool : null;

      return ConversationRetrievalSettings(
        folderIds: Set.unmodifiable(folders),
        fileTypes: Set.unmodifiable(types),
        collectionIds: Set.unmodifiable(collections),
        tagIds: Set.unmodifiable(tags),
        searchMode: modeRaw == null ? SearchMode.hybrid : SearchMode.fromStorageKey(modeRaw),
        maxChunks: maxChunks,
        enableReranker: reranker,
      );
    } catch (_) {
      return const ConversationRetrievalSettings();
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ConversationRetrievalSettings) return false;
    return searchMode == other.searchMode &&
        maxChunks == other.maxChunks &&
        enableReranker == other.enableReranker &&
        folderIds.length == other.folderIds.length &&
        folderIds.containsAll(other.folderIds) &&
        fileTypes.length == other.fileTypes.length &&
        fileTypes.containsAll(other.fileTypes) &&
        collectionIds.length == other.collectionIds.length &&
        collectionIds.containsAll(other.collectionIds) &&
        tagIds.length == other.tagIds.length &&
        tagIds.containsAll(other.tagIds);
  }

  @override
  int get hashCode => Object.hash(
    searchMode,
    maxChunks,
    enableReranker,
    Object.hashAllUnordered(folderIds),
    Object.hashAllUnordered(fileTypes),
    Object.hashAllUnordered(collectionIds),
    Object.hashAllUnordered(tagIds),
  );
}

/// Transparent record of a controlled tool execution step within an assistant
/// turn, persisted on [AgentMessage] for collapsible
/// inspection across restarts.
class AgentToolActivityRecord {
  final String callId;
  final String toolName;
  final ToolPermissionLevel permissionLevel;

  /// Lifecycle status: `'running'`, `'awaiting_approval'`, `'completed'`, `'denied'`, or `'failed'`.
  final String status;
  final String summary;
  final bool succeeded;
  final int durationMs;
  final Map<String, Object?> arguments;
  final List<String> referencedSources;
  final Map<String, Object?> resultMeta;

  const AgentToolActivityRecord({
    required this.callId,
    required this.toolName,
    this.permissionLevel = ToolPermissionLevel.readOnly,
    required this.status,
    required this.summary,
    this.succeeded = true,
    this.durationMs = 0,
    this.arguments = const {},
    this.referencedSources = const [],
    this.resultMeta = const {},
  });

  Map<String, Object?> toJson() => {
    'callId': callId,
    'toolName': toolName,
    'permissionLevel': permissionLevel.name,
    'status': status,
    'summary': summary,
    'succeeded': succeeded,
    'durationMs': durationMs,
    if (arguments.isNotEmpty) 'arguments': arguments,
    if (referencedSources.isNotEmpty) 'referencedSources': referencedSources,
    if (resultMeta.isNotEmpty) 'resultMeta': resultMeta,
  };

  static AgentToolActivityRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final callId = raw['callId']?.toString() ?? '';
    final toolName = raw['toolName']?.toString() ?? '';
    if (toolName.isEmpty) return null;
    final permRaw = raw['permissionLevel']?.toString() ?? 'readOnly';
    var perm = ToolPermissionLevel.readOnly;
    for (final p in ToolPermissionLevel.values) {
      if (p.name == permRaw) {
        perm = p;
        break;
      }
    }
    final argsRaw = raw['arguments'];
    final args = argsRaw is Map ? argsRaw.map((k, v) => MapEntry(k.toString(), v)) : const <String, Object?>{};
    final sourcesRaw = raw['referencedSources'];
    final sources = <String>[
      if (sourcesRaw is List)
        for (final s in sourcesRaw)
          if (s != null && s.toString().trim().isNotEmpty) s.toString().trim(),
    ];
    final metaRaw = raw['resultMeta'];
    final resultMeta = metaRaw is Map ? metaRaw.map((k, v) => MapEntry(k.toString(), v)) : const <String, Object?>{};

    return AgentToolActivityRecord(
      callId: callId,
      toolName: toolName,
      permissionLevel: perm,
      status: raw['status']?.toString() ?? 'completed',
      summary: raw['summary']?.toString() ?? '',
      succeeded: raw['succeeded'] as bool? ?? true,
      durationMs: (raw['durationMs'] as num?)?.toInt() ?? 0,
      arguments: Map.unmodifiable(args),
      referencedSources: List.unmodifiable(sources),
      resultMeta: Map.unmodifiable(resultMeta),
    );
  }

  static String? listToJsonString(List<AgentToolActivityRecord> records) {
    if (records.isEmpty) return null;
    return jsonEncode([for (final r in records) r.toJson()]);
  }

  static List<AgentToolActivityRecord> listFromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return List.unmodifiable([for (final item in decoded) ?fromJson(item)]);
    } catch (_) {
      return const [];
    }
  }
}

/// Persisted AI conversation metadata (`AgentConversations` table).
class AgentConversation {
  final String id;
  final String title;
  final String? providerId;
  final String? modelId;
  final AgentMode agentMode;
  final ConversationRetrievalSettings retrievalSettings;
  final DateTime? contextClearedAt;

  /// Persisted rolling summary of older conversation turns that have aged out
  /// of the active context window.
  final String? memorySummary;
  final DateTime? memorySummaryUpdatedAt;
  final int? memorySummaryUpToSequence;

  /// Whether this conversation is pinned to the top of the sidebar.
  final bool isPinned;

  final DateTime createdAt;
  final DateTime updatedAt;

  const AgentConversation({
    required this.id,
    required this.title,
    this.providerId,
    this.modelId,
    this.agentMode = AgentMode.hybrid,
    this.retrievalSettings = const ConversationRetrievalSettings(),
    this.contextClearedAt,
    this.memorySummary,
    this.memorySummaryUpdatedAt,
    this.memorySummaryUpToSequence,
    this.isPinned = false,
    required this.createdAt,
    required this.updatedAt,
  });

  AgentConversation copyWith({
    String? id,
    String? title,
    String? providerId,
    bool clearProviderId = false,
    String? modelId,
    bool clearModelId = false,
    AgentMode? agentMode,
    ConversationRetrievalSettings? retrievalSettings,
    DateTime? contextClearedAt,
    bool clearContextClearedAt = false,
    String? memorySummary,
    bool clearMemorySummary = false,
    DateTime? memorySummaryUpdatedAt,
    int? memorySummaryUpToSequence,
    bool? isPinned,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return AgentConversation(
      id: id ?? this.id,
      title: title ?? this.title,
      providerId: clearProviderId ? null : (providerId ?? this.providerId),
      modelId: clearModelId ? null : (modelId ?? this.modelId),
      agentMode: agentMode ?? this.agentMode,
      retrievalSettings: retrievalSettings ?? this.retrievalSettings,
      contextClearedAt: clearContextClearedAt ? null : (contextClearedAt ?? this.contextClearedAt),
      memorySummary: clearMemorySummary ? null : (memorySummary ?? this.memorySummary),
      memorySummaryUpdatedAt: clearMemorySummary ? null : (memorySummaryUpdatedAt ?? this.memorySummaryUpdatedAt),
      memorySummaryUpToSequence: clearMemorySummary ? null : (memorySummaryUpToSequence ?? this.memorySummaryUpToSequence),
      isPinned: isPinned ?? this.isPinned,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Persisted source citation linking an [AgentMessage] to an exact indexed
/// document and chunk (`AgentCitations` table).
class AgentCitation {
  final String id;
  final String messageId;
  final String documentId;
  final String chunkId;
  final int citationOrder;

  /// Optional hydrated display & viewer-navigation metadata joined from
  /// `IndexedDocuments`, `DocumentChunks`, and `IndexedFolders`.
  final String? fileName;
  final String? folderName;
  final String? mimeType;
  final DocumentLocator? locator;
  final String? heading;
  final String? excerpt;
  final SourceAnchor? anchor;

  const AgentCitation({
    required this.id,
    required this.messageId,
    required this.documentId,
    required this.chunkId,
    required this.citationOrder,
    this.fileName,
    this.folderName,
    this.mimeType,
    this.locator,
    this.heading,
    this.excerpt,
    this.anchor,
  });

  String get displayFileName => (fileName != null && fileName!.trim().isNotEmpty) ? fileName! : 'Document $documentId';

  String get locationLabel {
    final anchorLabel = anchor?.displayLabel;
    if (anchorLabel != null && anchorLabel.isNotEmpty && anchorLabel != 'Filename match') {
      return anchorLabel;
    }
    if (heading != null && heading!.trim().isNotEmpty) {
      return heading!.trim();
    }
    return anchorLabel ?? 'Source';
  }

  /// Builds an exact internal viewer jump target for this cited chunk.
  DocumentNavigationTarget toNavigationTarget({String? highlightQuery}) {
    final effectiveAnchor = anchor ?? SourceAnchor(heading: heading);
    return DocumentNavigationTarget.fromSourceAnchor(
      documentId: documentId,
      anchor: effectiveAnchor,
      heading: heading,
      highlightQuery: highlightQuery,
    );
  }
}

/// Persisted message turn inside an [AgentConversation] (`AgentMessages` table).
class AgentMessage {
  final String id;
  final String conversationId;
  final ChatMessageRole role;
  final String content;
  final DateTime createdAt;

  /// Monotonic per-conversation ordering sequence number ensuring
  /// deterministic ordering even when two messages share the same SQLite second.
  final int sequenceNumber;

  /// Optional parent message ID enabling conversation branching on edit/regenerate.
  final String? parentMessageId;

  /// Optional human-readable branch label.
  final String? branchLabel;

  final TokenUsage? tokenUsage;
  final bool isError;
  final List<AgentCitation> citations;
  final List<AgentToolActivityRecord> toolActivities;

  const AgentMessage({
    required this.id,
    required this.conversationId,
    required this.role,
    required this.content,
    required this.createdAt,
    this.sequenceNumber = 0,
    this.parentMessageId,
    this.branchLabel,
    this.tokenUsage,
    this.isError = false,
    this.citations = const [],
    this.toolActivities = const [],
  });

  AgentMessage copyWith({
    String? id,
    String? conversationId,
    ChatMessageRole? role,
    String? content,
    DateTime? createdAt,
    int? sequenceNumber,
    String? parentMessageId,
    bool clearParentMessageId = false,
    String? branchLabel,
    bool clearBranchLabel = false,
    TokenUsage? tokenUsage,
    bool clearTokenUsage = false,
    bool? isError,
    List<AgentCitation>? citations,
    List<AgentToolActivityRecord>? toolActivities,
  }) {
    return AgentMessage(
      id: id ?? this.id,
      conversationId: conversationId ?? this.conversationId,
      role: role ?? this.role,
      content: content ?? this.content,
      createdAt: createdAt ?? this.createdAt,
      sequenceNumber: sequenceNumber ?? this.sequenceNumber,
      parentMessageId: clearParentMessageId ? null : (parentMessageId ?? this.parentMessageId),
      branchLabel: clearBranchLabel ? null : (branchLabel ?? this.branchLabel),
      tokenUsage: clearTokenUsage ? null : (tokenUsage ?? this.tokenUsage),
      isError: isError ?? this.isError,
      citations: citations ?? this.citations,
      toolActivities: toolActivities ?? this.toolActivities,
    );
  }
}

/// Cross-conversation message match returned by [IConversationRepository.searchMessagesAcrossConversations].
class ConversationSearchMatch {
  final String conversationId;
  final String conversationTitle;
  final String messageId;
  final ChatMessageRole role;
  final String content;
  final DateTime createdAt;

  const ConversationSearchMatch({
    required this.conversationId,
    required this.conversationTitle,
    required this.messageId,
    required this.role,
    required this.content,
    required this.createdAt,
  });
}
