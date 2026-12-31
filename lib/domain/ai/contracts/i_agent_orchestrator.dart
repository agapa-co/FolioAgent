import 'package:folio_agent/domain/ai/entities/chat_models.dart';
import 'package:folio_agent/domain/ai/entities/conversation_models.dart';
import 'package:folio_agent/domain/ai/entities/ephemeral_attachment.dart';
import 'package:folio_agent/domain/ai/contracts/i_tool_executor.dart';
import 'package:folio_agent/domain/ai/entities/provider_configuration.dart';

/// Input parameters for a single orchestrated assistant turn.
class AgentTurnRequest {
  final String conversationId;
  final String userPrompt;
  final ProviderConfiguration provider;
  final String? modelOverride;
  final AgentMode agentMode;
  final ConversationRetrievalSettings? retrievalSettings;
  final bool persistUserMessage;
  final String? parentMessageId;
  final String? branchLabel;
  final List<ChatImageAttachment> images;

  const AgentTurnRequest({
    required this.conversationId,
    required this.userPrompt,
    required this.provider,
    this.modelOverride,
    this.agentMode = AgentMode.hybrid,
    this.retrievalSettings,
    this.persistUserMessage = true,
    this.parentMessageId,
    this.branchLabel,
    this.images = const [],
  });
}

/// Sealed event stream emitted by [IAgentOrchestrator.runTurn].
sealed class AgentTurnEvent {
  const AgentTurnEvent();
}

/// Incremental text delta streamed by the active provider.
class AgentTextDeltaEvent extends AgentTurnEvent {
  final String textDelta;
  final String accumulatedText;

  const AgentTextDeltaEvent({required this.textDelta, required this.accumulatedText});
}

/// Live stage status update emitted during multi-step RAG retrieval & tool loops.
class AgentStatusEvent extends AgentTurnEvent {
  final String statusMessage;

  const AgentStatusEvent({required this.statusMessage});
}

/// Transparent status update emitted when a tool starts or finishes.
class AgentToolActivityEvent extends AgentTurnEvent {
  final String toolName;
  final String status;
  final AgentToolResult? result;
  final AgentToolActivityRecord? record;

  const AgentToolActivityEvent({required this.toolName, required this.status, this.result, this.record});
}

/// Verified document citations attached to the assistant response.
class AgentCitationsEvent extends AgentTurnEvent {
  final List<AgentCitation> citations;

  const AgentCitationsEvent({required this.citations});
}

/// Terminal event emitted when the assistant turn finishes (or stops cleanly).
class AgentTurnCompletedEvent extends AgentTurnEvent {
  final AgentMessage assistantMessage;
  final bool wasCancelled;

  const AgentTurnCompletedEvent({required this.assistantMessage, this.wasCancelled = false});
}

/// Pure-Dart contract orchestrating assistant conversations across chat providers,
/// conversation persistence, grounded RAG retrieval, and controlled tools
///.
abstract interface class IAgentOrchestrator {
  /// Executes a user turn, persisting messages and streaming incremental
  /// [AgentTurnEvent] updates until completion or [cancelToken] cancellation.
  Stream<AgentTurnEvent> runTurn(
    AgentTurnRequest request, {
    ChatCancellationToken? cancelToken,
    ToolApprovalCallback? onToolApprovalRequired,
  });

  /// Regenerates the latest assistant reply for [conversationId] using [provider].
  Stream<AgentTurnEvent> regenerateLastResponse({
    required String conversationId,
    required ProviderConfiguration provider,
    String? modelOverride,
    AgentMode? agentMode,
    ChatCancellationToken? cancelToken,
    ToolApprovalCallback? onToolApprovalRequired,
  });
}
