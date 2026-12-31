import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/folders_notifier.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/ai/orchestration/ephemeral_attachment_store.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

/// Outcome returned when launching or consuming a [PendingAgentWorkflow].
class WorkflowLaunchOutcome {
  final bool launched;
  final String? prefillPrompt;
  final String? warningMessage;
  final bool shouldScrollToBottom;

  const WorkflowLaunchOutcome({required this.launched, this.prefillPrompt, this.warningMessage, this.shouldScrollToBottom = false});

  const WorkflowLaunchOutcome.noop() : launched = false, prefillPrompt = null, warningMessage = null, shouldScrollToBottom = false;
}

/// Ephemeral orchestration state for [AiAssistantController].
class AiAssistantUiState {
  final bool isConsumingPendingWorkflow;

  const AiAssistantUiState({this.isConsumingPendingWorkflow = false});

  AiAssistantUiState copyWith({bool? isConsumingPendingWorkflow}) {
    return AiAssistantUiState(isConsumingPendingWorkflow: isConsumingPendingWorkflow ?? this.isConsumingPendingWorkflow);
  }
}

/// Riverpod controller owning AI Assistant screen turn orchestration,
/// pending workflow consumption, provider/model resolution, and guided
/// workflow data loading.
class AiAssistantController extends Notifier<AiAssistantUiState> {
  @override
  AiAssistantUiState build() => const AiAssistantUiState();

  /// Resolves the active conversation from [conversations] by [activeId],
  /// falling back to the most recent thread when available.
  static AgentConversation? findActiveConversation(List<AgentConversation> conversations, String? activeId) {
    if (conversations.isEmpty) return null;
    if (activeId != null) {
      for (final c in conversations) {
        if (c.id == activeId) return c;
      }
    }
    return conversations.first;
  }

  /// Resolves the active [ProviderConfiguration] for [conversation] preferring
  /// enabled/consented usable providers before falling back to any configured provider.
  static ProviderConfiguration? resolveActiveProvider({
    required AgentConversation? conversation,
    required List<ProviderConfiguration> usableProviders,
    required List<ProviderConfiguration> allProviders,
  }) {
    if (conversation?.providerId != null) {
      for (final p in usableProviders) {
        if (p.id == conversation!.providerId) return p;
      }
    }
    for (final p in usableProviders) {
      if (p.isDefault) return p;
    }
    if (usableProviders.isNotEmpty) return usableProviders.first;
    if (conversation?.providerId != null) {
      for (final p in allProviders) {
        if (p.id == conversation!.providerId) return p;
      }
    }
    return allProviders.isNotEmpty ? allProviders.first : null;
  }

  /// Computes the effective model ID and human-friendly display label for the
  /// active conversation and provider.
  static ({String modelId, String displayLabel}) resolveEffectiveModel({
    required AgentConversation? conversation,
    required ProviderConfiguration? provider,
    required List<ModelAsset> installedModels,
  }) {
    final modelId = (conversation?.providerId == provider?.id && (conversation?.modelId?.isNotEmpty ?? false))
        ? conversation!.modelId!
        : (provider?.modelIdentifier ?? '');
    var displayLabel = modelId;
    if (provider != null && provider.isInAppLocal) {
      for (final m in installedModels) {
        if (m.id == modelId) {
          displayLabel = m.name;
          break;
        }
      }
    }
    return (modelId: modelId, displayLabel: displayLabel);
  }

