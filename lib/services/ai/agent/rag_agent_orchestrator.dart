import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/model_reasoning_profile.dart';
import 'package:folio_agent/services/ai/agent/agent_evidence.dart';
import 'package:folio_agent/services/ai/agent/citation_verifier.dart';
import 'package:folio_agent/services/ai/agent/context/context_budget_manager.dart';
import 'package:folio_agent/services/ai/agent/tools/controlled_tool_executor.dart';
import 'package:folio_agent/services/ai/agent/context/conversation_document_tracker.dart';
import 'package:folio_agent/services/ai/agent/context/conversation_memory_compactor.dart';
import 'package:folio_agent/services/ai/agent/explicit_file_resolver.dart';
import 'package:folio_agent/services/ai/agent/query_analyzer.dart';
import 'package:folio_agent/services/ai/agent/tools/tool_call_parser.dart';
import 'package:folio_agent/services/ai/providers/ai_provider_registry.dart';
import 'package:folio_agent/services/ai/orchestration/direct_chat_orchestrator.dart';
import 'package:uuid/uuid.dart';

/// Optional resolver returning the exact runtime context window for [provider]
/// and [modelId] (for example, the active GGUF model's [LocalModelConfig.contextSize]).
typedef ContextWindowResolver = Future<int?> Function(ProviderConfiguration provider, String modelId);

/// Optional resolver returning whether the active model for [provider] and
/// [modelId] is a reasoning model (`true`) or a non-reasoning model (`false`).
typedef ReasoningModelResolver = Future<bool> Function(ProviderConfiguration provider, String modelId);

/// Grounded 7-stage RAG and controlled-tool implementation of [IAgentOrchestrator].
///
/// Pipeline stages:
/// 1. Query/intent interpretation & query decomposition ([RagQueryAnalyzer]).
/// 2. Scoped retrieval via FolioAgent's Search Engine (per-conversation folder/type scope).
/// 3. Chunk hydration with full source location metadata intact.
/// 4. Optional local cross-encoder reranking when enabled in Search/Conversation settings.
/// 5. Token-budgeted context assembly ([ContextBudgetManager]) with multi-doc fairness
/// and strict minimal-excerpt caps for external APIs.
/// 6. Grounded generation + multi-step tool loop supporting both native function calling
/// and structured prompt fallback with max-iteration guardrails.
/// 7. Verified citation extraction & SQLite persistence ([CitationVerifier]).
class RagAgentOrchestrator implements IAgentOrchestrator {
  static const Uuid _uuid = Uuid();
  static const int defaultMaxToolIterations = 8;

  final AiProviderRegistry providerRegistry;
  final IConversationRepository conversationRepository;
  final ControlledToolExecutor toolExecutor;
  final IDocumentRepository documentRepository;
  final IFolderRepository folderRepository;
  final IMemoryRepository? memoryRepository;
  final MemorySettings Function() memorySettingsReader;
  final ConversationMemoryCompactor? memoryCompactor;
  final ExplicitFileResolver explicitFileResolver;
  final ConversationDocumentTracker conversationDocumentTracker;
  final RagQueryAnalyzer queryAnalyzer;
  final ContextBudgetManager contextBudgetManager;
  final ToolCallParser toolCallParser;
  final CitationVerifier citationVerifier;
  final ContextWindowResolver? contextWindowResolver;
  final ReasoningModelResolver? reasoningModelResolver;
  final bool Function()? localNativeToolsAvailable;
  final int maxToolIterations;

  const RagAgentOrchestrator({
    required this.providerRegistry,
    required this.conversationRepository,
    required this.toolExecutor,
    required this.documentRepository,
    required this.folderRepository,
    this.memoryRepository,
    MemorySettings Function()? memorySettingsReader,
    this.memoryCompactor,
    this.explicitFileResolver = const ExplicitFileResolver(),
    this.conversationDocumentTracker = const ConversationDocumentTracker(),
    this.queryAnalyzer = const RagQueryAnalyzer(),
    this.contextBudgetManager = const ContextBudgetManager(),
    this.toolCallParser = const ToolCallParser(),
    this.citationVerifier = const CitationVerifier(),
    this.contextWindowResolver,
    this.reasoningModelResolver,
    this.localNativeToolsAvailable,
    this.maxToolIterations = defaultMaxToolIterations,
  }) : memorySettingsReader = memorySettingsReader ?? _defaultMemorySettings;

  static MemorySettings _defaultMemorySettings() => const MemorySettings();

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

    // Validate privacy consent & build provider BEFORE persisting messages.
    final adapter = providerRegistry.createProvider(request.provider, requireProviderEnabled: true);

    try {
      var conversation = await conversationRepository.getConversationById(request.conversationId);
      if (conversation == null) {
        throw const UserFacingException('Conversation no longer exists.');
      }

      final effectiveScope = request.retrievalSettings ?? conversation.retrievalSettings;
      final effectiveModel = _effectiveModelId(request.provider, request.modelOverride ?? conversation.modelId);
      final effectiveMode = request.agentMode;

      final existingMessages = await conversationRepository.getMessages(conversation.id);
      var now = DateTime.now().toUtc();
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

        final needsUpdate =
            (existingMessages.isEmpty && _isDefaultTitle(conversation.title)) ||
            conversation.agentMode != effectiveMode ||
            conversation.providerId != request.provider.id ||
            conversation.modelId != effectiveModel ||
            conversation.retrievalSettings != effectiveScope;
        if (needsUpdate) {
          conversation = conversation.copyWith(
            title: (existingMessages.isEmpty && _isDefaultTitle(conversation.title)) ? _deriveTitle(trimmedPrompt) : conversation.title,
            providerId: request.provider.id,
            modelId: effectiveModel,
            agentMode: effectiveMode,
            retrievalSettings: effectiveScope,
            updatedAt: now,
          );
          await conversationRepository.updateConversation(conversation);
        }
      }

      final allMessages = await conversationRepository.getMessages(conversation.id);
      final activeWindow = _messagesInActiveContext(allMessages, conversation.contextClearedAt);
      // Exclude the just-persisted user turn from history because ContextBudgetManager appends it cleanly at the end.
      final priorHistory = (activeWindow.isNotEmpty && activeWindow.last.role == ChatMessageRole.user)
          ? activeWindow.sublist(0, activeWindow.length - 1)
          : activeWindow;

      final evidenceRegistry = EvidenceRegistry();
      final toolActivities = <AgentToolActivityRecord>[];

      // --- Stage 1: Explicit Filename Resolution, Conversation Document Context & Query Interpretation ---
      final resolvedContextWindow =
          await contextWindowResolver?.call(request.provider, effectiveModel) ?? request.provider.settings.contextLength;
      final isReasoningModel = reasoningModelResolver != null
          ? await reasoningModelResolver!(request.provider, effectiveModel)
          : ModelReasoningDetector.resolve(profile: request.provider.settings.reasoningProfile, modelId: effectiveModel).isReasoning;

