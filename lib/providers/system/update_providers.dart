import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/services/platform/common/shared_preferences_service.dart';
import 'package:folio_agent/domain/common/app_version_info.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/domain/updates/updates.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/updates/github_release_service.dart';
import 'package:folio_agent/services/updates/platform_update_installer.dart';

/// Default GitHub Releases repository configuration for FolioAgent.
const kDefaultAppUpdateConfig = AppUpdateConfig(owner: 'agapa-co', repo: 'FolioAgent', userAgentPrefix: 'FolioAgent');

final updateConfigProvider = Provider<AppUpdateConfig>((ref) => kDefaultAppUpdateConfig);

final updateClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

final updateTargetPlatformProvider = Provider<UpdateTargetPlatform>((ref) {
  if (isWeb) return UpdateTargetPlatform.web;
  if (isAndroid) return UpdateTargetPlatform.android;
  if (isWindows) return UpdateTargetPlatform.windows;
  if (isLinux) return UpdateTargetPlatform.linux;
  if (isMacOS) return UpdateTargetPlatform.macos;
  if (isIOS) return UpdateTargetPlatform.ios;
  return UpdateTargetPlatform.unknown;
});

final githubReleaseServiceProvider = Provider<GitHubReleaseService>((ref) {
  final config = ref.watch(updateConfigProvider);
  final clock = ref.watch(updateClockProvider);
  return GitHubReleaseService(config: config, nowProvider: clock);
});

final updateInstallerProvider = Provider<IUpdateInstaller>((ref) => const PlatformUpdateInstaller());

/// Central state controller for GitHub Releases update checking, periodic
/// scheduling (`Daily`, `Weekly`, `Monthly`, `Never (Manual)`), SHA-256
/// verified downloading, and platform installation.
class AppUpdateNotifier extends Notifier<AppUpdateState> {
  static const String frequencyKey = 'app_update_frequency';
  static const String includePrereleasesKey = 'app_update_include_prereleases';
  static const String lastCheckedAtKey = 'app_update_last_checked_at';
  static const String skippedTagKey = 'app_update_skipped_tag';
  static const String etagKey = 'app_update_etag';
  static const String cachedReleaseKey = 'app_update_cached_release';

  Future<void>? _loadFuture;
  Future<GitHubRelease?>? _inFlightCheck;
  CancelToken? _downloadCancelToken;
  String? _notifiedTagThisSession;
  bool _mutatedLocally = false;

  SharedPreferencesService get _prefs => ref.read(sharedPreferencesServiceProvider);
  GitHubReleaseService get _releaseService => ref.read(githubReleaseServiceProvider);
  IUpdateInstaller get _installer => ref.read(updateInstallerProvider);
  DateTime Function() get _clock => ref.read(updateClockProvider);

  @override
  AppUpdateState build() {
    _loadFuture = null;
    _inFlightCheck = null;
    _downloadCancelToken = null;
    _mutatedLocally = false;

    ref.onDispose(() {
      _downloadCancelToken?.cancel('Disposed');
      _downloadCancelToken = null;
    });

    unawaited(ensureLoaded());
    return const AppUpdateState();
  }

  /// Loads persisted update settings and any previously cached release from
  /// local storage without making any network requests.
  Future<void> ensureLoaded() {
    return _loadFuture ??= _loadInternal();
  }

