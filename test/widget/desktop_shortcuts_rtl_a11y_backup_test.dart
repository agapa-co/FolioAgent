import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_model_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/app_backup.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/globals.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/services/ai/ai.dart';
import 'package:folio_agent/services/indexing/document_extraction_worker.dart';
import 'package:folio_agent/services/platform/desktop/desktop_drop_service.dart';
import 'package:folio_agent/services/platform/common/portable_mode_service.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/gguf_fixture_builder.dart';

class _NoOpFileWatcher implements IFileWatcher {
  final _batches = StreamController<FileWatchBatch>.broadcast();
  final _warnings = StreamController<FileWatchWarning>.broadcast();
  final _snapshots = StreamController<FileWatchSnapshot>.broadcast();
  FileWatchSnapshot _snapshot = FileWatchSnapshot(updatedAt: DateTime.utc(2026, 9, 1));

  @override
  bool get supportsRealtimeWatching => true;

  @override
  FileWatchSnapshot get currentSnapshot => _snapshot;

  @override
  Stream<FileWatchSnapshot> get snapshots => _snapshots.stream;

  @override
  Stream<FileWatchBatch> get batches => _batches.stream;

  @override
  Stream<FileWatchWarning> get warnings => _warnings.stream;

  void emitInotifyWarning(IndexedFolder folder) {
    final now = DateTime.utc(2026, 9, 1);
    final warning = FileWatchWarning(
      folderId: folder.id,
      folderName: folder.displayName,
      kind: FileWatchWarningKind.inotifyWatchLimitReached,
      message: 'System file-watch limit reached while monitoring "${folder.displayName}".',
      remediationHint: 'Raise fs.inotify.max_user_watches or add exclusions.',
      timestamp: now,
    );
    _snapshot = FileWatchSnapshot(
      folders: {
        folder.id: WatchedFolderState(
          folderId: folder.id,
          folderName: folder.displayName,
          status: FileWatchFolderStatus.degradedManualRescan,
          statusMessage: warning.message,
          updatedAt: now,
        ),
      },
      activeWarnings: [warning],
      updatedAt: now,
    );
    _warnings.add(warning);
    _snapshots.add(_snapshot);
  }

  @override
  Future<void> watchFolder(IndexedFolder folder) async {}

  @override
  Future<void> unwatchFolder(String folderId) async {}

  @override
  Future<void> unwatchAll() async {}

  @override
  Future<void> syncWatchedFolders(List<IndexedFolder> enabledFolders) async {}

  @override
  Future<void> dispose() async {
    await _batches.close();
    await _warnings.close();
    await _snapshots.close();
  }
}

class _NoOpBackgroundRunner implements IBackgroundJobRunner {
  final _triggers = StreamController<BackgroundRescanTrigger>.broadcast();
  final _cancels = StreamController<String>.broadcast();
  final _activeTasksController = StreamController<List<BackgroundTaskDescriptor>>.broadcast();
  final Map<String, BackgroundTaskDescriptor> _active = {};

  @override
  Stream<BackgroundRescanTrigger> get rescanTriggers => _triggers.stream;

  @override
  Stream<String> get cancelledTaskIds => _cancels.stream;

  @override
  List<BackgroundTaskDescriptor> get activeTasks => List.unmodifiable(_active.values);

  @override
  Stream<List<BackgroundTaskDescriptor>> get activeTasksStream => _activeTasksController.stream;

  @override
  Future<BackgroundRunnerCapabilities> getCapabilities() async => const BackgroundRunnerCapabilities(
    backendName: 'Test Runner',
    supportsPeriodicWork: true,
    supportsBatteryConstraints: false,
    supportsForegroundService: false,
  );

  @override
  Future<void> configurePeriodicRescan(BackgroundSyncSettings settings) async {}

  @override
  Future<void> cancelPeriodicRescan() async {}

  @override
  Future<void> triggerImmediateRescan({String reason = 'manual'}) async {}

  @override
  Future<void> startForegroundTask(BackgroundTaskDescriptor task) async {
    _active[task.taskId] = task;
    _activeTasksController.add(activeTasks);
  }

  @override
  Future<void> updateForegroundTask(BackgroundTaskDescriptor task) async {
    _active[task.taskId] = task;
    _activeTasksController.add(activeTasks);
  }

