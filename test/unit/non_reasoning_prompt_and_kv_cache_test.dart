import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_conversation_repository.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_memory_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:folio_agent/services/models/inspectors/gguf_inspector.dart';
import 'package:folio_agent/services/platform/runtimes/llama/llamadart_local_runtime.dart';
import 'package:folio_agent/services/search/search.dart';

import '../helpers/gguf_fixture_builder.dart';

class _MemorySecureStorage implements ISecureStorage {
  final Map<String, String> _values = {};

  @override
  String get backendName => 'Test Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Test Keyring');

  @override
  Future<bool> containsSecret({required String key}) async => _values.containsKey(key);

  @override
  Future<void> deleteAllSecrets() async => _values.clear();

  @override
  Future<void> deleteSecret({required String key}) async => _values.remove(key);

  @override
  Future<String?> readSecret({required String key}) async => _values[key];

  @override
  Future<void> writeSecret({required String key, required String value}) async => _values[key] = value;
}

class _CapturingChatProvider implements IStreamingResponseProvider {
  final List<ChatCompletionRequest> capturedRequests = [];
  final Stream<ChatStreamEvent> Function(ChatCompletionRequest request, int callIndex) handler;
  int _callCount = 0;

  _CapturingChatProvider(this.handler);

  @override
  String get providerId => 'prov-capturing';

  @override
  AiProviderType get providerType => AiProviderType.ollama;

  @override
  String get displayName => 'Capturing Local';

  @override
  bool get isExternal => false;

  @override
  Future<ProviderConnectionTestResult> testConnection({ChatCancellationToken? cancelToken}) async =>
      const ProviderConnectionTestResult(isConnected: true, message: 'ok');

  @override
  Future<List<DiscoveredModel>> listModels({ChatCancellationToken? cancelToken}) async => const [];

