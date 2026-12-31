import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/ai_assistant/widgets/chat_message_bubble.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Shared icon lookup for guided AI workflows across the empty state and composer menu.
IconData iconForAgentWorkflow(AgentWorkflowKind kind) => switch (kind) {
  AgentWorkflowKind.summarizeDocument => Icons.summarize_rounded,
  AgentWorkflowKind.summarizeFolder => Icons.folder_copy_rounded,
  AgentWorkflowKind.compareDocuments => Icons.compare_arrows_rounded,
  AgentWorkflowKind.extractStructuredData => Icons.table_chart_rounded,
  AgentWorkflowKind.explainTechnicalDocument => Icons.school_rounded,
  AgentWorkflowKind.exportMarkdownReport => Icons.save_alt_rounded,
};

/// Ready-to-chat empty conversation state showing provider context and
/// quick-launch guided document workflow chips.
class ChatEmptyConversationView extends StatelessWidget {
  const ChatEmptyConversationView({
    super.key,
    required this.activeProvider,
    required this.effectiveModelLabel,
    required this.activeMode,
    required this.onPickGuidedWorkflow,
  });

  final ProviderConfiguration? activeProvider;
  final String effectiveModelLabel;
  final AgentMode activeMode;
  final ValueChanged<AgentWorkflowKind> onPickGuidedWorkflow;

  @override
  Widget build(BuildContext context) {
    return CenteredPageBody(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyState(
              key: const Key('chat_conversation_empty_state'),
              icon: Icons.chat_bubble_outline_rounded,
              title: activeProvider == null ? 'Enable an AI provider' : 'Ready to chat with ${activeProvider!.name}',
              subtitle: activeProvider == null
                  ? 'Configure or enable an on-device GGUF model, local server, or opt-in external API provider to start a conversation.'
                  : (activeProvider!.isExternal
                        ? 'External cloud provider active (${activeProvider!.normalizedEndpoint}). Only minimal selected excerpts and prompts leave your device.'
                        : (activeProvider!.isInAppLocal
                              ? 'Running 100% offline in-app with "$effectiveModelLabel" (${activeMode.displayName} mode).'
                              : 'Running locally against ${activeProvider!.normalizedEndpoint} (${activeMode.displayName} mode).')),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 24),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final kind in AgentWorkflowKind.values)
                    ShadButton.secondary(
                      key: Key('chat_quick_workflow_${kind.name}'),
                      size: ShadButtonSize.sm,
                      padding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
                      leading: Icon(iconForAgentWorkflow(kind), size: AppIconSize.inline),
                      onPressed: () => onPickGuidedWorkflow(kind),
                      child: Flexible(child: Text(kind.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Scrollable list of persisted conversation messages, context-cleared marker,
/// and live streaming assistant response bubble.
class ChatMessageList extends StatelessWidget {
  const ChatMessageList({
    super.key,
    required this.scrollController,
    required this.messages,
    required this.contextClearedAt,
    required this.highlightQuery,
    required this.activeMatchMessageId,
    required this.isStreaming,
    required this.streamingText,
    required this.streamingStatus,
    required this.liveToolActivities,
    required this.providerName,
    required this.onCitationTap,
    required this.onCitationContextMenu,
    required this.onManageMemory,
    required this.onUndoMemoryUpdate,
    required this.onRegenerate,
  });

  final ScrollController scrollController;
  final List<AgentMessage> messages;
  final DateTime? contextClearedAt;
  final String highlightQuery;
  final String? activeMatchMessageId;
  final bool isStreaming;
  final String streamingText;
  final String? streamingStatus;
  final List<AgentToolActivityRecord> liveToolActivities;
  final String providerName;
  final ValueChanged<AgentCitation> onCitationTap;
  final void Function(AgentCitation citation, Offset globalPosition) onCitationContextMenu;
  final VoidCallback onManageMemory;
  final ValueChanged<AgentToolActivityRecord> onUndoMemoryUpdate;
  final VoidCallback? onRegenerate;

  @override
  Widget build(BuildContext context) {
    final lastAssistantIndex = messages.lastIndexWhere((m) => m.role == ChatMessageRole.assistant);

    int? clearedMarkerBeforeIndex;
    if (contextClearedAt != null && messages.isNotEmpty) {
      var lastBefore = -1;
      for (var i = 0; i < messages.length; i++) {
        if (!messages[i].createdAt.toUtc().isAfter(contextClearedAt!.toUtc())) {
          lastBefore = i;
        }
      }
      if (lastBefore >= 0) {
        clearedMarkerBeforeIndex = lastBefore + 1;
      }
    }

    return CenteredPageBody(
      child: ListView(
        controller: scrollController,
        padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 16),
        children: [
          for (var i = 0; i < messages.length; i++) ...[
            if (clearedMarkerBeforeIndex == i) const _ContextClearedDivider(),
            if (i > 0) const SizedBox(height: 12),
            ChatMessageBubble(
              message: messages[i],
              highlightQuery: highlightQuery,
              isActiveSearchMatch: messages[i].id == activeMatchMessageId,
              canRegenerate: !isStreaming && i == lastAssistantIndex,
              onRegenerate: onRegenerate,
              onCitationTap: onCitationTap,
              onCitationContextMenu: onCitationContextMenu,
              onManageMemory: onManageMemory,
              onUndoMemoryUpdate: onUndoMemoryUpdate,
            ),
          ],
          if (clearedMarkerBeforeIndex == messages.length) const _ContextClearedDivider(),
          if (isStreaming) ...[
            if (messages.isNotEmpty) const SizedBox(height: 12),
            StreamingAssistantBubble(
              text: streamingText,
              providerName: providerName,
              statusMessage: streamingStatus,
              liveToolActivities: liveToolActivities,
            ),
          ],
        ],
      ),
    );
  }
}

class _ContextClearedDivider extends StatelessWidget {
  const _ContextClearedDivider();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsetsDirectional.symmetric(vertical: 12),
      child: Center(
        child: StatusPill(
          key: Key('chat_context_cleared_badge'),
          label: 'Context cleared · earlier messages excluded',
          icon: Icons.cleaning_services_rounded,
          tone: StatusPillTone.neutral,
        ),
      ),
    );
  }
}