  @override
  Future<void> finishForegroundTask(String taskId, {String? completionMessage}) async {
    if (_active.remove(taskId) != null) {
      _activeTasksController.add(activeTasks);
    }
  }

  @override
  Future<void> requestTaskCancellation(String taskId) async {
    await finishForegroundTask(taskId);
    _cancels.add(taskId);
  }

  @override
  Future<void> dispose() async {
    await _triggers.close();
    await _cancels.close();
    await _activeTasksController.close();
  }
}

class _NoOpNotificationService implements INotificationService {
  @override
  String get backendName => 'Test Notifications';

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

/// Pure in-memory [IFileSystemAdapter] so `testWidgets` (FakeAsync) never
/// deadlocks on real `dart:io` async calls while still supporting dropped
/// folders, live document viewers, and local GGUF imports.
class _TestMemoryFileSystem implements IFileSystemAdapter {
  final Map<String, Uint8List> files = {};
  final Set<String> folders = {};

  void putTextFile(String folderPath, String relativePath, String content) {
    folders.add(folderPath);
    files[p.join(folderPath, relativePath)] = Uint8List.fromList(utf8.encode(content));
  }

  void putBinaryFile(String fullPath, Uint8List bytes) {
    folders.add(p.dirname(fullPath));
    files[fullPath] = bytes;
  }

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async =>
      files.containsKey(documentLocator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing;

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {
    final root = folderLocator.rawValue;
    final matcher = ExclusionMatcher(exclusions);
    for (final entry in files.entries) {
      if (!p.isWithin(root, entry.key)) continue;
      final rel = p.relative(entry.key, from: root);
      if (matcher.isExcluded(rel)) continue;
      yield FileEntryMetadata(
        locator: DocumentLocator.nativePath(entry.key),
        relativePath: rel,
        fileName: p.basename(entry.key),
        mimeType: entry.key.endsWith('.md') ? 'text/markdown' : 'text/plain',
        fileSize: entry.value.length,
        lastModified: DateTime.utc(2026, 9, 1, 10),
      );
    }
  }

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async {
    if (folders.contains(documentLocator.rawValue)) {
      return FileEntryMetadata(
        locator: documentLocator,
        relativePath: p.basename(documentLocator.rawValue),
        fileName: p.basename(documentLocator.rawValue),
        mimeType: 'inode/directory',
        fileSize: 0,
        lastModified: DateTime.utc(2026, 9, 1, 10),
        isDirectory: true,
      );
    }
    final data = files[documentLocator.rawValue];
    if (data == null) return null;
    return FileEntryMetadata(
      locator: documentLocator,
      relativePath: p.basename(documentLocator.rawValue),
      fileName: p.basename(documentLocator.rawValue),
      mimeType: documentLocator.rawValue.endsWith('.md') ? 'text/markdown' : 'application/octet-stream',
      fileSize: data.length,
      lastModified: DateTime.utc(2026, 9, 1, 10),
    );
  }

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    final data = files[documentLocator.rawValue];
    if (data != null) yield data;
  }
}

class _FakeOcrEngine implements IOcrEngine {
  @override
  String get engineName => 'Test Offline OCR';

  @override
  Future<OcrEngineStatus> getStatus() async => const OcrEngineStatus(
    engineName: 'Test Offline OCR',
    isAvailable: true,
    availableLanguages: [OcrLanguagePack(code: 'eng', displayName: 'English', isInstalled: true)],
  );

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async => const [
    OcrLanguagePack(code: 'eng', displayName: 'English', isInstalled: true),
  ];

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async =>
      const OcrResult(fullText: '', blocks: [], engineName: 'Test Offline OCR', languageCode: 'eng', imageWidth: 100, imageHeight: 100);

  @override
  Future<void> dispose() async {}
}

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

class _SpyLocalModelRuntime implements ILocalModelRuntime {
  final StreamController<LocalRuntimeState> _controller = StreamController<LocalRuntimeState>.broadcast();
  LocalRuntimeState _state;
  int memoryPressureCalls = 0;

  _SpyLocalModelRuntime({bool startLoaded = false})
    : _state = startLoaded
          ? const LocalRuntimeState(
              status: LocalRuntimeStatus.loaded,
              loadedModelId: 'gguf-1',
              loadedModelName: 'Qwen Mini Q4',
              activeBackendName: 'CPU',
              activeContextSize: 2048,
            )
          : const LocalRuntimeState();

