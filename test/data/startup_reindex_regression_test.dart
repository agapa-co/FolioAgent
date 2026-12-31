import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/android/android_background_sync.dart';
import 'package:folio_agent/services/platform/desktop/desktop_background_job_runner.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_watcher.dart';

class _SubsecondFakeFileSystem implements IFileSystemAdapter {
  final Map<String, ({FileEntryMetadata meta, List<int> bytes})> files = {};
  int openReadStreamCount = 0;

  void putFile({
    required DocumentLocator locator,
    required String relativePath,
    required String fileName,
    required String content,
    required DateTime lastModified,
    String mimeType = 'text/plain',
  }) {
    final bytes = utf8.encode(content);
    files[locator.rawValue] = (
      meta: FileEntryMetadata(
        locator: locator,
        relativePath: relativePath,
        fileName: fileName,
        mimeType: mimeType,
        fileSize: bytes.length,
        lastModified: lastModified,
      ),
      bytes: bytes,
    );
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
    for (final entry in files.values) {
      yield entry.meta;
    }
  }

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async => files[documentLocator.rawValue]?.meta;

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    openReadStreamCount += 1;
    final record = files[documentLocator.rawValue];
    if (record != null) {
      yield record.bytes;
    }
  }
}

class _RecordingNotificationService implements INotificationService {
  final List<AppNotification> shown = [];

  @override
  String get backendName => 'Test Recorder';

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

class _InMemoryPrefsService extends SharedPreferencesService {
  final Map<String, Object> _store = {};
  final Duration readDelay;

  _InMemoryPrefsService({this.readDelay = const Duration(milliseconds: 20)});

  @override
  Future<void> saveData(String key, String data) async {
    _store[key] = data;
  }

  @override
  Future<String?> getData(String key) async {
    if (readDelay > Duration.zero) {
      await Future<void>.delayed(readDelay);
    }
    return _store[key] as String?;
  }

  @override
  Future<void> saveBool(String key, bool value) async {
    _store[key] = value;
  }

  @override
  Future<bool?> getBool(String key) async {
    if (readDelay > Duration.zero) {
      await Future<void>.delayed(readDelay);
    }
    return _store[key] as bool?;
  }

  @override
  Future<void> removeData(String key) async {
    _store.remove(key);
  }
}

class _SpyBackgroundJobRunner implements IBackgroundJobRunner {
  final List<String> calls = [];
  final List<BackgroundSyncSettings> configuredSettings = [];
  final StreamController<BackgroundRescanTrigger> _triggers = StreamController<BackgroundRescanTrigger>.broadcast();
  final StreamController<String> _cancels = StreamController<String>.broadcast();
  final StreamController<List<BackgroundTaskDescriptor>> _tasks = StreamController<List<BackgroundTaskDescriptor>>.broadcast();
  final Map<String, BackgroundTaskDescriptor> _active = {};

  @override
  Stream<BackgroundRescanTrigger> get rescanTriggers => _triggers.stream;

  @override
  Stream<String> get cancelledTaskIds => _cancels.stream;

  @override
  List<BackgroundTaskDescriptor> get activeTasks => List.unmodifiable(_active.values);

  @override
  Stream<List<BackgroundTaskDescriptor>> get activeTasksStream => _tasks.stream;

  @override
  Future<BackgroundRunnerCapabilities> getCapabilities() async => const BackgroundRunnerCapabilities(
    backendName: 'Spy',
    supportsPeriodicWork: true,
    supportsBatteryConstraints: true,
    supportsForegroundService: true,
  );

  @override
  Future<void> configurePeriodicRescan(BackgroundSyncSettings settings) async {
    calls.add('configure:${settings.rescanInterval.name}');
    configuredSettings.add(settings);
  }

  @override
  Future<void> cancelPeriodicRescan() async {
    calls.add('cancel');
  }

  @override
  Future<void> triggerImmediateRescan({String reason = 'manual'}) async {
    calls.add('trigger:$reason');
  }

  @override
  Future<void> startForegroundTask(BackgroundTaskDescriptor task) async {
    calls.add('startFg:${task.taskId}');
    _active[task.taskId] = task;
    _tasks.add(activeTasks);
  }

  @override
  Future<void> updateForegroundTask(BackgroundTaskDescriptor task) async {
    _active[task.taskId] = task;
    _tasks.add(activeTasks);
  }

  @override
  Future<void> finishForegroundTask(String taskId, {String? completionMessage}) async {
    calls.add('finishFg:$taskId');
    _active.remove(taskId);
    _tasks.add(activeTasks);
  }

  @override
  Future<void> requestTaskCancellation(String taskId) async {
    _cancels.add(taskId);
  }

