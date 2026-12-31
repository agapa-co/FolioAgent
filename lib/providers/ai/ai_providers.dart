import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/routing/root_navigator.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/globals.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_background_job_runner.dart';
import 'package:folio_agent/domain/platform/i_notification_service.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/search/search_providers.dart';
import 'package:folio_agent/providers/search/search_settings_providers.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:folio_agent/services/ai/orchestration/ephemeral_attachment_store.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:go_router/go_router.dart';

/// Global opt-in kill-switch for external AI providers.
///
/// Defaults strictly to `false`. Turning it off immediately disables every
/// external API provider persisted in SQLite.
class ExternalAiEnabledNotifier extends Notifier<bool> {
  @override
  bool build() => Globals.externalAiProvidersEnabled;

  Future<void> setEnabled(bool enabled) async {
    await Globals.setExternalAiProvidersEnabled(enabled);
    if (!enabled) {
      await ref.read(providerRepositoryProvider).disableAllExternalProviders();
    }
    state = enabled;
  }

  /// One-tap global kill-switch immediately revoking external API execution.
  Future<void> disableAllExternal() => setEnabled(false);
}

final externalAiEnabledProvider = NotifierProvider<ExternalAiEnabledNotifier, bool>(ExternalAiEnabledNotifier.new);

/// Privacy and consent guard synchronized with [externalAiEnabledProvider].
final aiPrivacyGuardProvider = Provider<AiPrivacyGuard>((ref) {
  final externalAllowed = ref.watch(externalAiEnabledProvider);
  return AiPrivacyGuard(isExternalEnabledGlobally: () => externalAllowed);
});

/// Extensible adapter registry for OpenAI, Anthropic, Ollama, local servers, and in-app `llama.cpp` GGUF.
final aiProviderRegistryProvider = Provider<AiProviderRegistry>((ref) {
  return AiProviderRegistry(
    secureStorage: ref.watch(secureStorageProvider),
    privacyGuard: ref.watch(aiPrivacyGuardProvider),
    localModelRuntime: ref.watch(localModelRuntimeProvider),
    modelRepository: ref.watch(modelRepositoryProvider),
    hardwareDetector: ref.watch(hardwareDetectorProvider),
  );
});

/// App-level internal document viewer opener invoked by the `open_document` agent
/// tool. Overridable in tests.
final documentNavigationHandlerProvider = Provider<DocumentOpenCallback>((ref) {
  return (DocumentNavigationTarget target) async {
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return false;
    unawaited(GoRouter.of(ctx).push('/viewer/${Uri.encodeComponent(target.documentId)}', extra: target));
    return true;
  };
});

/// Persisted cross-conversation memory privacy & activation settings.
class MemorySettingsNotifier extends Notifier<MemorySettings> {
  static const String storageKey = 'ai_memory_settings_v1';

  bool _mutatedLocally = false;

  @override
  MemorySettings build() {
    _mutatedLocally = false;
    unawaited(_load());
    return const MemorySettings();
  }

  SharedPreferencesService get _prefs => ref.read(sharedPreferencesServiceProvider);

  Future<void> _load() async {
    try {
      final raw = await _prefs.getData(storageKey);
      if (!ref.mounted || _mutatedLocally || raw == null || raw.trim().isEmpty) return;
      state = MemorySettings.fromJsonString(raw);
    } catch (_) {}
  }

  Future<void> applyAll(MemorySettings next) async {
    _mutatedLocally = true;
    state = next;
    try {
      await _prefs.saveData(storageKey, next.toJsonString());
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) => applyAll(state.copyWith(enabled: enabled));

  Future<void> setShareWithExternalProviders(bool share) => applyAll(state.copyWith(shareWithExternalProviders: share));
}

final memorySettingsProvider = NotifierProvider<MemorySettingsNotifier, MemorySettings>(MemorySettingsNotifier.new);

/// Live list of all saved cross-conversation memories ordered by most recently updated.
final memoriesProvider = StreamProvider<List<AgentMemoryEntry>>((ref) {
  return ref.watch(memoryRepositoryProvider).watchMemories();
});

/// Controller for user-driven CRUD and inline undo on cross-conversation memories.
class MemoryController extends Notifier<bool> {
  @override
  bool build() => false;

  IMemoryRepository get _repo => ref.read(memoryRepositoryProvider);

  Future<AgentMemoryEntry> addMemory({required String content, AgentMemoryCategory category = AgentMemoryCategory.fact, String? title}) {
    return _repo.createMemory(content: content, category: category, title: title);
  }

  Future<void> updateMemory(AgentMemoryEntry updated) {
    return _repo.upsertMemory(updated.copyWith(updatedAt: DateTime.now().toUtc()));
  }

  Future<void> setEnabled(String id, {required bool enabled}) {
    return _repo.setMemoryEnabled(id, enabled: enabled);
  }

  Future<void> deleteMemory(String id) {
    return _repo.deleteMemory(id);
  }

  Future<void> clearAllMemories() {
    return _repo.clearAllMemories();
  }

