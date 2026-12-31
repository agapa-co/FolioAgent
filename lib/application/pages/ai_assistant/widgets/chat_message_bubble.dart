import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/status/live_pulse_dot.dart';
import 'package:folio_agent/application/pages/ai_assistant/widgets/citation_cards_section.dart';
import 'package:folio_agent/application/pages/ai_assistant/widgets/markdown_message_view.dart';
import 'package:folio_agent/application/pages/ai_assistant/widgets/tool_activity_inspector.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/services/ai/orchestration/conversation_branch_helper.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Ink-compliant message card rendering user prompts, assistant Markdown replies,
/// collapsible Tool Activity inspection, clickable verified source citations
///, token counts, copy actions, and regenerate controls.
class ChatMessageBubble extends StatelessWidget {
  const ChatMessageBubble({
    super.key,
    required this.message,
    this.highlightQuery = '',
    this.isActiveSearchMatch = false,
    this.canRegenerate = false,
    this.onRegenerate,
    this.onEditUserMessage,
    this.branchInfo,
    this.onSelectBranch,
    this.onCitationTap,
    this.onCitationContextMenu,
    this.onManageMemory,
    this.onUndoMemoryUpdate,
  });

  final AgentMessage message;
  final String highlightQuery;
  final bool isActiveSearchMatch;
  final bool canRegenerate;
  final VoidCallback? onRegenerate;
  final VoidCallback? onEditUserMessage;
  final MessageBranchInfo? branchInfo;
  final ValueChanged<String>? onSelectBranch;
  final ValueChanged<AgentCitation>? onCitationTap;
  final void Function(AgentCitation citation, Offset globalPosition)? onCitationContextMenu;
  final VoidCallback? onManageMemory;
  final ValueChanged<AgentToolActivityRecord>? onUndoMemoryUpdate;

