import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_conversation_repository.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:folio_agent/services/platform/runtimes/llama/gpu_safe_mode_store.dart';
import 'package:folio_agent/services/platform/runtimes/llama/llamadart_local_runtime.dart';
import 'package:folio_agent/services/search/search.dart';
import 'package:llamadart/llamadart.dart' as llama;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as raw_sqlite;

import '../helpers/gguf_fixture_builder.dart';

class _FakeSecureStorage implements ISecureStorage {
  @override
  String get backendName => 'Test Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Test Keyring');

  @override
  Future<bool> containsSecret({required String key}) async => false;

  @override
  Future<void> deleteAllSecrets() async {}

  @override
  Future<void> deleteSecret({required String key}) async {}

  @override
  Future<String?> readSecret({required String key}) async => null;

  @override
  Future<void> writeSecret({required String key, required String value}) async {}
}

/// Multi-turn scripted offline llama.cpp backend allowing tests to verify local
/// GGUF RAG answers, prompt-based `<tool_call>` fallback loops, and citations.
class _ScriptedLlamaBackend extends FakeLlamaBackend {
  final List<String> responses;
  final List<String> capturedPrompts = [];
  int _turn = 0;

  _ScriptedLlamaBackend(this.responses);

  @override
  Stream<List<int>> generate(
    int contextHandle,
    String prompt,
    llama.GenerationParams params, {
    List<llama.LlamaContentPart>? parts,
  }) async* {
    capturedPrompts.add(prompt);
    final text = responses[_turn < responses.length ? _turn : responses.length - 1];
    _turn += 1;
    yield text.codeUnits;
  }
}