  /// Reverses a memory mutation recorded in an assistant turn's [AgentToolActivityRecord].
  Future<bool> undoMemoryToolActivity(AgentToolActivityRecord record) async {
    final action = record.resultMeta['memory_action']?.toString();
    final memoryId = record.resultMeta['memory_id']?.toString();
    final prevRaw = record.resultMeta['previous_memory'];
    if (action == 'created' && memoryId != null && memoryId.isNotEmpty) {
      await _repo.deleteMemory(memoryId);
      return true;
    }
    if ((action == 'updated' || action == 'deleted') && prevRaw is Map) {
      final restored = AgentMemoryEntry.fromJson(prevRaw);
      if (restored != null && restored.id.isNotEmpty) {
        await _repo.upsertMemory(restored);
        return true;
      }
    }
    return false;
  }
}

final memoryControllerProvider = NotifierProvider<MemoryController, bool>(MemoryController.new);

final customWorkflowsProvider = StreamProvider<List<CustomAgentWorkflow>>((ref) {
  return ref.watch(customWorkflowRepositoryProvider).watchWorkflows();
});

final studyFlashcardsProvider = StreamProvider<List<StudyFlashcard>>((ref) {
  return ref.watch(studyFlashcardRepositoryProvider).watchAllFlashcards();
});

final ephemeralAttachmentsProvider = StreamProvider.family<List<EphemeralAttachment>, String>((ref, conversationId) {
  return ref.watch(ephemeralAttachmentRepositoryProvider).watchForConversation(conversationId);
});

/// Conversation-scoped scratch attachment store for Quick Ask files & images
/// without adding their parent folder to the permanent Library.
final ephemeralAttachmentStoreProvider = Provider<EphemeralAttachmentStore>((ref) {
  return EphemeralAttachmentStore(
    repository: ref.watch(ephemeralAttachmentRepositoryProvider),
    extractionWorker: ref.watch(documentExtractionWorkerProvider),
    scratchRootProvider: ref.watch(modelStorageRootProvider),
  );
});

/// Controlled allow-listed tool registry and permission engine.
final toolExecutorProvider = Provider<ControlledToolExecutor>((ref) {
  return ControlledToolExecutor(
    hybridSearchEngine: ref.watch(hybridSearchEngineProvider),
    documentRepository: ref.watch(documentRepositoryProvider),
    folderRepository: ref.watch(folderRepositoryProvider),
    conversationRepository: ref.watch(conversationRepositoryProvider),
    memoryRepository: ref.watch(memoryRepositoryProvider),
    knowledgeRepository: ref.watch(knowledgeRepositoryProvider),
    memorySettingsReader: () => ref.read(memorySettingsProvider),
    rankingConfigReader: () => ref.read(searchSettingsProvider),
    onOpenDocument: ref.watch(documentNavigationHandlerProvider),
    onExportMarkdown: ref.watch(markdownFileSaverProvider),
  );
});

/// Background rolling per-conversation summary compactor.
final conversationMemoryCompactorProvider = Provider<ConversationMemoryCompactor>((ref) {
  final runtime = ref.watch(localModelRuntimeProvider);
  return ConversationMemoryCompactor(
    providerRegistry: ref.watch(aiProviderRegistryProvider),
    conversationRepository: ref.watch(conversationRepositoryProvider),
    isRuntimeBusy: () => runtime.currentState.isBusy || ref.read(chatSessionProvider).isStreaming,
  );
});

/// Active [IAgentOrchestrator] driving the AI Assistant chat UI — upgraded to
/// grounded RAG, strict explicit-file locking, rolling + cross-chat memory,
/// and 8-step controlled tool execution.
final agentOrchestratorProvider = Provider<IAgentOrchestrator>((ref) {
  final modelRepo = ref.watch(modelRepositoryProvider);
  final runtime = ref.watch(localModelRuntimeProvider);
  return RagAgentOrchestrator(
    providerRegistry: ref.watch(aiProviderRegistryProvider),
    conversationRepository: ref.watch(conversationRepositoryProvider),
    toolExecutor: ref.watch(toolExecutorProvider),
    documentRepository: ref.watch(documentRepositoryProvider),
    folderRepository: ref.watch(folderRepositoryProvider),
    memoryRepository: ref.watch(memoryRepositoryProvider),
    memorySettingsReader: () => ref.read(memorySettingsProvider),
    memoryCompactor: ref.watch(conversationMemoryCompactorProvider),
    localNativeToolsAvailable: () => runtime.currentState.supportsNativeToolCalling,
    reasoningModelResolver: (provider, modelId) async {
      if (provider.isInAppLocal) {
        final cfgRow = await modelRepo.getConfigurationForModel(modelId, ModelRole.chatLlm);
        final parsed = LocalModelConfig.tryParseJsonString(cfgRow?.configurationJson);
        final asset = await modelRepo.getModelById(modelId);
        return ModelReasoningDetector.resolve(
          profile: parsed?.reasoningProfile ?? ModelReasoningProfile.auto,
          modelId: asset?.id ?? modelId,
          modelName: asset?.name,
          architecture: asset?.modelArchitecture,
          ggufMetadata: asset?.ggufMetadata,
        ).isReasoning;
      }
      return ModelReasoningDetector.resolve(
        profile: provider.settings.reasoningProfile,
        modelId: modelId.trim().isNotEmpty ? modelId : provider.modelIdentifier,
      ).isReasoning;
    },
    contextWindowResolver: (provider, modelId) async {
      if (!provider.isInAppLocal) return provider.settings.contextLength;
      final cfgRow = await modelRepo.getConfigurationForModel(modelId, ModelRole.chatLlm);
      final parsed = LocalModelConfig.tryParseJsonString(cfgRow?.configurationJson);
      final asset = await modelRepo.getModelById(modelId);
      final rawMaxCtx = asset?.ggufMetadata?.maxContextLength;
      final isLegacyLiteRtFallback =
          asset?.format == ModelFormat.litertlm && rawMaxCtx != null && rawMaxCtx <= GgufModelMetadata.defaultContextFallback;
      final maxCtx = isLegacyLiteRtFallback ? 32768 : rawMaxCtx;
      int resolved;
      if (parsed != null) {
        resolved = parsed.contextSize;
      } else if (maxCtx != null && maxCtx > 0) {
        resolved = maxCtx.clamp(1024, 32768);
      } else {
        resolved = provider.settings.contextLength;
      }
      if (maxCtx != null && maxCtx > 0 && resolved > maxCtx) {
        resolved = maxCtx.clamp(512, 32768);
      }
      if (runtime.isModelLoaded && runtime.loadedModelId == modelId) {
        final activeCtx = runtime.currentState.activeContextSize;
        if (activeCtx != null && activeCtx > 0 && (parsed == null || activeCtx < resolved)) {
          resolved = activeCtx;
        }
      }
      return resolved;
    },
  );
});

/// Queued guided document workflow launched from Home or Documents detail.
class PendingAgentWorkflowNotifier extends Notifier<PendingAgentWorkflow?> {
  @override
  PendingAgentWorkflow? build() => null;

