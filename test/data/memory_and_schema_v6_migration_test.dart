import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_conversation_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_memory_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/app_backup.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:folio_agent/services/backup/app_backup_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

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

class _FakeSummaryChatProvider implements IStreamingResponseProvider {
  final String summaryReply;
  int callCount = 0;

  _FakeSummaryChatProvider(this.summaryReply);

  @override
  String get providerId => 'p1';

  @override
  AiProviderType get providerType => AiProviderType.ollama;

  @override
  String get displayName => 'Local Summary';

  @override
  bool get isExternal => false;

  @override
  Future<ProviderConnectionTestResult> testConnection({ChatCancellationToken? cancelToken}) async =>
      const ProviderConnectionTestResult(isConnected: true, message: 'ok');

  @override
  Future<List<DiscoveredModel>> listModels({ChatCancellationToken? cancelToken}) async => const [];

  @override
  Future<ChatCompletionResponse> complete(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async {
    callCount += 1;
    return ChatCompletionResponse(content: summaryReply, modelId: request.modelId, finishReason: 'stop');
  }

  @override
  Stream<ChatStreamEvent> streamCompletion(ChatCompletionRequest request, {ChatCancellationToken? cancelToken}) async* {
    callCount += 1;
    yield ChatStreamEvent(textDelta: summaryReply);
    yield const ChatStreamEvent(isDone: true, finishReason: 'stop');
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  group('Schema v6 -> v7 migration, per-conversation & cross-conversation memory', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('folio_memory_v6_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('upgrades genuine v6 SQLite database to v7, backfills sequence_number, and preserves messages', () async {
      final dbFile = File(p.join(tempDir.path, 'legacy_v6.sqlite'));
      final v6 = sqlite.sqlite3.open(dbFile.path);
      try {
        v6.execute('''
          CREATE TABLE indexed_folders (
            id TEXT NOT NULL PRIMARY KEY,
            display_name TEXT NOT NULL,
            locator_kind TEXT NOT NULL,
            locator_raw_value TEXT NOT NULL,
            root_tree_uri TEXT,
            access_status TEXT NOT NULL DEFAULT 'accessible',
            is_enabled INTEGER NOT NULL DEFAULT 1,
            created_at INTEGER NOT NULL,
            last_scanned_at INTEGER
          );
        ''');
        v6.execute('''
          CREATE TABLE document_chunks (
            id TEXT NOT NULL PRIMARY KEY,
            document_id TEXT NOT NULL,
            chunk_index INTEGER NOT NULL,
            extracted_text TEXT NOT NULL,
            page_number INTEGER,
            heading TEXT,
            start_offset INTEGER,
            end_offset INTEGER,
            location_metadata TEXT
          );
        ''');
        v6.execute('''
          CREATE TABLE indexed_documents (
            id TEXT NOT NULL PRIMARY KEY,
            folder_id TEXT NOT NULL,
            locator_kind TEXT NOT NULL,
            document_locator TEXT NOT NULL,
            root_tree_uri TEXT,
            relative_path TEXT NOT NULL,
            file_name TEXT NOT NULL,
            mime_type TEXT NOT NULL,
            file_size INTEGER NOT NULL,
            last_modified INTEGER NOT NULL,
            content_hash TEXT,
            extraction_status TEXT NOT NULL DEFAULT 'pending',
            error_message TEXT,
            page_count INTEGER,
            last_indexed_at INTEGER,
            ocr_used INTEGER NOT NULL DEFAULT 0
          );
        ''');
        v6.execute('''
          CREATE TABLE agent_conversations (
            id TEXT NOT NULL PRIMARY KEY,
            title TEXT NOT NULL,
            provider_id TEXT,
            model_id TEXT,
            agent_mode TEXT NOT NULL DEFAULT 'hybrid',
            retrieval_settings_json TEXT,
            context_cleared_at INTEGER,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          );
        ''');
        v6.execute('''
          CREATE TABLE agent_messages (
            id TEXT NOT NULL PRIMARY KEY,
            conversation_id TEXT NOT NULL REFERENCES agent_conversations(id) ON DELETE CASCADE,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            token_count INTEGER,
            tool_activity_json TEXT,
            is_error INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL
          );
        ''');
        v6.execute('''
          CREATE TABLE agent_citations (
            id TEXT NOT NULL PRIMARY KEY,
            message_id TEXT NOT NULL REFERENCES agent_messages(id) ON DELETE CASCADE,
            document_id TEXT NOT NULL,
            chunk_id TEXT,
            citation_order INTEGER NOT NULL
          );
        ''');
        // Insert two messages with the EXACT same epoch second to verify rowid -> sequence_number backfill.
        v6.execute(
          "INSERT INTO agent_conversations (id, title, agent_mode, created_at, updated_at) "
          "VALUES ('c-v6', 'Legacy Chat', 'hybrid', 1750000000, 1750000000);",
        );
        v6.execute(
          "INSERT INTO agent_messages (id, conversation_id, role, content, is_error, created_at) "
          "VALUES ('m1', 'c-v6', 'user', 'First message same second', 0, 1750000000);",
        );
        v6.execute(
          "INSERT INTO agent_messages (id, conversation_id, role, content, is_error, created_at) "
          "VALUES ('m2', 'c-v6', 'assistant', 'Second message same second', 0, 1750000000);",
        );
        v6.execute('PRAGMA user_version = 6;');
      } finally {
        v6.close();
      }

      // Open with FolioDatabase v7.
      final db = FolioDatabase(NativeDatabase(dbFile));
      addTearDown(db.close);

      final versionRow = await db.customSelect('PRAGMA user_version').getSingle();
      expect(versionRow.data.values.first, db.schemaVersion);
      expect(File('${dbFile.path}.v6.bak').existsSync(), isTrue);

      final convRepo = DriftConversationRepository(db);
      final msgs = await convRepo.getMessages('c-v6');
      expect(msgs, hasLength(2));
      expect(msgs[0].id, 'm1');
      expect(msgs[1].id, 'm2');
      expect(msgs[0].sequenceNumber, lessThan(msgs[1].sequenceNumber));

      // Verify agent_memories table is usable immediately after migration.
      final memRepo = DriftMemoryRepository(db);
      final saved = await memRepo.createMemory(
        category: AgentMemoryCategory.fact,
        title: 'User Name',
        content: 'The user prefers to be called Alex.',
      );
      expect(saved.id, isNotEmpty);
      expect((await memRepo.getMemories()).single.content, contains('Alex'));
    });

    test('persists conversation messages & rolling memorySummary across DB reopen and resets on clearContext', () async {
      final dbFile = File(p.join(tempDir.path, 'persist_mem.sqlite'));
      final db1 = FolioDatabase(NativeDatabase(dbFile));
      final convRepo1 = DriftConversationRepository(db1);
      final conv = await convRepo1.createConversation(title: 'Persistent Chat');

      final sameSecond = DateTime.utc(2026, 8, 10, 12, 0, 0);
      await convRepo1.upsertMessage(
        AgentMessage(
          id: 'u1',
          conversationId: conv.id,
          role: ChatMessageRole.user,
          content: 'Remember my codename is Orion.',
          createdAt: sameSecond,
        ),
      );
      await convRepo1.upsertMessage(
        AgentMessage(
          id: 'a1',
          conversationId: conv.id,
          role: ChatMessageRole.assistant,
          content: 'Got it, your codename is Orion.',
          createdAt: sameSecond,
        ),
      );
      await convRepo1.updateConversation(
        conv.copyWith(memorySummary: '- User codename is Orion.', memorySummaryUpdatedAt: sameSecond, memorySummaryUpToSequence: 2),
      );
      await db1.close();

      // Reopen fresh database instance (simulating full app restart).
      final db2 = FolioDatabase(NativeDatabase(dbFile));
      addTearDown(db2.close);
      final convRepo2 = DriftConversationRepository(db2);
      final reloadedConv = await convRepo2.getConversationById(conv.id);
      expect(reloadedConv!.memorySummary, '- User codename is Orion.');
      expect(reloadedConv.memorySummaryUpToSequence, 2);

      final reloadedMsgs = await convRepo2.getMessages(conv.id);
      expect(reloadedMsgs.map((m) => m.id), equals(['u1', 'a1']));
      expect(reloadedMsgs[0].sequenceNumber, lessThan(reloadedMsgs[1].sequenceNumber));

      // Clear context clears rolling summary as well.
      await convRepo2.updateConversation(
        reloadedConv.copyWith(contextClearedAt: sameSecond.add(const Duration(seconds: 10)), clearMemorySummary: true),
      );
      final cleared = await convRepo2.getConversationById(conv.id);
      expect(cleared!.memorySummary, isNull);
      expect(cleared.memorySummaryUpToSequence, isNull);
    });

    test('ContextBudgetManager preserves chronological continuity, guaranteed floor, privacy gate & Document-only filter', () {
      const budgetManager = ContextBudgetManager();
      final now = DateTime.utc(2026, 8, 1);
      final localProvider = ProviderConfiguration(
        id: 'local',
        providerType: AiProviderType.inAppLlama,
        name: 'Local GGUF',
        endpoint: '',
        modelIdentifier: 'qwen-3b',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      final cloudProvider = ProviderConfiguration(
        id: 'cloud',
        providerType: AiProviderType.openaiCompatible,
        name: 'Cloud API',
        endpoint: 'https://api.openai.com/v1',
        modelIdentifier: 'gpt-4o-mini',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );

      // Create history where a recent message is large and an older message is tiny (regression test for Bug #1).
      final history = [
        AgentMessage(id: 'old-tiny', conversationId: 'c1', role: ChatMessageRole.user, content: 'hi', sequenceNumber: 1, createdAt: now),
        AgentMessage(
          id: 'mid-huge',
          conversationId: 'c1',
          role: ChatMessageRole.assistant,
          content: 'Long detailed explanation ' * 160,
          sequenceNumber: 2,
          createdAt: now.add(const Duration(seconds: 1)),
        ),
        AgentMessage(
          id: 'recent-user',
          conversationId: 'c1',
          role: ChatMessageRole.user,
          content: 'Follow-up question about Orion.',
          sequenceNumber: 3,
          createdAt: now.add(const Duration(seconds: 2)),
        ),
      ];

      final heavyEvidence = [
        for (var i = 0; i < 6; i++)
          RetrievedEvidence(
            citationIndex: i + 1,
            chunkId: 'c$i',
            documentId: 'd$i',
            fileName: 'doc_$i.txt',
            folderId: 'f1',
            folderName: 'Docs',
            mimeType: 'text/plain',
            extractedText: 'Dense retrieved passage text ' * 40,
            excerpt: 'Dense retrieved passage text ' * 40,
            anchor: const SourceAnchor(),
            relevanceScore: 0.9 - (i * 0.05),
          ),
      ];

      final memories = [
        AgentMemoryEntry(
          id: 'mem-fact',
          category: AgentMemoryCategory.fact,
          title: 'Role',
          content: 'User is a firmware engineer.',
          enabled: true,
          createdAt: now,
          updatedAt: now,
        ),
        AgentMemoryEntry(
          id: 'mem-inst',
          category: AgentMemoryCategory.instruction,
          title: 'Tone',
          content: 'Always keep answers concise.',
          enabled: true,
          createdAt: now,
          updatedAt: now,
        ),
      ];

      // 1. Small 2048-token window with heavy evidence MUST still preserve recent turn (Bug #2)
      //    and NEVER skip mid-huge to include old-tiny out of order (Bug #1).
      final assembledSmall = budgetManager.assemble(
        mode: AgentMode.hybrid,
        provider: localProvider,
        contextWindowTokens: 2048,
        maxOutputTokens: 512,
        userPrompt: 'What did we just decide?',
        historyMessages: history,
        availableEvidence: heavyEvidence,
        conversationMemorySummary: '- Earlier user introduced project Orion.',
        crossConversationMemories: memories,
        memorySettings: const MemorySettings(enabled: true, shareWithExternalProviders: false),
      );
      final wireHistoryTexts = assembledSmall.wireMessages.where((m) => m.role != ChatMessageRole.system).map((m) => m.content).toList();
      expect(wireHistoryTexts.any((t) => t.contains('Follow-up question about Orion.')), isTrue);
      // If mid-huge was trimmed out, old-tiny MUST ALSO be trimmed out (chronological break, no gaps!).
      if (!wireHistoryTexts.any((t) => t.contains('Long detailed explanation'))) {
        expect(wireHistoryTexts.contains('hi'), isFalse);
        expect(assembledSmall.trimmedOutMessages.map((m) => m.id), containsAll(['old-tiny', 'mid-huge']));
      }
      final systemMsg = assembledSmall.wireMessages.first.content;
      expect(systemMsg, contains('Earlier user introduced project Orion.'));
      expect(systemMsg, contains('firmware engineer'));
      expect(systemMsg, contains('Always keep answers concise.'));

      // 2. Document-only mode injects ONLY instruction memories (excludes fact memories).
      final assembledDocOnly = budgetManager.assemble(
        mode: AgentMode.documentOnly,
        provider: localProvider,
        contextWindowTokens: 4096,
        maxOutputTokens: 512,
        userPrompt: 'Check specs.',
        historyMessages: const [],
        availableEvidence: const [],
        crossConversationMemories: memories,
        memorySettings: const MemorySettings(enabled: true, shareWithExternalProviders: false),
      );
      expect(assembledDocOnly.wireMessages.first.content, contains('Always keep answers concise.'));
      expect(assembledDocOnly.wireMessages.first.content, isNot(contains('firmware engineer')));

      // 3. External cloud provider gets ZERO cross-conversation memories when shareWithExternalProviders is OFF (default).
      final assembledCloudOff = budgetManager.assemble(
        mode: AgentMode.hybrid,
        provider: cloudProvider,
        contextWindowTokens: 8192,
        maxOutputTokens: 512,
        userPrompt: 'Hello',
        historyMessages: const [],
        availableEvidence: const [],
        crossConversationMemories: memories,
        memorySettings: const MemorySettings(enabled: true, shareWithExternalProviders: false),
      );
      expect(assembledCloudOff.wireMessages.first.content, isNot(contains('firmware engineer')));
      expect(assembledCloudOff.wireMessages.first.content, isNot(contains('Always keep answers concise.')));

      // 4. External cloud provider DOES receive memories once explicitly opted in.
      final assembledCloudOn = budgetManager.assemble(
        mode: AgentMode.hybrid,
        provider: cloudProvider,
        contextWindowTokens: 8192,
        maxOutputTokens: 512,
        userPrompt: 'Hello',
        historyMessages: const [],
        availableEvidence: const [],
        crossConversationMemories: memories,
        memorySettings: const MemorySettings(enabled: true, shareWithExternalProviders: true),
      );
      expect(assembledCloudOn.wireMessages.first.content, contains('firmware engineer'));
    });

    test('ConversationMemoryCompactor compacts via LLM and falls back deterministically when runtime is busy', () async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final convRepo = DriftConversationRepository(db);
      final conv = await convRepo.createConversation(title: 'Long Chat');

      final fakeProvider = _FakeSummaryChatProvider('- User builds offline Flutter apps.\n- Target OS: Linux and Windows.');
      final registry = AiProviderRegistry(secureStorage: _MemorySecureStorage())
        ..registerAdapter(
          AiProviderType.ollama,
          ({required config, required secureStorage, required privacyGuard, dioFactory}) => fakeProvider,
        );
      final now = DateTime.utc(2026, 8, 1);
      final providerCfg = ProviderConfiguration(
        id: 'p1',
        providerType: AiProviderType.ollama,
        name: 'Local',
        endpoint: 'http://127.0.0.1:11434',
        modelIdentifier: 'qwen',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );

      final agedMsgs = [
        AgentMessage(
          id: 'm1',
          conversationId: conv.id,
          role: ChatMessageRole.user,
          content: 'I build offline Flutter apps for Linux and Windows.',
          sequenceNumber: 1,
          createdAt: now,
        ),
        AgentMessage(
          id: 'm2',
          conversationId: conv.id,
          role: ChatMessageRole.assistant,
          content: 'Understood, focusing on Linux and Windows offline Flutter.',
          sequenceNumber: 2,
          createdAt: now,
        ),
      ];

      // 1. Busy runtime -> skips LLM and writes deterministic extractive summary.
      final busyCompactor = ConversationMemoryCompactor(
        providerRegistry: registry,
        conversationRepository: convRepo,
        isRuntimeBusy: () => true,
      );
      final fallbackSummary = await busyCompactor.compactNow(
        conversationId: conv.id,
        provider: providerCfg,
        modelId: 'qwen',
        agedOutMessages: agedMsgs,
      );
      expect(fakeProvider.callCount, 0);
      expect(fallbackSummary, contains('offline Flutter apps'));

      // 2. Idle runtime -> uses LLM to produce concise rolling summary and persists it.
      final idleCompactor = ConversationMemoryCompactor(
        providerRegistry: registry,
        conversationRepository: convRepo,
        isRuntimeBusy: () => false,
      );
      final llmSummary = await idleCompactor.compactNow(
        conversationId: conv.id,
        provider: providerCfg,
        modelId: 'qwen',
        agedOutMessages: agedMsgs,
      );
      expect(fakeProvider.callCount, 1);
      expect(llmSummary, contains('Target OS: Linux and Windows.'));
      final updatedConv = await convRepo.getConversationById(conv.id);
      expect(updatedConv!.memorySummary, contains('Target OS: Linux and Windows.'));
      expect(updatedConv.memorySummaryUpToSequence, 2);
    });

    test('AppBackupService exports & restores cross-conversation memories and stays compatible with v1 JSON', () async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final folderRepo = DriftFolderRepository(db);
      final providerRepo = DriftProviderRepository(db);
      final convRepo = DriftConversationRepository(db);
      final memRepo = DriftMemoryRepository(db);

      await memRepo.createMemory(
        category: AgentMemoryCategory.project,
        title: 'FolioAgent',
        content: 'Offline-first document intelligence app.',
      );

      final backupSvc = AppBackupService(
        folderRepository: folderRepo,
        providerRepository: providerRepo,
        conversationRepository: convRepo,
        memoryRepository: memRepo,
      );

      final archive = await backupSvc.createArchive(
        settings: const AppBackupSettings(
          themeMode: 'dark',
          memorySettings: MemorySettings(enabled: true, shareWithExternalProviders: false),
        ),
      );
      expect(archive.memories, hasLength(1));
      final jsonStr = jsonEncode(archive.toJson());

      // Restore into a fresh DB.
      final db2 = FolioDatabase.inMemory();
      addTearDown(db2.close);
      final memRepo2 = DriftMemoryRepository(db2);
      final backupSvc2 = AppBackupService(
        folderRepository: DriftFolderRepository(db2),
        providerRepository: DriftProviderRepository(db2),
        conversationRepository: DriftConversationRepository(db2),
        memoryRepository: memRepo2,
      );

      final parsed = AppBackupArchive.parseJsonString(jsonStr);
      AppBackupSettings? appliedSettings;
      await backupSvc2.restoreArchive(parsed, onApplySettings: (s) async => appliedSettings = s);
      final restoredMems = await memRepo2.getMemories();
      expect(restoredMems, hasLength(1));
      expect(restoredMems.single.title, 'FolioAgent');
      expect(appliedSettings!.memorySettings.enabled, isTrue);
      expect(appliedSettings!.memorySettings.shareWithExternalProviders, isFalse);

      // Legacy v1 JSON without memories / memory settings still parses cleanly.
      const legacyJson =
          '''
      {
        "app": "${AppBackupArchive.expectedAppId}",
        "schemaVersion": 1,
        "exportedAt": "2026-08-01T00:00:00.000Z",
        "settings": {"themeMode": "light", "animationsEnabled": true},
        "folders": [],
        "providers": [],
        "conversations": []
      }
      ''';
      final legacyParsed = AppBackupArchive.parseJsonString(legacyJson);
      expect(legacyParsed.memories, isEmpty);
      expect(legacyParsed.settings.memorySettings.enabled, isTrue);
      expect(legacyParsed.settings.memorySettings.shareWithExternalProviders, isFalse);
    });
  });
}
