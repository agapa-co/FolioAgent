import 'dart:async';
import 'dart:typed_data';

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
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:folio_agent/services/models/inspectors/litert_lm_inspector.dart';
import 'package:folio_agent/services/platform/runtimes/llama/llamadart_local_runtime.dart';
import 'package:folio_agent/services/search/search.dart';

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

typedef _TurnHandler = Stream<ChatStreamEvent> Function(ChatCompletionRequest request, int callIndex);

class _DynamicChatProvider implements IStreamingResponseProvider {
  final List<ChatCompletionRequest> capturedRequests = [];
  final _TurnHandler handler;
  int _callCount = 0;

  _DynamicChatProvider(this.handler);

  @override
  String get providerId => 'prov-dynamic';

  @override
  AiProviderType get providerType => AiProviderType.ollama;

  @override
  String get displayName => 'Dynamic Local';

  @override
  bool get isExternal => false;

  @override
  Future<ProviderConnectionTestResult> testConnection({ChatCancellationToken? cancelToken}) async =>
      const ProviderConnectionTestResult(isConnected: true, message: 'ok');

  @override
  Future<List<DiscoveredModel>> listModels({ChatCancellationToken? cancelToken}) async => const [
    DiscoveredModel(id: 'local-model', displayName: 'Local Model'),
  ];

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
    final idx = _callCount++;
    return handler(request, idx);
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  group('ConversationDocumentTracker & RagQueryAnalyzer anaphoric resolution', () {
    final now = DateTime.utc(2026, 12, 20);
    final pdfDoc = IndexedDocument(
      id: 'doc-pdf-1',
      folderId: 'f1',
      locator: DocumentLocator.nativePath('/docs/Q4_Revenue.pdf'),
      relativePath: 'Q4_Revenue.pdf',
      fileName: 'Q4_Revenue.pdf',
      mimeType: 'application/pdf',
      fileSize: 8192,
      lastModified: now,
      extractionStatus: ExtractionStatus.indexed,
      lastIndexedAt: now,
    );
    final mdDoc = IndexedDocument(
      id: 'doc-md-2',
      folderId: 'f1',
      locator: DocumentLocator.nativePath('/docs/notes.md'),
      relativePath: 'notes.md',
      fileName: 'notes.md',
      mimeType: 'text/markdown',
      fileSize: 1024,
      lastModified: now,
      extractionStatus: ExtractionStatus.indexed,
      lastIndexedAt: now,
    );

    test('detects anaphoric PDF summary prompts without generating "make pdf" search noise', () {
      const analyzer = RagQueryAnalyzer();
      final res = analyzer.analyze('make a summary of the pdf', mode: AgentMode.hybrid);
      expect(res.isAnaphoricDocumentReference, isTrue);
      expect(res.referencedFileType, 'pdf');
      expect(res.wantsSummary, isTrue);
    });

    test('resolves referenced PDF from earlier turns even after another file type was discussed', () {
      const tracker = ConversationDocumentTracker();
      final history = [
        AgentMessage(
          id: 'm1',
          conversationId: 'c1',
          role: ChatMessageRole.assistant,
          content: 'I found your revenue report.',
          createdAt: now,
          toolActivities: const [
            AgentToolActivityRecord(
              callId: 't1',
              toolName: 'list_documents',
              status: 'completed',
              summary: 'Listed 1 document.',
              referencedSources: ['Q4_Revenue.pdf'],
              resultMeta: {
                'referenced_document_ids': ['doc-pdf-1'],
              },
            ),
          ],
        ),
        AgentMessage(
          id: 'm2',
          conversationId: 'c1',
          role: ChatMessageRole.assistant,
          content: 'Also checked notes.md for context.',
          createdAt: now.add(const Duration(seconds: 5)),
          citations: const [
            AgentCitation(id: 'cit-1', messageId: 'm2', documentId: 'doc-md-2', chunkId: 'ch-md', citationOrder: 1, fileName: 'notes.md'),
          ],
        ),
      ];

      final all = tracker.extract(history: history, libraryDocuments: [pdfDoc, mdDoc], folderNamesById: const {'f1': 'Work'});
      expect(all.map((d) => d.documentId), ['doc-md-2', 'doc-pdf-1']);

      final pdfOnly = ConversationDocumentTracker.resolveAnaphoricCandidates(all, fileTypeHint: 'pdf');
      expect(pdfOnly.map((d) => d.documentId), ['doc-pdf-1']);
      expect(pdfOnly.first.fileName, 'Q4_Revenue.pdf');
    });
  });

