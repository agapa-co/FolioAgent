import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/common/app_version_info.dart';
import 'package:folio_agent/domain/updates/updates.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/services/updates/github_release_service.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _WidgetMockHttpAdapter implements HttpClientAdapter {
  _WidgetMockHttpAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) => _handler(options);

  @override
  void close({bool force = false}) {}
}

class _WidgetFakeInstaller implements IUpdateInstaller {
  UpdateInstallOutcome outcome = UpdateInstallOutcome.launched;
  int openUnknownSourcesCalls = 0;
  int launchCalls = 0;

  @override
  bool get supportsRevealInFolder => true;

  @override
  bool get supportsDirectApkInstall => true;

  @override
  Future<List<String>> getSupportedAbis() async => const ['arm64-v8a'];

  @override
  Future<UpdateInstallOutcome> launchDownloadedUpdate(String filePath) async {
    launchCalls += 1;
    return outcome;
  }

  @override
  Future<void> openExternalUrl(String url) async {}

  @override
  Future<void> openUnknownSourcesSettings() async {
    openUnknownSourcesCalls += 1;
  }

  @override
  Future<void> revealDownloadedFile(String filePath) async {}
}

void main() {
  late FolioDatabase db;
  late GoRouter router;
  late Directory tempDir;

  const installedVersion = AppVersionInfo(appName: 'FolioAgent', packageName: 'dev.agapa.folioagent', version: '0.4.0', buildNumber: '17');

  setUp(() async {
    SharedPreferences.setMockInitialValues({AppUpdateNotifier.frequencyKey: 'never'});
    db = FolioDatabase.inMemory();
    router = createAppRouter(initialLocation: '/settings/updates');
    tempDir = await Directory.systemTemp.createTemp('folio_updates_widget_');
  });

  tearDown(() async {
    router.dispose();
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets(
    'Settings -> Updates lets user configure Daily/Weekly/Monthly/Never, check GitHub, view notes, and download verified update',
    (tester) async {
      final payload = Uint8List.fromList(utf8.encode('verified-apk-binary-bytes'));
      final sha = sha256.convert(payload).toString();
      const apkUrl = 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/FolioAgent-v0.5.0-android-arm64-v8a.apk';
      const sumsUrl = 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/SHA256SUMS.txt';

      final adapter = _WidgetMockHttpAdapter((options) async {
        if (options.path.contains('/releases/latest')) {
          return ResponseBody.fromString(
            jsonEncode({
              'tag_name': 'v0.5.0-build.31',
              'name': 'FolioAgent v0.5.0 (build 31)',
              'body': '### What\'s New\n- Automatic GitHub Releases updater\n- Verified SHA-256 downloads',
              'html_url': 'https://github.com/agapa-co/FolioAgent/releases/tag/v0.5.0-build.31',
              'published_at': '2026-06-02T09:00:00Z',
              'prerelease': false,
              'draft': false,
              'assets': [
                {'id': 1, 'name': 'FolioAgent-v0.5.0-android-arm64-v8a.apk', 'browser_download_url': apkUrl, 'size': payload.length},
                {
                  'id': 2,
                  'name': 'FolioAgent-v0.5.0-linux-x64.tar.gz',
                  'browser_download_url':
                      'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/FolioAgent-v0.5.0-linux-x64.tar.gz',
                  'size': 20000000,
                },
                {'id': 3, 'name': 'SHA256SUMS.txt', 'browser_download_url': sumsUrl, 'size': 128},
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        if (options.path == sumsUrl) {
          return ResponseBody.fromString('$sha  FolioAgent-v0.5.0-android-arm64-v8a.apk\n', 200);
        }
        return ResponseBody(
          Stream.fromIterable([payload]),
          200,
          headers: {
            Headers.contentLengthHeader: ['${payload.length}'],
          },
        );
      });

      final fakeInstaller = _WidgetFakeInstaller();

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            folioDatabaseProvider.overrideWithValue(db),
            appVersionInfoProvider.overrideWith((ref) async => installedVersion),
            updateTargetPlatformProvider.overrideWithValue(UpdateTargetPlatform.android),
            updateInstallerProvider.overrideWithValue(fakeInstaller),
            githubReleaseServiceProvider.overrideWithValue(
              GitHubReleaseService(
                config: kDefaultAppUpdateConfig,
                dioFactory: () => Dio()..httpClientAdapter = adapter,
                downloadRootProvider: () async => tempDir,
              ),
            ),
          ],
          child: App(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // All 4 periodic frequencies render cleanly and persist when tapped.
      final dailyTile = find.byKey(const Key('updates_frequency_daily'));
      await tester.ensureVisible(dailyTile);
      expect(dailyTile, findsOneWidget);
      expect(find.byKey(const Key('updates_frequency_weekly')), findsOneWidget);
      expect(find.byKey(const Key('updates_frequency_monthly')), findsOneWidget);
      expect(find.byKey(const Key('updates_frequency_never')), findsOneWidget);

      await tester.tap(dailyTile);
      await tester.pumpAndSettle(const Duration(seconds: 4));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppUpdateNotifier.frequencyKey), 'daily');

      // Trigger manual check for updates.
      final checkButton = find.byKey(const Key('updates_check_now_button'));
      await tester.ensureVisible(checkButton);
      await tester.tap(checkButton);
      await tester.pumpAndSettle(const Duration(seconds: 4));

      // Update available UI + changelog + recommended APK asset render cleanly.
      final headlineFinder = find.byKey(const Key('updates_status_headline'));
      expect(headlineFinder, findsOneWidget);
      expect(tester.widget<Text>(headlineFinder).data, 'Update available');
      expect(find.byKey(const Key('updates_release_notes_card')), findsOneWidget);
      expect(find.text('FolioAgent-v0.5.0-android-arm64-v8a.apk'), findsOneWidget);

      // Download & verify SHA-256 checksum (real File I/O inside testWidgets requires non-zero pump + runAsync).
      final container = ProviderScope.containerOf(tester.element(headlineFinder));
      final downloadButton = find.byKey(const Key('updates_download_primary_button'));
      await tester.ensureVisible(downloadButton);
      await tester.tap(downloadButton);
      for (var i = 0; i < 40 && container.read(appUpdateProvider).download.isActive; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      await tester.pumpAndSettle(const Duration(seconds: 4));

      final dl = container.read(appUpdateProvider).download;
      expect(dl.phase, UpdateDownloadPhase.completed);
      expect(dl.checksumVerified, isTrue);
      expect(find.byKey(const Key('updates_download_card')), findsOneWidget);
      expect(find.byKey(const Key('updates_checksum_verified_pill')), findsOneWidget);
      expect(find.byKey(const Key('updates_install_button')), findsOneWidget);

      // Test Android unknown sources permission dialog when permission is required.
      fakeInstaller.outcome = UpdateInstallOutcome.permissionRequired;
      await tester.tap(find.byKey(const Key('updates_install_button')));
      await tester.pumpAndSettle();
      expect(find.text('Allow app installs'), findsOneWidget);
      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(fakeInstaller.openUnknownSourcesCalls, 1);

      // Skip version & restore version flow.
      final skipButton = find.byKey(const Key('updates_skip_version_button'));
      await tester.ensureVisible(skipButton);
      await tester.tap(skipButton);
      await tester.pumpAndSettle(const Duration(seconds: 4));
      expect(tester.widget<Text>(find.byKey(const Key('updates_status_headline'))).data, 'Update skipped');

      final restoreButton = find.byKey(const Key('updates_unskip_version_button'));
      await tester.ensureVisible(restoreButton);
      await tester.tap(restoreButton);
      await tester.pumpAndSettle(const Duration(seconds: 4));
      expect(tester.widget<Text>(find.byKey(const Key('updates_status_headline'))).data, 'Update available');
    },
  );
}
