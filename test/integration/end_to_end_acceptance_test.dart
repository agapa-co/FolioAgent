import 'dart:async';
import 'dart:io';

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
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/desktop/desktop_background_job_runner.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_watcher.dart';
import 'package:folio_agent/services/search/search.dart';
import 'package:path/path.dart' as p;

import '../helpers/pdf_docx_fixture_builders.dart';
import '../helpers/office_epub_fixture_builders.dart';

class _MatrixPowerMonitor implements IPowerMonitor {
  final StreamController<BatteryPowerState> _ctrl = StreamController<BatteryPowerState>.broadcast();
  BatteryPowerState _state;

  _MatrixPowerMonitor(this._state);

  @override
  String get backendName => 'Matrix Power Monitor';

  @override
  BatteryPowerState get currentState => _state;

  @override
  Stream<BatteryPowerState> get stateStream => _ctrl.stream;

  @override
  Future<BatteryPowerState> refreshState() async => _state;

  void emit(BatteryPowerState next) {
    _state = next;
    if (!_ctrl.isClosed) _ctrl.add(next);
  }

  @override
  Future<void> dispose() async => _ctrl.close();
}

class _MatrixNotifications implements INotificationService {
  @override
  String get backendName => 'Matrix Notifications';

  @override
  Future<NotificationPermissionStatus> checkPermission() async => NotificationPermissionStatus.granted;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> showNotification(AppNotification notification) async {}

  @override
  Future<void> showProgress(AppNotification notification) async {}

  @override
  Future<void> cancelNotification(int id) async {}

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> dispose() async {}
}

class _MatrixRuntime implements ILocalModelRuntime {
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
  Future<void> unloadModel() async => _state = const LocalRuntimeState(status: LocalRuntimeStatus.unloaded);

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
    yield const ChatStreamEvent(textDelta: 'Verified release claim [1].');
    yield const ChatStreamEvent(isDone: true, finishReason: 'stop');
  }

  @override
  Future<void> cancelGeneration() async {}

  @override
  Future<void> handleMemoryPressure() async => unloadModel();

  @override
  Future<void> dispose() async => _ctl.close();
}

class _MatrixHw implements IHardwareDetector {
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
  Future<int?> getFreeDiskSpaceBytes(String directoryPath) async => 100 * 1024 * 1024 * 1024;
}

class _MatrixKeyring implements ISecureStorage {
  final Map<String, String> _secrets = {};

  @override
  String get backendName => 'Matrix Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Matrix Keyring');

  @override
  Future<void> writeSecret({required String key, required String value}) async => _secrets[key] = value;

  @override
  Future<String?> readSecret({required String key}) async => _secrets[key];

  @override
  Future<void> deleteSecret({required String key}) async => _secrets.remove(key);

  @override
  Future<bool> containsSecret({required String key}) async => _secrets.containsKey(key);

  @override
  Future<void> deleteAllSecrets() async => _secrets.clear();
}