      final analysis = queryAnalyzer.analyze(trimmedPrompt, mode: effectiveMode);
      final stats = await documentRepository.getLibraryStats();
      final hasIndexedDocs = stats.indexedDocuments > 0 || stats.totalDocuments > 0;

      // Resolve any explicitly named files in the prompt against the user's library
      // (supporting spaces, Unicode, relative paths, and quoted/backticked names).
      final librarySnapshot = hasIndexedDocs
          ? await _loadEnabledLibrarySnapshot()
          : (docs: const <IndexedDocument>[], folderNamesById: const <String, String>{});
      final allLibraryDocs = librarySnapshot.docs;
      final explicitResolution = explicitFileResolver.resolve(
        rawPrompt: trimmedPrompt,
        libraryDocuments: allLibraryDocs,
        preferredFolderIds: effectiveScope.folderIds,
      );

      // If the user explicitly named file(s) that are missing or not indexed yet,
      // never silently search unrelated files — report honestly with suggestions.
      if (explicitResolution.hasOnlyUnavailableTargets) {
        final missingText = _buildMissingExplicitFileMessage(explicitResolution);
        yield AgentTextDeltaEvent(textDelta: missingText, accumulatedText: missingText);
        final assistantMessage = AgentMessage(
          id: _uuid.v4(),
          conversationId: conversation.id,
          role: ChatMessageRole.assistant,
          content: missingText,
          createdAt: DateTime.now().toUtc(),
          tokenUsage: TokenUsage(
            promptTokens: TokenUsage.estimateTokens(trimmedPrompt),
            completionTokens: TokenUsage.estimateTokens(missingText),
            contextWindowTokens: resolvedContextWindow,
            isEstimated: true,
          ),
          citations: const [],
          toolActivities: List.unmodifiable(toolActivities),
        );
        await conversationRepository.upsertMessage(assistantMessage);
        yield AgentTurnCompletedEvent(assistantMessage: assistantMessage, wasCancelled: false);
        return;
      }

      // Track every document referenced anywhere across the active conversation so
      // follow-up references like "make a summary of the pdf" resolve accurately.
      final conversationDocs = conversationDocumentTracker.extract(
        history: priorHistory,
        libraryDocuments: allLibraryDocs,
        folderNamesById: librarySnapshot.folderNamesById,
        memorySummary: conversation.memorySummary,
      );

      final lockedDocIds = explicitResolution.lockedDocumentIds;
      final lockedFileNames = [for (final d in explicitResolution.resolvedIndexedDocuments) d.fileName];

      final scopedExecutor = toolExecutor.withScopeAndContext(
        scope: effectiveScope,
        lockedDocumentIds: lockedDocIds,
        activeConversationId: conversation.id,
      );

      final exposeTools = scopedExecutor.registeredTools.isNotEmpty;
      final activeTools = exposeTools ? scopedExecutor.registeredTools : const <AgentToolDefinition>[];
      final useNativeTools = exposeTools && (!request.provider.isInAppLocal || (localNativeToolsAvailable?.call() ?? false));
      final summaryChunkCap = resolvedContextWindow <= 4096 ? math.min(effectiveScope.maxChunks, 5) : effectiveScope.maxChunks;

