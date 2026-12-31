import 'dart:async';

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/ai/providers/ai_provider_registry.dart';
import 'package:uuid/uuid.dart';

/// Direct multi-provider chat implementation of [IAgentOrchestrator].
///
/// Streams tokens from the selected [IChatProvider], persists user & assistant
/// turns in [IConversationRepository], respects conversation context boundaries
/// (`contextClearedAt`), handles Stop Generation and Regenerate cleanly, and
/// produces Markdown conversation exports. [RagAgentOrchestrator] layers
/// grounded RAG retrieval and controlled tool execution over this same seam.
class DirectChatOrchestrator implements IAgentOrchestrator {
  static const Uuid _uuid = Uuid();

  final AiProviderRegistry providerRegistry;
  final IConversationRepository conversationRepository;

  const DirectChatOrchestrator({required this.providerRegistry, required this.conversationRepository});

  @override
  Stream<AgentTurnEvent> runTurn(
    AgentTurnRequest request, {
    ChatCancellationToken? cancelToken,
    ToolApprovalCallback? onToolApprovalRequired,
  }) async* {
    final trimmedPrompt = request.userPrompt.trim();
    if (trimmedPrompt.isEmpty) {
      throw const UserFacingException('Enter a message before sending.');
    }

    // Validate privacy consent & build provider BEFORE persisting messages so blocked
    // external calls never leave orphaned turns.
    final adapter = providerRegistry.createProvider(request.provider, requireProviderEnabled: true);

    try {
      var conversation = await conversationRepository.getConversationById(request.conversationId);
      if (conversation == null) {
        throw const UserFacingException('Conversation no longer exists.');
      }

      final existingMessages = await conversationRepository.getMessages(conversation.id);
      var now = DateTime.now().toUtc();
      // Drift stores SQLite timestamps with 1-second precision; ensure any message
      // sent after clearing context lands strictly after `contextClearedAt`.
      final clearedAt = conversation.contextClearedAt?.toUtc();
      if (clearedAt != null && !now.isAfter(clearedAt.add(const Duration(seconds: 1)))) {
        now = clearedAt.add(const Duration(seconds: 1));
      }

      if (request.persistUserMessage) {
        final userMessage = AgentMessage(
          id: _uuid.v4(),
          conversationId: conversation.id,
          role: ChatMessageRole.user,
          content: trimmedPrompt,
          createdAt: now,
          tokenUsage: TokenUsage(
            promptTokens: TokenUsage.estimateTokens(trimmedPrompt),
            completionTokens: 0,
            contextWindowTokens: request.provider.settings.contextLength,
            isEstimated: true,
          ),
        );
        await conversationRepository.upsertMessage(userMessage);

        // Auto-title fresh conversations from the first user prompt.
        if (existingMessages.isEmpty && _isDefaultTitle(conversation.title)) {
          conversation = conversation.copyWith(
            title: _deriveTitle(trimmedPrompt),
            providerId: request.provider.id,
            modelId: _effectiveModelId(request.provider, request.modelOverride),
            agentMode: request.agentMode,
            updatedAt: now,
          );
          await conversationRepository.updateConversation(conversation);
        }
      }

      final allMessages = await conversationRepository.getMessages(conversation.id);
      final activeWindow = _messagesInActiveContext(allMessages, conversation.contextClearedAt);
      final effectiveModel = _effectiveModelId(request.provider, request.modelOverride);

      final wireMessages = <ChatMessagePayload>[
        for (final msg in activeWindow)
          if (!msg.isError && msg.content.trim().isNotEmpty) ChatMessagePayload(role: msg.role, content: msg.content),
      ];

      final completionRequest = ChatCompletionRequest(
        modelId: effectiveModel,
        messages: wireMessages,
        maxOutputTokens: request.provider.settings.maxOutputTokens,
        temperature: request.provider.settings.temperature,
        stream: request.provider.settings.streamingEnabled,
        contextLength: request.provider.settings.contextLength,
      );

      final assistantBuffer = StringBuffer();
      TokenUsage? reportedUsage;
      var wasCancelled = false;

      try {
        await for (final event in adapter.streamCompletion(completionRequest, cancelToken: cancelToken)) {
          if (event.textDelta.isNotEmpty) {
            assistantBuffer.write(event.textDelta);
            yield AgentTextDeltaEvent(textDelta: event.textDelta, accumulatedText: assistantBuffer.toString());
          }
          if (event.usage != null) {
            reportedUsage = event.usage;
          }
          if (event.finishReason == 'cancelled') {
            wasCancelled = true;
          }
        }
      } on UserFacingException catch (e) {
        final partial = assistantBuffer.toString().trim();
        final errContent = partial.isEmpty ? e.message : '$partial\n\n[Interrupted: ${e.message}]';
        final errMessage = AgentMessage(
          id: _uuid.v4(),
          conversationId: conversation.id,
          role: ChatMessageRole.assistant,
          content: errContent,
          createdAt: DateTime.now().toUtc(),
          isError: true,
        );
        await conversationRepository.upsertMessage(errMessage);
        rethrow;
      }

      if (cancelToken?.isCancelled ?? false) {
        wasCancelled = true;
      }

      final finalText = assistantBuffer.toString();
      final usage = reportedUsage ?? _estimateTurnUsage(wireMessages, finalText, request.provider.settings.contextLength);
      final assistantMessage = AgentMessage(
        id: _uuid.v4(),
        conversationId: conversation.id,
        role: ChatMessageRole.assistant,
        content: finalText.isEmpty && wasCancelled ? '_Generation stopped._' : finalText,
        createdAt: DateTime.now().toUtc(),
        tokenUsage: usage,
      );
      await conversationRepository.upsertMessage(assistantMessage);

      yield AgentTurnCompletedEvent(assistantMessage: assistantMessage, wasCancelled: wasCancelled);
    } finally {
      await adapter.dispose();
    }
  }