  @override
  Future<void> dispose() async {
    await _triggers.close();
    await _cancels.close();
    await _tasks.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Startup & rescan no-op re-indexing regressions (all platforms)', () {
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository docRepo;
    late DriftIndexingJobRepository jobRepo;
    late _SubsecondFakeFileSystem fakeFs;
    late FolderDiscoveryService discovery;
    late IndexingPipeline pipeline;
    late _SpyBackgroundJobRunner spyRunner;
    late _RecordingNotificationService notifications;
    late DesktopFileWatcher fileWatcher;
    late LiveLibrarySyncService syncService;

    setUp(() async {
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      docRepo = DriftDocumentRepository(db);
      jobRepo = DriftIndexingJobRepository(db);
      fakeFs = _SubsecondFakeFileSystem();
      discovery = FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fakeFs);
      pipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: docRepo,
        jobRepository: jobRepo,
        fileSystem: fakeFs,
        discoveryService: discovery,
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
        maxConcurrency: 2,
      );
      spyRunner = _SpyBackgroundJobRunner();
      notifications = _RecordingNotificationService();
      fileWatcher = DesktopFileWatcher();
      syncService = LiveLibrarySyncService(
        folderRepository: folderRepo,
        indexingPipeline: pipeline,
        fileWatcher: fileWatcher,
        backgroundRunner: spyRunner,
        notifications: notifications,
        isDesktop: false,
        longOperationThreshold: const Duration(hours: 1),
        longOperationFileThreshold: 2,
      );
    });

    tearDown(() async {
      await syncService.dispose();
      await fileWatcher.dispose();
      await spyRunner.dispose();
      await pipeline.dispose();
      await db.close();
    });

    test('files with sub-second lastModified milliseconds are NOT re-indexed on rescan (Android SAF / NTFS / APFS)', () async {
      final treeUri = DocumentLocator.androidSafTree('content://com.android.externalstorage.documents/tree/primary%3ADocs');
      final folder = await folderRepo.addFolder(displayName: 'Docs', locator: treeUri);

      // Non-zero millisecond timestamps (e.g. .342, .789, .999) that SQLite/Drift truncates to whole seconds.
      for (var i = 0; i < 4; i++) {
        final docUri = DocumentLocator.androidSafDocument(
          'content://com.android.externalstorage.documents/tree/primary%3ADocs/document/primary%3ADocs%2Fdoc_$i.txt',
          rootTreeUri: treeUri.rawValue,
        );
        fakeFs.putFile(
          locator: docUri,
          relativePath: 'doc_$i.txt',
          fileName: 'doc_$i.txt',
          content: 'Document $i offline content.',
          lastModified: DateTime.utc(2026, 6, 15, 12, 30, i, 342 + i * 111),
        );
      }

      // Initial index processes all 4 files.
      final firstJob = await pipeline.indexFolder(folder.id);
      expect(firstJob?.status, IndexingJobStatus.completed);
      expect(fakeFs.openReadStreamCount, 4);

      await syncService.start(
        const BackgroundSyncSettings(liveWatchingEnabled: false, rescanInterval: BackgroundRescanInterval.off, notificationsEnabled: true),
      );
      spyRunner.calls.clear();
      notifications.shown.clear();
      fakeFs.openReadStreamCount = 0;

      final emittedSnapshots = <IndexingPipelineSnapshot>[];
      final sub = pipeline.snapshots.listen(emittedSnapshots.add);
      addTearDown(sub.cancel);

      // Subsequent scan & index with identical files (still carrying .342/.453/.564/.675 ms):
      final scanResult = await discovery.scanFolder(folder.id);
      expect(scanResult.addedFiles, 0);
      expect(scanResult.updatedFiles, 0);
      expect(scanResult.removedFiles, 0);

      final secondJob = await pipeline.indexFolder(folder.id);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(secondJob?.status, IndexingJobStatus.completed);
      expect(fakeFs.openReadStreamCount, 0, reason: 'Unchanged files must not be streamed or re-hashed');
      expect(emittedSnapshots.any((s) => s.isAnyRunning), isFalse, reason: 'No-op scan must never emit running state');
      expect(spyRunner.calls.any((c) => c.startsWith('startFg:')), isFalse, reason: 'No-op scan must not start foreground service');
      expect(notifications.shown, isEmpty, reason: 'No-op scan must not fire completion notifications');

      // Modifying 1 file (advancing mtime by >= 1s) should re-index ONLY that 1 file,
      // and must not trigger the multi-file notification (delta == 1 < threshold 2).
      final editedUri = DocumentLocator.androidSafDocument(
        'content://com.android.externalstorage.documents/tree/primary%3ADocs/document/primary%3ADocs%2Fdoc_1.txt',
        rootTreeUri: treeUri.rawValue,
      );
      fakeFs.putFile(
        locator: editedUri,
        relativePath: 'doc_1.txt',
        fileName: 'doc_1.txt',
        content: 'Document 1 updated content!',
        lastModified: DateTime.utc(2026, 6, 15, 12, 30, 5, 678),
      );

      final thirdJob = await pipeline.indexFolder(folder.id);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(thirdJob?.status, IndexingJobStatus.completed);
      expect(fakeFs.openReadStreamCount, 1, reason: 'Only the single modified file should be read');
      expect(notifications.shown, isEmpty, reason: '1-file incremental edit in a 4-file folder must not spam completion notification');
    });

