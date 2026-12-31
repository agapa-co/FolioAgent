import 'dart:convert';

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/platform/i_background_job_runner.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/domain/search/entities/saved_search.dart';
import 'package:folio_agent/domain/search/entities/search_mode.dart';
import 'package:folio_agent/domain/search/entities/search_query.dart';

/// Pure-Dart versioned JSON backup schema for FolioAgent.
///
/// Explicitly **excludes plaintext API keys, OS keyring secrets, and sync private keys**:
/// every external or secret-bearing provider records `requiresApiKeyReentry: true`
/// with zero secret material so restoring prompts the user to re-enter keys.
class AppBackupArchive {
  static const int currentSchemaVersion = 2;
  static const String expectedAppId = 'FolioAgent';
  static const int maxBackupJsonBytes = 25 * 1024 * 1024; // 25 MB safety limit.

  final int schemaVersion;
  final String appId;
  final DateTime exportedAt;
  final bool secretsExcluded;
  final AppBackupSettings settings;
  final List<FolderBackupEntry> folders;
  final List<ProviderBackupEntry> providers;
  final List<ConversationBackupEntry> conversations;
  final List<AgentMemoryEntry> memories;
  final List<SavedSearchBackupEntry> savedSearches;
  final List<TagBackupEntry> tags;
  final List<CollectionBackupEntry> collections;
  final List<CustomAgentWorkflow> customWorkflows;

  const AppBackupArchive({
    this.schemaVersion = currentSchemaVersion,
    this.appId = expectedAppId,
    required this.exportedAt,
    this.secretsExcluded = true,
    required this.settings,
    this.folders = const [],
    this.providers = const [],
    this.conversations = const [],
    this.memories = const [],
    this.savedSearches = const [],
    this.tags = const [],
    this.collections = const [],
    this.customWorkflows = const [],
  });

  int get totalExclusions => folders.fold<int>(0, (sum, f) => sum + f.exclusions.length);

  int get totalMessages => conversations.fold<int>(0, (sum, c) => sum + c.messages.length);