  void queue(PendingAgentWorkflow workflow) {
    state = workflow;
  }

  PendingAgentWorkflow? consume() {
    final current = state;
    state = null;
    return current;
  }

  void clear() {
    state = null;
  }
}

final pendingAgentWorkflowProvider = NotifierProvider<PendingAgentWorkflowNotifier, PendingAgentWorkflow?>(
  PendingAgentWorkflowNotifier.new,
);

/// Live list of all configured AI providers (enabled and disabled).
final configuredProvidersProvider = StreamProvider<List<ProviderConfiguration>>((ref) {
  return ref.watch(providerRepositoryProvider).watchProviders();
});

/// Providers currently eligible to serve chat requests (honoring global kill-switch & consent).
final usableProvidersProvider = Provider<List<ProviderConfiguration>>((ref) {
  final externalAllowed = ref.watch(externalAiEnabledProvider);
  final all = ref.watch(configuredProvidersProvider).asData?.value ?? const <ProviderConfiguration>[];
  return [
    for (final p in all)
      if (p.enabled && (!p.isExternal || (externalAllowed && p.hasValidConsent))) p,
  ];
});

/// Live list of all local conversations ordered by most recently updated.
final conversationsProvider = StreamProvider<List<AgentConversation>>((ref) {
  return ref.watch(conversationRepositoryProvider).watchConversations();
});

/// Live ordered messages for a given conversation ID.
final conversationMessagesProvider = StreamProvider.family<List<AgentMessage>, String>((ref, conversationId) {
  return ref.watch(conversationRepositoryProvider).watchMessages(conversationId);
});

/// Explicit user save handler for exporting conversations and agent reports to Markdown.
///
/// Overridable in tests so export flows can be verified deterministically without
/// invoking native OS save dialogs.
final markdownFileSaverProvider = Provider<Future<String?> Function({required String suggestedName, required String content})>((ref) {
  final saver = ref.watch(textFileExportSaverProvider);
  return ({required String suggestedName, required String content}) {
    return saver(suggestedName: suggestedName, content: content, mimeType: 'text/markdown', extensions: const ['md']);
  };
});

/// Controller managing AI provider CRUD, OS keyring secrets, consent enforcement,
/// connectivity testing, and model discovery.
class AiProviderManagerNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  /// Saves [config] and securely stores [newApiKey] in [ISecureStorage] (never SQLite).
  ///
  /// Throws [ProviderConsentRequiredException] if attempting to save an external
  /// provider as enabled without both global opt-in and valid endpoint consent.
  Future<ProviderConfiguration> saveProvider({required ProviderConfiguration config, String? newApiKey, bool clearApiKey = false}) async {
    late final String normalizedEndpoint;
    if (config.isInAppLocal) {
      normalizedEndpoint = config.endpoint.trim().isEmpty ? InAppLlamaChatProvider.builtInEndpoint : config.endpoint.trim();
    } else {
      final validation = EndpointValidator.validate(config.endpoint, isExternal: config.isExternal);
      if (!validation.isValid) {
        throw UserFacingException(validation.errorMessage ?? 'Invalid provider endpoint URL.');
      }
      normalizedEndpoint = validation.normalizedEndpoint!;
    }

    var normalized = config.copyWith(
      endpoint: normalizedEndpoint,
      name: config.name.trim(),
      modelIdentifier: config.modelIdentifier.trim(),
      updatedAt: DateTime.now().toUtc(),
    );

    if (normalized.name.isEmpty) {
      throw const UserFacingException('Provider name must not be empty.');
    }
    if (normalized.modelIdentifier.isEmpty) {
      throw const UserFacingException('Model identifier must not be empty.');
    }

    if (normalized.isExternal && normalized.enabled) {
      final externalAllowed = ref.read(externalAiEnabledProvider);
      if (!externalAllowed || !normalized.hasValidConsent) {
        throw ProviderConsentRequiredException(
          'Explicit privacy consent is required before enabling external provider "${normalized.name}" '
          '(${normalized.normalizedEndpoint}).',
          providerName: normalized.name,
        );
      }
    }

    final secureStorage = ref.read(secureStorageProvider);
    final secretRef = ProviderConfiguration.secretReferenceFor(normalized.id);
    final trimmedKey = newApiKey?.trim();

    if (clearApiKey) {
      if (normalized.hasStoredApiKeyReference) {
        await secureStorage.deleteSecret(key: normalized.encryptedApiKeyReference!);
      }
      normalized = normalized.copyWith(clearApiKeyReference: true);
    } else if (trimmedKey != null && trimmedKey.isNotEmpty) {
      await secureStorage.writeSecret(key: secretRef, value: trimmedKey);
      normalized = normalized.copyWith(encryptedApiKeyReference: secretRef);
    }

    await ref.read(providerRepositoryProvider).upsertProvider(normalized);
    return normalized;
  }

