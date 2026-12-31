import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/app_backup.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/search/entities/saved_search.dart';
import 'package:uuid/uuid.dart';

/// Pure-Dart configuration, folder, provider-metadata, knowledge taxonomy,
/// workflow preset, and conversation-history backup & restore engine.
///
/// **Security invariant:** Never accesses [ISecureStorage] and never serializes
/// plaintext API keys, auth headers, keyring references, or sync private keys into
/// the backup JSON. Restored external providers default to `enabled: false` and report
/// their names in [AppBackupRestoreSummary.providersNeedingApiKeys] so the UI prompts
/// the user to re-enter secrets and re-confirm external privacy consent.
class AppBackupService {
  final IFolderRepository _folderRepository;
  final IProviderRepository _providerRepository;
  final IConversationRepository _conversationRepository;
  final IMemoryRepository? _memoryRepository;
  final ISavedSearchRepository? _savedSearchRepository;
  final IKnowledgeRepository? _knowledgeRepository;
  final ICustomWorkflowRepository? _customWorkflowRepository;
  final Uuid _uuid;

  const AppBackupService({
    required IFolderRepository folderRepository,
    required IProviderRepository providerRepository,
    required IConversationRepository conversationRepository,
    IMemoryRepository? memoryRepository,
    ISavedSearchRepository? savedSearchRepository,
    IKnowledgeRepository? knowledgeRepository,
    ICustomWorkflowRepository? customWorkflowRepository,
    Uuid uuid = const Uuid(),
  }) : _folderRepository = folderRepository,
       _providerRepository = providerRepository,
       _conversationRepository = conversationRepository,
       _memoryRepository = memoryRepository,
       _savedSearchRepository = savedSearchRepository,
       _knowledgeRepository = knowledgeRepository,
       _customWorkflowRepository = customWorkflowRepository,
       _uuid = uuid;

  /// Builds a complete secret-free [AppBackupArchive] from current app settings
  /// and persisted repositories.
  Future<AppBackupArchive> createArchive({required AppBackupSettings settings}) async {
    final folders = await _folderRepository.getFolders();
    final providers = await _providerRepository.getProviders();
    final conversations = await _conversationRepository.getConversations();
    final memories = _memoryRepository != null ? await _memoryRepository.getMemories() : const <AgentMemoryEntry>[];
    final savedSearches = _savedSearchRepository != null ? await _savedSearchRepository.getSavedSearches() : const <SavedSearch>[];
    final tags = _knowledgeRepository != null ? await _knowledgeRepository.getTags() : const <KnowledgeTag>[];
    final collections = _knowledgeRepository != null ? await _knowledgeRepository.getCollections() : const <DocumentCollection>[];
    final customWorkflows = _customWorkflowRepository != null
        ? await _customWorkflowRepository.getWorkflows()
        : const <CustomAgentWorkflow>[];

    final conversationBackups = <ConversationBackupEntry>[];
    for (final conv in conversations) {
      final messages = await _conversationRepository.getMessages(conv.id);
      conversationBackups.add(
        ConversationBackupEntry(
          id: conv.id,
          title: conv.title,
          providerId: conv.providerId,
          modelId: conv.modelId,
          agentMode: conv.agentMode,
          retrievalSettings: conv.retrievalSettings,
          contextClearedAt: conv.contextClearedAt,
          memorySummary: conv.memorySummary,
          memorySummaryUpdatedAt: conv.memorySummaryUpdatedAt,
          memorySummaryUpToSequence: conv.memorySummaryUpToSequence,
          isPinned: conv.isPinned,
          createdAt: conv.createdAt,
          updatedAt: conv.updatedAt,
          messages: [
            for (final m in messages)
              MessageBackupEntry(
                id: m.id,
                role: m.role,
                content: m.content,
                createdAt: m.createdAt,
                sequenceNumber: m.sequenceNumber,
                parentMessageId: m.parentMessageId,
                branchLabel: m.branchLabel,
                tokenUsage: m.tokenUsage,
                toolActivities: m.toolActivities,
                isError: m.isError,
              ),
          ],
        ),
      );
    }

    return AppBackupArchive(
      exportedAt: DateTime.now().toUtc(),
      secretsExcluded: true,
      settings: settings,
      folders: [
        for (final folder in folders)
          FolderBackupEntry(
            displayName: folder.displayName,
            locator: folder.locator,
            enabled: folder.enabled,
            exclusions: [for (final ex in folder.exclusions) FolderExclusionBackup(pattern: ex.pattern, isDirectory: ex.isDirectory)],
          ),
      ],
      providers: [
        for (final provider in providers)
          if (!provider.isInAppLocal)
            ProviderBackupEntry(
              id: provider.id,
              providerType: provider.providerType,
              name: provider.name,
              endpoint: provider.endpoint,
              modelIdentifier: provider.modelIdentifier,
              settings: provider.settings,
              enabled: provider.isExternal ? false : provider.enabled,
              isDefault: provider.isDefault,
              requiresApiKeyReentry: provider.hasStoredApiKeyReference || provider.isExternal,
            ),
      ],
      conversations: conversationBackups,
      memories: memories,
      savedSearches: [for (final s in savedSearches) SavedSearchBackupEntry.fromDomain(s)],
      tags: [for (final t in tags) TagBackupEntry.fromDomain(t)],
      collections: [for (final c in collections) CollectionBackupEntry.fromDomain(c)],
      customWorkflows: customWorkflows,
    );
  }

