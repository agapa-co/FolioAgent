import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Top header bar for the active AI Assistant conversation: drawer trigger,
/// title, provider/model pill selector, AI Memory button, in-chat search toggle,
/// and conversation overflow menu.
class ConversationHeaderBar extends StatelessWidget {
  const ConversationHeaderBar({
    super.key,
    required this.showDrawerButton,
    required this.onOpenDrawer,
    required this.conversation,
    required this.activeProvider,
    required this.effectiveModelId,
    required this.tokenUsage,
    required this.isSearchOpen,
    required this.activeMemoryCount,
    required this.memoryEnabled,
    required this.onOpenMemory,
    required this.onPickProviderModel,
    required this.onToggleSearch,
    required this.onRename,
    required this.onClearContext,
    required this.onExportMarkdown,
    required this.onConfigureProvider,
    required this.onDeleteConversation,
  });

  final bool showDrawerButton;
  final VoidCallback onOpenDrawer;
  final AgentConversation? conversation;
  final ProviderConfiguration? activeProvider;
  final String effectiveModelId;
  final TokenUsage tokenUsage;
  final bool isSearchOpen;
  final int activeMemoryCount;
  final bool memoryEnabled;
  final VoidCallback onOpenMemory;
  final VoidCallback onPickProviderModel;
  final VoidCallback onToggleSearch;
  final VoidCallback? onRename;
  final VoidCallback? onClearContext;
  final VoidCallback? onExportMarkdown;
  final VoidCallback onConfigureProvider;
  final VoidCallback? onDeleteConversation;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final topInset = MediaQuery.paddingOf(context).top;
    final isExternal = activeProvider?.isExternal ?? false;

    final ctxLimit = tokenUsage.contextWindowTokens ?? ProviderSettings.defaultContextLength;
    final hasCompacted = conversation?.memorySummary != null && conversation!.memorySummary!.trim().isNotEmpty;
    final tokenLabel =
        '${tokenUsage.isEstimated ? '~' : ''}${tokenUsage.totalTokens} / $ctxLimit tok${hasCompacted ? ' · Auto-compacted' : ''}';

    final providerOriginLabel = activeProvider == null
        ? 'No provider'
        : isExternal
        ? 'External · ${activeProvider!.name}'
        : (activeProvider!.isInAppLocal ? 'On-device · ${activeProvider!.name}' : 'Local · ${activeProvider!.name}');

