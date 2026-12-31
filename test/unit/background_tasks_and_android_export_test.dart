import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/android/android_background_sync.dart';
import 'package:folio_agent/services/platform/desktop/desktop_background_job_runner.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_watcher.dart';
import 'package:folio_agent/services/platform/desktop/desktop_sleep_inhibitor.dart';
import 'package:folio_agent/services/search/search.dart';
import 'package:path/path.dart' as p;

class _FakeFilePicker implements IFilePicker {
  final PickedFile? nextFile;

  _FakeFilePicker(this.nextFile);

  @override
  Future<PickedFile?> pickFile({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle}) async => nextFile;

  @override
  Future<List<PickedFile>> pickFiles({List<FileTypeFilter> allowedTypes = const [], String? dialogTitle}) async =>
      nextFile == null ? const [] : [nextFile!];
}

class _MemoryByteFs implements IFileSystemAdapter {
  final Map<String, Uint8List> files = {};

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async =>
      files.containsKey(documentLocator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing;

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {}

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async => null;

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    final bytes = files[documentLocator.rawValue];
    if (bytes != null) yield bytes;
  }
}

class _FakeSleepProcess implements Process {
  final _exitCompleter = Completer<int>();
  bool killed = false;
  bool stdinClosed = false;
  final _stdinController = StreamController<List<int>>();

  @override
  late final IOSink stdin = _ClosingSink(_stdinController, () => stdinClosed = true);

  @override
  Future<int> get exitCode => _exitCompleter.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    if (!_exitCompleter.isCompleted) {
      _exitCompleter.complete(0);
    }
    return true;
  }

  @override
  int get pid => 4242;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  Stream<List<int>> get stdout => const Stream.empty();
}

class _ClosingSink implements IOSink {
  final StreamController<List<int>> _controller;
  final void Function() _onClose;

  _ClosingSink(this._controller, this._onClose);

  @override
  Encoding encoding = utf8;

  @override
  void add(List<int> data) => _controller.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) => _controller.addError(error, stackTrace);

  @override
  Future addStream(Stream<List<int>> stream) => _controller.addStream(stream);

  @override
  Future close() async {
    _onClose();
    await _controller.close();
  }

  @override
  Future get done => _controller.done;

  @override
  Future flush() async {}

  @override
  void write(Object? object) {}

  @override
  void writeAll(Iterable objects, [String separator = '']) {}

  @override
  void writeCharCode(int charCode) {}

  @override
  void writeln([Object? object = '']) {}
}

class _SequentialSpyEmbeddingProvider implements IEmbeddingProvider {
  @override
  final String modelId = 'spy-embed';

  @override
  final int dimensions = 8;

  @override
  bool isReady = true;

  int activeCalls = 0;
  int maxConcurrentCalls = 0;
  int totalCalls = 0;
  final Duration delay;

  _SequentialSpyEmbeddingProvider({this.delay = const Duration(milliseconds: 20)});

  @override
  int get maxSequenceLength => 256;

  @override
  Future<Float32List> embedQuery(String query, {EmbeddingCancellationToken? cancelToken}) async => Float32List(dimensions);

  @override
  Future<List<Float32List>> embedPassages(List<String> passages, {EmbeddingCancellationToken? cancelToken}) async {
    activeCalls += 1;
    totalCalls += 1;
    if (activeCalls > maxConcurrentCalls) {
      maxConcurrentCalls = activeCalls;
    }
    try {
      await Future<void>.delayed(delay);
      if (cancelToken?.isCancelled ?? false) {
        throw const EmbeddingCancelledException();
      }
      return [
        for (var i = 0; i < passages.length; i++)
          VectorQuantizer.l2NormalizeInPlace(Float32List.fromList([for (var d = 0; d < dimensions; d++) d == 0 ? 1.0 : 0.1])),
      ];
    } finally {
      activeCalls -= 1;
    }
  }

  @override
  Future<void> dispose() async {
    isReady = false;
  }
}

class _RecordingNotificationService implements INotificationService {
  final List<AppNotification> shown = [];

  @override
  String get backendName => 'Test Notifications';

  @override
  Future<NotificationPermissionStatus> checkPermission() async => NotificationPermissionStatus.granted;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> showNotification(AppNotification notification) async {
    shown.add(notification);
  }

  @override
  Future<void> showProgress(AppNotification notification) async {}

  @override
  Future<void> cancelNotification(int id) async {}

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> dispose() async {}
}

