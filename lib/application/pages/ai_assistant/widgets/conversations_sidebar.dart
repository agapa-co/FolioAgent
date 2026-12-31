import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Conversation list sidebar / drawer for [AiAssistantScreen].
class ConversationsSidebar extends StatelessWidget {
  const ConversationsSidebar({
    super.key,
    required this.conversations,
    required this.activeConversationId,
    required this.providersById,
    required this.onSelect,
    required this.onCreateNew,
    required this.onRename,
    this.onTogglePin,
    this.onExportMarkdown,
    required this.onDelete,
    required this.onClearAllHistory,
  });

  final List<AgentConversation> conversations;
  final String? activeConversationId;
  final Map<String, ProviderConfiguration> providersById;
  final ValueChanged<String> onSelect;
  final VoidCallback onCreateNew;
  final Future<void> Function(AgentConversation conversation, String newTitle) onRename;
  final Future<void> Function(AgentConversation conversation)? onTogglePin;
  final Future<void> Function(AgentConversation conversation)? onExportMarkdown;
  final Future<void> Function(AgentConversation conversation) onDelete;
  final Future<void> Function() onClearAllHistory;

  Future<void> _promptRename(BuildContext context, AgentConversation conversation) async {
    final controller = TextEditingController(text: conversation.title);
    final updated = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AppDialog(
        title: 'Rename conversation',
        maxWidth: 420,
        actions: [
          ShadButton.ghost(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
          ShadButton(
            key: const Key('rename_conversation_confirm_button'),
            onPressed: () => Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
        child: ShadInput(
          key: const Key('rename_conversation_input'),
          controller: controller,
          autofocus: true,
          placeholder: const Text('Conversation title'),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value.trim()),
        ),
      ),
    );
    controller.dispose();
    if (updated != null && updated.isNotEmpty) {
      await onRename(conversation, updated);
    }
  }

  Future<void> _promptDelete(BuildContext context, AgentConversation conversation) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete conversation?',
      message: 'This permanently deletes "${conversation.title}" and its local message history.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (confirmed) {
      await onDelete(conversation);
    }
  }

  Future<void> _promptClearAll(BuildContext context) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Clear all conversation history?',
      message:
          'All saved conversations and messages will be permanently removed from local storage. Your indexed documents remain untouched.',
      confirmLabel: 'Clear all',
      destructive: true,
    );
    if (confirmed) {
      await onClearAllHistory();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ColoredBox(
      color: colors.background,
      child: Padding(
        padding: EdgeInsetsDirectional.only(top: topInset + 12, bottom: bottomInset + 12, start: 12, end: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ShadButton(
              key: const Key('chat_new_conversation_button'),
              size: ShadButtonSize.sm,
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
              leading: const Icon(Icons.add_rounded, size: AppIconSize.control),
              onPressed: onCreateNew,
              child: const Flexible(child: Text('New chat', maxLines: 1, overflow: TextOverflow.ellipsis)),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
              child: Semantics(
                header: true,
                child: Text('Conversations', style: textTheme.titleSmall!.copyWith(color: colors.mutedForeground)),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: conversations.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsetsDirectional.all(16),
                        child: Text(
                          'Start a new conversation to chat with a configured local or opt-in AI provider.',
                          textAlign: TextAlign.center,
                          style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: conversations.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 4),
                      itemBuilder: (context, index) {
                        final conv = conversations[index];
                        final selected = conv.id == activeConversationId;
                        final provider = conv.providerId != null ? providersById[conv.providerId!] : null;
                        final subtitleParts = <String>[
                          if (provider != null) provider.name,
                          if (conv.modelId != null && conv.modelId!.isNotEmpty) conv.modelId!,
                          formatTimestamp(conv.updatedAt),
                        ];

                        return Semantics(
                          selected: selected,
                          child: Material(
                            color: selected ? colors.secondary : Colors.transparent,
                            borderRadius: BorderRadius.circular(AppRadii.lg),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: Key('conversation_item_${conv.id}'),
                              onTap: () => onSelect(conv.id),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 56),
                                child: Padding(
                                  padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 4, 8),
                                  child: Row(
                                    children: [
                                      Icon(
                                        provider?.isExternal == true ? Icons.cloud_upload_rounded : Icons.chat_bubble_outline_rounded,
                                        size: AppIconSize.control,
                                        color: provider?.isExternal == true
                                            ? colors.warning
                                            : (selected ? colors.foreground : colors.mutedForeground),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              conv.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: textTheme.titleSmall!.copyWith(
                                                color: colors.foreground,
                                                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                                              ),
                                            ),
                                            if (subtitleParts.isNotEmpty) ...[
                                              const SizedBox(height: 2),
                                              Text(
                                                subtitleParts.join(' · '),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: textTheme.bodySmall!.copyWith(
                                                  color: colors.mutedForeground,
                                                  fontFeatures: const [FontFeature.tabularFigures()],
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      PopupMenuButton<String>(
                                        key: Key('conversation_menu_${conv.id}'),
                                        useRootNavigator: true,
                                        tooltip: 'Conversation options',
                                        icon: Icon(Icons.more_vert_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                                        onSelected: (action) {
                                          if (action == 'pin' && onTogglePin != null) {
                                            unawaited(onTogglePin!(conv));
                                          } else if (action == 'export' && onExportMarkdown != null) {
                                            unawaited(onExportMarkdown!(conv));
                                          } else if (action == 'rename') {
                                            unawaited(_promptRename(context, conv));
                                          } else if (action == 'delete') {
                                            unawaited(_promptDelete(context, conv));
                                          }
                                        },
                                        itemBuilder: (_) => [
                                          if (onTogglePin != null)
                                            PopupMenuItem(
                                              value: 'pin',
                                              child: Row(
                                                children: [
                                                  Icon(
                                                    Icons.push_pin_rounded,
                                                    size: AppIconSize.control,
                                                    color: conv.isPinned ? colors.primary : colors.foreground,
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Expanded(
                                                    child: Text(
                                                      conv.isPinned ? 'Unpin' : 'Pin to top',
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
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
                                                  const Expanded(
                                                    child: Text('Export Markdown', maxLines: 1, overflow: TextOverflow.ellipsis),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          PopupMenuItem(
                                            value: 'rename',
                                            child: Row(
                                              children: [
                                                Icon(Icons.edit_rounded, size: AppIconSize.control, color: colors.foreground),
                                                const SizedBox(width: 8),
                                                const Expanded(child: Text('Rename', maxLines: 1, overflow: TextOverflow.ellipsis)),
                                              ],
                                            ),
                                          ),
                                          PopupMenuItem(
                                            value: 'delete',
                                            child: Row(
                                              children: [
                                                Icon(Icons.delete_outline_rounded, size: AppIconSize.control, color: colors.destructive),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Text(
                                                    'Delete',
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
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (conversations.isNotEmpty) ...[
              const SizedBox(height: 8),
              ShadButton.ghost(
                key: const Key('chat_clear_all_history_button'),
                size: ShadButtonSize.sm,
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
                foregroundColor: colors.destructive,
                leading: Icon(Icons.delete_sweep_rounded, size: AppIconSize.control, color: colors.destructive),
                onPressed: () => unawaited(_promptClearAll(context)),
                child: const Flexible(child: Text('Clear all history', maxLines: 1, overflow: TextOverflow.ellipsis)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
