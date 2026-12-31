import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_rust/folio_rust.dart';

class _InMemoryPrefsService extends SharedPreferencesService {
  final Map<String, Object> store = {};

  @override
  Future<void> saveData(String key, String data) async => store[key] = data;

  @override
  Future<String?> getData(String key) async => store[key] as String?;

  @override
  Future<void> saveBool(String key, bool value) async => store[key] = value;

  @override
  Future<bool?> getBool(String key) async => store[key] as bool?;

  @override
  Future<void> removeData(String key) async => store.remove(key);
}

class _ControllablePowerMonitor implements IPowerMonitor {
  final StreamController<BatteryPowerState> _controller = StreamController<BatteryPowerState>.broadcast();
  BatteryPowerState _current;

  _ControllablePowerMonitor(this._current);

  @override
  String get backendName => 'Test Power Monitor';

  @override
  BatteryPowerState get currentState => _current;

  @override
  Stream<BatteryPowerState> get stateStream => _controller.stream;

  @override
  Future<BatteryPowerState> refreshState() async => _current;

  void emit(BatteryPowerState next) {
    _current = next;
    _controller.add(next);
  }

  @override
  Future<void> dispose() => _controller.close();
}

void main() {
  group('Native Rust compute engine FFI & invariants', () {
    setUp(() {
      FolioRustEngine.resetForTesting();
    });

    test('loads libfolio_rust, passes ping, reports EngineInfo, and honors thread/trim controls', () {
      final service = RustEngineService();
      final health = service.probeHealth();

      expect(health.isAvailable, isTrue, reason: 'Expected compiled libfolio_rust.so to load cleanly: ${health.loadError}');
      expect(health.pingOk, isTrue);
      expect(health.statusLabel, 'Active');
      expect(health.info, isNotNull);
      expect(health.info!.abiVersion, greaterThanOrEqualTo(1));
      expect(health.info!.engineVersion, isNotEmpty);
      expect(health.info!.targetArch, isNotEmpty);
      expect(health.copyableSummary, contains('FolioAgent Rust Engine'));

      service.setRayonThreads(3);
      final updated = service.probeHealth().info!;
      expect(updated.rayonMaxThreads, 3);

      final beforeTrim = updated.memoryTrimCount;
      service.trimMemory(RustMemoryPressureLevel.critical);
      final afterTrim = service.probeHealth().info!;
      expect(afterTrim.memoryTrimCount, greaterThan(beforeTrim));
    });

    test('Utf16OffsetMapper matches Dart String.length 1:1 on ASCII, Persian ZWNJ/ZWJ, CJK, BOM, and emoji', () {
      final engine = FolioRustEngine.tryLoad();
      expect(engine, isNotNull);

      final samples = <String>[
        '',
        'Hello, FolioAgent!',
        'Line 1\r\nLine 2\nLine 3',
        'می\u200Cخواهم کتاب\u200Cهای فارسی و العربية\u200D را بررسی کنم',
        '\uFEFFHello 😀 𝄞 👨‍👩‍👧‍👦 中文日本語 می\u200Cرود',
      ];

      for (final sample in samples) {
        expect(engine!.utf16Len(sample), sample.length, reason: 'UTF-16 parity failed for: $sample');
      }
    });

    test('RustCancelToken propagates cancellation and disposes safely', () {
      final engine = FolioRustEngine.tryLoad();
      expect(engine, isNotNull);

      final token = engine!.createCancelToken();
      expect(token.isCancelled, isFalse);
      token.cancel();
      expect(token.isCancelled, isTrue);
      token.dispose();
      expect(token.isDisposed, isTrue);
      expect(() => token.rawHandle, throwsStateError);
    });

    test('invalid native arguments surface structured RustFfiException translated to domain errors', () {
      final service = RustEngineService();
      expect(() => service.runGuarded((e) => e.setRayonThreads(0)), throwsArgumentError);

      expect(
        translateRustError(const RustFfiException(code: RustErrorCode.storageAccess, kind: 'storage_access', message: 'missing')),
        isA<StorageAccessException>(),
      );
      expect(
        translateRustError(const RustFfiException(code: RustErrorCode.zipBombOrSecurity, kind: 'zip_bomb', message: 'ratio exceeded')),
        isA<DocumentParseException>(),
      );
      expect(
        translateRustError(const RustFfiException(code: RustErrorCode.ocr, kind: 'ocr', message: 'decode failed')),
        isA<OcrException>(),
      );
      expect(
        translateRustError(const RustFfiException(code: RustErrorCode.modelCompatibility, kind: 'model', message: 'bad model')),
        isA<ModelCompatibilityException>(),
      );
      expect(
        translateRustError(const RustFfiException(code: RustErrorCode.insufficientMemory, kind: 'oom', message: 'low ram')),
        isA<InsufficientMemoryException>(),
      );
      expect(
        translateRustError(const RustFfiException(code: RustErrorCode.powerConstraint, kind: 'power', message: 'low battery')),
        isA<PowerConstraintException>(),
      );
    });

    test('pure-Dart fallback mode disables native loading cleanly without throwing', () {
      final service = RustEngineService(config: const RustEngineConfig.pureDartOnly());
      final health = service.probeHealth();
      expect(health.isAvailable, isFalse);
      expect(health.pingOk, isFalse);
      expect(health.statusLabel, 'Pure-Dart mode');
      expect(service.useRustFs, isFalse);
      expect(service.useRustExtract, isFalse);
      expect(service.useRustSearch, isFalse);
      expect(service.useRustVision, isFalse);
      expect(service.useRustAnalytics, isFalse);
    });

    test('RustEngineConfig.fromJson defaults missing subsystem flags to true (matching default constructor)', () {
      const defaults = RustEngineConfig();
      final fromEmpty = RustEngineConfig.fromJson(const {});
      expect(fromEmpty, defaults);
      expect(fromEmpty.enableNativeEngine, isTrue);
      expect(fromEmpty.useRustFs, isTrue);
      expect(fromEmpty.useRustExtract, isTrue);
      expect(fromEmpty.useRustSearch, isTrue);
      expect(fromEmpty.useRustVision, isTrue);
      expect(fromEmpty.useRustAnalytics, isTrue);

      final partial = RustEngineConfig.fromJson(const {'useRustVision': false});
      expect(partial.enableNativeEngine, isTrue);
      expect(partial.useRustFs, isTrue);
      expect(partial.useRustExtract, isTrue);
      expect(partial.useRustSearch, isTrue);
      expect(partial.useRustVision, isFalse);
      expect(partial.useRustAnalytics, isTrue);

      expect(RustEngineConfig.fromJson(partial.toJson()), partial);
    });

    test('computeEffectiveRustRayonThreads respects desktop, mobile, battery throttling, and Power Saver', () {
      const policy = PowerGuardPolicy();
      final ac = BatteryPowerState.acPower();
      final onBattery = BatteryPowerState(
        batteryPercent: 65,
        isCharging: false,
        hasBattery: true,
        isPowerSaveMode: false,
        powerSource: PowerSource.battery,
        sampledAt: DateTime.now().toUtc(),
      );
      final lowBattery = BatteryPowerState(
        batteryPercent: 15,
        isCharging: false,
        hasBattery: true,
        isPowerSaveMode: false,
        powerSource: PowerSource.battery,
        sampledAt: DateTime.now().toUtc(),
      );
      final powerSaver = BatteryPowerState(
        batteryPercent: 80,
        isCharging: false,
        hasBattery: true,
        isPowerSaveMode: true,
        powerSource: PowerSource.battery,
        sampledAt: DateTime.now().toUtc(),
      );

      expect(computeEffectiveRustRayonThreads(isMobile: false, configuredDesktopConcurrency: 6, powerState: ac, powerPolicy: policy), 6);
      expect(
        computeEffectiveRustRayonThreads(isMobile: false, configuredDesktopConcurrency: 6, powerState: onBattery, powerPolicy: policy),
        3,
      );
      expect(
        computeEffectiveRustRayonThreads(isMobile: false, configuredDesktopConcurrency: 6, powerState: lowBattery, powerPolicy: policy),
        1,
      );
      expect(
        computeEffectiveRustRayonThreads(isMobile: false, configuredDesktopConcurrency: 6, powerState: powerSaver, powerPolicy: policy),
        1,
      );
      expect(computeEffectiveRustRayonThreads(isMobile: true, configuredDesktopConcurrency: 8, powerState: ac, powerPolicy: policy), 2);
      expect(
        computeEffectiveRustRayonThreads(isMobile: true, configuredDesktopConcurrency: 8, powerState: onBattery, powerPolicy: policy),
        1,
      );
      expect(
        computeEffectiveRustRayonThreads(isMobile: true, configuredDesktopConcurrency: 8, powerState: powerSaver, powerPolicy: policy),
        1,
      );
    });

    test('rustEngineConfigProvider persists toggles and rustEngineServiceProvider syncs rayon threads with PowerGuard', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final prefs = _InMemoryPrefsService();
      final powerMonitor = _ControllablePowerMonitor(BatteryPowerState.acPower());
      addTearDown(powerMonitor.dispose);

      final container = ProviderContainer(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          sharedPreferencesServiceProvider.overrideWithValue(prefs),
          powerMonitorProvider.overrideWithValue(powerMonitor),
        ],
      );
      addTearDown(container.dispose);

      await container.read(rustEngineConfigProvider.notifier).ensureLoaded();
      final service = container.read(rustEngineServiceProvider);
      expect(service.probeHealth().isAvailable, isTrue);

      await container.read(rustEngineConfigProvider.notifier).setUseRustVision(false);
      expect(service.config.useRustVision, isFalse);
      expect(service.useRustVision, isFalse);
      expect(prefs.store[RustEngineConfigNotifier.storageKey], isNotNull);

      // Ensure batteryPowerStateProvider has subscribed to stateStream before emitting.
      final powerSub = container.listen(batteryPowerStateProvider, (_, _) {});
      addTearDown(powerSub.close);
      await Future<void>.delayed(Duration.zero);

      // Update desktop worker concurrency -> updates live rayon thread cap.
      await container.read(backgroundSyncSettingsProvider.notifier).setDesktopIndexingConcurrency(6);
      expect(container.read(effectiveRustRayonThreadsProvider), 6);
      expect(service.probeHealth().info!.rayonMaxThreads, 6);

      // Transition to Power Saver -> throttles rayon thread cap down to 1 immediately.
      powerMonitor.emit(
        BatteryPowerState(
          batteryPercent: 55,
          isCharging: false,
          hasBattery: true,
          isPowerSaveMode: true,
          powerSource: PowerSource.battery,
          sampledAt: DateTime.now().toUtc(),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(effectiveRustRayonThreadsProvider), 1);
      expect(service.probeHealth().info!.rayonMaxThreads, 1);

      // Reload persisted RustEngineConfig in a fresh container.
      final reloadedContainer = ProviderContainer(
        overrides: [sharedPreferencesServiceProvider.overrideWithValue(prefs), powerMonitorProvider.overrideWithValue(powerMonitor)],
      );
      addTearDown(reloadedContainer.dispose);
      final loadedConfig = await reloadedContainer.read(rustEngineConfigProvider.notifier).ensureLoaded();
      expect(loadedConfig.useRustVision, isFalse);
      expect(loadedConfig.useRustFs, isTrue);
      expect(loadedConfig.useRustSearch, isTrue);
    });
  });
}