      // --- Stages 2–4: Deterministic Explicit Targets & Document-Only Local Fallback ---
      // In Hybrid & General modes (and Document-only with native tools), tools stay
      // directly under the AI's control so the model decides which tool & document to use.
      if (explicitResolution.resolvedIndexedDocuments.isNotEmpty) {
        yield AgentStatusEvent(
          statusMessage: lockedFileNames.length == 1
              ? 'Focusing exclusively on "${lockedFileNames.first}"...'
              : 'Focusing exclusively on ${lockedFileNames.length} requested files...',
        );
        final strippedPrompt = ExplicitFileResolver.stripMentionedFilenames(trimmedPrompt, explicitResolution.matchedMentions);
        final distilledTopic = RagQueryAnalyzer.distillSearchQuery(strippedPrompt, maxTerms: 8);
        final wantsSummary = RegExp(
          r'\b(summarize|summary|overview|outline|explain|read|what is this|about)\b',
          caseSensitive: false,
        ).hasMatch(strippedPrompt);

        if (explicitResolution.resolvedIndexedDocuments.length == 1) {
          final targetDoc = explicitResolution.resolvedIndexedDocuments.first;
          if (distilledTopic.isNotEmpty && !wantsSummary) {
            final inv = AgentToolInvocation(
              callId: 'rag_single_search_${_uuid.v4().substring(0, 6)}',
              toolName: 'search_within_document',
              arguments: {'document_id': targetDoc.id, 'query': distilledTopic, 'limit': summaryChunkCap, 'context_window': 1},
            );
            final outcome = await _runAndRecordTool(
              executor: scopedExecutor,
              invocation: inv,
              evidenceRegistry: evidenceRegistry,
              activities: toolActivities,
              onToolApprovalRequired: onToolApprovalRequired,
            );
            for (final ev in outcome.events) {
              yield ev;
            }
          }
          if (wantsSummary || evidenceRegistry.isEmpty) {
            final inv = AgentToolInvocation(
              callId: 'rag_single_summary_${_uuid.v4().substring(0, 6)}',
              toolName: 'get_document_summary',
              arguments: {'document_id': targetDoc.id, 'max_chunks': summaryChunkCap, if (resolvedContextWindow <= 4096) 'max_chars': 2400},
            );
            final outcome = await _runAndRecordTool(
              executor: scopedExecutor,
              invocation: inv,
              evidenceRegistry: evidenceRegistry,
              activities: toolActivities,
              onToolApprovalRequired: onToolApprovalRequired,
            );
            for (final ev in outcome.events) {
              yield ev;
            }
          }
        } else {
          final inv = AgentToolInvocation(
            callId: 'rag_explicit_compare_${_uuid.v4().substring(0, 6)}',
            toolName: 'compare_documents',
            arguments: {'document_ids': lockedDocIds.toList(), if (distilledTopic.isNotEmpty) 'topic': distilledTopic},
          );
          final outcome = await _runAndRecordTool(
            executor: scopedExecutor,
            invocation: inv,
            evidenceRegistry: evidenceRegistry,
            activities: toolActivities,
            onToolApprovalRequired: onToolApprovalRequired,
          );
          for (final ev in outcome.events) {
            yield ev;
          }
        }
      } else if (hasIndexedDocs &&
          (analysis.referencedDocumentIds.isNotEmpty ||
              (analysis.referencedFolderIds.isNotEmpty && trimmedPrompt.toLowerCase().contains('summarize')))) {
        // Explicit guided-workflow targets embedded by UI dialogs (`document_id:` / `folder_id:`).
        yield const AgentStatusEvent(statusMessage: 'Loading selected document context...');
        if (analysis.referencedDocumentIds.length >= 2) {
          final inv = AgentToolInvocation(
            callId: 'rag_compare_${_uuid.v4().substring(0, 6)}',
            toolName: 'compare_documents',
            arguments: {
              'document_ids': analysis.referencedDocumentIds,
              if (analysis.searchQueries.isNotEmpty) 'topic': analysis.searchQueries.first,
            },
          );
          final outcome = await _runAndRecordTool(
            executor: scopedExecutor,
            invocation: inv,
            evidenceRegistry: evidenceRegistry,
            activities: toolActivities,
            onToolApprovalRequired: onToolApprovalRequired,
          );
          for (final ev in outcome.events) {
            yield ev;
          }
        } else if (analysis.referencedDocumentIds.length == 1) {
          final docId = analysis.referencedDocumentIds.first;
          final inv = AgentToolInvocation(
            callId: 'rag_doc_${_uuid.v4().substring(0, 6)}',
            toolName: 'get_document_summary',
            arguments: {'document_id': docId, 'max_chunks': summaryChunkCap, if (resolvedContextWindow <= 4096) 'max_chars': 2400},
          );
          final outcome = await _runAndRecordTool(
            executor: scopedExecutor,
            invocation: inv,
            evidenceRegistry: evidenceRegistry,
            activities: toolActivities,
            onToolApprovalRequired: onToolApprovalRequired,
          );
          for (final ev in outcome.events) {
            yield ev;
          }
        } else {
          final inv = AgentToolInvocation(
            callId: 'rag_folder_${_uuid.v4().substring(0, 6)}',
            toolName: 'get_document_summary',
            arguments: {
              'folder_id': analysis.referencedFolderIds.first,
              'max_chunks': summaryChunkCap,
              if (resolvedContextWindow <= 4096) 'max_chars': 2400,
            },
          );
          final outcome = await _runAndRecordTool(
            executor: scopedExecutor,
            invocation: inv,
            evidenceRegistry: evidenceRegistry,
            activities: toolActivities,
            onToolApprovalRequired: onToolApprovalRequired,
          );
          for (final ev in outcome.events) {
            yield ev;
          }
        }
      } else if (effectiveMode == AgentMode.documentOnly && !useNativeTools && hasIndexedDocs) {
        // Strict Document-only mode on local models without native function calling:
        // resolve anaphoric references strictly against conversation-discussed docs
        // (never blindly searching unrelated files), and pre-fetch scoped evidence for new topics.
        final anaphoricCandidates = (analysis.isAnaphoricDocumentReference || analysis.isFollowUpQuestion)
            ? ConversationDocumentTracker.resolveAnaphoricCandidates(conversationDocs, fileTypeHint: analysis.referencedFileType)
            : const <ConversationReferencedDocument>[];

        if (anaphoricCandidates.isNotEmpty) {
          final primaryDoc = anaphoricCandidates.first;
          yield AgentStatusEvent(statusMessage: 'Reading "${primaryDoc.fileName}" from this conversation...');
          if (analysis.wantsSummary) {
            final inv = AgentToolInvocation(
              callId: 'rag_conv_summary_${_uuid.v4().substring(0, 6)}',
              toolName: 'get_document_summary',
              arguments: {
                'document_id': primaryDoc.documentId,
                'max_chunks': summaryChunkCap,
                if (resolvedContextWindow <= 4096) 'max_chars': 2400,
              },
            );
            final outcome = await _runAndRecordTool(
              executor: scopedExecutor,
              invocation: inv,
              evidenceRegistry: evidenceRegistry,
              activities: toolActivities,
              onToolApprovalRequired: onToolApprovalRequired,
            );
            for (final ev in outcome.events) {
              yield ev;
            }
          } else {
            final followUpQuery = analysis.searchQueries.isNotEmpty ? analysis.searchQueries.first : trimmedPrompt;
            for (final doc in anaphoricCandidates.take(3)) {
              if (cancelToken?.isCancelled ?? false) break;
              final inv = AgentToolInvocation(
                callId: 'rag_followup_${_uuid.v4().substring(0, 6)}',
                toolName: 'search_within_document',
                arguments: {'document_id': doc.documentId, 'query': followUpQuery, 'limit': 4, 'context_window': 1},
              );
              final outcome = await _runAndRecordTool(
                executor: scopedExecutor,
                invocation: inv,
                evidenceRegistry: evidenceRegistry,
                activities: toolActivities,
                onToolApprovalRequired: onToolApprovalRequired,
              );
              for (final ev in outcome.events) {
                yield ev;
              }
            }
          }
        } else if (analysis.isLibraryStatsQuestion) {
          yield const AgentStatusEvent(statusMessage: 'Checking library statistics...');
          final inv = AgentToolInvocation(
            callId: 'rag_stats_${_uuid.v4().substring(0, 6)}',
            toolName: 'get_library_stats',
            arguments: const {},
          );
          final outcome = await _runAndRecordTool(
            executor: scopedExecutor,
            invocation: inv,
            evidenceRegistry: evidenceRegistry,
            activities: toolActivities,
            onToolApprovalRequired: onToolApprovalRequired,
          );
          for (final ev in outcome.events) {
            yield ev;
          }
        } else if (analysis.isInventoryQuestion) {
          yield const AgentStatusEvent(statusMessage: 'Listing indexed documents...');
          final inv = AgentToolInvocation(
            callId: 'rag_list_${_uuid.v4().substring(0, 6)}',
            toolName: 'list_documents',
            arguments: {'limit': 25},
          );
          final outcome = await _runAndRecordTool(
            executor: scopedExecutor,
            invocation: inv,
            evidenceRegistry: evidenceRegistry,
            activities: toolActivities,
            onToolApprovalRequired: onToolApprovalRequired,
          );
          for (final ev in outcome.events) {
            yield ev;
          }
        } else {
          yield const AgentStatusEvent(statusMessage: 'Searching indexed documents...');
          final perQueryLimit = effectiveScope.maxChunks.clamp(4, 15);
          for (var qi = 0; qi < analysis.searchQueries.length; qi++) {
            if (cancelToken?.isCancelled ?? false) break;
            final q = analysis.searchQueries[qi];
            final inv = AgentToolInvocation(
              callId: 'rag_search_${qi}_${_uuid.v4().substring(0, 6)}',
              toolName: 'search_documents',
              arguments: {
                'query': q,
                'mode': effectiveScope.searchMode.storageKey,
                'limit': perQueryLimit,
                if (effectiveScope.folderIds.isNotEmpty) 'folder_ids': effectiveScope.folderIds.toList(),
                if (effectiveScope.fileTypes.isNotEmpty) 'file_types': effectiveScope.fileTypes.toList(),
              },
            );
            final outcome = await _runAndRecordTool(
              executor: scopedExecutor,
              invocation: inv,
              evidenceRegistry: evidenceRegistry,
              activities: toolActivities,
              onToolApprovalRequired: onToolApprovalRequired,
            );
            for (final ev in outcome.events) {
              yield ev;
            }
          }
        }
      }

