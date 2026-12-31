import 'dart:math' as math;

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/services/ai/agent/agent_evidence.dart';
import 'package:folio_agent/services/ai/agent/context/conversation_document_tracker.dart';

/// Output of Stage-5 token-budgeted context assembly.
class AssembledAgentContext {
  final List<ChatMessagePayload> wireMessages;
  final List<RetrievedEvidence> includedEvidence;
  final int estimatedPromptTokens;
  final int contextWindowTokens;
  final int reservedOutputTokens;
  final bool truncatedEvidence;
  final bool trimmedHistory;

  /// Chronological older history messages excluded from [wireMessages] due to
  /// context budget limits (candidates for rolling per-conversation compaction).
  final List<AgentMessage> trimmedOutMessages;

  const AssembledAgentContext({
    required this.wireMessages,
    required this.includedEvidence,
    required this.estimatedPromptTokens,
    required this.contextWindowTokens,
    required this.reservedOutputTokens,
    this.truncatedEvidence = false,
    this.trimmedHistory = false,
    this.trimmedOutMessages = const [],
  });
}

/// Token-budgeted RAG context assembler.
///
/// Guarantees:
/// 1. Dynamically adapts to small local GGUF context windows (e.g. 2048–4096 tokens)
/// as well as large local/cloud windows without blowing model limits.
/// 2. Preserves **multi-document diversity** (round-robin across distinct documents)
/// so answers grounded in 5+ documents never have later documents starved out.
/// 3. Enforces strict **minimal-excerpt caps** when [ProviderConfiguration.isExternal]
/// is `true` so full documents are never transmitted off-device.
/// 4. Produces mode-specific system prompts (`Document-only`, `Hybrid`, `General assistant`)
/// and optional compact structured tool instructions.
class ContextBudgetManager {
  /// Hard per-chunk character cap for external cloud APIs.
  static const int externalMaxCharsPerChunk = 800;

  /// Hard total evidence token cap for external cloud APIs.
  static const int externalMaxEvidenceTokens = 2000;

  /// Default per-chunk character cap for local inference (local GGUF / Ollama).
  static const int localMaxCharsPerChunk = 1400;

  /// Delimiter separating per-turn dynamic context (active conversation context
  /// and retrieved excerpts) from the user's actual request inside the final
  /// user message so the system prompt remains immutable for KV-cache reuse.
  static const String userRequestMarker = '\n\n## USER REQUEST\n';

  const ContextBudgetManager();

