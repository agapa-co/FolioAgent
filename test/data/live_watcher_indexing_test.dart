import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_background_job_runner.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_watcher.dart';
import 'package:folio_agent/services/search/search.dart';
import 'package:path/path.dart' as p;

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

Future<void> _waitUntil(Future<bool> Function() predicate, {Duration timeout = const Duration(seconds: 6)}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await predicate()) return;
    await Future<void>.delayed(const Duration(milliseconds: 80));
  }
  throw TimeoutException('Condition not satisfied within $timeout');
}

void main() {
  late FolioDatabase db;
  late DriftFolderRepository folderRepo;
  late DriftDocumentRepository documentRepo;
  late DriftIndexingJobRepository jobRepo;
  late Directory tempDir;
  late DesktopFileSystemAdapter desktopFs;
  late FolderDiscoveryService discovery;
  late IndexingPipeline pipeline;
  late FtsKeywordSearchEngine searchEngine;
  late DesktopFileWatcher fileWatcher;
  late DesktopBackgroundJobRunner backgroundRunner;
  late _RecordingNotificationService notifications;
  late LiveLibrarySyncService syncService;

  setUp(() async {
    db = FolioDatabase.inMemory();
    folderRepo = DriftFolderRepository(db);
    documentRepo = DriftDocumentRepository(db);
    jobRepo = DriftIndexingJobRepository(db);
    tempDir = await Directory.systemTemp.createTemp('folio_live_watch_');
    desktopFs = const DesktopFileSystemAdapter();
    discovery = FolderDiscoveryService(folderRepository: folderRepo, documentRepository: documentRepo, fileSystem: desktopFs);
    pipeline = IndexingPipeline(
      folderRepository: folderRepo,
      documentRepository: documentRepo,
      jobRepository: jobRepo,
      fileSystem: desktopFs,
      discoveryService: discovery,
      worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
      maxConcurrency: 2,
    );
    searchEngine = FtsKeywordSearchEngine(chunksDao: db.chunksDao);
    fileWatcher = DesktopFileWatcher(debounceDuration: const Duration(milliseconds: 120));
    backgroundRunner = DesktopBackgroundJobRunner();
    notifications = _RecordingNotificationService();
    syncService = LiveLibrarySyncService(
      folderRepository: folderRepo,
      indexingPipeline: pipeline,
      fileWatcher: fileWatcher,
      backgroundRunner: backgroundRunner,
      notifications: notifications,
      isDesktop: true,
      longOperationThreshold: const Duration(hours: 1),
      longOperationFileThreshold: 2,
    );
  });

  tearDown(() async {
    await syncService.dispose();
    await fileWatcher.dispose();
    await backgroundRunner.dispose();
    await pipeline.dispose();
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('LiveLibrarySyncService automatically indexes added, modified, renamed & deleted files in real directory', () async {
    await File(p.join(tempDir.path, 'seed.txt')).writeAsString('Initial seed document for live watch testing.');

    final folder = await folderRepo.addFolder(displayName: 'Live Folder', locator: DocumentLocator.nativePath(tempDir.path));
    await pipeline.indexFolder(folder.id);

    await syncService.start(
      const BackgroundSyncSettings(
        liveWatchingEnabled: true,
        rescanInterval: BackgroundRescanInterval.off,
        desktopIndexingConcurrency: 3,
        notificationsEnabled: true,
      ),
    );
    expect(pipeline.maxConcurrency, 3);
    expect(fileWatcher.currentSnapshot.activeWatchCount, 1);

    // 1. Add a new file -> real OS watcher detects & auto-indexes it.
    final createdFile = File(p.join(tempDir.path, 'quarterly_alpha.md'));
    await createdFile.writeAsString('# Alpha Milestone\nUniquePhaseNineCreatedToken appeared in Q3.');

    await _waitUntil(() async {
      final res = await searchEngine.search(const SearchQuery(rawText: 'UniquePhaseNineCreatedToken'));
      return res.hits.any((h) => h.fileName == 'quarterly_alpha.md');
    });

    // 2. Modify the file -> updated token indexed and old token replaced.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await createdFile.writeAsString('# Alpha Milestone Revised\nUniquePhaseNineModifiedToken replaced the draft.');

    await _waitUntil(() async {
      final modified = await searchEngine.search(const SearchQuery(rawText: 'UniquePhaseNineModifiedToken'));
      final stale = await searchEngine.search(const SearchQuery(rawText: 'UniquePhaseNineCreatedToken'));
      return modified.hits.isNotEmpty && stale.hits.isEmpty;
    });

    // 3. Rename the file -> searchable under the new filename while keeping search responsive.
    final renamedPath = p.join(tempDir.path, 'quarterly_beta_renamed.md');
    await createdFile.rename(renamedPath);

    await _waitUntil(() async {
      final res = await searchEngine.search(const SearchQuery(rawText: 'UniquePhaseNineModifiedToken'));
      return res.hits.any((h) => h.fileName == 'quarterly_beta_renamed.md');
    });

    // 4. Delete the file -> removed from index cleanly.
    await File(renamedPath).delete();

    await _waitUntil(() async {
      final res = await searchEngine.search(const SearchQuery(rawText: 'UniquePhaseNineModifiedToken'));
      return res.hits.isEmpty;
    });

    // 5. Multi-file indexing triggers completion notification when threshold is met.
    await File(p.join(tempDir.path, 'batch_one.txt')).writeAsString('Batch notification file one.');
    await File(p.join(tempDir.path, 'batch_two.txt')).writeAsString('Batch notification file two.');
    await pipeline.indexFolder(folder.id, forceFullReindex: true);
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(notifications.shown.any((n) => n.channel == NotificationChannelKind.indexing), isTrue);

    // 6. Disabling live watching tears down active watchers and updates desktop concurrency live.
    await syncService.applySettings(
      const BackgroundSyncSettings(liveWatchingEnabled: false, desktopIndexingConcurrency: 5, notificationsEnabled: false),
    );
    expect(pipeline.maxConcurrency, 5);
    expect(fileWatcher.currentSnapshot.activeWatchCount, 0);
  });
}
