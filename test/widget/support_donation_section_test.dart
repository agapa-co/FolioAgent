import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/common/donation_config.dart';
import 'package:folio_agent/domain/updates/updates.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingUpdateInstaller implements IUpdateInstaller {
  final List<String> openedUrls = <String>[];

  @override
  bool get supportsRevealInFolder => false;

  @override
  bool get supportsDirectApkInstall => false;

  @override
  Future<void> openExternalUrl(String url) async {
    openedUrls.add(url);
  }

  @override
  Future<UpdateInstallOutcome> launchDownloadedUpdate(String filePath) async => UpdateInstallOutcome.launched;

  @override
  Future<void> revealDownloadedFile(String filePath) async {}

  @override
  Future<void> openUnknownSourcesSettings() async {}

  @override
  Future<List<String>> getSupportedAbis() async => const [];
}

void main() {
  late FolioDatabase db;
  late GoRouter router;
  late _RecordingUpdateInstaller installer;
  String? clipboardText;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = FolioDatabase.inMemory();
    router = createAppRouter(initialLocation: '/search');
    installer = _RecordingUpdateInstaller();
    clipboardText = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<Object?, Object?>?;
        clipboardText = args?['text']?.toString();
      }
      return null;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
    router.dispose();
    await db.close();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    required Size size,
    TextDirection textDirection = TextDirection.ltr,
    String initialLocation = '/search',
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
        overrides: [folioDatabaseProvider.overrideWithValue(db), updateInstallerProvider.overrideWithValue(installer)],
        child: Directionality(
          textDirection: textDirection,
          child: App(routerConfig: router),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Expanded sidebar quick-access Support button opens donations, copies crypto address, and opens GitHub', (tester) async {
    await pumpApp(tester, size: const Size(1280, 840));

    final supportBtn = find.byKey(const Key('sidebar_support_button'));
    expect(supportBtn, findsOneWidget);

    await tester.tap(supportBtn);
    await tester.pumpAndSettle();

    expect(find.text('Keep FolioAgent free & offline-first'), findsOneWidget);
    final btc = DonationConfig.cryptoWallets.first;
    expect(find.byKey(Key('support_wallet_${btc.id}')), findsOneWidget);
    expect(find.text(btc.address), findsOneWidget);

    await tester.tap(find.byKey(Key('support_copy_${btc.id}')));
    await tester.pump();
    expect(clipboardText, btc.address);
    expect(find.text('Copied'), findsOneWidget);

    // Let the 2-second copy reset timer settle before teardown.
    await tester.pump(const Duration(seconds: 3));

    final starTile = find.byKey(const Key('support_github_star_tile'));
    await tester.drag(find.byType(ListView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(starTile);
    await tester.pumpAndSettle();

    expect(installer.openedUrls, [DonationConfig.repositoryUrl]);
  });

  testWidgets('Compact Settings quick-access Support icon opens donations cleanly in RTL', (tester) async {
    await pumpApp(tester, size: const Size(390, 844), textDirection: TextDirection.rtl, initialLocation: '/settings');

    expect(find.byKey(const Key('settings_category_support')), findsOneWidget);
    final quickBtn = find.byKey(const Key('settings_quick_support_button'));
    expect(quickBtn, findsOneWidget);

    await tester.tap(quickBtn);
    await tester.pumpAndSettle();

    expect(find.text('Keep FolioAgent free & offline-first'), findsOneWidget);
    expect(find.byKey(Key('support_wallet_${DonationConfig.cryptoWallets.first.id}')), findsOneWidget);
  });
}