  /// Consumes a queued [PendingAgentWorkflow] (deep-linked from Library / Documents)
  /// once configured providers have loaded.
  Future<WorkflowLaunchOutcome> consumePendingWorkflowIfNeeded({
    required List<ProviderConfiguration> usableProviders,
    required List<ProviderConfiguration> allProviders,
    required ToolApprovalCallback onToolApprovalRequired,
  }) async {
    if (state.isConsumingPendingWorkflow) return const WorkflowLaunchOutcome.noop();
    if (ref.read(pendingAgentWorkflowProvider) == null) return const WorkflowLaunchOutcome.noop();

    state = state.copyWith(isConsumingPendingWorkflow: true);
    try {
      final workflow = ref.read(pendingAgentWorkflowProvider.notifier).consume();
      if (workflow == null) return const WorkflowLaunchOutcome.noop();
      return await launchWorkflow(
        workflow,
        usableProviders: usableProviders,
        allProviders: allProviders,
        onToolApprovalRequired: onToolApprovalRequired,
      );
    } finally {
      if (ref.mounted) {
        state = state.copyWith(isConsumingPendingWorkflow: false);
      }
    }
  }

  /// Creates a conversation configured for [workflow] and optionally sends its
  /// initial prompt immediately when [PendingAgentWorkflow.autoSend] is `true`.
  Future<WorkflowLaunchOutcome> launchWorkflow(
    PendingAgentWorkflow workflow, {
    required List<ProviderConfiguration> usableProviders,
    required List<ProviderConfiguration> allProviders,
    required ToolApprovalCallback onToolApprovalRequired,
  }) async {
    final provider = resolveActiveProvider(conversation: null, usableProviders: usableProviders, allProviders: allProviders);
    final isUsable = provider != null && usableProviders.any((p) => p.id == provider.id);

    if (!isUsable) {
      return WorkflowLaunchOutcome(
        launched: false,
        prefillPrompt: workflow.prompt,
        warningMessage: 'Configure or enable a local GGUF model, local server, or opt-in AI provider to run "${workflow.kind.title}".',
      );
    }

    await ref
        .read(chatSessionProvider.notifier)
        .createConversation(
          provider: provider,
          title: workflow.conversationTitle,
          agentMode: workflow.recommendedMode,
          retrievalSettings: workflow.retrievalSettings,
        );
    if (!ref.mounted) return const WorkflowLaunchOutcome.noop();

    if (!workflow.autoSend) {
      return WorkflowLaunchOutcome(launched: true, prefillPrompt: workflow.prompt);
    }

    await ref
        .read(chatSessionProvider.notifier)
        .sendMessage(
          prompt: workflow.prompt,
          provider: provider,
          modelOverride: provider.modelIdentifier,
          agentMode: workflow.recommendedMode,
          retrievalSettings: workflow.retrievalSettings,
          onToolApprovalRequired: onToolApprovalRequired,
        );
    return const WorkflowLaunchOutcome(launched: true, shouldScrollToBottom: true);
  }

  /// Loads folders and their documents for guided workflow pickers.
  Future<({List<IndexedFolder> folders, List<IndexedDocument> documents})> loadGuidedWorkflowSources() async {
    final folders = ref.read(enrichedFoldersProvider).asData?.value ?? await ref.read(folderRepositoryProvider).getFolders();
    final docs = <IndexedDocument>[];
    final docRepo = ref.read(documentRepositoryProvider);
    for (final folder in folders) {
      docs.addAll(await docRepo.getDocumentsByFolder(folder.id));
    }
    return (folders: folders, documents: docs);
  }

  /// Sends a single user turn (including any Quick Ask conversation-scoped
  /// ephemeral attachments) and returns an optional local-runtime memory warning.
  Future<String?> sendTurn({
    required String prompt,
    required ProviderConfiguration provider,
    required String? modelOverride,
    required AgentMode activeMode,
    required ConversationRetrievalSettings retrievalSettings,
    required ToolApprovalCallback onToolApprovalRequired,
    bool bypassPowerGuard = false,
  }) async {
    var effectivePrompt = prompt;
    final activeConvId = ref.read(chatSessionProvider).activeConversationId;
    if (activeConvId != null) {
      final chunks = await ref.read(ephemeralAttachmentStoreProvider).getChunksForConversation(activeConvId);
      if (chunks.isNotEmpty) {
        final contextBlock = EphemeralAttachmentStore.buildContextPrompt(chunks);
        effectivePrompt = '$contextBlock\n\nUser request:\n$prompt';
      }
    }
    await ref
        .read(chatSessionProvider.notifier)
        .sendMessage(
          prompt: effectivePrompt,
          provider: provider,
          modelOverride: modelOverride,
          agentMode: activeMode,
          retrievalSettings: retrievalSettings,
          onToolApprovalRequired: onToolApprovalRequired,
          bypassPowerGuard: bypassPowerGuard,
        );
    if (provider.isInAppLocal && ref.mounted) {
      return ref.read(localModelRuntimeProvider).currentState.memoryWarning;
    }
    return null;
  }