class _MutablePowerMonitor implements IPowerMonitor {
  final _controller = StreamController<BatteryPowerState>.broadcast();
  BatteryPowerState _state;

  _MutablePowerMonitor(this._state);

  void emit(BatteryPowerState next) {
    _state = next;
    _controller.add(next);
  }

  @override
  String get backendName => 'Test Mutable Power Monitor';

  @override
  BatteryPowerState get currentState => _state;

  @override
  Future<BatteryPowerState> refreshState() async => _state;

  @override
  Stream<BatteryPowerState> get stateStream => _controller.stream;

  @override
  Future<void> dispose() => _controller.close();
}

class _StreamingTestOrchestrator implements IAgentOrchestrator {
  final Future<void> Function(StreamController<AgentTurnEvent> controller, ChatCancellationToken? token) runBody;

  _StreamingTestOrchestrator(this.runBody);

  @override
  Stream<AgentTurnEvent> runTurn(
    AgentTurnRequest request, {
    ChatCancellationToken? cancelToken,
    ToolApprovalCallback? onToolApprovalRequired,
  }) {
    final controller = StreamController<AgentTurnEvent>();
    unawaited(
      runBody(controller, cancelToken).whenComplete(() {
        if (!controller.isClosed) {
          unawaited(controller.close());
        }
      }),
    );
    return controller.stream;
  }

  @override
  Stream<AgentTurnEvent> regenerateLastResponse({
    required String conversationId,
    required ProviderConfiguration provider,
    String? modelOverride,
    AgentMode? agentMode,
    ChatCancellationToken? cancelToken,
    ToolApprovalCallback? onToolApprovalRequired,
  }) => const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Android & Cross-Platform Backup / Markdown Export Providers', () {
    test(
      'backupJsonFileSaverProvider and markdownFileSaverProvider delegate to localFileExportSaverProvider without getSaveLocation',
      () async {
        final savedCalls = <({String suggestedName, String mimeType, List<String> extensions, String content, Directory tempDir})>[];

        final container = ProviderContainer(
          overrides: [
            localFileExportSaverProvider.overrideWithValue(({
              required File sourceFile,
              required String suggestedName,
              String mimeType = 'application/octet-stream',
              List<String> extensions = const [],
              void Function(int bytesCopied)? onProgress,
            }) async {
              final content = await sourceFile.readAsString(encoding: utf8);
              savedCalls.add((
                suggestedName: suggestedName,
                mimeType: mimeType,
                extensions: extensions,
                content: content,
                tempDir: sourceFile.parent,
              ));
              return 'content://com.android.externalstorage/document/$suggestedName';
            }),
          ],
        );
        addTearDown(container.dispose);

        final backupResult = await container.read(backupJsonFileSaverProvider)(
          suggestedName: 'folio_agent_backup_test.json',
          content: '{"app":"FolioAgent"}',
        );
        expect(backupResult, 'content://com.android.externalstorage/document/folio_agent_backup_test.json');
        expect(savedCalls.last.mimeType, 'application/json');
        expect(savedCalls.last.extensions, ['json']);
        expect(savedCalls.last.content, '{"app":"FolioAgent"}');
        expect(await savedCalls.last.tempDir.exists(), isFalse);

        final mdResult = await container.read(markdownFileSaverProvider)(
          suggestedName: 'summary.md',
          content: '# Grounded Summary\n\nResult [1].',
        );
        expect(mdResult, 'content://com.android.externalstorage/document/summary.md');
        expect(savedCalls.last.mimeType, 'text/markdown');
        expect(savedCalls.last.extensions, ['md']);
        expect(savedCalls.last.content, '# Grounded Summary\n\nResult [1].');
        expect(await savedCalls.last.tempDir.exists(), isFalse);
      },
    );

