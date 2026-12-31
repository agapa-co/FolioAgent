import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_conversation_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/data/repositories/drift_reading_state_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as raw_sqlite;

class _FakeSecureStorage implements ISecureStorage {
  final Map<String, String> store = {};

  @override
  String get backendName => 'Test Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Test Keyring');

  @override
  Future<bool> containsSecret({required String key}) async => store.containsKey(key);

  @override
  Future<void> deleteAllSecrets() async => store.clear();

  @override
  Future<void> deleteSecret({required String key}) async => store.remove(key);

  @override
  Future<String?> readSecret({required String key}) async => store[key];

  @override
  Future<void> writeSecret({required String key, required String value}) async => store[key] = value;
}

class _ScriptedStreamingProvider implements IStreamingResponseProvider {
  @override
  final String providerId;
  @override
  final AiProviderType providerType;
  @override
  final String displayName;
  @override
  final bool isExternal;

  final List<ChatCompletionRequest> capturedRequests = [];
  final List<String> replies;
  int _callCount = 0;

  _ScriptedStreamingProvider({
    required this.providerId,
    required this.providerType,
    required this.displayName,
    required this.isExternal,
    required this.replies,
  });

  @override
  Future<ChatCompletionResponse> complete(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async {
    capturedRequests.add(request);
    final reply = replies[_callCount++ % replies.length];
    return ChatCompletionResponse(
      content: reply,
      modelId: request.modelId,
      usage: const TokenUsage(promptTokens: 25, completionTokens: 15, contextWindowTokens: 8192),
    );
  }

  @override
  Stream<ChatStreamEvent> streamCompletion(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async* {
    capturedRequests.add(request);
    final reply = replies[_callCount++ % replies.length];
    for (final part in reply.split(' ')) {
      yield ChatStreamEvent(textDelta: '$part ');
    }
    yield const ChatStreamEvent(
      isDone: true,
      finishReason: 'stop',
      usage: TokenUsage(promptTokens: 25, completionTokens: 15, contextWindowTokens: 8192),
    );
  }

  @override
  Future<List<DiscoveredModel>> listModels({ChatCancellationToken? cancelToken}) async => const [];

  @override
  Future<ProviderConnectionTestResult> testConnection({ChatCancellationToken? cancelToken}) async =>
      const ProviderConnectionTestResult(isConnected: true, message: 'ok');

  @override
  Future<void> dispose() async {}
}

void main() {
  group('Drift v3 -> v4 migration, provider isolation, and zero plaintext keys in SQLite', () {
    test(
      'upgrades a genuine v3 SQLite database to v4, creates .v3.bak backup, preserves FTS5 & embeddings, enforces FK cascades, and keeps embeddings isolated from chat provider changes',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('folio_v3_v4_mig_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        final dbFile = File(p.join(tempDir.path, 'folio_v3.sqlite'));

        // 1. Construct a genuine Schema v3 database using raw sqlite3.
        final v3 = raw_sqlite.sqlite3.open(dbFile.path);
        try {
          v3.execute('PRAGMA foreign_keys = ON;');
          v3.execute('''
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
            CREATE VIRTUAL TABLE chunks_fts USING fts5(
              extracted_text, heading, id UNINDEXED, document_id UNINDEXED,
              content='document_chunks', content_rowid='rowid', tokenize='unicode61'
            );
            CREATE TRIGGER document_chunks_ai AFTER INSERT ON document_chunks BEGIN
              INSERT INTO chunks_fts(rowid, extracted_text, heading, id, document_id)
              VALUES (new.rowid, new.extracted_text, new.heading, new.id, new.document_id);
            END;
          ''');

          final nowEpoch = DateTime.utc(2026, 5, 1).millisecondsSinceEpoch ~/ 1000;
          v3.execute(
            "INSERT INTO indexed_folders (id, display_name, platform_locator, locator_kind, enabled, created_at) "
            "VALUES ('f1', 'Docs', '/docs', 'nativePath', 1, $nowEpoch);",
          );
          v3.execute(
            "INSERT INTO indexed_documents (id, folder_id, document_locator, locator_kind, relative_path, file_name, mime_type, file_size, last_modified, content_hash, extraction_status) "
            "VALUES ('d1', 'f1', '/docs/spec.md', 'nativePath', 'spec.md', 'spec.md', 'text/markdown', 1024, $nowEpoch, 'hash-v3', 'indexed');",
          );
          v3.execute(
            "INSERT INTO document_chunks (id, document_id, chunk_index, extracted_text, heading) "
            "VALUES ('c1', 'd1', 0, 'Offline embeddings survive chat provider switches without re-embedding.', 'Architecture');",
          );
          v3.execute("INSERT INTO document_reading_states (document_id, page_number, updated_at) VALUES ('d1', 7, $nowEpoch);");
          v3.execute(
            "INSERT INTO model_assets (id, name, model_type, model_format, model_path, model_size, model_architecture, installed_at) "
            "VALUES ('emb-1', 'E5 Small', 'embedding', 'onnx', '/models/e5.onnx', 120000, 'xlm-roberta', $nowEpoch);",
          );
          v3.execute(
            "INSERT INTO document_embeddings (id, chunk_id, embedding_model_id, vector_data, vector_dimensions, quantization, vector_scale, created_at) "
            "VALUES ('e1', 'c1', 'emb-1', ?, 4, 'int8', 0.01, $nowEpoch);",
            [
              Uint8List.fromList([10, 20, 30, 40]),
            ],
          );
          v3.execute('PRAGMA user_version = 3;');
        } finally {
          v3.close();
        }

        // 2. Reopen with FolioDatabase (v4) -> triggers automatic .v3.bak backup & v3 -> v4 upgrade.
        final db = FolioDatabase(NativeDatabase(dbFile));
        final versionRow = await db.customSelect('PRAGMA user_version').getSingle();
        expect(versionRow.data.values.first, db.schemaVersion);

        final backupFile = File('${dbFile.path}.v3.bak');
        expect(db.lastMigrationBackupPath, backupFile.path);
        expect(await backupFile.exists(), isTrue);
        expect(await backupFile.length(), greaterThan(0));

        // Pre-existing FTS5, reading state, model asset, and embeddings all survive.
        expect((await db.chunksDao.searchFts('embeddings')).single.documentId, 'd1');
        expect((await DriftReadingStateRepository(db).getReadingState('d1'))?.pageNumber, 7);
        expect((await DriftModelRepository(db).getModelById('emb-1'))?.name, 'E5 Small');
        final embRepo = DriftEmbeddingRepository(db);
        expect((await embRepo.getCoverageStats('emb-1')).embeddedChunks, 1);

        // 3. Exercise ProviderConfiguration, AgentConversation, AgentMessage, AgentCitation & Provider Isolation.
        final providerRepo = DriftProviderRepository(db);
        final convRepo = DriftConversationRepository(db);
        final secureStorage = _FakeSecureStorage();

        const rawApiSecret = 'sk-never-store-in-sqlite-9876543210';
        final secretRef = ProviderConfiguration.secretReferenceFor('prov-openai');
        await secureStorage.writeSecret(key: secretRef, value: rawApiSecret);

        // Guard rejects raw secrets in encryptedApiKeyReference!
        final now = DateTime.now().toUtc();
        final badProvider = ProviderConfiguration(
          id: 'prov-bad',
          providerType: AiProviderType.openaiCompatible,
          name: 'Bad',
          endpoint: 'https://api.openai.com/v1',
          encryptedApiKeyReference: rawApiSecret,
          modelIdentifier: 'gpt-4o-mini',
          createdAt: now,
          updatedAt: now,
        );
        expect(() => providerRepo.upsertProvider(badProvider), throwsStateError);

        final openaiProvider = ProviderConfiguration(
          id: 'prov-openai',
          providerType: AiProviderType.openaiCompatible,
          name: 'OpenAI',
          endpoint: 'https://api.openai.com/v1',
          encryptedApiKeyReference: secretRef,
          modelIdentifier: 'gpt-4o-mini',
          settings: ProviderSettings(
            consent: ProviderConsentRecord(consentedAt: now, consentedEndpoint: 'https://api.openai.com/v1'),
          ),
          enabled: true,
          isDefault: true,
          createdAt: now,
          updatedAt: now,
        );
        final ollamaProvider = ProviderConfiguration(
          id: 'prov-ollama',
          providerType: AiProviderType.ollama,
          name: 'Local Ollama',
          endpoint: 'http://127.0.0.1:11434',
          modelIdentifier: 'llama3.2',
          enabled: true,
          createdAt: now,
          updatedAt: now,
        );
        await providerRepo.upsertProvider(openaiProvider);
        await providerRepo.upsertProvider(ollamaProvider);

        // Create conversation + message + citation linked to d1 / c1.
        final conv = await convRepo.createConversation(
          title: 'Architecture Review',
          providerId: openaiProvider.id,
          modelId: openaiProvider.modelIdentifier,
          agentMode: AgentMode.hybrid,
        );
        final msg = AgentMessage(
          id: 'm1',
          conversationId: conv.id,
          role: ChatMessageRole.assistant,
          content: 'Embeddings stay isolated from chat provider changes.',
          createdAt: now,
          tokenUsage: const TokenUsage(promptTokens: 10, completionTokens: 20, contextWindowTokens: 8192),
          citations: const [AgentCitation(id: 'cit-1', messageId: 'm1', documentId: 'd1', chunkId: 'c1', citationOrder: 1)],
        );
        await convRepo.upsertMessage(msg);

        final loadedMsgs = await convRepo.getMessages(conv.id);
        expect(loadedMsgs, hasLength(1));
        expect(loadedMsgs.single.citations.single.chunkId, 'c1');
        expect(loadedMsgs.single.tokenUsage?.totalTokens, 30);

        // Global kill-switch disables ONLY external providers (leaves Ollama enabled!).
        final disabledCount = await providerRepo.disableAllExternalProviders();
        expect(disabledCount, 1);
        expect((await providerRepo.getProviderById('prov-openai'))!.enabled, isFalse);
        expect((await providerRepo.getProviderById('prov-ollama'))!.enabled, isTrue);

        // Deleting a provider sets conversation.providerId = null without deleting conversation history.
        await providerRepo.deleteProvider('prov-openai');
        final survivingConv = await convRepo.getConversationById(conv.id);
        expect(survivingConv, isNotNull);
        expect(survivingConv!.providerId, isNull);

        // Provider Isolation: changing/deleting chat providers NEVER invalidates embeddings!
        expect((await embRepo.getCoverageStats('emb-1')).embeddedChunks, 1);

        // Deleting conversation cascades AgentMessages and AgentCitations.
        await convRepo.deleteConversation(conv.id);
        expect(await convRepo.getMessages(conv.id), isEmpty);
        expect(await convRepo.getCitationsForMessage('m1'), isEmpty);

        // Close DB and inspect raw SQLite bytes on disk to prove zero plaintext API secrets.
        await db.close();
        final dbBytes = await dbFile.readAsBytes();
        final dbAscii = latin1.decode(dbBytes, allowInvalid: true);
        expect(dbAscii, isNot(contains(rawApiSecret)));
        final walFile = File('${dbFile.path}-wal');
        if (await walFile.exists()) {
          final walAscii = latin1.decode(await walFile.readAsBytes(), allowInvalid: true);
          expect(walAscii, isNot(contains(rawApiSecret)));
        }
      },
    );
  });

  group('DirectChatOrchestrator context clearing, regenerate, search, and Markdown export', () {
    late FolioDatabase db;
    late DriftConversationRepository convRepo;
    late DriftProviderRepository providerRepo;
    late _FakeSecureStorage secureStorage;

    setUp(() {
      db = FolioDatabase.inMemory();
      convRepo = DriftConversationRepository(db);
      providerRepo = DriftProviderRepository(db);
      secureStorage = _FakeSecureStorage();
    });

    tearDown(() async {
      await db.close();
    });

    test('auto-titles conversation, respects contextClearedAt boundary, regenerates cleanly, and exports Markdown', () async {
      final now = DateTime.now().toUtc();
      final localProvider = ProviderConfiguration(
        id: 'ol-1',
        providerType: AiProviderType.ollama,
        name: 'Local Ollama',
        endpoint: 'http://127.0.0.1:11434',
        modelIdentifier: 'llama3.2',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      await providerRepo.upsertProvider(localProvider);

      final scripted = _ScriptedStreamingProvider(
        providerId: localProvider.id,
        providerType: localProvider.providerType,
        displayName: localProvider.name,
        isExternal: false,
        replies: const ['First answer', 'Regenerated better answer', 'Fresh context answer'],
      );
      final registry = AiProviderRegistry(
        secureStorage: secureStorage,
        privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => false),
      )..registerAdapter(AiProviderType.ollama, ({required config, required secureStorage, required privacyGuard, dioFactory}) => scripted);
      final orchestrator = DirectChatOrchestrator(providerRegistry: registry, conversationRepository: convRepo);

      final conv = await convRepo.createConversation(
        title: 'New conversation',
        providerId: localProvider.id,
        modelId: localProvider.modelIdentifier,
      );

      // 1. First turn auto-titles conversation & streams reply.
      await orchestrator
          .runTurn(AgentTurnRequest(conversationId: conv.id, userPrompt: 'Summarize SQLite WAL checkpoints', provider: localProvider))
          .drain<void>();

      final titled = await convRepo.getConversationById(conv.id);
      expect(titled!.title, 'Summarize SQLite WAL checkpoints');
      final msgs1 = await convRepo.getMessages(conv.id);
      expect(msgs1, hasLength(2));
      expect(msgs1.last.content.trim(), 'First answer');

      // 2. Regenerate replaces the last assistant turn with the second scripted reply.
      await orchestrator.regenerateLastResponse(conversationId: conv.id, provider: localProvider).drain<void>();
      final msgs2 = await convRepo.getMessages(conv.id);
      expect(msgs2, hasLength(2));
      expect(msgs2.last.content.trim(), 'Regenerated better answer');

      // 3. Clear conversation context: earlier messages remain visible in DB but are EXCLUDED from next LLM request!
      final clearMarker = DateTime.now().toUtc().add(const Duration(milliseconds: 5));
      await convRepo.updateConversation(titled.copyWith(contextClearedAt: clearMarker));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      await orchestrator
          .runTurn(AgentTurnRequest(conversationId: conv.id, userPrompt: 'Brand new topic', provider: localProvider))
          .drain<void>();

      expect(scripted.capturedRequests.last.messages, hasLength(1));
      expect(scripted.capturedRequests.last.messages.single.content, 'Brand new topic');

      // 4. Search within conversation & Markdown export.
      final found = await convRepo.searchMessagesInConversation(conv.id, 'Regenerated');
      expect(found, hasLength(1));

      final allMsgs = await convRepo.getMessages(conv.id);
      final md = DirectChatOrchestrator.exportConversationToMarkdown(conversation: titled, messages: allMsgs, provider: localProvider);
      expect(md, contains('# Summarize SQLite WAL checkpoints'));
      expect(md, contains('Local Ollama (Local)'));
      expect(md, contains('Regenerated better answer'));
      expect(md, contains('Fresh context answer'));
    });
  });
}