  /// Launches a user-defined [CustomAgentWorkflow] with rendered [prompt].
  Future<WorkflowLaunchOutcome> launchCustomWorkflow({
    required CustomAgentWorkflow workflow,
    required String renderedPrompt,
    required List<ProviderConfiguration> usableProviders,
    required List<ProviderConfiguration> allProviders,
    required ToolApprovalCallback onToolApprovalRequired,
    bool autoSend = true,
  }) async {
    final provider = resolveActiveProvider(conversation: null, usableProviders: usableProviders, allProviders: allProviders);
    final isUsable = provider != null && usableProviders.any((p) => p.id == provider.id);
    if (!isUsable) {
      return WorkflowLaunchOutcome(
        launched: false,
        prefillPrompt: renderedPrompt,
        warningMessage: 'Configure or enable an AI provider to run custom workflow "${workflow.title}".',
      );
    }

    await ref
        .read(chatSessionProvider.notifier)
        .createConversation(
          provider: provider,
          title: workflow.title,
          agentMode: workflow.agentMode,
          retrievalSettings: workflow.retrievalSettings,
        );
    if (!ref.mounted) return const WorkflowLaunchOutcome.noop();

    if (!autoSend) {
      return WorkflowLaunchOutcome(launched: true, prefillPrompt: renderedPrompt);
    }

    await ref
        .read(chatSessionProvider.notifier)
        .sendMessage(
          prompt: renderedPrompt,
          provider: provider,
          modelOverride: provider.modelIdentifier,
          agentMode: workflow.agentMode,
          retrievalSettings: workflow.retrievalSettings,
          onToolApprovalRequired: onToolApprovalRequired,
        );
    return const WorkflowLaunchOutcome(launched: true, shouldScrollToBottom: true);
  }

