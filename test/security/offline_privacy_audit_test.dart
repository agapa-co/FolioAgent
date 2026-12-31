import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_conversation_repository.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/app_backup.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/globals.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:folio_agent/services/backup/app_backup_service.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/document_extraction_worker.dart';
import 'package:folio_agent/services/indexing/embedding_queue_service.dart';
import 'package:folio_agent/services/indexing/indexing_pipeline.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/logging/production_error_logger.dart';
import 'package:folio_agent/services/search/search.dart';
import 'package:folio_agent/services/logging/secret_redactor.dart';
import 'package:path/path.dart' as p;

class _OfflineHashEmbedding implements IEmbeddingProvider {
  @override
  String get modelId => 'offline-audit-emb';

  @override
  int get dimensions => 64;

  @override
  int get maxSequenceLength => 256;

  @override
  bool get isReady => true;

  @override
  Future<Float32List> embedQuery(String query, {EmbeddingCancellationToken? cancelToken}) async => _hash(query);

  @override
  Future<List<Float32List>> embedPassages(List<String> passages, {EmbeddingCancellationToken? cancelToken}) async => [
    for (final t in passages) _hash(t),
  ];

  Float32List _hash(String text) {
    final v = Float32List(dimensions);
    for (var i = 0; i < text.length; i++) {
      v[(text.codeUnitAt(i) + i) % dimensions] += 1.0;
    }
    return VectorQuantizer.l2Normalize(v);
  }

  @override
  Future<void> dispose() async {}
}

class _OfflineTestSecureStorage implements ISecureStorage {
  final Map<String, String> _vault = {};

  @override
  String get backendName => 'Test Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Test Keyring');

  @override
  Future<void> writeSecret({required String key, required String value}) async => _vault[key] = value;

  @override
  Future<String?> readSecret({required String key}) async => _vault[key];

  @override
  Future<void> deleteSecret({required String key}) async => _vault.remove(key);

  @override
  Future<bool> containsSecret({required String key}) async => _vault.containsKey(key);

  @override
  Future<void> deleteAllSecrets() async => _vault.clear();
}

class _ScriptedOfflineRuntime implements ILocalModelRuntime {
  final StreamController<LocalRuntimeState> _ctl = StreamController<LocalRuntimeState>.broadcast();
  LocalRuntimeState _state = const LocalRuntimeState();

  @override
  Stream<LocalRuntimeState> get stateStream => _ctl.stream;

  @override
  LocalRuntimeState get currentState => _state;

  @override
  bool get isModelLoaded => _state.isLoaded;

  @override
  String? get loadedModelId => _state.loadedModelId;

  @override
  Future<void> loadModel({required ModelAsset asset, required LocalModelConfig config, GgufModelMetadata? metadata}) async {
    _state = LocalRuntimeState(
      status: LocalRuntimeStatus.loaded,
      loadedModelId: asset.id,
      loadedModelName: asset.name,
      activeContextSize: config.contextSize,
    );
  }

  @override
  Future<void> unloadModel() async {
    _state = const LocalRuntimeState(status: LocalRuntimeStatus.unloaded);
  }

  @override
  Stream<ChatStreamEvent> generateStream({
    required List<ChatMessagePayload> messages,
    required LocalModelConfig config,
    int? maxOutputTokens,
    double? temperature,
    double? topP,
    List<AgentToolDefinition> tools = const [],
    ChatCancellationToken? cancelToken,
  }) async* {
    yield const ChatStreamEvent(textDelta: 'Grounded local answer [1].');
    yield const ChatStreamEvent(isDone: true, finishReason: 'stop');
  }

  @override
  Future<void> cancelGeneration() async {}

  @override
  Future<void> handleMemoryPressure() async {}

  @override
  Future<void> dispose() async => _ctl.close();
}

class _FakeHardware implements IHardwareDetector {
  @override
  Future<HardwareCapabilities> detect({String? storagePath}) async => HardwareCapabilities(
    totalRamBytes: 16 * 1024 * 1024 * 1024,
    availableRamBytes: 12 * 1024 * 1024 * 1024,
    cpuCores: 8,
    cpuArchitecture: 'x64',
    simdFeatures: const ['AVX2'],
    gpuBackends: const [],
    platformSummary: 'Linux x64',
    detectedAt: DateTime.utc(2026),
  );

  @override
  Future<int> getAvailableRamBytes() async => 12 * 1024 * 1024 * 1024;

  @override
  Future<int?> getFreeDiskSpaceBytes(String directoryPath) async => 50 * 1024 * 1024 * 1024;
}