  @override
  Stream<LocalRuntimeState> get stateStream => _controller.stream;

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
      activeBackendName: 'CPU',
      activeContextSize: config.contextSize,
    );
    _controller.add(_state);
  }

  @override
  Future<void> unloadModel() async {
    _state = const LocalRuntimeState();
    _controller.add(_state);
  }

  @override
  Future<void> handleMemoryPressure() async {
    memoryPressureCalls += 1;
    await unloadModel();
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
    yield const ChatStreamEvent(textDelta: 'Local offline reply.');
    yield const ChatStreamEvent(isDone: true, finishReason: 'stop');
  }

  @override
  Future<void> cancelGeneration() async {}

  @override
  Future<void> dispose() async => _controller.close();
}

void main() {
  late FolioDatabase db;
  late Directory tempDir;
  late Directory droppedDir;
  late Directory modelStorageDir;
  late File droppedGgufFile;
  late _TestMemoryFileSystem memoryFs;
  late GoRouter router;
  late FakeHardwareDetector hardwareDetector;
  late _SpyLocalModelRuntime runtime;
  late _NoOpFileWatcher watcher;
  late _NoOpBackgroundRunner bgRunner;
  late _NoOpNotificationService notifications;
  late DesktopDropService dropService;
  late IndexedFolder seededFolder;
  late IndexedDocument docAlpha;
  late IndexedDocument docBeta;

  Future<void> seedWorkspace() async {
    final now = DateTime.utc(2026, 9, 1, 10);
    final alphaPath = p.join(tempDir.path, 'workspace_notes.md');
    final betaPath = p.join(tempDir.path, 'persian_brief.md');
    const alphaContent = '# Desktop Ergonomics\n\nResizable split panes and Ctrl+K shortcuts make offline lookup fast.';
    const betaContent = '# گزارش سه‌ماهه\n\nاین سند شامل متن فارسی و کلمه Ergonomics برای آزمایش جهت‌دار است.';
    memoryFs.putTextFile(tempDir.path, 'workspace_notes.md', alphaContent);
    memoryFs.putTextFile(tempDir.path, 'persian_brief.md', betaContent);

    final folderRepo = DriftFolderRepository(db);
    final docRepo = DriftDocumentRepository(db);
    seededFolder = await folderRepo.addFolder(displayName: 'Workspace Docs', locator: DocumentLocator.nativePath(tempDir.path));

    docAlpha = IndexedDocument(
      id: 'doc-alpha',
      folderId: seededFolder.id,
      locator: DocumentLocator.nativePath(alphaPath),
      relativePath: 'workspace_notes.md',
      fileName: 'workspace_notes.md',
      mimeType: 'text/markdown',
      fileSize: alphaContent.length,
      lastModified: now,
      extractionStatus: ExtractionStatus.indexed,
      lastIndexedAt: now,
    );
    docBeta = IndexedDocument(
      id: 'doc-beta',
      folderId: seededFolder.id,
      locator: DocumentLocator.nativePath(betaPath),
      relativePath: 'persian_brief.md',
      fileName: 'persian_brief.md',
      mimeType: 'text/markdown',
      fileSize: utf8.encode(betaContent).length,
      lastModified: now,
      extractionStatus: ExtractionStatus.indexed,
      lastIndexedAt: now,
    );
    await docRepo.upsertDocuments([docAlpha, docBeta]);
    await docRepo.replaceDocumentChunks(docAlpha.id, [
      DocumentChunk(
        id: 'chunk-alpha',
        documentId: docAlpha.id,
        chunkIndex: 0,
        extractedText: alphaContent,
        heading: 'Desktop Ergonomics',
        startOffset: 0,
        endOffset: alphaContent.length,
        locationMetadata: '{"lineStart": 1, "lineEnd": 3}',
      ),
    ]);
    await docRepo.replaceDocumentChunks(docBeta.id, [
      DocumentChunk(
        id: 'chunk-beta',
        documentId: docBeta.id,
        chunkIndex: 0,
        extractedText: betaContent,
        heading: 'گزارش سه‌ماهه',
        startOffset: 0,
        endOffset: betaContent.length,
        locationMetadata: '{"lineStart": 1, "lineEnd": 3}',
      ),
    ]);

    // Seed offline GGUF model & provider so AI Assistant opens full workspace.
    await DriftModelRepository(db).upsertModel(
      ModelAsset(
        id: 'gguf-1',
        name: 'Qwen Mini Q4',
        role: ModelRole.chatLlm,
        format: ModelFormat.gguf,
        modelPath: p.join(modelStorageDir.path, 'qwen_mini.gguf'),
        modelSize: 4096,
        modelArchitecture: 'qwen2',
        quantization: 'Q4_K_M',
        installedAt: now,
      ),
    );
    await DriftModelRepository(db).setActiveModelForRole(ModelRole.chatLlm, 'gguf-1');
    await DriftProviderRepository(db).upsertProvider(
      ProviderConfiguration(
        id: InAppLlamaChatProvider.builtInProviderId,
        providerType: AiProviderType.inAppLlama,
        name: 'On-device GGUF',
        endpoint: InAppLlamaChatProvider.builtInEndpoint,
        modelIdentifier: 'gguf-1',
        enabled: true,
        isDefault: true,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Globals.resetForTesting();
    PortableModeService.resetForTesting();
    db = FolioDatabase.inMemory();
    tempDir = await Directory.systemTemp.createTemp('folio_desktop_widget_');
    droppedDir = await Directory.systemTemp.createTemp('folio_desktop_dropped_');
    modelStorageDir = await Directory.systemTemp.createTemp('folio_desktop_models_');
    memoryFs = _TestMemoryFileSystem();
    memoryFs.putTextFile(droppedDir.path, 'dropped.txt', 'Dropped folder document');
    final ggufBytes = Phase7GgufFixtureBuilder.buildGguf(architecture: 'qwen2', name: 'Dropped GGUF');
    droppedGgufFile = File(p.join(tempDir.path, 'dropped_model.gguf'));
    await droppedGgufFile.writeAsBytes(ggufBytes);
    memoryFs.putBinaryFile(droppedGgufFile.path, ggufBytes);
    router = createAppRouter(initialLocation: '/home');
    runtime = _SpyLocalModelRuntime();
    watcher = _NoOpFileWatcher();
    bgRunner = _NoOpBackgroundRunner();
    notifications = _NoOpNotificationService();
    dropService = DesktopDropService(channel: const MethodChannel('test/desktop_drop'));
    hardwareDetector = FakeHardwareDetector(
      HardwareCapabilities(
        totalRamBytes: 16 * 1024 * 1024 * 1024,
        availableRamBytes: 12 * 1024 * 1024 * 1024,
        freeDiskBytes: 64 * 1024 * 1024 * 1024,
        cpuCores: 8,
        cpuArchitecture: 'x64',
        simdFeatures: const ['AVX2'],
        gpuBackends: const [],
        platformSummary: 'Linux x64',
        detectedAt: DateTime.utc(2026, 9, 1),
      ),
    );
    await seedWorkspace();
  });

  tearDown(() async {
    router.dispose();
    await dropService.dispose();
    await watcher.dispose();
    await bgRunner.dispose();
    await notifications.dispose();
    await runtime.dispose();
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
    if (await droppedDir.exists()) await droppedDir.delete(recursive: true);
    if (await modelStorageDir.exists()) await modelStorageDir.delete(recursive: true);
    PortableModeService.resetForTesting();
  });

  Future<void> settle(WidgetTester tester) =>
      tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));

  Future<void> pumpUntil(WidgetTester tester, FutureOr<bool> Function() condition, {int maxAttempts = 40}) async {
    for (var i = 0; i < maxAttempts; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      if (await condition()) break;
    }
    await tester.pump();
  }

  Future<void> pumpApp(
    WidgetTester tester, {
    required Size size,
    required String initialLocation,
    TextDirection textDirection = TextDirection.ltr,
    double textScale = 1.0,
    PortableModeConfig? portableConfig,
    Future<String?> Function({required String suggestedName, required String content})? backupSaver,
    Future<({String fileName, String content})?> Function()? backupPicker,
  }) async {
    router.dispose();
    router = createAppRouter(initialLocation: initialLocation);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    // Use tester.platformDispatcher.textScaleFactorTestValue so ShadApp.router's
    // internal MediaQuery.fromView actually receives the requested textScale (e.g. 2.0x).
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(() {
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          hardwareDetectorProvider.overrideWithValue(hardwareDetector),
          localModelRuntimeProvider.overrideWithValue(runtime),
          secureStorageProvider.overrideWithValue(_FakeSecureStorage()),
          fileSystemAdapterProvider.overrideWithValue(memoryFs),
          ocrEngineProvider.overrideWithValue(_FakeOcrEngine()),
          documentExtractionWorkerProvider.overrideWith(
            (ref) => DocumentExtractionWorker(parserRegistry: ref.watch(parserRegistryProvider), useIsolate: false),
          ),
          fileWatcherProvider.overrideWithValue(watcher),
          backgroundJobRunnerProvider.overrideWithValue(bgRunner),
          notificationServiceProvider.overrideWithValue(notifications),
          desktopDropServiceProvider.overrideWithValue(dropService),
          modelStorageRootProvider.overrideWithValue(() async => modelStorageDir),
          if (portableConfig != null) portableModeConfigProvider.overrideWithValue(portableConfig),
          if (backupSaver != null) backupJsonFileSaverProvider.overrideWithValue(backupSaver),
          if (backupPicker != null) backupJsonFilePickerProvider.overrideWithValue(backupPicker),
        ],
        child: Directionality(
          textDirection: textDirection,
          child: App(routerConfig: router),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('global shortcuts (Ctrl+K, Ctrl+N, Ctrl+1..8), viewer Ctrl+F / Esc, and resizable Search split pane', (tester) async {
    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/home');

    // Ctrl+K focuses Search screen.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(find.byKey(const Key('search_query_input')), findsOneWidget);

    // Search for "Ergonomics" and toggle live split-pane preview.
    await tester.enterText(find.byKey(const Key('search_query_input')), 'Ergonomics');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
    expect(find.text('workspace_notes.md'), findsOneWidget);

    // Enable Search results | Live Document Viewer split pane and preview hit inline.
    await tester.tap(find.byKey(const Key('search_toggle_split_preview')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('search_preview_hit_doc-alpha')));
    await settle(tester);

    expect(find.byKey(const Key('search_split_pane_handle')), findsOneWidget);
    expect(find.textContaining('Resizable split panes'), findsWidgets);

    // Drag the resizable split pane handle cleanly.
    final beforeCenter = tester.getCenter(find.byKey(const Key('search_split_pane_handle')));
    await tester.drag(find.byKey(const Key('search_split_pane_handle')), const Offset(60, 0));
    await settle(tester);
    final afterCenter = tester.getCenter(find.byKey(const Key('search_split_pane_handle')));
    expect(afterCenter.dx, greaterThan(beforeCenter.dx));

    // Right-click search hit opens Ink context menu.
    await tester.tap(find.byKey(const Key('search_group_doc-alpha')), buttons: kSecondaryButton);
    await settle(tester);
    expect(find.text('Copy matching excerpt'), findsOneWidget);
    await tester.tap(find.text('Copy matching excerpt'));
    await settle(tester);

    // Ctrl+N navigates to AI Assistant & shows resizable Conversations | Active Chat split pane.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(find.byKey(const Key('ai_split_pane_handle')), findsOneWidget);

    // Ctrl+4 jumps to Settings, Ctrl+1 jumps back to Search.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.digit4);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.digit4);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(find.text('Appearance'), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(find.byKey(const Key('search_query_input')), findsOneWidget);

    // Open document viewer directly and verify Ctrl+F opens find bar & Esc closes it.
    unawaited(router.push('/viewer/doc-alpha'));
    await settle(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(find.byKey(const Key('viewer_find_input')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byKey(const Key('viewer_find_input')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Documents split-pane inspector, right-click menu, multi-select batch bar & desktop drag-and-drop', (tester) async {
    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/documents');

    // Tapping a row on desktop opens the resizable Documents | File Inspector split pane.
    await tester.tap(find.byKey(const Key('document_row_doc-alpha')));
    await settle(tester);
    expect(find.byKey(const Key('documents_split_pane_handle')), findsOneWidget);
    expect(find.byKey(const ValueKey('document_inspector_doc-alpha')), findsOneWidget);

    // Close inspector via Escape.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byKey(const Key('documents_split_pane_handle')), findsNothing);

    // Right-click a document row -> Ink context menu.
    await tester.tap(find.byKey(const Key('document_row_doc-alpha')), buttons: kSecondaryButton);
    await settle(tester);
    expect(find.text('Select for batch action'), findsOneWidget);
    await tester.tap(find.text('Select for batch action'));
    await settle(tester);

    // Multi-select batch bar appears; select second doc and verify Compare with AI is enabled.
    expect(find.byKey(const Key('documents_batch_bar')), findsOneWidget);
    await tester.tap(find.byKey(const Key('document_row_doc-beta')));
    await settle(tester);
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.byKey(const Key('documents_batch_compare')), findsOneWidget);

    // Desktop drag-and-drop: drop a real directory onto Folders screen.
    router.go('/folders');
    await settle(tester);
    dropService.dispatchDroppedPaths([droppedDir.path]);
    await pumpUntil(tester, () => find.text(p.basename(droppedDir.path)).evaluate().isNotEmpty);
    expect(find.text(p.basename(droppedDir.path)), findsOneWidget);

    // Emit inotify watch-limit warning and verify warning banner renders on Folders screen.
    watcher.emitInotifyWarning(seededFolder);
    await settle(tester);
    expect(find.byKey(const Key('folders_inotify_warning_banner')), findsOneWidget);

    // Desktop drag-and-drop: drop a valid GGUF file onto Models screen.
    router.go('/models');
    await settle(tester);
    dropService.dispatchDroppedPaths([droppedGgufFile.path]);
    await pumpUntil(tester, () => find.textContaining('dropped_model').evaluate().isNotEmpty);
    expect(find.textContaining('dropped_model'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('memory pressure lifecycle hook unloads active local LLM runtime safely', (tester) async {
    runtime = _SpyLocalModelRuntime(startLoaded: true);
    expect(runtime.isModelLoaded, isTrue);

    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/home');

    tester.binding.handleMemoryPressure();
    await tester.pumpAndSettle();

    expect(runtime.memoryPressureCalls, greaterThanOrEqualTo(1));
    expect(runtime.isModelLoaded, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Settings displays background sync, Portable Mode, shortcuts dialog & secret-free Backup/Restore',
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    (tester) async {
      String? exportedJson;
      final sampleBackup = AppBackupArchive(
        exportedAt: DateTime.utc(2026, 9, 1),
        settings: const AppBackupSettings(themeMode: 'dark', animationsEnabled: false),
        folders: [
          FolderBackupEntry(
            displayName: 'Restored Archive',
            locator: DocumentLocator.nativePath(tempDir.path),
            exclusions: const [FolderExclusionBackup(pattern: '*.bak', isDirectory: false)],
          ),
        ],
        providers: const [
          ProviderBackupEntry(
            id: 'restored-cloud',
            providerType: AiProviderType.openaiCompatible,
            name: 'OpenAI Cloud',
            endpoint: 'https://api.openai.com/v1',
            modelIdentifier: 'gpt-4o-mini',
            requiresApiKeyReentry: true,
          ),
        ],
        conversations: [
          ConversationBackupEntry(
            id: 'restored-conv',
            title: 'Restored Chat',
            createdAt: DateTime.utc(2026, 9, 1),
            updatedAt: DateTime.utc(2026, 9, 1),
            messages: [
              MessageBackupEntry(id: 'm1', role: ChatMessageRole.user, content: 'Hello backup', createdAt: DateTime.utc(2026, 9, 1)),
            ],
          ),
        ],
      );

      await pumpApp(
        tester,
        size: const Size(1280, 800),
        initialLocation: '/settings',
        portableConfig: PortableModeConfig(isPortable: true, rootDirectoryPath: tempDir.path, markerSource: 'portable.flag'),
        backupSaver: ({required String suggestedName, required String content}) async {
          exportedJson = content;
          return p.join(tempDir.path, suggestedName);
        },
        backupPicker: () async => (fileName: 'folio-backup.json', content: sampleBackup.toPrettyJson()),
      );

      // General category (selected by default on desktop): Portable Mode badge + shortcuts dialog.
      expect(find.text('Windows Portable Mode'), findsOneWidget);
      expect(find.text('Portable'), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings_keyboard_shortcuts_tile')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('keyboard_shortcuts_dialog')), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Switch to Sync & Power category: live watching + desktop concurrency slider.
      await tester.tap(find.byKey(const Key('settings_category_sync-power')));
      await tester.pumpAndSettle();
      final syncScrollable = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(find.byKey(const Key('settings_live_watching_tile')), 240, scrollable: syncScrollable);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const Key('settings_concurrency_slider')), 240, scrollable: syncScrollable);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_concurrency_slider')), findsOneWidget);

      // Switch to Backup & Diagnostics category: export then restore.
      await tester.tap(find.byKey(const Key('settings_category_backup')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('settings_backup_export_tile')));
      await tester.pumpAndSettle();
      expect(exportedJson, isNotNull);
      expect(exportedJson, contains('"secretsExcluded": true'));

      await tester.tap(find.byKey(const Key('settings_backup_restore_tile')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('restore_backup_confirm_dialog')), findsOneWidget);
      expect(find.textContaining('OpenAI Cloud'), findsOneWidget);

      await tester.tap(find.byKey(const Key('restore_backup_confirm_button')));
      await tester.pumpAndSettle();

      // Excluded API key reminder banner is displayed after restore!
      expect(find.byKey(const Key('settings_backup_reenter_keys_banner')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Full RTL + 2.0x textScale + animationsEnabled=false across all 8 screens with zero overflows', (tester) async {
    SharedPreferences.setMockInitialValues({'theme': 'dark', 'animations_enabled': false});
    const routes = ['/home', '/search', '/documents', '/folders', '/assistant', '/models', '/indexing', '/settings'];

    // Test all 8 screens at desktop width (1280x800) AND compact mobile width (390x844)
    // in RTL with true 2.0x text scaling and animations disabled.
    for (final size in const [Size(1280, 800), Size(390, 844)]) {
      final capturedDetails = <String>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        capturedDetails.add(details.toString());
        prevOnError?.call(details);
      };
      try {
        await pumpApp(tester, size: size, initialLocation: routes.first, textDirection: TextDirection.rtl, textScale: 2.0);
        final firstErr = tester.takeException();
        expect(
          firstErr,
          isNull,
          reason: 'Unexpected layout/overflow exception on ${routes.first} at $size (RTL, 2.0x, dark):\n${capturedDetails.join('\n')}',
        );
        capturedDetails.clear();
        for (final route in routes.skip(1)) {
          router.go(route);
          await settle(tester);
          final err = tester.takeException();
          expect(
            err,
            isNull,
            reason: 'Unexpected layout/overflow exception on $route at $size (RTL, 2.0x, dark):\n${capturedDetails.join('\n')}',
          );
          capturedDetails.clear();
        }
      } finally {
        FlutterError.onError = prevOnError;
      }
    }
  });

  testWidgets('Accessibility guidelines (48x48dp tap targets, labels) and keyboard Tab + Enter/Space activation', (tester) async {
    SharedPreferences.setMockInitialValues({'theme': 'light', 'animations_enabled': false});
    final semanticsHandle = tester.ensureSemantics();

    await pumpApp(tester, size: const Size(390, 844), initialLocation: '/home', textDirection: TextDirection.rtl, textScale: 1.0);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

    // Verify Ink primitives keyboard activation (Tab + Space/Enter) and 48x48 tap targets directly.
    var buttonActivated = false;
    var switchValue = false;
    var checkboxValue = false;
    await tester.pumpWidget(
      ShadTheme(
        data: AppTheme.lightTheme,
        child: Builder(
          builder: (context) => MaterialApp(
            theme: AppTheme.material(context, ThemeData.light()),
            home: Scaffold(
              body: Column(
                children: [
                  ShadButton(key: const Key('a11y_btn'), onPressed: () => buttonActivated = true, child: const Text('Run')),
                  ShadSwitch(
                    key: const Key('a11y_switch'),
                    semanticLabel: 'Live watching',
                    value: switchValue,
                    onChanged: (v) => switchValue = v,
                  ),
                  ShadCheckbox(
                    key: const Key('a11y_checkbox'),
                    semanticLabel: 'Select item',
                    value: checkboxValue,
                    onChanged: (v) => checkboxValue = v,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

    // Keyboard Tab -> Enter activates ShadButton.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(buttonActivated, isTrue);

    // Keyboard Tab -> Space toggles ShadSwitch.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(switchValue, isTrue);

    // Keyboard Tab -> Space toggles ShadCheckbox.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(checkboxValue, isTrue);
    expect(tester.takeException(), isNull);
    semanticsHandle.dispose();
  });
}