  AssembledAgentContext assemble({
    required AgentMode mode,
    required ProviderConfiguration provider,
    required int contextWindowTokens,
    required int maxOutputTokens,
    required String userPrompt,
    required List<AgentMessage> historyMessages,
    required List<RetrievedEvidence> availableEvidence,
    List<AgentToolDefinition> availableTools = const [],
    bool includePromptToolFallback = true,
    bool reserveNativeToolsBudget = false,
    bool isReasoningModel = true,
    String? conversationMemorySummary,
    List<AgentMemoryEntry> crossConversationMemories = const [],
    MemorySettings memorySettings = const MemorySettings(),
    List<String> lockedFileNames = const [],
    List<ConversationReferencedDocument> conversationDocuments = const [],
  }) {
    final effectiveCtx = contextWindowTokens.clamp(1024, 2000000);
    final reservedOutput = math.min(maxOutputTokens.clamp(128, 32768), math.max(256, effectiveCtx ~/ 3));
    final nativeToolOverhead = (reserveNativeToolsBudget && availableTools.isNotEmpty && !provider.isExternal)
        ? math.min((effectiveCtx * 0.25).floor(), availableTools.length * 42)
        : 0;
    final rawInputBudget = math.max(512, effectiveCtx - reservedOutput - nativeToolOverhead);
    // Keep a safety margin for chat-template framing and BPE variance on local models.
    final totalInputBudget = provider.isExternal ? rawInputBudget : math.max(512, (rawInputBudget * 0.85).floor());

    // Keep the system message strictly static across turns (identity, mode rules,
    // tools, cross-conversation memories, and rolling compaction summary) so local
    // and remote LLM runtimes can reuse prefix KV cache between turns.
    final systemHeader = _buildSystemHeader(
      mode: mode,
      isReasoningModel: isReasoningModel,
      availableTools: availableTools,
      includePromptToolFallback: includePromptToolFallback,
    );

    final memoryBlock = _buildCrossConversationMemoryBlock(
      memories: crossConversationMemories,
      mode: mode,
      provider: provider,
      settings: memorySettings,
      maxTokens: effectiveCtx <= 4096 ? 280 : 600,
    );
    final summaryBlock = _buildRollingSummaryBlock(conversationMemorySummary, maxTokens: effectiveCtx <= 4096 ? 240 : 450);

    final systemMessageContent = [
      systemHeader,
      if (memoryBlock.isNotEmpty) memoryBlock,
      if (summaryBlock.isNotEmpty) summaryBlock,
    ].join('\n\n').trim();

    // Per-turn dynamic context (discussed documents, single-file lock, and
    // retrieved excerpts) is attached to the current turn's user message so it
    // never invalidates the cached system prompt prefix.
    final activeContextBlock = _buildActiveConversationContextBlock(
      conversationDocuments: conversationDocuments,
      lockedFileNames: lockedFileNames,
    );

    final systemTotalTokens = _estimateBudgetTokens(systemMessageContent) + 8;
    final activeContextTokens = activeContextBlock.isEmpty ? 0 : _estimateBudgetTokens(activeContextBlock) + 4;
    final userTokens = _estimateBudgetTokens(userPrompt) + 12;

    final remainingAfterFixed = math.max(128, totalInputBudget - systemTotalTokens - activeContextTokens - userTokens);

    // Guarantee a protected minimum token floor for recent conversation history
    // whenever prior turns exist so RAG evidence never starves conversation memory
    // on tight 2048–4096 local context windows.
    final usableHistory = [
      for (final msg in historyMessages)
        if (!msg.isError && msg.content.trim().isNotEmpty && msg.role != ChatMessageRole.system) msg,
    ];
    final guaranteedHistoryFloor = usableHistory.isEmpty
        ? 0
        : math.min(math.max(260, (remainingAfterFixed * 0.30).floor()), (remainingAfterFixed * 0.45).floor());

    final maxEvidenceBudget = math.max(128, remainingAfterFixed - guaranteedHistoryFloor);
    final rawEvidenceBudget = math.min(maxEvidenceBudget, (remainingAfterFixed * 0.62).floor());
    final evidenceTokenBudget = provider.isExternal ? math.min(rawEvidenceBudget, externalMaxEvidenceTokens) : rawEvidenceBudget;

    final diverseOrdered = _orderForMultiDocumentDiversity(availableEvidence);
    final distinctDocCount = {for (final e in diverseOrdered) e.documentId}.length;

    var maxCharsPerChunk = provider.isExternal ? externalMaxCharsPerChunk : (effectiveCtx <= 3072 ? 700 : localMaxCharsPerChunk);

    // When 4+ distinct documents matched inside a tight window, scale per-chunk
    // slice cleanly so 5+ distinct documents remain represented without starvation.
    if (distinctDocCount >= 4) {
      final targetDocs = math.min(distinctDocCount, 8);
      final fairChars = ((evidenceTokenBudget - (targetDocs * 36)) * 4) ~/ targetDocs;
      if (fairChars < maxCharsPerChunk) {
        maxCharsPerChunk = fairChars.clamp(220, maxCharsPerChunk);
      }
    }

    final includedEvidence = <RetrievedEvidence>[];
    final evidenceBlocks = <String>[];
    var evidenceTokensUsed = 0;
    var truncatedEvidence = false;

    for (final item in diverseOrdered) {
      final remainingTokens = evidenceTokenBudget - evidenceTokensUsed;
      if (remainingTokens < 45) {
        truncatedEvidence = true;
        break;
      }

      final maxCharsByRemaining = remainingTokens * 3;
      final allowedChars = math.min(maxCharsPerChunk, maxCharsByRemaining).clamp(120, maxCharsPerChunk);
      final snippet = _truncateCleanly(item.extractedText, allowedChars);
      if (snippet.length < item.extractedText.length) {
        truncatedEvidence = true;
      }

      final headingPart = (item.heading != null && item.heading!.trim().isNotEmpty) ? ' | Section: ${item.heading!.trim()}' : '';
      final block =
          '[${item.citationIndex}] File: "${item.fileName}" (Folder: ${item.folderName}, Location: ${item.locationLabel}$headingPart, '
          'document_id: "${item.documentId}", chunk_id: "${item.chunkId}")\n$snippet';
      final blockTokens = _estimateBudgetTokens(block) + 6;
      if (evidenceTokensUsed + blockTokens > evidenceTokenBudget && includedEvidence.isNotEmpty) {
        truncatedEvidence = true;
        continue;
      }

      includedEvidence.add(item);
      evidenceBlocks.add(block);
      evidenceTokensUsed += blockTokens;
    }

    final evidenceSection = _buildRetrievedEvidenceSection(evidenceBlocks: evidenceBlocks, mode: mode, isReasoningModel: isReasoningModel);

    final dynamicTurnParts = [if (activeContextBlock.isNotEmpty) activeContextBlock, if (evidenceSection.isNotEmpty) evidenceSection];
    final currentUserContent = dynamicTurnParts.isEmpty ? userPrompt : '${dynamicTurnParts.join('\n\n')}$userRequestMarker$userPrompt';
    final currentUserTotalTokens = _estimateBudgetTokens(currentUserContent) + 8;

    // Assemble contiguous newest-first conversation history inside the remaining budget.
    // Strictly `break` when budget is reached so older messages are NEVER included ahead
    // of a dropped newer turn (preserving strict chronological coherence).
    final historyBudget = math.max(0, totalInputBudget - systemTotalTokens - currentUserTotalTokens);
    final selectedHistoryReversed = <ChatMessagePayload>[];
    var historyTokensUsed = 0;
    var firstExcludedIndex = -1;

    for (var i = usableHistory.length - 1; i >= 0; i--) {
      final msg = usableHistory[i];
      final msgTokens = _estimateBudgetTokens(msg.content) + 8;
      if (historyTokensUsed + msgTokens > historyBudget) {
        // If even the single most recent turn exceeds the remaining budget, include a
        // truncated version of it so the immediately preceding exchange is never lost.
        if (selectedHistoryReversed.isEmpty && historyBudget >= 48) {
          final allowedChars = math.max(120, (historyBudget - 12) * 3);
          selectedHistoryReversed.add(ChatMessagePayload(role: msg.role, content: _truncateCleanly(msg.content, allowedChars)));
          firstExcludedIndex = i - 1;
        } else {
          firstExcludedIndex = i;
        }
        break;
      }
      selectedHistoryReversed.add(ChatMessagePayload(role: msg.role, content: msg.content));
      historyTokensUsed += msgTokens;
    }

    final trimmedOutMessages = firstExcludedIndex >= 0
        ? List<AgentMessage>.unmodifiable(usableHistory.sublist(0, firstExcludedIndex + 1))
        : const <AgentMessage>[];
    final trimmedHistory = trimmedOutMessages.isNotEmpty;

    final wireMessages = <ChatMessagePayload>[
      if (systemMessageContent.isNotEmpty) ChatMessagePayload(role: ChatMessageRole.system, content: systemMessageContent),
      ...selectedHistoryReversed.reversed,
      ChatMessagePayload(role: ChatMessageRole.user, content: currentUserContent),
    ];

    final estimatedPromptTokens = wireMessages.fold<int>(0, (sum, m) => sum + _estimateBudgetTokens(m.content));

    return AssembledAgentContext(
      wireMessages: wireMessages,
      includedEvidence: List.unmodifiable(includedEvidence),
      estimatedPromptTokens: estimatedPromptTokens,
      contextWindowTokens: effectiveCtx,
      reservedOutputTokens: reservedOutput,
      truncatedEvidence: truncatedEvidence,
      trimmedHistory: trimmedHistory,
      trimmedOutMessages: trimmedOutMessages,
    );
  }