  List<String> get providerNamesRequiringApiKeys => [
    for (final p in providers)
      if (p.requiresApiKeyReentry) p.name,
  ];

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'app': appId,
    'exportedAt': exportedAt.toUtc().toIso8601String(),
    'secretsExcluded': true,
    'settings': settings.toJson(),
    'folders': [for (final f in folders) f.toJson()],
    'providers': [for (final p in providers) p.toJson()],
    'conversations': [for (final c in conversations) c.toJson()],
    if (memories.isNotEmpty) 'memories': [for (final m in memories) m.toJson()],
    if (savedSearches.isNotEmpty) 'savedSearches': [for (final s in savedSearches) s.toJson()],
    if (tags.isNotEmpty) 'tags': [for (final t in tags) t.toJson()],
    if (collections.isNotEmpty) 'collections': [for (final c in collections) c.toJson()],
    if (customWorkflows.isNotEmpty) 'customWorkflows': [for (final w in customWorkflows) w.toJson()],
  };

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  static AppBackupArchive parseJsonString(String rawJson) {
    if (rawJson.length > maxBackupJsonBytes) {
      throw const UserFacingException('Backup file exceeds the 25 MB safety limit.');
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (e) {
      throw UserFacingException('Invalid backup JSON file: ${e.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const UserFacingException('Backup file must contain a JSON object.');
    }

    final app = decoded['app']?.toString();
    if (app != expectedAppId) {
      throw const UserFacingException('This JSON file is not a valid FolioAgent configuration backup.');
    }

    final rawVersion = decoded['schemaVersion'];
    final version = rawVersion is int ? rawVersion : int.tryParse('$rawVersion') ?? 0;
    if (version < 1 || version > currentSchemaVersion) {
      throw UserFacingException('Unsupported FolioAgent backup version ($version). Update FolioAgent to restore this archive.');
    }

    final exportedAt = DateTime.tryParse(decoded['exportedAt']?.toString() ?? '')?.toUtc() ?? DateTime.now().toUtc();
    final settingsMap = decoded['settings'] is Map<String, dynamic>
        ? decoded['settings'] as Map<String, dynamic>
        : const <String, dynamic>{};

    final rawFolders = decoded['folders'] is List ? decoded['folders'] as List : const [];
    final rawProviders = decoded['providers'] is List ? decoded['providers'] as List : const [];
    final rawConversations = decoded['conversations'] is List ? decoded['conversations'] as List : const [];
    final rawMemories = decoded['memories'] is List ? decoded['memories'] as List : const [];
    final rawSavedSearches = decoded['savedSearches'] is List ? decoded['savedSearches'] as List : const [];
    final rawTags = decoded['tags'] is List ? decoded['tags'] as List : const [];
    final rawCollections = decoded['collections'] is List ? decoded['collections'] as List : const [];
    final rawWorkflows = decoded['customWorkflows'] is List ? decoded['customWorkflows'] as List : const [];

    return AppBackupArchive(
      schemaVersion: version,
      appId: expectedAppId,
      exportedAt: exportedAt,
      secretsExcluded: true,
      settings: AppBackupSettings.fromJson(settingsMap),
      folders: [
        for (final item in rawFolders)
          if (item is Map<String, dynamic>) FolderBackupEntry.fromJson(item),
      ],
      providers: [
        for (final item in rawProviders)
          if (item is Map<String, dynamic>) ProviderBackupEntry.fromJson(item),
      ],
      conversations: [
        for (final item in rawConversations)
          if (item is Map<String, dynamic>) ConversationBackupEntry.fromJson(item),
      ],
      memories: [
        for (final item in rawMemories)
          if (item is Map) ?AgentMemoryEntry.fromJson(item),
      ],
      savedSearches: [
        for (final item in rawSavedSearches)
          if (item is Map<String, dynamic>) SavedSearchBackupEntry.fromJson(item),
      ],
      tags: [
        for (final item in rawTags)
          if (item is Map<String, dynamic>) TagBackupEntry.fromJson(item),
      ],
      collections: [
        for (final item in rawCollections)
          if (item is Map<String, dynamic>) CollectionBackupEntry.fromJson(item),
      ],
      customWorkflows: [
        for (final item in rawWorkflows)
          if (item is Map<String, dynamic>) ?CustomAgentWorkflow.fromJson(item),
      ],
    );
  }
}

/// Persisted user settings snapshot inside [AppBackupArchive].
class AppBackupSettings {
  final String themeMode;
  final bool animationsEnabled;
  final SearchRankingConfig searchConfig;
  final OcrConfig ocrConfig;
  final BackgroundSyncSettings backgroundSync;
  final MemorySettings memorySettings;

  const AppBackupSettings({
    this.themeMode = 'system',
    this.animationsEnabled = true,
    this.searchConfig = const SearchRankingConfig(),
    this.ocrConfig = const OcrConfig(),
    this.backgroundSync = const BackgroundSyncSettings(),
    this.memorySettings = const MemorySettings(),
  });

  Map<String, dynamic> toJson() => {
    'themeMode': themeMode,
    'animationsEnabled': animationsEnabled,
    'search': {
      'preferredMode': searchConfig.preferredMode.storageKey,
      'profile': searchConfig.profile.storageKey,
      'semanticWeight': searchConfig.clampedSemanticWeight,
      'enableReranker': searchConfig.enableReranker,
    },
    'ocr': {
      'enabled': ocrConfig.enabled,
      'autoOcrScannedPdfs': ocrConfig.autoOcrScannedPdfs,
      'ocrEmbeddedImages': ocrConfig.ocrEmbeddedImages,
      'enginePreference': ocrConfig.enginePreference.storageKey,
      'languages': ocrConfig.effectiveLanguages,
    },
    'backgroundSync': backgroundSync.toJson(),
    'memory': memorySettings.toJson(),
  };

  factory AppBackupSettings.fromJson(Map<String, dynamic> json) {
    final searchMap = json['search'] is Map<String, dynamic> ? json['search'] as Map<String, dynamic> : const <String, dynamic>{};
    final ocrMap = json['ocr'] is Map<String, dynamic> ? json['ocr'] as Map<String, dynamic> : const <String, dynamic>{};
    final syncMap = json['backgroundSync'] is Map<String, dynamic>
        ? json['backgroundSync'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final memoryMap = json['memory'] is Map<String, dynamic> ? json['memory'] as Map<String, dynamic> : const <String, dynamic>{};

    final rawWeight = searchMap['semanticWeight'];
    final semanticWeight = rawWeight is num ? rawWeight.toDouble().clamp(0.0, 1.0) : 0.55;
    final rawLangs = ocrMap['languages'] is List ? [for (final l in ocrMap['languages'] as List) l.toString()] : const ['eng'];

    final themeRaw = json['themeMode']?.toString() ?? 'system';
    final normalizedTheme = (themeRaw == 'light' || themeRaw == 'dark' || themeRaw == 'system') ? themeRaw : 'system';

    return AppBackupSettings(
      themeMode: normalizedTheme,
      animationsEnabled: json['animationsEnabled'] is bool ? json['animationsEnabled'] as bool : true,
      searchConfig: SearchRankingConfig(
        preferredMode: SearchMode.fromStorageKey(searchMap['preferredMode']?.toString()),
        profile: SearchPerformanceProfile.fromStorageKey(searchMap['profile']?.toString()),
        semanticWeight: semanticWeight,
        enableReranker: searchMap['enableReranker'] is bool ? searchMap['enableReranker'] as bool : false,
      ),
      ocrConfig: OcrConfig(
        enabled: ocrMap['enabled'] is bool ? ocrMap['enabled'] as bool : true,
        autoOcrScannedPdfs: ocrMap['autoOcrScannedPdfs'] is bool ? ocrMap['autoOcrScannedPdfs'] as bool : true,
        ocrEmbeddedImages: ocrMap['ocrEmbeddedImages'] is bool ? ocrMap['ocrEmbeddedImages'] as bool : true,
        enginePreference: OcrEnginePreference.fromStorageKey(ocrMap['enginePreference']?.toString()),
        languages: rawLangs.isEmpty ? const ['eng'] : rawLangs,
      ),
      backgroundSync: BackgroundSyncSettings.fromJson(syncMap),
      memorySettings: MemorySettings.fromJson(memoryMap),
    );
  }
}

class FolderExclusionBackup {
  final String pattern;
  final bool isDirectory;

  const FolderExclusionBackup({required this.pattern, this.isDirectory = false});

  Map<String, dynamic> toJson() => {'pattern': pattern, 'isDirectory': isDirectory};

  factory FolderExclusionBackup.fromJson(Map<String, dynamic> json) {
    return FolderExclusionBackup(
      pattern: json['pattern']?.toString().trim() ?? '',
      isDirectory: json['isDirectory'] is bool ? json['isDirectory'] as bool : false,
    );
  }
}

class FolderBackupEntry {
  final String displayName;
  final DocumentLocator locator;
  final bool enabled;
  final List<FolderExclusionBackup> exclusions;

  const FolderBackupEntry({required this.displayName, required this.locator, this.enabled = true, this.exclusions = const []});

  Map<String, dynamic> toJson() => {
    'displayName': displayName,
    'locator': locator.rawValue,
    'locatorKind': locator.kind.name,
    if (locator.rootTreeUri != null) 'rootTreeUri': locator.rootTreeUri,
    'enabled': enabled,
    'exclusions': [for (final e in exclusions) e.toJson()],
  };

  factory FolderBackupEntry.fromJson(Map<String, dynamic> json) {
    final rawLoc = json['locator']?.toString().trim() ?? '';
    final kindRaw = json['locatorKind']?.toString().trim() ?? DocumentLocatorKind.nativePath.name;
    final kind = DocumentLocatorKind.values.firstWhere((k) => k.name == kindRaw, orElse: () => DocumentLocatorKind.nativePath);
    final locator = DocumentLocator(kind: kind, rawValue: rawLoc, rootTreeUri: json['rootTreeUri']?.toString());
    final rawExcl = json['exclusions'] is List ? json['exclusions'] as List : const [];

    return FolderBackupEntry(
      displayName: json['displayName']?.toString().trim() ?? locator.displayLabel,
      locator: locator,
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
      exclusions: [
        for (final e in rawExcl)
          if (e is Map<String, dynamic> && (e['pattern']?.toString().trim().isNotEmpty ?? false)) FolderExclusionBackup.fromJson(e),
      ],
    );
  }
}

/// Sanitized AI provider metadata entry (**zero plaintext secrets or key references**).
class ProviderBackupEntry {
  final String id;
  final AiProviderType providerType;
  final String name;
  final String endpoint;
  final String modelIdentifier;
  final ProviderSettings settings;
  final bool enabled;
  final bool isDefault;
  final bool requiresApiKeyReentry;

  const ProviderBackupEntry({
    required this.id,
    required this.providerType,
    required this.name,
    required this.endpoint,
    required this.modelIdentifier,
    this.settings = const ProviderSettings(),
    this.enabled = false,
    this.isDefault = false,
    this.requiresApiKeyReentry = false,
  });

  /// Strips sensitive custom headers (Authorization, API keys, tokens) and
  /// external consent records so secrets never leak and consent is re-confirmed cleanly.
  static Map<String, String> sanitizeHeaders(Map<String, String> headers) {
    final safe = <String, String>{};
    for (final entry in headers.entries) {
      final lower = entry.key.toLowerCase();
      if (lower.contains('auth') || lower.contains('key') || lower.contains('token') || lower.contains('secret') || lower == 'cookie') {
        continue;
      }
      safe[entry.key] = entry.value;
    }
    return safe;
  }

  Map<String, dynamic> toJson() {
    final safeSettings = ProviderSettings(
      timeoutSeconds: settings.timeoutSeconds,
      maxOutputTokens: settings.maxOutputTokens,
      contextLength: settings.contextLength,
      temperature: settings.temperature,
      streamingEnabled: settings.streamingEnabled,
      customHeaders: sanitizeHeaders(settings.customHeaders),
      // Deliberately omit `consent` so external providers require fresh confirmation on restore.
    );
    return {
      'id': id,
      'providerType': providerType.storageKey,
      'name': name,
      'endpoint': endpoint,
      'modelIdentifier': modelIdentifier,
      'settings': safeSettings.toJson(),
      'enabled': providerType.isExternal ? false : enabled,
      'isDefault': isDefault,
      'requiresApiKeyReentry': requiresApiKeyReentry,
    };
  }

  factory ProviderBackupEntry.fromJson(Map<String, dynamic> json) {
    final type = AiProviderType.fromStorageKey(json['providerType']?.toString() ?? '');
    final rawSettings = json['settings'] is Map<String, dynamic> ? json['settings'] as Map<String, dynamic> : const <String, dynamic>{};
    final parsedSettings = ProviderSettings.fromJsonString(jsonEncode(rawSettings));
    final sanitizedSettings = ProviderSettings(
      timeoutSeconds: parsedSettings.timeoutSeconds,
      maxOutputTokens: parsedSettings.maxOutputTokens,
      contextLength: parsedSettings.contextLength,
      temperature: parsedSettings.temperature,
      streamingEnabled: parsedSettings.streamingEnabled,
      customHeaders: sanitizeHeaders(parsedSettings.customHeaders),
    );
    return ProviderBackupEntry(
      id: json['id']?.toString() ?? '',
      providerType: type,
      name: json['name']?.toString().trim() ?? type.displayName,
      endpoint: json['endpoint']?.toString().trim() ?? '',
      modelIdentifier: json['modelIdentifier']?.toString().trim() ?? '',
      settings: sanitizedSettings,
      enabled: type.isExternal ? false : (json['enabled'] is bool ? json['enabled'] as bool : false),
      isDefault: json['isDefault'] is bool ? json['isDefault'] as bool : false,
      requiresApiKeyReentry: json['requiresApiKeyReentry'] is bool ? json['requiresApiKeyReentry'] as bool : type.isExternal,
    );
  }
}

class MessageBackupEntry {
  final String id;
  final ChatMessageRole role;
  final String content;
  final DateTime createdAt;
  final int sequenceNumber;
  final String? parentMessageId;
  final String? branchLabel;
  final TokenUsage? tokenUsage;
  final List<AgentToolActivityRecord> toolActivities;
  final bool isError;

  const MessageBackupEntry({
    required this.id,
    required this.role,
    required this.content,
    required this.createdAt,
    this.sequenceNumber = 0,
    this.parentMessageId,
    this.branchLabel,
    this.tokenUsage,
    this.toolActivities = const [],
    this.isError = false,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'role': role.storageKey,
    'content': content,
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (sequenceNumber > 0) 'sequenceNumber': sequenceNumber,
    if (parentMessageId != null) 'parentMessageId': parentMessageId,
    if (branchLabel != null) 'branchLabel': branchLabel,
    if (tokenUsage != null) 'tokenUsage': tokenUsage!.toJson(),
    if (toolActivities.isNotEmpty) 'toolActivities': [for (final t in toolActivities) t.toJson()],
    if (isError) 'isError': true,
  };

  factory MessageBackupEntry.fromJson(Map<String, dynamic> json) {
    final tokenMap = json['tokenUsage'] is Map<String, dynamic> ? json['tokenUsage'] as Map<String, dynamic> : null;
    final rawActivities = json['toolActivities'] is List ? json['toolActivities'] as List : const [];
    return MessageBackupEntry(
      id: json['id']?.toString() ?? '',
      role: ChatMessageRole.fromStorageKey(json['role']?.toString() ?? ''),
      content: json['content']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '')?.toUtc() ?? DateTime.now().toUtc(),
      sequenceNumber: (json['sequenceNumber'] as num?)?.toInt() ?? 0,
      parentMessageId: json['parentMessageId']?.toString(),
      branchLabel: json['branchLabel']?.toString(),
      tokenUsage: tokenMap == null ? null : TokenUsage.fromJsonString(jsonEncode(tokenMap)),
      toolActivities: rawActivities.isEmpty ? const [] : AgentToolActivityRecord.listFromJsonString(jsonEncode(rawActivities)),
      isError: json['isError'] is bool ? json['isError'] as bool : false,
    );
  }
}

class ConversationBackupEntry {
  final String id;
  final String title;
  final String? providerId;
  final String? modelId;
  final AgentMode agentMode;
  final ConversationRetrievalSettings retrievalSettings;
  final DateTime? contextClearedAt;
  final String? memorySummary;
  final DateTime? memorySummaryUpdatedAt;
  final int? memorySummaryUpToSequence;
  final bool isPinned;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<MessageBackupEntry> messages;

  const ConversationBackupEntry({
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
    this.messages = const [],
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    if (providerId != null) 'providerId': providerId,
    if (modelId != null) 'modelId': modelId,
    'agentMode': agentMode.storageKey,
    'retrievalSettings': retrievalSettings.toJson(),
    if (contextClearedAt != null) 'contextClearedAt': contextClearedAt!.toUtc().toIso8601String(),
    if (memorySummary != null) 'memorySummary': memorySummary,
    if (memorySummaryUpdatedAt != null) 'memorySummaryUpdatedAt': memorySummaryUpdatedAt!.toUtc().toIso8601String(),
    if (memorySummaryUpToSequence != null) 'memorySummaryUpToSequence': memorySummaryUpToSequence,
    if (isPinned) 'isPinned': true,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'messages': [for (final m in messages) m.toJson()],
  };

  factory ConversationBackupEntry.fromJson(Map<String, dynamic> json) {
    final rawRetrieval = json['retrievalSettings'] is Map<String, dynamic> ? json['retrievalSettings'] as Map<String, dynamic> : null;
    final rawMessages = json['messages'] is List ? json['messages'] as List : const [];
    final now = DateTime.now().toUtc();
    return ConversationBackupEntry(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString().trim() ?? 'Restored conversation',
      providerId: json['providerId']?.toString(),
      modelId: json['modelId']?.toString(),
      agentMode: AgentMode.fromStorageKey(json['agentMode']?.toString() ?? ''),
      retrievalSettings: rawRetrieval == null
          ? const ConversationRetrievalSettings()
          : ConversationRetrievalSettings.fromJsonString(jsonEncode(rawRetrieval)),
      contextClearedAt: DateTime.tryParse(json['contextClearedAt']?.toString() ?? '')?.toUtc(),
      memorySummary: json['memorySummary']?.toString(),
      memorySummaryUpdatedAt: DateTime.tryParse(json['memorySummaryUpdatedAt']?.toString() ?? '')?.toUtc(),
      memorySummaryUpToSequence: (json['memorySummaryUpToSequence'] as num?)?.toInt(),
      isPinned: json['isPinned'] is bool ? json['isPinned'] as bool : false,
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '')?.toUtc() ?? now,
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? '')?.toUtc() ?? now,
      messages: [
        for (final m in rawMessages)
          if (m is Map<String, dynamic>) MessageBackupEntry.fromJson(m),
      ],
    );
  }
}

class SavedSearchBackupEntry {
  final String id;
  final String name;
  final String rawQuery;
  final SearchFilter filter;
  final SearchMode mode;

  const SavedSearchBackupEntry({
    required this.id,
    required this.name,
    required this.rawQuery,
    this.filter = const SearchFilter(),
    this.mode = SearchMode.hybrid,
  });

  factory SavedSearchBackupEntry.fromDomain(SavedSearch search) =>
      SavedSearchBackupEntry(id: search.id, name: search.name, rawQuery: search.rawQuery, filter: search.filter, mode: search.mode);

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'rawQuery': rawQuery, 'filter': filter.toJson(), 'mode': mode.storageKey};

  factory SavedSearchBackupEntry.fromJson(Map<String, dynamic> json) {
    final filterMap = json['filter'] is Map<String, dynamic> ? json['filter'] as Map<String, dynamic> : const <String, dynamic>{};
    return SavedSearchBackupEntry(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString().trim() ?? 'Saved Search',
      rawQuery: json['rawQuery']?.toString() ?? '',
      filter: SearchFilter.fromJson(filterMap),
      mode: SearchMode.fromStorageKey(json['mode']?.toString()),
    );
  }
}