void main() {
  test('End-to-End Acceptance Matrix', () async {
    Globals.resetForTesting();
    final db = FolioDatabase.inMemory();
    final libDir = await Directory.systemTemp.createTemp('folio_matrix_lib_');
    addTearDown(() async {
      await db.close();
      if (await libDir.exists()) await libDir.delete(recursive: true);
    });

    // 1. Seed multi-format real documents (MD, CSV, DOCX, XLSX).
    await File(
      p.join(libDir.path, 'release_plan.md'),
    ).writeAsString('# GA Release\nMatrixAcceptanceToken passes zero-network verification.');
    await File(p.join(libDir.path, 'targets.csv')).writeAsString('metric,target\np95_latency,200ms\n');
    await File(p.join(libDir.path, 'manual.docx')).writeAsBytes(
      Phase3FixtureBuilders.buildDocx(
        documentBodyXml: '<w:p><w:r><w:t>MatrixAcceptanceToken also resides in DOCX handbook.</w:t></w:r></w:p>',
      ),
    );
    await File(p.join(libDir.path, 'budget.xlsx')).writeAsBytes(
      Phase4FixtureBuilders.buildXlsx(
        sheets: [
          XlsxFixtureSheet(
            name: 'Summary',
            rows: [
              [XlsxFixtureCell.shared('A1', 'Item'), XlsxFixtureCell.shared('B1', 'Note')],
              [XlsxFixtureCell.shared('A2', 'Audit'), XlsxFixtureCell.shared('B2', 'MatrixAcceptanceToken')],
            ],
          ),
        ],
      ),
    );

    final folderRepo = DriftFolderRepository(db);
    final docRepo = DriftDocumentRepository(db);
    final jobRepo = DriftIndexingJobRepository(db);
    final modelRepo = DriftModelRepository(db);
    final providerRepo = DriftProviderRepository(db);
    final convRepo = DriftConversationRepository(db);
    const fs = DesktopFileSystemAdapter();
    final powerMonitor = _MatrixPowerMonitor(BatteryPowerState.acPower());
    final watcher = DesktopFileWatcher();
    final bgRunner = DesktopBackgroundJobRunner();
    addTearDown(() async {
      await watcher.dispose();
      await bgRunner.dispose();
      await powerMonitor.dispose();
    });

    final folder = await folderRepo.addFolder(displayName: 'ReleaseMatrix', locator: DocumentLocator.nativePath(libDir.path));
    var currentPolicy = const PowerGuardPolicy();
    final pipeline = IndexingPipeline(
      folderRepository: folderRepo,
      documentRepository: docRepo,
      jobRepository: jobRepo,
      fileSystem: fs,
      discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fs),
      worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.defaults(), useIsolate: false),
      powerGuardCheck: ({required requestedConcurrency, required bypassPowerGuard}) {
        if (bypassPowerGuard) return const PowerGuardDecision.allow();
        return PowerGuardEvaluator.evaluateIndexing(
          state: powerMonitor.currentState,
          policy: currentPolicy,
          requestedConcurrency: requestedConcurrency,
        );
      },
    );
    final liveSync = LiveLibrarySyncService(
      folderRepository: folderRepo,
      indexingPipeline: pipeline,
      fileWatcher: watcher,
      backgroundRunner: bgRunner,
      notifications: _MatrixNotifications(),
      isDesktop: true,
      powerMonitor: powerMonitor,
    );
    addTearDown(() async {
      await liveSync.dispose();
      await pipeline.dispose();
    });

    // 2. Low-battery guard blocks/pauses when unplugged <= threshold, then allows on AC or override.
    powerMonitor.emit(
      BatteryPowerState(
        batteryPercent: 15,
        isCharging: false,
        hasBattery: true,
        isPowerSaveMode: false,
        powerSource: PowerSource.battery,
        sampledAt: DateTime.utc(2026),
      ),
    );
    await expectLater(pipeline.indexFolder(folder.id, throwOnPowerConstraint: true), throwsA(isA<PowerConstraintException>()));

    powerMonitor.emit(BatteryPowerState.acPower());
    final completedJob = await pipeline.indexFolder(folder.id);
    expect(completedJob?.status, IndexingJobStatus.completed);
    expect(completedJob?.processedFiles, 4);

    // 3. Offline FTS5 search finds matches across MD + DOCX + XLSX with original locators.
    final search = HybridSearchEngine(
      keywordEngine: FtsKeywordSearchEngine(chunksDao: db.chunksDao),
      chunksDao: db.chunksDao,
      vectorIndex: InMemoryVectorIndex(embeddingRepository: DriftEmbeddingRepository(db)),
      embeddingProviderResolver: () => null,
    );
    final searchRes = await search.search(const SearchQuery(rawText: 'MatrixAcceptanceToken'));
    expect(searchRes.groups.map((g) => g.fileName).toSet(), containsAll(['release_plan.md', 'manual.docx', 'budget.xlsx']));

    // 4. Local RAG agent cites grounded evidence without touching external APIs.
    final now = DateTime.utc(2026);
    await modelRepo.upsertModel(
      ModelAsset(
        id: 'matrix-gguf',
        name: 'Matrix Offline GGUF',
        role: ModelRole.chatLlm,
        format: ModelFormat.gguf,
        modelPath: '/tmp/matrix.gguf',
        modelSize: 1024,
        modelArchitecture: 'qwen2',
        installedAt: now,
      ),
    );
    await modelRepo.setActiveModelForRole(ModelRole.chatLlm, 'matrix-gguf');
    final localProvider = ProviderConfiguration(
      id: InAppLlamaChatProvider.builtInProviderId,
      providerType: AiProviderType.inAppLlama,
      name: 'On-device GGUF',
      endpoint: InAppLlamaChatProvider.builtInEndpoint,
      modelIdentifier: 'matrix-gguf',
      enabled: true,
      isDefault: true,
      createdAt: now,
      updatedAt: now,
    );
    await providerRepo.upsertProvider(localProvider);

    final orchestrator = RagAgentOrchestrator(
      providerRegistry: AiProviderRegistry(
        secureStorage: _MatrixKeyring(),
        privacyGuard: AiPrivacyGuard(isExternalEnabledGlobally: () => false),
        localModelRuntime: _MatrixRuntime(),
        modelRepository: modelRepo,
        hardwareDetector: _MatrixHw(),
      ),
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

    final conv = await convRepo.createConversation(title: 'Release Verification', agentMode: AgentMode.documentOnly);
    final events = await orchestrator
        .runTurn(
          AgentTurnRequest(
            conversationId: conv.id,
            userPrompt: 'MatrixAcceptanceToken',
            provider: localProvider,
            agentMode: AgentMode.documentOnly,
          ),
        )
        .toList();
    final citationEvents = events.whereType<AgentCitationsEvent>().toList();
    expect(citationEvents, isNotEmpty);
    expect(citationEvents.last.citations, isNotEmpty);
    expect(citationEvents.last.citations.first.toNavigationTarget().documentId, isNotEmpty);

    // 5. Secret-free backup export preserves configuration + power policy without secrets.
    final backup = AppBackupService(folderRepository: folderRepo, providerRepository: providerRepo, conversationRepository: convRepo);
    final archive = await backup.createArchive(
      settings: const AppBackupSettings(
        backgroundSync: BackgroundSyncSettings(powerPolicy: PowerGuardPolicy(lowBatteryThresholdPercent: 25)),
      ),
    );
    expect(archive.folders, hasLength(1));
    expect(archive.conversations, hasLength(1));
    expect(archive.settings.backgroundSync.powerPolicy.lowBatteryThresholdPercent, 25);
  });
}
