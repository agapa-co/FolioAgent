import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/pages/settings/settings_screen.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/domain/platform/i_secure_storage.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/system/peer_sync_providers.dart';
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

class _MemorySecureStorage implements ISecureStorage {
  final Map<String, String> store = {};
  int accesses = 0;

  @override
  String get backendName => 'Test Keyring';

  @override
  Future<SecureStorageStatus> checkAvailability() async => const SecureStorageStatus(isAvailable: true, backendName: 'Test Keyring');

  @override
  Future<void> writeSecret({required String key, required String value}) async {
    accesses += 1;
    store[key] = value;
  }

  @override
  Future<String?> readSecret({required String key}) async {
    accesses += 1;
    return store[key];
  }

  @override
  Future<void> deleteSecret({required String key}) async => store.remove(key);

  @override
  Future<bool> containsSecret({required String key}) async => store.containsKey(key);

  @override
  Future<void> deleteAllSecrets() async => store.clear();
}

void main() {
  testWidgets('Settings -> Sync & Power renders Zero-cloud peer sync UI and toggles LAN P2P listener', (tester) async {
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final db = FolioDatabase.inMemory();
    addTearDown(db.close);
    final prefs = _InMemoryPrefs();
    final keyring = _MemorySecureStorage();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          sharedPreferencesServiceProvider.overrideWithValue(prefs),
          powerMonitorProvider.overrideWithValue(_FixedPowerMonitor(BatteryPowerState.acPower())),
          secureStorageProvider.overrideWithValue(keyring),
          lanAddressesResolverProvider.overrideWithValue(() async => const ['192.168.1.42']),
          lanSyncBindAddressProvider.overrideWithValue(InternetAddress.loopbackIPv4),
        ],
        child: ShadApp(
          themeMode: ThemeMode.light,
          theme: AppTheme.lightTheme,
          materialThemeBuilder: AppTheme.material,
          home: const SettingsScreen(initialCategory: SettingsCategory.syncAndPower),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(tester.element(find.byType(SettingsScreen)));
    // Zero OS keyring touches on initial render while listener is off.
    expect(keyring.accesses, 0);
    expect(container.read(peerSyncControllerProvider).serverStatus.isRunning, isFalse);

    // Use port 0 so test never collides with a busy local port.
    await container.read(peerSyncControllerProvider.notifier).setLanPort(0);
    await tester.pumpAndSettle();

    final listScroll = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(find.byKey(const Key('settings_lan_sync_switch')), 200, scrollable: listScroll);
    await tester.ensureVisible(find.byKey(const Key('settings_lan_sync_switch')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings_peer_sync_overview')), findsOneWidget);
    expect(find.byKey(const Key('settings_lan_pair_tile')), findsOneWidget);
    expect(find.byKey(const Key('settings_shared_folder_sync_tile')), findsOneWidget);
    expect(find.byKey(const Key('settings_sync_identity_tile')), findsOneWidget);
    expect(find.byKey(const Key('settings_lan_pairing_card')), findsNothing);

    // Toggle LAN P2P listener ON -> pairing card & listening pill appear.
    await tester.tap(find.byKey(const Key('settings_lan_sync_switch')));
    await tester.pumpAndSettle();

    expect(container.read(peerSyncControllerProvider).serverStatus.isRunning, isTrue);
    expect(find.byKey(const Key('settings_peer_sync_listening_pill')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('settings_lan_pairing_card')), 150, scrollable: listScroll);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_lan_pairing_card')), findsOneWidget);
    expect(find.byKey(const Key('settings_lan_qr_code')), findsOneWidget);
    expect(find.byKey(const Key('settings_lan_copy_uri_button')), findsOneWidget);
    expect(find.byKey(const Key('settings_lan_enlarge_qr_button')), findsOneWidget);
    expect(find.byKey(const Key('settings_lan_save_qr_button')), findsOneWidget);

    // Enlarge QR dialog renders large QR code.
    await tester.ensureVisible(find.byKey(const Key('settings_lan_enlarge_qr_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_lan_enlarge_qr_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lan_qr_fullscreen_dialog')), findsOneWidget);
    expect(find.byKey(const Key('lan_qr_fullscreen_view')), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    // Pairing preview masks the secret value on screen.
    final previewWidget = tester.widget<SelectableText>(find.byKey(const Key('settings_lan_pairing_uri_preview')));
    expect(previewWidget.data, contains('folio-sync://pair?'));
    expect(previewWidget.data, contains('192.168.1.42'));
    expect(previewWidget.data, contains('secret='));

    // Open "Pair & sync with a LAN device" dialog and verify QR scan button.
    await tester.scrollUntilVisible(find.byKey(const Key('settings_lan_pair_tile')), 150, scrollable: listScroll);
    await tester.tap(find.byKey(const Key('settings_lan_pair_tile')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pair_lan_peer_dialog')), findsOneWidget);
    expect(find.byKey(const Key('pair_lan_scan_qr_image_button')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Verify Obsidian Markdown sidecar controls are visible in Settings -> Sync & Power.
    await tester.scrollUntilVisible(find.byKey(const Key('settings_markdown_sidecar_switch')), 200, scrollable: listScroll);
    expect(find.byKey(const Key('settings_markdown_sidecar_switch')), findsOneWidget);
    expect(find.byKey(const Key('settings_markdown_sidecar_folder_tile')), findsOneWidget);

    // Open "Device identity, port & group secret" dialog and reveal secret.
    await tester.scrollUntilVisible(find.byKey(const Key('settings_sync_identity_tile')), 150, scrollable: listScroll);
    await tester.tap(find.byKey(const Key('settings_sync_identity_tile')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sync_identity_dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('sync_identity_reveal_secret_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sync_identity_secret_input')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Stop LAN listener cleanly before widget teardown.
    await tester.ensureVisible(find.byKey(const Key('settings_lan_sync_switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_lan_sync_switch')));
    await tester.pumpAndSettle();
    expect(container.read(peerSyncControllerProvider).serverStatus.isRunning, isFalse);
  });
}
