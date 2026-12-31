import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_conversation_repository.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:folio_agent/services/search/search.dart';

class _StubHttpAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;

  _StubHttpAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _MemorySecureStorage implements ISecureStorage {
  final Map<String, String> values = {};

  @override
  String get backendName => 'Test Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Test Keyring');

  @override
  Future<bool> containsSecret({required String key}) async => values.containsKey(key);

  @override
  Future<void> deleteAllSecrets() async => values.clear();

  @override
  Future<void> deleteSecret({required String key}) async => values.remove(key);

  @override
  Future<String?> readSecret({required String key}) async => values[key];

  @override
  Future<void> writeSecret({required String key, required String value}) async => values[key] = value;
}

void main() {
  group('ControlledToolExecutor — all 12 tools & security guardrails', () {
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository docRepo;
    late HybridSearchEngine searchEngine;
    late ControlledToolExecutor executor;
    late List<DocumentNavigationTarget> openedTargets;
    late List<({String name, String content})> savedExports;
    late IndexedFolder folderA;
    late IndexedFolder folderB;

    setUp(() async {
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      docRepo = DriftDocumentRepository(db);
      openedTargets = [];
      savedExports = [];

      folderA = await folderRepo.addFolder(displayName: 'Specs', locator: DocumentLocator.nativePath('/docs/specs'));
      folderB = await folderRepo.addFolder(displayName: 'Finance', locator: DocumentLocator.nativePath('/docs/finance'));

      final now = DateTime.utc(2026, 8, 1);
      await docRepo.upsertDocuments([
        IndexedDocument(
          id: 'doc-mqtt',
          folderId: folderA.id,
          locator: DocumentLocator.nativePath('/docs/specs/mqtt_broker.md'),
          relativePath: 'mqtt_broker.md',
          fileName: 'mqtt_broker.md',
          mimeType: 'text/markdown',
          fileSize: 2048,
          lastModified: now,
          extractionStatus: ExtractionStatus.indexed,
          lastIndexedAt: now,
        ),
        IndexedDocument(
          id: 'doc-spec-v2',
          folderId: folderA.id,
          locator: DocumentLocator.nativePath('/docs/specs/mqtt_v2_spec.pdf'),
          relativePath: 'mqtt_v2_spec.pdf',
          fileName: 'mqtt_v2_spec.pdf',
          mimeType: 'application/pdf',
          fileSize: 8192,
          lastModified: now.add(const Duration(hours: 2)),
          extractionStatus: ExtractionStatus.indexed,
          lastIndexedAt: now,
        ),
        IndexedDocument(
          id: 'doc-budget',
          folderId: folderB.id,
          locator: DocumentLocator.nativePath('/docs/finance/q3_budget.csv'),
          relativePath: 'q3_budget.csv',
          fileName: 'q3_budget.csv',
          mimeType: 'text/csv',
          fileSize: 512,
          lastModified: now,
          extractionStatus: ExtractionStatus.indexed,
          lastIndexedAt: now,
        ),
      ]);

      await docRepo.replaceDocumentChunks('doc-mqtt', [
        const DocumentChunk(
          id: 'c-mqtt-1',
          documentId: 'doc-mqtt',
          chunkIndex: 0,
          extractedText: 'MQTT broker runs on port 8883 with TLS 1.3 and mutual client certificates.',
          heading: 'Broker Security',
          startOffset: 0,
          endOffset: 76,
          locationMetadata: '{"lineStart": 1, "lineEnd": 3}',
        ),
        const DocumentChunk(
          id: 'c-mqtt-2',
          documentId: 'doc-mqtt',
          chunkIndex: 1,
          extractedText: 'Maximum inflight QoS 1 messages is 50 per client with 60 second keepalive.',
          heading: 'QoS Limits',
          startOffset: 80,
          endOffset: 154,
          locationMetadata: '{"lineStart": 5, "lineEnd": 8}',
        ),
      ]);
      await docRepo.replaceDocumentChunks('doc-spec-v2', [
        const DocumentChunk(
          id: 'c-v2-1',
          documentId: 'doc-spec-v2',
          chunkIndex: 0,
          extractedText: 'Version 2 MQTT broker increases max inflight QoS 1 messages to 200 and mandates port 8883.',
          pageNumber: 3,
          heading: 'Protocol Revision 2',
          startOffset: 0,
          endOffset: 90,
          locationMetadata: '{"pageNumber": 3}',
        ),
      ]);
      await docRepo.replaceDocumentChunks('doc-budget', [
        const DocumentChunk(
          id: 'c-budget-1',
          documentId: 'doc-budget',
          chunkIndex: 0,
          extractedText: 'Infrastructure,Broker Hosting,12400 USD,2026-09-30',
          locationMetadata: '{"rowStart": 2, "columnIndex": 1}',
        ),
      ]);

      searchEngine = HybridSearchEngine(
        keywordEngine: FtsKeywordSearchEngine(chunksDao: db.chunksDao),
        chunksDao: db.chunksDao,
        vectorIndex: InMemoryVectorIndex(embeddingRepository: DriftEmbeddingRepository(db)),
        embeddingProviderResolver: () => null,
      );

      executor = ControlledToolExecutor(
        hybridSearchEngine: searchEngine,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        onOpenDocument: (target) async {
          openedTargets.add(target);
          return true;
        },
        onExportMarkdown: ({required String suggestedName, required String content}) async {
          savedExports.add((name: suggestedName, content: content));
          return '/exports/$suggestedName';
        },
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('registers all 16 base documented tools with schemas and proper permission tiers', () {
      final tools = executor.registeredTools;
      expect(tools, hasLength(16));

      final expectedNames = {
        'search_documents',
        'search_by_keyword',
        'search_by_semantic_similarity',
        'get_document_metadata',
        'get_document_content',
        'get_relevant_chunks',
        'list_indexed_folders',
        'list_documents',
        'open_document',
        'get_document_summary',
        'compare_documents',
        'export_summary',
        'export_structured_data',
        'get_library_stats',
        'get_document_outline',
        'search_within_document',
      };
      expect({for (final t in tools) t.name}, equals(expectedNames));

      for (final tool in tools) {
        expect(tool.description.trim(), isNotEmpty);
        expect(tool.inputSchema['type'], 'object');
        expect(tool.outputSchema['type'], 'object');
        if (tool.name == 'export_summary' || tool.name == 'export_structured_data') {
          expect(tool.permissionLevel, ToolPermissionLevel.writeExport);
        } else {
          expect(tool.permissionLevel, ToolPermissionLevel.readOnly);
        }
      }
    });

    test('executes all 11 read-only tools automatically and returns grounded evidence & anchors', () async {
      // 1. search_documents
      final r1 = await executor.execute(
        const AgentToolInvocation(callId: '1', toolName: 'search_documents', arguments: {'query': 'TLS 1.3'}),
      );
      expect(r1.succeeded, isTrue);
      expect(ControlledToolExecutor.extractEvidenceSeeds(r1), isNotEmpty);
      expect(ControlledToolExecutor.extractEvidenceSeeds(r1).first.documentId, 'doc-mqtt');

      // 2. search_by_keyword
      final r2 = await executor.execute(
        const AgentToolInvocation(callId: '2', toolName: 'search_by_keyword', arguments: {'query': '8883'}),
      );
      expect(r2.succeeded, isTrue);
      expect(ControlledToolExecutor.extractEvidenceSeeds(r2).length, greaterThanOrEqualTo(2));

      // 3. search_by_semantic_similarity (falls back gracefully offline when no ONNX embedder is loaded)
      final r3 = await executor.execute(
        const AgentToolInvocation(callId: '3', toolName: 'search_by_semantic_similarity', arguments: {'query': 'keepalive'}),
      );
      expect(r3.succeeded, isTrue);
      expect(r3.payload['executed_mode'], 'keyword');

      // 4. get_document_metadata
      final r4 = await executor.execute(
        const AgentToolInvocation(callId: '4', toolName: 'get_document_metadata', arguments: {'document_id': 'doc-spec-v2'}),
      );
      expect(r4.succeeded, isTrue);
      expect(r4.payload['file_name'], 'mqtt_v2_spec.pdf');
      expect((r4.payload['page_range'] as Map)['first_page'], 3);

      // 5. get_document_content (bounded)
      final r5 = await executor.execute(
        const AgentToolInvocation(
          callId: '5',
          toolName: 'get_document_content',
          arguments: {'document_id': 'doc-mqtt', 'max_chunks': 1, 'max_chars': 500},
        ),
      );
      expect(r5.succeeded, isTrue);
      expect(r5.payload['returned_chunks'], 1);
      expect(r5.payload['total_chunks'], 2);
      expect(r5.payload['truncated'], isTrue);

      // 6. get_relevant_chunks scoped to one document
      final r6 = await executor.execute(
        const AgentToolInvocation(
          callId: '6',
          toolName: 'get_relevant_chunks',
          arguments: {'query': 'keepalive QoS', 'document_id': 'doc-mqtt', 'limit': 1},
        ),
      );
      expect(r6.succeeded, isTrue);
      expect(ControlledToolExecutor.extractEvidenceSeeds(r6).single.chunkId, 'c-mqtt-2');

      // 7. list_indexed_folders
      final r7 = await executor.execute(const AgentToolInvocation(callId: '7', toolName: 'list_indexed_folders'));
      expect(r7.succeeded, isTrue);
      expect(r7.payload['total_folders'], 2);

      // 8. list_documents filtered by folder & file type
      final r8 = await executor.execute(
        AgentToolInvocation(callId: '8', toolName: 'list_documents', arguments: {'folder_id': folderA.id, 'file_type': 'pdf'}),
      );
      expect(r8.succeeded, isTrue);
      expect(r8.payload['total_returned'], 1);

      // 9. open_document preserves exact chunk anchor
      final r9 = await executor.execute(
        const AgentToolInvocation(
          callId: '9',
          toolName: 'open_document',
          arguments: {'document_id': 'doc-spec-v2', 'chunk_id': 'c-v2-1', 'highlight_query': '200'},
        ),
      );
      expect(r9.succeeded, isTrue);
      expect(r9.payload['opened'], isTrue);
      expect(openedTargets.single.documentId, 'doc-spec-v2');
      expect(openedTargets.single.pageNumber, 3);

      // 10. get_document_summary (both document scope and folder scope)
      final r10Doc = await executor.execute(
        const AgentToolInvocation(callId: '10a', toolName: 'get_document_summary', arguments: {'document_id': 'doc-mqtt'}),
      );
      expect(r10Doc.succeeded, isTrue);
      expect(r10Doc.payload['scope'], 'document');
      expect(ControlledToolExecutor.extractEvidenceSeeds(r10Doc), hasLength(2));

      final r10Folder = await executor.execute(
        AgentToolInvocation(callId: '10b', toolName: 'get_document_summary', arguments: {'folder_id': folderA.id}),
      );
      expect(r10Folder.succeeded, isTrue);
      expect(r10Folder.payload['scope'], 'folder');
      expect(r10Folder.payload['total_documents'], 2);

      // 11. compare_documents across 2 docs
      final r11 = await executor.execute(
        const AgentToolInvocation(
          callId: '11',
          toolName: 'compare_documents',
          arguments: {
            'document_ids': ['doc-mqtt', 'doc-spec-v2'],
            'topic': 'QoS 1 inflight limit',
          },
        ),
      );
      expect(r11.succeeded, isTrue);
      final comparedSeeds = ControlledToolExecutor.extractEvidenceSeeds(r11);
      expect({for (final s in comparedSeeds) s.documentId}, equals({'doc-mqtt', 'doc-spec-v2'}));
    });

    test('blocks unregistered tools, path traversal, and unapproved export_summary calls', () async {
      // Unregistered shell / arbitrary filesystem tools are impossible.
      for (final forbidden in const ['run_shell', 'exec_bash', 'delete_file', 'read_file', 'write_arbitrary_file']) {
        await expectLater(
          () => executor.execute(AgentToolInvocation(callId: 'bad', toolName: forbidden, arguments: const {'cmd': 'ls'})),
          throwsA(isA<ToolPermissionDeniedException>()),
        );
      }

      // Path traversal in document_id / folder_id rejected immediately.
      for (final badId in const ['../../etc/passwd', r'..\secret', '/etc/shadow', 'doc\x00id']) {
        await expectLater(
          () =>
              executor.execute(AgentToolInvocation(callId: 'bad-id', toolName: 'get_document_content', arguments: {'document_id': badId})),
          throwsA(isA<ToolPermissionDeniedException>()),
        );
      }

      // Path traversal in export_summary suggested_filename rejected BEFORE prompting approval!
      var approvalPrompted = false;
      for (final badFile in const ['../evil.md', '/tmp/evil.md', r'C:\Windows\evil.md', 'sub/dir.md', '.env']) {
        await expectLater(
          () => executor.execute(
            AgentToolInvocation(
              callId: 'bad-exp',
              toolName: 'export_summary',
              arguments: {'title': 'Report', 'content': 'Body', 'suggested_filename': badFile},
            ),
            onApprovalRequired: (_, _) async {
              approvalPrompted = true;
              return true;
            },
          ),
          throwsA(isA<ToolPermissionDeniedException>()),
        );
      }
      expect(approvalPrompted, isFalse);
      expect(savedExports, isEmpty);

      // export_summary without approval callback -> DENIED!
      await expectLater(
        () => executor.execute(
          const AgentToolInvocation(
            callId: 'no-cb',
            toolName: 'export_summary',
            arguments: {'title': 'MQTT Report', 'content': 'Summary text', 'suggested_filename': 'mqtt_report.md'},
          ),
        ),
        throwsA(isA<ToolPermissionDeniedException>()),
      );
      expect(savedExports, isEmpty);

      // export_summary when user declines -> DENIED!
      await expectLater(
        () => executor.execute(
          const AgentToolInvocation(
            callId: 'declined',
            toolName: 'export_summary',
            arguments: {'title': 'MQTT Report', 'content': 'Summary text', 'suggested_filename': 'mqtt_report.md'},
          ),
          onApprovalRequired: (def, inv) async {
            expect(def.permissionLevel, ToolPermissionLevel.writeExport);
            return false;
          },
        ),
        throwsA(isA<ToolPermissionDeniedException>()),
      );
      expect(savedExports, isEmpty);

      // export_summary when user explicitly approves -> SUCCEEDS!
      final ok = await executor.execute(
        const AgentToolInvocation(
          callId: 'approved',
          toolName: 'export_summary',
          arguments: {'title': 'MQTT Report', 'content': 'Verified findings [1].', 'suggested_filename': 'mqtt_report.md'},
        ),
        onApprovalRequired: (_, _) async => true,
      );
      expect(ok.succeeded, isTrue);
      expect(ok.payload['saved_path'], '/exports/mqtt_report.md');
      expect(savedExports, hasLength(1));
      expect(savedExports.single.content, contains('# MQTT Report'));
      expect(savedExports.single.content, contains('Verified findings [1].'));
    });
  });

  group('QueryAnalyzer, ContextBudgetManager, ToolCallParser & CitationVerifier', () {
    test('RagQueryAnalyzer respects AgentMode and decomposes complex comparison / multi-question prompts', () {
      const analyzer = RagQueryAnalyzer();

      final docOnly = analyzer.analyze('Compare MQTT v1 vs MQTT v2? Also what is the TLS port?', mode: AgentMode.documentOnly);
      expect(docOnly.shouldRetrieveUpfront, isTrue);
      expect(docOnly.isComparisonIntent, isTrue);
      expect(docOnly.searchQueries.length, greaterThanOrEqualTo(2));
      expect(docOnly.searchQueries.length, lessThanOrEqualTo(3));

      final greetingGeneral = analyzer.analyze('Hello there!', mode: AgentMode.generalAssistant);
      expect(greetingGeneral.shouldRetrieveUpfront, isFalse);

      final workflowGeneral = analyzer.analyze(
        'Summarize "spec.pdf" (document_id: "doc-42"). Cover key points.',
        mode: AgentMode.generalAssistant,
      );
      expect(workflowGeneral.shouldRetrieveUpfront, isTrue);
      expect(workflowGeneral.referencedDocumentIds, ['doc-42']);
      expect(workflowGeneral.mentionedFilenames, ['spec.pdf']);
    });

    test('ContextBudgetManager preserves 5+ doc diversity in tight GGUF windows and enforces minimal excerpts for external APIs', () {
      const manager = ContextBudgetManager();
      final now = DateTime.utc(2026, 8, 1);
      final hugeBody = List.filled(400, 'Detailed specification sentence about broker reliability.').join(' ');

      final evidence = <RetrievedEvidence>[
        // First document has 4 chunks; documents 2..6 have 1 chunk each.
        for (var c = 0; c < 4; c++)
          RetrievedEvidence(
            citationIndex: c + 1,
            chunkId: 'd1-c$c',
            documentId: 'doc-1',
            fileName: 'doc1.pdf',
            folderId: 'f1',
            folderName: 'Docs',
            mimeType: 'application/pdf',
            extractedText: hugeBody,
            excerpt: 'Doc 1 chunk $c',
            anchor: SourceAnchor(pageNumber: c + 1),
          ),
        for (var d = 2; d <= 6; d++)
          RetrievedEvidence(
            citationIndex: 3 + d,
            chunkId: 'd$d-c0',
            documentId: 'doc-$d',
            fileName: 'doc$d.md',
            folderId: 'f1',
            folderName: 'Docs',
            mimeType: 'text/markdown',
            extractedText: hugeBody,
            excerpt: 'Doc $d excerpt',
            anchor: const SourceAnchor(lineStart: 10),
          ),
      ];

      final localProvider = ProviderConfiguration(
        id: 'local-gguf',
        providerType: AiProviderType.inAppLlama,
        name: 'On-device',
        endpoint: InAppLlamaChatProvider.builtInEndpoint,
        modelIdentifier: 'qwen-1.5b',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );

      final assembledLocal = manager.assemble(
        mode: AgentMode.documentOnly,
        provider: localProvider,
        contextWindowTokens: 2048,
        maxOutputTokens: 512,
        userPrompt: 'Summarize all 6 documents',
        historyMessages: const [],
        availableEvidence: evidence,
      );

      // Round-robin multi-doc fairness ensures all 6 distinct documents are represented even in a 2048-token window!
      final includedDocs = {for (final e in assembledLocal.includedEvidence) e.documentId};
      expect(includedDocs.length, greaterThanOrEqualTo(5));
      expect(assembledLocal.estimatedPromptTokens, lessThan(2048));
      expect(assembledLocal.truncatedEvidence, isTrue);

      // External API enforces strict minimal-excerpt caps.
      final externalProvider = ProviderConfiguration(
        id: 'ext-openai',
        providerType: AiProviderType.openaiCompatible,
        name: 'OpenAI',
        endpoint: 'https://api.openai.com/v1',
        modelIdentifier: 'gpt-4o-mini',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      final assembledExternal = manager.assemble(
        mode: AgentMode.hybrid,
        provider: externalProvider,
        contextWindowTokens: 128000,
        maxOutputTokens: 2048,
        userPrompt: 'Explain broker settings',
        historyMessages: const [],
        availableEvidence: evidence,
      );
      // Even with a 128k context window, external APIs NEVER transmit full huge documents!
      final systemMsg = assembledExternal.wireMessages.first.content;
      expect(TokenUsage.estimateTokens(systemMsg), lessThan(2600));
      expect(systemMsg, contains('From your documents'));
      expect(systemMsg, contains('General knowledge'));
    });

    test('ToolCallParser handles XML tags, fenced blocks, trailing commas, and streaming prefix detection', () {
      const parser = ToolCallParser();

      expect(ToolCallParser.mightBePendingToolCallPrefix('<to'), isTrue);
      expect(ToolCallParser.mightBePendingToolCallPrefix('<tool_call>{"name":'), isTrue);
      expect(ToolCallParser.mightBePendingToolCallPrefix('```tool_call'), isTrue);
      expect(ToolCallParser.mightBePendingToolCallPrefix('Streaming partial response'), isFalse);
      expect(ToolCallParser.mightBePendingToolCallPrefix('# Summary\n\n```sql'), isFalse);

      final parsedXml = parser.parse('<tool_call>{"name": "search_by_keyword", "arguments": {"query": "WAL",}}</tool_call>');
      expect(parsedXml.hasToolCalls, isTrue);
      expect(parsedXml.invocations.single.toolName, 'search_by_keyword');
      expect(parsedXml.invocations.single.arguments['query'], 'WAL');
      expect(parsedXml.cleanedText, isEmpty);

      final parsedFence = parser.parse('Let me check.\n```tool_call\n{"name": "list_indexed_folders", "arguments": {}}\n```');
      expect(parsedFence.hasToolCalls, isTrue);
      expect(parsedFence.invocations.single.toolName, 'list_indexed_folders');
      expect(parsedFence.cleanedText, 'Let me check.');
    });

    test('CitationVerifier remaps valid citations, drops hallucinated indices, and preserves code blocks', () {
      final registry = EvidenceRegistry();
      registry.registerAll([
        const RetrievedEvidenceSeed(
          chunkId: 'c1',
          documentId: 'd1',
          fileName: 'alpha.pdf',
          folderId: 'f1',
          folderName: 'Specs',
          mimeType: 'application/pdf',
          extractedText: 'Alpha uses port 8883.',
          excerpt: 'Alpha uses port 8883.',
          anchor: SourceAnchor(pageNumber: 2),
        ),
        const RetrievedEvidenceSeed(
          chunkId: 'c2',
          documentId: 'd2',
          fileName: 'beta.md',
          folderId: 'f1',
          folderName: 'Specs',
          mimeType: 'text/markdown',
          extractedText: 'Beta uses TLS 1.3.',
          excerpt: 'Beta uses TLS 1.3.',
          anchor: SourceAnchor(lineStart: 12),
        ),
      ]);

      const verifier = CitationVerifier();
      final result = verifier.verify(
        rawText:
            'TLS 1.3 is required [2], port 8883 is mandated [1], and an invented claim [99]!\n\n'
            '```dart\nfinal first = items[1];\nfinal fake = items[99];\n```',
        messageId: 'msg-1',
        evidenceRegistry: registry,
        mode: AgentMode.documentOnly,
      );

      // Hallucinated [99] outside code is dropped & reported; [2] -> [1], [1] -> [2]; code block untouched!
      expect(result.droppedHallucinatedIndices, [99]);
      expect(result.citations, hasLength(2));
      expect(result.citations[0].documentId, 'd2');
      expect(result.citations[0].citationOrder, 1);
      expect(result.citations[1].documentId, 'd1');
      expect(result.citations[1].citationOrder, 2);
      expect(result.verifiedText, contains('TLS 1.3 is required [1]'));
      expect(result.verifiedText, contains('port 8883 is mandated [2]'));
      expect(result.verifiedText, isNot(contains('claim [99]')));
      expect(result.verifiedText, contains('final fake = items[99];'));
    });
  });

  group('Native HTTP tool-calling serialization & parsing (OpenAI, Anthropic, Ollama)', () {
    final now = DateTime.utc(2026, 8, 1);
    final storage = _MemorySecureStorage()..values['folio_provider_key_p1'] = 'sk-test-123';
    final guard = AiPrivacyGuard(isExternalEnabledGlobally: () => true);

    test('OpenAiCompatibleChatProvider sends tools and parses streaming tool_calls', () async {
      Map<String, dynamic>? sentBody;
      final dio = Dio()
        ..httpClientAdapter = _StubHttpAdapter((options) async {
          sentBody = options.data as Map<String, dynamic>;
          const sse =
              'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_abc","function":{"name":"search_documents","arguments":"{\\"query\\":"}}]}}]}\n\n'
              'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"CQRS\\"}"}}]}}]}\n\n'
              'data: [DONE]\n\n';
          return ResponseBody.fromString(
            sse,
            200,
            headers: {
              Headers.contentTypeHeader: ['text/event-stream'],
            },
          );
        });

      final provider = OpenAiCompatibleChatProvider(
        config: ProviderConfiguration(
          id: 'p1',
          providerType: AiProviderType.openaiCompatible,
          name: 'OpenAI',
          endpoint: 'https://api.openai.com/v1',
          encryptedApiKeyReference: 'folio_provider_key_p1',
          modelIdentifier: 'gpt-4o-mini',
          settings: ProviderSettings(
            consent: ProviderConsentRecord(consentedAt: now, consentedEndpoint: 'https://api.openai.com/v1'),
          ),
          enabled: true,
          createdAt: now,
          updatedAt: now,
        ),
        secureStorage: storage,
        privacyGuard: guard,
        dioFactory: (_) => dio,
      );

      final events = await provider
          .streamCompletion(
            ChatCompletionRequest(
              modelId: 'gpt-4o-mini',
              messages: const [ChatMessagePayload(role: ChatMessageRole.user, content: 'Search CQRS')],
              tools: ControlledToolExecutor.allToolDefinitions.take(2).toList(),
            ),
          )
          .toList();

      expect((sentBody!['tools'] as List), hasLength(2));
      expect(events.last.isDone, isTrue);
      expect(events.last.toolCalls, hasLength(1));
      expect(events.last.toolCalls.single.callId, 'call_abc');
      expect(events.last.toolCalls.single.toolName, 'search_documents');
      expect(events.last.toolCalls.single.arguments['query'], 'CQRS');
    });

    test('AnthropicChatProvider sends tools and parses streaming tool_use blocks', () async {
      Map<String, dynamic>? sentBody;
      final dio = Dio()
        ..httpClientAdapter = _StubHttpAdapter((options) async {
          sentBody = options.data as Map<String, dynamic>;
          const sse =
              'event: content_block_start\ndata: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_1","name":"list_indexed_folders"}}\n\n'
              'event: content_block_delta\ndata: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\\"include_disabled\\":false}"}}\n\n'
              'event: message_stop\ndata: {"type":"message_stop"}\n\n';
          return ResponseBody.fromString(
            sse,
            200,
            headers: {
              Headers.contentTypeHeader: ['text/event-stream'],
            },
          );
        });

      final provider = AnthropicChatProvider(
        config: ProviderConfiguration(
          id: 'p1',
          providerType: AiProviderType.anthropicCompatible,
          name: 'Anthropic',
          endpoint: 'https://api.anthropic.com/v1',
          encryptedApiKeyReference: 'folio_provider_key_p1',
          modelIdentifier: 'claude-sonnet-4-20250514',
          settings: ProviderSettings(
            consent: ProviderConsentRecord(consentedAt: now, consentedEndpoint: 'https://api.anthropic.com/v1'),
          ),
          enabled: true,
          createdAt: now,
          updatedAt: now,
        ),
        secureStorage: storage,
        privacyGuard: guard,
        dioFactory: (_) => dio,
      );

      final events = await provider
          .streamCompletion(
            ChatCompletionRequest(
              modelId: 'claude-sonnet-4-20250514',
              messages: const [ChatMessagePayload(role: ChatMessageRole.user, content: 'List folders')],
              tools: [ControlledToolExecutor.allToolDefinitions.firstWhere((t) => t.name == 'list_indexed_folders')],
            ),
          )
          .toList();

      expect((sentBody!['tools'] as List), hasLength(1));
      expect(events.last.toolCalls.single.toolName, 'list_indexed_folders');
      expect(events.last.toolCalls.single.arguments['include_disabled'], isFalse);
    });

    test('OllamaChatProvider sends tools and parses tool_calls NDJSON', () async {
      Map<String, dynamic>? sentBody;
      final dio = Dio()
        ..httpClientAdapter = _StubHttpAdapter((options) async {
          sentBody = options.data as Map<String, dynamic>;
          final ndjson =
              '${jsonEncode({
                'message': {
                  'role': 'assistant',
                  'content': '',
                  'tool_calls': [
                    {
                      'function': {
                        'name': 'search_by_keyword',
                        'arguments': {'query': 'SQLite'},
                      },
                    },
                  ],
                },
                'done': true,
              })}\n';
          return ResponseBody.fromString(
            ndjson,
            200,
            headers: {
              Headers.contentTypeHeader: ['application/x-ndjson'],
            },
          );
        });

      final provider = OllamaChatProvider(
        config: ProviderConfiguration(
          id: 'ol-1',
          providerType: AiProviderType.ollama,
          name: 'Ollama',
          endpoint: 'http://127.0.0.1:11434',
          modelIdentifier: 'qwen2.5:7b',
          enabled: true,
          createdAt: now,
          updatedAt: now,
        ),
        secureStorage: storage,
        privacyGuard: guard,
        dioFactory: (_) => dio,
      );

      final events = await provider
          .streamCompletion(
            ChatCompletionRequest(
              modelId: 'qwen2.5:7b',
              messages: const [ChatMessagePayload(role: ChatMessageRole.user, content: 'Search SQLite')],
              tools: [ControlledToolExecutor.allToolDefinitions.firstWhere((t) => t.name == 'search_by_keyword')],
            ),
          )
          .toList();

      expect((sentBody!['tools'] as List), hasLength(1));
      expect(events.last.toolCalls.single.toolName, 'search_by_keyword');
      expect(events.last.toolCalls.single.arguments['query'], 'SQLite');
    });
  });

  group('ToolCallParser & RagAgentOrchestrator general assistant / compact-retry resilience', () {
    test('ToolCallParser extracts unclosed <tool_call>, json fence tool calls, and standalone JSON while ignoring non-tool JSON', () {
      const parser = ToolCallParser();

      expect(ToolCallParser.mightBePendingToolCallPrefix('<function_call>'), isTrue);
      expect(ToolCallParser.mightBePendingToolCallPrefix('<tool_use>'), isTrue);
      expect(ToolCallParser.mightBePendingToolCallPrefix('```json\n{"name": "list_documents"'), isTrue);

      final unclosed = parser.parse('<tool_call>{"name": "list_indexed_folders", "arguments": {}}');
      expect(unclosed.hasToolCalls, isTrue);
      expect(unclosed.invocations.single.toolName, 'list_indexed_folders');

      final jsonFence = parser.parse('Checking folders:\n```json\n{"name": "list_documents", "arguments": {"limit": 5}}\n```');
      expect(jsonFence.hasToolCalls, isTrue);
      expect(jsonFence.invocations.single.toolName, 'list_documents');
      expect(jsonFence.invocations.single.arguments['limit'], 5);
      expect(jsonFence.cleanedText, 'Checking folders:');

      final regularJson = parser.parse('Example config:\n```json\n{"name": "Alice", "role": "admin"}\n```');
      expect(regularJson.hasToolCalls, isFalse);

      final standalone = parser.parse('{"name": "search_by_keyword", "arguments": {"query": "TLS"}}');
      expect(standalone.hasToolCalls, isTrue);
      expect(standalone.invocations.single.toolName, 'search_by_keyword');
      expect(standalone.cleanedText, isEmpty);
    });

    test('General assistant exposes tools without indexed docs and retries once on empty local completion', () async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final docRepo = DriftDocumentRepository(db);
      final folderRepo = DriftFolderRepository(db);
      final convRepo = DriftConversationRepository(db);
      final searchEngine = HybridSearchEngine(
        keywordEngine: FtsKeywordSearchEngine(chunksDao: db.chunksDao),
        chunksDao: db.chunksDao,
        vectorIndex: InMemoryVectorIndex(embeddingRepository: DriftEmbeddingRepository(db)),
        embeddingProviderResolver: () => null,
      );
      final executor = ControlledToolExecutor(hybridSearchEngine: searchEngine, documentRepository: docRepo, folderRepository: folderRepo);

      final recordedRequests = <ChatCompletionRequest>[];
      var callCount = 0;
      final registry = AiProviderRegistry(
        secureStorage: _MemorySecureStorage(),
        privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => false),
      );
      registry.registerAdapter(
        AiProviderType.inAppLlama,
        ({required config, required secureStorage, required privacyGuard, dioFactory}) => _ScriptedStreamingProvider(
          providerId: config.id,
          onStream: (req) async* {
            recordedRequests.add(req);
            callCount += 1;
            if (callCount == 1) {
              // Simulate empty completion (e.g., model exhausted tokens before visible output).
              yield const ChatStreamEvent(
                isDone: true,
                finishReason: 'stop',
                usage: TokenUsage(promptTokens: 4744, completionTokens: 0, contextWindowTokens: 4096),
              );
              return;
            }
            yield const ChatStreamEvent(textDelta: 'Recovered response after compact retry.');
            yield const ChatStreamEvent(
              isDone: true,
              finishReason: 'stop',
              usage: TokenUsage(promptTokens: 420, completionTokens: 12, contextWindowTokens: 4096),
            );
          },
        ),
      );

      final now = DateTime.utc(2026, 8, 1);
      final localProvider = ProviderConfiguration(
        id: 'in-app-local',
        providerType: AiProviderType.inAppLlama,
        name: 'On-device GGUF',
        endpoint: 'local://in-app-llama',
        modelIdentifier: 'qwen-test',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      await DriftProviderRepository(db).upsertProvider(localProvider);

      final orchestrator = RagAgentOrchestrator(
        providerRegistry: registry,
        conversationRepository: convRepo,
        toolExecutor: executor,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        contextWindowResolver: (_, _) async => 4096,
      );

      final conv = await convRepo.createConversation(
        title: 'General chat',
        providerId: localProvider.id,
        modelId: localProvider.modelIdentifier,
        agentMode: AgentMode.generalAssistant,
      );

      final events = await orchestrator
          .runTurn(
            AgentTurnRequest(
              conversationId: conv.id,
              userPrompt: 'Hello, can you check my workspace?',
              provider: localProvider,
              agentMode: AgentMode.generalAssistant,
            ),
          )
          .toList();

      expect(recordedRequests, hasLength(2));
      expect(recordedRequests.first.messages.first.content, contains('<tool_call>'));
      expect(recordedRequests.first.messages.first.content, contains('list_indexed_folders'));
      expect(events.whereType<AgentTurnCompletedEvent>().single.assistantMessage.content, 'Recovered response after compact retry.');

      // If both initial attempt and compact retry produce empty output, fail explicitly instead of saving blank message.
      final emptyRegistry = AiProviderRegistry(
        secureStorage: _MemorySecureStorage(),
        privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => false),
      );
      emptyRegistry.registerAdapter(
        AiProviderType.inAppLlama,
        ({required config, required secureStorage, required privacyGuard, dioFactory}) => _ScriptedStreamingProvider(
          providerId: config.id,
          onStream: (_) async* {
            yield const ChatStreamEvent(
              isDone: true,
              finishReason: 'stop',
              usage: TokenUsage(promptTokens: 4744, completionTokens: 0, contextWindowTokens: 4096),
            );
          },
        ),
      );
      final failingOrchestrator = RagAgentOrchestrator(
        providerRegistry: emptyRegistry,
        conversationRepository: convRepo,
        toolExecutor: executor,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        contextWindowResolver: (_, _) async => 4096,
      );

      await expectLater(
        failingOrchestrator
            .runTurn(
              AgentTurnRequest(
                conversationId: conv.id,
                userPrompt: 'Say anything',
                provider: localProvider,
                agentMode: AgentMode.generalAssistant,
              ),
            )
            .drain<void>(),
        throwsA(isA<UserFacingException>()),
      );
    });
  });
}

class _ScriptedStreamingProvider implements IStreamingResponseProvider {
  @override
  final String providerId;
  final Stream<ChatStreamEvent> Function(ChatCompletionRequest request) onStream;

  _ScriptedStreamingProvider({required this.providerId, required this.onStream});

  @override
  AiProviderType get providerType => AiProviderType.inAppLlama;

  @override
  String get displayName => 'Scripted Local Provider';

  @override
  bool get isExternal => false;

  @override
  Future<ChatCompletionResponse> complete(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) {
    throw UnimplementedError();
  }

  @override
  Future<void> dispose() async {}

  @override
  Future<List<DiscoveredModel>> listModels({ChatCancellationToken? cancelToken}) async => const [];

  @override
  Stream<ChatStreamEvent> streamCompletion(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) => onStream(request);

  @override
  Future<ProviderConnectionTestResult> testConnection({ChatCancellationToken? cancelToken}) async =>
      const ProviderConnectionTestResult(isConnected: true, message: 'OK');
}
