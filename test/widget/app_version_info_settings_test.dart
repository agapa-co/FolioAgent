import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/common/app_version_info.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late FolioDatabase db;
  late GoRouter router;

  const sampleVersion = AppVersionInfo(appName: 'FolioAgent', packageName: 'dev.agapa.folioagent', version: '0.2.1', buildNumber: '13');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = FolioDatabase.inMemory();
    router = createAppRouter(initialLocation: '/settings');
  });

  tearDown(() async {
    router.dispose();
    await db.close();
  });

  Future<void> pumpSettings(
    WidgetTester tester, {
    required Size size,
    required AppVersionInfo versionInfo,
    String initialLocation = '/settings',
  }) async {
    router.dispose();
    router = createAppRouter(initialLocation: initialLocation);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [folioDatabaseProvider.overrideWithValue(db), appVersionInfoProvider.overrideWith((ref) async => versionInfo)],
        child: App(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('Settings version info', () {
    testWidgets('Given expanded Settings, When loaded, Then displays version footer and About tile with tap-to-copy', (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map?)?['text'] as String?;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await pumpSettings(tester, size: const Size(1280, 800), versionInfo: sampleVersion);

      expect(find.byKey(const Key('settings_version_footer')), findsOneWidget);
      expect(find.text('FolioAgent v0.2.1 (13)'), findsOneWidget);

      final versionTile = find.byKey(const Key('settings_app_version_tile'));
      await tester.ensureVisible(versionTile);
      expect(versionTile, findsOneWidget);
      expect(find.byKey(const Key('settings_app_version_pill')), findsOneWidget);
      expect(find.text('v0.2.1 (13)'), findsOneWidget);

      await tester.tap(versionTile);
      await tester.pump();
      expect(copiedText, 'FolioAgent v0.2.1 (13)');
      await tester.pumpAndSettle(const Duration(seconds: 4));
    });

    testWidgets('Given compact Settings, When loaded, Then displays version footer and General About tile', (tester) async {
      await pumpSettings(tester, size: const Size(390, 844), versionInfo: sampleVersion);

      final settingsList = find.byType(ListView).last;
      await tester.drag(settingsList, const Offset(0, -300));
      await tester.pumpAndSettle();

      final footer = find.byKey(const Key('settings_version_footer'));
      expect(footer, findsOneWidget);
      expect(find.text('FolioAgent v0.2.1 (13)'), findsOneWidget);

      await tester.drag(settingsList, const Offset(0, 300));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('settings_category_general')));
      await tester.pumpAndSettle();

      final generalList = find.byType(ListView).last;
      await tester.drag(generalList, const Offset(0, -400));
      await tester.pumpAndSettle();

      final versionTile = find.byKey(const Key('settings_app_version_tile'));
      expect(versionTile, findsOneWidget);
      expect(find.text('v0.2.1 (13)'), findsOneWidget);
    });

    testWidgets('Given unknown version metadata, When loaded, Then degrades gracefully without version pill or footer', (tester) async {
      await pumpSettings(tester, size: const Size(1280, 800), versionInfo: AppVersionInfo.unknown);

      expect(find.byKey(const Key('settings_version_footer')), findsNothing);
      final versionTile = find.byKey(const Key('settings_app_version_tile'));
      await tester.ensureVisible(versionTile);
      expect(versionTile, findsOneWidget);
      expect(find.byKey(const Key('settings_app_version_pill')), findsNothing);
      expect(find.text('Privacy-first offline document intelligence'), findsOneWidget);
    });
  });
}