    test('backupJsonFilePickerProvider streams via filePickerProvider + fileSystemAdapterProvider and rejects invalid UTF-8', () async {
      final fs = _MemoryByteFs();
      const safUri = 'content://com.android.externalstorage.documents/document/backup.json';
      fs.files[safUri] = Uint8List.fromList(utf8.encode('{"app":"FolioAgent","schemaVersion":1}'));

      final container = ProviderContainer(
        overrides: [
          filePickerProvider.overrideWithValue(
            _FakeFilePicker(PickedFile(locator: DocumentLocator.androidSafDocument(safUri), displayName: 'backup.json')),
          ),
          fileSystemAdapterProvider.overrideWithValue(fs),
        ],
      );
      addTearDown(container.dispose);

      final picked = await container.read(backupJsonFilePickerProvider)();
      expect(picked, isNotNull);
      expect(picked!.fileName, 'backup.json');
      expect(picked.content, '{"app":"FolioAgent","schemaVersion":1}');

      // Invalid UTF-8 throws clean UserFacingException.
      fs.files[safUri] = Uint8List.fromList(const [0xFF, 0xFE, 0x00, 0x80]);
      await expectLater(() => container.read(backupJsonFilePickerProvider)(), throwsA(isA<UserFacingException>()));
    });
  });

  group('AndroidBackgroundJobRunner & DesktopSleepInhibitor', () {
    const syncChannel = MethodChannel('test/android_bg_sync_throttled');

    test('throttles rapid progress IPCs, keeps multi-task state accurate, and prompts permission once', () async {
      final calls = <MethodCall>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(syncChannel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(syncChannel, null));

      var permissionCalls = 0;
      final runner = AndroidBackgroundJobRunner(
        channel: syncChannel,
        progressUpdateThrottle: const Duration(milliseconds: 80),
        onFirstForegroundTaskStart: () async {
          permissionCalls += 1;
        },
      );
      addTearDown(runner.dispose);

      final emittedLists = <List<BackgroundTaskDescriptor>>[];
      final sub = runner.activeTasksStream.listen(emittedLists.add);
      addTearDown(sub.cancel);

      await runner.startForegroundTask(
        const BackgroundTaskDescriptor(
          taskId: 'folio_library_indexing',
          kind: BackgroundTaskKind.indexing,
          title: 'Indexing',
          detail: '0/50',
          progress: 0,
          maxProgress: 50,
        ),
      );
      await runner.startForegroundTask(
        const BackgroundTaskDescriptor(
          taskId: 'folio_library_embedding',
          kind: BackgroundTaskKind.embedding,
          title: 'Embedding',
          detail: '0/100',
          progress: 0,
          maxProgress: 100,
        ),
      );
      expect(permissionCalls, 1);
      expect(runner.activeTasks.map((t) => t.taskId), containsAll(['folio_library_indexing', 'folio_library_embedding']));

      // Burst 10 updates immediately; throttling collapses them into one trailing IPC.
      for (var i = 1; i <= 10; i++) {
        await runner.updateForegroundTask(
          BackgroundTaskDescriptor(
            taskId: 'folio_library_indexing',
            kind: BackgroundTaskKind.indexing,
            title: 'Indexing',
            detail: '$i/50',
            progress: i,
            maxProgress: 50,
          ),
        );
      }
      final immediateUpdateCalls = calls.where((c) => c.method == 'updateForegroundTask').length;
      expect(immediateUpdateCalls, lessThan(3));

      await Future<void>.delayed(const Duration(milliseconds: 120));
      final trailingUpdate = calls.where((c) => c.method == 'updateForegroundTask').last;
      expect((trailingUpdate.arguments as Map)['progress'], 10);
      expect((trailingUpdate.arguments as Map)['kind'], 'indexing');

      // Finishing indexing leaves embedding active.
      await runner.finishForegroundTask('folio_library_indexing');
      expect(runner.activeTasks.map((t) => t.taskId), ['folio_library_embedding']);

      // Cancelling embedding from UI monitor clears it and emits cancellation event.
      final cancelled = <String>[];
      final cancelSub = runner.cancelledTaskIds.listen(cancelled.add);
      addTearDown(cancelSub.cancel);
      await runner.requestTaskCancellation('folio_library_embedding');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(cancelled, ['folio_library_embedding']);
      expect(runner.activeTasks, isEmpty);
    });

    test('DesktopSleepInhibitor toggles Windows power assertion and Linux systemd-inhibit cleanly', () async {
      const winChannel = MethodChannel('test/win_power_assertion');
      final winCalls = <bool>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(winChannel, (call) async {
        if (call.method == 'setKeepAwake') {
          winCalls.add((call.arguments as Map)['active'] == true);
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(winChannel, null));

      final winInhibitor = DesktopSleepInhibitor(
        windowsChannel: winChannel,
        isWindowsOverride: true,
        isLinuxOverride: false,
        isTestOverride: false,
      );
      final winRunner = DesktopBackgroundJobRunner(sleepInhibitor: winInhibitor);
      await winRunner.startForegroundTask(
        const BackgroundTaskDescriptor(taskId: 't1', kind: BackgroundTaskKind.indexing, title: 'Indexing', detail: '1/2'),
      );
      await winRunner.startForegroundTask(
        const BackgroundTaskDescriptor(taskId: 't2', kind: BackgroundTaskKind.embedding, title: 'Embedding', detail: '1/2'),
      );
      await winRunner.finishForegroundTask('t1');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(winCalls, [true]); // Still held while t2 runs.

      await winRunner.finishForegroundTask('t2');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(winCalls, [true, false]);
      await winRunner.dispose();

      // Linux systemd-inhibit lifecycle
      final spawned = <_FakeSleepProcess>[];
      final linuxInhibitor = DesktopSleepInhibitor(
        isWindowsOverride: false,
        isLinuxOverride: true,
        isTestOverride: false,
        processStarter: (exe, args) async {
          expect(exe, 'systemd-inhibit');
          expect(args, contains('--what=sleep'));
          final proc = _FakeSleepProcess();
          spawned.add(proc);
          return proc;
        },
      );
      await linuxInhibitor.setKeepAwake(true);
      expect(spawned, hasLength(1));
      expect(spawned.single.killed, isFalse);
      await linuxInhibitor.setKeepAwake(false);
      expect(spawned.single.killed, isTrue);
      expect(spawned.single.stdinClosed, isTrue);
      await linuxInhibitor.dispose();
    });
  });

  group('Serialized Incremental Embedding, LiveLibrarySyncService & AI Task Monitoring', () {
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository documentRepo;
    late DriftIndexingJobRepository jobRepo;
    late DriftEmbeddingRepository embeddingRepo;
    late DriftModelRepository modelRepo;
    late DriftProviderRepository providerRepo;
    late InMemoryVectorIndex vectorIndex;
    late Directory tempDir;

    setUp(() async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      documentRepo = DriftDocumentRepository(db);
      jobRepo = DriftIndexingJobRepository(db);
      embeddingRepo = DriftEmbeddingRepository(db);
      modelRepo = DriftModelRepository(db);
      providerRepo = DriftProviderRepository(db);
      vectorIndex = InMemoryVectorIndex(embeddingRepository: embeddingRepo);
      tempDir = await Directory.systemTemp.createTemp('folio_bg_tasks_unit_');
    });

    tearDown(() async {
      await vectorIndex.clear();
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('EmbeddingQueueService serializes concurrent embedDocumentChunks calls and emits live snapshots', () async {
      final now = DateTime.utc(2026, 12, 1);
      await modelRepo.upsertModel(
        ModelAsset(
          id: 'spy-embed',
          name: 'Spy Model',
          role: ModelRole.embedding,
          format: ModelFormat.onnx,
          modelPath: '/tmp/spy.onnx',
          modelSize: 1024,
          modelArchitecture: 'test',
          embeddingDimensions: 8,
          installedAt: now,
        ),
      );
      final folder = await folderRepo.addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath(tempDir.path));
      final docIds = <String>[];
      for (var i = 0; i < 4; i++) {
        final docId = 'doc-$i';
        docIds.add(docId);
        await documentRepo.upsertDocuments([
          IndexedDocument(
            id: docId,
            folderId: folder.id,
            locator: DocumentLocator.nativePath(p.join(tempDir.path, 'doc_$i.txt')),
            relativePath: 'doc_$i.txt',
            fileName: 'doc_$i.txt',
            mimeType: 'text/plain',
            fileSize: 100,
            lastModified: now,
            extractionStatus: ExtractionStatus.indexed,
          ),
        ]);
        await documentRepo.replaceDocumentChunks(docId, [
          DocumentChunk(
            id: 'chunk-$i-0',
            documentId: docId,
            chunkIndex: 0,
            extractedText: 'Passage $i zero',
            startOffset: 0,
            endOffset: 14,
          ),
          DocumentChunk(
            id: 'chunk-$i-1',
            documentId: docId,
            chunkIndex: 1,
            extractedText: 'Passage $i one',
            startOffset: 15,
            endOffset: 28,
          ),
        ]);
      }

      final provider = _SequentialSpyEmbeddingProvider(delay: const Duration(milliseconds: 15));
      final queue = EmbeddingQueueService(embeddingRepository: embeddingRepo, vectorIndex: vectorIndex, batchSize: 3);
      addTearDown(queue.dispose);

      final snapshots = <EmbeddingQueueSnapshot>[];
      final sub = queue.snapshots.listen(snapshots.add);
      addTearDown(sub.cancel);

      // Fire all 4 post-index hooks concurrently.
      await Future.wait([for (final id in docIds) queue.embedDocumentChunks(documentId: id, provider: provider, modelName: 'Spy Model')]);
      // Allow broadcast stream microtask delivery for the final idle snapshot.
      await Future<void>.delayed(Duration.zero);

      expect(provider.maxConcurrentCalls, 1);
      expect(queue.currentSnapshot.isRunning, isFalse);
      expect(snapshots.any((s) => s.isRunning), isTrue);
      expect(snapshots.any((s) => s.isRunning), isTrue);
      expect(snapshots.last.isRunning, isFalse);
      expect(snapshots.last.embeddedChunks, 8);
      final stats = await embeddingRepo.getCoverageStats(provider.modelId);
      expect(stats.pendingChunks, 0);
      expect(stats.embeddedChunks, 8);
    });

    test('LiveLibrarySyncService monitors embedding foreground task, handles cancel, and auto-resumes after power restore', () async {
      final now = DateTime.utc(2026, 12, 1);
      await modelRepo.upsertModel(
        ModelAsset(
          id: 'spy-embed',
          name: 'Spy Model',
          role: ModelRole.embedding,
          format: ModelFormat.onnx,
          modelPath: '/tmp/spy.onnx',
          modelSize: 1024,
          modelArchitecture: 'test',
          embeddingDimensions: 8,
          installedAt: now,
        ),
      );
      final folder = await folderRepo.addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath(tempDir.path));
      await documentRepo.upsertDocuments([
        IndexedDocument(
          id: 'doc-pwr',
          folderId: folder.id,
          locator: DocumentLocator.nativePath(p.join(tempDir.path, 'pwr.txt')),
          relativePath: 'pwr.txt',
          fileName: 'pwr.txt',
          mimeType: 'text/plain',
          fileSize: 200,
          lastModified: now,
          extractionStatus: ExtractionStatus.indexed,
        ),
      ]);
      await documentRepo.replaceDocumentChunks('doc-pwr', [
        for (var i = 0; i < 6; i++)
          DocumentChunk(
            id: 'c-pwr-$i',
            documentId: 'doc-pwr',
            chunkIndex: i,
            extractedText: 'Chunk $i text',
            startOffset: 0,
            endOffset: 12,
          ),
      ]);

      final powerMonitor = _MutablePowerMonitor(BatteryPowerState.acPower(sampledAt: now));
      var powerGuardBlocked = false;
      final provider = _SequentialSpyEmbeddingProvider(delay: const Duration(milliseconds: 25));
      final queue = EmbeddingQueueService(
        embeddingRepository: embeddingRepo,
        vectorIndex: vectorIndex,
        batchSize: 2,
        powerGuardCheck: ({required bypassPowerGuard}) => powerGuardBlocked
            ? const PowerGuardDecision(action: PowerGuardAction.pauseOrBlock, reason: 'Low battery')
            : const PowerGuardDecision.allow(),
        providerResolver: () => provider,
        activeModelNameResolver: () => 'Spy Model',
      );

      final desktopFs = const DesktopFileSystemAdapter();
      final discovery = FolderDiscoveryService(folderRepository: folderRepo, documentRepository: documentRepo, fileSystem: desktopFs);
      final pipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: documentRepo,
        jobRepository: jobRepo,
        fileSystem: desktopFs,
        discoveryService: discovery,
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
      );
      final watcher = DesktopFileWatcher();
      final bgRunner = DesktopBackgroundJobRunner();
      final notifications = _RecordingNotificationService();

      final syncService = LiveLibrarySyncService(
        folderRepository: folderRepo,
        indexingPipeline: pipeline,
        fileWatcher: watcher,
        backgroundRunner: bgRunner,
        notifications: notifications,
        isDesktop: true,
        powerMonitor: powerMonitor,
        embeddingQueue: queue,
        longOperationThreshold: Duration.zero,
        longOperationFileThreshold: 1,
      );
      addTearDown(() async {
        await syncService.dispose();
        await watcher.dispose();
        await bgRunner.dispose();
        await pipeline.dispose();
        await queue.dispose();
        await powerMonitor.dispose();
      });

      await syncService.start(const BackgroundSyncSettings(liveWatchingEnabled: false, notificationsEnabled: true));

      final runFuture = queue.reembedLibrary(provider: provider, modelName: 'Spy Model');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(bgRunner.activeTasks.any((t) => t.taskId == LiveLibrarySyncService.embeddingForegroundTaskId), isTrue);

      // Trigger low battery while embedding is active -> pauses cleanly.
      powerGuardBlocked = true;
      powerMonitor.emit(BatteryPowerState(hasBattery: true, isCharging: false, batteryPercent: 12, sampledAt: now));
      await runFuture;
      expect(queue.currentSnapshot.isPaused, isTrue);

      // Restore AC power -> syncService automatically resumes embedding to completion & notifies.
      powerGuardBlocked = false;
      powerMonitor.emit(BatteryPowerState.acPower(sampledAt: now));

      final deadline = DateTime.now().add(const Duration(seconds: 4));
      while ((await embeddingRepo.getCoverageStats(provider.modelId)).pendingChunks > 0 && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect((await embeddingRepo.getCoverageStats(provider.modelId)).pendingChunks, 0);
      expect(bgRunner.activeTasks, isEmpty);
      expect(notifications.shown.any((n) => n.channel == NotificationChannelKind.embedding), isTrue);
    });

    test('ChatSessionNotifier tracks AI generation task, cancels from monitor, and notifies only when backgrounded', () async {
      final now = DateTime.utc(2026, 12, 1);
      final provider = ProviderConfiguration(
        id: 'prov-1',
        providerType: AiProviderType.ollama,
        name: 'Local Ollama',
        endpoint: 'http://127.0.0.1:11434',
        modelIdentifier: 'qwen2.5:7b',
        enabled: true,
        isDefault: true,
        createdAt: now,
        updatedAt: now,
      );
      await providerRepo.upsertProvider(provider);

      final bgRunner = DesktopBackgroundJobRunner();
      final notifications = _RecordingNotificationService();
      var sawCancelSignal = false;

      final orchestrator = _StreamingTestOrchestrator((controller, token) async {
        controller.add(const AgentStatusEvent(statusMessage: 'Searching documents...'));
        await Future<void>.delayed(const Duration(milliseconds: 40));
        if (token?.isCancelled ?? false) {
          sawCancelSignal = true;
          controller.add(
            AgentTurnCompletedEvent(
              assistantMessage: AgentMessage(
                id: 'a-cancel',
                conversationId: 'c1',
                role: ChatMessageRole.assistant,
                content: '_Generation stopped._',
                createdAt: DateTime.now().toUtc(),
              ),
              wasCancelled: true,
            ),
          );
          return;
        }
        controller.add(const AgentTextDeltaEvent(textDelta: 'Answer', accumulatedText: 'Answer'));
        controller.add(
          AgentTurnCompletedEvent(
            assistantMessage: AgentMessage(
              id: 'a-ok',
              conversationId: 'c1',
              role: ChatMessageRole.assistant,
              content: 'Answer',
              createdAt: DateTime.now().toUtc(),
            ),
          ),
        );
      });

      final container = ProviderContainer(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          backgroundJobRunnerProvider.overrideWithValue(bgRunner),
          notificationServiceProvider.overrideWithValue(notifications),
          agentOrchestratorProvider.overrideWithValue(orchestrator),
        ],
      );
      addTearDown(container.dispose);

      // 1. Backgrounded completion -> registers task, finishes, and emits OS notification.
      container.read(appInForegroundProvider.notifier).setForeground(false);
      await container.read(chatSessionProvider.notifier).sendMessage(prompt: 'Explain Q2', provider: provider);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bgRunner.activeTasks, isEmpty);
      expect(notifications.shown.where((n) => n.channel == NotificationChannelKind.aiAssistant), hasLength(1));

      // 2. Foreground completion -> no notification, and monitor cancellation stops the turn.
      notifications.shown.clear();
      container.read(appInForegroundProvider.notifier).setForeground(true);
      final turnFuture = container.read(chatSessionProvider.notifier).sendMessage(prompt: 'Long query', provider: provider);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(bgRunner.activeTasks.any((t) => t.taskId == ChatSessionNotifier.aiGenerationForegroundTaskId), isTrue);

      await bgRunner.requestTaskCancellation(ChatSessionNotifier.aiGenerationForegroundTaskId);
      await turnFuture;

      expect(sawCancelSignal, isTrue);
      expect(bgRunner.activeTasks, isEmpty);
      expect(notifications.shown, isEmpty);
    });
  });
}
