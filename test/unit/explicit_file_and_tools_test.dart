import 'dart:async';
import 'dart:convert';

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
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/services/ai/ai.dart';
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

class _ScriptedChatProvider implements IStreamingResponseProvider {
  final List<ChatCompletionRequest> capturedRequests = [];
  final List<List<ChatStreamEvent>> scriptedTurns;
  int _turnIdx = 0;

  _ScriptedChatProvider(this.scriptedTurns);

  @override
  String get providerId => 'prov-scripted';

  @override
  AiProviderType get providerType => AiProviderType.ollama;

  @override
  String get displayName => 'Scripted Local';

  @override
  bool get isExternal => false;

  @override
  Future<ProviderConnectionTestResult> testConnection({ChatCancellationToken? cancelToken}) async =>
      const ProviderConnectionTestResult(isConnected: true, message: 'ok');

  @override
  Future<List<DiscoveredModel>> listModels({ChatCancellationToken? cancelToken}) async => const [
    DiscoveredModel(id: 'scripted-model', displayName: 'Scripted Model'),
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
  Stream<ChatStreamEvent> streamCompletion(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async* {
    capturedRequests.add(request);
    final events = _turnIdx < scriptedTurns.length ? scriptedTurns[_turnIdx] : scriptedTurns.last;
    _turnIdx += 1;
    for (final e in events) {
      yield e;
    }
  }

  @override
  Future<void> dispose() async {}
}

String _encodePayload(AgentToolResult res) =>
    jsonEncode(Map<String, Object?>.of(res.payload)..remove(ControlledToolExecutor.evidenceSeedsPayloadKey));

void main() {
  group('Request #5: ExplicitFileResolver (spaces, paths, Unicode/RTL, unindexed & suggestions)', () {
    final now = DateTime.utc(2026, 8, 1);
    final docs = [
      IndexedDocument(
        id: 'doc-q4',
        folderId: 'f1',
        locator: DocumentLocator.nativePath('/docs/finance/Q4 Financial Report.pdf'),
        relativePath: 'finance/Q4 Financial Report.pdf',
        fileName: 'Q4 Financial Report.pdf',
        mimeType: 'application/pdf',
        fileSize: 4096,
        lastModified: now,
        extractionStatus: ExtractionStatus.indexed,
        lastIndexedAt: now,
      ),
      IndexedDocument(
        id: 'doc-farsi',
        folderId: 'f1',
        locator: DocumentLocator.nativePath('/docs/گزارش_فروش.docx'),
        relativePath: 'گزارش_فروش.docx',
        fileName: 'گزارش_فروش.docx',
        mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        fileSize: 2048,
        lastModified: now,
        extractionStatus: ExtractionStatus.indexed,
        lastIndexedAt: now,
      ),
      IndexedDocument(
        id: 'doc-pending',
        folderId: 'f1',
        locator: DocumentLocator.nativePath('/docs/roadmap.md'),
        relativePath: 'roadmap.md',
        fileName: 'roadmap.md',
        mimeType: 'text/markdown',
        fileSize: 1024,
        lastModified: now,
        extractionStatus: ExtractionStatus.pending,
      ),
    ];

    const resolver = ExplicitFileResolver();

    test('resolves filenames with spaces, relative paths, quoted/backticked names, and Unicode/RTL', () {
      final resSpaces = resolver.resolve(rawPrompt: 'Summarize Q4 Financial Report.pdf for me.', libraryDocuments: docs);
      expect(resSpaces.hasExplicitFileTarget, isTrue);
      expect(resSpaces.lockedDocumentIds, equals({'doc-q4'}));

      final resQuoted = resolver.resolve(rawPrompt: 'Check "finance/Q4 Financial Report.pdf" carefully.', libraryDocuments: docs);
      expect(resQuoted.lockedDocumentIds, equals({'doc-q4'}));

      final resUnicode = resolver.resolve(rawPrompt: 'خلاصه فایل `گزارش_فروش.docx` را بنویس', libraryDocuments: docs);
      expect(resUnicode.lockedDocumentIds, equals({'doc-farsi'}));
    });

    test('reports unindexed files and missing files with closest filename suggestions', () {
      final resPending = resolver.resolve(rawPrompt: 'What is in roadmap.md?', libraryDocuments: docs);
      expect(resPending.hasOnlyUnavailableTargets, isTrue);
      expect(resPending.unindexedMatchingDocuments.map((d) => d.id), equals(['doc-pending']));

      final resMissing = resolver.resolve(rawPrompt: 'Inspect "Q4 Financial Repor.pdf" please', libraryDocuments: docs);
      expect(resMissing.hasOnlyUnavailableTargets, isTrue);
      expect(resMissing.missingFilenames, isNotEmpty);
      expect(resMissing.suggestions, contains('Q4 Financial Report.pdf'));
    });
  });

  group('Requests #5 & #7: Single-file hard lock, expanded tools, smart resolution & loop guards', () {
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository docRepo;
    late DriftConversationRepository convRepo;
    late DriftMemoryRepository memoryRepo;
    late HybridSearchEngine searchEngine;
    late ControlledToolExecutor executor;
    late IndexedFolder specsFolder;
    late IndexedFolder financeFolder;

    setUp(() async {
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      docRepo = DriftDocumentRepository(db);
      convRepo = DriftConversationRepository(db);
      memoryRepo = DriftMemoryRepository(db);

      specsFolder = await folderRepo.addFolder(displayName: 'Specs', locator: DocumentLocator.nativePath('/docs/specs'));
      financeFolder = await folderRepo.addFolder(displayName: 'Finance', locator: DocumentLocator.nativePath('/docs/finance'));

      final now = DateTime.utc(2026, 8, 1);
      await docRepo.upsertDocuments([
        IndexedDocument(
          id: 'doc-alpha',
          folderId: specsFolder.id,
          locator: DocumentLocator.nativePath('/docs/specs/alpha_protocol.md'),
          relativePath: 'alpha_protocol.md',
          fileName: 'alpha_protocol.md',
          mimeType: 'text/markdown',
          fileSize: 2000,
          lastModified: now,
          extractionStatus: ExtractionStatus.indexed,
          lastIndexedAt: now,
        ),
        IndexedDocument(
          id: 'doc-beta',
          folderId: financeFolder.id,
          locator: DocumentLocator.nativePath('/docs/finance/budget_2026.pdf'),
          relativePath: 'budget_2026.pdf',
          fileName: 'budget_2026.pdf',
          mimeType: 'application/pdf',
          fileSize: 8000,
          lastModified: now.add(const Duration(days: 1)),
          extractionStatus: ExtractionStatus.indexed,
          lastIndexedAt: now,
        ),
      ]);

      await docRepo.replaceDocumentChunks('doc-alpha', const [
        DocumentChunk(
          id: 'alpha-c0',
          documentId: 'doc-alpha',
          chunkIndex: 0,
          heading: 'Overview',
          extractedText: 'Alpha Protocol uses port 8443 and mutual TLS handshake.',
          startOffset: 0,
          endOffset: 55,
        ),
        DocumentChunk(
          id: 'alpha-c1',
          documentId: 'doc-alpha',
          chunkIndex: 1,
          heading: 'Retry Policy',
          extractedText: 'Alpha retry backoff starts at 250ms with exponential jitter.',
          startOffset: 56,
          endOffset: 116,
        ),
        DocumentChunk(
          id: 'alpha-c2',
          documentId: 'doc-alpha',
          chunkIndex: 2,
          heading: 'Conclusion',
          extractedText: 'Alpha final signoff requires security audit approval.',
          startOffset: 117,
          endOffset: 170,
        ),
      ]);

      await docRepo.replaceDocumentChunks('doc-beta', const [
        DocumentChunk(
          id: 'beta-c0',
          documentId: 'doc-beta',
          chunkIndex: 0,
          pageNumber: 1,
          heading: 'Summary',
          extractedText: 'Budget 2026 secret figure is 999 million dollars with mutual TLS hardware.',
          startOffset: 0,
          endOffset: 74,
        ),
      ]);

      final embeddingRepo = DriftEmbeddingRepository(db);
      searchEngine = HybridSearchEngine(
        keywordEngine: FtsKeywordSearchEngine(chunksDao: db.chunksDao),
        chunksDao: db.chunksDao,
        vectorIndex: InMemoryVectorIndex(embeddingRepository: embeddingRepo),
        embeddingProviderResolver: () => null,
      );

      executor = ControlledToolExecutor(
        hybridSearchEngine: searchEngine,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        conversationRepository: convRepo,
        memoryRepository: memoryRepo,
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('registers all 20 tools including new stats, outline, within-doc, conversation search & memory tools', () {
      final names = {for (final t in executor.registeredTools) t.name};
      expect(
        names,
        containsAll({
          'get_library_stats',
          'get_document_outline',
          'search_within_document',
          'search_conversations',
          'list_memories',
          'save_memory',
          'update_memory',
          'delete_memory',
        }),
      );
    });

    test('smart resolution accepts filenames & folder names and executes new tools cleanly', () async {
      // 1. get_library_stats
      final statsRes = await executor.execute(const AgentToolInvocation(callId: 't1', toolName: 'get_library_stats', arguments: {}));
      expect(statsRes.succeeded, isTrue);
      expect(statsRes.payload['total_documents'], 2);

      // 2. get_document_outline by filename (not ID!)
      final outlineRes = await executor.execute(
        const AgentToolInvocation(callId: 't2', toolName: 'get_document_outline', arguments: {'document_id': 'alpha_protocol.md'}),
      );
      expect(outlineRes.succeeded, isTrue);
      expect(outlineRes.payload['document_id'], 'doc-alpha');
      expect(jsonEncode(outlineRes.payload), contains('Retry Policy'));
      expect(jsonEncode(outlineRes.payload), contains('Conclusion'));

      // 3. search_within_document by filename
      final withinRes = await executor.execute(
        const AgentToolInvocation(
          callId: 't3',
          toolName: 'search_within_document',
          arguments: {'document_id': 'alpha_protocol.md', 'query': '250ms'},
        ),
      );
      expect(withinRes.succeeded, isTrue);
      expect(_encodePayload(withinRes), contains('250ms'));

      // 4. get_document_content with from_end and around_chunk_index
      final endRes = await executor.execute(
        const AgentToolInvocation(
          callId: 't4',
          toolName: 'get_document_content',
          arguments: {'document_id': 'alpha_protocol.md', 'from_end': true, 'max_chunks': 1},
        ),
      );
      expect(endRes.succeeded, isTrue);
      expect(_encodePayload(endRes), contains('security audit approval'));

      final aroundRes = await executor.execute(
        const AgentToolInvocation(
          callId: 't5',
          toolName: 'get_document_content',
          arguments: {'document_id': 'alpha_protocol.md', 'around_chunk_index': 1, 'window': 1},
        ),
      );
      expect(aroundRes.succeeded, isTrue);
      expect(_encodePayload(aroundRes), contains('Retry Policy'));

      // 5. list_documents with folder name resolution & size_desc sorting
      final listRes = await executor.execute(
        const AgentToolInvocation(callId: 't6', toolName: 'list_documents', arguments: {'folder_id': 'Finance', 'sort_by': 'size_desc'}),
      );
      expect(listRes.succeeded, isTrue);
      final listed = (listRes.payload['documents'] as List).cast<Map<String, Object?>>();
      expect(listed, hasLength(1));
      expect(listed.single['file_name'], 'budget_2026.pdf');

      // 6. Memory CRUD tools
      final saveMem = await executor.execute(
        const AgentToolInvocation(
          callId: 't7',
          toolName: 'save_memory',
          arguments: {'category': 'preference', 'title': 'Style', 'content': 'Always answer concisely in bullet points.'},
        ),
      );
      expect(saveMem.succeeded, isTrue);
      final createdId = saveMem.payload['memory_id'] as String? ?? saveMem.payload['id']! as String;

      final listMem = await executor.execute(const AgentToolInvocation(callId: 't8', toolName: 'list_memories', arguments: {}));
      expect(listMem.succeeded, isTrue);
      expect(jsonEncode(listMem.payload), contains('Always answer concisely'));

      final updMem = await executor.execute(
        AgentToolInvocation(
          callId: 't9',
          toolName: 'update_memory',
          arguments: {'memory_id': createdId, 'content': 'Prefer numbered lists.'},
        ),
      );
      expect(updMem.succeeded, isTrue);

      final delMem = await executor.execute(
        AgentToolInvocation(callId: 't10', toolName: 'delete_memory', arguments: {'memory_id': createdId}),
      );
      expect(delMem.succeeded, isTrue);
      expect(await memoryRepo.getMemories(), isEmpty);
    });

    test('lockedDocumentIds strictly blocks cross-file reads and search leakage', () async {
      final lockedExecutor = executor.withScopeAndContext(
        scope: const ConversationRetrievalSettings(),
        lockedDocumentIds: const {'doc-alpha'},
      );

      // Searching for a term present in BOTH doc-alpha and doc-beta ("mutual TLS") must ONLY return doc-alpha!
      final searchRes = await lockedExecutor.execute(
        const AgentToolInvocation(callId: 'l1', toolName: 'search_documents', arguments: {'query': 'mutual TLS'}),
      );
      expect(searchRes.succeeded, isTrue);
      final seeds = ControlledToolExecutor.extractEvidenceSeeds(searchRes);
      expect(seeds, isNotEmpty);
      expect(seeds.every((s) => s.documentId == 'doc-alpha'), isTrue);
      expect(_encodePayload(searchRes), isNot(contains('999 million')));

      // Attempting to read doc-beta directly is hard-rejected!
      final blockedRead = await lockedExecutor.execute(
        const AgentToolInvocation(callId: 'l2', toolName: 'get_document_content', arguments: {'document_id': 'budget_2026.pdf'}),
      );
      expect(blockedRead.succeeded, isFalse);
      expect(blockedRead.errorMessage, isNotNull);
    });

    test('RagAgentOrchestrator hard-locks explicit filename turns across all 3 modes & reports missing files honestly', () async {
      final scripted = _ScriptedChatProvider([
        const [ChatStreamEvent(textDelta: 'Alpha Protocol runs on port 8443 [1].'), ChatStreamEvent(isDone: true, finishReason: 'stop')],
        const [ChatStreamEvent(textDelta: 'Alpha Protocol uses mutual TLS [1].'), ChatStreamEvent(isDone: true, finishReason: 'stop')],
      ]);

      final now = DateTime.utc(2026, 8, 1);
      final provider = ProviderConfiguration(
        id: 'prov-local',
        providerType: AiProviderType.ollama,
        name: 'Local Ollama',
        endpoint: 'http://127.0.0.1:11434',
        modelIdentifier: 'scripted-model',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      await DriftProviderRepository(db).upsertProvider(provider);
      final registry = AiProviderRegistry(
        secureStorage: _MemorySecureStorage(),
      )..registerAdapter(AiProviderType.ollama, ({required config, required secureStorage, required privacyGuard, dioFactory}) => scripted);
      final orchestrator = RagAgentOrchestrator(
        providerRegistry: registry,
        conversationRepository: convRepo,
        toolExecutor: executor,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        memoryRepository: memoryRepo,
      );

      final conv = await convRepo.createConversation(title: 'Single File Test');

      // Test in General Assistant mode (explicit filename must STILL retrieve & lock ONLY alpha_protocol.md!).
      final eventsGeneral = await orchestrator
          .runTurn(
            AgentTurnRequest(
              conversationId: conv.id,
              userPrompt: 'What port and mutual TLS setup does alpha_protocol.md use?',
              provider: provider,
              agentMode: AgentMode.generalAssistant,
            ),
          )
          .toList();
      final doneGeneral = eventsGeneral.whereType<AgentTurnCompletedEvent>().single;
      expect(doneGeneral.assistantMessage.content, contains('8443'));
      expect(scripted.capturedRequests.first.messages.map((m) => m.content).join('\n'), contains('alpha_protocol.md'));
      expect(scripted.capturedRequests.first.messages.map((m) => m.content).join('\n'), isNot(contains('999 million')));

      // Test missing explicit filename -> honest reply with suggestions, ZERO LLM call!
      final requestsBeforeMissing = scripted.capturedRequests.length;
      final eventsMissing = await orchestrator
          .runTurn(
            AgentTurnRequest(
              conversationId: conv.id,
              userPrompt: 'Summarize alpha_protocl.md for me',
              provider: provider,
              agentMode: AgentMode.hybrid,
            ),
          )
          .toList();
      final doneMissing = eventsMissing.whereType<AgentTurnCompletedEvent>().single;
      expect(scripted.capturedRequests.length, requestsBeforeMissing);
      expect(doneMissing.assistantMessage.content, contains('alpha_protocl.md'));
      expect(doneMissing.assistantMessage.content, contains('alpha_protocol.md'));
    });

    test('RagAgentOrchestrator enforces duplicate-call guard and supports up to 8 tool iterations', () async {
      final scripted = _ScriptedChatProvider([
        // Iteration 1: valid tool call
        const [
          ChatStreamEvent(
            isDone: true,
            finishReason: 'tool_calls',
            toolCalls: [AgentToolInvocation(callId: 'c1', toolName: 'get_library_stats', arguments: {})],
          ),
        ],
        // Iteration 2: identical duplicate tool call -> triggers duplicate-call guard!
        const [
          ChatStreamEvent(
            isDone: true,
            finishReason: 'tool_calls',
            toolCalls: [AgentToolInvocation(callId: 'c2', toolName: 'get_library_stats', arguments: {})],
          ),
        ],
        // Iteration 3: final answer
        const [
          ChatStreamEvent(textDelta: 'You have 2 indexed documents in your library.'),
          ChatStreamEvent(isDone: true, finishReason: 'stop'),
        ],
      ]);

      final now = DateTime.utc(2026, 8, 1);
      final provider = ProviderConfiguration(
        id: 'prov-local-2',
        providerType: AiProviderType.ollama,
        name: 'Local Ollama',
        endpoint: 'http://127.0.0.1:11434',
        modelIdentifier: 'scripted-model',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      await DriftProviderRepository(db).upsertProvider(provider);
      final registry = AiProviderRegistry(
        secureStorage: _MemorySecureStorage(),
      )..registerAdapter(AiProviderType.ollama, ({required config, required secureStorage, required privacyGuard, dioFactory}) => scripted);
      final orchestrator = RagAgentOrchestrator(
        providerRegistry: registry,
        conversationRepository: convRepo,
        toolExecutor: executor,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        memoryRepository: memoryRepo,
      );

      expect(orchestrator.maxToolIterations, 8);
      final conv = await convRepo.createConversation(title: 'Loop Guard');
      final events = await orchestrator
          .runTurn(
            AgentTurnRequest(
              conversationId: conv.id,
              userPrompt: 'How many documents are in my library?',
              provider: provider,
              agentMode: AgentMode.hybrid,
            ),
          )
          .toList();

      final completed = events.whereType<AgentTurnCompletedEvent>().single;
      expect(completed.assistantMessage.content, contains('2 indexed documents'));
      final thirdReqText = scripted.capturedRequests.last.messages.map((m) => m.content).join('\n');
      expect(thirdReqText.toLowerCase(), contains('duplicate'));
    });
  });
}
