import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/common/app_version_info.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/updates/updates.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/system/update_providers.dart';
import 'package:folio_agent/services/platform/common/portable_mode_service.dart';
import 'package:folio_agent/services/updates/github_release_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockHttpAdapter implements HttpClientAdapter {
  _MockHttpAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options) _handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    return _handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _FakeInstaller implements IUpdateInstaller {
  _FakeInstaller();

  final List<String> abis = const ['arm64-v8a'];
  final List<String> openedUrls = [];
  final List<String> launchedFiles = [];
  final List<String> revealedFiles = [];
  UpdateInstallOutcome nextOutcome = UpdateInstallOutcome.launched;

  @override
  bool get supportsRevealInFolder => true;

  @override
  bool get supportsDirectApkInstall => false;

  @override
  Future<List<String>> getSupportedAbis() async => abis;

  @override
  Future<UpdateInstallOutcome> launchDownloadedUpdate(String filePath) async {
    launchedFiles.add(filePath);
    return nextOutcome;
  }

  @override
  Future<void> openExternalUrl(String url) async => openedUrls.add(url);

  @override
  Future<void> openUnknownSourcesSettings() async {}

  @override
  Future<void> revealDownloadedFile(String filePath) async => revealedFiles.add(filePath);
}

ResponseBody _jsonResponse(Object body, {int statusCode = 200, Map<String, List<String>>? headers}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      ...?headers,
    },
  );
}

