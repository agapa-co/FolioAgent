import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/application/pages/settings/settings_screen.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

class _InMemoryPrefs extends SharedPreferencesService {
  final Map<String, Object> values = {};

  @override
  Future<void> saveData(String key, String data) async => values[key] = data;

  @override
  Future<String?> getData(String key) async => values[key] as String?;

  @override
  Future<void> saveBool(String key, bool value) async => values[key] = value;

  @override
  Future<bool?> getBool(String key) async => values[key] as bool?;

  @override
  Future<void> removeData(String key) async => values.remove(key);
}

class _FixedPowerMonitor implements IPowerMonitor {
  final BatteryPowerState _state;
  _FixedPowerMonitor(this._state);

  @override
  String get backendName => 'Test Power Monitor';

  @override
  BatteryPowerState get currentState => _state;

  @override
  Future<BatteryPowerState> refreshState() async => _state;

  @override
  Stream<BatteryPowerState> get stateStream => const Stream.empty();

  @override
  Future<void> dispose() async {}
}

void main() {
  testWidgets('Settings -> Backup & Diagnostics exposes Rust subsystem toggles and diagnostic logs switch', (tester) async {
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final db = FolioDatabase.inMemory();
    addTearDown(db.close);
    final prefs = _InMemoryPrefs();
    final powerMonitor = _FixedPowerMonitor(BatteryPowerState.acPower());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          sharedPreferencesServiceProvider.overrideWithValue(prefs),
          powerMonitorProvider.overrideWithValue(powerMonitor),
        ],
        child: ShadApp(
          themeMode: ThemeMode.light,
          theme: AppTheme.lightTheme,
          materialThemeBuilder: AppTheme.material,
          home: const SettingsScreen(initialCategory: SettingsCategory.backupAndDiagnostics),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(tester.element(find.byType(SettingsScreen)));
    final initialService = container.read(rustEngineServiceProvider);

    final listScroll = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(find.byKey(const Key('settings_rust_analytics_switch')), 200, scrollable: listScroll);
    await tester.ensureVisible(find.byKey(const Key('settings_rust_vision_switch')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_rust_master_switch')), findsOneWidget);
    expect(find.byKey(const Key('settings_rust_fs_switch')), findsOneWidget);
    expect(find.byKey(const Key('settings_rust_extract_switch')), findsOneWidget);
    expect(find.byKey(const Key('settings_rust_search_switch')), findsOneWidget);
    expect(find.byKey(const Key('settings_rust_vision_switch')), findsOneWidget);
    expect(find.byKey(const Key('settings_rust_analytics_switch')), findsOneWidget);

    // Toggle Rust vision off -> updates singleton service in-place and persists config.
    await tester.tap(find.byKey(const Key('settings_rust_vision_switch')));
    await tester.pumpAndSettle();
    expect(container.read(rustEngineConfigProvider).useRustVision, isFalse);
    expect(identical(container.read(rustEngineServiceProvider), initialService), isTrue);
    expect(initialService.useRustVision, isFalse);
    expect(prefs.values[RustEngineConfigNotifier.storageKey], isNotNull);

    // Toggle master switch off -> switches engine into Pure-Dart mode.
    await tester.scrollUntilVisible(find.byKey(const Key('settings_rust_master_switch')), -200, scrollable: listScroll);
    await tester.ensureVisible(find.byKey(const Key('settings_rust_master_switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_rust_master_switch')));
    await tester.pumpAndSettle();
    expect(container.read(rustEngineConfigProvider).enableNativeEngine, isFalse);
    expect(container.read(rustEngineHealthProvider).statusLabel, 'Pure-Dart mode');

    // Verify diagnostic logs viewer toggle persists cleanly.
    await tester.scrollUntilVisible(find.byKey(const Key('settings_diagnostic_logs_toggle_switch')), 200, scrollable: listScroll);
    await tester.ensureVisible(find.byKey(const Key('settings_diagnostic_logs_toggle_switch')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_diagnostic_logs_toggle_switch')), findsOneWidget);
    expect(container.read(diagnosticLogsEnabledProvider), isFalse);
    await tester.tap(find.byKey(const Key('settings_diagnostic_logs_toggle_switch')));
    await tester.pumpAndSettle();
    expect(container.read(diagnosticLogsEnabledProvider), isTrue);
    expect(prefs.values[DiagnosticLogsEnabledNotifier.storageKey], isTrue);
  });

  testWidgets('App.didHaveMemoryPressure invokes RustEngineService.trimMemory consistently', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final db = FolioDatabase.inMemory();
    addTearDown(db.close);
    final prefs = _InMemoryPrefs();
    final powerMonitor = _FixedPowerMonitor(BatteryPowerState.acPower());
    final router = createAppRouter(initialLocation: '/search');
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          sharedPreferencesServiceProvider.overrideWithValue(prefs),
          powerMonitorProvider.overrideWithValue(powerMonitor),
        ],
        child: App(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(tester.element(find.byType(App)));
    final service = container.read(rustEngineServiceProvider);
    final beforeTrimCount = service.probeHealth().info!.memoryTrimCount;

    tester.binding.handleMemoryPressure();
    await tester.pump();

    final afterTrimCount = service.probeHealth().info!.memoryTrimCount;
    expect(afterTrimCount, greaterThan(beforeTrimCount));
  });
}