  /// Toggles [provider] enabled state while strictly enforcing external consent.
  Future<ProviderConfiguration> setProviderEnabled(
    ProviderConfiguration provider,
    bool enabled, {
    ProviderConsentRecord? grantedConsent,
  }) async {
    var updated = provider.copyWith(
      enabled: enabled,
      settings: grantedConsent != null ? provider.settings.copyWith(consent: grantedConsent) : provider.settings,
      updatedAt: DateTime.now().toUtc(),
    );

    if (updated.isExternal && enabled) {
      final externalAllowed = ref.read(externalAiEnabledProvider);
      if (!externalAllowed) {
        throw ProviderConsentRequiredException(
          'External AI providers are disabled globally in Settings. Enable external providers first.',
          providerName: updated.name,
        );
      }
      if (!updated.hasValidConsent) {
        throw ProviderConsentRequiredException(
          'Explicit privacy consent for ${updated.normalizedEndpoint} is required before enabling "${updated.name}".',
          providerName: updated.name,
        );
      }
    }

    await ref.read(providerRepositoryProvider).upsertProvider(updated);
    return updated;
  }

  Future<void> setDefaultProvider(String? providerId) {
    return ref.read(providerRepositoryProvider).setDefaultProvider(providerId);
  }

  Future<void> deleteProvider(ProviderConfiguration provider) async {
    if (provider.hasStoredApiKeyReference) {
      try {
        await ref.read(secureStorageProvider).deleteSecret(key: provider.encryptedApiKeyReference!);
      } catch (e) {
        Log.w('Could not remove secret key from OS keyring while deleting provider ${provider.id}: $e');
      }
    }
    await ref.read(providerRepositoryProvider).deleteProvider(provider.id);
  }

  /// Tests connectivity and discovers models for [config] (optionally using an
  /// unsaved [unsavedApiKey] from the edit form without writing it to disk).
  Future<ProviderConnectionTestResult> testConnection(
    ProviderConfiguration config, {
    String? unsavedApiKey,
    ChatCancellationToken? cancelToken,
  }) async {
    final registry = _registryWithOptionalUnsavedKey(config: config, unsavedApiKey: unsavedApiKey);
    final effectiveConfig = (unsavedApiKey != null && unsavedApiKey.trim().isNotEmpty)
        ? config.copyWith(encryptedApiKeyReference: ProviderConfiguration.secretReferenceFor(config.id))
        : config;
    return registry.testConnection(effectiveConfig, cancelToken: cancelToken);
  }

  Future<List<DiscoveredModel>> discoverModels(
    ProviderConfiguration config, {
    String? unsavedApiKey,
    ChatCancellationToken? cancelToken,
  }) async {
    final registry = _registryWithOptionalUnsavedKey(config: config, unsavedApiKey: unsavedApiKey);
    final effectiveConfig = (unsavedApiKey != null && unsavedApiKey.trim().isNotEmpty)
        ? config.copyWith(encryptedApiKeyReference: ProviderConfiguration.secretReferenceFor(config.id))
        : config;
    return registry.listModels(effectiveConfig, cancelToken: cancelToken);
  }

