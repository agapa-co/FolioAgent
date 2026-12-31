import 'package:flutter/foundation.dart' show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/pages/ai_assistant/ai_assistant_screen.dart';
import 'package:folio_agent/application/pages/settings/settings_screen.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/system/local_mcp_providers.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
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
  @override
  String get backendName => 'Test Power Monitor';

  @override
  BatteryPowerState get currentState => BatteryPowerState.acPower();

  @override
  Future<BatteryPowerState> refreshState() async => BatteryPowerState.acPower();

  @override
  Stream<BatteryPowerState> get stateStream => const Stream.empty();

  @override
  Future<void> dispose() async {}
}

class _MemorySecureStorage implements ISecureStorage {
  final Map<String, String> store = {};

  @override
  String get backendName => 'Test Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Test Keyring');

  @override
  Future<void> writeSecret({required String key, required String value}) async => store[key] = value;

  @override
  Future<String?> readSecret({required String key}) async => store[key];

  @override
  Future<void> deleteSecret({required String key}) async => store.remove(key);

  @override
  Future<bool> containsSecret({required String key}) async => store.containsKey(key);

  @override
  Future<void> deleteAllSecrets() async => store.clear();
}

void main() {
  testWidgets('Settings -> Backup & Diagnostics toggles Local MCP loopback HTTP server cleanly', (tester) async {
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final db = FolioDatabase.inMemory();
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          sharedPreferencesServiceProvider.overrideWithValue(_InMemoryPrefs()),
          powerMonitorProvider.overrideWithValue(_FixedPowerMonitor()),
          secureStorageProvider.overrideWithValue(_MemorySecureStorage()),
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
    await container.read(localMcpControllerProvider.notifier).setPreferredPort(0);
    await tester.pumpAndSettle();

    final listScroll = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(find.byKey(const Key('settings_mcp_http_switch')), 200, scrollable: listScroll);
    await tester.ensureVisible(find.byKey(const Key('settings_mcp_http_switch')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings_mcp_connection_card')), findsNothing);
    await tester.tap(find.byKey(const Key('settings_mcp_http_switch')));
    await tester.pumpAndSettle();

    expect(container.read(localMcpControllerProvider).isRunning, isTrue);
    expect(find.byKey(const Key('settings_mcp_connection_card')), findsOneWidget);
    expect(find.byKey(const Key('settings_mcp_copy_token_button')), findsOneWidget);
    expect(find.byKey(const Key('settings_mcp_copy_config_button')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('settings_mcp_http_switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_mcp_http_switch')));
    await tester.pumpAndSettle();
    expect(container.read(localMcpControllerProvider).isRunning, isFalse);
  });

  testWidgets('Settings -> General exposes desktop tray/hotkey toggles and opens Quick-Search overlay', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final db = FolioDatabase.inMemory();
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          sharedPreferencesServiceProvider.overrideWithValue(_InMemoryPrefs()),
          powerMonitorProvider.overrideWithValue(_FixedPowerMonitor()),
        ],
        child: ShadApp(
          themeMode: ThemeMode.light,
          theme: AppTheme.lightTheme,
          materialThemeBuilder: AppTheme.material,
          home: const SettingsScreen(initialCategory: SettingsCategory.general),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final listScroll = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(find.byKey(const Key('settings_open_quick_search_tile')), 200, scrollable: listScroll);
    await tester.ensureVisible(find.byKey(const Key('settings_open_quick_search_tile')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings_tray_enabled_switch')), findsOneWidget);
    expect(find.byKey(const Key('settings_global_hotkey_switch')), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings_open_quick_search_tile')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quick_search_overlay')), findsOneWidget);
  });

  testWidgets('AiAssistantScreen exposes Quick Ask attach button and Custom Workflows manager dialog', (tester) async {
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final db = FolioDatabase.inMemory();
    addTearDown(db.close);
    final now = DateTime.now().toUtc();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          sharedPreferencesServiceProvider.overrideWithValue(_InMemoryPrefs()),
          powerMonitorProvider.overrideWithValue(_FixedPowerMonitor()),
        ],
        child: ShadApp(
          themeMode: ThemeMode.light,
          theme: AppTheme.lightTheme,
          materialThemeBuilder: AppTheme.material,
          home: const AiAssistantScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(tester.element(find.byType(AiAssistantScreen)));
    await container
        .read(providerRepositoryProvider)
        .upsertProvider(
          ProviderConfiguration(
            id: 'local-ollama-test',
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
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat_attach_file_button')), findsOneWidget);
    expect(find.byKey(const Key('chat_guided_tasks_button')), findsOneWidget);

    await tester.tap(find.byKey(const Key('chat_guided_tasks_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat_manage_custom_workflows_item')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('custom_workflows_manager_dialog')), findsOneWidget);
    expect(find.byKey(const Key('custom_workflows_create_button')), findsOneWidget);
  });
}
