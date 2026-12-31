import 'dart:async';

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/services/ai/providers/ai_provider_registry.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Asynchronously compacts aged-out conversation messages into a persisted
/// rolling summary on [AgentConversation.memorySummary] so long chats never
/// lose earlier decisions, facts, or referenced documents.
///
/// Design invariants:
/// - Runs strictly in the background after an assistant turn finishes (never
/// delays the reply to the user).
/// - Serializes per-conversation compaction so duplicate jobs coalesce cleanly.
/// - Skips LLM compaction if [isBusy] returns `true` (e.g. user immediately sent
/// a new message or local GGUF runtime is generating) and falls back cleanly
/// to a fast deterministic extractive bullet summary on failure or busy state.
class ConversationMemoryCompactor {
  static const int maxSummaryChars = 1400;

  final AiProviderRegistry providerRegistry;
  final IConversationRepository conversationRepository;
  final bool Function()? isRuntimeBusy;

  final Set<String> _inFlightConversations = {};

  ConversationMemoryCompactor({required this.providerRegistry, required this.conversationRepository, this.isRuntimeBusy});

  /// Schedules background compaction for [conversationId] covering [agedOutMessages].
  void scheduleCompaction({
    required String conversationId,
    required ProviderConfiguration provider,
    required String modelId,
    required List<AgentMessage> agedOutMessages,
    String? existingSummary,
    int? existingSummaryUpToSequence,
    int? contextWindowTokens,
  }) {
    if (agedOutMessages.isEmpty) return;
    final lastAgedSeq = agedOutMessages.last.sequenceNumber;
    if (existingSummaryUpToSequence != null && lastAgedSeq > 0 && lastAgedSeq <= existingSummaryUpToSequence) {
      return;
    }
    if (!_inFlightConversations.add(conversationId)) return;

    unawaited(
      _compactInternal(
        conversationId: conversationId,
        provider: provider,
        modelId: modelId,
        agedOutMessages: List<AgentMessage>.unmodifiable(agedOutMessages),
        existingSummary: existingSummary,
        existingSummaryUpToSequence: existingSummaryUpToSequence,
        contextWindowTokens: contextWindowTokens,
      ).whenComplete(() => _inFlightConversations.remove(conversationId)),
    );
  }

  /// Synchronously executes compaction (used for proactive pre-turn compaction
  /// when approaching context limits and deterministic unit tests).
  Future<String?> compactNow({
    required String conversationId,
    required ProviderConfiguration provider,
    required String modelId,
    required List<AgentMessage> agedOutMessages,
    String? existingSummary,
    int? existingSummaryUpToSequence,
    int? contextWindowTokens,
  }) {
    return _compactInternal(
      conversationId: conversationId,
      provider: provider,
      modelId: modelId,
      agedOutMessages: agedOutMessages,
      existingSummary: existingSummary,
      existingSummaryUpToSequence: existingSummaryUpToSequence,
      contextWindowTokens: contextWindowTokens,
    );
  }

  Future<String?> _compactInternal({
    required String conversationId,
    required ProviderConfiguration provider,
    required String modelId,
    required List<AgentMessage> agedOutMessages,
    String? existingSummary,
    int? existingSummaryUpToSequence,
    int? contextWindowTokens,
  }) async {
    final freshMessages = [
      for (final m in agedOutMessages)
        if (!m.isError &&
            m.content.trim().isNotEmpty &&
            (existingSummaryUpToSequence == null || m.sequenceNumber == 0 || m.sequenceNumber > existingSummaryUpToSequence))
          m,
    ];
    if (freshMessages.isEmpty) return existingSummary;

    final maxSeq = freshMessages.fold<int>(existingSummaryUpToSequence ?? 0, (acc, m) => m.sequenceNumber > acc ? m.sequenceNumber : acc);
    String? compacted;

    // Avoid competing with active inference or contending with the single native
    // in-app local runtime (llama.cpp / LiteRT-LM); use fast deterministic
    // extractive compaction for in-app local models so native C++ workers never overlap.
    final runtimeBusy = (isRuntimeBusy?.call() ?? false) || provider.isInAppLocal;
    if (!runtimeBusy) {
      compacted = await _tryLlmCompaction(
        provider: provider,
        modelId: modelId,
        existingSummary: existingSummary,
        freshMessages: freshMessages,
        contextWindowTokens: contextWindowTokens,
      );
    }

    compacted ??= buildExtractiveSummary(existingSummary: existingSummary, messages: freshMessages);
    if (compacted.trim().isEmpty) return existingSummary;

    final current = await conversationRepository.getConversationById(conversationId);
    if (current == null) return null;
    // Do not overwrite if the user cleared conversation context after compaction started.
    if (current.contextClearedAt != null &&
        freshMessages.isNotEmpty &&
        !freshMessages.last.createdAt.toUtc().isAfter(current.contextClearedAt!.toUtc())) {
      return null;
    }

    await conversationRepository.updateConversation(
      current.copyWith(
        memorySummary: compacted,
        memorySummaryUpdatedAt: DateTime.now().toUtc(),
        memorySummaryUpToSequence: maxSeq > 0 ? maxSeq : null,
      ),
    );
    return compacted;
  }