  group('RagAgentOrchestrator AI-first tool control, proactive compaction & overflow recovery', () {
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository docRepo;
    late DriftConversationRepository convRepo;
    late DriftMemoryRepository memoryRepo;
    late ControlledToolExecutor executor;
    late ProviderConfiguration localProvider;

    setUp(() async {
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      docRepo = DriftDocumentRepository(db);
      convRepo = DriftConversationRepository(db);
      memoryRepo = DriftMemoryRepository(db);

      final now = DateTime.utc(2026, 12, 20);
      final folder = await folderRepo.addFolder(displayName: 'Work', locator: DocumentLocator.nativePath('/work'));

      final targetPdf = IndexedDocument(
        id: 'doc-target-pdf',
        folderId: folder.id,
        locator: DocumentLocator.nativePath('/work/Annual_Solar_Plan.pdf'),
        relativePath: 'Annual_Solar_Plan.pdf',
        fileName: 'Annual_Solar_Plan.pdf',
        mimeType: 'application/pdf',
        fileSize: 64000,
        lastModified: now,
        extractionStatus: ExtractionStatus.indexed,
        lastIndexedAt: now,
      );
      final unrelatedPdf = IndexedDocument(
        id: 'doc-unrelated-pdf',
        folderId: folder.id,
        locator: DocumentLocator.nativePath('/work/Unrelated_Manual.pdf'),
        relativePath: 'Unrelated_Manual.pdf',
        fileName: 'Unrelated_Manual.pdf',
        mimeType: 'application/pdf',
        fileSize: 32000,
        lastModified: now,
        extractionStatus: ExtractionStatus.indexed,
        lastIndexedAt: now,
      );
      await docRepo.upsertDocuments([targetPdf, unrelatedPdf]);

      await docRepo.replaceDocumentChunks(targetPdf.id, [
        const DocumentChunk(
          id: 'ch-solar-1',
          documentId: 'doc-target-pdf',
          chunkIndex: 0,
          pageNumber: 1,
          heading: 'Executive Summary',
          extractedText: 'Solar microgrid expansion adds 45 MW capacity across three northern stations.',
          startOffset: 0,
          endOffset: 76,
        ),
        const DocumentChunk(
          id: 'ch-solar-2',
          documentId: 'doc-target-pdf',
          chunkIndex: 1,
          pageNumber: 2,
          heading: 'Budget',
          extractedText: 'Total projected solar capital budget is 12 million USD with 4-year payback.',
          startOffset: 77,
          endOffset: 152,
        ),
      ]);
      await docRepo.replaceDocumentChunks(unrelatedPdf.id, [
        const DocumentChunk(
          id: 'ch-unrel-1',
          documentId: 'doc-unrelated-pdf',
          chunkIndex: 0,
          pageNumber: 1,
          heading: 'PDF Printing Guide',
          extractedText: 'How to make a pdf summary cover sheet for printer tray alignment.',
          startOffset: 0,
          endOffset: 65,
        ),
      ]);

      final keywordEngine = FtsKeywordSearchEngine(chunksDao: db.chunksDao);
      final hybridEngine = HybridSearchEngine(
        keywordEngine: keywordEngine,
        chunksDao: db.chunksDao,
        vectorIndex: InMemoryVectorIndex(embeddingRepository: DriftEmbeddingRepository(db)),
        embeddingProviderResolver: () => null,
      );
      executor = ControlledToolExecutor(
        hybridSearchEngine: hybridEngine,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        conversationRepository: convRepo,
        memoryRepository: memoryRepo,
      );

      localProvider = ProviderConfiguration(
        id: 'prov-local',
        providerType: AiProviderType.ollama,
        name: 'Local AI',
        endpoint: 'http://127.0.0.1:11434',
        modelIdentifier: 'local-model',
        enabled: true,
        settings: const ProviderSettings(contextLength: 4096, maxOutputTokens: 512),
        createdAt: now,
        updatedAt: now,
      );
      await DriftProviderRepository(db).upsertProvider(localProvider);
    });

    tearDown(() async {
      await db.close();
    });

    test('Hybrid mode gives AI full tool control and resolves "make a summary of the pdf" to the PDF found on turn 1', () async {
      final dynamicProvider = _DynamicChatProvider((req, callIdx) async* {
        if (callIdx == 0) {
          // Turn 1, iter 0: AI itself chooses search_documents to find the solar PDF.
          yield const ChatStreamEvent(
            isDone: true,
            finishReason: 'tool_calls',
            toolCalls: [
              AgentToolInvocation(callId: 'c1', toolName: 'search_documents', arguments: {'query': 'solar microgrid'}),
            ],
          );
        } else if (callIdx == 1) {
          // Turn 1, iter 1: AI answers with the discovered PDF.
          yield const ChatStreamEvent(textDelta: 'I found Annual_Solar_Plan.pdf describing the 45 MW solar microgrid [1].');
          yield const ChatStreamEvent(isDone: true, finishReason: 'stop');
        } else if (callIdx == 2) {
          // Turn 2, iter 0: AI sees DOCUMENTS DISCUSSED IN THIS CONVERSATION and calls get_document_summary directly!
          yield const ChatStreamEvent(
            isDone: true,
            finishReason: 'tool_calls',
            toolCalls: [
              AgentToolInvocation(callId: 'c2', toolName: 'get_document_summary', arguments: {'document_id': 'doc-target-pdf'}),
            ],
          );
        } else {
          // Turn 2, iter 1: AI summarizes Annual_Solar_Plan.pdf.
          yield const ChatStreamEvent(
            textDelta: 'Summary of Annual_Solar_Plan.pdf: adds 45 MW solar capacity [1] with a 12 million USD budget [2].',
          );
          yield const ChatStreamEvent(isDone: true, finishReason: 'stop');
        }
      });

      final registry = AiProviderRegistry(secureStorage: _MemorySecureStorage())
        ..registerAdapter(
          AiProviderType.ollama,
          ({required config, required secureStorage, required privacyGuard, dioFactory}) => dynamicProvider,
        );
      final orchestrator = RagAgentOrchestrator(
        providerRegistry: registry,
        conversationRepository: convRepo,
        toolExecutor: executor,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        memoryRepository: memoryRepo,
      );

      final conv = await convRepo.createConversation(title: 'PDF Follow-up', agentMode: AgentMode.hybrid);

      // Turn 1: Find the PDF by description.
      final turn1Events = await orchestrator
          .runTurn(
            AgentTurnRequest(
              conversationId: conv.id,
              userPrompt: 'find a pdf about solar microgrid expansion',
              provider: localProvider,
              agentMode: AgentMode.hybrid,
            ),
          )
          .toList();
      final turn1Done = turn1Events.whereType<AgentTurnCompletedEvent>().single;
      expect(turn1Done.assistantMessage.content, contains('Annual_Solar_Plan.pdf'));

      // Turn 2: Refer to "the pdf" without repeating its name.
      final turn2Events = await orchestrator
          .runTurn(
            AgentTurnRequest(
              conversationId: conv.id,
              userPrompt: 'make a summary of the pdf',
              provider: localProvider,
              agentMode: AgentMode.hybrid,
            ),
          )
          .toList();
      final turn2Done = turn2Events.whereType<AgentTurnCompletedEvent>().single;

      // Verify Turn 2 did NOT run a blind search_documents for Unrelated_Manual.pdf!
      expect(turn2Done.assistantMessage.toolActivities.map((a) => a.toolName), ['get_document_summary']);
      expect(turn2Done.assistantMessage.citations.every((c) => c.documentId == 'doc-target-pdf'), isTrue);

      // Verify the system prompt stayed 100% identical across turns for KV-cache reuse,
      // while the Turn 2 user context explicitly listed Annual_Solar_Plan.pdf & its document_id!
      final turn1InitialSystem = dynamicProvider.capturedRequests[0].messages.first.content;
      final turn2InitialSystem = dynamicProvider.capturedRequests[2].messages.first.content;
      expect(turn2InitialSystem, equals(turn1InitialSystem));

      final turn2InitialUser = dynamicProvider.capturedRequests[2].messages.last.content;
      expect(turn2InitialUser, contains('DOCUMENTS DISCUSSED IN THIS CONVERSATION'));
      expect(turn2InitialUser, contains('Annual_Solar_Plan.pdf'));
      expect(turn2InitialUser, contains('doc-target-pdf'));
      expect(turn2InitialUser, isNot(contains('Unrelated_Manual.pdf')));
    });

    test('Proactive pre-turn compaction triggers automatically near 75% context usage and preserves document references', () async {
      final dynamicProvider = _DynamicChatProvider((req, callIdx) async* {
        final sys = req.messages.first.content;
        if (sys.contains('Summarize the earlier conversation turns')) {
          yield const ChatStreamEvent(textDelta: '- Discussed Annual_Solar_Plan.pdf (document_id: "doc-target-pdf") with 45 MW target.');
          yield const ChatStreamEvent(isDone: true, finishReason: 'stop');
        } else {
          yield const ChatStreamEvent(textDelta: 'Continuing cleanly after automatic context compaction.');
          yield const ChatStreamEvent(isDone: true, finishReason: 'stop');
        }
      });

      final registry = AiProviderRegistry(secureStorage: _MemorySecureStorage())
        ..registerAdapter(
          AiProviderType.ollama,
          ({required config, required secureStorage, required privacyGuard, dioFactory}) => dynamicProvider,
        );
      final compactor = ConversationMemoryCompactor(providerRegistry: registry, conversationRepository: convRepo);
      final orchestrator = RagAgentOrchestrator(
        providerRegistry: registry,
        conversationRepository: convRepo,
        toolExecutor: executor,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        memoryRepository: memoryRepo,
        memoryCompactor: compactor,
      );

      final conv = await convRepo.createConversation(title: 'Long Chat', agentMode: AgentMode.hybrid);
      final now = DateTime.utc(2026, 12, 20, 1);
      final filler = List.filled(140, 'detailed solar engineering discussion').join(' ');
      // Seed 6 large turns (> 75% of 2048-token window).
      for (var i = 0; i < 6; i++) {
        await convRepo.upsertMessage(
          AgentMessage(
            id: 'hist-$i',
            conversationId: conv.id,
            role: i.isEven ? ChatMessageRole.user : ChatMessageRole.assistant,
            content: i == 1 ? 'Found Annual_Solar_Plan.pdf: $filler' : 'Turn $i: $filler',
            createdAt: now.add(Duration(seconds: i * 10)),
            citations: i == 1
                ? const [
                    AgentCitation(
                      id: 'c-hist-1',
                      messageId: 'hist-1',
                      documentId: 'doc-target-pdf',
                      chunkId: 'ch-solar-1',
                      citationOrder: 1,
                      fileName: 'Annual_Solar_Plan.pdf',
                    ),
                  ]
                : const [],
          ),
        );
      }

      final tightProvider = localProvider.copyWith(settings: const ProviderSettings(contextLength: 2048, maxOutputTokens: 256));
      final events = await orchestrator
          .runTurn(
            AgentTurnRequest(
              conversationId: conv.id,
              userPrompt: 'What was the budget?',
              provider: tightProvider,
              agentMode: AgentMode.hybrid,
            ),
          )
          .toList();

      final statusMessages = [for (final e in events.whereType<AgentStatusEvent>()) e.statusMessage];
      expect(statusMessages.any((s) => s.toLowerCase().contains('compacting')), isTrue);

      final updatedConv = await convRepo.getConversationById(conv.id);
      expect(updatedConv?.memorySummary, isNotNull);
      expect(updatedConv!.memorySummary!, contains('Annual_Solar_Plan.pdf'));
      expect(updatedConv.memorySummaryUpToSequence, greaterThan(0));

      // Final answer request should carry the compacted summary and fewer raw history messages.
      final finalReq = dynamicProvider.capturedRequests.last;
      expect(finalReq.messages.first.content, contains('EARLIER CONVERSATION SUMMARY'));
      expect(finalReq.messages.length, lessThanOrEqualTo(4)); // system + 2 recent turns + current user
    });

    test('Orchestrator recovers automatically from a provider token-overflow exception by compacting and retrying', () async {
      var attempts = 0;
      final dynamicProvider = _DynamicChatProvider((req, callIdx) async* {
        attempts += 1;
        if (attempts == 1) {
          throw const UserFacingException(
            'Local model generation failed: C API 1.0 stream failed: LiteRT-LM reported code -1: '
            'INVALID_ARGUMENT: Input token ids are too long: Exceeding the maximum number of tokens allowed: 4371 >= 4096',
          );
        }
        yield const ChatStreamEvent(textDelta: 'Recovered cleanly after shrinking prompt.');
        yield const ChatStreamEvent(isDone: true, finishReason: 'stop');
      });

      final registry = AiProviderRegistry(secureStorage: _MemorySecureStorage())
        ..registerAdapter(
          AiProviderType.ollama,
          ({required config, required secureStorage, required privacyGuard, dioFactory}) => dynamicProvider,
        );
      final orchestrator = RagAgentOrchestrator(
        providerRegistry: registry,
        conversationRepository: convRepo,
        toolExecutor: executor,
        documentRepository: docRepo,
        folderRepository: folderRepo,
      );

      final conv = await convRepo.createConversation(title: 'Overflow Retry', agentMode: AgentMode.hybrid);
      final events = await orchestrator
          .runTurn(
            AgentTurnRequest(
              conversationId: conv.id,
              userPrompt: 'Summarize everything cleanly',
              provider: localProvider,
              agentMode: AgentMode.hybrid,
            ),
          )
          .toList();

      expect(attempts, 2);
      final done = events.whereType<AgentTurnCompletedEvent>().single;
      expect(done.assistantMessage.content, contains('Recovered cleanly'));
    });
  });