  Future<void> _loadInternal() async {
    try {
      final results = await Future.wait<Object?>([
        _prefs.getData(frequencyKey),
        _prefs.getBool(includePrereleasesKey),
        _prefs.getData(lastCheckedAtKey),
        _prefs.getData(skippedTagKey),
        _prefs.getData(etagKey),
        _prefs.getData(cachedReleaseKey),
        _resolveCurrentVersion(),
      ]);

      if (!ref.mounted) return;

      final freqRaw = results[0] as String?;
      final includePre = results[1] as bool?;
      final lastCheckedRaw = results[2] as String?;
      final skippedTag = results[3] as String?;
      final etag = results[4] as String?;
      final cachedReleaseRaw = results[5] as String?;
      final currentVersion = results[6] as AppVersionInfo;

      GitHubRelease? cachedRelease;
      if (cachedReleaseRaw != null && cachedReleaseRaw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(cachedReleaseRaw);
          if (decoded is Map) {
            cachedRelease = GitHubRelease.fromGitHubJson(decoded.map((k, v) => MapEntry(k.toString(), v)));
          }
        } catch (e) {
          Log.d('Ignoring malformed cached release payload: $e');
        }
      }

      final loadedSettings = _mutatedLocally
          ? state.settings.copyWith(lastCheckedAt: DateTime.tryParse(lastCheckedRaw ?? '')?.toUtc(), etag: etag)
          : UpdateSettings(
              frequency: UpdateCheckFrequency.fromStorageKey(freqRaw),
              includePrereleases: includePre ?? false,
              lastCheckedAt: DateTime.tryParse(lastCheckedRaw ?? '')?.toUtc(),
              skippedTag: (skippedTag == null || skippedTag.trim().isEmpty) ? null : skippedTag.trim(),
              etag: (etag == null || etag.trim().isEmpty) ? null : etag.trim(),
            );

      final evaluated = await _evaluateRelease(
        currentVersion: currentVersion,
        release: cachedRelease,
        lastCheckedAt: loadedSettings.lastCheckedAt,
      );
      if (!ref.mounted) return;

      state = state.copyWith(
        settings: loadedSettings,
        currentVersion: currentVersion,
        latestRelease: cachedRelease,
        recommendedAsset: evaluated.recommendedAsset,
        clearRecommendedAsset: evaluated.recommendedAsset == null,
        status: evaluated.status,
        hasLoadedSettings: true,
      );
    } catch (e) {
      Log.d('Update settings load fallback: $e');
      if (ref.mounted) {
        state = state.copyWith(hasLoadedSettings: true);
      }
    }
  }

  /// Runs a silent periodic check if and only if the configured schedule
  /// (`Daily`, `Weekly`, `Monthly`) is due. Returns the [GitHubRelease] if a
  /// new, unskipped update was discovered that has not been notified yet in
  /// this session; otherwise returns `null`.
  Future<GitHubRelease?> checkIfDue() async {
    await ensureLoaded();
    if (!ref.mounted) return null;

    final now = _clock().toUtc();
    if (!state.settings.isDue(now)) return null;

    final release = await checkForUpdates(manual: false);
    if (!ref.mounted || release == null) return null;
    if (!state.hasAvailableUpdate) return null;
    if (_notifiedTagThisSession == release.tagName) return null;

    _notifiedTagThisSession = release.tagName;
    return release;
  }

  /// Queries GitHub Releases for the newest version.
  ///
  /// When [manual] is `false` (periodic background check), network and rate
  /// limit errors are handled quietly without overwriting cached state or
  /// surfacing error banners.
  Future<GitHubRelease?> checkForUpdates({bool manual = true}) async {
    await ensureLoaded();
    if (!ref.mounted) return null;

    final existing = _inFlightCheck;
    if (existing != null) return existing;

    final future = _performCheck(manual: manual);
    _inFlightCheck = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightCheck, future)) {
        _inFlightCheck = null;
      }
    }
  }

  Future<GitHubRelease?> _performCheck({required bool manual}) async {
    final previousStatus = state.status;
    final previousRelease = state.latestRelease;

    if (manual) {
      state = state.copyWith(status: UpdateCheckStatus.checking, clearErrorMessage: true, clearRateLimitResetAt: true);
    }

    try {
      final currentVersion = await _resolveCurrentVersion();
      if (!ref.mounted) return null;

      final result = await _releaseService.fetchLatestRelease(
        includePrereleases: state.settings.includePrereleases,
        etag: state.settings.etag,
        cachedRelease: state.latestRelease,
        appVersion: currentVersion.hasVersion ? currentVersion.version : null,
      );
      if (!ref.mounted) return null;

      final checkedAt = _clock().toUtc();
      final release = result.release;
      final evaluated = await _evaluateRelease(currentVersion: currentVersion, release: release, lastCheckedAt: checkedAt);
      if (!ref.mounted) return null;

      final updatedSettings = state.settings.copyWith(lastCheckedAt: checkedAt, etag: result.etag, clearEtag: result.etag == null);

      final releaseChanged = release?.tagName != previousRelease?.tagName;
      state = state.copyWith(
        settings: updatedSettings,
        currentVersion: currentVersion,
        latestRelease: release,
        clearLatestRelease: release == null,
        recommendedAsset: evaluated.recommendedAsset,
        clearRecommendedAsset: evaluated.recommendedAsset == null,
        status: evaluated.status,
        download: releaseChanged ? const UpdateDownloadState() : state.download,
        clearErrorMessage: true,
        clearRateLimitResetAt: true,
      );

      await _persistCheckMetadata(checkedAt: checkedAt, etag: result.etag, release: release);
      return state.status == UpdateCheckStatus.updateAvailable ? release : null;
    } on UpdateRateLimitException catch (e) {
      Log.d('GitHub update check rate-limited: ${e.message}');
      if (!ref.mounted) return null;
      if (manual) {
        state = state.copyWith(status: UpdateCheckStatus.error, errorMessage: e.message, rateLimitResetAt: e.resetAt);
      } else {
        state = state.copyWith(status: previousStatus, rateLimitResetAt: e.resetAt);
      }
      return null;
    } on UserFacingException catch (e) {
      Log.d('GitHub update check failed: ${e.message}');
      if (!ref.mounted) return null;
      if (manual) {
        state = state.copyWith(status: UpdateCheckStatus.error, errorMessage: e.message);
      } else {
        state = state.copyWith(status: previousStatus);
      }
      return null;
    } catch (e) {
      Log.d('Unexpected update check failure: $e');
      if (!ref.mounted) return null;
      if (manual) {
        state = state.copyWith(status: UpdateCheckStatus.error, errorMessage: 'Could not check GitHub Releases right now.');
      } else {
        state = state.copyWith(status: previousStatus);
      }
      return null;
    }
  }

  /// Updates the periodic check frequency (`Daily`, `Weekly`, `Monthly`, `Never (Manual)`).
  Future<void> setFrequency(UpdateCheckFrequency frequency) async {
    _mutatedLocally = true;
    state = state.copyWith(settings: state.settings.copyWith(frequency: frequency));
    try {
      await _prefs.saveData(frequencyKey, frequency.storageKey);
    } catch (e) {
      Log.d('Failed to persist update check frequency: $e');
    }
  }

  /// Toggles whether pre-release tags (alpha/beta/rc) are eligible for updates.
  Future<void> setIncludePrereleases(bool include) async {
    _mutatedLocally = true;
    state = state.copyWith(settings: state.settings.copyWith(includePrereleases: include, clearEtag: true));
    try {
      await _prefs.saveBool(includePrereleasesKey, include);
      await _prefs.removeData(etagKey);
    } catch (e) {
      Log.d('Failed to persist includePrereleases preference: $e');
    }
  }

  /// Marks a release tag as skipped so update badges and prompts stay quiet
  /// until a newer tag is published.
  Future<void> skipVersion(String tagName) async {
    final trimmed = tagName.trim();
    if (trimmed.isEmpty) return;
    _mutatedLocally = true;
    state = state.copyWith(settings: state.settings.copyWith(skippedTag: trimmed));
    try {
      await _prefs.saveData(skippedTagKey, trimmed);
    } catch (e) {
      Log.d('Failed to persist skipped update tag: $e');
    }
  }

  /// Clears any previously skipped release tag.
  Future<void> clearSkippedVersion() async {
    _mutatedLocally = true;
    state = state.copyWith(settings: state.settings.copyWith(clearSkippedTag: true));
    try {
      await _prefs.removeData(skippedTagKey);
    } catch (e) {
      Log.d('Failed to clear skipped update tag: $e');
    }
  }

  /// Streams [asset] to disk with live progress and SHA-256 verification.
  Future<DownloadedUpdateFile?> downloadAsset(ReleaseAsset asset) async {
    if (state.download.isActive) return null;

    _downloadCancelToken?.cancel('Superseded');
    final cancelToken = CancelToken();
    _downloadCancelToken = cancelToken;

    state = state.copyWith(
      download: UpdateDownloadState(
        phase: UpdateDownloadPhase.downloading,
        asset: asset,
        receivedBytes: 0,
        totalBytes: asset.sizeBytes,
        bytesPerSecond: 0,
      ),
    );

    try {
      final downloaded = await _releaseService.downloadAsset(
        asset,
        release: state.latestRelease,
        cancelToken: cancelToken,
        onProgress: ({required receivedBytes, required totalBytes, required bytesPerSecond}) {
          if (!ref.mounted) return;
          state = state.copyWith(
            download: state.download.copyWith(
              phase: UpdateDownloadPhase.downloading,
              receivedBytes: receivedBytes,
              totalBytes: totalBytes,
              bytesPerSecond: bytesPerSecond,
            ),
          );
        },
        onVerifying: () {
          if (!ref.mounted) return;
          state = state.copyWith(download: state.download.copyWith(phase: UpdateDownloadPhase.verifying));
        },
      );

      if (!ref.mounted) return null;
      state = state.copyWith(
        download: UpdateDownloadState(
          phase: UpdateDownloadPhase.completed,
          asset: asset,
          receivedBytes: downloaded.bytesWritten,
          totalBytes: downloaded.bytesWritten,
          downloadedFilePath: downloaded.filePath,
          checksumVerified: downloaded.checksumVerified ? true : null,
        ),
      );
      return downloaded;
    } on DioException catch (e) {
      if (!ref.mounted) return null;
      if (CancelToken.isCancel(e)) {
        state = state.copyWith(download: const UpdateDownloadState(phase: UpdateDownloadPhase.cancelled));
        return null;
      }
      state = state.copyWith(
        download: state.download.copyWith(phase: UpdateDownloadPhase.failed, errorMessage: e.message ?? 'Download failed.'),
      );
      return null;
    } on UserFacingException catch (e) {
      if (!ref.mounted) return null;
      state = state.copyWith(
        download: state.download.copyWith(
          phase: UpdateDownloadPhase.failed,
          errorMessage: e.message,
          checksumVerified: e.message.contains('SHA-256') ? false : null,
        ),
      );
      return null;
    } catch (e) {
      Log.w('Unexpected update download failure: $e');
      if (!ref.mounted) return null;
      state = state.copyWith(
        download: state.download.copyWith(phase: UpdateDownloadPhase.failed, errorMessage: 'Could not download update package.'),
      );
      return null;
    } finally {
      if (identical(_downloadCancelToken, cancelToken)) {
        _downloadCancelToken = null;
      }
    }
  }

  /// Cancels any active update download and cleans up temporary `.part` data.
  void cancelDownload() {
    _downloadCancelToken?.cancel('Cancelled by user');
    _downloadCancelToken = null;
    if (state.download.isActive) {
      state = state.copyWith(download: const UpdateDownloadState(phase: UpdateDownloadPhase.cancelled));
    }
  }

  /// Launches the downloaded installer/APK or reveals an archive in the file manager.
  Future<UpdateInstallOutcome> launchDownloadedUpdate() async {
    final filePath = state.download.downloadedFilePath;
    if (filePath == null || filePath.isEmpty) {
      throw const UserFacingException('No downloaded update is ready to install.');
    }
    return _installer.launchDownloadedUpdate(filePath);
  }

  /// Reveals the downloaded update package in the OS file manager.
  Future<void> revealDownloadedUpdate() async {
    final filePath = state.download.downloadedFilePath;
    if (filePath == null || filePath.isEmpty) {
      throw const UserFacingException('No downloaded update file available.');
    }
    await _installer.revealDownloadedFile(filePath);
  }

  /// Opens Android's "Install unknown apps" permission screen.
  Future<void> openUnknownSourcesSettings() => _installer.openUnknownSourcesSettings();

  /// Opens the current release page (or all releases if none fetched) on GitHub.
  Future<void> openReleasePage({String? urlOverride}) async {
    final target = urlOverride ?? state.latestRelease?.htmlUrl ?? ref.read(updateConfigProvider).releasesPageUrl;
    await _installer.openExternalUrl(target);
  }

  Future<AppVersionInfo> _resolveCurrentVersion() async {
    try {
      return await ref.read(appVersionInfoProvider.future);
    } catch (_) {
      return AppVersionInfo.unknown;
    }
  }

  Future<({UpdateCheckStatus status, ReleaseAsset? recommendedAsset})> _evaluateRelease({
    required AppVersionInfo currentVersion,
    required GitHubRelease? release,
    required DateTime? lastCheckedAt,
  }) async {
    if (release == null) {
      return (status: lastCheckedAt != null ? UpdateCheckStatus.upToDate : UpdateCheckStatus.idle, recommendedAsset: null);
    }

    final installedSemVer = currentVersion.hasVersion
        ? SemanticVersion.tryParse(currentVersion.version, buildNumberOverride: currentVersion.buildNumber)
        : null;

    final isNewer = installedSemVer != null ? release.isNewerThan(installedSemVer) : false;

    final platform = ref.read(updateTargetPlatformProvider);
    final isPortable = ref.read(portableModeConfigProvider).isPortable;
    final abis = platform == UpdateTargetPlatform.android ? await _installer.getSupportedAbis() : const <String>[];
    final asset = PlatformAssetMatcher.selectBestAsset(release.assets, platform: platform, supportedAbis: abis, isPortableMode: isPortable);

    return (
      status: isNewer ? UpdateCheckStatus.updateAvailable : (lastCheckedAt != null ? UpdateCheckStatus.upToDate : UpdateCheckStatus.idle),
      recommendedAsset: asset,
    );
  }

  Future<void> _persistCheckMetadata({required DateTime checkedAt, required String? etag, required GitHubRelease? release}) async {
    try {
      await _prefs.saveData(lastCheckedAtKey, checkedAt.toUtc().toIso8601String());
      if (etag != null && etag.trim().isNotEmpty) {
        await _prefs.saveData(etagKey, etag.trim());
      } else {
        await _prefs.removeData(etagKey);
      }
      if (release != null) {
        await _prefs.saveData(cachedReleaseKey, jsonEncode(release.toJson()));
      } else {
        await _prefs.removeData(cachedReleaseKey);
      }
    } catch (e) {
      Log.d('Failed to persist update check metadata: $e');
    }
  }
}

final appUpdateProvider = NotifierProvider<AppUpdateNotifier, AppUpdateState>(AppUpdateNotifier.new);