  @override
  Stream<AgentTurnEvent> regenerateLastResponse({
    required String conversationId,
    required ProviderConfiguration provider,
    String? modelOverride,
    AgentMode? agentMode,
    ChatCancellationToken? cancelToken,
    ToolApprovalCallback? onToolApprovalRequired,
  }) async* {
    // Enforce privacy consent BEFORE deleting the previous assistant turn.
    providerRegistry.privacyGuard.assertAllowed(provider, requireProviderEnabled: true);

    final conversation = await conversationRepository.getConversationById(conversationId);
    if (conversation == null) {
      throw const UserFacingException('Conversation no longer exists.');
    }

    final messages = await conversationRepository.getMessages(conversationId);
    final lastUserIndex = messages.lastIndexWhere((m) => m.role == ChatMessageRole.user);
    if (lastUserIndex < 0) {
      throw const UserFacingException('There is no previous prompt to regenerate.');
    }

    // Remove any assistant/error turns after the latest user prompt.
    for (var i = lastUserIndex + 1; i < messages.length; i++) {
      await conversationRepository.deleteMessage(messages[i].id);
    }

    final lastUserMessage = messages[lastUserIndex];
    yield* runTurn(
      AgentTurnRequest(
        conversationId: conversationId,
        userPrompt: lastUserMessage.content,
        provider: provider,
        modelOverride: modelOverride ?? conversation.modelId,
        agentMode: agentMode ?? conversation.agentMode,
        persistUserMessage: false,
      ),
      cancelToken: cancelToken,
      onToolApprovalRequired: onToolApprovalRequired,
    );
  }

  /// Renders [conversation] and [messages] into a clean, self-contained Markdown
  /// document for explicit user export.
  static String exportConversationToMarkdown({
    required AgentConversation conversation,
    required List<AgentMessage> messages,
    ProviderConfiguration? provider,
  }) {
    final buf = StringBuffer();
    buf.writeln('# ${conversation.title}');
    buf.writeln();
    buf.writeln('- **Exported:** ${DateTime.now().toUtc().toIso8601String()}');
    if (provider != null) {
      final scope = provider.isExternal ? 'External API' : 'Local';
      buf.writeln('- **Provider:** ${provider.name} ($scope)');
    }
    if (conversation.modelId != null && conversation.modelId!.trim().isNotEmpty) {
      buf.writeln('- **Model:** `${conversation.modelId}`');
    }
    buf.writeln('- **Mode:** ${conversation.agentMode.displayName}');
    buf.writeln();
    buf.writeln('---');
    buf.writeln();

    for (final msg in messages) {
      final speaker = switch (msg.role) {
        ChatMessageRole.user => 'User',
        ChatMessageRole.assistant => 'Assistant',
        ChatMessageRole.system => 'System',
        ChatMessageRole.tool => 'Tool',
      };
      buf.writeln('## $speaker (${msg.createdAt.toUtc().toIso8601String()})');
      buf.writeln();
      buf.writeln(msg.content);
      if (msg.tokenUsage != null) {
        buf.writeln();
        buf.writeln(
          '_Tokens: ${msg.tokenUsage!.totalTokens} '
          '(prompt ${msg.tokenUsage!.promptTokens}, completion ${msg.tokenUsage!.completionTokens})_',
        );
      }
      buf.writeln();
    }

    return buf.toString();
  }