class TagBackupEntry {
  final String id;
  final String name;
  final String? parentId;
  final TagColorToken colorToken;

  const TagBackupEntry({required this.id, required this.name, this.parentId, this.colorToken = TagColorToken.neutral});

  factory TagBackupEntry.fromDomain(KnowledgeTag tag) =>
      TagBackupEntry(id: tag.id, name: tag.name, parentId: tag.parentId, colorToken: tag.colorToken);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (parentId != null) 'parentId': parentId,
    'colorToken': colorToken.storageKey,
  };

  factory TagBackupEntry.fromJson(Map<String, dynamic> json) => TagBackupEntry(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString().trim() ?? '',
    parentId: json['parentId']?.toString(),
    colorToken: TagColorToken.fromStorageKey(json['colorToken']?.toString()),
  );
}

class CollectionBackupEntry {
  final String id;
  final String name;
  final String description;

  const CollectionBackupEntry({required this.id, required this.name, this.description = ''});

  factory CollectionBackupEntry.fromDomain(DocumentCollection col) =>
      CollectionBackupEntry(id: col.id, name: col.name, description: col.description);

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'description': description};

  factory CollectionBackupEntry.fromJson(Map<String, dynamic> json) => CollectionBackupEntry(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString().trim() ?? '',
    description: json['description']?.toString() ?? '',
  );
}

/// Summary returned after restoring a backup archive.
class AppBackupRestoreSummary {
  final int foldersRestored;
  final int exclusionsRestored;
  final int providersRestored;
  final int conversationsRestored;
  final int messagesRestored;
  final int memoriesRestored;
  final int savedSearchesRestored;
  final int tagsRestored;
  final int collectionsRestored;
  final int customWorkflowsRestored;

  /// Names of restored providers whose API keys were excluded from the archive
  /// and must be re-entered by the user in Settings.
  final List<String> providersNeedingApiKeys;

  const AppBackupRestoreSummary({
    required this.foldersRestored,
    required this.exclusionsRestored,
    required this.providersRestored,
    required this.conversationsRestored,
    required this.messagesRestored,
    this.memoriesRestored = 0,
    this.savedSearchesRestored = 0,
    this.tagsRestored = 0,
    this.collectionsRestored = 0,
    this.customWorkflowsRestored = 0,
    this.providersNeedingApiKeys = const [],
  });
}