  Future<void> _copyMessage() async {
    await Clipboard.setData(ClipboardData(text: message.content));
    showAppToast('Response copied to clipboard');
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isUser = message.role == ChatMessageRole.user;

    final surfaceColor = isUser ? colors.secondary : colors.card;
    final roleLabel = isUser ? 'You' : 'Assistant';

    return Align(
      alignment: isUser ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Container(
          key: Key('chat_message_${message.id}'),
          decoration: BoxDecoration(
            color: surfaceColor,
            borderRadius: BorderRadius.circular(AppRadii.xl),
            border: isActiveSearchMatch ? Border.all(color: colors.ring, width: 2) : null,
          ),
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Icon(
                    message.isError ? Icons.error_outline_rounded : (isUser ? Icons.person_rounded : Icons.auto_awesome_rounded),
                    size: AppIconSize.inline,
                    color: message.isError ? colors.destructive : colors.mutedForeground,
                  ),
                  Text(
                    roleLabel,
                    style: textTheme.labelMedium!.copyWith(
                      color: message.isError ? colors.destructive : colors.mutedForeground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    formatTimestamp(message.createdAt),
                    style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                  if (message.tokenUsage != null && message.tokenUsage!.totalTokens > 0)
                    Text(
                      '${message.tokenUsage!.isEstimated ? '~' : ''}${message.tokenUsage!.totalTokens} tok',
                      style: textTheme.bodySmall!.copyWith(
                        color: colors.mutedForeground,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
              if (!isUser && message.toolActivities.isNotEmpty) ...[
                const SizedBox(height: 8),
                ToolActivityInspector(inspectorId: message.id, activities: message.toolActivities),
              ],
              const SizedBox(height: 8),
              if (message.isError)
                Text(message.content, style: textTheme.bodyMedium!.copyWith(color: colors.destructive))
              else
                MarkdownMessageView(
                  markdown: message.content,
                  highlightQuery: highlightQuery,
                  citations: message.citations,
                  onCitationTap: onCitationTap,
                ),
              if (!isUser && message.citations.isNotEmpty && onCitationTap != null)
                CitationCardsSection(
                  citations: message.citations,
                  onCitationTap: onCitationTap!,
                  onCitationContextMenu: onCitationContextMenu,
                ),
              if (!isUser) ...[
                for (final memAct in message.toolActivities.where(
                  (a) => a.succeeded && (a.toolName == 'save_memory' || a.toolName == 'update_memory' || a.toolName == 'delete_memory'),
                )) ...[
                  const SizedBox(height: 8),
                  _MemoryUpdatedChip(
                    activity: memAct,
                    onManage: onManageMemory,
                    onUndo: onUndoMemoryUpdate == null ? null : () => onUndoMemoryUpdate!(memAct),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ShadButton.ghost(
                      key: Key('chat_copy_msg_${message.id}'),
                      size: ShadButtonSize.sm,
                      padding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
                      leading: Icon(Icons.content_copy_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                      onPressed: _copyMessage,
                      child: Text('Copy', style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground)),
                    ),
                    if (canRegenerate && onRegenerate != null) ...[
                      const SizedBox(width: 4),
                      ShadButton.ghost(
                        key: const Key('chat_regenerate_button'),
                        size: ShadButtonSize.sm,
                        padding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
                        leading: Icon(Icons.refresh_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                        onPressed: onRegenerate,
                        child: Text('Regenerate', style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground)),
                      ),
                    ],
                  ],
                ),
              ],
              if (isUser && onEditUserMessage != null) ...[
                const SizedBox(height: 8),
                ShadButton.ghost(
                  key: Key('chat_edit_msg_${message.id}'),
                  size: ShadButtonSize.sm,
                  padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
                  leading: Icon(Icons.edit_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                  onPressed: onEditUserMessage,
                  child: Text('Edit & branch', style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground)),
                ),
              ],
              if (branchInfo != null && branchInfo!.hasMultipleBranches && onSelectBranch != null) ...[
                const SizedBox(height: 8),
                Row(
                  key: Key('chat_branch_switcher_${message.id}'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      padding: EdgeInsetsDirectional.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      tooltip: 'Previous branch',
                      icon: Icon(Icons.chevron_left_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                      onPressed: branchInfo!.canGoPrevious ? () => onSelectBranch!(branchInfo!.previousSiblingId!) : null,
                    ),
                    Text(
                      branchInfo!.compactLabel,
                      style: textTheme.labelSmall!.copyWith(
                        color: colors.mutedForeground,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    IconButton(
                      padding: EdgeInsetsDirectional.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      tooltip: 'Next branch',
                      icon: Icon(Icons.chevron_right_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                      onPressed: branchInfo!.canGoNext ? () => onSelectBranch!(branchInfo!.nextSiblingId!) : null,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MemoryUpdatedChip extends StatefulWidget {
  const _MemoryUpdatedChip({required this.activity, this.onManage, this.onUndo});

  final AgentToolActivityRecord activity;
  final VoidCallback? onManage;
  final VoidCallback? onUndo;

  @override
  State<_MemoryUpdatedChip> createState() => _MemoryUpdatedChipState();
}

class _MemoryUpdatedChipState extends State<_MemoryUpdatedChip> {
  bool _undone = false;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final label = _undone ? 'Memory change undone' : (widget.activity.summary.isNotEmpty ? widget.activity.summary : 'Memory updated');

    return Container(
      key: Key('memory_updated_chip_${widget.activity.callId}'),
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
      child: Row(
        children: [
          Icon(Icons.psychology_rounded, size: AppIconSize.inline, color: colors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall!.copyWith(color: colors.foreground),
            ),
          ),
          if (!_undone && widget.onUndo != null) ...[
            const SizedBox(width: 4),
            ShadButton.ghost(
              key: Key('memory_undo_button_${widget.activity.callId}'),
              size: ShadButtonSize.sm,
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
              onPressed: () {
                setState(() => _undone = true);
                widget.onUndo!();
              },
              child: const Text('Undo'),
            ),
          ],
          if (widget.onManage != null) ...[
            const SizedBox(width: 2),
            ShadButton.ghost(
              key: Key('memory_manage_button_${widget.activity.callId}'),
              size: ShadButtonSize.sm,
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
              onPressed: widget.onManage,
              child: const Text('Edit'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Live streaming assistant turn card displayed while RAG retrieval, tool steps,
/// and model tokens arrive.
class StreamingAssistantBubble extends StatelessWidget {
  const StreamingAssistantBubble({
    super.key,
    required this.text,
    required this.providerName,
    this.statusMessage,
    this.liveToolActivities = const [],
  });

  final String text;
  final String providerName;
  final String? statusMessage;
  final List<AgentToolActivityRecord> liveToolActivities;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final headerText = (statusMessage != null && statusMessage!.trim().isNotEmpty) ? statusMessage! : 'Generating with $providerName...';

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Container(
          key: const Key('chat_streaming_bubble'),
          decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                container: true,
                liveRegion: true,
                excludeSemantics: true,
                label: headerText,
                child: Row(
                  children: [
                    const LivePulseDot(active: true),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        headerText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground),
                      ),
                    ),
                  ],
                ),
              ),
              if (liveToolActivities.isNotEmpty) ...[
                const SizedBox(height: 8),
                ToolActivityInspector(inspectorId: 'live_stream', activities: liveToolActivities, initiallyExpanded: true),
              ],
              if (text.isNotEmpty) ...[const SizedBox(height: 8), MarkdownMessageView(markdown: text, isStreaming: true)],
            ],
          ),
        ),
      ),
    );
  }
}