  /// Picks an unindexed local file or image and attaches it to the active conversation's
  /// scratch store without indexing its parent folder.
  Future<EphemeralAttachment?> attachQuickAskFile({
    required String? conversationId,
    required ProviderConfiguration? activeProvider,
    required AgentMode activeMode,
  }) async {
    final picked = await ref.read(filePickerProvider).pickFile(dialogTitle: 'Attach file or image for Quick Ask');
    if (picked == null) return null;

    var targetConvId = conversationId;
    if (targetConvId == null) {
      await ref.read(chatSessionProvider.notifier).createConversation(provider: activeProvider, agentMode: activeMode);
      targetConvId = ref.read(chatSessionProvider).activeConversationId;
    }
    if (targetConvId == null) {
      throw const UserFacingException('Could not initialize a conversation for the attachment.');
    }

    final builder = BytesBuilder(copy: false);
    await for (final chunk in ref.read(fileSystemAdapterProvider).openReadStream(picked.locator)) {
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    final mime = lookupMimeType(picked.displayName) ?? 'application/octet-stream';
    final attached = await ref
        .read(ephemeralAttachmentStoreProvider)
        .attachBytes(conversationId: targetConvId, fileName: picked.displayName, mimeType: mime, bytes: bytes);
    return attached.attachment;
  }

  /// Removes a Quick Ask scratch attachment from the conversation and deletes its temp file.
  Future<void> removeQuickAskAttachment(EphemeralAttachment attachment) {
    return ref.read(ephemeralAttachmentStoreProvider).removeAttachment(attachment);
  }

  /// Copies a Quick Ask scratch attachment into the user's Library Inbox folder
  /// and triggers indexing so it becomes permanently searchable.
  Future<String> promoteQuickAskAttachmentToLibrary(EphemeralAttachment attachment) async {
    final folders = await ref.read(folderRepositoryProvider).getFolders();
    IndexedFolder? targetFolder = folders.where((f) => f.locator.kind != DocumentLocatorKind.androidSafTree).firstOrNull;

    Directory inboxDir;
    if (targetFolder != null) {
      inboxDir = Directory(p.join(targetFolder.locator.rawValue, 'Inbox'));
    } else {
      final root = await ref.read(modelStorageRootProvider)();
      inboxDir = Directory(p.join(root.path, 'LibraryInbox'));
      await inboxDir.create(recursive: true);
      targetFolder = await ref
          .read(folderRepositoryProvider)
          .addFolder(displayName: 'Library Inbox', locator: DocumentLocator.nativePath(inboxDir.path));
    }

    final copied = await ref.read(ephemeralAttachmentStoreProvider).promoteToLibraryInbox(attachment: attachment, inboxDirectory: inboxDir);
    await ref.read(indexingControllerProvider.notifier).indexFolder(targetFolder.id);
    return copied.path;
  }

  /// Regenerates the latest assistant reply for [conversationId].
  Future<void> regenerateTurn({
    required String conversationId,
    required ProviderConfiguration provider,
    required String? modelOverride,
    required AgentMode activeMode,
    required ToolApprovalCallback onToolApprovalRequired,
  }) {
    return ref
        .read(chatSessionProvider.notifier)
        .regenerateLastResponse(
          conversationId: conversationId,
          provider: provider,
          modelOverride: modelOverride,
          agentMode: activeMode,
          onToolApprovalRequired: onToolApprovalRequired,
        );
  }

  /// Persists reasoning profile overrides and binds [provider]/[modelId] to
  /// [conversation] (creating a new conversation first when none is active).
  Future<void> applyProviderAndModelSelection({
    required AgentConversation? conversation,
    required ProviderConfiguration provider,
    required String modelId,
    required ModelReasoningProfile reasoningProfile,
    required List<ModelAsset> installedChatModels,
  }) async {
    if (provider.isInAppLocal) {
      final targetAsset = installedChatModels.where((m) => m.id == modelId).firstOrNull;
      if (targetAsset != null) {
        final currentCfg = await ref.read(modelManagerControllerProvider.notifier).getLocalModelConfig(targetAsset);
        if (currentCfg.reasoningProfile != reasoningProfile) {
          await ref
              .read(modelManagerControllerProvider.notifier)
              .saveLocalModelConfig(targetAsset, currentCfg.copyWith(reasoningProfile: reasoningProfile));
        }
      }
    } else if (provider.settings.reasoningProfile != reasoningProfile) {
      await ref
          .read(aiProviderManagerProvider.notifier)
          .saveProvider(
            config: provider.copyWith(settings: provider.settings.copyWith(reasoningProfile: reasoningProfile)),
          );
    }

    if (!ref.mounted) return;
    if (conversation != null) {
      await ref
          .read(chatSessionProvider.notifier)
          .setConversationProviderAndModel(conversation.id, providerId: provider.id, modelId: modelId);
    } else {
      await ref.read(chatSessionProvider.notifier).createConversation(provider: provider);
      if (!ref.mounted) return;
      final activeId = ref.read(chatSessionProvider).activeConversationId;
      if (activeId != null) {
        await ref.read(chatSessionProvider.notifier).setConversationProviderAndModel(activeId, providerId: provider.id, modelId: modelId);
      }
    }
  }
}

final aiAssistantControllerProvider = NotifierProvider<AiAssistantController, AiAssistantUiState>(AiAssistantController.new);