    test('BackgroundSyncSettingsNotifier.ensureLoaded prevents cancelling WorkManager on startup before settings load', () async {
      final prefs = _InMemoryPrefsService(readDelay: const Duration(milliseconds: 30));
      const persisted = BackgroundSyncSettings(
        liveWatchingEnabled: true,
        rescanInterval: BackgroundRescanInterval.hourly,
        requireCharging: false,
        requireBatteryNotLow: true,
        desktopIndexingConcurrency: 3,
        notificationsEnabled: true,
      );
      await prefs.saveData(BackgroundSyncSettingsNotifier.storageKey, jsonEncode(persisted.toJson()));

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesServiceProvider.overrideWithValue(prefs),
          liveLibrarySyncServiceProvider.overrideWithValue(syncService),
        ],
      );
      addTearDown(container.dispose);

      // Before ensureLoaded finishes, build() has the default value, but ensureLoaded() awaits real persisted settings.
      final loaded = await container.read(backgroundSyncSettingsProvider.notifier).ensureLoaded();
      expect(loaded, persisted);
      expect(container.read(backgroundSyncSettingsProvider), persisted);

      // Starting LiveLibrarySyncService with loaded settings configures periodic rescan ONCE with hourly (never off/cancel).
      await syncService.start(loaded);
      expect(spyRunner.calls, ['configure:hourly']);

      // Re-applying identical settings (e.g. from redundant callback) is a complete no-op.
      await syncService.applySettings(loaded);
      expect(spyRunner.calls, ['configure:hourly']);

      // Changing only notificationsEnabled must NOT reschedule periodic WorkManager work.
      await syncService.applySettings(loaded.copyWith(notificationsEnabled: false));
      expect(spyRunner.calls, ['configure:hourly']);

      // Changing rescanInterval DOES reschedule once.
      await syncService.applySettings(loaded.copyWith(notificationsEnabled: false, rescanInterval: BackgroundRescanInterval.daily));
      expect(spyRunner.calls, ['configure:hourly', 'configure:daily']);
    });

    test('AndroidFileWatcher.watchFolder is idempotent and avoids repeated ContentObserver re-registration', () async {
      const syncChannel = MethodChannel(AndroidSyncChannels.backgroundSync);
      final recordedCalls = <MethodCall>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(syncChannel, (call) async {
        recordedCalls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(syncChannel, null));

      final watcher = AndroidFileWatcher(channel: syncChannel);
      addTearDown(watcher.dispose);

      final folder = IndexedFolder(
        id: 'saf-folder-1',
        displayName: 'Documents',
        locator: DocumentLocator.androidSafTree('content://com.android.externalstorage.documents/tree/primary%3ADocuments'),
        enabled: true,
        createdAt: DateTime.utc(2026, 6, 1),
      );

      await watcher.watchFolder(folder);
      await watcher.watchFolder(folder.copyWith(documentCount: 10));
      await watcher.syncWatchedFolders([folder.copyWith(documentCount: 11)]);

      final registerCalls = recordedCalls.where((c) => c.method == 'registerSafObserver').toList();
      expect(registerCalls, hasLength(1));
    });

    test('DesktopBackgroundJobRunner periodic timer does not fire immediately on startup', () async {
      final desktopRunner = DesktopBackgroundJobRunner(intervalResolver: (_) => const Duration(milliseconds: 120));
      addTearDown(desktopRunner.dispose);

      final triggers = <BackgroundRescanTrigger>[];
      final sub = desktopRunner.rescanTriggers.listen(triggers.add);
      addTearDown(sub.cancel);

      await desktopRunner.configurePeriodicRescan(const BackgroundSyncSettings(rescanInterval: BackgroundRescanInterval.hourly));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(triggers, isEmpty, reason: 'Periodic timer must wait one interval before its first trigger');
    });
  });
}