  group('LiteRT-LM overflow parsing & context ceiling', () {
    test('detects LiteRT-LM token overflow error and parses actual/max counts accurately', () {
      const err =
          'Local model generation failed: C API 1.0 stream failed: LiteRT-LM reported code -1: '
          'INVALID_ARGUMENT: Input token ids are too long: Exceeding the maximum number of tokens allowed: 4371 >= 4096';
      expect(LlamadartLocalRuntime.isContextOverflowError(err), isTrue);
      final counts = LlamadartLocalRuntime.parseOverflowTokenCounts(err);
      expect(counts.actualTokens, 4371);
      expect(counts.maxTokens, 4096);
      expect(LlamadartLocalRuntime.isContextOverflowError('Vulkan device lost'), isFalse);
    });

    test('LiteRtLmInspector exposes context ceiling above 4096 for modern LiteRT-LM models', () async {
      const inspector = LiteRtLmInspector();
      final bytes = Uint8List.fromList([...LiteRtLmInspector.magicBytes, ...List<int>.filled(24, 0)]);
      final meta = await inspector.inspectBytes(bytes, fileName: 'gemma3-4b-it-int4.litertlm', totalFileSizeBytes: 2048);
      expect(meta.maxContextLength, greaterThan(4096));
      expect(meta.maxContextLength, LiteRtLmInspector.defaultMaxContextLength);
    });
  });
}