  /// Computes total active context tokens for the conversation header pill.
  ///
  /// When [memorySummary] and [memorySummaryUpToSequence] are present, earlier
  /// compacted messages are accounted for via the compact summary rather than
  /// their raw pre-compaction lengths.
  static TokenUsage computeActiveContextUsage({
    required List<AgentMessage> messages,
    required DateTime? contextClearedAt,
    required int contextWindowTokens,
    String? memorySummary,
    int? memorySummaryUpToSequence,
  }) {
    final active = _messagesInActiveContext(messages, contextClearedAt);
    if (active.isEmpty) {
      return TokenUsage(promptTokens: 0, completionTokens: 0, totalTokens: 0, contextWindowTokens: contextWindowTokens);
    }

    // Prefer the latest assistant message's exact provider-reported total tokens if available.
    for (var i = active.length - 1; i >= 0; i--) {
      final msg = active[i];
      if (msg.role == ChatMessageRole.assistant && msg.tokenUsage != null && !msg.tokenUsage!.isEstimated) {
        final u = msg.tokenUsage!;
        return TokenUsage(
          promptTokens: u.promptTokens,
          completionTokens: u.completionTokens,
          totalTokens: u.totalTokens,
          contextWindowTokens: u.contextWindowTokens ?? contextWindowTokens,
          isEstimated: false,
        );
      }
    }

    final hasCompactedSummary =
        memorySummary != null && memorySummary.trim().isNotEmpty && memorySummaryUpToSequence != null && memorySummaryUpToSequence > 0;
    var promptEst = hasCompactedSummary ? TokenUsage.estimateTokens(memorySummary) : 0;
    var completionEst = 0;
    for (final msg in active) {
      if (msg.isError) continue;
      if (hasCompactedSummary && msg.sequenceNumber > 0 && msg.sequenceNumber <= memorySummaryUpToSequence) {
        continue;
      }
      final est = TokenUsage.estimateTokens(msg.content);
      if (msg.role == ChatMessageRole.assistant) {
        completionEst += est;
      } else {
        promptEst += est;
      }
    }
    return TokenUsage(
      promptTokens: promptEst,
      completionTokens: completionEst,
      totalTokens: promptEst + completionEst,
      contextWindowTokens: contextWindowTokens,
      isEstimated: true,
    );
  }

  static List<AgentMessage> _messagesInActiveContext(List<AgentMessage> messages, DateTime? contextClearedAt) {
    if (contextClearedAt == null) return messages;
    return [
      for (final msg in messages)
        if (msg.createdAt.toUtc().isAfter(contextClearedAt.toUtc())) msg,
    ];
  }

  static String _effectiveModelId(ProviderConfiguration provider, String? override) {
    if (override != null && override.trim().isNotEmpty) return override.trim();
    return provider.modelIdentifier;
  }

  static bool _isDefaultTitle(String title) {
    final lower = title.trim().toLowerCase();
    return lower.isEmpty || lower == 'new conversation' || lower == 'new chat';
  }

  static String _deriveTitle(String prompt) {
    final collapsed = prompt.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.length <= 48) return collapsed;
    return '${collapsed.substring(0, 47).trimRight()}…';
  }

  static TokenUsage _estimateTurnUsage(List<ChatMessagePayload> promptMessages, String responseText, int contextWindow) {
    final promptTokens = promptMessages.fold<int>(0, (sum, m) => sum + TokenUsage.estimateTokens(m.content));
    final completionTokens = TokenUsage.estimateTokens(responseText);
    return TokenUsage(
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      totalTokens: promptTokens + completionTokens,
      contextWindowTokens: contextWindow,
      isEstimated: true,
    );
  }
}
