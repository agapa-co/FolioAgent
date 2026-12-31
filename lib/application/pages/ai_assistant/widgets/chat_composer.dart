import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/pages/ai_assistant/widgets/chat_message_list.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Bottom message composer for [AiAssistantScreen]: multiline prompt input,
/// operating mode menu, retrieval scope pill, guided workflows picker, and
/// Send/Stop button.
class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    this.focusNode,
    required this.bottomPadding,
    required this.isStreaming,
    required this.canSend,
    required this.placeholder,
    required this.activeMode,
    required this.retrievalSettings,
    required this.onSelectMode,
    required this.onConfigureScope,
    required this.onPickGuidedTask,
    required this.onSend,
    required this.onStop,
    this.attachments = const [],
    this.onAttachFile,
    this.onRemoveAttachment,
    this.onPromoteAttachment,
    this.customWorkflows = const [],
    this.onRunCustomWorkflow,
    this.onManageCustomWorkflows,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final double bottomPadding;
  final bool isStreaming;
  final bool canSend;
  final String placeholder;
  final AgentMode activeMode;
  final ConversationRetrievalSettings retrievalSettings;
  final ValueChanged<AgentMode> onSelectMode;
  final VoidCallback onConfigureScope;
  final ValueChanged<AgentWorkflowKind> onPickGuidedTask;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final List<EphemeralAttachment> attachments;
  final VoidCallback? onAttachFile;
  final ValueChanged<EphemeralAttachment>? onRemoveAttachment;
  final ValueChanged<EphemeralAttachment>? onPromoteAttachment;
  final List<CustomAgentWorkflow> customWorkflows;
  final ValueChanged<CustomAgentWorkflow>? onRunCustomWorkflow;
  final VoidCallback? onManageCustomWorkflows;

  IconData _iconForMode(AgentMode mode) => switch (mode) {
    AgentMode.documentOnly => Icons.menu_book_rounded,
    AgentMode.hybrid => Icons.hub_rounded,
    AgentMode.generalAssistant => Icons.chat_rounded,
  };

  String _scopeLabel() {
    if (!retrievalSettings.hasCustomScope) return 'All folders';
    final parts = <String>[];
    if (retrievalSettings.folderIds.isNotEmpty) {
      final n = retrievalSettings.folderIds.length;
      parts.add('$n ${n == 1 ? 'folder' : 'folders'}');
    }
    if (retrievalSettings.fileTypes.isNotEmpty) {
      parts.add(retrievalSettings.fileTypes.map((e) => e.toUpperCase()).take(2).join(', '));
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasCustomScope = retrievalSettings.hasCustomScope;

    return CenteredPageBody(
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(16, 8, 16, bottomPadding),
        child: Container(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
          decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (attachments.isNotEmpty) ...[
                SingleChildScrollView(
                  key: const Key('chat_ephemeral_attachments_strip'),
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < attachments.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Container(
                          key: Key('chat_attachment_chip_${attachments[i].id}'),
                          padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 4, 4),
                          decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                attachments[i].isImage ? Icons.image_rounded : Icons.attach_file_rounded,
                                size: AppIconSize.inline,
                                color: colors.foreground,
                              ),
                              const SizedBox(width: 4),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 160),
                                child: Text(
                                  attachments[i].fileName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.labelMedium!.copyWith(color: colors.foreground),
                                ),
                              ),
                              if (onPromoteAttachment != null)
                                IconButton(
                                  key: Key('chat_attachment_promote_${attachments[i].id}'),
                                  tooltip: 'Promote to Library Inbox',
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsetsDirectional.zero,
                                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                  icon: Icon(Icons.drive_file_move_rounded, size: AppIconSize.inline, color: colors.primary),
                                  onPressed: isStreaming ? null : () => onPromoteAttachment!(attachments[i]),
                                ),
                              if (onRemoveAttachment != null)
                                IconButton(
                                  key: Key('chat_attachment_remove_${attachments[i].id}'),
                                  tooltip: 'Remove attachment',
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsetsDirectional.zero,
                                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                  icon: Icon(Icons.close_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                                  onPressed: isStreaming ? null : () => onRemoveAttachment!(attachments[i]),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
              TextField(
                key: const Key('chat_prompt_input'),
                controller: controller,
                focusNode: focusNode,
                enabled: canSend && !isStreaming,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) {
                  if (canSend && !isStreaming) onSend();
                },
                style: textTheme.bodyLarge!.copyWith(color: colors.foreground),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: placeholder,
                  hintStyle: textTheme.bodyLarge!.copyWith(color: colors.mutedForeground),
                  contentPadding: const EdgeInsetsDirectional.symmetric(vertical: 8),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PopupMenuButton<AgentMode>(
                            key: const Key('chat_mode_menu'),
                            useRootNavigator: true,
                            tooltip: 'Assistant mode',
                            initialValue: activeMode,
                            onSelected: onSelectMode,
                            itemBuilder: (_) => [
                              for (final mode in AgentMode.values)
                                PopupMenuItem(
                                  key: Key('chat_mode_${mode.storageKey}'),
                                  value: mode,
                                  child: Row(
                                    children: [
                                      Icon(_iconForMode(mode), size: AppIconSize.control, color: colors.foreground),
                                      const SizedBox(width: 8),
                                      Expanded(child: Text(mode.displayName)),
                                      if (mode == activeMode) Icon(Icons.check_rounded, size: AppIconSize.inline, color: colors.primary),
                                    ],
                                  ),
                                ),
                            ],
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.pill)),
                              child: Padding(
                                padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(_iconForMode(activeMode), size: AppIconSize.inline, color: colors.foreground),
                                    const SizedBox(width: 4),
                                    Text(
                                      activeMode.displayName,
                                      style: textTheme.labelMedium!.copyWith(
                                        color: colors.foreground,
                                        leadingDistribution: TextLeadingDistribution.even,
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    Icon(Icons.keyboard_arrow_down_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Material(
                            color: hasCustomScope ? colors.primary : colors.secondary,
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: const Key('chat_retrieval_scope_button'),
                              onTap: onConfigureScope,
                              borderRadius: BorderRadius.circular(AppRadii.pill),
                              child: Padding(
                                padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.filter_alt_rounded,
                                      size: AppIconSize.inline,
                                      color: hasCustomScope ? colors.primaryForeground : colors.foreground,
                                    ),
                                    const SizedBox(width: 4),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(maxWidth: 160),
                                      child: Text(
                                        _scopeLabel(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: textTheme.labelMedium!.copyWith(
                                          color: hasCustomScope ? colors.primaryForeground : colors.foreground,
                                          leadingDistribution: TextLeadingDistribution.even,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (onAttachFile != null) ...[
                            const SizedBox(width: 4),
                            IconButton(
                              key: const Key('chat_attach_file_button'),
                              tooltip: 'Attach unindexed file or image (Quick Ask)',
                              icon: Icon(Icons.attach_file_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                              onPressed: isStreaming ? null : onAttachFile,
                            ),
                          ],
                          const SizedBox(width: 4),
                          PopupMenuButton<Object>(
                            key: const Key('chat_guided_tasks_button'),
                            useRootNavigator: true,
                            tooltip: 'Guided & custom workflows',
                            enabled: !isStreaming,
                            icon: Icon(Icons.auto_awesome_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                            onSelected: (selected) {
                              if (selected is AgentWorkflowKind) {
                                onPickGuidedTask(selected);
                              } else if (selected is CustomAgentWorkflow) {
                                onRunCustomWorkflow?.call(selected);
                              } else if (selected == 'manage_custom_workflows') {
                                onManageCustomWorkflows?.call();
                              }
                            },
                            itemBuilder: (_) => [
                              for (final kind in AgentWorkflowKind.values)
                                PopupMenuItem<Object>(
                                  value: kind,
                                  child: Row(
                                    children: [
                                      Icon(iconForAgentWorkflow(kind), size: AppIconSize.control, color: colors.foreground),
                                      const SizedBox(width: 8),
                                      Expanded(child: Text(kind.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                    ],
                                  ),
                                ),
                              if (customWorkflows.isNotEmpty) ...[
                                const PopupMenuDivider(),
                                for (final wf in customWorkflows)
                                  PopupMenuItem<Object>(
                                    key: Key('chat_custom_workflow_menu_${wf.id}'),
                                    value: wf,
                                    child: Row(
                                      children: [
                                        Icon(Icons.bolt_rounded, size: AppIconSize.control, color: colors.primary),
                                        const SizedBox(width: 8),
                                        Expanded(child: Text(wf.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                      ],
                                    ),
                                  ),
                              ],
                              if (onManageCustomWorkflows != null) ...[
                                const PopupMenuDivider(),
                                PopupMenuItem<Object>(
                                  key: const Key('chat_manage_custom_workflows_item'),
                                  value: 'manage_custom_workflows',
                                  child: Row(
                                    children: [
                                      Icon(Icons.tune_rounded, size: AppIconSize.control, color: colors.foreground),
                                      const SizedBox(width: 8),
                                      const Expanded(child: Text('Custom workflows...')),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (isStreaming)
                    ShadButton.destructive(
                      key: const Key('chat_stop_button'),
                      size: ShadButtonSize.sm,
                      leading: const Icon(Icons.stop_rounded, size: AppIconSize.control),
                      onPressed: onStop,
                      child: const Text('Stop'),
                    )
                  else
                    ShadButton(
                      key: const Key('chat_send_button'),
                      size: ShadButtonSize.sm,
                      enabled: canSend,
                      leading: const Icon(Icons.arrow_upward_rounded, size: AppIconSize.control),
                      onPressed: onSend,
                      child: const Text('Send'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