      // --- Document-only Pre-Loop Zero-Evidence Honesty Guard (non-native local models) ---
      if (effectiveMode == AgentMode.documentOnly &&
          !useNativeTools &&
          evidenceRegistry.isEmpty &&
          !analysis.isInventoryQuestion &&
          !analysis.isLibraryStatsQuestion) {
        final refusalText = _buildInsufficientEvidenceMessage(hasIndexedDocs: hasIndexedDocs, scope: effectiveScope, query: trimmedPrompt);
        yield AgentTextDeltaEvent(textDelta: refusalText, accumulatedText: refusalText);
        final assistantMessage = AgentMessage(
          id: _uuid.v4(),
          conversationId: conversation.id,
          role: ChatMessageRole.assistant,
          content: refusalText,
          createdAt: DateTime.now().toUtc(),
          tokenUsage: TokenUsage(
            promptTokens: TokenUsage.estimateTokens(trimmedPrompt),
            completionTokens: TokenUsage.estimateTokens(refusalText),
            contextWindowTokens: resolvedContextWindow,
            isEstimated: true,
          ),
          citations: const [],
          toolActivities: List.unmodifiable(toolActivities),
        );
        await conversationRepository.upsertMessage(assistantMessage);
        yield AgentTurnCompletedEvent(assistantMessage: assistantMessage, wasCancelled: false);
        return;
      }

      // --- Stage 5: Proactive Auto-Compaction & Token-Budgeted Context Assembly ---
      final memSettings = memorySettingsReader();
      final crossMemories = (memoryRepository != null && memSettings.enabled)
          ? await memoryRepository!.getMemories(onlyEnabled: true)
          : const <AgentMemoryEntry>[];

      var activeMemorySummary = conversation.memorySummary;
      var activeSummaryUpToSeq = conversation.memorySummaryUpToSequence;

      // Filter out older turns that were already folded into `memorySummary` so we
      // never duplicate compacted messages in the prompt window.
      var uncompactedHistory = _uncompactedHistory(priorHistory, activeMemorySummary, activeSummaryUpToSeq);

      // Proactive automatic context compaction: when uncompacted history approaches
      // >= 75% of the input budget, compact older turns into `memorySummary` BEFORE
      // assembling the prompt so long chats keep flowing smoothly within the window.
      final reservedOutEst = math.min(
        request.provider.settings.maxOutputTokens.clamp(128, 32768),
        math.max(256, resolvedContextWindow ~/ 3),
      );
      final approxInputBudget = math.max(512, resolvedContextWindow - reservedOutEst);
      final historyTokensEst = uncompactedHistory.fold<int>(
        0,
        (sum, m) => sum + (m.isError ? 0 : ContextBudgetManager.estimateTextTokens(m.content) + 10),
      );
      final fixedTokensEst =
          ContextBudgetManager.estimateTextTokens(trimmedPrompt) +
          ContextBudgetManager.estimateTextTokens(activeMemorySummary ?? '') +
          (useNativeTools && !request.provider.isExternal ? 750 : 450);

      if (memoryCompactor != null &&
          uncompactedHistory.length >= 4 &&
          (historyTokensEst + fixedTokensEst) >= (approxInputBudget * 0.75).floor()) {
        final keepRecent = resolvedContextWindow <= 4096 ? 2 : 4;
        if (uncompactedHistory.length > keepRecent) {
          final toCompact = uncompactedHistory.sublist(0, uncompactedHistory.length - keepRecent);
          yield const AgentStatusEvent(statusMessage: 'Compacting conversation context...');
          final compacted = await memoryCompactor!.compactNow(
            conversationId: conversation.id,
            provider: request.provider,
            modelId: effectiveModel,
            agedOutMessages: toCompact,
            existingSummary: activeMemorySummary,
            existingSummaryUpToSequence: activeSummaryUpToSeq,
            contextWindowTokens: resolvedContextWindow,
          );
          if (compacted != null && compacted.trim().isNotEmpty) {
            activeMemorySummary = compacted;
            final refreshed = await conversationRepository.getConversationById(conversation.id);
            if (refreshed != null) {
              conversation = refreshed;
              activeSummaryUpToSeq = refreshed.memorySummaryUpToSequence;
            }
            uncompactedHistory = uncompactedHistory.sublist(uncompactedHistory.length - keepRecent);
          }
        }
      }

      // Keep activeTools and tool-fallback format consistent across turns so the
      // system prompt and native tool schema prefix stay invariant for KV-cache reuse.
      var assembled = contextBudgetManager.assemble(
        mode: effectiveMode,
        provider: request.provider,
        contextWindowTokens: resolvedContextWindow,
        maxOutputTokens: request.provider.settings.maxOutputTokens,
        userPrompt: trimmedPrompt,
        historyMessages: uncompactedHistory,
        availableEvidence: evidenceRegistry.items,
        availableTools: activeTools,
        includePromptToolFallback: exposeTools && !useNativeTools,
        reserveNativeToolsBudget: useNativeTools,
        isReasoningModel: isReasoningModel,
        conversationMemorySummary: activeMemorySummary,
        crossConversationMemories: crossMemories,
        memorySettings: memSettings,
        lockedFileNames: lockedFileNames,
        conversationDocuments: conversationDocs,
      );

      // If ContextBudgetManager still had to drop older history messages and we
      // didn't just compact above, compact them synchronously right now so they
      // remain available via `memorySummary` on this exact turn.
      if (memoryCompactor != null && assembled.trimmedOutMessages.isNotEmpty) {
        yield const AgentStatusEvent(statusMessage: 'Compacting earlier turns to fit context window...');
        final compacted = await memoryCompactor!.compactNow(
          conversationId: conversation.id,
          provider: request.provider,
          modelId: effectiveModel,
          agedOutMessages: assembled.trimmedOutMessages,
          existingSummary: activeMemorySummary,
          existingSummaryUpToSequence: activeSummaryUpToSeq,
          contextWindowTokens: resolvedContextWindow,
        );
        if (compacted != null && compacted.trim().isNotEmpty) {
          activeMemorySummary = compacted;
          final refreshed = await conversationRepository.getConversationById(conversation.id);
          if (refreshed != null) {
            conversation = refreshed;
            activeSummaryUpToSeq = refreshed.memorySummaryUpToSequence;
          }
          final trimmedIds = {for (final m in assembled.trimmedOutMessages) m.id};
          uncompactedHistory = [
            for (final m in uncompactedHistory)
              if (!trimmedIds.contains(m.id)) m,
          ];
          assembled = contextBudgetManager.assemble(
            mode: effectiveMode,
            provider: request.provider,
            contextWindowTokens: resolvedContextWindow,
            maxOutputTokens: request.provider.settings.maxOutputTokens,
            userPrompt: trimmedPrompt,
            historyMessages: uncompactedHistory,
            availableEvidence: evidenceRegistry.items,
            availableTools: activeTools,
            includePromptToolFallback: exposeTools && !useNativeTools,
            reserveNativeToolsBudget: useNativeTools,
            isReasoningModel: isReasoningModel,
            conversationMemorySummary: activeMemorySummary,
            crossConversationMemories: crossMemories,
            memorySettings: memSettings,
            lockedFileNames: lockedFileNames,
            conversationDocuments: conversationDocs,
          );
        }
      }