  AiProviderRegistry _registryWithOptionalUnsavedKey({required ProviderConfiguration config, String? unsavedApiKey}) {
    final baseRegistry = ref.read(aiProviderRegistryProvider);
    final trimmed = unsavedApiKey?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return baseRegistry;
    }
    final overlayStorage = _OverlaySecureStorage(
      base: baseRegistry.secureStorage,
      overlayKey: ProviderConfiguration.secretReferenceFor(config.id),
      overlayValue: trimmed,
    );
    return AiProviderRegistry(
      secureStorage: overlayStorage,
      privacyGuard: baseRegistry.privacyGuard,
      dioFactory: baseRegistry.dioFactory,
      localModelRuntime: baseRegistry.localModelRuntime,
      modelRepository: baseRegistry.modelRepository,
      hardwareDetector: baseRegistry.hardwareDetector,
    );
  }
}

final aiProviderManagerProvider = NotifierProvider<AiProviderManagerNotifier, bool>(AiProviderManagerNotifier.new);

/// Ephemeral UI state for the active AI Assistant chat session.
class ChatSessionState {
  final String? activeConversationId;
  final bool isStreaming;
  final String streamingText;
  final String? streamingStatus;
  final String? streamingConversationId;
  final List<AgentToolActivityRecord> liveToolActivities;
  final List<AgentCitation> liveCitations;
  final AgentMode pendingAgentMode;
  final ConversationRetrievalSettings pendingRetrievalSettings;
  final String? errorMessage;
  final bool isSearchOpen;
  final String searchQuery;
  final int activeSearchMatchIndex;

  const ChatSessionState({
    this.activeConversationId,
    this.isStreaming = false,
    this.streamingText = '',
    this.streamingStatus,
    this.streamingConversationId,
    this.liveToolActivities = const [],
    this.liveCitations = const [],
    this.pendingAgentMode = AgentMode.hybrid,
    this.pendingRetrievalSettings = const ConversationRetrievalSettings(),
    this.errorMessage,
    this.isSearchOpen = false,
    this.searchQuery = '',
    this.activeSearchMatchIndex = 0,
  });

  ChatSessionState copyWith({
    String? activeConversationId,
    bool clearActiveConversation = false,
    bool? isStreaming,
    String? streamingText,
    String? streamingStatus,
    bool clearStreamingStatus = false,
    String? streamingConversationId,
    bool clearStreamingConversation = false,
    List<AgentToolActivityRecord>? liveToolActivities,
    List<AgentCitation>? liveCitations,
    AgentMode? pendingAgentMode,
    ConversationRetrievalSettings? pendingRetrievalSettings,
    String? errorMessage,
    bool clearError = false,
    bool? isSearchOpen,
    String? searchQuery,
    int? activeSearchMatchIndex,
  }) {
    return ChatSessionState(
      activeConversationId: clearActiveConversation ? null : (activeConversationId ?? this.activeConversationId),
      isStreaming: isStreaming ?? this.isStreaming,
      streamingText: streamingText ?? this.streamingText,
      streamingStatus: clearStreamingStatus ? null : (streamingStatus ?? this.streamingStatus),
      streamingConversationId: clearStreamingConversation ? null : (streamingConversationId ?? this.streamingConversationId),
      liveToolActivities: liveToolActivities ?? this.liveToolActivities,
      liveCitations: liveCitations ?? this.liveCitations,
      pendingAgentMode: pendingAgentMode ?? this.pendingAgentMode,
      pendingRetrievalSettings: pendingRetrievalSettings ?? this.pendingRetrievalSettings,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      isSearchOpen: isSearchOpen ?? this.isSearchOpen,
      searchQuery: searchQuery ?? this.searchQuery,
      activeSearchMatchIndex: activeSearchMatchIndex ?? this.activeSearchMatchIndex,
    );
  }
}

/// Manages active conversation selection, token streaming, RAG/tool lifecycle,
/// mode & retrieval scope switching, stop/regenerate, search-in-chat, and Markdown export.
class ChatSessionNotifier extends Notifier<ChatSessionState> {
  static const String aiGenerationForegroundTaskId = 'folio_ai_generation';
  static const int aiCompletionNotificationId = 9020;

  ChatCancellationToken? _activeCancelToken;

  @override
  ChatSessionState build() {
    ref.onDispose(() {
      _activeCancelToken?.cancel();
      _activeCancelToken = null;
    });
    return const ChatSessionState();
  }

  void selectConversation(String? conversationId) {
    state = state.copyWith(
      activeConversationId: conversationId,
      clearActiveConversation: conversationId == null,
      clearError: true,
      activeSearchMatchIndex: 0,
    );
  }