  Future<String?> _tryLlmCompaction({
    required ProviderConfiguration provider,
    required String modelId,
    required String? existingSummary,
    required List<AgentMessage> freshMessages,
    int? contextWindowTokens,
  }) async {
    IStreamingResponseProvider? adapter;
    try {
      adapter = providerRegistry.createProvider(provider, requireProviderEnabled: true);
      final effectiveCtx = (contextWindowTokens ?? provider.settings.contextLength).clamp(1024, 2000000);
      final maxTranscriptChars = ((effectiveCtx - 420) * 2.2).floor().clamp(800, 5600);

      final transcript = StringBuffer();
      if (existingSummary != null && existingSummary.trim().isNotEmpty) {
        transcript.writeln('EXISTING SUMMARY:');
        transcript.writeln(existingSummary.trim());
        transcript.writeln();
      }
      transcript.writeln('OLDER MESSAGES TO MERGE:');
      for (final m in freshMessages) {
        final who = m.role == ChatMessageRole.user ? 'User' : 'Assistant';
        final snippet = m.content.replaceAll(RegExp(r'\s+'), ' ').trim();
        final capped = snippet.length <= 320 ? snippet : '${snippet.substring(0, 317)}...';
        final docNotes = _extractMessageDocNotes(m);
        final line = '- $who: $capped$docNotes';
        if (transcript.length + line.length + 1 > maxTranscriptChars) break;
        transcript.writeln(line);
      }

      final request = ChatCompletionRequest(
        modelId: modelId.trim().isEmpty ? provider.modelIdentifier : modelId.trim(),
        messages: [
          const ChatMessagePayload(
            role: ChatMessageRole.system,
            content:
                'Summarize the earlier conversation turns into concise bullet points (max 160 words). '
                'Preserve key user goals, decisions, constraints, exact file names (and document_id values when shown), and factual conclusions. '
                'Do not invent anything. Output plain bullets only.',
          ),
          ChatMessagePayload(role: ChatMessageRole.user, content: transcript.toString()),
        ],
        maxOutputTokens: 260,
        temperature: 0.1,
        stream: false,
        contextLength: effectiveCtx,
      );

      final response = await adapter.complete(request);
      final text = response.content.trim();
      if (text.isEmpty) return null;
      return text.length <= maxSummaryChars ? text : '${text.substring(0, maxSummaryChars - 3).trimRight()}...';
    } catch (e) {
      Log.d('Background conversation summary fell back to extractive compaction: $e');
      return null;
    } finally {
      await adapter?.dispose();
    }
  }

  static String _extractMessageDocNotes(AgentMessage m) {
    final files = <String>{};
    final docIds = <String>{};
    for (final c in m.citations) {
      if (c.fileName != null && c.fileName!.isNotEmpty) files.add(c.fileName!);
      if (c.documentId.isNotEmpty) docIds.add(c.documentId);
    }
    for (final t in m.toolActivities) {
      if (!t.succeeded) continue;
      for (final src in t.referencedSources) {
        if (src.isNotEmpty) files.add(src);
      }
      final metaIds = t.resultMeta['referenced_document_ids'];
      if (metaIds is List) {
        for (final id in metaIds) {
          final s = id?.toString().trim() ?? '';
          if (s.isNotEmpty) docIds.add(s);
        }
      }
      final argId = t.arguments['document_id']?.toString().trim() ?? '';
      if (argId.isNotEmpty) docIds.add(argId);
    }
    if (files.isEmpty && docIds.isEmpty) return '';
    final parts = <String>[
      if (files.isNotEmpty) 'Sources: ${files.take(4).join(', ')}',
      if (docIds.isNotEmpty) 'document_id: ${docIds.take(4).join(', ')}',
    ];
    return ' [${parts.join('; ')}]';
  }

  /// Fast, deterministic extractive bullet compaction requiring zero LLM inference.
  static String buildExtractiveSummary({String? existingSummary, required List<AgentMessage> messages}) {
    final bullets = <String>[];
    if (existingSummary != null && existingSummary.trim().isNotEmpty) {
      for (final line in existingSummary.trim().split('\n')) {
        final trimmed = line.trim();
        if (trimmed.isNotEmpty) bullets.add(trimmed);
      }
    }

    for (final m in messages) {
      if (m.isError || m.content.trim().isEmpty) continue;
      final who = m.role == ChatMessageRole.user ? 'User' : 'Assistant';
      final singleLine = m.content.replaceAll(RegExp(r'\s+'), ' ').trim();
      final snippet = singleLine.length <= 160 ? singleLine : '${singleLine.substring(0, 157).trimRight()}...';
      final filesNote = _extractMessageDocNotes(m);
      bullets.add('- $who: $snippet$filesNote');
    }

    // Keep the most recent bullets within maxSummaryChars.
    final kept = <String>[];
    var totalLen = 0;
    for (var i = bullets.length - 1; i >= 0; i--) {
      final line = bullets[i];
      if (totalLen + line.length + 1 > maxSummaryChars && kept.isNotEmpty) break;
      kept.add(line);
      totalLen += line.length + 1;
    }
    return kept.reversed.join('\n');
  }
}
