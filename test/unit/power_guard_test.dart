import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/android/android_power_monitor.dart';
import 'package:folio_agent/services/platform/desktop/desktop_power_monitor.dart';
import 'package:path/path.dart' as p;

BatteryPowerState _battery(int pct, {bool charging = false, bool saver = false}) => BatteryPowerState(
  batteryPercent: pct,
  isCharging: charging,
  hasBattery: true,
  isPowerSaveMode: saver,
  powerSource: charging ? PowerSource.ac : PowerSource.battery,
  sampledAt: DateTime.utc(2026),
);

void main() {
  group('PowerGuardEvaluator', () {
    const policy = PowerGuardPolicy();

    test('allows indexing on AC power regardless of level', () {
      final d = PowerGuardEvaluator.evaluateIndexing(state: _battery(5, charging: true), policy: policy);
      expect(d.isAllowed, isTrue);
    });

    test('blocks indexing at or below the low-battery threshold when unplugged', () {
      final d = PowerGuardEvaluator.evaluateIndexing(state: _battery(20), policy: policy);
      expect(d.isBlocked, isTrue);
      expect(d.reason, contains('20%'));
      expect(PowerGuardEvaluator.evaluateIndexing(state: _battery(21), policy: policy).isBlocked, isFalse);
    });

    test('blocks indexing in Power Saver mode and honours disabled policy', () {
      expect(PowerGuardEvaluator.evaluateIndexing(state: _battery(80, saver: true), policy: policy).isBlocked, isTrue);
      final relaxed = policy.copyWith(pauseIndexingInPowerSaveMode: false, pauseIndexingOnLowBattery: false);
      expect(PowerGuardEvaluator.evaluateIndexing(state: _battery(5, saver: true), policy: relaxed).isBlocked, isFalse);
    });

    test('throttles concurrency on battery and respects user override', () {
      final throttled = PowerGuardEvaluator.evaluateIndexing(state: _battery(80), policy: policy, requestedConcurrency: 4);
      expect(throttled.isThrottled, isTrue);
      expect(throttled.recommendedMaxConcurrency, 2);
      final override = PowerGuardEvaluator.evaluateIndexing(state: _battery(3), policy: policy, userOverride: true);
      expect(override.isAllowed, isTrue);
    });

    test('guards local model execution on low battery or Power Saver only', () {
      expect(PowerGuardEvaluator.evaluateModelExecution(state: _battery(10), policy: policy, operationName: 'chat').isBlocked, isTrue);
      expect(
        PowerGuardEvaluator.evaluateModelExecution(state: _battery(90, saver: true), policy: policy, operationName: 'chat').isBlocked,
        isTrue,
      );
      expect(PowerGuardEvaluator.evaluateModelExecution(state: _battery(60), policy: policy, operationName: 'chat').isAllowed, isTrue);
    });

    test('desktop without a battery is never constrained', () {
      expect(PowerGuardEvaluator.evaluateIndexing(state: BatteryPowerState.acPower(), policy: policy).isAllowed, isTrue);
    });
  });

  group('Power state parsers', () {
    test('Linux sysfs: discharging battery', () {
      final s = DesktopPowerMonitor.parseLinuxPowerSupplySnapshot(
        batteries: [(capacity: 42, status: 'Discharging')],
        mainsOnline: [false],
        isPowerSaveMode: false,
      );
      expect(s.hasBattery, isTrue);
      expect(s.batteryPercent, 42);
      expect(s.isCharging, isFalse);
      expect(s.powerSource, PowerSource.battery);
    });

    test('Linux sysfs: AC adapter online and no battery', () {
      final withAc = DesktopPowerMonitor.parseLinuxPowerSupplySnapshot(
        batteries: [(capacity: 99, status: 'Not charging')],
        mainsOnline: [true],
        isPowerSaveMode: false,
      );
      expect(withAc.isCharging, isTrue);
      final desktop = DesktopPowerMonitor.parseLinuxPowerSupplySnapshot(batteries: const [], mainsOnline: const [], isPowerSaveMode: false);
      expect(desktop.hasBattery, isFalse);
      expect(desktop.isPowerConstrained(), isFalse);
    });

    test('Linux power profile names', () {
      expect(DesktopPowerMonitor.parseLinuxPowerProfile('power-saver\n'), isTrue);
      expect(DesktopPowerMonitor.parseLinuxPowerProfile('low-power'), isTrue);
      expect(DesktopPowerMonitor.parseLinuxPowerProfile('balanced'), isFalse);
      expect(DesktopPowerMonitor.parseLinuxPowerProfile('performance'), isFalse);
    });

    test('Windows SYSTEM_POWER_STATUS: battery saver on battery', () {
      final s = DesktopPowerMonitor.parseWin32PowerStatus(acLineStatus: 0, batteryFlag: 2, batteryLifePercent: 17, systemStatusFlag: 1);
      expect(s.hasBattery, isTrue);
      expect(s.batteryPercent, 17);
      expect(s.isCharging, isFalse);
      expect(s.isPowerSaveMode, isTrue);
      expect(s.isLowBattery(), isTrue);
    });

    test('Windows SYSTEM_POWER_STATUS: desktop without battery', () {
      final s = DesktopPowerMonitor.parseWin32PowerStatus(acLineStatus: 1, batteryFlag: 128, batteryLifePercent: 255, systemStatusFlag: 0);
      expect(s.hasBattery, isFalse);
      expect(s.batteryPercent, isNull);
      expect(s.isPowerConstrained(), isFalse);
    });

    test('Android channel map', () {
      final s = AndroidPowerMonitor.parseNativeMap({
        'batteryPercent': 12,
        'isCharging': false,
        'hasBattery': true,
        'isPowerSaveMode': true,
      });
      expect(s.batteryPercent, 12);
      expect(s.isPowerSaveMode, isTrue);
      expect(s.isPowerConstrained(), isTrue);
    });

    test('Desktop monitor refreshes without throwing and stops polling on dispose', () async {
      final monitor = DesktopPowerMonitor(pollInterval: const Duration(milliseconds: 20));
      final first = await monitor.refreshState();
      expect(first.sampledAt, isNotNull);
      final sub = monitor.stateStream.listen((_) {});
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await sub.cancel();
      await monitor.dispose();
    });
  });

  group('BackgroundSyncSettings power policy persistence', () {
    test('round-trips through JSON and defaults when absent', () {
      const custom = BackgroundSyncSettings(
        powerPolicy: PowerGuardPolicy(
          pauseIndexingOnLowBattery: false,
          lowBatteryThresholdPercent: 30,
          guardLocalModelsOnLowBattery: false,
        ),
      );
      final restored = BackgroundSyncSettings.fromJson(custom.toJson());
      expect(restored.powerPolicy, custom.powerPolicy);
      expect(restored, custom);

      final legacy = BackgroundSyncSettings.fromJson({'liveWatchingEnabled': true});
      expect(legacy.powerPolicy, const PowerGuardPolicy());
    });
  });

  group('IndexingPipeline power guard', () {
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository documentRepo;
    late DriftIndexingJobRepository jobRepo;
    late Directory tempDir;
    late DesktopFileSystemAdapter fs;
    late IndexedFolder folder;

    IndexingPipeline buildPipeline(PowerGuardDecision decision, {List<int>? seenConcurrency}) {
      return IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: documentRepo,
        jobRepository: jobRepo,
        fileSystem: fs,
        discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: documentRepo, fileSystem: fs),
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
        maxConcurrency: 4,
        powerGuardCheck: ({required requestedConcurrency, required bypassPowerGuard}) {
          seenConcurrency?.add(requestedConcurrency);
          return bypassPowerGuard ? const PowerGuardDecision.allow() : decision;
        },
      );
    }

    const blocked = PowerGuardDecision(action: PowerGuardAction.pauseOrBlock, reason: 'Battery is low (10% ≤ 20%).');

    setUp(() async {
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      documentRepo = DriftDocumentRepository(db);
      jobRepo = DriftIndexingJobRepository(db);
      fs = const DesktopFileSystemAdapter();
      tempDir = await Directory.systemTemp.createTemp('folio_power_');
      await File(p.join(tempDir.path, 'a.txt')).writeAsString('alpha power guard document');
      await File(p.join(tempDir.path, 'b.txt')).writeAsString('beta power guard document');
      folder = await folderRepo.addFolder(displayName: 'Power', locator: DocumentLocator.nativePath(tempDir.path));
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('throws PowerConstraintException for manual starts when constrained', () async {
      final pipeline = buildPipeline(blocked);
      addTearDown(pipeline.dispose);
      await expectLater(pipeline.indexFolder(folder.id, throwOnPowerConstraint: true), throwsA(isA<PowerConstraintException>()));
    });

    test('pauses the job cleanly for background starts and resumes after override', () async {
      final pipeline = buildPipeline(blocked);
      addTearDown(pipeline.dispose);

      final paused = await pipeline.indexFolder(folder.id);
      expect(paused?.status, IndexingJobStatus.paused);
      expect(paused?.errorMessage, contains('Battery is low'));
      expect(pipeline.currentSnapshot.isAnyPaused, isTrue);

      final done = await pipeline.resumeFolder(folder.id, bypassPowerGuard: true);
      expect(done?.status, IndexingJobStatus.completed);
      expect(done?.processedFiles, 2);
    });

    test('throttled decision reduces worker count but still completes', () async {
      final pipeline = buildPipeline(
        const PowerGuardDecision(action: PowerGuardAction.throttle, reason: 'battery', recommendedMaxConcurrency: 1),
      );
      addTearDown(pipeline.dispose);
      final job = await pipeline.indexFolder(folder.id);
      expect(job?.status, IndexingJobStatus.completed);
    });
  });
}