  Future<AgentConversation> createConversation({
    ProviderConfiguration? provider,
    String title = 'New conversation',
    AgentMode? agentMode,
    ConversationRetrievalSettings? retrievalSettings,
  }) async {
    final created = await ref
        .read(conversationRepositoryProvider)
        .createConversation(
          title: title,
          providerId: provider?.id,
          modelId: provider?.modelIdentifier,
          agentMode: agentMode ?? state.pendingAgentMode,
          retrievalSettings: retrievalSettings ?? state.pendingRetrievalSettings,
        );
    state = state.copyWith(
      activeConversationId: created.id,
      clearError: true,
      isSearchOpen: false,
      searchQuery: '',
      activeSearchMatchIndex: 0,
    );
    return created;
  }

  Future<void> renameConversation(String conversationId, String newTitle) async {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty) return;
    final repo = ref.read(conversationRepositoryProvider);
    final existing = await repo.getConversationById(conversationId);
    if (existing == null) return;
    await repo.updateConversation(existing.copyWith(title: trimmed, updatedAt: DateTime.now().toUtc()));
  }

  Future<void> deleteConversation(String conversationId) async {
    if (state.streamingConversationId == conversationId) {
      stopGeneration();
    }
    await ref.read(conversationRepositoryProvider).deleteConversation(conversationId);
    if (state.activeConversationId == conversationId) {
      state = state.copyWith(clearActiveConversation: true, clearError: true);
    }
  }

  Future<void> clearConversationContext(String conversationId) async {
    final repo = ref.read(conversationRepositoryProvider);
    final existing = await repo.getConversationById(conversationId);
    if (existing == null) return;
    final messages = await repo.getMessages(conversationId);
    var marker = DateTime.now().toUtc();
    if (messages.isNotEmpty) {
      final lastCreated = messages.last.createdAt.toUtc();
      if (lastCreated.isAfter(marker)) {
        marker = lastCreated;
      }
    }
    await repo.updateConversation(existing.copyWith(contextClearedAt: marker, clearMemorySummary: true, updatedAt: marker));
  }

  Future<void> clearAllHistory() async {
    stopGeneration();
    await ref.read(conversationRepositoryProvider).clearAllConversations();
    state = const ChatSessionState();
  }

  /// Switches the provider and/or model pinned to [conversationId] without
  /// touching document indexing or local ONNX embeddings.
  Future<void> setConversationProviderAndModel(String conversationId, {required String providerId, required String modelId}) async {
    final repo = ref.read(conversationRepositoryProvider);
    final existing = await repo.getConversationById(conversationId);
    if (existing == null) return;
    await repo.updateConversation(existing.copyWith(providerId: providerId, modelId: modelId.trim(), updatedAt: DateTime.now().toUtc()));
  }

  /// Switches the per-conversation AI operating mode (`Document-only`, `Hybrid`,
  /// `General assistant`).
  Future<void> setConversationAgentMode(String? conversationId, AgentMode mode) async {
    state = state.copyWith(pendingAgentMode: mode);
    if (conversationId == null) return;
    final repo = ref.read(conversationRepositoryProvider);
    final existing = await repo.getConversationById(conversationId);
    if (existing == null) return;
    await repo.updateConversation(existing.copyWith(agentMode: mode, updatedAt: DateTime.now().toUtc()));
  }

  /// Updates per-conversation scoped RAG retrieval settings.
  Future<void> setConversationRetrievalSettings(String? conversationId, ConversationRetrievalSettings settings) async {
    state = state.copyWith(pendingRetrievalSettings: settings);
    if (conversationId == null) return;
    final repo = ref.read(conversationRepositoryProvider);
    final existing = await repo.getConversationById(conversationId);
    if (existing == null) return;
    await repo.updateConversation(existing.copyWith(retrievalSettings: settings, updatedAt: DateTime.now().toUtc()));
  }

  /// Sends [prompt] using [provider] (creating a new conversation if needed) and
  /// streams live assistant deltas, tool activities, and verified citations into [state].
  Future<void> sendMessage({
    required String prompt,
    required ProviderConfiguration provider,
    String? modelOverride,
    AgentMode? agentMode,
    ConversationRetrievalSettings? retrievalSettings,
    ToolApprovalCallback? onToolApprovalRequired,
    bool bypassPowerGuard = false,
  }) async {
    if (state.isStreaming) return;
    final trimmed = prompt.trim();
    if (trimmed.isEmpty) return;

    // Enforce privacy consent BEFORE creating a conversation or altering UI state.
    ref.read(aiPrivacyGuardProvider).assertAllowed(provider, requireProviderEnabled: true);
    if (provider.isInAppLocal) {
      await assertLocalModelPowerAllowed(ref, operationName: 'on-device AI generation', bypass: bypassPowerGuard);
    }

    var conversationId = state.activeConversationId;
    AgentMode effectiveMode = agentMode ?? state.pendingAgentMode;
    ConversationRetrievalSettings effectiveScope = retrievalSettings ?? state.pendingRetrievalSettings;

    if (conversationId == null) {
      final created = await createConversation(provider: provider, agentMode: effectiveMode, retrievalSettings: effectiveScope);
      conversationId = created.id;
    } else {
      final existing = await ref.read(conversationRepositoryProvider).getConversationById(conversationId);
      if (existing != null) {
        effectiveMode = agentMode ?? existing.agentMode;
        effectiveScope = retrievalSettings ?? existing.retrievalSettings;
      }
    }

    await _consumeTurnStream(
      conversationId: conversationId,
      streamFactory: (cancelToken) => ref
          .read(agentOrchestratorProvider)
          .runTurn(
            AgentTurnRequest(
              conversationId: conversationId!,
              userPrompt: trimmed,
              provider: provider,
              modelOverride: modelOverride ?? provider.modelIdentifier,
              agentMode: effectiveMode,
              retrievalSettings: effectiveScope,
            ),
            cancelToken: cancelToken,
            onToolApprovalRequired: onToolApprovalRequired,
          ),
    );
  }

  /// Regenerates the latest assistant reply for [conversationId] using [provider].
  Future<void> regenerateLastResponse({
    required String conversationId,
    required ProviderConfiguration provider,
    String? modelOverride,
    AgentMode? agentMode,
    ToolApprovalCallback? onToolApprovalRequired,
    bool bypassPowerGuard = false,
  }) async {
    if (state.isStreaming) return;
    ref.read(aiPrivacyGuardProvider).assertAllowed(provider, requireProviderEnabled: true);
    if (provider.isInAppLocal) {
      await assertLocalModelPowerAllowed(ref, operationName: 'on-device AI generation', bypass: bypassPowerGuard);
    }

    await _consumeTurnStream(
      conversationId: conversationId,
      streamFactory: (cancelToken) => ref
          .read(agentOrchestratorProvider)
          .regenerateLastResponse(
            conversationId: conversationId,
            provider: provider,
            modelOverride: modelOverride ?? provider.modelIdentifier,
            agentMode: agentMode,
            cancelToken: cancelToken,
            onToolApprovalRequired: onToolApprovalRequired,
          ),
    );
  }

  Future<void> _consumeTurnStream({
    required String conversationId,
    required Stream<AgentTurnEvent> Function(ChatCancellationToken cancelToken) streamFactory,
  }) async {
    final cancelToken = ChatCancellationToken();
    _activeCancelToken = cancelToken;

    final runner = ref.read(backgroundJobRunnerProvider);
    final cancelSub = runner.cancelledTaskIds.listen((taskId) {
      if (taskId == aiGenerationForegroundTaskId) {
        stopGeneration();
      }
    });

    unawaited(
      runner.startForegroundTask(
        const BackgroundTaskDescriptor(
          taskId: aiGenerationForegroundTaskId,
          kind: BackgroundTaskKind.aiGeneration,
          title: 'Generating AI response',
          detail: 'Preparing grounded context...',
          indeterminate: true,
        ),
      ),
    );

    var lastProgressReportedAt = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    var completedNormally = false;

    state = state.copyWith(
      isStreaming: true,
      streamingText: '',
      clearStreamingStatus: true,
      streamingConversationId: conversationId,
      liveToolActivities: const [],
      liveCitations: const [],
      clearError: true,
    );

    try {
      await for (final event in streamFactory(cancelToken)) {
        switch (event) {
          case AgentTextDeltaEvent():
            state = state.copyWith(streamingText: event.accumulatedText);
            final now = DateTime.now().toUtc();
            if (now.difference(lastProgressReportedAt) >= const Duration(milliseconds: 500)) {
              lastProgressReportedAt = now;
              unawaited(
                runner.updateForegroundTask(
                  BackgroundTaskDescriptor(
                    taskId: aiGenerationForegroundTaskId,
                    kind: BackgroundTaskKind.aiGeneration,
                    title: 'Generating AI response',
                    detail: 'Streaming response (${event.accumulatedText.length} chars)...',
                    indeterminate: true,
                  ),
                ),
              );
            }
          case AgentStatusEvent():
            state = state.copyWith(streamingStatus: event.statusMessage);
            lastProgressReportedAt = DateTime.now().toUtc();
            unawaited(
              runner.updateForegroundTask(
                BackgroundTaskDescriptor(
                  taskId: aiGenerationForegroundTaskId,
                  kind: BackgroundTaskKind.aiGeneration,
                  title: 'Generating AI response',
                  detail: event.statusMessage,
                  indeterminate: true,
                ),
              ),
            );
          case AgentToolActivityEvent():
            final record =
                event.record ??
                AgentToolActivityRecord(
                  callId: event.result?.callId ?? event.toolName,
                  toolName: event.toolName,
                  status: event.status,
                  summary: event.result?.summary ?? 'Running ${event.toolName}...',
                  succeeded: event.result?.succeeded ?? true,
                );
            final updated = List<AgentToolActivityRecord>.of(state.liveToolActivities);
            final existingIdx = updated.indexWhere((r) => r.callId == record.callId && r.callId.isNotEmpty);
            if (existingIdx >= 0) {
              updated[existingIdx] = record;
            } else {
              updated.add(record);
            }
            state = state.copyWith(liveToolActivities: List.unmodifiable(updated), streamingStatus: record.summary);
            lastProgressReportedAt = DateTime.now().toUtc();
            unawaited(
              runner.updateForegroundTask(
                BackgroundTaskDescriptor(
                  taskId: aiGenerationForegroundTaskId,
                  kind: BackgroundTaskKind.aiGeneration,
                  title: 'Generating AI response',
                  detail: record.summary,
                  indeterminate: true,
                ),
              ),
            );
          case AgentCitationsEvent():
            state = state.copyWith(liveCitations: event.citations);
          case AgentTurnCompletedEvent():
            completedNormally = !event.wasCancelled;
            break;
        }
      }
      state = state.copyWith(
        isStreaming: false,
        streamingText: '',
        clearStreamingStatus: true,
        clearStreamingConversation: true,
        liveToolActivities: const [],
        liveCitations: const [],
      );

      if (completedNormally && !ref.read(appInForegroundProvider) && ref.read(backgroundSyncSettingsProvider).notificationsEnabled) {
        unawaited(
          ref
              .read(notificationServiceProvider)
              .showNotification(
                const AppNotification(
                  id: aiCompletionNotificationId,
                  channel: NotificationChannelKind.aiAssistant,
                  title: 'AI Assistant response ready',
                  body: 'Tap to read the completed response in FolioAgent.',
                ),
              )
              .catchError((_) {}),
        );
      }
    } on UserFacingException catch (e) {
      state = state.copyWith(
        isStreaming: false,
        streamingText: '',
        clearStreamingStatus: true,
        clearStreamingConversation: true,
        liveToolActivities: const [],
        liveCitations: const [],
        errorMessage: e.message,
      );
      rethrow;
    } catch (e, st) {
      Log.e('Unexpected error during AI chat turn', error: e, stackTrace: st);
      state = state.copyWith(
        isStreaming: false,
        streamingText: '',
        clearStreamingStatus: true,
        clearStreamingConversation: true,
        liveToolActivities: const [],
        liveCitations: const [],
        errorMessage: 'Assistant response failed unexpectedly.',
      );
      rethrow;
    } finally {
      await cancelSub.cancel();
      unawaited(runner.finishForegroundTask(aiGenerationForegroundTaskId));
      if (identical(_activeCancelToken, cancelToken)) {
        _activeCancelToken = null;
      }
    }
  }

  void stopGeneration() {
    _activeCancelToken?.cancel();
  }

  void toggleSearch([bool? open]) {
    final next = open ?? !state.isSearchOpen;
    state = state.copyWith(isSearchOpen: next, searchQuery: next ? state.searchQuery : '', activeSearchMatchIndex: 0);
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query, activeSearchMatchIndex: 0);
  }

  void stepSearchMatch(int delta, int totalMatches) {
    if (totalMatches <= 0) return;
    final next = (state.activeSearchMatchIndex + delta) % totalMatches;
    state = state.copyWith(activeSearchMatchIndex: next < 0 ? next + totalMatches : next);
  }

  /// Generates a Markdown export payload (including verified Sources) for
  /// [conversationId] and writes it via [markdownFileSaverProvider].
  Future<String?> exportConversationToMarkdown(String conversationId) async {
    final convRepo = ref.read(conversationRepositoryProvider);
    final conversation = await convRepo.getConversationById(conversationId);
    if (conversation == null) {
      throw const UserFacingException('Conversation not found.');
    }
    final messages = await convRepo.getMessages(conversationId);
    ProviderConfiguration? provider;
    if (conversation.providerId != null) {
      provider = await ref.read(providerRepositoryProvider).getProviderById(conversation.providerId!);
    }

    final markdown = RagAgentOrchestrator.exportConversationToMarkdown(conversation: conversation, messages: messages, provider: provider);
    final safeSlug = conversation.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    final fileName = '${safeSlug.isEmpty ? 'conversation' : safeSlug}.md';
    return ref.read(markdownFileSaverProvider)(suggestedName: fileName, content: markdown);
  }
}

final chatSessionProvider = NotifierProvider<ChatSessionNotifier, ChatSessionState>(ChatSessionNotifier.new);

class _OverlaySecureStorage implements ISecureStorage {
  final ISecureStorage base;
  final String overlayKey;
  final String overlayValue;

  const _OverlaySecureStorage({required this.base, required this.overlayKey, required this.overlayValue});

  @override
  String get backendName => base.backendName;

  @override
  Future<SecureStorageStatus> checkAvailability() => base.checkAvailability();

  @override
  Future<void> writeSecret({required String key, required String value}) => base.writeSecret(key: key, value: value);

  @override
  Future<String?> readSecret({required String key}) async {
    if (key == overlayKey) return overlayValue;
    return base.readSecret(key: key);
  }

  @override
  Future<void> deleteSecret({required String key}) => base.deleteSecret(key: key);

  @override
  Future<bool> containsSecret({required String key}) async {
    if (key == overlayKey) return overlayValue.isNotEmpty;
    return base.containsSecret(key: key);
  }

  @override
  Future<void> deleteAllSecrets() => base.deleteAllSecrets();
}