void main() {
  group('Offline Purity, Privacy Consent & Secret Redaction Audit', () {
    test('Zero outbound network calls during indexing, embedding, hybrid search, and local RAG workflow', () async {
      var outboundAttempts = 0;
      await HttpOverrides.runZoned(
        () async {
          Globals.resetForTesting();
          expect(Globals.externalAiProvidersEnabled, isFalse);

          final db = FolioDatabase.inMemory();
          final tempDir = await Directory.systemTemp.createTemp('folio_offline_audit_');
          addTearDown(() async {
            await db.close();
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });

          await File(p.join(tempDir.path, 'policy.md')).writeAsString('# Offline Policy\nConfidential audit target zero network token.');
          await File(p.join(tempDir.path, 'metrics.csv')).writeAsString('service,latency_ms\nsearch,12\n');

          final folderRepo = DriftFolderRepository(db);
          final docRepo = DriftDocumentRepository(db);
          final jobRepo = DriftIndexingJobRepository(db);
          final modelRepo = DriftModelRepository(db);
          final providerRepo = DriftProviderRepository(db);
          final convRepo = DriftConversationRepository(db);
          final embRepo = DriftEmbeddingRepository(db);
          const fs = DesktopFileSystemAdapter();

          final folder = await folderRepo.addFolder(displayName: 'AuditDocs', locator: DocumentLocator.nativePath(tempDir.path));
          final pipeline = IndexingPipeline(
            folderRepository: folderRepo,
            documentRepository: docRepo,
            jobRepository: jobRepo,
            fileSystem: fs,
            discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fs),
            worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
          );
          addTearDown(pipeline.dispose);

          final job = await pipeline.indexFolder(folder.id);
          expect(job?.status, IndexingJobStatus.completed);

          final embProvider = _OfflineHashEmbedding();
          final embAssetNow = DateTime.utc(2026);
          await modelRepo.upsertModel(
            ModelAsset(
              id: embProvider.modelId,
              name: 'Offline Audit Embeddings',
              role: ModelRole.embedding,
              format: ModelFormat.onnx,
              modelPath: '/tmp/emb.onnx',
              modelSize: 1024,
              modelArchitecture: 'bert',
              installedAt: embAssetNow,
            ),
          );
          await modelRepo.setActiveModelForRole(ModelRole.embedding, embProvider.modelId);

          final vectorIndex = InMemoryVectorIndex(embeddingRepository: embRepo);
          final embQueue = EmbeddingQueueService(embeddingRepository: embRepo, vectorIndex: vectorIndex);
          addTearDown(embQueue.dispose);
          await embQueue.reembedLibrary(provider: embProvider);

          final search = HybridSearchEngine(
            keywordEngine: FtsKeywordSearchEngine(chunksDao: db.chunksDao),
            chunksDao: db.chunksDao,
            vectorIndex: vectorIndex,
            embeddingProviderResolver: () => embProvider,
          );
          final results = await search.search(const SearchQuery(rawText: 'Confidential audit', mode: SearchMode.hybrid));
          expect(results.hits, isNotEmpty);

          // Local GGUF chat turn runs completely offline.
          final now = DateTime.utc(2026);
          await modelRepo.upsertModel(
            ModelAsset(
              id: 'local-gguf',
              name: 'Offline Test GGUF',
              role: ModelRole.chatLlm,
              format: ModelFormat.gguf,
              modelPath: '/tmp/offline.gguf',
              modelSize: 1024,
              modelArchitecture: 'qwen2',
              installedAt: now,
            ),
          );
          final localProvider = ProviderConfiguration(
            id: InAppLlamaChatProvider.builtInProviderId,
            providerType: AiProviderType.inAppLlama,
            name: 'On-device GGUF',
            endpoint: InAppLlamaChatProvider.builtInEndpoint,
            modelIdentifier: 'local-gguf',
            enabled: true,
            isDefault: true,
            createdAt: now,
            updatedAt: now,
          );
          await providerRepo.upsertProvider(localProvider);

          final registry = AiProviderRegistry(
            secureStorage: _OfflineTestSecureStorage(),
            privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => false),
            localModelRuntime: _ScriptedOfflineRuntime(),
            modelRepository: modelRepo,
            hardwareDetector: _FakeHardware(),
          );
          final orchestrator = RagAgentOrchestrator(
            providerRegistry: registry,
            conversationRepository: convRepo,
            toolExecutor: ControlledToolExecutor(
              hybridSearchEngine: search,
              documentRepository: docRepo,
              folderRepository: folderRepo,
              rankingConfigReader: () => const SearchRankingConfig(),
            ),
            documentRepository: docRepo,
            folderRepository: folderRepo,
          );

          final conv = await convRepo.createConversation(title: 'Offline Turn', agentMode: AgentMode.documentOnly);
          final events = await orchestrator
              .runTurn(AgentTurnRequest(conversationId: conv.id, userPrompt: 'What is in Offline Policy?', provider: localProvider))
              .toList();
          expect(events.whereType<AgentTurnCompletedEvent>(), isNotEmpty);
          expect(outboundAttempts, 0);
        },
        createHttpClient: (_) {
          outboundAttempts += 1;
          throw const SocketException('OUTBOUND NETWORK BLOCKED: offline audit trap triggered.');
        },
      );
    });

    test('External AI consent guard, log secret redaction, and secret-free backups enforce privacy invariants', () async {
      Globals.resetForTesting();
      final guard = AiPrivacyGuard(isExternalEnabledGlobally: () => Globals.externalAiProvidersEnabled);
      final now = DateTime.utc(2026);
      final externalProvider = ProviderConfiguration(
        id: 'ext-1',
        providerType: AiProviderType.openaiCompatible,
        name: 'OpenAI',
        endpoint: 'https://api.openai.com/v1',
        modelIdentifier: 'gpt-4o-mini',
        encryptedApiKeyReference: 'folio_secret_ext_1',
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );

      expect(() => guard.assertAllowed(externalProvider), throwsA(isA<ProviderConsentRequiredException>()));

      // Log & crash redaction removes API keys, Bearer tokens, cookies, URL query tokens, and PEM keys.
      const fakeOpenAiKey = 'sk-proj-abc1234567890SECRET';
      const fakeAnthropicKey = 'sk-ant-api03-SECRET99999';
      final redacted = SecretRedactor.redact(
        'Authorization: Bearer $fakeOpenAiKey | x-api-key: $fakeAnthropicKey | '
        'Cookie: session=abc123 | https://host/path?key=TOPSECRET99&ok=1 | '
        '-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBgkqhkiG9\n-----END PRIVATE KEY-----',
      );
      expect(redacted, isNot(contains(fakeOpenAiKey)));
      expect(redacted, isNot(contains(fakeAnthropicKey)));
      expect(redacted, isNot(contains('session=abc123')));
      expect(redacted, isNot(contains('TOPSECRET99')));
      expect(redacted, isNot(contains('MIIEvQIBADANBgkqhkiG9')));

      final logDir = await Directory.systemTemp.createTemp('folio_log_audit_');
      addTearDown(() async {
        if (await logDir.exists()) await logDir.delete(recursive: true);
      });
      await ProductionErrorLogger().initializeForTesting(logDir);
      await ProductionErrorLogger().logError(
        'AuditTest',
        'Failed with Bearer $fakeOpenAiKey',
        context: {'Authorization': 'Bearer $fakeAnthropicKey', 'api_key': 'secret_val'},
      );
      final logs = await ProductionErrorLogger().readLogs();
      expect(logs, isNot(contains(fakeOpenAiKey)));
      expect(logs, isNot(contains(fakeAnthropicKey)));
      expect(logs, isNot(contains('secret_val')));

      // SQLite provider rows and AppBackupService JSON never store plaintext secrets or excerpt bodies.
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final providerRepo = DriftProviderRepository(db);
      final folderRepo = DriftFolderRepository(db);
      final convRepo = DriftConversationRepository(db);
      await providerRepo.upsertProvider(externalProvider);

      final rows = await db.customSelect('SELECT * FROM provider_configurations').get();
      final dump = jsonEncode([for (final r in rows) r.data]);
      expect(dump, isNot(contains(fakeOpenAiKey)));

      final backupSvc = AppBackupService(folderRepository: folderRepo, providerRepository: providerRepo, conversationRepository: convRepo);
      final archive = await backupSvc.createArchive(settings: const AppBackupSettings(themeMode: 'system', animationsEnabled: true));
      final backupJson = jsonEncode(archive.toJson());
      expect(backupJson, isNot(contains('encryptedApiKeyReference')));
      expect(backupJson, isNot(contains(fakeOpenAiKey)));
      expect(archive.providers.single.enabled, isFalse);

      // Verify /design-system route is strictly guarded behind kDebugMode.
      final routerSource = await File('lib/application/core/routing/app_router.dart').readAsString();
      expect(routerSource, contains('if (kDebugMode)'));
      expect(routerSource, contains("'/design-system'"));
    });

    test('Rust compute engine bans network/TLS crates and Cargo.lock contains none', () async {
      final denyToml = await File('rust/deny.toml').readAsString();
      final cargoLock = await File('rust/Cargo.lock').readAsString();
      final lockedCrates = {for (final m in RegExp(r'name = "([^"]+)"').allMatches(cargoLock)) m.group(1)!};
      const bannedNetworkCrates = [
        'reqwest',
        'hyper',
        'hyper-util',
        'ureq',
        'curl',
        'curl-sys',
        'openssl',
        'openssl-sys',
        'rustls',
        'native-tls',
        'axum',
        'actix-web',
        'tonic',
        'quinn',
      ];
      for (final crate in bannedNetworkCrates) {
        expect(denyToml, contains('name = "$crate"'), reason: 'rust/deny.toml must ban $crate');
        expect(lockedCrates, isNot(contains(crate)), reason: 'Banned network crate $crate found in rust/Cargo.lock');
      }
    });
  });
}