void main() {
  group('SemanticVersion', () {
    test('parses FolioAgent CI tags (v0.4.0-build.18) and compares build numbers against pubspec version (0.4.0+17)', () {
      final installed = SemanticVersion.tryParse('0.4.0', buildNumberOverride: '17')!;
      final newerBuild = SemanticVersion.tryParse('v0.4.0-build.18')!;
      final sameBuild = SemanticVersion.tryParse('v0.4.0-build.17')!;
      final olderBuild = SemanticVersion.tryParse('v0.4.0-build.16')!;

      expect(newerBuild.isPrerelease, isFalse);
      expect(newerBuild.buildNumber, 18);
      expect(newerBuild.isNewerThan(installed), isTrue);
      expect(sameBuild.isNewerThan(installed), isFalse);
      expect(olderBuild.isNewerThan(installed), isFalse);
    });

    test('follows SemVer 2.0.0 precedence for major/minor/patch and pre-releases', () {
      final alpha1 = SemanticVersion.tryParse('v1.0.0-alpha.1')!;
      final beta2 = SemanticVersion.tryParse('v1.0.0-beta.2')!;
      final beta10 = SemanticVersion.tryParse('v1.0.0-beta.10')!;
      final rc1 = SemanticVersion.tryParse('v1.0.0-rc.1')!;
      final stable = SemanticVersion.tryParse('v1.0.0')!;
      final nextMinor = SemanticVersion.tryParse('release-v1.1')!;

      expect(beta2.isNewerThan(alpha1), isTrue);
      expect(beta10.isNewerThan(beta2), isTrue);
      expect(rc1.isNewerThan(beta10), isTrue);
      expect(stable.isNewerThan(rc1), isTrue);
      expect(nextMinor.isNewerThan(stable), isTrue);
      expect(SemanticVersion.tryParse('not-a-version'), isNull);
    });
  });

  group('UpdateCheckFrequency', () {
    test('evaluates due intervals for Daily, Weekly, Monthly, and Never (Manual)', () {
      final t0 = DateTime.utc(2026, 6, 1, 12, 0);

      // Never is never due, even when lastCheckedAt is null.
      expect(UpdateCheckFrequency.never.isDue(lastCheckedAt: null, now: t0), isFalse);
      expect(UpdateCheckFrequency.never.isDue(lastCheckedAt: t0.subtract(const Duration(days: 365)), now: t0), isFalse);

      // Null lastCheckedAt is immediately due for automatic modes.
      expect(UpdateCheckFrequency.daily.isDue(lastCheckedAt: null, now: t0), isTrue);
      expect(UpdateCheckFrequency.weekly.isDue(lastCheckedAt: null, now: t0), isTrue);
      expect(UpdateCheckFrequency.monthly.isDue(lastCheckedAt: null, now: t0), isTrue);

      // Daily boundary
      expect(UpdateCheckFrequency.daily.isDue(lastCheckedAt: t0, now: t0.add(const Duration(hours: 23, minutes: 59))), isFalse);
      expect(UpdateCheckFrequency.daily.isDue(lastCheckedAt: t0, now: t0.add(const Duration(days: 1))), isTrue);

      // Weekly boundary
      expect(UpdateCheckFrequency.weekly.isDue(lastCheckedAt: t0, now: t0.add(const Duration(days: 6, hours: 23))), isFalse);
      expect(UpdateCheckFrequency.weekly.isDue(lastCheckedAt: t0, now: t0.add(const Duration(days: 7))), isTrue);

      // Monthly boundary
      expect(UpdateCheckFrequency.monthly.isDue(lastCheckedAt: t0, now: t0.add(const Duration(days: 29))), isFalse);
      expect(UpdateCheckFrequency.monthly.isDue(lastCheckedAt: t0, now: t0.add(const Duration(days: 30))), isTrue);

      // Storage round-trip
      for (final freq in UpdateCheckFrequency.values) {
        expect(UpdateCheckFrequency.fromStorageKey(freq.storageKey), freq);
      }
      expect(UpdateCheckFrequency.fromStorageKey('unknown'), UpdateCheckFrequency.weekly);
    });
  });

  group('PlatformAssetMatcher & ChecksumManifestParser', () {
    final assets = [
      const ReleaseAsset(
        id: 1,
        name: 'FolioAgent-v0.5.0-linux-x64.tar.gz',
        downloadUrl: 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/FolioAgent-v0.5.0-linux-x64.tar.gz',
        sizeBytes: 30000000,
      ),
      const ReleaseAsset(
        id: 2,
        name: 'FolioAgent-v0.5.0-windows-x64-setup.exe',
        downloadUrl: 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/FolioAgent-v0.5.0-windows-x64-setup.exe',
        sizeBytes: 40000000,
      ),
      const ReleaseAsset(
        id: 3,
        name: 'FolioAgent-v0.5.0-windows-x64-portable.zip',
        downloadUrl: 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/FolioAgent-v0.5.0-windows-x64-portable.zip',
        sizeBytes: 41000000,
      ),
      const ReleaseAsset(
        id: 4,
        name: 'FolioAgent-v0.5.0-android-arm64-v8a.apk',
        downloadUrl: 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/FolioAgent-v0.5.0-android-arm64-v8a.apk',
        sizeBytes: 25000000,
      ),
      const ReleaseAsset(
        id: 5,
        name: 'FolioAgent-v0.5.0-android-armeabi-v7a.apk',
        downloadUrl: 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/FolioAgent-v0.5.0-android-armeabi-v7a.apk',
        sizeBytes: 23000000,
      ),
      const ReleaseAsset(
        id: 6,
        name: 'FolioAgent-v0.5.0-android-universal.apk',
        downloadUrl: 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/FolioAgent-v0.5.0-android-universal.apk',
        sizeBytes: 50000000,
      ),
      const ReleaseAsset(
        id: 7,
        name: 'SHA256SUMS.txt',
        downloadUrl: 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/SHA256SUMS.txt',
        sizeBytes: 512,
      ),
    ];

    test('selects exact platform/ABI/portable asset and ignores SHA256SUMS.txt', () {
      expect(
        PlatformAssetMatcher.selectBestAsset(assets, platform: UpdateTargetPlatform.android, supportedAbis: ['armeabi-v7a'])?.name,
        'FolioAgent-v0.5.0-android-armeabi-v7a.apk',
      );
      expect(
        PlatformAssetMatcher.selectBestAsset(assets, platform: UpdateTargetPlatform.android, supportedAbis: ['riscv64'])?.name,
        'FolioAgent-v0.5.0-android-universal.apk',
      );
      expect(
        PlatformAssetMatcher.selectBestAsset(assets, platform: UpdateTargetPlatform.windows, isPortableMode: false)?.name,
        'FolioAgent-v0.5.0-windows-x64-setup.exe',
      );
      expect(
        PlatformAssetMatcher.selectBestAsset(assets, platform: UpdateTargetPlatform.windows, isPortableMode: true)?.name,
        'FolioAgent-v0.5.0-windows-x64-portable.zip',
      );
      expect(
        PlatformAssetMatcher.selectBestAsset(assets, platform: UpdateTargetPlatform.linux, cpuArchitecture: 'x64')?.name,
        'FolioAgent-v0.5.0-linux-x64.tar.gz',
      );
    });

    test('parses standard sha256sum output including binary asterisk and directory prefixes', () {
      final hashA = 'a' * 64;
      final hashB = 'b' * 64;
      final parsed = ChecksumManifestParser.parse('''
# Checksums
$hashA  FolioAgent-v0.5.0-linux-x64.tar.gz
$hashB *dist/FolioAgent-v0.5.0-android-arm64-v8a.apk
''');
      expect(parsed['FolioAgent-v0.5.0-linux-x64.tar.gz'], hashA);
      expect(parsed['FolioAgent-v0.5.0-android-arm64-v8a.apk'], hashB);
    });
  });

  group('GitHubReleaseService', () {
    const config = AppUpdateConfig(owner: 'agapa-co', repo: 'FolioAgent');

    test('fetches latest release, caches ETag, and handles 304 Not Modified without parsing empty body', () async {
      var callCount = 0;
      final adapter = _MockHttpAdapter((options) async {
        callCount += 1;
        if (callCount == 1) {
          return _jsonResponse(
            {
              'tag_name': 'v0.5.0-build.25',
              'name': 'FolioAgent v0.5.0 (build 25)',
              'body': '## Highlights\n- Faster search',
              'html_url': 'https://github.com/agapa-co/FolioAgent/releases/tag/v0.5.0-build.25',
              'published_at': '2026-06-01T10:00:00Z',
              'prerelease': false,
              'draft': false,
              'assets': [
                {
                  'id': 10,
                  'name': 'FolioAgent-v0.5.0-linux-x64.tar.gz',
                  'browser_download_url': 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/app.tar.gz',
                  'size': 12345,
                  'content_type': 'application/gzip',
                },
              ],
            },
            headers: {
              'etag': ['"etag-v050"'],
            },
          );
        }

        expect(options.headers['If-None-Match'], '"etag-v050"');
        return ResponseBody.fromString(
          '',
          304,
          headers: {
            'etag': ['"etag-v050"'],
          },
        );
      });

      final service = GitHubReleaseService(config: config, dioFactory: () => Dio()..httpClientAdapter = adapter);
      final first = await service.fetchLatestRelease();
      expect(first.notModified, isFalse);
      expect(first.etag, '"etag-v050"');
      expect(first.release?.tagName, 'v0.5.0-build.25');

      final second = await service.fetchLatestRelease(etag: first.etag, cachedRelease: first.release);
      expect(second.notModified, isTrue);
      expect(second.release?.tagName, 'v0.5.0-build.25');
    });

    test('selects highest non-draft release when includePrereleases is true', () async {
      final adapter = _MockHttpAdapter((options) async {
        expect(options.path, contains('/releases'));
        return _jsonResponse([
          {'tag_name': 'v0.7.0-draft', 'draft': true, 'prerelease': false, 'html_url': 'https://github.com/x'},
          {'tag_name': 'v0.5.0', 'draft': false, 'prerelease': false, 'html_url': 'https://github.com/x'},
          {'tag_name': 'v0.6.0-beta.2', 'draft': false, 'prerelease': true, 'html_url': 'https://github.com/x'},
          {'tag_name': 'v0.6.0-beta.1', 'draft': false, 'prerelease': true, 'html_url': 'https://github.com/x'},
        ]);
      });

      final service = GitHubReleaseService(config: config, dioFactory: () => Dio()..httpClientAdapter = adapter);
      final result = await service.fetchLatestRelease(includePrereleases: true);
      expect(result.release?.tagName, 'v0.6.0-beta.2');
      expect(result.release?.isPrerelease, isTrue);
    });

    test('surfaces UpdateRateLimitException with reset timestamp on HTTP 403 rate limit', () async {
      final resetEpoch = DateTime.utc(2026, 6, 1, 14, 0).millisecondsSinceEpoch ~/ 1000;
      final adapter = _MockHttpAdapter((options) async {
        return _jsonResponse(
          {'message': 'API rate limit exceeded'},
          statusCode: 403,
          headers: {
            'x-ratelimit-remaining': ['0'],
            'x-ratelimit-reset': ['$resetEpoch'],
          },
        );
      });

      final service = GitHubReleaseService(config: config, dioFactory: () => Dio()..httpClientAdapter = adapter);
      await expectLater(
        service.fetchLatestRelease(),
        throwsA(isA<UpdateRateLimitException>().having((e) => e.resetAt, 'resetAt', DateTime.utc(2026, 6, 1, 14, 0))),
      );
    });

    test('streams download and verifies SHA-256 against SHA256SUMS.txt, rejecting tampered bytes', () async {
      final tempDir = await Directory.systemTemp.createTemp('folio_update_dl_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final payloadBytes = Uint8List.fromList(utf8.encode('authentic-release-binary-payload-v0.5.0'));
      final validSha = sha256.convert(payloadBytes).toString();
      const assetUrl = 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/FolioAgent-v0.5.0-linux-x64.tar.gz';
      const sumsUrl = 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/SHA256SUMS.txt';

      final asset = const ReleaseAsset(id: 1, name: 'FolioAgent-v0.5.0-linux-x64.tar.gz', downloadUrl: assetUrl, sizeBytes: 39);
      final release = GitHubRelease(
        tagName: 'v0.5.0',
        name: 'v0.5.0',
        body: '',
        htmlUrl: 'https://github.com/agapa-co/FolioAgent/releases/tag/v0.5.0',
        assets: [
          asset,
          const ReleaseAsset(id: 2, name: 'SHA256SUMS.txt', downloadUrl: sumsUrl, sizeBytes: 120),
        ],
      );

      // 1. Valid checksum succeeds
      var serveTampered = false;
      final adapter = _MockHttpAdapter((options) async {
        if (options.path == sumsUrl) {
          return ResponseBody.fromString('$validSha  FolioAgent-v0.5.0-linux-x64.tar.gz\n', 200);
        }
        final bytes = serveTampered ? Uint8List.fromList(utf8.encode('tampered-bytes')) : payloadBytes;
        return ResponseBody(
          Stream.fromIterable([bytes]),
          200,
          headers: {
            Headers.contentLengthHeader: ['${bytes.length}'],
          },
        );
      });

      final service = GitHubReleaseService(
        config: config,
        dioFactory: () => Dio()..httpClientAdapter = adapter,
        downloadRootProvider: () async => tempDir,
      );

      final downloaded = await service.downloadAsset(asset, release: release);
      expect(downloaded.checksumVerified, isTrue);
      expect(downloaded.sha256, validSha);
      expect(await File(downloaded.filePath).readAsBytes(), payloadBytes);

      // 2. Tampered bytes fail SHA-256 and remove partial file
      serveTampered = true;
      await expectLater(
        service.downloadAsset(asset, release: release),
        throwsA(isA<UserFacingException>().having((e) => e.message, 'message', contains('SHA-256'))),
      );
      expect(await File('${downloaded.filePath}.part').exists(), isFalse);
    });
  });

  group('AppUpdateNotifier periodic scheduling & persistence', () {
    test('respects Daily/Weekly/Monthly/Never schedule, persists settings, and suppresses skipped tags', () async {
      SharedPreferences.setMockInitialValues({});
      var currentTime = DateTime.utc(2026, 6, 1, 12, 0);
      var fetchCount = 0;

      final adapter = _MockHttpAdapter((options) async {
        fetchCount += 1;
        return _jsonResponse({
          'tag_name': 'v0.5.0-build.30',
          'name': 'FolioAgent v0.5.0',
          'body': '- Added GitHub Releases updater',
          'html_url': 'https://github.com/agapa-co/FolioAgent/releases/tag/v0.5.0-build.30',
          'published_at': '2026-06-01T08:00:00Z',
          'prerelease': false,
          'draft': false,
          'assets': [
            {
              'id': 1,
              'name': 'FolioAgent-v0.5.0-linux-x64.tar.gz',
              'browser_download_url': 'https://github.com/agapa-co/FolioAgent/releases/download/v0.5.0/FolioAgent-v0.5.0-linux-x64.tar.gz',
              'size': 2048,
            },
          ],
        });
      });

      final container = ProviderContainer(
        overrides: [
          appVersionInfoProvider.overrideWith(
            (ref) async =>
                const AppVersionInfo(appName: 'FolioAgent', packageName: 'dev.agapa.folioagent', version: '0.4.0', buildNumber: '17'),
          ),
          updateClockProvider.overrideWithValue(() => currentTime),
          updateTargetPlatformProvider.overrideWithValue(UpdateTargetPlatform.linux),
          portableModeConfigProvider.overrideWithValue(const PortableModeConfig.standard()),
          githubReleaseServiceProvider.overrideWithValue(
            GitHubReleaseService(
              config: kDefaultAppUpdateConfig,
              dioFactory: () => Dio()..httpClientAdapter = adapter,
              nowProvider: () => currentTime,
            ),
          ),
          updateInstallerProvider.overrideWithValue(_FakeInstaller()),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(appUpdateProvider.notifier);
      await notifier.ensureLoaded();

      // Default is Weekly; first checkIfDue runs because lastCheckedAt == null.
      expect(container.read(appUpdateProvider).settings.frequency, UpdateCheckFrequency.weekly);
      final discovered = await notifier.checkIfDue();
      expect(discovered?.tagName, 'v0.5.0-build.30');
      expect(fetchCount, 1);
      expect(container.read(appUpdateProvider).hasAvailableUpdate, isTrue);
      expect(container.read(appUpdateProvider).recommendedAsset?.name, 'FolioAgent-v0.5.0-linux-x64.tar.gz');

      // 3 days later (< 7 days): checkIfDue does NOT hit network.
      currentTime = currentTime.add(const Duration(days: 3));
      expect(await notifier.checkIfDue(), isNull);
      expect(fetchCount, 1);

      // Switch to Daily: 3 days elapsed >= 1 day, so checkIfDue hits network (but won't re-toast same tag in same session).
      await notifier.setFrequency(UpdateCheckFrequency.daily);
      expect(await notifier.checkIfDue(), isNull);
      expect(fetchCount, 2);

      // Switch to Never (Manual): even 60 days later, checkIfDue NEVER hits network.
      await notifier.setFrequency(UpdateCheckFrequency.never);
      currentTime = currentTime.add(const Duration(days: 60));
      expect(await notifier.checkIfDue(), isNull);
      expect(fetchCount, 2);

      // Skip version suppresses hasAvailableUpdate; clearing restores it.
      await notifier.skipVersion('v0.5.0-build.30');
      expect(container.read(appUpdateProvider).hasAvailableUpdate, isFalse);
      expect(container.read(appUpdateProvider).isLatestSkipped, isTrue);

      await notifier.clearSkippedVersion();
      expect(container.read(appUpdateProvider).hasAvailableUpdate, isTrue);

      // Verify SharedPreferences persistence.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppUpdateNotifier.frequencyKey), 'never');
      expect(prefs.getString(AppUpdateNotifier.cachedReleaseKey), contains('v0.5.0-build.30'));
    });
  });
}