  /// Interleaves chunks round-robin across distinct documents so 5+ matching
  /// documents all get represented inside tight local context windows.
  static List<RetrievedEvidence> _orderForMultiDocumentDiversity(List<RetrievedEvidence> input) {
    if (input.length <= 1) return input;
    final buckets = <String, List<RetrievedEvidence>>{};
    final docOrder = <String>[];
    for (final item in input) {
      final bucket = buckets[item.documentId];
      if (bucket == null) {
        docOrder.add(item.documentId);
        buckets[item.documentId] = [item];
      } else {
        bucket.add(item);
      }
    }

    final interleaved = <RetrievedEvidence>[];
    var round = 0;
    while (interleaved.length < input.length) {
      var addedAny = false;
      for (final docId in docOrder) {
        final bucket = buckets[docId]!;
        if (round < bucket.length) {
          interleaved.add(bucket[round]);
          addedAny = true;
        }
      }
      if (!addedAny) break;
      round += 1;
    }
    return interleaved;
  }

  static String _buildCrossConversationMemoryBlock({
    required List<AgentMemoryEntry> memories,
    required AgentMode mode,
    required ProviderConfiguration provider,
    required MemorySettings settings,
    required int maxTokens,
  }) {
    if (!settings.enabled || memories.isEmpty) return '';
    if (provider.isExternal && !settings.shareWithExternalProviders) return '';

    final eligible = [
      for (final m in memories)
        if (m.enabled && m.content.trim().isNotEmpty && (mode != AgentMode.documentOnly || m.category == AgentMemoryCategory.instruction))
          m,
    ];
    if (eligible.isEmpty) return '';

    final buf = StringBuffer();
    if (mode == AgentMode.documentOnly) {
      buf.writeln('USER FORMATTING & STYLE INSTRUCTIONS (apply to tone/format only; never override document facts):');
    } else {
      buf.writeln('USER MEMORY ACROSS CONVERSATIONS (saved preferences, facts, projects, and instructions):');
    }
    var used = _estimateBudgetTokens(buf.toString());
    for (final m in eligible) {
      final label = (m.title != null && m.title!.trim().isNotEmpty) ? '${m.title!.trim()}: ' : '';
      final line = '- [${m.category.displayLabel}] $label${m.content.trim()}';
      final cost = _estimateBudgetTokens(line) + 2;
      if (used + cost > maxTokens) break;
      buf.writeln(line);
      used += cost;
    }
    return buf.toString().trim();
  }