    final modelIcon = activeProvider == null
        ? Icons.smart_toy_rounded
        : isExternal
        ? Icons.cloud_upload_rounded
        : (activeProvider!.isInAppLocal ? Icons.memory_rounded : Icons.dns_rounded);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.background,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(12, topInset + 8, 8, 8),
        child: Row(
          children: [
            if (showDrawerButton) ...[
              IconButton(
                key: const Key('chat_open_drawer_button'),
                tooltip: 'Conversations',
                visualDensity: VisualDensity.compact,
                onPressed: onOpenDrawer,
                icon: Icon(Icons.forum_rounded, size: AppIconSize.control, color: colors.foreground),
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Text(
                conversation?.title ?? 'AI Assistant',
                key: const Key('chat_header_title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleMedium!.copyWith(color: colors.foreground),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              flex: 0,
              child: Semantics(
                button: true,
                label: 'Select AI model: ${effectiveModelId.isEmpty ? 'none' : effectiveModelId} ($providerOriginLabel)',
                child: Material(
                  key: activeProvider == null ? null : Key(isExternal ? 'chat_external_provider_badge' : 'chat_local_provider_badge'),
                  color: isExternal ? colors.warning : colors.secondary,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const Key('chat_provider_selector'),
                    onTap: onPickProviderModel,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: 40, maxWidth: showDrawerButton ? 120 : 200),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(modelIcon, size: AppIconSize.inline, color: isExternal ? colors.primaryForeground : colors.foreground),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                effectiveModelId.isEmpty ? 'Select model' : effectiveModelId,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelMedium!.copyWith(
                                  color: isExternal ? colors.primaryForeground : colors.foreground,
                                  leadingDistribution: TextLeadingDistribution.even,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: AppIconSize.inline,
                              color: isExternal ? colors.primaryForeground : colors.mutedForeground,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              key: const Key('chat_memory_button'),
              tooltip: memoryEnabled
                  ? (activeMemoryCount > 0 ? 'AI Memory ($activeMemoryCount active)' : 'AI Memory')
                  : 'AI Memory (disabled)',
              visualDensity: showDrawerButton ? VisualDensity.compact : null,
              onPressed: onOpenMemory,
              icon: Badge(
                isLabelVisible: memoryEnabled && activeMemoryCount > 0,
                label: Text('$activeMemoryCount'),
                child: Icon(
                  Icons.psychology_rounded,
                  size: AppIconSize.control,
                  color: memoryEnabled && activeMemoryCount > 0 ? colors.primary : colors.mutedForeground,
                ),
              ),
            ),
            IconButton(
              key: const Key('chat_search_toggle_button'),
              tooltip: 'Search in conversation',
              visualDensity: showDrawerButton ? VisualDensity.compact : null,
              onPressed: onToggleSearch,
              icon: Icon(Icons.search_rounded, size: AppIconSize.control, color: isSearchOpen ? colors.primary : colors.mutedForeground),
            ),
            PopupMenuButton<String>(
              key: const Key('chat_more_menu_button'),
              useRootNavigator: true,
              tooltip: 'Conversation actions',
              padding: showDrawerButton ? EdgeInsets.zero : const EdgeInsets.all(8),
              icon: Icon(Icons.more_vert_rounded, size: AppIconSize.control, color: colors.foreground),
              onSelected: (value) {
                switch (value) {
                  case 'rename':
                    onRename?.call();
                  case 'clear_context':
                    onClearContext?.call();
                  case 'export':
                    onExportMarkdown?.call();
                  case 'providers':
                    onConfigureProvider();
                  case 'delete':
                    onDeleteConversation?.call();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem<String>(
                  enabled: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        providerOriginLabel,
                        style: textTheme.labelMedium!.copyWith(color: colors.foreground),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        tokenLabel,
                        key: const Key('chat_token_usage_pill'),
                        style: textTheme.bodySmall!.copyWith(
                          color: colors.mutedForeground,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const PopupMenuDivider(),
                if (onRename != null)
                  PopupMenuItem(
                    value: 'rename',
                    child: Row(
                      children: [
                        Icon(Icons.edit_rounded, size: AppIconSize.control, color: colors.foreground),
                        const SizedBox(width: 8),
                        const Expanded(child: Text('Rename conversation', maxLines: 1, overflow: TextOverflow.ellipsis)),
                      ],
                    ),
                  ),
                if (onClearContext != null)
                  PopupMenuItem(
                    value: 'clear_context',
                    child: Row(
                      children: [
                        Icon(Icons.cleaning_services_rounded, size: AppIconSize.control, color: colors.foreground),
                        const SizedBox(width: 8),
                        const Expanded(child: Text('Clear conversation context', maxLines: 1, overflow: TextOverflow.ellipsis)),
                      ],
                    ),
                  ),
                if (onExportMarkdown != null)
                  PopupMenuItem(
                    value: 'export',
                    child: Row(
                      children: [
                        Icon(Icons.download_rounded, size: AppIconSize.control, color: colors.foreground),
                        const SizedBox(width: 8),
                        const Expanded(child: Text('Export as Markdown', maxLines: 1, overflow: TextOverflow.ellipsis)),
                      ],
                    ),
                  ),
                PopupMenuItem(
                  value: 'providers',
                  child: Row(
                    children: [
                      Icon(Icons.tune_rounded, size: AppIconSize.control, color: colors.foreground),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('Configure provider', maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ],
                  ),
                ),
                if (onDeleteConversation != null)
                  PopupMenuItem(
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(Icons.delete_outline_rounded, size: AppIconSize.control, color: colors.destructive),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Delete conversation',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodyMedium!.copyWith(color: colors.destructive),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Inline find-in-conversation bar toggled via the header search icon or `Ctrl/Cmd+F`.
class ConversationSearchBar extends StatelessWidget {
  const ConversationSearchBar({
    super.key,
    required this.controller,
    this.focusNode,
    required this.matchCount,
    required this.activeIndex,
    required this.onChanged,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final int matchCount;
  final int activeIndex;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return ColoredBox(
      color: colors.background,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 12, 12),
        child: Row(
          children: [
            Expanded(
              child: ShadInput(
                key: const Key('chat_search_input'),
                controller: controller,
                focusNode: focusNode,
                autofocus: true,
                placeholder: const Text('Find in conversation...'),
                leading: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: Icon(Icons.search_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                ),
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                constraints: const BoxConstraints(minHeight: 40),
                onChanged: onChanged,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              matchCount == 0 ? '0 / 0' : '${activeIndex + 1} / $matchCount',
              key: const Key('chat_search_match_counter'),
              style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            IconButton(
              tooltip: 'Previous match',
              onPressed: matchCount > 0 ? onPrevious : null,
              icon: Icon(Icons.keyboard_arrow_up_rounded, size: AppIconSize.control, color: colors.foreground),
            ),
            IconButton(
              tooltip: 'Next match',
              onPressed: matchCount > 0 ? onNext : null,
              icon: Icon(Icons.keyboard_arrow_down_rounded, size: AppIconSize.control, color: colors.foreground),
            ),
            IconButton(
              tooltip: 'Close search',
              onPressed: onClose,
              icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
            ),
          ],
        ),
      ),
    );
  }
}

/// Banner shown when the conversation's pinned provider is currently disabled.
class DisabledProviderBanner extends StatelessWidget {
  const DisabledProviderBanner({super.key, required this.provider, required this.onOpenSettings});

  final ProviderConfiguration provider;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      margin: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 0),
      padding: const EdgeInsetsDirectional.all(12),
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.lg)),
      child: Row(
        children: [
          Icon(Icons.shield_rounded, size: AppIconSize.control, color: colors.warning),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              provider.isExternal
                  ? '"${provider.name}" is disabled. External AI providers require opt-in consent in Settings.'
                  : '"${provider.name}" is currently disabled. Enable it in Settings to resume chatting.',
              style: textTheme.bodySmall!.copyWith(color: colors.foreground),
            ),
          ),
          const SizedBox(width: 8),
          ShadButton.secondary(size: ShadButtonSize.sm, onPressed: onOpenSettings, child: const Text('Settings')),
        ],
      ),
    );
  }
}

/// Result returned from [showConversationProviderModelPickerDialog].
typedef ProviderModelSelection = ({
  ProviderConfiguration provider,
  String modelId,
  ModelReasoningProfile reasoningProfile,
  List<ModelAsset> installedChatModels,
});

/// Opens the per-conversation provider, model, and reasoning-profile picker dialog.
Future<ProviderModelSelection?> showConversationProviderModelPickerDialog(
  BuildContext context,
  WidgetRef ref, {
  required AgentConversation? conversation,
  required List<ProviderConfiguration> usableProviders,
  required ProviderConfiguration? activeProvider,
}) async {
  var selectedProvider = activeProvider != null && usableProviders.any((p) => p.id == activeProvider.id)
      ? activeProvider
      : usableProviders.first;
  final modelController = TextEditingController(
    text: (conversation?.providerId == selectedProvider.id && (conversation?.modelId?.isNotEmpty ?? false))
        ? conversation!.modelId!
        : selectedProvider.modelIdentifier,
  );
  final installedChatModels = [
    for (final m in ref.read(installedModelsProvider).asData?.value ?? const <ModelAsset>[])
      if (m.role == ModelRole.chatLlm && m.format.isChatLlmFormat) m,
  ];
  final localConfigsById = <String, LocalModelConfig>{};
  for (final m in installedChatModels) {
    final cfgRow = await ref.read(modelRepositoryProvider).getConfigurationForModel(m.id, ModelRole.chatLlm);
    final parsed = LocalModelConfig.tryParseJsonString(cfgRow?.configurationJson);
    if (parsed != null) {
      localConfigsById[m.id] = parsed;
    }
  }
  if (!context.mounted) {
    modelController.dispose();
    return null;
  }

  ModelReasoningProfile initialProfileFor(ProviderConfiguration p, String modelId) {
    if (p.isInAppLocal) {
      return localConfigsById[modelId.trim()]?.reasoningProfile ?? ModelReasoningProfile.auto;
    }
    return p.settings.reasoningProfile;
  }

  var selectedReasoningProfile = initialProfileFor(selectedProvider, modelController.text);
  var discovered = selectedProvider.isInAppLocal
      ? [
          for (final m in installedChatModels)
            DiscoveredModel(
              id: m.id,
              displayName: m.name,
              sizeBytes: m.modelSize,
              family: m.modelArchitecture,
              quantization: m.quantization,
            ),
        ]
      : const <DiscoveredModel>[];
  var discovering = false;

  final result = await showDialog<({ProviderConfiguration provider, String modelId, ModelReasoningProfile reasoningProfile})>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) {
        final colors = ShadTheme.of(context).colorScheme;
        final textTheme = Theme.of(context).textTheme;
        final currentModelText = modelController.text.trim().isEmpty ? selectedProvider.modelIdentifier : modelController.text.trim();
        final matchedLocalAsset = selectedProvider.isInAppLocal
            ? installedChatModels.where((m) => m.id == currentModelText).firstOrNull
            : null;
        final reasoningInfo = ModelReasoningDetector.resolve(
          profile: selectedReasoningProfile,
          modelId: matchedLocalAsset?.id ?? currentModelText,
          modelName: matchedLocalAsset?.name,
          architecture: matchedLocalAsset?.modelArchitecture,
          ggufMetadata: matchedLocalAsset?.ggufMetadata,
        );

        Future<void> runDiscover() async {
          setDialogState(() => discovering = true);
          try {
            final list = await ref.read(aiProviderManagerProvider.notifier).discoverModels(selectedProvider);
            if (context.mounted) {
              setDialogState(() {
                discovered = list;
                if (modelController.text.trim().isEmpty && list.isNotEmpty) {
                  modelController.text = list.first.id;
                }
              });
            }
          } on UserFacingException catch (e) {
            showAppToast(e.message, type: ToastificationType.error);
          } finally {
            if (context.mounted) setDialogState(() => discovering = false);
          }
        }

        return AppDialog(
          title: 'Conversation provider & model',
          maxWidth: 460,
          actions: [
            ShadButton.ghost(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
            ShadButton(
              key: const Key('chat_provider_picker_apply_button'),
              onPressed: () => Navigator.of(
                dialogContext,
              ).pop((provider: selectedProvider, modelId: currentModelText, reasoningProfile: selectedReasoningProfile)),
              child: const Text('Apply'),
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Switching chat providers changes only this conversation — your local search & embedding index is never rebuilt.',
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
              ),
              const SizedBox(height: 12),
              Text('Provider', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              ShadSelect<String>(
                key: const Key('chat_provider_picker_select'),
                initialValue: selectedProvider.id,
                onChanged: (id) {
                  if (id == null) return;
                  final next = usableProviders.firstWhere((p) => p.id == id);
                  setDialogState(() {
                    selectedProvider = next;
                    modelController.text = next.modelIdentifier;
                    selectedReasoningProfile = initialProfileFor(next, next.modelIdentifier);
                    discovered = next.isInAppLocal
                        ? [
                            for (final m in installedChatModels)
                              DiscoveredModel(
                                id: m.id,
                                displayName: m.name,
                                sizeBytes: m.modelSize,
                                family: m.modelArchitecture,
                                quantization: m.quantization,
                              ),
                          ]
                        : const [];
                  });
                },
                selectedOptionBuilder: (_, id) {
                  final p = usableProviders.firstWhere((item) => item.id == id, orElse: () => selectedProvider);
                  return Text(
                    '${p.name} (${p.isExternal ? 'External' : 'Local'})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                  );
                },
                options: [
                  for (final p in usableProviders)
                    ShadOption(value: p.id, child: Text('${p.name} · ${p.isExternal ? 'External API' : p.providerType.shortLabel}')),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: Text('Model', style: AppDialog.fieldLabelStyle(colors))),
                  if (selectedProvider.providerType.supportsModelDiscovery)
                    ShadButton.ghost(
                      size: ShadButtonSize.sm,
                      enabled: !discovering,
                      onPressed: () => unawaited(runDiscover()),
                      child: Text(discovering ? 'Loading...' : 'Discover'),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              ShadInput(
                key: const Key('chat_provider_picker_model_input'),
                controller: modelController,
                placeholder: Text(selectedProvider.modelIdentifier),
                onChanged: (_) => setDialogState(() {
                  if (selectedProvider.isInAppLocal) {
                    selectedReasoningProfile = initialProfileFor(selectedProvider, modelController.text);
                  }
                }),
              ),
              if (discovered.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in discovered.take(10))
                      Material(
                        color: modelController.text.trim() == m.id ? colors.primary : colors.secondary,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => setDialogState(() {
                            modelController.text = m.id;
                            if (selectedProvider.isInAppLocal) {
                              selectedReasoningProfile = initialProfileFor(selectedProvider, m.id);
                            }
                          }),
                          child: Padding(
                            padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                            child: Text(
                              m.label,
                              style: textTheme.labelMedium!.copyWith(
                                color: modelController.text.trim() == m.id ? colors.primaryForeground : colors.foreground,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Text('Model reasoning type', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final profile in ModelReasoningProfile.values) ...[
                    if (profile != ModelReasoningProfile.auto) const SizedBox(width: 8),
                    Expanded(
                      child: Material(
                        color: selectedReasoningProfile == profile ? colors.primary : colors.secondary,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: Key('chat_picker_reasoning_${profile.name}'),
                          onTap: () => setDialogState(() => selectedReasoningProfile = profile),
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 40),
                            child: Center(
                              child: Text(
                                profile.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelMedium!.copyWith(
                                  color: selectedReasoningProfile == profile ? colors.primaryForeground : colors.foreground,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Text(
                selectedReasoningProfile == ModelReasoningProfile.auto
                    ? (reasoningInfo.isUnknown
                          ? 'Could not auto-detect this model. Pick Non-reasoning or Reasoning above.'
                          : 'Auto-detected as ${reasoningInfo.effectiveLabel} (${reasoningInfo.reason}).')
                    : (selectedReasoningProfile == ModelReasoningProfile.nonReasoning
                          ? 'Uses the structured non-reasoning system prompt.'
                          : 'Uses the standard reasoning system prompt.'),
                key: const Key('chat_picker_reasoning_helper'),
                style: textTheme.bodySmall!.copyWith(
                  color: (selectedReasoningProfile == ModelReasoningProfile.auto && reasoningInfo.isUnknown)
                      ? colors.warning
                      : colors.mutedForeground,
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
  modelController.dispose();

  if (result == null) return null;
  return (
    provider: result.provider,
    modelId: result.modelId,
    reasoningProfile: result.reasoningProfile,
    installedChatModels: installedChatModels,
  );
}
