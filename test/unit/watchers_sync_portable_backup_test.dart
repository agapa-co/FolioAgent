import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/core/utils/bidi_text.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_conversation_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_provider_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/app_backup.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/backup/app_backup_service.dart';
import 'package:folio_agent/services/platform/android/android_background_sync.dart';
import 'package:folio_agent/services/platform/desktop/desktop_background_job_runner.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_watcher.dart';
import 'package:folio_agent/services/platform/desktop/desktop_notification_service.dart';
import 'package:folio_agent/services/platform/common/portable_mode_service.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DesktopFileWatcher (debouncing, rename correlation, exclusions, inotify ENOSPC)', () {
    test('correlateAndCompactEvents collapses bursts, ignores temp files, and correlates renames/moves', () {
      final t0 = DateTime.utc(2026, 6, 1, 10, 0, 0);

      // 1. Create + rapid modify -> single created event
      final createdBurst = DesktopFileWatcher.correlateAndCompactEvents(
        folderId: 'f1',
        rawEvents: [
          RawFileWatchEvent(kind: FileWatchEventKind.created, path: '/docs/a.md', timestamp: t0),
          RawFileWatchEvent(kind: FileWatchEventKind.modified, path: '/docs/a.md', timestamp: t0.add(const Duration(milliseconds: 50))),
          RawFileWatchEvent(kind: FileWatchEventKind.modified, path: '/docs/a.md', timestamp: t0.add(const Duration(milliseconds: 120))),
        ],
      );
      expect(createdBurst, hasLength(1));
      expect(createdBurst.single.kind, FileWatchEventKind.created);
      expect(createdBurst.single.locator.rawValue, '/docs/a.md');

      // 2. Ephemeral temp file create + delete -> completely ignored
      final tempBurst = DesktopFileWatcher.correlateAndCompactEvents(
        folderId: 'f1',
        rawEvents: [
          RawFileWatchEvent(kind: FileWatchEventKind.created, path: '/docs/.save.swp', timestamp: t0),
          RawFileWatchEvent(kind: FileWatchEventKind.deleted, path: '/docs/.save.swp', timestamp: t0.add(const Duration(milliseconds: 20))),
        ],
      );
      expect(tempBurst, isEmpty);

      // 3. Atomic editor save (delete + create same path) -> modified
      final atomicSave = DesktopFileWatcher.correlateAndCompactEvents(
        folderId: 'f1',
        rawEvents: [
          RawFileWatchEvent(kind: FileWatchEventKind.deleted, path: '/docs/report.txt', timestamp: t0),
          RawFileWatchEvent(
            kind: FileWatchEventKind.created,
            path: '/docs/report.txt',
            timestamp: t0.add(const Duration(milliseconds: 10)),
          ),
        ],
      );
      expect(atomicSave, hasLength(1));
      expect(atomicSave.single.kind, FileWatchEventKind.modified);

      // 4. Cross-directory move (delete + create same filename in new subdir) -> moved
      final crossDirMove = DesktopFileWatcher.correlateAndCompactEvents(
        folderId: 'f1',
        rawEvents: [
          RawFileWatchEvent(kind: FileWatchEventKind.deleted, path: '/docs/inbox/budget.csv', timestamp: t0),
          RawFileWatchEvent(
            kind: FileWatchEventKind.created,
            path: '/docs/archive/budget.csv',
            timestamp: t0.add(const Duration(milliseconds: 25)),
          ),
        ],
      );
      expect(crossDirMove, hasLength(1));
      expect(crossDirMove.single.kind, FileWatchEventKind.moved);
      expect(crossDirMove.single.previousLocator?.rawValue, '/docs/inbox/budget.csv');
      expect(crossDirMove.single.locator.rawValue, '/docs/archive/budget.csv');

      // 5. Same-directory rename (single delete + single create same extension) -> moved
      final rename = DesktopFileWatcher.correlateAndCompactEvents(
        folderId: 'f1',
        rawEvents: [
          RawFileWatchEvent(kind: FileWatchEventKind.deleted, path: '/docs/draft.md', timestamp: t0),
          RawFileWatchEvent(kind: FileWatchEventKind.created, path: '/docs/final.md', timestamp: t0.add(const Duration(milliseconds: 30))),
        ],
      );
      expect(rename, hasLength(1));
      expect(rename.single.kind, FileWatchEventKind.moved);
      expect(rename.single.previousLocator?.rawValue, '/docs/draft.md');
      expect(rename.single.locator.rawValue, '/docs/final.md');
    });

    test('debounces real filesystem bursts, respects ExclusionMatcher, and correlates moves', () async {
      final dir = await Directory.systemTemp.createTemp('folio_watcher_unit_');
      final gitDir = Directory(p.join(dir.path, '.git'));
      await gitDir.create(recursive: true);
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final watcher = DesktopFileWatcher(debounceDuration: const Duration(milliseconds: 120));
      addTearDown(watcher.dispose);

      final createdAt = DateTime.utc(2026, 6, 1);
      final folder = IndexedFolder(
        id: 'folder-1',
        displayName: 'Workspace',
        locator: DocumentLocator.nativePath(dir.path),
        enabled: true,
        exclusions: [
          FolderExclusion(id: 'ex-1', folderId: 'folder-1', pattern: '.git', isDirectory: true, createdAt: createdAt),
          FolderExclusion(id: 'ex-2', folderId: 'folder-1', pattern: '*.tmp', isDirectory: false, createdAt: createdAt),
        ],
        createdAt: createdAt,
      );

      final batches = <FileWatchBatch>[];
      final sub = watcher.batches.listen(batches.add);
      addTearDown(sub.cancel);

      await watcher.watchFolder(folder);
      expect(watcher.currentSnapshot.activeWatchCount, 1);

      // Excluded events must be dropped silently.
      await File(p.join(gitDir.path, 'HEAD')).writeAsString('ref: refs/heads/main');
      await File(p.join(dir.path, 'scratch.tmp')).writeAsString('ignored temp');

      // Rapid burst writes to a non-excluded file must coalesce into a single event.
      final noteFile = File(p.join(dir.path, 'notes.md'));
      await noteFile.writeAsString('v1');
      await noteFile.writeAsString('v2');
      await noteFile.writeAsString('v3');

      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (batches.isEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      expect(batches, isNotEmpty);
      final allEvents = [for (final b in batches) ...b.events];
      expect(allEvents.any((e) => e.locator.rawValue.contains('.git')), isFalse);
      expect(allEvents.any((e) => e.locator.rawValue.endsWith('.tmp')), isFalse);
      expect(allEvents.any((e) => e.locator.rawValue == noteFile.path), isTrue);
    });

    test('detects Linux inotify ENOSPC watch-limit exhaustion and emits actionable warning', () async {
      final dir = await Directory.systemTemp.createTemp('folio_watcher_enospc_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final watcher = DesktopFileWatcher(
        debounceDuration: const Duration(milliseconds: 40),
        watchStreamFactory: (_, {required bool recursive}) {
          throw FileSystemException('Failed to watch path', dir.path, const OSError('No space left on device', 28));
        },
      );
      addTearDown(watcher.dispose);

      final warnings = <FileWatchWarning>[];
      final sub = watcher.warnings.listen(warnings.add);
      addTearDown(sub.cancel);

      final folder = IndexedFolder(
        id: 'folder-big',
        displayName: 'Monorepo',
        locator: DocumentLocator.nativePath(dir.path),
        enabled: true,
        createdAt: DateTime.utc(2026, 6, 1),
      );

      await watcher.watchFolder(folder);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(warnings, hasLength(1));
      expect(warnings.single.kind, FileWatchWarningKind.inotifyWatchLimitReached);
      expect(warnings.single.remediationHint, contains('sysctl'));
      expect(watcher.currentSnapshot.hasWatchLimitWarning, isTrue);
      expect(watcher.currentSnapshot.folders['folder-big']?.status, FileWatchFolderStatus.degradedManualRescan);
    });
  });

  group('DesktopBackgroundJobRunner & DesktopNotificationService', () {
    test('schedules periodic rescans, cancels cleanly, and tracks foreground task descriptors', () async {
      final runner = DesktopBackgroundJobRunner(intervalResolver: (_) => const Duration(milliseconds: 40));
      addTearDown(runner.dispose);

      final triggers = <BackgroundRescanTrigger>[];
      final sub = runner.rescanTriggers.listen(triggers.add);
      addTearDown(sub.cancel);

      await runner.configurePeriodicRescan(const BackgroundSyncSettings(rescanInterval: BackgroundRescanInterval.every6Hours));
      expect(runner.isPeriodicScheduled, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(triggers.length, greaterThanOrEqualTo(2));

      await runner.cancelPeriodicRescan();
      expect(runner.isPeriodicScheduled, isFalse);
      final countAfterCancel = triggers.length;
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(triggers.length, countAfterCancel);

      await runner.startForegroundTask(
        const BackgroundTaskDescriptor(
          taskId: 'job-1',
          kind: BackgroundTaskKind.indexing,
          title: 'Indexing',
          detail: '1/10',
          progress: 1,
          maxProgress: 10,
        ),
      );
      expect(runner.activeTasksById.containsKey('job-1'), isTrue);
      expect(runner.activeTasks, hasLength(1));
      await runner.finishForegroundTask('job-1');
      expect(runner.activeTasks, isEmpty);
    });

    test('DesktopNotificationService builds safe Linux notify-send args and XML-escaped Windows Toasts', () async {
      final linuxCalls = <(String, List<String>)>[];
      final linuxNotif = DesktopNotificationService(
        isLinuxOverride: true,
        isWindowsOverride: false,
        iconPathOverride: '/opt/folio_agent/data/flutter_assets/assets/logos/folio_notification_icon.png',
        processRunner: (exe, args) async {
          linuxCalls.add((exe, args));
          return ProcessResult(0, 0, '/usr/bin/notify-send', '');
        },
      );

      expect(await linuxNotif.checkPermission(), NotificationPermissionStatus.granted);
      await linuxNotif.showNotification(
        const AppNotification(
          id: 1,
          channel: NotificationChannelKind.watcherWarnings,
          title: 'Watch limit reached',
          body: 'Raise fs.inotify.max_user_watches',
        ),
      );
      expect(linuxCalls.last.$1, 'notify-send');
      expect(linuxCalls.last.$2, contains('--app-name=FolioAgent'));
      expect(linuxCalls.last.$2, contains('--icon=/opt/folio_agent/data/flutter_assets/assets/logos/folio_notification_icon.png'));
      expect(linuxCalls.last.$2, contains('--urgency=normal'));
      expect(linuxCalls.last.$2, contains('--category=device.error'));
      expect(linuxCalls.last.$2, contains('--hint=string:desktop-entry:dev.agapa.folioagent'));

      final winCalls = <(String, List<String>)>[];
      final winNotif = DesktopNotificationService(
        isLinuxOverride: false,
        isWindowsOverride: true,
        iconPathOverride: '/app/folio_notification_icon.png',
        processRunner: (exe, args) async {
          winCalls.add((exe, args));
          return ProcessResult(0, 0, '', '');
        },
      );
      await winNotif.showNotification(
        const AppNotification(
          id: 2,
          channel: NotificationChannelKind.indexing,
          title: 'Done <script> & "test"',
          body: "O'Brien's files ready",
        ),
      );
      expect(winCalls.single.$1, 'powershell');
      final script = winCalls.single.$2.last;
      expect(script, contains('appLogoOverride'));
      expect(script, contains('placement="attribution"'));
      expect(script, contains('&lt;script&gt;'));
      expect(script, contains('&amp;'));
      expect(script, contains('&quot;test&quot;'));
      expect(script, contains('&apos;'));
      expect(script, isNot(contains('<script>')));
    });
  });

  group('Android MethodChannels (WorkManager, Foreground Service, SAF ContentObserver, Notifications)', () {
    const syncChannel = MethodChannel(AndroidSyncChannels.backgroundSync);
    const notifChannel = MethodChannel(AndroidSyncChannels.notifications);

    test('dispatches WorkManager constraints, foreground service updates, native callbacks, and notifications', () async {
      final recordedSyncCalls = <MethodCall>[];
      final recordedNotifCalls = <MethodCall>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      messenger.setMockMethodCallHandler(syncChannel, (call) async {
        recordedSyncCalls.add(call);
        if (call.method == 'triggerImmediateRescan') return true;
        return null;
      });
      messenger.setMockMethodCallHandler(notifChannel, (call) async {
        recordedNotifCalls.add(call);
        if (call.method == 'checkPermission') return 'granted';
        if (call.method == 'requestPermission') return true;
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(syncChannel, null);
        messenger.setMockMethodCallHandler(notifChannel, null);
      });

      final watcher = AndroidFileWatcher(channel: syncChannel, debounceDuration: const Duration(milliseconds: 30));
      final runner = AndroidBackgroundJobRunner(channel: syncChannel, fileWatcher: watcher);
      final notifications = AndroidNotificationService(channel: notifChannel);
      addTearDown(() async {
        await runner.dispose();
        await watcher.dispose();
        await notifications.dispose();
      });

      final folder = IndexedFolder(
        id: 'saf-1',
        displayName: 'SD Documents',
        locator: DocumentLocator.androidSafTree('content://com.android.externalstorage.documents/tree/primary%3ADocs'),
        enabled: true,
        createdAt: DateTime.utc(2026, 6, 1),
      );
      await watcher.watchFolder(folder);
      expect(recordedSyncCalls.any((c) => c.method == 'registerSafObserver'), isTrue);

      await runner.configurePeriodicRescan(
        const BackgroundSyncSettings(rescanInterval: BackgroundRescanInterval.daily, requireCharging: true, requireBatteryNotLow: true),
      );
      final scheduleCall = recordedSyncCalls.firstWhere((c) => c.method == 'schedulePeriodicRescan');
      expect((scheduleCall.arguments as Map)['intervalMinutes'], 1440);
      expect((scheduleCall.arguments as Map)['requireCharging'], isTrue);
      expect((scheduleCall.arguments as Map)['requireBatteryNotLow'], isTrue);

      await runner.startForegroundTask(
        const BackgroundTaskDescriptor(
          taskId: 'dl-1',
          kind: BackgroundTaskKind.modelDownload,
          title: 'Downloading GGUF',
          detail: '50%',
          progress: 50,
          maxProgress: 100,
        ),
      );
      await runner.finishForegroundTask('dl-1', completionMessage: 'Done');
      expect(recordedSyncCalls.any((c) => c.method == 'startForegroundTask'), isTrue);
      expect(recordedSyncCalls.any((c) => c.method == 'finishForegroundTask'), isTrue);

      // Simulate native Kotlin -> Dart callbacks.
      final triggers = <BackgroundRescanTrigger>[];
      final cancels = <String>[];
      final safBatches = <FileWatchBatch>[];
      final s1 = runner.rescanTriggers.listen(triggers.add);
      final s2 = runner.cancelledTaskIds.listen(cancels.add);
      final s3 = watcher.batches.listen(safBatches.add);
      addTearDown(() async {
        await s1.cancel();
        await s2.cancel();
        await s3.cancel();
      });

      const codec = StandardMethodCodec();
      await messenger.handlePlatformMessage(
        AndroidSyncChannels.backgroundSync,
        codec.encodeMethodCall(const MethodCall('onWorkManagerRescanTriggered', {'reason': 'workmanager_periodic'})),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        AndroidSyncChannels.backgroundSync,
        codec.encodeMethodCall(const MethodCall('onForegroundTaskCancelled', {'taskId': 'dl-1'})),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        AndroidSyncChannels.backgroundSync,
        codec.encodeMethodCall(MethodCall('onSafTreeChanged', {'folderId': 'saf-1', 'treeUri': folder.locator.rawValue})),
        (_) {},
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(triggers, hasLength(1));
      expect(triggers.single.reason, 'workmanager_periodic');
      expect(cancels, ['dl-1']);
      expect(safBatches, hasLength(1));
      expect(safBatches.single.folderId, 'saf-1');

      // Notifications channel
      expect(await notifications.checkPermission(), NotificationPermissionStatus.granted);
      expect(await notifications.requestPermission(), isTrue);
      await notifications.showNotification(
        const AppNotification(id: 42, channel: NotificationChannelKind.downloads, title: 'Model ready', body: 'Verified'),
      );
      expect(recordedNotifCalls.any((c) => c.method == 'showNotification'), isTrue);
    });
  });

  group('Windows Portable Mode & PortableJsonPreferencesStore', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('folio_portable_unit_');
      PortableModeService.resetForTesting();
    });

    tearDown(() async {
      PortableModeService.resetForTesting();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('detects portable.flag, portable.json (custom dataRoot & disabled), --portable, and FOLIO_PORTABLE_DIR', () async {
      // Standard by default when no marker exists
      expect(
        PortableModeService.detect(
          executableDirectoryOverride: tempDir.path,
          environmentOverride: const {},
          allowNonWindowsForTesting: true,
        ).isPortable,
        isFalse,
      );

      // --portable flag
      final cliConfig = PortableModeService.detect(
        executableArguments: const ['--portable'],
        executableDirectoryOverride: tempDir.path,
        environmentOverride: const {},
        allowNonWindowsForTesting: true,
      );
      expect(cliConfig.isPortable, isTrue);
      expect(cliConfig.markerSource, '--portable');

      // FOLIO_PORTABLE_DIR environment variable
      final envConfig = PortableModeService.detect(
        executableDirectoryOverride: tempDir.path,
        environmentOverride: {'FOLIO_PORTABLE_DIR': p.join(tempDir.path, 'usb_data')},
      );
      expect(envConfig.isPortable, isTrue);
      expect(envConfig.rootDirectoryPath, p.join(tempDir.path, 'usb_data'));

      // portable.json with custom relative dataRoot
      final portableJson = File(p.join(tempDir.path, 'portable.json'));
      await portableJson.writeAsString('{"enabled": true, "dataRoot": "custom_store"}');
      final jsonConfig = PortableModeService.detect(
        executableDirectoryOverride: tempDir.path,
        environmentOverride: const {},
        allowNonWindowsForTesting: true,
      );
      expect(jsonConfig.isPortable, isTrue);
      expect(jsonConfig.rootDirectoryPath, p.join(tempDir.path, 'custom_store'));

      // portable.json explicitly disabled
      await portableJson.writeAsString('{"enabled": false}');
      final disabledConfig = PortableModeService.detect(
        executableDirectoryOverride: tempDir.path,
        environmentOverride: const {},
        allowNonWindowsForTesting: true,
      );
      expect(disabledConfig.isPortable, isFalse);
      await portableJson.delete();

      // portable.flag + full initialization + preferences + SQLite DB beside executable
      await File(p.join(tempDir.path, 'portable.flag')).writeAsString('');
      final initialized = await PortableModeService.initialize(
        executableDirectoryOverride: tempDir.path,
        environmentOverride: const {},
        allowNonWindowsForTesting: true,
      );
      expect(initialized.isPortable, isTrue);
      expect(await initialized.dataDirectory!.exists(), isTrue);
      expect(await initialized.modelsDirectory!.exists(), isTrue);

      final store = PortableModeService.preferencesStore!;
      await store.setString('theme', 'dark');
      await store.setBool('animations_enabled', false);

      // Re-read from disk with fresh store instance
      final freshStore = PortableJsonPreferencesStore(initialized.settingsFile!);
      expect(await freshStore.getString('theme'), 'dark');
      expect(await freshStore.getBool('animations_enabled'), isFalse);

      // Open SQLite database directly at portable databaseFile path
      final portableDb = FolioDatabase.fromFile(initialized.databaseFile!);
      final folderRepo = DriftFolderRepository(portableDb);
      await folderRepo.addFolder(displayName: 'USB Docs', locator: DocumentLocator.nativePath(tempDir.path));
      await portableDb.close();
      expect(await initialized.databaseFile!.exists(), isTrue);
    });

    test('falls back to standard AppData mode when portable data directory is not writable', () async {
      final unwritableRoot = Directory(p.join(tempDir.path, 'readonly_app'));
      await unwritableRoot.create(recursive: true);
      await File(p.join(unwritableRoot.path, 'portable.flag')).writeAsString('');
      // Occupy `data` with a regular file so creating/writing inside `data/` fails.
      await File(p.join(unwritableRoot.path, 'data')).writeAsString('not-a-directory');

      final initialized = await PortableModeService.initialize(
        executableDirectoryOverride: unwritableRoot.path,
        environmentOverride: const {},
        allowNonWindowsForTesting: true,
      );

      expect(initialized.isPortable, isFalse);
      expect(PortableModeService.current.isPortable, isFalse);
      expect(PortableModeService.preferencesStore, isNull);
    });
  });

  group('Secret-Free Backup & Restore + BidiText', () {
    late FolioDatabase sourceDb;
    late FolioDatabase targetDb;

    setUp(() {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      sourceDb = FolioDatabase.inMemory();
      targetDb = FolioDatabase.inMemory();
    });

    tearDown(() async {
      await sourceDb.close();
      await targetDb.close();
    });

    test('exports & restores settings, folders, exclusions, providers & conversations while strictly excluding API keys', () async {
      const secretApiKey = 'sk-live-SUPER-SECRET-DO-NOT-EXPORT-9999';
      const secretBearer = 'Bearer tok_confidential_8888';

      final srcFolders = DriftFolderRepository(sourceDb);
      final srcProviders = DriftProviderRepository(sourceDb);
      final srcConvs = DriftConversationRepository(sourceDb);

      final folder = await srcFolders.addFolder(
        displayName: 'Research Archive',
        locator: DocumentLocator.nativePath('/home/user/research'),
      );
      await srcFolders.addExclusion(folderId: folder.id, pattern: 'node_modules', isDirectory: true);
      await srcFolders.addExclusion(folderId: folder.id, pattern: '*.log', isDirectory: false);

      final now = DateTime.utc(2026, 6, 1, 12);
      await srcProviders.upsertProvider(
        ProviderConfiguration(
          id: 'prov-local',
          providerType: AiProviderType.ollama,
          name: 'Local Ollama',
          endpoint: 'http://127.0.0.1:11434',
          modelIdentifier: 'qwen2.5:7b',
          enabled: true,
          isDefault: true,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await srcProviders.upsertProvider(
        ProviderConfiguration(
          id: 'prov-cloud',
          providerType: AiProviderType.openaiCompatible,
          name: 'OpenAI Work',
          endpoint: 'https://api.openai.com/v1',
          encryptedApiKeyReference: 'folio_provider_key_prov-cloud',
          modelIdentifier: 'gpt-4o-mini',
          settings: ProviderSettings(
            customHeaders: const {'Authorization': secretBearer, 'X-Api-Key': secretApiKey, 'X-Workspace-Id': 'ws-research'},
            consent: ProviderConsentRecord(consentedEndpoint: 'https://api.openai.com/v1', consentedAt: now),
          ),
          enabled: true,
          isDefault: false,
          createdAt: now,
          updatedAt: now,
        ),
      );

      final conv = await srcConvs.createConversation(
        title: 'Q2 Budget Review',
        providerId: 'prov-local',
        modelId: 'qwen2.5:7b',
        agentMode: AgentMode.documentOnly,
      );
      await srcConvs.upsertMessage(
        AgentMessage(id: 'msg-u1', conversationId: conv.id, role: ChatMessageRole.user, content: 'Summarize Q2 revenue', createdAt: now),
      );
      await srcConvs.upsertMessage(
        AgentMessage(
          id: 'msg-a1',
          conversationId: conv.id,
          role: ChatMessageRole.assistant,
          content: 'Revenue grew 14% YoY.',
          createdAt: now.add(const Duration(seconds: 2)),
        ),
      );

      final srcService = AppBackupService(folderRepository: srcFolders, providerRepository: srcProviders, conversationRepository: srcConvs);

      final archive = await srcService.createArchive(
        settings: const AppBackupSettings(
          themeMode: 'dark',
          animationsEnabled: false,
          searchConfig: SearchRankingConfig(
            preferredMode: SearchMode.hybrid,
            profile: SearchPerformanceProfile.highQuality,
            semanticWeight: 0.7,
            enableReranker: true,
          ),
          ocrConfig: OcrConfig(enabled: true, autoOcrScannedPdfs: true, languages: ['eng', 'fas']),
          backgroundSync: BackgroundSyncSettings(
            liveWatchingEnabled: true,
            rescanInterval: BackgroundRescanInterval.every6Hours,
            requireCharging: true,
            requireBatteryNotLow: true,
            desktopIndexingConcurrency: 6,
            notificationsEnabled: true,
          ),
        ),
      );

      final prettyJson = archive.toPrettyJson();

      // Security invariant: ZERO secrets, keyring refs, or auth headers anywhere in exported JSON.
      expect(prettyJson, isNot(contains(secretApiKey)));
      expect(prettyJson, isNot(contains(secretBearer)));
      expect(prettyJson, isNot(contains('folio_provider_key_prov-cloud')));
      expect(prettyJson, isNot(contains('Authorization')));
      expect(prettyJson, isNot(contains('X-Api-Key')));
      expect(prettyJson, contains('X-Workspace-Id'));
      expect(prettyJson, contains('"secretsExcluded": true'));

      // Restore into clean target database.
      final dstFolders = DriftFolderRepository(targetDb);
      final dstProviders = DriftProviderRepository(targetDb);
      final dstConvs = DriftConversationRepository(targetDb);
      final dstService = AppBackupService(folderRepository: dstFolders, providerRepository: dstProviders, conversationRepository: dstConvs);

      final parsed = dstService.parseArchive(prettyJson);
      AppBackupSettings? restoredSettings;
      final summary = await dstService.restoreArchive(parsed, onApplySettings: (s) async => restoredSettings = s);

      expect(summary.foldersRestored, 1);
      expect(summary.exclusionsRestored, 2);
      expect(summary.providersRestored, 2);
      expect(summary.conversationsRestored, 1);
      expect(summary.messagesRestored, 2);
      expect(summary.providersNeedingApiKeys, ['OpenAI Work']);

      expect(restoredSettings?.themeMode, 'dark');
      expect(restoredSettings?.animationsEnabled, isFalse);
      expect(restoredSettings?.ocrConfig.effectiveLanguages, ['eng', 'fas']);
      expect(restoredSettings?.backgroundSync.desktopIndexingConcurrency, 6);

      final restoredProviders = await dstProviders.getProviders();
      final restoredCloud = restoredProviders.firstWhere((p) => p.id == 'prov-cloud');
      expect(restoredCloud.enabled, isFalse);
      expect(restoredCloud.encryptedApiKeyReference, isNull);
      expect(restoredCloud.settings.consent, isNull);
      expect(restoredCloud.settings.customHeaders, {'X-Workspace-Id': 'ws-research'});

      final restoredMsgs = await dstConvs.getMessages(conv.id);
      expect(restoredMsgs, hasLength(2));
      expect(restoredMsgs.last.content, 'Revenue grew 14% YoY.');
    });

    test('rejects invalid JSON, non-FolioAgent archives, and unsupported versions cleanly', () {
      expect(() => AppBackupArchive.parseJsonString('not-json'), throwsA(isA<UserFacingException>()));
      expect(() => AppBackupArchive.parseJsonString('{"app":"OtherApp","schemaVersion":1}'), throwsA(isA<UserFacingException>()));
      expect(() => AppBackupArchive.parseJsonString('{"app":"FolioAgent","schemaVersion":99}'), throwsA(isA<UserFacingException>()));
    });

    test('BidiText detects Persian, Arabic, English, mixed strings, and neutral fallbacks', () {
      expect(BidiText.detectDirection('سلام دنیا — گزارش مالی 2026'), TextDirection.rtl);
      expect(BidiText.detectDirection('مرحبا بالعالم Flutter'), TextDirection.rtl);
      expect(BidiText.detectDirection('Quarterly report درباره بودجه'), TextDirection.ltr);
      expect(BidiText.detectDirection('12345 — 2026/06/01', fallback: TextDirection.rtl), TextDirection.rtl);
      expect(BidiText.containsRtl('Hello سلام'), isTrue);
      expect(BidiText.containsRtl('Pure ASCII 123'), isFalse);
    });
  });
}