      // --- Stage 6: Grounded Generation + Multi-Step Tool Loop ---
      final loopMessages = List<ChatMessagePayload>.of(assembled.wireMessages);
      // Seed duplicate-call guard with any pre-fetched Stage 2–4 tool calls so models
      // never waste a loop iteration repeating an already-fetched document read/summary.
      final seenToolCallSignatures = <String>{
        for (final act in toolActivities)
          if (act.succeeded) '${act.toolName}:${jsonEncode(act.arguments)}',
      };

      String finalRawText = '';
      TokenUsage? reportedUsage;
      String? lastFinishReason;
      var wasCancelled = false;
      var didCompactRetry = false;
      var didOverflowRetry = false;

      if (evidenceRegistry.isNotEmpty) {
        yield AgentStatusEvent(
          statusMessage:
              'Drafting grounded answer from ${evidenceRegistry.distinctDocumentIds.length} '
              'source${evidenceRegistry.distinctDocumentIds.length == 1 ? '' : 's'}...',
        );
      }

      try {
        for (var iteration = 0; iteration <= maxToolIterations + (didCompactRetry ? 1 : 0) + (didOverflowRetry ? 1 : 0); iteration++) {
          if (cancelToken?.isCancelled ?? false) {
            wasCancelled = true;
            break;
          }

          // Guard against multi-step tool accumulation overflowing the model's context window.
          if (_compactLoopMessagesIfNeeded(
            loopMessages,
            contextWindowTokens: resolvedContextWindow,
            reservedOutputTokens: assembled.reservedOutputTokens,
            reserveNativeTools: useNativeTools && !request.provider.isExternal,
            toolCount: activeTools.length,
          )) {
            yield const AgentStatusEvent(statusMessage: 'Compacting intermediate tool context...');
          }

          final isFinalForcedPass = iteration >= maxToolIterations;
          final completionRequest = ChatCompletionRequest(
            modelId: effectiveModel,
            messages: List.unmodifiable(loopMessages),
            maxOutputTokens: assembled.reservedOutputTokens,
            temperature: effectiveMode == AgentMode.documentOnly
                ? request.provider.settings.temperature.clamp(0.0, 0.35)
                : request.provider.settings.temperature,
            stream: request.provider.settings.streamingEnabled,
            contextLength: resolvedContextWindow,
            tools: (!isFinalForcedPass && useNativeTools) ? activeTools : const [],
          );

          final iterBuffer = StringBuffer();
          final nativeToolCalls = <AgentToolInvocation>[];
          var streamedAnyToUi = false;

          try {
            await for (final event in adapter.streamCompletion(completionRequest, cancelToken: cancelToken)) {
              if (event.textDelta.isNotEmpty) {
                iterBuffer.write(event.textDelta);
                final current = iterBuffer.toString();
                if (!ToolCallParser.mightBePendingToolCallPrefix(current)) {
                  streamedAnyToUi = true;
                  yield AgentTextDeltaEvent(textDelta: event.textDelta, accumulatedText: current);
                }
              }
              if (event.usage != null) {
                reportedUsage = event.usage;
              }
              if (event.toolCalls.isNotEmpty) {
                nativeToolCalls.addAll(event.toolCalls);
              }
              if (event.finishReason != null) {
                lastFinishReason = event.finishReason;
              }
              if (event.finishReason == 'cancelled') {
                wasCancelled = true;
              }
            }
          } on UserFacingException catch (e) {
            if (!wasCancelled && !streamedAnyToUi && !didOverflowRetry && _isContextOverflowError(e.message)) {
              didOverflowRetry = true;
              yield const AgentStatusEvent(statusMessage: 'Context window full — compacting and retrying...');
              _shrinkLoopMessagesForOverflow(
                loopMessages,
                targetTokens: math.max(512, ((resolvedContextWindow - assembled.reservedOutputTokens) * 0.55).floor()),
              );
              continue;
            }
            rethrow;
          }

          if (cancelToken?.isCancelled ?? false) {
            wasCancelled = true;
          }

          final iterRaw = iterBuffer.toString();
          final promptParsed = toolCallParser.parse(iterRaw);
          final requestedTools = nativeToolCalls.isNotEmpty ? nativeToolCalls : promptParsed.invocations;

          if (wasCancelled || requestedTools.isEmpty || isFinalForcedPass) {
            final candidateText = toolCallParser.stripToolCallMarkup(iterRaw);
            if (!wasCancelled && candidateText.trim().isEmpty && !didCompactRetry) {
              // Retry once with a compact prompt that still retains recent turns +
              // rolling summary so per-conversation memory is never wiped on retry.
              didCompactRetry = true;
              final recentHistoryTail = uncompactedHistory.length <= 4
                  ? uncompactedHistory
                  : uncompactedHistory.sublist(uncompactedHistory.length - 4);
              final compact = contextBudgetManager.assemble(
                mode: effectiveMode,
                provider: request.provider,
                contextWindowTokens: (resolvedContextWindow ~/ 2).clamp(1024, 8192),
                maxOutputTokens: assembled.reservedOutputTokens,
                userPrompt: trimmedPrompt,
                historyMessages: recentHistoryTail,
                availableEvidence: evidenceRegistry.items.take(4).toList(),
                availableTools: const [],
                includePromptToolFallback: false,
                isReasoningModel: isReasoningModel,
                conversationMemorySummary: activeMemorySummary,
                crossConversationMemories: crossMemories,
                memorySettings: memSettings,
                lockedFileNames: lockedFileNames,
                conversationDocuments: conversationDocs,
              );
              loopMessages
                ..clear()
                ..addAll(compact.wireMessages);
              yield const AgentStatusEvent(statusMessage: 'Retrying with compact context...');
              continue;
            }

            finalRawText = candidateText;
            if (!streamedAnyToUi && finalRawText.isNotEmpty) {
              yield AgentTextDeltaEvent(textDelta: finalRawText, accumulatedText: finalRawText);
            }
            break;
          }

          // Record assistant tool-call turn in wire transcript.
          loopMessages.add(
            ChatMessagePayload(
              role: ChatMessageRole.assistant,
              content: promptParsed.cleanedText,
              toolCalls: nativeToolCalls.isNotEmpty ? requestedTools : const [],
            ),
          );

          // Execute each requested tool with allow-list, permission, and duplicate-call guards.
          for (final invocation in requestedTools) {
            if (cancelToken?.isCancelled ?? false) {
              wasCancelled = true;
              break;
            }

            final sig = '${invocation.toolName}:${jsonEncode(invocation.arguments)}';
            if (!seenToolCallSignatures.add(sig)) {
              const dupMsg =
                  'Status: skipped — Duplicate tool call with identical arguments already executed in this turn. '
                  'Either answer directly using the prior tool result or try a different query/tool.';
              if (nativeToolCalls.isNotEmpty) {
                loopMessages.add(
                  ChatMessagePayload(
                    role: ChatMessageRole.tool,
                    content: dupMsg,
                    toolCallId: invocation.callId,
                    toolName: invocation.toolName,
                  ),
                );
              } else {
                loopMessages.add(ChatMessagePayload(role: ChatMessageRole.user, content: dupMsg));
              }
              continue;
            }

            final outcome = await _runAndRecordTool(
              executor: scopedExecutor,
              invocation: invocation,
              evidenceRegistry: evidenceRegistry,
              activities: toolActivities,
              onToolApprovalRequired: onToolApprovalRequired,
            );
            for (final ev in outcome.events) {
              yield ev;
            }

            final observationText = _formatToolObservationForModel(
              result: outcome.result,
              registeredEvidence: outcome.registeredEvidence,
              isExternalProvider: request.provider.isExternal,
              contextWindowTokens: resolvedContextWindow,
            );

            if (nativeToolCalls.isNotEmpty) {
              loopMessages.add(
                ChatMessagePayload(
                  role: ChatMessageRole.tool,
                  content: observationText,
                  toolCallId: invocation.callId,
                  toolName: invocation.toolName,
                ),
              );
            } else {
              loopMessages.add(
                ChatMessagePayload(
                  role: ChatMessageRole.user,
                  content:
                      'TOOL RESULT (${invocation.toolName}):\n$observationText\n\n'
                      'Now continue answering the user request using the numbered citations [1], [2], etc. when referencing excerpts.',
                ),
              );
            }
          }

          if (iteration + 1 == maxToolIterations) {
            loopMessages.add(
              const ChatMessagePayload(
                role: ChatMessageRole.user,
                content: 'Maximum tool steps reached. Provide the final grounded answer now with inline citations [1], [2], etc.',
              ),
            );
          }
        }

        // Document-only post-loop honesty guard when native tools were active and no evidence was retrieved.
        final ranInventoryOrStats = toolActivities.any(
          (a) =>
              a.succeeded && (a.toolName == 'list_documents' || a.toolName == 'list_indexed_folders' || a.toolName == 'get_library_stats'),
        );
        if (!wasCancelled &&
            effectiveMode == AgentMode.documentOnly &&
            useNativeTools &&
            evidenceRegistry.isEmpty &&
            !ranInventoryOrStats &&
            !analysis.isInventoryQuestion &&
            !analysis.isLibraryStatsQuestion) {
          finalRawText = _buildInsufficientEvidenceMessage(hasIndexedDocs: hasIndexedDocs, scope: effectiveScope, query: trimmedPrompt);
          yield AgentTextDeltaEvent(textDelta: finalRawText, accumulatedText: finalRawText);
        }

        if (!wasCancelled && finalRawText.trim().isEmpty) {
          final reasonNote = lastFinishReason == 'length' ? ' (context or output token limit reached)' : '';
          throw UserFacingException(
            'The model stopped without generating a response$reasonNote. '
            'Try increasing Context size in Model Settings or reducing Retrieval Scope max chunks.',
          );
        }
      } on UserFacingException catch (e) {
        final partial = toolCallParser.stripToolCallMarkup(finalRawText).trim();
        final errContent = partial.isEmpty ? e.message : '$partial\n\n[Interrupted: ${e.message}]';
        final errMessage = AgentMessage(
          id: _uuid.v4(),
          conversationId: conversation.id,
          role: ChatMessageRole.assistant,
          content: errContent,
          createdAt: DateTime.now().toUtc(),
          isError: true,
          toolActivities: List.unmodifiable(toolActivities),
        );
        await conversationRepository.upsertMessage(errMessage);
        rethrow;
      }

