import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/application/pages/settings/debug_logs_screen.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/services/logging/production_error_logger.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

class _FakeErrorLogStore implements ErrorLogStore {
  final Map<String, String> entries = {};

  @override
  Future<void> clearLogs() async => entries.clear();

  @override
  Future<File?> exportLogs() async => null;

  @override
  Future<List<String>> getAllLogFiles() async => entries.keys.toList();

  @override
  Future<String> readLogFile(String path) async => entries[path] ?? 'Log file no longer exists.';

  @override
  Future<String> readLogs() async => entries.isEmpty ? 'No logs available' : entries.values.join();
}

void main() {
  void setScreenSize(WidgetTester tester) {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget createTestApp(_FakeErrorLogStore store) {
    return ProviderScope(
      overrides: [productionErrorLoggerProvider.overrideWithValue(store)],
      child: ShadApp(
        themeMode: ThemeMode.light,
        theme: AppTheme.lightTheme,
        materialThemeBuilder: AppTheme.material,
        home: const TickerMode(enabled: false, child: DebugLogsScreen()),
      ),
    );
  }

  testWidgets('shows the empty state when no errors have been saved', (tester) async {
    setScreenSize(tester);
    final store = _FakeErrorLogStore();

    await tester.pumpWidget(createTestApp(store));
    await tester.pumpAndSettle();

    expect(find.text('No saved errors'), findsOneWidget);
  });

  testWidgets('shows saved sessions and displays the selected error log', (tester) async {
    setScreenSize(tester);
    final store = _FakeErrorLogStore()
      ..entries['error_log2.txt'] = 'current session error marker'
      ..entries['error_log1.txt'] = 'archived session error marker';

    await tester.pumpWidget(createTestApp(store));
    await tester.pumpAndSettle();

    expect(find.text('Saved sessions (2)'), findsOneWidget);
    expect(find.text('Log contents'), findsOneWidget);
    expect(find.textContaining('current session error marker'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('debug_log_file_error_log1.txt')));
    await tester.pumpAndSettle();

    expect(find.textContaining('archived session error marker'), findsOneWidget);
  });

  testWidgets('debug route opens the log browser', (tester) async {
    setScreenSize(tester);
    final store = _FakeErrorLogStore();
    final router = createAppRouter(initialLocation: '/debug-logs');
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [productionErrorLoggerProvider.overrideWithValue(store)],
        child: ShadApp.router(
          themeMode: ThemeMode.light,
          theme: AppTheme.lightTheme,
          materialThemeBuilder: AppTheme.material,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(DebugLogsScreen), findsOneWidget);
    expect(find.text('Debug logs'), findsOneWidget);
  });

  testWidgets('clears saved errors only after confirmation', (tester) async {
    setScreenSize(tester);
    final store = _FakeErrorLogStore()..entries['error_log1.txt'] = 'error to clear';

    await tester.pumpWidget(createTestApp(store));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    expect(find.text('Clear saved logs?'), findsOneWidget);
    expect(find.text('error to clear'), findsOneWidget);

    await tester.tap(find.text('Clear logs'));
    await tester.pumpAndSettle();

    expect(find.text('No saved errors'), findsOneWidget);
    expect(store.entries, isEmpty);
  });

  testWidgets('debug route redirects away in release mode until explicitly enabled', (tester) async {
    setScreenSize(tester);
    final store = _FakeErrorLogStore();
    final prefs = _InMemoryPrefs();
    final blockedRouter = createAppRouter(initialLocation: '/debug-logs', isDebugModeOverride: false);
    addTearDown(blockedRouter.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [productionErrorLoggerProvider.overrideWithValue(store), sharedPreferencesServiceProvider.overrideWithValue(prefs)],
        child: ShadApp.router(
          themeMode: ThemeMode.light,
          theme: AppTheme.lightTheme,
          materialThemeBuilder: AppTheme.material,
          routerConfig: blockedRouter,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(DebugLogsScreen), findsNothing);
    expect(blockedRouter.routerDelegate.currentConfiguration.uri.path, '/search');

    // Enable the release diagnostic logs toggle and verify /debug-logs opens.
    final container = ProviderScope.containerOf(tester.element(find.byType(ShadApp)));
    await container.read(diagnosticLogsEnabledProvider.notifier).setEnabled(true);
    expect(prefs.values[DiagnosticLogsEnabledNotifier.storageKey], isTrue);

    blockedRouter.go('/debug-logs');
    await tester.pumpAndSettle();

    expect(find.byType(DebugLogsScreen), findsOneWidget);
    expect(find.text('Debug logs'), findsOneWidget);
  });

  test('diagnosticLogsEnabledProvider defaults to false and persists changes', () async {
    final prefs = _InMemoryPrefs();
    final container = ProviderContainer(overrides: [sharedPreferencesServiceProvider.overrideWithValue(prefs)]);
    addTearDown(container.dispose);

    expect(await container.read(diagnosticLogsEnabledProvider.notifier).ensureLoaded(), isFalse);
    await container.read(diagnosticLogsEnabledProvider.notifier).setEnabled(true);
    expect(container.read(diagnosticLogsEnabledProvider), isTrue);

    final reloaded = ProviderContainer(overrides: [sharedPreferencesServiceProvider.overrideWithValue(prefs)]);
    addTearDown(reloaded.dispose);
    expect(await reloaded.read(diagnosticLogsEnabledProvider.notifier).ensureLoaded(), isTrue);
  });
}

class _InMemoryPrefs extends SharedPreferencesService {
  final Map<String, Object> values = {};

  @override
  Future<void> saveBool(String key, bool value) async => values[key] = value;

  @override
  Future<bool?> getBool(String key) async => values[key] as bool?;
}