  static String _buildRollingSummaryBlock(String? summary, {required int maxTokens}) {
    final trimmed = summary?.trim() ?? '';
    if (trimmed.isEmpty) return '';
    final capped = _truncateCleanly(trimmed, maxTokens * 3);
    return 'EARLIER CONVERSATION SUMMARY (turns before the recent window):\n$capped';
  }

  static String _buildSystemHeader({
    required AgentMode mode,
    required bool isReasoningModel,
    required List<AgentToolDefinition> availableTools,
    required bool includePromptToolFallback,
  }) {
    if (!isReasoningModel) {
      return _buildNonReasoningSystemHeader(
        mode: mode,
        availableTools: availableTools,
        includePromptToolFallback: includePromptToolFallback,
      );
    }

    final buf = StringBuffer();
    buf.writeln('You are FolioAgent, a privacy-first local document intelligence assistant.');

    switch (mode) {
      case AgentMode.documentOnly:
        buf.writeln('OPERATING MODE: Document-only (STRICT GROUNDING).');
        buf.writeln(
          '- Answer ONLY using the numbered document excerpts ([1], [2], ...) and tool results from the user\'s indexed library.',
        );
        buf.writeln('- Cite every factual statement inline using the matching bracket number, e.g. [1], [2].');
        buf.writeln('- NEVER invent citation numbers, file names, or facts from general knowledge.');
        buf.writeln(
          '- If the retrieved excerpts lack sufficient evidence, state clearly that the indexed documents do not contain enough information.',
        );
      case AgentMode.hybrid:
        buf.writeln('OPERATING MODE: Hybrid (Indexed documents + general knowledge).');
        buf.writeln(
          '- You are in full control of FolioAgent\'s tools. Call tools directly whenever the user asks about their indexed files, library, or documents.',
        );
        buf.writeln('- Ground document-specific claims in the numbered excerpts using inline citations [1], [2], etc.');
        buf.writeln(
          '- Clearly separate document-backed evidence from general model knowledge using distinct sections or labels ("From your documents" vs. "General knowledge").',
        );
        buf.writeln('- Never attach citation brackets to general knowledge claims that are not in the retrieved excerpts.');
      case AgentMode.generalAssistant:
        buf.writeln('OPERATING MODE: General assistant.');
        buf.writeln('- Answer general questions normally and concisely.');
        if (availableTools.isNotEmpty) {
          buf.writeln(
            '- You have access to FolioAgent\'s allow-listed tools to search, inspect, outline, compare, open, export, recall past chats, or manage user memories.',
          );
          buf.writeln(
            '- Whenever the user asks about their local files, library stats, past conversations, or asks you to remember/forget something, call the appropriate tool first and cite returned excerpts with [1], [2], etc.',
          );
        }
    }

    if (availableTools.isNotEmpty) {
      buf.writeln();
      buf.writeln('TOOL SELECTION STRATEGY:');
      buf.writeln('- Use get_library_stats for counts, storage totals, largest/newest files, or indexing health.');
      buf.writeln(
        '- Use list_documents (with sort_by/file_type/extraction_status/date/size filters) or list_indexed_folders for inventory questions.',
      );
      buf.writeln(
        '- Use get_document_outline then get_document_content (by page_number, heading, start_chunk, around_chunk_index, or from_end) for deep reading.',
      );
      buf.writeln(
        '- Use search_within_document to locate exact facts inside a specific file; use search_documents / search_by_keyword / search_by_semantic_similarity across the library.',
      );
      buf.writeln(
        '- Use compare_documents for side-by-side multi-file comparisons, search_conversations to recall prior chats, and save_memory/update_memory/delete_memory/list_memories when the user shares lasting preferences, facts, projects, or asks you to remember or forget something.',
      );
      buf.writeln('- You may pass either document_id or file_name (and folder_id or folder_name) to document/folder tools.');
    }

    if (includePromptToolFallback && availableTools.isNotEmpty) {
      buf.writeln();
      buf.writeln('ALLOW-LISTED TOOLS (never invent unregistered tools):');
      for (final tool in availableTools) {
        final props = (tool.inputSchema['properties'] is Map) ? (tool.inputSchema['properties']! as Map).keys.join(', ') : '';
        final approvalNote = tool.permissionLevel == ToolPermissionLevel.readOnly ? '' : ' [requires user approval]';
        buf.writeln('- ${tool.name}($props): ${tool.description}$approvalNote');
      }
      buf.writeln(
        'To invoke a tool, reply ONLY with:\n'
        '<tool_call>{"name": "tool_name", "arguments": {...}}</tool_call>\n'
        'Example: <tool_call>{"name": "search_documents", "arguments": {"query": "topic"}}</tool_call>',
      );
    }

    return buf.toString().trim();
  }