  /// Parses and validates a raw JSON backup archive string before restoration.
  AppBackupArchive parseArchive(String rawJson) => AppBackupArchive.parseJsonString(rawJson);

  /// Restores settings (via [onApplySettings]), folders + exclusions, sanitized
  /// provider configurations, and conversation history from [archive].
  Future<AppBackupRestoreSummary> restoreArchive(
    AppBackupArchive archive, {
    required Future<void> Function(AppBackupSettings settings) onApplySettings,
  }) async {
    await onApplySettings(archive.settings);

    var foldersRestored = 0;
    var exclusionsRestored = 0;
    for (final entry in archive.folders) {
      if (entry.locator.rawValue.trim().isEmpty) continue;
      final folder = await _folderRepository.addFolder(displayName: entry.displayName, locator: entry.locator);
      await _folderRepository.setFolderEnabled(folder.id, enabled: entry.enabled);
      foldersRestored += 1;

      for (final ex in entry.exclusions) {
        if (ex.pattern.trim().isEmpty) continue;
        await _folderRepository.addExclusion(folderId: folder.id, pattern: ex.pattern, isDirectory: ex.isDirectory);
        exclusionsRestored += 1;
      }
    }

    final now = DateTime.now().toUtc();
    final providersNeedingKeys = <String>[];
    var providersRestored = 0;

    for (final entry in archive.providers) {
      if (entry.providerType == AiProviderType.inAppLlama) continue;
      final providerId = entry.id.trim().isEmpty ? _uuid.v4() : entry.id.trim();
      final needsKey = entry.requiresApiKeyReentry || entry.providerType.isExternal;
      if (needsKey) {
        providersNeedingKeys.add(entry.name);
      }

      // Always clear encryptedApiKeyReference & force external providers disabled
      // until the user explicitly re-enters secrets and grants privacy consent.
      final config = ProviderConfiguration(
        id: providerId,
        providerType: entry.providerType,
        name: entry.name,
        endpoint: entry.endpoint,
        encryptedApiKeyReference: null,
        modelIdentifier: entry.modelIdentifier,
        settings: entry.settings,
        enabled: entry.providerType.isExternal ? false : entry.enabled,
        isDefault: entry.providerType.isExternal ? false : entry.isDefault,
        createdAt: now,
        updatedAt: now,
      );
      await _providerRepository.upsertProvider(config);
      providersRestored += 1;
    }

    // Track known provider IDs so conversation FK references stay valid.
    final validProviderIds = {for (final p in await _providerRepository.getProviders()) p.id};

    var conversationsRestored = 0;
    var messagesRestored = 0;
    for (final convEntry in archive.conversations) {
      final convId = convEntry.id.trim().isEmpty ? _uuid.v4() : convEntry.id.trim();
      final validProviderId = (convEntry.providerId != null && validProviderIds.contains(convEntry.providerId))
          ? convEntry.providerId
          : null;

      await _conversationRepository.updateConversation(
        AgentConversation(
          id: convId,
          title: convEntry.title,
          providerId: validProviderId,
          modelId: convEntry.modelId,
          agentMode: convEntry.agentMode,
          retrievalSettings: convEntry.retrievalSettings,
          contextClearedAt: convEntry.contextClearedAt,
          memorySummary: convEntry.memorySummary,
          memorySummaryUpdatedAt: convEntry.memorySummaryUpdatedAt,
          memorySummaryUpToSequence: convEntry.memorySummaryUpToSequence,
          isPinned: convEntry.isPinned,
          createdAt: convEntry.createdAt,
          updatedAt: convEntry.updatedAt,
        ),
      );
      conversationsRestored += 1;

      for (final msgEntry in convEntry.messages) {
        final msgId = msgEntry.id.trim().isEmpty ? _uuid.v4() : msgEntry.id.trim();
        await _conversationRepository.upsertMessage(
          AgentMessage(
            id: msgId,
            conversationId: convId,
            role: msgEntry.role,
            content: msgEntry.content,
            createdAt: msgEntry.createdAt,
            sequenceNumber: msgEntry.sequenceNumber,
            parentMessageId: msgEntry.parentMessageId,
            branchLabel: msgEntry.branchLabel,
            tokenUsage: msgEntry.tokenUsage,
            toolActivities: msgEntry.toolActivities,
            isError: msgEntry.isError,
          ),
        );
        messagesRestored += 1;
      }
    }

    final validConversationIds = {for (final c in await _conversationRepository.getConversations()) c.id};
    var memoriesRestored = 0;
    if (_memoryRepository != null) {
      for (final mem in archive.memories) {
        if (mem.content.trim().isEmpty) continue;
        final memId = mem.id.trim().isEmpty ? _uuid.v4() : mem.id.trim();
        final sourceConvId = (mem.sourceConversationId != null && validConversationIds.contains(mem.sourceConversationId))
            ? mem.sourceConversationId
            : null;
        await _memoryRepository.upsertMemory(
          mem.copyWith(id: memId, sourceConversationId: sourceConvId, clearSourceConversationId: sourceConvId == null),
        );
        memoriesRestored += 1;
      }
    }

    var savedSearchesRestored = 0;
    if (_savedSearchRepository != null) {
      for (final saved in archive.savedSearches) {
        if (saved.name.trim().isEmpty && saved.rawQuery.trim().isEmpty) continue;
        await _savedSearchRepository.saveSearch(
          id: saved.id.trim().isEmpty ? _uuid.v4() : saved.id.trim(),
          name: saved.name,
          rawQuery: saved.rawQuery,
          filter: saved.filter,
          mode: saved.mode,
        );
        savedSearchesRestored += 1;
      }
    }

    var tagsRestored = 0;
    var collectionsRestored = 0;
    if (_knowledgeRepository != null) {
      final sortedTags = [...archive.tags]..sort((a, b) => a.name.split('/').length.compareTo(b.name.split('/').length));
      for (final tag in sortedTags) {
        final normalized = KnowledgeTag.normalizeName(tag.name);
        if (normalized.isEmpty) continue;
        final tagId = tag.id.trim().isEmpty ? _uuid.v4() : tag.id.trim();
        await _knowledgeRepository.updateTag(
          KnowledgeTag(id: tagId, name: normalized, parentId: tag.parentId, colorToken: tag.colorToken, createdAt: now),
        );
        tagsRestored += 1;
      }
      for (final col in archive.collections) {
        if (col.name.trim().isEmpty) continue;
        final colId = col.id.trim().isEmpty ? _uuid.v4() : col.id.trim();
        await _knowledgeRepository.updateCollection(
          DocumentCollection(id: colId, name: col.name, description: col.description, createdAt: now, updatedAt: now),
        );
        collectionsRestored += 1;
      }
    }

    var customWorkflowsRestored = 0;
    if (_customWorkflowRepository != null) {
      for (final wf in archive.customWorkflows) {
        if (wf.title.trim().isEmpty || wf.promptTemplate.trim().isEmpty) continue;
        await _customWorkflowRepository.upsertWorkflow(wf);
        customWorkflowsRestored += 1;
      }
    }

    return AppBackupRestoreSummary(
      foldersRestored: foldersRestored,
      exclusionsRestored: exclusionsRestored,
      providersRestored: providersRestored,
      conversationsRestored: conversationsRestored,
      messagesRestored: messagesRestored,
      memoriesRestored: memoriesRestored,
      savedSearchesRestored: savedSearchesRestored,
      tagsRestored: tagsRestored,
      collectionsRestored: collectionsRestored,
      customWorkflowsRestored: customWorkflowsRestored,
      providersNeedingApiKeys: List.unmodifiable(providersNeedingKeys),
    );
  }
}
