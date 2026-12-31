import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/application/core/widgets/overlays/context_menu.dart';
import 'package:folio_agent/application/core/widgets/layout/dock.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/status/power_guard.dart';
import 'package:folio_agent/application/core/widgets/layout/split_pane_layout.dart';
import 'package:folio_agent/application/pages/ai_assistant/widgets/chat_composer.dart';
import 'package:folio_agent/application/pages/ai_assistant/widgets/chat_message_list.dart';
import 'package:folio_agent/application/pages/ai_assistant/widgets/conversation_header_bar.dart';
import 'package:folio_agent/application/pages/ai_assistant/widgets/conversations_sidebar.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/custom_workflows_manager_dialog.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/guided_workflow_dialog.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/memory_manager_dialog.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/provider_config_dialog.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/retrieval_scope_dialog.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/tool_approval_dialog.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/providers/ai/ai_assistant_controller.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/folders_notifier.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/ai/agent/rag_agent_orchestrator.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Dedicated multi-provider RAG AI Assistant screen supporting local and
/// opt-in external providers with grounded document citations.
class AiAssistantScreen extends ConsumerStatefulWidget {
  const AiAssistantScreen({super.key});

  @override
  ConsumerState<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _AiAssistantScreenState extends ConsumerState<AiAssistantScreen> {
  final TextEditingController _promptController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _promptFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  int _handledNewChatSeq = 0;

  @override
  void initState() {
    super.initState();
    _handledNewChatSeq = ref.read(newChatRequestProvider);
  }

  @override
  void dispose() {
    _promptController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _promptFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottomSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  Future<bool> _handleToolApproval(AgentToolDefinition definition, AgentToolInvocation invocation) async {
    if (!mounted) return false;
    return showToolApprovalDialog(context, definition: definition, invocation: invocation);
  }

  void _openCitation(AgentCitation citation) {
    unawaited(context.push('/viewer/${Uri.encodeComponent(citation.documentId)}', extra: citation.toNavigationTarget()));
  }

  Future<void> _showCitationContextMenu(AgentCitation citation, Offset globalPosition) async {
    final opener = ref.read(documentOpenerProvider);
    final action = await showInkContextMenu<String>(
      context,
      globalPosition: globalPosition,
      actions: [
        if (opener.supportsRevealInExplorer)
          const InkContextMenuAction(value: 'open_in_explorer', label: 'Open in explorer', icon: Icons.folder_open_rounded),
        const InkContextMenuAction(value: 'copy_path', label: 'Copy path', icon: Icons.content_copy_rounded),
        const InkContextMenuAction(value: 'open_in_other_app', label: 'Open in other app', icon: Icons.open_in_new_rounded),
      ],
    );
    if (!mounted || action == null) return;

    var locator = citation.locator;
    var mimeType = citation.mimeType;
    if (locator == null) {
      final doc = await ref.read(documentRepositoryProvider).getDocumentById(citation.documentId);
      if (!mounted) return;
      locator = doc?.locator;
      mimeType ??= doc?.mimeType;
    }
    if (locator == null) {
      showAppToast('Original file path is unavailable for this document.', type: ToastificationType.error);
      return;
    }

    switch (action) {
      case 'open_in_explorer':
        try {
          await opener.revealInExplorer(locator);
        } on UserFacingException catch (e) {
          showAppToast(e.message, type: ToastificationType.error);
        }
      case 'copy_path':
        await Clipboard.setData(ClipboardData(text: locator.displayPath));
        showAppToast('Copied file path');
      case 'open_in_other_app':
        try {
          await opener.openExternally(locator, mimeType: mimeType);
        } on UserFacingException catch (e) {
          showAppToast(e.message, type: ToastificationType.error);
        }
    }
  }

  Future<void> _openMemoryManager() => showMemoryManagerDialog(context);

  Future<void> _undoMemoryUpdate(AgentToolActivityRecord record) async {
    final undone = await ref.read(memoryControllerProvider.notifier).undoMemoryToolActivity(record);
    if (!mounted) return;
    showAppToast(undone ? 'Memory change undone' : 'Could not undo memory change');
  }

  void _applyWorkflowOutcome(WorkflowLaunchOutcome outcome) {
    if (!mounted) return;
    if (outcome.prefillPrompt != null) {
      _promptController.text = outcome.prefillPrompt!;
    }
    if (outcome.warningMessage != null) {
      showAppToast(outcome.warningMessage!, type: ToastificationType.warning);
    }
    if (outcome.shouldScrollToBottom) {
      _scrollToBottomSoon();
    }
  }

  Future<void> _consumePendingWorkflowIfNeeded({
    required List<ProviderConfiguration> usableProviders,
    required List<ProviderConfiguration> allProviders,
  }) async {
    if (!mounted) return;
    try {
      final outcome = await ref
          .read(aiAssistantControllerProvider.notifier)
          .consumePendingWorkflowIfNeeded(
            usableProviders: usableProviders,
            allProviders: allProviders,
            onToolApprovalRequired: _handleToolApproval,
          );
      _applyWorkflowOutcome(outcome);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _openGuidedWorkflowPicker({
    required AgentWorkflowKind kind,
    required List<ProviderConfiguration> usableProviders,
    required List<ProviderConfiguration> allProviders,
  }) async {
    final sources = await ref.read(aiAssistantControllerProvider.notifier).loadGuidedWorkflowSources();
    if (!mounted) return;

    final workflow = await showGuidedWorkflowDialog(context, kind: kind, folders: sources.folders, documents: sources.documents);
    if (workflow == null || !mounted) return;
    _scrollToBottomSoon();
    try {
      final outcome = await ref
          .read(aiAssistantControllerProvider.notifier)
          .launchWorkflow(
            workflow,
            usableProviders: usableProviders,
            allProviders: allProviders,
            onToolApprovalRequired: _handleToolApproval,
          );
      _applyWorkflowOutcome(outcome);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _runCustomWorkflow({
    required CustomAgentWorkflow workflow,
    required List<ProviderConfiguration> usableProviders,
    required List<ProviderConfiguration> allProviders,
  }) async {
    final rendered = await resolveCustomWorkflowPrompt(context, workflow);
    if (rendered == null || rendered.trim().isEmpty || !mounted) return;
    _scrollToBottomSoon();
    try {
      final outcome = await ref
          .read(aiAssistantControllerProvider.notifier)
          .launchCustomWorkflow(
            workflow: workflow,
            renderedPrompt: rendered,
            usableProviders: usableProviders,
            allProviders: allProviders,
            onToolApprovalRequired: _handleToolApproval,
          );
      _applyWorkflowOutcome(outcome);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _openCustomWorkflowsManager({
    required List<ProviderConfiguration> usableProviders,
    required List<ProviderConfiguration> allProviders,
  }) async {
    final selectedToRun = await showCustomWorkflowsManagerDialog(context);
    if (selectedToRun != null && mounted) {
      await _runCustomWorkflow(workflow: selectedToRun, usableProviders: usableProviders, allProviders: allProviders);
    }
  }

  Future<void> _attachQuickAskFile({
    required AgentConversation? conversation,
    required ProviderConfiguration? activeProvider,
    required AgentMode activeMode,
  }) async {
    try {
      final attached = await ref
          .read(aiAssistantControllerProvider.notifier)
          .attachQuickAskFile(conversationId: conversation?.id, activeProvider: activeProvider, activeMode: activeMode);
      if (attached != null && mounted) {
        showAppToast('Attached "${attached.fileName}" (${attached.chunkCount} chunks) to this chat', type: ToastificationType.success);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not attach file: $e', type: ToastificationType.error);
    }
  }

  Future<void> _removeQuickAskAttachment(EphemeralAttachment attachment) async {
    try {
      await ref.read(aiAssistantControllerProvider.notifier).removeQuickAskAttachment(attachment);
      if (mounted) {
        showAppToast('Removed "${attachment.fileName}" from chat', type: ToastificationType.info);
      }
    } catch (e) {
      showAppToast('Could not remove attachment: $e', type: ToastificationType.error);
    }
  }

  Future<void> _promoteQuickAskAttachment(EphemeralAttachment attachment) async {
    try {
      final destPath = await ref.read(aiAssistantControllerProvider.notifier).promoteQuickAskAttachmentToLibrary(attachment);
      if (mounted) {
        showAppToast('Promoted "${attachment.fileName}" to Library Inbox ($destPath)', type: ToastificationType.success);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not promote attachment to Library: $e', type: ToastificationType.error);
    }
  }

  Future<void> _openRetrievalScope({
    required AgentConversation? conversation,
    required ConversationRetrievalSettings currentSettings,
  }) async {
    final folders = ref.read(enrichedFoldersProvider).asData?.value ?? await ref.read(folderRepositoryProvider).getFolders();
    final knowledgeRepo = ref.read(knowledgeRepositoryProvider);
    final collections = await knowledgeRepo.getCollections();
    final tags = await knowledgeRepo.getTags();
    if (!mounted) return;

    final updated = await showRetrievalScopeDialog(
      context,
      initialSettings: currentSettings,
      folders: folders,
      collections: collections,
      tags: tags,
    );
    if (updated == null || !mounted) return;
    await ref.read(chatSessionProvider.notifier).setConversationRetrievalSettings(conversation?.id, updated);
    showAppToast(updated.hasCustomScope ? 'Updated conversation retrieval scope' : 'Retrieval scope reset to all folders');
  }

  Future<void> _openAddProviderDialog({ProviderConfiguration? existing}) async {
    final saved = await showProviderConfigDialog(context, existing: existing);
    if (saved != null && mounted) {
      final session = ref.read(chatSessionProvider);
      if (session.activeConversationId != null && saved.enabled) {
        await ref
            .read(chatSessionProvider.notifier)
            .setConversationProviderAndModel(session.activeConversationId!, providerId: saved.id, modelId: saved.modelIdentifier);
      }
    }
  }

  Future<void> _openProviderModelPicker({
    required AgentConversation? conversation,
    required List<ProviderConfiguration> usableProviders,
    required ProviderConfiguration? activeProvider,
  }) async {
    if (usableProviders.isEmpty) {
      await _openAddProviderDialog();
      return;
    }

    final selection = await showConversationProviderModelPickerDialog(
      context,
      ref,
      conversation: conversation,
      usableProviders: usableProviders,
      activeProvider: activeProvider,
    );
    if (selection == null || !mounted) return;

    await ref
        .read(aiAssistantControllerProvider.notifier)
        .applyProviderAndModelSelection(
          conversation: conversation,
          provider: selection.provider,
          modelId: selection.modelId,
          reasoningProfile: selection.reasoningProfile,
          installedChatModels: selection.installedChatModels,
        );
  }

  Future<void> _sendMessage({
    required ProviderConfiguration? provider,
    required String? modelOverride,
    required AgentMode activeMode,
    required ConversationRetrievalSettings retrievalSettings,
    String? promptOverride,
    bool bypassPowerGuard = false,
  }) async {
    final text = (promptOverride ?? _promptController.text).trim();
    if (text.isEmpty) return;

    if (provider == null) {
      showAppToast('Configure and enable an AI provider first.', type: ToastificationType.warning);
      return;
    }

    if (promptOverride == null) _promptController.clear();
    _scrollToBottomSoon();
    try {
      final memoryWarning = await ref
          .read(aiAssistantControllerProvider.notifier)
          .sendTurn(
            prompt: text,
            provider: provider,
            modelOverride: modelOverride,
            activeMode: activeMode,
            retrievalSettings: retrievalSettings,
            onToolApprovalRequired: _handleToolApproval,
            bypassPowerGuard: bypassPowerGuard,
          );
      if (memoryWarning != null && mounted) {
        showAppToast(memoryWarning, type: ToastificationType.warning);
      }
      _scrollToBottomSoon();
    } on PowerConstraintException catch (e) {
      if (!mounted) return;
      if (await showPowerOverrideDialog(context, e, confirmLabel: 'Run anyway') && mounted) {
        await _sendMessage(
          provider: provider,
          modelOverride: modelOverride,
          activeMode: activeMode,
          retrievalSettings: retrievalSettings,
          promptOverride: text,
          bypassPowerGuard: true,
        );
      } else if (promptOverride == null && mounted) {
        _promptController.text = text;
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _regenerate({
    required String conversationId,
    required ProviderConfiguration? provider,
    required String? modelOverride,
    required AgentMode activeMode,
  }) async {
    if (provider == null) {
      showAppToast('Select an enabled AI provider to regenerate.', type: ToastificationType.warning);
      return;
    }
    try {
      await ref
          .read(aiAssistantControllerProvider.notifier)
          .regenerateTurn(
            conversationId: conversationId,
            provider: provider,
            modelOverride: modelOverride,
            activeMode: activeMode,
            onToolApprovalRequired: _handleToolApproval,
          );
      _scrollToBottomSoon();
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _renameActiveConversation(AgentConversation conversation) async {
    final controller = TextEditingController(text: conversation.title);
    final updated = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AppDialog(
        title: 'Rename conversation',
        maxWidth: 420,
        actions: [
          ShadButton.ghost(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
          ShadButton(onPressed: () => Navigator.of(dialogContext).pop(controller.text.trim()), child: const Text('Save')),
        ],
        child: ShadInput(controller: controller, autofocus: true, onSubmitted: (value) => Navigator.of(dialogContext).pop(value.trim())),
      ),
    );
    controller.dispose();
    if (updated != null && updated.isNotEmpty) {
      await ref.read(chatSessionProvider.notifier).renameConversation(conversation.id, updated);
    }
  }

  Future<void> _exportConversation(AgentConversation conversation) async {
    try {
      final savedPath = await ref.read(chatSessionProvider.notifier).exportConversationToMarkdown(conversation.id);
      if (savedPath != null && mounted) {
        showAppToast('Exported Markdown to $savedPath', type: ToastificationType.success);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not export conversation: $e', type: ToastificationType.error);
    }
  }

  Future<void> _deleteConversation(AgentConversation conversation) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete conversation?',
      message: 'This permanently deletes "${conversation.title}" and its local messages.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (confirmed) {
      await ref.read(chatSessionProvider.notifier).deleteConversation(conversation.id);
    }
  }

  Future<void> _openConversationsDrawer(ShadColorScheme colors) async {
    final isDark = ShadTheme.of(context).brightness == Brightness.dark;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final animEnabled = context.animationsEnabled;
    await showGeneralDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: 'Close conversations drawer',
      barrierColor: colors.scrim,
      transitionDuration: animEnabled ? AppMotion.normal : Duration.zero,
      pageBuilder: (drawerContext, _, _) {
        final drawerWidth = math.min(300.0, MediaQuery.sizeOf(drawerContext).width * 0.84);
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: SizedBox(
            width: drawerWidth,
            height: double.infinity,
            child: GestureDetector(
              onHorizontalDragEnd: (details) {
                final vx = details.primaryVelocity ?? 0;
                final dismissed = isRtl ? vx > 300 : vx < -300;
                if (dismissed && Navigator.of(drawerContext).canPop()) {
                  Navigator.of(drawerContext).pop();
                }
              },
              child: DecoratedBox(
                key: const Key('chat_conversations_overlay_drawer'),
                decoration: BoxDecoration(
                  color: colors.background,
                  border: isDark ? BorderDirectional(end: BorderSide(color: colors.border)) : null,
                  boxShadow: isDark ? null : AppShadows.overlay,
                ),
                child: Material(
                  color: colors.background,
                  child: Consumer(
                    builder: (ctx, drawerRef, _) {
                      final liveConversations = drawerRef.watch(conversationsProvider).asData?.value ?? const <AgentConversation>[];
                      final liveSession = drawerRef.watch(chatSessionProvider);
                      final liveAllProviders =
                          drawerRef.watch(configuredProvidersProvider).asData?.value ?? const <ProviderConfiguration>[];
                      final liveUsable = drawerRef.watch(usableProvidersProvider);
                      final liveById = <String, ProviderConfiguration>{for (final p in liveAllProviders) p.id: p};
                      final liveActive = AiAssistantController.findActiveConversation(liveConversations, liveSession.activeConversationId);
                      final liveProvider = AiAssistantController.resolveActiveProvider(
                        conversation: liveActive,
                        usableProviders: liveUsable,
                        allProviders: liveAllProviders,
                      );
                      final liveMode = liveActive?.agentMode ?? liveSession.pendingAgentMode;
                      return ConversationsSidebar(
                        conversations: liveConversations,
                        activeConversationId: liveActive?.id,
                        providersById: liveById,
                        onSelect: (id) {
                          drawerRef.read(chatSessionProvider.notifier).selectConversation(id);
                          if (Navigator.of(drawerContext).canPop()) {
                            Navigator.of(drawerContext).pop();
                          }
                        },
                        onCreateNew: () async {
                          await drawerRef
                              .read(chatSessionProvider.notifier)
                              .createConversation(provider: liveProvider, agentMode: liveMode);
                          if (drawerContext.mounted && Navigator.of(drawerContext).canPop()) {
                            Navigator.of(drawerContext).pop();
                          }
                        },
                        onRename: (conv, newTitle) => drawerRef.read(chatSessionProvider.notifier).renameConversation(conv.id, newTitle),
                        onDelete: (conv) => drawerRef.read(chatSessionProvider.notifier).deleteConversation(conv.id),
                        onClearAllHistory: () => drawerRef.read(chatSessionProvider.notifier).clearAllHistory(),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (ctx, animation, _, child) {
        if (!animEnabled) return child;
        final curved = CurvedAnimation(parent: animation, curve: AppMotion.decelerate, reverseCurve: AppMotion.accelerate);
        final beginOffset = Offset(isRtl ? 1.0 : -1.0, 0.0);
        return SlideTransition(
          position: Tween<Offset>(begin: beginOffset, end: Offset.zero).animate(curved),
          child: child,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final providersAsync = ref.watch(configuredProvidersProvider);
    final allProviders = providersAsync.asData?.value ?? const <ProviderConfiguration>[];
    final usableProviders = ref.watch(usableProvidersProvider);
    final installedModels = ref.watch(installedModelsProvider).asData?.value ?? const <ModelAsset>[];
    final conversations = ref.watch(conversationsProvider).asData?.value ?? const <AgentConversation>[];
    final session = ref.watch(chatSessionProvider);
    final pendingWorkflow = ref.watch(pendingAgentWorkflowProvider);
    final newChatSeq = ref.watch(newChatRequestProvider);

    // Wait until configured providers finish loading from SQLite before consuming a
    // workflow deep-linked from Library or Documents.
    if (pendingWorkflow != null && !providersAsync.isLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_consumePendingWorkflowIfNeeded(usableProviders: usableProviders, allProviders: allProviders));
      });
    }

    // Respond to global `Ctrl/Cmd+N` new-chat shortcut.
    if (newChatSeq != _handledNewChatSeq && !providersAsync.isLoading) {
      _handledNewChatSeq = newChatSeq;
      if (usableProviders.isNotEmpty || allProviders.isNotEmpty) {
        final targetProvider = AiAssistantController.resolveActiveProvider(
          conversation: null,
          usableProviders: usableProviders,
          allProviders: allProviders,
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(ref.read(chatSessionProvider.notifier).createConversation(provider: targetProvider));
          _promptFocusNode.requestFocus();
        });
      }
    }

    // Offline-first zero-provider empty state.
    if (allProviders.isEmpty && conversations.isEmpty) {
      final bottomPadding = context.isExpanded ? 32.0 : Dock.listBottomPadding(context);
      return Scaffold(
        backgroundColor: colors.ground,
        appBar: AppBar(
          backgroundColor: colors.ground,
          title: Text('AI Assistant', style: textTheme.titleLarge),
        ),
        body: CenteredPageBody(
          child: Padding(
            padding: EdgeInsetsDirectional.only(bottom: bottomPadding),
            child: EmptyState(
              key: const Key('assistant_empty_state'),
              icon: Icons.auto_awesome_rounded,
              title: 'No AI provider configured',
              subtitle:
                  'The AI Assistant is completely optional. Install an on-device GGUF model, connect a local Ollama / llama.cpp server, or configure an opt-in external API with explicit consent.',
              action: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  ShadButton(
                    key: const Key('assistant_add_provider_button'),
                    leading: const Icon(Icons.add_rounded, size: AppIconSize.control),
                    onPressed: () => unawaited(_openAddProviderDialog()),
                    child: const Text('Add AI provider'),
                  ),
                  ShadButton.secondary(
                    leading: const Icon(Icons.memory_rounded, size: AppIconSize.control),
                    onPressed: () {
                      ref.read(modelManagerControllerProvider.notifier).selectRoleTab(ModelRole.chatLlm);
                      context.go('/settings/models');
                    },
                    child: const Text('Local models'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final providersById = {for (final p in allProviders) p.id: p};
    final activeConversation = AiAssistantController.findActiveConversation(conversations, session.activeConversationId);
    final activeProvider = AiAssistantController.resolveActiveProvider(
      conversation: activeConversation,
      usableProviders: usableProviders,
      allProviders: allProviders,
    );
    final activeMode = activeConversation?.agentMode ?? session.pendingAgentMode;
    final activeRetrievalSettings = activeConversation?.retrievalSettings ?? session.pendingRetrievalSettings;
    final resolvedModel = AiAssistantController.resolveEffectiveModel(
      conversation: activeConversation,
      provider: activeProvider,
      installedModels: installedModels,
    );

    final messagesAsync = activeConversation != null
        ? ref.watch(conversationMessagesProvider(activeConversation.id))
        : const AsyncValue<List<AgentMessage>>.data([]);
    final messages = messagesAsync.asData?.value ?? const <AgentMessage>[];
    final ephemeralAttachments = activeConversation != null
        ? (ref.watch(ephemeralAttachmentsProvider(activeConversation.id)).asData?.value ?? const <EphemeralAttachment>[])
        : const <EphemeralAttachment>[];
    final customWorkflows = ref.watch(customWorkflowsProvider).asData?.value ?? const <CustomAgentWorkflow>[];

    final searchQuery = session.searchQuery.trim();
    final matchingMessageIds = searchQuery.isEmpty
        ? const <String>[]
        : [
            for (final m in messages)
              if (m.content.toLowerCase().contains(searchQuery.toLowerCase())) m.id,
          ];
    final clampedMatchIdx = matchingMessageIds.isEmpty ? 0 : session.activeSearchMatchIndex.clamp(0, matchingMessageIds.length - 1);
    final activeMatchMessageId = matchingMessageIds.isEmpty ? null : matchingMessageIds[clampedMatchIdx];

    final tokenUsage = RagAgentOrchestrator.computeActiveContextUsage(
      messages: messages,
      contextClearedAt: activeConversation?.contextClearedAt,
      contextWindowTokens: activeProvider?.settings.contextLength ?? ProviderSettings.defaultContextLength,
      memorySummary: activeConversation?.memorySummary,
      memorySummaryUpToSequence: activeConversation?.memorySummaryUpToSequence,
    );

    final memoriesCount = (ref.watch(memoriesProvider).asData?.value ?? const <AgentMemoryEntry>[]).where((m) => m.enabled).length;
    final memoryEnabled = ref.watch(memorySettingsProvider).enabled;

    final sidebar = ConversationsSidebar(
      conversations: conversations,
      activeConversationId: activeConversation?.id,
      providersById: providersById,
      onSelect: (id) => ref.read(chatSessionProvider.notifier).selectConversation(id),
      onCreateNew: () async {
        await ref.read(chatSessionProvider.notifier).createConversation(provider: activeProvider, agentMode: activeMode);
      },
      onRename: (conv, newTitle) => ref.read(chatSessionProvider.notifier).renameConversation(conv.id, newTitle),
      onDelete: (conv) => ref.read(chatSessionProvider.notifier).deleteConversation(conv.id),
      onClearAllHistory: () => ref.read(chatSessionProvider.notifier).clearAllHistory(),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final showInlineSidebar = constraints.maxWidth >= AppBreakpoints.expanded;
        final isKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
        final bottomInset = (context.isExpanded || isKeyboardOpen || context.isShortViewport) ? 16.0 : Dock.listBottomPadding(context);

        final chatBody = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConversationHeaderBar(
              showDrawerButton: !showInlineSidebar,
              onOpenDrawer: () => unawaited(_openConversationsDrawer(colors)),
              conversation: activeConversation,
              activeProvider: activeProvider,
              effectiveModelId: resolvedModel.displayLabel,
              tokenUsage: tokenUsage,
              isSearchOpen: session.isSearchOpen,
              activeMemoryCount: memoryEnabled ? memoriesCount : 0,
              memoryEnabled: memoryEnabled,
              onOpenMemory: () => unawaited(_openMemoryManager()),
              onPickProviderModel: () => unawaited(
                _openProviderModelPicker(
                  conversation: activeConversation,
                  usableProviders: usableProviders,
                  activeProvider: activeProvider,
                ),
              ),
              onToggleSearch: () {
                ref.read(chatSessionProvider.notifier).toggleSearch();
                if (!ref.read(chatSessionProvider).isSearchOpen) {
                  _searchController.clear();
                }
              },
              onRename: activeConversation == null ? null : () => unawaited(_renameActiveConversation(activeConversation)),
              onClearContext: activeConversation == null
                  ? null
                  : () async {
                      await ref.read(chatSessionProvider.notifier).clearConversationContext(activeConversation.id);
                      showAppToast('Conversation context cleared for upcoming messages');
                    },
              onExportMarkdown: activeConversation == null ? null : () => unawaited(_exportConversation(activeConversation)),
              onConfigureProvider: () => unawaited(_openAddProviderDialog(existing: activeProvider)),
              onDeleteConversation: activeConversation == null ? null : () => unawaited(_deleteConversation(activeConversation)),
            ),
            if (session.isSearchOpen)
              ConversationSearchBar(
                controller: _searchController,
                focusNode: _searchFocusNode,
                matchCount: matchingMessageIds.length,
                activeIndex: clampedMatchIdx,
                onChanged: (q) => ref.read(chatSessionProvider.notifier).setSearchQuery(q),
                onPrevious: () => ref.read(chatSessionProvider.notifier).stepSearchMatch(-1, matchingMessageIds.length),
                onNext: () => ref.read(chatSessionProvider.notifier).stepSearchMatch(1, matchingMessageIds.length),
                onClose: () {
                  _searchController.clear();
                  ref.read(chatSessionProvider.notifier).toggleSearch(false);
                },
              ),
            if (activeProvider != null && !activeProvider.enabled)
              DisabledProviderBanner(provider: activeProvider, onOpenSettings: () => context.go('/settings/ai')),
            Expanded(
              child: messages.isEmpty && !session.isStreaming
                  ? ChatEmptyConversationView(
                      activeProvider: activeProvider,
                      effectiveModelLabel: resolvedModel.displayLabel,
                      activeMode: activeMode,
                      onPickGuidedWorkflow: (kind) =>
                          unawaited(_openGuidedWorkflowPicker(kind: kind, usableProviders: usableProviders, allProviders: allProviders)),
                    )
                  : ChatMessageList(
                      scrollController: _scrollController,
                      messages: messages,
                      contextClearedAt: activeConversation?.contextClearedAt,
                      highlightQuery: searchQuery,
                      activeMatchMessageId: activeMatchMessageId,
                      isStreaming: session.isStreaming && session.streamingConversationId == activeConversation?.id,
                      streamingText: session.streamingText,
                      streamingStatus: session.streamingStatus,
                      liveToolActivities: session.liveToolActivities,
                      providerName: activeProvider?.name ?? 'Provider',
                      onCitationTap: _openCitation,
                      onCitationContextMenu: _showCitationContextMenu,
                      onManageMemory: () => unawaited(_openMemoryManager()),
                      onUndoMemoryUpdate: (rec) => unawaited(_undoMemoryUpdate(rec)),
                      onRegenerate: activeConversation == null
                          ? null
                          : () => unawaited(
                              _regenerate(
                                conversationId: activeConversation.id,
                                provider: activeProvider,
                                modelOverride: resolvedModel.modelId,
                                activeMode: activeMode,
                              ),
                            ),
                    ),
            ),
            ChatComposer(
              controller: _promptController,
              focusNode: _promptFocusNode,
              bottomPadding: bottomInset,
              isStreaming: session.isStreaming,
              canSend: activeProvider != null && usableProviders.any((p) => p.id == activeProvider.id),
              placeholder: activeProvider == null ? 'Add or enable an AI provider first...' : 'Message ${activeProvider.name}...',
              activeMode: activeMode,
              retrievalSettings: activeRetrievalSettings,
              attachments: ephemeralAttachments,
              customWorkflows: customWorkflows,
              onAttachFile: () =>
                  unawaited(_attachQuickAskFile(conversation: activeConversation, activeProvider: activeProvider, activeMode: activeMode)),
              onRemoveAttachment: (att) => unawaited(_removeQuickAskAttachment(att)),
              onPromoteAttachment: (att) => unawaited(_promoteQuickAskAttachment(att)),
              onSelectMode: (mode) =>
                  unawaited(ref.read(chatSessionProvider.notifier).setConversationAgentMode(activeConversation?.id, mode)),
              onConfigureScope: () =>
                  unawaited(_openRetrievalScope(conversation: activeConversation, currentSettings: activeRetrievalSettings)),
              onPickGuidedTask: (kind) =>
                  unawaited(_openGuidedWorkflowPicker(kind: kind, usableProviders: usableProviders, allProviders: allProviders)),
              onRunCustomWorkflow: (wf) =>
                  unawaited(_runCustomWorkflow(workflow: wf, usableProviders: usableProviders, allProviders: allProviders)),
              onManageCustomWorkflows: () =>
                  unawaited(_openCustomWorkflowsManager(usableProviders: usableProviders, allProviders: allProviders)),
              onSend: () => unawaited(
                _sendMessage(
                  provider: activeProvider,
                  modelOverride: resolvedModel.modelId,
                  activeMode: activeMode,
                  retrievalSettings: activeRetrievalSettings,
                ),
              ),
              onStop: () => ref.read(chatSessionProvider.notifier).stopGeneration(),
            ),
          ],
        );

        return DocumentFindShortcutScope(
          onFind: () {
            if (!ref.read(chatSessionProvider).isSearchOpen) {
              ref.read(chatSessionProvider.notifier).toggleSearch(true);
            }
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _searchFocusNode.requestFocus();
            });
          },
          onEscape: () {
            final current = ref.read(chatSessionProvider);
            if (current.isSearchOpen) {
              _searchController.clear();
              ref.read(chatSessionProvider.notifier).toggleSearch(false);
              return true;
            }
            if (current.isStreaming) {
              ref.read(chatSessionProvider.notifier).stopGeneration();
              return true;
            }
            return false;
          },
          child: Scaffold(
            backgroundColor: colors.ground,
            body: showInlineSidebar
                ? SplitPaneLayout(
                    splitterKey: const Key('ai_split_pane_handle'),
                    masterWidth: 264,
                    minMasterWidth: 220,
                    maxMasterWidth: 420,
                    minDetailWidth: 360,
                    master: sidebar,
                    detail: chatBody,
                  )
                : chatBody,
          ),
        );
      },
    );
  }
}