  /// Structured, step-ordered static system prompt tailored for compact
  /// non-reasoning models. Contains zero per-turn dynamic
  /// state so LLM KV/prompt caches remain valid across conversation turns.
  static String _buildNonReasoningSystemHeader({
    required AgentMode mode,
    required List<AgentToolDefinition> availableTools,
    required bool includePromptToolFallback,
  }) {
    final buf = StringBuffer();
    buf.writeln('You are FolioAgent, a privacy-first local document intelligence assistant.');
    buf.writeln();

    switch (mode) {
      case AgentMode.documentOnly:
        buf.writeln('## OPERATING MODE: Document-only (STRICT GROUNDING)');
        buf.writeln('Follow these rules in order:');
        buf.writeln(
          '1. RETRIEVE FIRST: If relevant excerpts are not yet in the conversation, call a search or document-reading tool before answering.',
        );
        buf.writeln(
          '2. EXCERPTS ONLY: State only facts directly supported by the numbered excerpts ([1], [2], ...) and tool results. Do not use outside or general knowledge.',
        );
        buf.writeln(
          '3. INLINE CITATIONS: Place the matching bracket number immediately after each factual claim (e.g., "Fact A [1]. Fact B [2]."). Only use citation numbers that appear in the provided excerpts.',
        );
        buf.writeln(
          '4. MISSING INFO: If the excerpts do not answer the question, do not guess or fill in gaps. State: "Your indexed documents do not contain enough information to answer this." and briefly note what is missing.',
        );
      case AgentMode.hybrid:
        buf.writeln('## OPERATING MODE: Hybrid (Indexed documents + general knowledge)');
        buf.writeln('Follow these rules in order:');
        buf.writeln(
          '1. RETRIEVE FIRST: When the user asks about their indexed files, library, or documents and relevant excerpts are not yet in the conversation, call a search or document-reading tool before answering.',
        );
        buf.writeln(
          '2. SEPARATE SOURCES: Clearly separate document-backed evidence from general knowledge using distinct labels ("From your documents" vs. "General knowledge").',
        );
        buf.writeln(
          '3. INLINE CITATIONS: Place the matching bracket number immediately after each document-backed claim (e.g., "Fact A [1]. Fact B [2]."). Never attach citation brackets to general knowledge claims.',
        );
        buf.writeln(
          '4. HONEST GAPS: If the excerpts do not answer a document-specific question, state clearly what is missing instead of guessing.',
        );
      case AgentMode.generalAssistant:
        buf.writeln('## OPERATING MODE: General assistant');
        buf.writeln('Follow these rules in order:');
        buf.writeln('1. ANSWER DIRECTLY: Answer general questions clearly and concisely.');
        if (availableTools.isNotEmpty) {
          buf.writeln(
            '2. USE TOOLS FOR LOCAL DATA: Whenever the user asks about their local files, library stats, past conversations, or asks you to remember or forget something, call the appropriate allow-listed tool first.',
          );
          buf.writeln(
            '3. INLINE CITATIONS: When referencing retrieved document excerpts, place the matching bracket number immediately after each factual claim (e.g., "Fact A [1]."). Only use citation numbers that appear in the provided excerpts.',
          );
        }
    }

    if (availableTools.isNotEmpty) {
      buf.writeln();
      buf.writeln('## TOOL SELECTION STRATEGY');
      buf.writeln('- Use get_library_stats for counts, storage totals, largest/newest files, or indexing health.');
      buf.writeln(
        '- Use list_documents (with sort_by/file_type/extraction_status/date/size filters) or list_indexed_folders for inventory questions.',
      );
      buf.writeln(
        '- Use get_document_outline then get_document_content (by page_number, heading, start_chunk, around_chunk_index, or from_end) for deep reading.',
      );
      buf.writeln(
        '- Use search_within_document to locate exact facts inside a specific file; use search_documents / search_by_keyword / search_by_semantic_similarity across the library.',
      );
      buf.writeln('- Use compare_documents for side-by-side multi-file comparisons.');
      if (mode != AgentMode.documentOnly) {
        buf.writeln(
          '- Use search_conversations to recall prior chats, and save_memory/update_memory/delete_memory/list_memories when the user shares lasting preferences or asks you to remember or forget something.',
        );
      }
      buf.writeln('- You may pass either document_id or file_name (and folder_id or folder_name) to document/folder tools.');
    }

    if (includePromptToolFallback && availableTools.isNotEmpty) {
      buf.writeln();
      buf.writeln('## ALLOW-LISTED TOOLS (never invent unregistered tools)');
      for (final tool in availableTools) {
        final props = (tool.inputSchema['properties'] is Map) ? (tool.inputSchema['properties']! as Map).keys.join(', ') : '';
        final approvalNote = tool.permissionLevel == ToolPermissionLevel.readOnly ? '' : ' [requires user approval]';
        buf.writeln('- ${tool.name}($props): ${tool.description}$approvalNote');
      }
      buf.writeln();
      buf.writeln(
        'To invoke a tool, reply ONLY with:\n'
        '<tool_call>{"name": "tool_name", "arguments": {...}}</tool_call>\n'
        'Example: <tool_call>{"name": "search_documents", "arguments": {"query": "topic"}}</tool_call>',
      );
    }

    return buf.toString().trim();
  }