void main() {
  group('Drift v5 -> v6 migration, retrieval settings, tool activity persistence & hydrated citations', () {
    test('upgrades genuine v5 SQLite DB to v6 with .v5.bak backup and hydrates joined citation anchors', () async {
      final tempDir = await Directory.systemTemp.createTemp('folio_v5_v6_mig_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final dbFile = File(p.join(tempDir.path, 'folio_v5.sqlite'));

      final v5 = raw_sqlite.sqlite3.open(dbFile.path);
      try {
        v5.execute('PRAGMA foreign_keys = ON;');
        v5.execute('''
          CREATE TABLE indexed_folders (
            id TEXT NOT NULL PRIMARY KEY,
            display_name TEXT NOT NULL,
            platform_locator TEXT NOT NULL UNIQUE,
            locator_kind TEXT NOT NULL,
            enabled INTEGER NOT NULL DEFAULT 1,
            created_at INTEGER NOT NULL,
            last_scanned_at INTEGER
          );
          CREATE TABLE folder_exclusions (
            id TEXT NOT NULL PRIMARY KEY,
            folder_id TEXT NOT NULL REFERENCES indexed_folders(id) ON DELETE CASCADE,
            pattern TEXT NOT NULL,
            is_directory INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL
          );
          CREATE TABLE indexed_documents (
            id TEXT NOT NULL PRIMARY KEY,
            folder_id TEXT NOT NULL REFERENCES indexed_folders(id) ON DELETE CASCADE,
            document_locator TEXT NOT NULL UNIQUE,
            locator_kind TEXT NOT NULL,
            root_tree_uri TEXT,
            relative_path TEXT NOT NULL,
            file_name TEXT NOT NULL,
            mime_type TEXT NOT NULL,
            file_size INTEGER NOT NULL,
            last_modified INTEGER NOT NULL,
            content_hash TEXT,
            extraction_status TEXT NOT NULL DEFAULT 'pending',
            last_indexed_at INTEGER,
            error_message TEXT
          );
          CREATE TABLE document_chunks (
            id TEXT NOT NULL PRIMARY KEY,
            document_id TEXT NOT NULL REFERENCES indexed_documents(id) ON DELETE CASCADE,
            chunk_index INTEGER NOT NULL,
            extracted_text TEXT NOT NULL,
            page_number INTEGER,
            heading TEXT,
            start_offset INTEGER,
            end_offset INTEGER,
            location_metadata TEXT
          );
          CREATE TABLE search_history_entries (
            id TEXT NOT NULL PRIMARY KEY,
            query TEXT NOT NULL,
            created_at INTEGER NOT NULL
          );
          CREATE TABLE indexing_jobs (
            id TEXT NOT NULL PRIMARY KEY,
            folder_id TEXT NOT NULL REFERENCES indexed_folders(id) ON DELETE CASCADE,
            status TEXT NOT NULL,
            total_files INTEGER NOT NULL DEFAULT 0,
            processed_files INTEGER NOT NULL DEFAULT 0,
            failed_files INTEGER NOT NULL DEFAULT 0,
            started_at INTEGER NOT NULL,
            completed_at INTEGER,
            error_message TEXT
          );
          CREATE TABLE document_reading_states (
            document_id TEXT NOT NULL PRIMARY KEY REFERENCES indexed_documents(id) ON DELETE CASCADE,
            page_number INTEGER,
            scroll_offset REAL,
            paragraph_id TEXT,
            zoom_scale REAL,
            updated_at INTEGER NOT NULL
          );
          CREATE TABLE model_assets (
            id TEXT NOT NULL PRIMARY KEY,
            name TEXT NOT NULL,
            model_type TEXT NOT NULL,
            model_format TEXT NOT NULL,
            model_path TEXT NOT NULL,
            tokenizer_path TEXT,
            model_size INTEGER NOT NULL,
            model_architecture TEXT NOT NULL,
            quantization TEXT,
            license TEXT,
            checksum TEXT,
            download_source TEXT,
            embedding_dimensions INTEGER,
            max_sequence_length INTEGER,
            pooling_strategy TEXT NOT NULL DEFAULT 'mean',
            query_prefix TEXT,
            passage_prefix TEXT,
            metadata_json TEXT,
            installed_at INTEGER NOT NULL
          );
          CREATE TABLE model_configurations (
            id TEXT NOT NULL PRIMARY KEY,
            model_asset_id TEXT NOT NULL REFERENCES model_assets(id) ON DELETE CASCADE,
            role TEXT NOT NULL,
            configuration_json TEXT NOT NULL DEFAULT '{}',
            is_default INTEGER NOT NULL DEFAULT 0
          );
          CREATE TABLE document_embeddings (
            id TEXT NOT NULL PRIMARY KEY,
            chunk_id TEXT NOT NULL REFERENCES document_chunks(id) ON DELETE CASCADE,
            embedding_model_id TEXT NOT NULL REFERENCES model_assets(id) ON DELETE CASCADE,
            vector_data BLOB NOT NULL,
            vector_dimensions INTEGER NOT NULL,
            quantization TEXT NOT NULL DEFAULT 'int8',
            vector_scale REAL NOT NULL DEFAULT 1.0,
            created_at INTEGER NOT NULL,
            UNIQUE(chunk_id, embedding_model_id)
          );
          CREATE TABLE provider_configurations (
            id TEXT NOT NULL PRIMARY KEY,
            provider_type TEXT NOT NULL,
            name TEXT NOT NULL,
            endpoint TEXT NOT NULL,
            encrypted_api_key_reference TEXT,
            model_identifier TEXT NOT NULL,
            configuration_json TEXT NOT NULL DEFAULT '{}',
            enabled INTEGER NOT NULL DEFAULT 0,
            is_default INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          );
          CREATE TABLE agent_conversations (
            id TEXT NOT NULL PRIMARY KEY,
            title TEXT NOT NULL,
            provider_id TEXT REFERENCES provider_configurations(id) ON DELETE SET NULL,
            model_id TEXT,
            agent_mode TEXT NOT NULL DEFAULT 'general_assistant',
            context_cleared_at INTEGER,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          );
          CREATE TABLE agent_messages (
            id TEXT NOT NULL PRIMARY KEY,
            conversation_id TEXT NOT NULL REFERENCES agent_conversations(id) ON DELETE CASCADE,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            token_usage_metadata TEXT,
            is_error INTEGER NOT NULL DEFAULT 0
          );
          CREATE TABLE agent_citations (
            id TEXT NOT NULL PRIMARY KEY,
            message_id TEXT NOT NULL REFERENCES agent_messages(id) ON DELETE CASCADE,
            document_id TEXT NOT NULL REFERENCES indexed_documents(id) ON DELETE CASCADE,
            chunk_id TEXT NOT NULL REFERENCES document_chunks(id) ON DELETE CASCADE,
            citation_order INTEGER NOT NULL
          );
          CREATE TABLE model_download_tasks (
            id TEXT NOT NULL PRIMARY KEY,
            display_name TEXT NOT NULL,
            role TEXT NOT NULL,
            format TEXT NOT NULL,
            source_url TEXT NOT NULL,
            destination_path TEXT NOT NULL,
            expected_sha256 TEXT,
            downloaded_bytes INTEGER NOT NULL DEFAULT 0,
            total_bytes INTEGER NOT NULL DEFAULT 0,
            status TEXT NOT NULL DEFAULT 'idle',
            error_message TEXT,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          );
          CREATE VIRTUAL TABLE chunks_fts USING fts5(
            extracted_text, heading, id UNINDEXED, document_id UNINDEXED,
            content='document_chunks', content_rowid='rowid', tokenize='unicode61'
          );
          CREATE TRIGGER document_chunks_ai AFTER INSERT ON document_chunks BEGIN
            INSERT INTO chunks_fts(rowid, extracted_text, heading, id, document_id)
            VALUES (new.rowid, new.extracted_text, new.heading, new.id, new.document_id);
          END;
        ''');

        final ts = DateTime.utc(2026, 7, 15).millisecondsSinceEpoch ~/ 1000;
        v5.execute(
          "INSERT INTO indexed_folders (id, display_name, platform_locator, locator_kind, enabled, created_at) "
          "VALUES ('f1', 'Engineering', '/eng', 'nativePath', 1, $ts);",
        );
        v5.execute(
          "INSERT INTO indexed_documents (id, folder_id, document_locator, locator_kind, relative_path, file_name, mime_type, file_size, last_modified, extraction_status) "
          "VALUES ('d1', 'f1', '/eng/cqrs.pdf', 'nativePath', 'cqrs.pdf', 'cqrs.pdf', 'application/pdf', 4096, $ts, 'indexed');",
        );
        v5.execute(
          "INSERT INTO document_chunks (id, document_id, chunk_index, extracted_text, page_number, heading, location_metadata) "
          "VALUES ('c1', 'd1', 0, 'CQRS separates read projections from write command handlers.', 4, 'Command Query Split', '{\"pageNumber\":4}');",
        );
        v5.execute(
          "INSERT INTO agent_conversations (id, title, agent_mode, created_at, updated_at) "
          "VALUES ('conv-v5', 'Legacy chat', 'document_only', $ts, $ts);",
        );
        v5.execute(
          "INSERT INTO agent_messages (id, conversation_id, role, content, created_at) "
          "VALUES ('msg-v5', 'conv-v5', 'assistant', 'CQRS separates reads and writes [1].', $ts);",
        );
        v5.execute(
          "INSERT INTO agent_citations (id, message_id, document_id, chunk_id, citation_order) "
          "VALUES ('cit-v5', 'msg-v5', 'd1', 'c1', 1);",
        );
        v5.execute('PRAGMA user_version = 5;');
      } finally {
        v5.close();
      }

      // Open with FolioDatabase v6 -> automatic .v5.bak backup + additive columns.
      final db = FolioDatabase(NativeDatabase(dbFile));
      addTearDown(db.close);

      final versionRow = await db.customSelect('PRAGMA user_version').getSingle();
      expect(versionRow.data.values.first, db.schemaVersion);
      expect(File('${dbFile.path}.v5.bak').existsSync(), isTrue);

      final convRepo = DriftConversationRepository(db);
      final conv = await convRepo.getConversationById('conv-v5');
      expect(conv, isNotNull);
      expect(conv!.retrievalSettings.hasCustomScope, isFalse);

      // Hydrated citation joins filename, folder, excerpt, and Page 4 anchor automatically!
      final legacyMsgs = await convRepo.getMessages('conv-v5');
      expect(legacyMsgs.single.citations.single.fileName, 'cqrs.pdf');
      expect(legacyMsgs.single.citations.single.folderName, 'Engineering');
      expect(legacyMsgs.single.citations.single.locationLabel, 'Page 4');
      expect(legacyMsgs.single.citations.single.toNavigationTarget().pageNumber, 4);

      // Persist v6 ConversationRetrievalSettings & AgentToolActivityRecord across reload.
      const customScope = ConversationRetrievalSettings(
        folderIds: {'f1'},
        fileTypes: {'pdf'},
        searchMode: SearchMode.keyword,
        maxChunks: 12,
      );
      await convRepo.updateConversation(conv.copyWith(retrievalSettings: customScope));
      expect((await convRepo.getConversationById('conv-v5'))!.retrievalSettings, equals(customScope));

      await convRepo.upsertMessage(
        legacyMsgs.single.copyWith(
          toolActivities: const [
            AgentToolActivityRecord(
              callId: 't1',
              toolName: 'search_documents',
              status: 'completed',
              summary: 'Found 1 passage across 1 document',
              durationMs: 14,
              referencedSources: ['cqrs.pdf'],
            ),
          ],
        ),
      );
      final reloadedMsg = (await convRepo.getMessages('conv-v5')).single;
      expect(reloadedMsg.toolActivities, hasLength(1));
      expect(reloadedMsg.toolActivities.single.toolName, 'search_documents');
      expect(reloadedMsg.toolActivities.single.referencedSources, ['cqrs.pdf']);
    });
  });

  group('End-to-End Offline GGUF RAG Agent (5+ docs, 3 modes, tool loop, approval gate)', () {
    late FolioDatabase db;
    late Directory tempDir;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository docRepo;
    late DriftConversationRepository convRepo;
    late DriftModelRepository modelRepo;
    late DriftProviderRepository providerRepo;
    late LlamadartLocalRuntime runtime;
    late ProviderConfiguration inAppProvider;
    late IndexedFolder engFolder;
    late IndexedFolder opsFolder;

    Future<RagAgentOrchestrator> buildOrchestrator({
      required List<String> scriptedReplies,
      required List<({String name, String content})> savedExports,
    }) async {
      final backend = _ScriptedLlamaBackend(scriptedReplies);
      final hw = FakeHardwareDetector(
        HardwareCapabilities(
          totalRamBytes: 16 * 1024 * 1024 * 1024,
          availableRamBytes: 12 * 1024 * 1024 * 1024,
          freeDiskBytes: 64 * 1024 * 1024 * 1024,
          cpuCores: 8,
          cpuArchitecture: 'x64',
          simdFeatures: const ['AVX2'],
          gpuBackends: const [],
          platformSummary: 'Linux x64',
          detectedAt: DateTime.utc(2026, 8, 1),
        ),
      );
      runtime = LlamadartLocalRuntime(
        hardwareDetector: hw,
        gpuSafeModeStore: InMemoryGpuSafeModeStore(),
        backendFactory: () => backend,
        isMobile: false,
      );

      final registry = AiProviderRegistry(
        secureStorage: _FakeSecureStorage(),
        privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => false),
        localModelRuntime: runtime,
        modelRepository: modelRepo,
        hardwareDetector: hw,
      );

      final searchEngine = HybridSearchEngine(
        keywordEngine: FtsKeywordSearchEngine(chunksDao: db.chunksDao),
        chunksDao: db.chunksDao,
        vectorIndex: InMemoryVectorIndex(embeddingRepository: DriftEmbeddingRepository(db)),
        embeddingProviderResolver: () => null,
      );

      final toolExecutor = ControlledToolExecutor(
        hybridSearchEngine: searchEngine,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        onExportMarkdown: ({required String suggestedName, required String content}) async {
          savedExports.add((name: suggestedName, content: content));
          return '/exports/$suggestedName';
        },
      );

      return RagAgentOrchestrator(
        providerRegistry: registry,
        conversationRepository: convRepo,
        toolExecutor: toolExecutor,
        documentRepository: docRepo,
        folderRepository: folderRepo,
      );
    }

    setUp(() async {
      db = FolioDatabase.inMemory();
      tempDir = await Directory.systemTemp.createTemp('folio_rag_e2e_');
      folderRepo = DriftFolderRepository(db);
      docRepo = DriftDocumentRepository(db);
      convRepo = DriftConversationRepository(db);
      modelRepo = DriftModelRepository(db);
      providerRepo = DriftProviderRepository(db);

      // Install a genuine GGUF fixture file for the 100% offline InAppLlamaChatProvider.
      final ggufFile = File(p.join(tempDir.path, 'qwen_tiny.gguf'));
      await ggufFile.writeAsBytes(
        Phase7GgufFixtureBuilder.buildGguf(architecture: 'qwen2', name: 'Qwen Local', fileTypeId: 15, contextLength: 4096),
      );
      final now = DateTime.utc(2026, 8, 1);
      await modelRepo.upsertModel(
        ModelAsset(
          id: 'gguf-local-1',
          name: 'Qwen Local',
          role: ModelRole.chatLlm,
          format: ModelFormat.gguf,
          modelPath: ggufFile.path,
          modelSize: await ggufFile.length(),
          modelArchitecture: 'qwen2',
          quantization: 'Q4_K_M',
          installedAt: now,
        ),
      );
      await modelRepo.setActiveModelForRole(ModelRole.chatLlm, 'gguf-local-1');

      inAppProvider = ProviderConfiguration(
        id: InAppLlamaChatProvider.builtInProviderId,
        providerType: AiProviderType.inAppLlama,
        name: 'On-device GGUF',
        endpoint: InAppLlamaChatProvider.builtInEndpoint,
        modelIdentifier: 'gguf-local-1',
        enabled: true,
        isDefault: true,
        createdAt: now,
        updatedAt: now,
      );
      await providerRepo.upsertProvider(inAppProvider);

      engFolder = await folderRepo.addFolder(displayName: 'Engineering', locator: DocumentLocator.nativePath('/eng'));
      opsFolder = await folderRepo.addFolder(displayName: 'Operations', locator: DocumentLocator.nativePath('/ops'));

      // Seed 6 distinct indexed documents sharing topic "telemetry" across diverse formats & anchors.
      final specs = [
        (
          id: 'doc-1',
          folder: engFolder.id,
          name: 'gateway.pdf',
          mime: 'application/pdf',
          page: 2,
          meta: '{"pageNumber":2}',
          text: 'Telemetry gateway batches events every 5 seconds on port 9090.',
        ),
        (
          id: 'doc-2',
          folder: engFolder.id,
          name: 'ingest.docx',
          mime: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
          page: null,
          meta: '{"paragraphId":"p_4","paragraphIndex":3}',
          text: 'Telemetry ingest pipeline validates JSON schema before queuing.',
        ),
        (
          id: 'doc-3',
          folder: engFolder.id,
          name: 'storage.md',
          mime: 'text/markdown',
          page: null,
          meta: '{"lineStart":14,"lineEnd":18}',
          text: 'Telemetry storage writes compressed Parquet partitions daily.',
        ),
        (
          id: 'doc-4',
          folder: engFolder.id,
          name: 'metrics.csv',
          mime: 'text/csv',
          page: null,
          meta: '{"rowStart":5,"columnIndex":2}',
          text: 'telemetry_latency_ms,p95,42ms,production',
        ),
        (
          id: 'doc-5',
          folder: engFolder.id,
          name: 'alerts.txt',
          mime: 'text/plain',
          page: null,
          meta: '{"lineStart":8,"lineEnd":10}',
          text: 'Telemetry alerts fire when ingest lag exceeds 30 seconds.',
        ),
        (
          id: 'doc-6',
          folder: opsFolder.id,
          name: 'runbook.md',
          mime: 'text/markdown',
          page: null,
          meta: '{"lineStart":1,"lineEnd":4}',
          text: 'Operations telemetry runbook: restart collector daemon on node failover.',
        ),
      ];

      await docRepo.upsertDocuments([
        for (final s in specs)
          IndexedDocument(
            id: s.id,
            folderId: s.folder,
            locator: DocumentLocator.nativePath('/files/${s.name}'),
            relativePath: s.name,
            fileName: s.name,
            mimeType: s.mime,
            fileSize: 1024,
            lastModified: now,
            extractionStatus: ExtractionStatus.indexed,
            lastIndexedAt: now,
          ),
      ]);

      for (final s in specs) {
        await docRepo.replaceDocumentChunks(s.id, [
          DocumentChunk(
            id: 'chunk-${s.id}',
            documentId: s.id,
            chunkIndex: 0,
            extractedText: s.text,
            pageNumber: s.page,
            heading: 'Telemetry',
            startOffset: 0,
            endOffset: s.text.length,
            locationMetadata: s.meta,
          ),
        ]);
      }
    });

    tearDown(() async {
      await runtime.dispose();
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test(
      'answers across 5+ documents offline with in-app GGUF, verifies citations, drops hallucinated [99], and opens exact anchors',
      () async {
        final exports = <({String name, String content})>[];
        final orchestrator = await buildOrchestrator(
          scriptedReplies: const [
            'The telemetry architecture spans 5+ documents: gateway batching [1], schema validation [2], '
                'Parquet storage [3], p95 latency metrics [4], alert thresholds [5], and ops failover [6] (not [99]).',
          ],
          savedExports: exports,
        );

        final conv = await convRepo.createConversation(
          title: 'New conversation',
          providerId: inAppProvider.id,
          modelId: 'gguf-local-1',
          agentMode: AgentMode.documentOnly,
        );

        final events = await orchestrator
            .runTurn(
              AgentTurnRequest(
                conversationId: conv.id,
                userPrompt: 'Summarize everything about telemetry across my documents',
                provider: inAppProvider,
                modelOverride: 'gguf-local-1',
                agentMode: AgentMode.documentOnly,
              ),
            )
            .toList();

        final completed = events.whereType<AgentTurnCompletedEvent>().single;
        final assistantMsg = completed.assistantMessage;

        // All 6 distinct documents cited, zero hallucinated [99] persisted!
        expect(assistantMsg.citations.length, greaterThanOrEqualTo(5));
        expect({for (final c in assistantMsg.citations) c.documentId}.length, greaterThanOrEqualTo(5));
        expect(assistantMsg.content, isNot(contains('[99]')));
        expect(assistantMsg.toolActivities, isNotEmpty);

        // Persisted & hydrated citations carry original document filenames and exact viewer jump anchors!
        final reloaded = (await convRepo.getMessages(conv.id)).last;
        expect(reloaded.citations.length, assistantMsg.citations.length);
        final pdfCitation = reloaded.citations.firstWhere((c) => c.documentId == 'doc-1');
        expect(pdfCitation.fileName, 'gateway.pdf');
        expect(pdfCitation.toNavigationTarget().pageNumber, 2);

        final docxCitation = reloaded.citations.firstWhere((c) => c.documentId == 'doc-2');
        expect(docxCitation.toNavigationTarget().paragraphId, 'p_4');

        // Markdown export includes verified Sources list!
        final exportedMd = RagAgentOrchestrator.exportConversationToMarkdown(
          conversation: conv,
          messages: await convRepo.getMessages(conv.id),
          provider: inAppProvider,
        );
        expect(exportedMd, contains('### Sources'));
        expect(exportedMd, contains('gateway.pdf'));
      },
    );

    test('Document-only mode refuses honestly when indexed evidence is missing and respects per-conversation folder scope', () async {
      final exports = <({String name, String content})>[];
      final orchestrator = await buildOrchestrator(
        scriptedReplies: const ['Should never fabricate answer when zero evidence exists!'],
        savedExports: exports,
      );

      final conv = await convRepo.createConversation(
        title: 'Scoped chat',
        providerId: inAppProvider.id,
        modelId: 'gguf-local-1',
        agentMode: AgentMode.documentOnly,
        retrievalSettings: ConversationRetrievalSettings(folderIds: {opsFolder.id}),
      );

      // "Parquet" only exists in engFolder, NOT opsFolder -> scoped retrieval finds 0 chunks -> honest refusal!
      final events = await orchestrator
          .runTurn(
            AgentTurnRequest(
              conversationId: conv.id,
              userPrompt: 'What do my documents say about Parquet partitions?',
              provider: inAppProvider,
              modelOverride: 'gguf-local-1',
              agentMode: AgentMode.documentOnly,
              retrievalSettings: ConversationRetrievalSettings(folderIds: {opsFolder.id}),
            ),
          )
          .toList();

      final msg = events.whereType<AgentTurnCompletedEvent>().single.assistantMessage;
      expect(msg.content.toLowerCase(), contains('did not find sufficient evidence'));
      expect(msg.citations, isEmpty);
      expect(msg.toolActivities, isNotEmpty);
    });

    test('executes multi-step prompt-based <tool_call> loop and enforces export_summary approval gate', () async {
      final exports = <({String name, String content})>[];
      final orchestrator = await buildOrchestrator(
        scriptedReplies: const [
          '<tool_call>{"name": "export_summary", "arguments": {"title": "Telemetry Report", "content": "Key findings.", "suggested_filename": "telemetry_report.md"}}</tool_call>',
          'The report export was declined as requested.',
          '<tool_call>{"name": "export_summary", "arguments": {"title": "Telemetry Report", "content": "Key findings.", "suggested_filename": "telemetry_report.md"}}</tool_call>',
          'I have saved your Markdown report to telemetry_report.md.',
        ],
        savedExports: exports,
      );

      final conv = await convRepo.createConversation(
        title: 'Export test',
        providerId: inAppProvider.id,
        modelId: 'gguf-local-1',
        agentMode: AgentMode.generalAssistant,
      );

      // 1. User DECLINES export_summary -> zero files written, activity recorded as 'denied'.
      final turn1 = await orchestrator
          .runTurn(
            AgentTurnRequest(
              conversationId: conv.id,
              userPrompt: 'Export a telemetry report to Markdown',
              provider: inAppProvider,
              modelOverride: 'gguf-local-1',
              agentMode: AgentMode.generalAssistant,
            ),
            onToolApprovalRequired: (_, _) async => false,
          )
          .toList();

      expect(exports, isEmpty);
      final msg1 = turn1.whereType<AgentTurnCompletedEvent>().single.assistantMessage;
      expect(msg1.toolActivities.any((a) => a.toolName == 'export_summary' && a.status == 'denied'), isTrue);

      // 2. User APPROVES export_summary -> file written safely, activity recorded as 'completed'.
      final turn2 = await orchestrator
          .runTurn(
            AgentTurnRequest(
              conversationId: conv.id,
              userPrompt: 'Export the telemetry report again',
              provider: inAppProvider,
              modelOverride: 'gguf-local-1',
              agentMode: AgentMode.generalAssistant,
            ),
            onToolApprovalRequired: (def, inv) async {
              expect(def.name, 'export_summary');
              expect(inv.arguments['suggested_filename'], 'telemetry_report.md');
              return true;
            },
          )
          .toList();

      expect(exports, hasLength(1));
      expect(exports.single.name, 'telemetry_report.md');
      final msg2 = turn2.whereType<AgentTurnCompletedEvent>().single.assistantMessage;
      expect(msg2.toolActivities.any((a) => a.toolName == 'export_summary' && a.status == 'completed'), isTrue);
    });
  });
}