      // --- Stage 7: Verified Citation Extraction & SQLite Persistence ---

      final assistantMessageId = _uuid.v4();
      final displayRaw = finalRawText.isEmpty && wasCancelled ? '_Generation stopped._' : finalRawText;
      final verification = citationVerifier.verify(
        rawText: displayRaw,
        messageId: assistantMessageId,
        evidenceRegistry: evidenceRegistry,
        mode: effectiveMode,
        prioritizedEvidence: evidenceRegistry.items,
      );

      if (verification.citations.isNotEmpty) {
        yield AgentCitationsEvent(citations: verification.citations);
      }

      final usage = reportedUsage ?? _estimateTurnUsage(loopMessages, verification.verifiedText, resolvedContextWindow);
      final assistantMessage = AgentMessage(
        id: assistantMessageId,
        conversationId: conversation.id,
        role: ChatMessageRole.assistant,
        content: verification.verifiedText.isEmpty && wasCancelled ? '_Generation stopped._' : verification.verifiedText,
        createdAt: DateTime.now().toUtc(),
        tokenUsage: usage,
        citations: verification.citations,
        toolActivities: List.unmodifiable(toolActivities),
      );
      await conversationRepository.upsertMessage(assistantMessage);

      // Schedule non-blocking rolling memory compaction when older turns aged out
      // OR when total context usage is approaching capacity (>= 75%) so the next turn starts clean.
      if (!wasCancelled && memoryCompactor != null) {
        if (assembled.trimmedOutMessages.isNotEmpty) {
          memoryCompactor!.scheduleCompaction(
            conversationId: conversation.id,
            provider: request.provider,
            modelId: effectiveModel,
            agedOutMessages: assembled.trimmedOutMessages,
            existingSummary: activeMemorySummary,
            existingSummaryUpToSequence: activeSummaryUpToSeq,
            contextWindowTokens: resolvedContextWindow,
          );
        } else if (usage.totalTokens >= (resolvedContextWindow * 0.75).floor() && uncompactedHistory.length >= 4) {
          final keepRecent = resolvedContextWindow <= 4096 ? 2 : 3;
          if (uncompactedHistory.length > keepRecent) {
            memoryCompactor!.scheduleCompaction(
              conversationId: conversation.id,
              provider: request.provider,
              modelId: effectiveModel,
              agedOutMessages: uncompactedHistory.sublist(0, uncompactedHistory.length - keepRecent),
              existingSummary: activeMemorySummary,
              existingSummaryUpToSequence: activeSummaryUpToSeq,
              contextWindowTokens: resolvedContextWindow,
            );
          }
        }
      }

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
        retrievalSettings: conversation.retrievalSettings,
        persistUserMessage: false,
      ),
      cancelToken: cancelToken,
      onToolApprovalRequired: onToolApprovalRequired,
    );
  }

  /// Renders [conversation], [messages], and verified source citations into a
  /// clean self-contained Markdown report.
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
      if (msg.citations.isNotEmpty) {
        buf.writeln();
        buf.writeln('### Sources');
        for (final c in msg.citations) {
          final folderPart = (c.folderName != null && c.folderName!.isNotEmpty) ? ' · ${c.folderName}' : '';
          buf.writeln('- [${c.citationOrder}] **${c.displayFileName}** — ${c.locationLabel}$folderPart');
        }
      }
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

  /// Delegates active context token calculation consistently with [DirectChatOrchestrator].
  static TokenUsage computeActiveContextUsage({
    required List<AgentMessage> messages,
    required DateTime? contextClearedAt,
    required int contextWindowTokens,
    String? memorySummary,
    int? memorySummaryUpToSequence,
  }) => DirectChatOrchestrator.computeActiveContextUsage(
    messages: messages,
    contextClearedAt: contextClearedAt,
    contextWindowTokens: contextWindowTokens,
    memorySummary: memorySummary,
    memorySummaryUpToSequence: memorySummaryUpToSequence,
  );

  Future<({AgentToolResult result, List<RetrievedEvidence> registeredEvidence, List<AgentTurnEvent> events})> _runAndRecordTool({
    required ControlledToolExecutor executor,
    required AgentToolInvocation invocation,
    required EvidenceRegistry evidenceRegistry,
    required List<AgentToolActivityRecord> activities,
    required ToolApprovalCallback? onToolApprovalRequired,
  }) async {
    final events = <AgentTurnEvent>[];
    final def = executor.findTool(invocation.toolName);
    final perm = def?.permissionLevel ?? ToolPermissionLevel.readOnly;
    final startStatus = perm == ToolPermissionLevel.readOnly ? 'running' : 'awaiting_approval';

    final pendingRecord = AgentToolActivityRecord(
      callId: invocation.callId,
      toolName: invocation.toolName,
      permissionLevel: perm,
      status: startStatus,
      summary: perm == ToolPermissionLevel.readOnly
          ? 'Running ${invocation.toolName}...'
          : 'Awaiting user approval for ${invocation.toolName}...',
      arguments: invocation.arguments,
    );
    events.add(AgentToolActivityEvent(toolName: invocation.toolName, status: startStatus, record: pendingRecord));

    final sw = Stopwatch()..start();
    try {
      final result = await executor.execute(invocation, onApprovalRequired: onToolApprovalRequired);
      sw.stop();

      final seeds = ControlledToolExecutor.extractEvidenceSeeds(result);
      final registered = evidenceRegistry.registerAll(seeds);
      final sources = ControlledToolExecutor.extractReferencedSources(result);
      final referencedDocIds = ControlledToolExecutor.extractReferencedDocumentIds(result);

      final resultMeta = <String, Object?>{
        if (result.payload.containsKey('memory_action')) 'memory_action': result.payload['memory_action'],
        if (result.payload.containsKey('memory_id')) 'memory_id': result.payload['memory_id'],
        if (result.payload.containsKey('previous_memory')) 'previous_memory': result.payload['previous_memory'],
        if (referencedDocIds.isNotEmpty) 'referenced_document_ids': referencedDocIds,
      };

      final doneRecord = AgentToolActivityRecord(
        callId: invocation.callId,
        toolName: invocation.toolName,
        permissionLevel: perm,
        status: result.succeeded ? 'completed' : 'failed',
        summary: result.summary,
        succeeded: result.succeeded,
        durationMs: sw.elapsedMilliseconds,
        arguments: invocation.arguments,
        referencedSources: sources,
        resultMeta: resultMeta,
      );
      activities.add(doneRecord);
      events.add(AgentToolActivityEvent(toolName: invocation.toolName, status: doneRecord.status, result: result, record: doneRecord));
      return (result: result, registeredEvidence: registered, events: events);
    } on ToolPermissionDeniedException catch (e) {
      sw.stop();
      final deniedResult = AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: e.message,
        errorMessage: e.message,
      );
      final deniedRecord = AgentToolActivityRecord(
        callId: invocation.callId,
        toolName: invocation.toolName,
        permissionLevel: perm,
        status: 'denied',
        summary: e.message,
        succeeded: false,
        durationMs: sw.elapsedMilliseconds,
        arguments: invocation.arguments,
      );
      activities.add(deniedRecord);
      events.add(AgentToolActivityEvent(toolName: invocation.toolName, status: 'denied', result: deniedResult, record: deniedRecord));
      return (result: deniedResult, registeredEvidence: const <RetrievedEvidence>[], events: events);
    } on UserFacingException catch (e) {
      sw.stop();
      final failedResult = AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: e.message,
        errorMessage: e.message,
      );
      final failedRecord = AgentToolActivityRecord(
        callId: invocation.callId,
        toolName: invocation.toolName,
        permissionLevel: perm,
        status: 'failed',
        summary: e.message,
        succeeded: false,
        durationMs: sw.elapsedMilliseconds,
        arguments: invocation.arguments,
      );
      activities.add(failedRecord);
      events.add(AgentToolActivityEvent(toolName: invocation.toolName, status: 'failed', result: failedResult, record: failedRecord));
      return (result: failedResult, registeredEvidence: const <RetrievedEvidence>[], events: events);
    }
  }

  static String _formatToolObservationForModel({
    required AgentToolResult result,
    required List<RetrievedEvidence> registeredEvidence,
    required bool isExternalProvider,
    required int contextWindowTokens,
  }) {
    final int maxChars;
    final int snippetCap;
    if (contextWindowTokens <= 4096) {
      maxChars = isExternalProvider ? 1200 : 1400;
      snippetCap = 450;
    } else if (contextWindowTokens <= 8192) {
      maxChars = isExternalProvider ? 1600 : 2400;
      snippetCap = 650;
    } else {
      maxChars = isExternalProvider ? 2000 : 3500;
      snippetCap = isExternalProvider ? 500 : 800;
    }

    final buf = StringBuffer();
    buf.writeln('Status: ${result.succeeded ? 'ok' : 'error'} — ${result.summary}');
    if (result.errorMessage != null && result.errorMessage!.isNotEmpty) {
      buf.writeln('Error: ${result.errorMessage}');
    }

    if (registeredEvidence.isNotEmpty) {
      buf.writeln('Retrieved excerpts (cite with [N]):');
      for (final ev in registeredEvidence) {
        final text = ev.extractedText.length <= snippetCap
            ? ev.extractedText
            : '${ev.extractedText.substring(0, snippetCap).trimRight()} [...]';
        final line = '[${ev.citationIndex}] ${ev.fileName} (${ev.locationLabel}): $text';
        if (buf.length + line.length > maxChars) break;
        buf.writeln(line);
      }
    } else {
      final cleanPayload = ControlledToolExecutor.toWireJsonPayload(result);
      if (cleanPayload.isNotEmpty) {
        final encoded = jsonEncode(cleanPayload);
        buf.writeln(encoded.length <= maxChars ? encoded : '${encoded.substring(0, maxChars - 6)} [...]');
      }
    }
    return buf.toString().trim();
  }

  Future<({List<IndexedDocument> docs, Map<String, String> folderNamesById})> _loadEnabledLibrarySnapshot() async {
    final folders = await folderRepository.getFolders();
    final docs = <IndexedDocument>[];
    final folderNamesById = <String, String>{};
    for (final f in folders) {
      folderNamesById[f.id] = f.displayName;
      if (!f.enabled) continue;
      docs.addAll(await documentRepository.getDocumentsByFolder(f.id));
    }
    return (docs: docs, folderNamesById: folderNamesById);
  }

  static List<AgentMessage> _uncompactedHistory(List<AgentMessage> priorHistory, String? memorySummary, int? upToSeq) {
    if (memorySummary == null || memorySummary.trim().isEmpty || upToSeq == null || upToSeq <= 0) {
      return priorHistory;
    }
    return [
      for (final m in priorHistory)
        if (m.sequenceNumber == 0 || m.sequenceNumber > upToSeq) m,
    ];
  }

  static bool _isContextOverflowError(String message) {
    final lower = message.toLowerCase();
    return lower.contains('input token ids are too long') ||
        lower.contains('exceeding the maximum number of tokens') ||
        lower.contains('context_length_exceeded') ||
        lower.contains('context window') ||
        lower.contains('prompt is too long') ||
        lower.contains('too many tokens') ||
        lower.contains('maximum context length');
  }

  /// Compacts older tool observations and trims older history inside [loopMessages]
  /// whenever multi-step tool execution approaches >= 85% of the model's input window.
  static bool _compactLoopMessagesIfNeeded(
    List<ChatMessagePayload> loopMessages, {
    required int contextWindowTokens,
    required int reservedOutputTokens,
    required bool reserveNativeTools,
    required int toolCount,
  }) {
    final toolOverhead = reserveNativeTools ? math.min((contextWindowTokens * 0.25).floor(), toolCount * 42) : 0;
    final availableInput = math.max(384, contextWindowTokens - reservedOutputTokens - toolOverhead);
    final triggerAt = (availableInput * 0.85).floor();
    if (ContextBudgetManager.estimateWireMessagesTokens(loopMessages) <= triggerAt) {
      return false;
    }

    var mutated = false;
    // 1. Compact older tool observations (keeping the most recent 2 messages intact).
    final safeEnd = math.max(1, loopMessages.length - 2);
    for (var i = 1; i < safeEnd; i++) {
      final msg = loopMessages[i];
      final isToolMsg = msg.role == ChatMessageRole.tool || msg.content.startsWith('TOOL RESULT (');
      if (isToolMsg && msg.content.length > 360) {
        final compact = '${msg.content.substring(0, 340).trimRight()} [... compacted ...]';
        loopMessages[i] = ChatMessagePayload(
          role: msg.role,
          content: compact,
          toolCallId: msg.toolCallId,
          toolName: msg.toolName,
          toolCalls: msg.toolCalls,
        );
        mutated = true;
      }
    }

    if (ContextBudgetManager.estimateWireMessagesTokens(loopMessages) <= triggerAt) {
      return mutated;
    }

    // 2. Drop oldest non-system history turns before the latest tool exchange if still over budget.
    final firstNonSystem = loopMessages.isNotEmpty && loopMessages.first.role == ChatMessageRole.system ? 1 : 0;
    while (loopMessages.length - firstNonSystem > 3 && ContextBudgetManager.estimateWireMessagesTokens(loopMessages) > triggerAt) {
      loopMessages.removeAt(firstNonSystem);
      mutated = true;
    }

    return mutated;
  }

  /// Aggressively shrinks [loopMessages] after a provider context-overflow error
  /// so an automatic retry succeeds cleanly.
  static void _shrinkLoopMessagesForOverflow(List<ChatMessagePayload> loopMessages, {required int targetTokens}) {
    final firstNonSystem = loopMessages.isNotEmpty && loopMessages.first.role == ChatMessageRole.system ? 1 : 0;
    // Drop oldest non-system turns while keeping the latest 2 messages intact.
    while (loopMessages.length - firstNonSystem > 2 && ContextBudgetManager.estimateWireMessagesTokens(loopMessages) > targetTokens) {
      loopMessages.removeAt(firstNonSystem);
    }

    final currentTokens = ContextBudgetManager.estimateWireMessagesTokens(loopMessages);
    if (currentTokens <= targetTokens) return;

    final ratio = (targetTokens / math.max(1, currentTokens)).clamp(0.35, 0.85);
    for (var i = 0; i < loopMessages.length; i++) {
      final msg = loopMessages[i];
      if (msg.content.length <= 280) continue;
      final cap = math.max(240, (msg.content.length * ratio).floor());
      if (cap < msg.content.length) {
        String shrunk;
        final reqIdx = msg.role == ChatMessageRole.user ? msg.content.lastIndexOf(ContextBudgetManager.userRequestMarker) : -1;
        if (reqIdx > 0) {
          final tail = msg.content.substring(reqIdx);
          final prefixCap = cap - tail.length - 36;
          if (prefixCap >= 120) {
            shrunk = '${msg.content.substring(0, prefixCap).trimRight()} [... compacted to fit context ...]$tail';
          } else {
            shrunk = tail.trimLeft();
          }
        } else {
          shrunk = '${msg.content.substring(0, cap).trimRight()} [... compacted to fit context ...]';
        }
        loopMessages[i] = ChatMessagePayload(
          role: msg.role,
          content: shrunk,
          toolCallId: msg.toolCallId,
          toolName: msg.toolName,
          toolCalls: msg.toolCalls,
        );
      }
    }
  }

  static String _buildMissingExplicitFileMessage(ExplicitFileResolution resolution) {
    final buf = StringBuffer();
    if (resolution.unindexedMatchingDocuments.isNotEmpty) {
      for (final doc in resolution.unindexedMatchingDocuments) {
        final statusLabel = doc.extractionStatus.name;
        final err = (doc.errorMessage != null && doc.errorMessage!.trim().isNotEmpty) ? ' (${doc.errorMessage!.trim()})' : '';
        buf.writeln(
          'The file **"${doc.fileName}"** is in your library, but its indexing status is **$statusLabel**$err, so it cannot be processed yet.',
        );
      }
      buf.writeln();
      buf.writeln('Index or retry this file in **Library** first, then ask your question again.');
    }
    if (resolution.missingFilenames.isNotEmpty) {
      if (buf.isNotEmpty) buf.writeln();
      final names = resolution.missingFilenames.map((n) => '**"$n"**').join(', ');
      buf.writeln('I could not find $names in your indexed library, so I did not process any other files.');
      if (resolution.suggestions.isNotEmpty) {
        buf.writeln();
        buf.writeln('Did you mean one of these indexed files?');
        for (final s in resolution.suggestions) {
          buf.writeln('- `$s`');
        }
      } else {
        buf.writeln();
        buf.writeln('Verify the filename and make sure its parent folder is added and indexed in **Library**.');
      }
    }
    return buf.toString().trim();
  }

  static String _buildInsufficientEvidenceMessage({
    required bool hasIndexedDocs,
    required ConversationRetrievalSettings scope,
    required String query,
  }) {
    if (!hasIndexedDocs) {
      return 'Your library does not have any indexed documents yet, so I cannot answer "$query" in **Document-only** mode.\n\n'
          'Add and index a folder first, or switch this conversation to **Hybrid** or **General assistant** mode.';
    }
    if (scope.hasCustomScope) {
      return 'I searched your scoped indexed documents and did not find sufficient evidence to answer that in **Document-only** mode.\n\n'
          'Try broadening the conversation retrieval scope (folders or file types), refining your query, or switching to **Hybrid** mode.';
    }
    return 'Your indexed documents do not contain sufficient evidence to answer that question in **Document-only** mode.\n\n'
        'Try rephrasing your search terms, verifying that the relevant folder is indexed, or switching to **Hybrid** mode.';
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