  /// Dynamic per-turn conversation context attached to the current user message
  /// (never inside the system prompt) so prefix KV caching stays intact.
  static String _buildActiveConversationContextBlock({
    required List<ConversationReferencedDocument> conversationDocuments,
    required List<String> lockedFileNames,
  }) {
    if (conversationDocuments.isEmpty && lockedFileNames.isEmpty) return '';

    final buf = StringBuffer();
    buf.writeln('## ACTIVE CONVERSATION CONTEXT');

    if (conversationDocuments.isNotEmpty) {
      buf.writeln('DOCUMENTS DISCUSSED IN THIS CONVERSATION (most recent first):');
      for (final doc in conversationDocuments.take(8)) {
        final typePart = doc.fileExtension.isNotEmpty ? 'type: ${doc.fileExtension}, ' : '';
        final folderPart = (doc.folderName != null && doc.folderName!.isNotEmpty) ? 'folder: ${doc.folderName}, ' : '';
        buf.writeln('- "${doc.fileName}" ($typePart${folderPart}document_id: "${doc.documentId}")');
      }
      buf.writeln(
        'When the user refers to "the pdf", "that file", "this document", "it", etc., match the reference above '
        'and pass its document_id or file_name directly to get_document_summary, get_document_content, get_document_outline, search_within_document, or open_document. '
        'Do NOT run a broad library search for generic words like "pdf" or "summary" when referring to an already-discussed file.',
      );
    }

    if (lockedFileNames.isNotEmpty) {
      if (conversationDocuments.isNotEmpty) buf.writeln();
      final list = lockedFileNames.map((n) => '"$n"').join(', ');
      buf.writeln(
        'SINGLE-FILE / EXPLICIT-FILE LOCK ACTIVE: The user explicitly requested $list. '
        'Process and answer EXCLUSIVELY using $list — do not draw from or search any other files.',
      );
    }

    return buf.toString().trim();
  }