  @override
  Future<ChatCompletionResponse> complete(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async {
    final buf = StringBuffer();
    final calls = <AgentToolInvocation>[];
    await for (final e in streamCompletion(request, cancelToken: cancelToken)) {
      buf.write(e.textDelta);
      calls.addAll(e.toolCalls);
    }
    return ChatCompletionResponse(content: buf.toString(), modelId: request.modelId, finishReason: 'stop', toolCalls: calls);
  }

  @override
  Stream<ChatStreamEvent> streamCompletion(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) {
    capturedRequests.add(request);
    return handler(request, _callCount++);
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  group('ModelReasoningDetector & GgufInspector thinking-template detection', () {
    test('auto-detects known non-reasoning and reasoning models accurately and marks unknown models', () {
      // Non-reasoning instruct models
      for (final id in const [
        'qwen2.5:7b',
        'Qwen 2.5 7B Instruct (Q4_K_M)',
        'llama3.2:3b',
        'gemma-3-4b-it',
        'mistral-7b-instruct',
        'gpt-4o-mini',
      ]) {
        final res = ModelReasoningDetector.resolve(profile: ModelReasoningProfile.auto, modelId: id);
        expect(res.isReasoning, isFalse, reason: '$id should be detected as non-reasoning');
        expect(res.isUnknown, isFalse);
      }

      // Reasoning models (including distillations on Qwen/Llama bases!)
      for (final id in const [
        'deepseek-r1:7b',
        'DeepSeek-R1-Distill-Qwen-7B',
        'qwq:32b',
        'o3-mini',
        'phi-4-reasoning',
        'qwen3-8b-thinking',
      ]) {
        final res = ModelReasoningDetector.resolve(profile: ModelReasoningProfile.auto, modelId: id);
        expect(res.isReasoning, isTrue, reason: '$id should be detected as reasoning');
        expect(res.isUnknown, isFalse);
      }

      // Unknown custom model IDs surface isUnknown: true so the user can declare it
      final unknown = ModelReasoningDetector.resolve(profile: ModelReasoningProfile.auto, modelId: 'local-model');
      expect(unknown.isUnknown, isTrue);

      // Explicit user overrides always win over auto-detection
      final forcedNonReason = ModelReasoningDetector.resolve(profile: ModelReasoningProfile.nonReasoning, modelId: 'deepseek-r1:7b');
      expect(forcedNonReason.isReasoning, isFalse);
      expect(forcedNonReason.isUserOverride, isTrue);

      final forcedReason = ModelReasoningDetector.resolve(profile: ModelReasoningProfile.reasoning, modelId: 'qwen2.5:7b');
      expect(forcedReason.isReasoning, isTrue);
      expect(forcedReason.isUserOverride, isTrue);
    });

    test('GgufInspector detects thinking markers in tokenizer.chat_template and round-trips metadata JSON', () async {
      const inspector = GgufInspector();

      final nonReasonBytes = Phase7GgufFixtureBuilder.buildGguf(
        name: 'Custom 7B Instruct',
        chatTemplate: '{% for message in messages %}<|im_start|>{{ message.role }}\n{{ message.content }}<|im_end|>{% endfor %}',
      );
      final nonReasonMeta = await inspector.inspectBytes(nonReasonBytes, fileName: 'custom-7b.gguf');
      expect(nonReasonMeta.hasChatTemplate, isTrue);
      expect(nonReasonMeta.templateSupportsThinking, isFalse);

      final roundTrippedNonReason = GgufModelMetadata.fromJsonString(nonReasonMeta.toJsonString())!;
      expect(roundTrippedNonReason.templateSupportsThinking, isFalse);
      final autoNonReason = ModelReasoningDetector.resolve(
        profile: ModelReasoningProfile.auto,
        modelId: 'custom-7b',
        ggufMetadata: roundTrippedNonReason,
      );
      expect(autoNonReason.isReasoning, isFalse);
      expect(autoNonReason.isUnknown, isFalse);

      final thinkingBytes = Phase7GgufFixtureBuilder.buildGguf(
        name: 'Custom Thinker 7B',
        chatTemplate: '{% if enable_thinking %}<think>{% endif %}{{ message.content }}',
      );
      final thinkingMeta = await inspector.inspectBytes(thinkingBytes, fileName: 'custom-thinker.gguf');
      expect(thinkingMeta.hasChatTemplate, isTrue);
      expect(thinkingMeta.templateSupportsThinking, isTrue);

      final autoThinking = ModelReasoningDetector.resolve(
        profile: ModelReasoningProfile.auto,
        modelId: 'custom-7b',
        ggufMetadata: thinkingMeta,
      );
      expect(autoThinking.isReasoning, isTrue);
      expect(autoThinking.isUnknown, isFalse);
    });

    test('LocalModelConfig and ProviderSettings persist reasoningProfile cleanly in JSON', () {
      const localCfg = LocalModelConfig(contextSize: 8192, reasoningProfile: ModelReasoningProfile.nonReasoning);
      final parsedLocal = LocalModelConfig.fromJsonString(localCfg.toJsonString());
      expect(parsedLocal.reasoningProfile, ModelReasoningProfile.nonReasoning);
      expect(parsedLocal, equals(localCfg));

      const providerSettings = ProviderSettings(contextLength: 8192, reasoningProfile: ModelReasoningProfile.nonReasoning);
      final parsedProvider = ProviderSettings.fromJsonString(providerSettings.toJsonString());
      expect(parsedProvider.reasoningProfile, ModelReasoningProfile.nonReasoning);

      // Missing key in legacy JSON defaults safely to auto
      final legacyProvider = ProviderSettings.fromJsonString('{"contextLength": 4096}');
      expect(legacyProvider.reasoningProfile, ModelReasoningProfile.auto);
    });
  });

  group('ContextBudgetManager non-reasoning system prompt & KV-cache prefix invariance', () {
    final now = DateTime.utc(2026, 12, 27);
    final localProvider = ProviderConfiguration(
      id: 'local-llama',
      providerType: AiProviderType.inAppLlama,
      name: 'On-device',
      endpoint: InAppLlamaChatProvider.builtInEndpoint,
      modelIdentifier: 'gguf-qwen2.5-7b-instruct-q4-k-m',
      enabled: true,
      createdAt: now,
      updatedAt: now,
    );
    const sampleTools = [
      AgentToolDefinition(
        name: 'search_documents',
        description: 'Search indexed documents',
        permissionLevel: ToolPermissionLevel.readOnly,
        inputSchema: {
          'type': 'object',
          'properties': {
            'query': {'type': 'string'},
          },
        },
        outputSchema: {},
      ),
      AgentToolDefinition(
        name: 'export_summary',
        description: 'Export a markdown summary',
        permissionLevel: ToolPermissionLevel.writeExport,
        inputSchema: {
          'type': 'object',
          'properties': {
            'title': {'type': 'string'},
          },
        },
        outputSchema: {},
      ),
    ];

    test(
      'non-reasoning Document-only system prompt matches compact non-reasoning system prompt structure and stays static across turns',
      () {
        const manager = ContextBudgetManager();

        final turn1 = manager.assemble(
          mode: AgentMode.documentOnly,
          provider: localProvider,
          contextWindowTokens: 8192,
          maxOutputTokens: 1024,
          userPrompt: 'What is the TLS port?',
          historyMessages: const [],
          availableEvidence: const [
            RetrievedEvidence(
              citationIndex: 1,
              chunkId: 'c1',
              documentId: 'doc-1',
              fileName: 'spec.pdf',
              folderId: 'f1',
              folderName: 'Specs',
              mimeType: 'application/pdf',
              extractedText: 'The server listens on port 8443 using mutual TLS.',
              excerpt: 'The server listens on port 8443 using mutual TLS.',
              anchor: SourceAnchor(pageNumber: 2),
            ),
          ],
          availableTools: sampleTools,
          includePromptToolFallback: true,
          isReasoningModel: false,
        );

        final turn1System = turn1.wireMessages.first.content;
        expect(turn1System, contains('## OPERATING MODE: Document-only (STRICT GROUNDING)'));
        expect(turn1System, contains('Follow these rules in order:'));
        expect(turn1System, contains('1. RETRIEVE FIRST:'));
        expect(turn1System, contains('2. EXCERPTS ONLY:'));
        expect(turn1System, contains('3. INLINE CITATIONS:'));
        expect(turn1System, contains('4. MISSING INFO:'));
        expect(turn1System, contains('## TOOL SELECTION STRATEGY'));
        expect(turn1System, contains('## ALLOW-LISTED TOOLS (never invent unregistered tools)'));
        expect(turn1System, contains('- search_documents(query): Search indexed documents'));
        expect(turn1System, contains('- export_summary(title): Export a markdown summary [requires user approval]'));
        // Dynamic per-turn items MUST NOT live inside the system prompt!
        expect(turn1System, isNot(contains('spec.pdf')));
        expect(turn1System, isNot(contains('RETRIEVED DOCUMENT EXCERPTS')));
        expect(turn1System, isNot(contains('ACTIVE CONVERSATION CONTEXT')));

        // Turn 2 adds history, discussed documents, explicit-file lock, and completely different excerpts:
        final turn2 = manager.assemble(
          mode: AgentMode.documentOnly,
          provider: localProvider,
          contextWindowTokens: 8192,
          maxOutputTokens: 1024,
          userPrompt: 'Summarize the pdf',
          historyMessages: [
            AgentMessage(id: 'u1', conversationId: 'c1', role: ChatMessageRole.user, content: 'What is the TLS port?', createdAt: now),
            AgentMessage(
              id: 'a1',
              conversationId: 'c1',
              role: ChatMessageRole.assistant,
              content: 'The server listens on port 8443 [1].',
              createdAt: now.add(const Duration(seconds: 2)),
            ),
          ],
          availableEvidence: const [
            RetrievedEvidence(
              citationIndex: 1,
              chunkId: 'c2',
              documentId: 'doc-1',
              fileName: 'spec.pdf',
              folderId: 'f1',
              folderName: 'Specs',
              mimeType: 'application/pdf',
              extractedText: 'Section 3 covers automatic certificate rotation every 30 days.',
              excerpt: 'Section 3 covers automatic certificate rotation every 30 days.',
              anchor: SourceAnchor(pageNumber: 5),
            ),
          ],
          availableTools: sampleTools,
          includePromptToolFallback: true,
          isReasoningModel: false,
          lockedFileNames: const ['spec.pdf'],
          conversationDocuments: const [
            ConversationReferencedDocument(
              documentId: 'doc-1',
              fileName: 'spec.pdf',
              fileExtension: 'pdf',
              folderName: 'Specs',
              lastTurnIndex: 1,
              origin: 'citation',
            ),
          ],
        );

        // System message MUST remain byte-for-byte identical so LLM KV cache is reused!
        expect(turn2.wireMessages.first.content, equals(turn1System));

        // Turn 2's dynamic context & excerpts are delivered on the current turn's user message.
        final turn2User = turn2.wireMessages.last.content;
        expect(turn2User, contains('## ACTIVE CONVERSATION CONTEXT'));
        expect(turn2User, contains('DOCUMENTS DISCUSSED IN THIS CONVERSATION (most recent first):'));
        expect(turn2User, contains('"spec.pdf" (type: pdf, folder: Specs, document_id: "doc-1")'));
        expect(turn2User, contains('SINGLE-FILE / EXPLICIT-FILE LOCK ACTIVE: The user explicitly requested "spec.pdf".'));
        expect(turn2User, contains('## RETRIEVED DOCUMENT EXCERPTS (cite inline with [1], [2], etc.)'));
        expect(turn2User, contains('certificate rotation every 30 days'));
        expect(turn2User, endsWith('## USER REQUEST\nSummarize the pdf'));
      },
    );

    test('LlamadartLocalRuntime overflow truncation preserves trailing ## USER REQUEST section', () {
      final hugeDynamicContext =
          '## RETRIEVED DOCUMENT EXCERPTS (cite inline with [1], [2], etc.)\n\n'
          '${'Long retrieved technical paragraph about certificates and ports. ' * 200}'
          '${ContextBudgetManager.userRequestMarker}What is the exact port number?';

      final trimmed = LlamadartLocalRuntime.trimMessagesToPromptTokenBudget(
        messages: [
          const ChatMessagePayload(role: ChatMessageRole.system, content: 'You are FolioAgent.'),
          ChatMessagePayload(role: ChatMessageRole.user, content: hugeDynamicContext),
        ],
        maxPromptBudget: 256,
      );

      expect(trimmed.last.content, contains('## USER REQUEST\nWhat is the exact port number?'));
      expect(trimmed.last.content.length, lessThan(hugeDynamicContext.length));
    });
  });

  group('RagAgentOrchestrator multi-turn KV-cache invariance & reasoning profile selection', () {
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository docRepo;
    late DriftConversationRepository convRepo;
    late DriftMemoryRepository memoryRepo;
    late ControlledToolExecutor executor;

    setUp(() async {
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      docRepo = DriftDocumentRepository(db);
      convRepo = DriftConversationRepository(db);
      memoryRepo = DriftMemoryRepository(db);

      final now = DateTime.utc(2026, 12, 27);
      final folder = await folderRepo.addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath('/docs'));
      await docRepo.upsertDocuments([
        IndexedDocument(
          id: 'doc-1',
          folderId: folder.id,
          locator: DocumentLocator.nativePath('/docs/network.md'),
          relativePath: 'network.md',
          fileName: 'network.md',
          mimeType: 'text/markdown',
          fileSize: 2048,
          lastModified: now,
          extractionStatus: ExtractionStatus.indexed,
          lastIndexedAt: now,
        ),
      ]);
      await docRepo.replaceDocumentChunks('doc-1', const [
        DocumentChunk(
          id: 'ch-1',
          documentId: 'doc-1',
          chunkIndex: 0,
          heading: 'Ports',
          extractedText: 'Primary gRPC port is 9090 and metrics port is 9100.',
          startOffset: 0,
          endOffset: 51,
        ),
      ]);

      final hybrid = HybridSearchEngine(
        keywordEngine: FtsKeywordSearchEngine(chunksDao: db.chunksDao),
        chunksDao: db.chunksDao,
        vectorIndex: InMemoryVectorIndex(embeddingRepository: DriftEmbeddingRepository(db)),
        embeddingProviderResolver: () => null,
      );
      executor = ControlledToolExecutor(
        hybridSearchEngine: hybrid,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        conversationRepository: convRepo,
        memoryRepository: memoryRepo,
      );
    });

    tearDown(() async => db.close());

    test(
      'uses non-reasoning prompt when user sets Non-reasoning on an unknown model and keeps system prompt identical across turns',
      () async {
        final now = DateTime.utc(2026, 12, 27);
        final provider = ProviderConfiguration(
          id: 'prov-custom',
          providerType: AiProviderType.ollama,
          name: 'Custom Server',
          endpoint: 'http://127.0.0.1:11434',
          modelIdentifier: 'local-model',
          enabled: true,
          settings: const ProviderSettings(contextLength: 8192, maxOutputTokens: 512, reasoningProfile: ModelReasoningProfile.nonReasoning),
          createdAt: now,
          updatedAt: now,
        );
        await DriftProviderRepository(db).upsertProvider(provider);

        final fake = _CapturingChatProvider((req, idx) async* {
          if (idx == 0) {
            yield const ChatStreamEvent(
              isDone: true,
              finishReason: 'tool_calls',
              toolCalls: [
                AgentToolInvocation(callId: 't1', toolName: 'search_documents', arguments: {'query': 'gRPC port'}),
              ],
            );
          } else if (idx == 1) {
            yield const ChatStreamEvent(textDelta: 'The primary gRPC port is 9090 [1].');
            yield const ChatStreamEvent(isDone: true, finishReason: 'stop');
          } else {
            yield const ChatStreamEvent(textDelta: 'The metrics port is 9100 [1].');
            yield const ChatStreamEvent(isDone: true, finishReason: 'stop');
          }
        });

        final registry = AiProviderRegistry(secureStorage: _MemorySecureStorage())
          ..registerAdapter(AiProviderType.ollama, ({required config, required secureStorage, required privacyGuard, dioFactory}) => fake);
        final orchestrator = RagAgentOrchestrator(
          providerRegistry: registry,
          conversationRepository: convRepo,
          toolExecutor: executor,
          documentRepository: docRepo,
          folderRepository: folderRepo,
          memoryRepository: memoryRepo,
        );

        final conv = await convRepo.createConversation(title: 'Cache Test', agentMode: AgentMode.documentOnly);

        await orchestrator
            .runTurn(
              AgentTurnRequest(
                conversationId: conv.id,
                userPrompt: 'What is the gRPC port?',
                provider: provider,
                agentMode: AgentMode.documentOnly,
              ),
            )
            .toList();

        await orchestrator
            .runTurn(
              AgentTurnRequest(
                conversationId: conv.id,
                userPrompt: 'Summarize network.md and tell me the metrics port',
                provider: provider,
                agentMode: AgentMode.documentOnly,
              ),
            )
            .toList();

        expect(fake.capturedRequests.length, 3);
        final sysTurn1Iter0 = fake.capturedRequests[0].messages.first.content;
        final sysTurn1Iter1 = fake.capturedRequests[1].messages.first.content;
        final sysTurn2Iter0 = fake.capturedRequests[2].messages.first.content;

        // Non-reasoning prompt selected via user override even though modelId is unknown ("local-model").
        expect(sysTurn1Iter0, contains('## OPERATING MODE: Document-only (STRICT GROUNDING)'));
        expect(sysTurn1Iter0, contains('1. RETRIEVE FIRST:'));

        // System prompt AND native tool list stay 100% invariant across tool iterations AND turns!
        expect(sysTurn1Iter1, equals(sysTurn1Iter0));
        expect(sysTurn2Iter0, equals(sysTurn1Iter0));
        expect(fake.capturedRequests[2].tools.length, equals(fake.capturedRequests[0].tools.length));
      },
    );
  });
}