  static String _buildRetrievedEvidenceSection({
    required List<String> evidenceBlocks,
    required AgentMode mode,
    required bool isReasoningModel,
  }) {
    if (evidenceBlocks.isNotEmpty) {
      final buf = StringBuffer();
      buf.writeln(
        isReasoningModel
            ? 'RETRIEVED DOCUMENT EXCERPTS (cite inline with [1], [2], etc.):'
            : '## RETRIEVED DOCUMENT EXCERPTS (cite inline with [1], [2], etc.)',
      );
      for (final block in evidenceBlocks) {
        buf.writeln();
        buf.writeln(block);
      }
      return buf.toString().trim();
    }
    if (mode == AgentMode.documentOnly) {
      return isReasoningModel
          ? 'RETRIEVED DOCUMENT EXCERPTS: (none found yet). You may call a search/list tool if helpful, '
                'or state explicitly that the indexed documents do not contain sufficient evidence.'
          : '## RETRIEVED DOCUMENT EXCERPTS\n'
                '(none found yet). Call a search or document-reading tool before answering, '
                'or state: "Your indexed documents do not contain enough information to answer this."';
    }
    return '';
  }

  /// Conservative token estimator shared across context assembly, proactive
  /// compaction thresholds, and in-loop budget checks.
  static int estimateTextTokens(String text) => _estimateBudgetTokens(text);

  /// Estimates total prompt tokens across a list of [ChatMessagePayload] turns.
  static int estimateWireMessagesTokens(List<ChatMessagePayload> messages) {
    var total = 0;
    for (final m in messages) {
      total += _estimateBudgetTokens(m.content) + 10;
      if (m.toolCalls.isNotEmpty) {
        for (final tc in m.toolCalls) {
          total += _estimateBudgetTokens(tc.toolName) + _estimateBudgetTokens(tc.arguments.toString()) + 12;
        }
      }
    }
    return total;
  }

  static int _estimateBudgetTokens(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 0;
    var ascii = 0;
    var nonAscii = 0;
    for (final rune in trimmed.runes) {
      if (rune <= 0x7F) {
        ascii += 1;
      } else {
        nonAscii += 1;
      }
    }
    final est = (ascii / 3.4).ceil() + (nonAscii / 1.5).ceil();
    return math.max(TokenUsage.estimateTokens(trimmed), est);
  }

  static String _truncateCleanly(String raw, int maxChars) {
    final trimmed = raw.trim();
    if (trimmed.length <= maxChars) return trimmed;
    final slice = trimmed.substring(0, math.max(0, maxChars - 6));
    final lastBreak = math.max(slice.lastIndexOf('\n'), slice.lastIndexOf(' '));
    final cut = lastBreak > (maxChars * 0.6).floor() ? slice.substring(0, lastBreak) : slice;
    return '${cut.trimRight()} [...]';
  }
}
