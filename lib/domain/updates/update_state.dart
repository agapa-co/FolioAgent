import 'package:folio_agent/domain/common/app_version_info.dart';
import 'package:folio_agent/domain/updates/github_release.dart';
import 'package:folio_agent/domain/updates/update_check_frequency.dart';

/// Repository configuration for a GitHub Releases update source.
class AppUpdateConfig {
  const AppUpdateConfig({
    required this.owner,
    required this.repo,
    this.apiBaseUrl = 'https://api.github.com',
    this.webBaseUrl = 'https://github.com',
    this.userAgentPrefix = 'FolioAgent',
  });

  final String owner;
  final String repo;
  final String apiBaseUrl;
  final String webBaseUrl;
  final String userAgentPrefix;

  String get repositorySlug => '$owner/$repo';

  String get releasesPageUrl => '$webBaseUrl/$owner/$repo/releases';

  String get latestReleaseApiUrl => '$apiBaseUrl/repos/$owner/$repo/releases/latest';

  String get releasesListApiUrl => '$apiBaseUrl/repos/$owner/$repo/releases';
}

/// Persisted user preferences and metadata for periodic update checks.
class UpdateSettings {
  const UpdateSettings({
    this.frequency = UpdateCheckFrequency.weekly,
    this.includePrereleases = false,
    this.lastCheckedAt,
    this.skippedTag,
    this.etag,
  });

  final UpdateCheckFrequency frequency;
  final bool includePrereleases;
  final DateTime? lastCheckedAt;
  final String? skippedTag;
  final String? etag;

  bool isDue(DateTime now) => frequency.isDue(lastCheckedAt: lastCheckedAt, now: now);

  DateTime? get nextCheckAt => frequency.nextCheckAt(lastCheckedAt);

  UpdateSettings copyWith({
    UpdateCheckFrequency? frequency,
    bool? includePrereleases,
    DateTime? lastCheckedAt,
    bool clearLastCheckedAt = false,
    String? skippedTag,
    bool clearSkippedTag = false,
    String? etag,
    bool clearEtag = false,
  }) {
    return UpdateSettings(
      frequency: frequency ?? this.frequency,
      includePrereleases: includePrereleases ?? this.includePrereleases,
      lastCheckedAt: clearLastCheckedAt ? null : (lastCheckedAt ?? this.lastCheckedAt),
      skippedTag: clearSkippedTag ? null : (skippedTag ?? this.skippedTag),
      etag: clearEtag ? null : (etag ?? this.etag),
    );
  }
}

/// High-level status of the app update checker.
enum UpdateCheckStatus { idle, checking, upToDate, updateAvailable, error }

/// Lifecycle phase for an in-app update package download.
enum UpdateDownloadPhase { idle, downloading, verifying, completed, failed, cancelled }

/// Reactive state for an in-app update asset download + SHA-256 verification.
class UpdateDownloadState {
  const UpdateDownloadState({
    this.phase = UpdateDownloadPhase.idle,
    this.asset,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0,
    this.downloadedFilePath,
    this.checksumVerified,
    this.errorMessage,
  });

  final UpdateDownloadPhase phase;
  final ReleaseAsset? asset;
  final int receivedBytes;
  final int totalBytes;
  final double bytesPerSecond;
  final String? downloadedFilePath;

  /// `true` when SHA-256 matched `SHA256SUMS.txt` or GitHub's `digest`,
  /// `null` when no checksum was published, `false` on mismatch.
  final bool? checksumVerified;
  final String? errorMessage;

  bool get isActive => phase == UpdateDownloadPhase.downloading || phase == UpdateDownloadPhase.verifying;

  bool get isCompleted => phase == UpdateDownloadPhase.completed && downloadedFilePath != null;

  double? get progress {
    if (totalBytes <= 0) return null;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  UpdateDownloadState copyWith({
    UpdateDownloadPhase? phase,
    ReleaseAsset? asset,
    bool clearAsset = false,
    int? receivedBytes,
    int? totalBytes,
    double? bytesPerSecond,
    String? downloadedFilePath,
    bool clearDownloadedFilePath = false,
    bool? checksumVerified,
    bool clearChecksumVerified = false,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return UpdateDownloadState(
      phase: phase ?? this.phase,
      asset: clearAsset ? null : (asset ?? this.asset),
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
      downloadedFilePath: clearDownloadedFilePath ? null : (downloadedFilePath ?? this.downloadedFilePath),
      checksumVerified: clearChecksumVerified ? null : (checksumVerified ?? this.checksumVerified),
      errorMessage: clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Complete immutable UI & controller state for the Updates section.
class AppUpdateState {
  const AppUpdateState({
    this.settings = const UpdateSettings(),
    this.status = UpdateCheckStatus.idle,
    this.currentVersion = AppVersionInfo.unknown,
    this.latestRelease,
    this.recommendedAsset,
    this.download = const UpdateDownloadState(),
    this.errorMessage,
    this.rateLimitResetAt,
    this.hasLoadedSettings = false,
  });

  final UpdateSettings settings;
  final UpdateCheckStatus status;
  final AppVersionInfo currentVersion;
  final GitHubRelease? latestRelease;
  final ReleaseAsset? recommendedAsset;
  final UpdateDownloadState download;
  final String? errorMessage;
  final DateTime? rateLimitResetAt;
  final bool hasLoadedSettings;

  bool get isChecking => status == UpdateCheckStatus.checking;

  bool get isLatestSkipped => latestRelease != null && settings.skippedTag != null && settings.skippedTag == latestRelease!.tagName;

  /// `true` when a newer version is available and has not been skipped by the user.
  bool get hasAvailableUpdate => status == UpdateCheckStatus.updateAvailable && latestRelease != null && !isLatestSkipped;

  AppUpdateState copyWith({
    UpdateSettings? settings,
    UpdateCheckStatus? status,
    AppVersionInfo? currentVersion,
    GitHubRelease? latestRelease,
    bool clearLatestRelease = false,
    ReleaseAsset? recommendedAsset,
    bool clearRecommendedAsset = false,
    UpdateDownloadState? download,
    String? errorMessage,
    bool clearErrorMessage = false,
    DateTime? rateLimitResetAt,
    bool clearRateLimitResetAt = false,
    bool? hasLoadedSettings,
  }) {
    return AppUpdateState(
      settings: settings ?? this.settings,
      status: status ?? this.status,
      currentVersion: currentVersion ?? this.currentVersion,
      latestRelease: clearLatestRelease ? null : (latestRelease ?? this.latestRelease),
      recommendedAsset: clearRecommendedAsset ? null : (recommendedAsset ?? this.recommendedAsset),
      download: download ?? this.download,
      errorMessage: clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      rateLimitResetAt: clearRateLimitResetAt ? null : (rateLimitResetAt ?? this.rateLimitResetAt),
      hasLoadedSettings: hasLoadedSettings ?? this.hasLoadedSettings,
    );
  }
}

/// Outcome of attempting to install or launch a downloaded update package.
enum UpdateInstallOutcome { launched, revealedInFolder, permissionRequired }

/// Pure-Dart platform port for opening GitHub URLs, inspecting Android ABIs,
/// and launching downloaded installers/APKs.
abstract interface class IUpdateInstaller {
  /// Whether the platform can highlight a downloaded file in its file manager.
  bool get supportsRevealInFolder;

  /// Whether the platform supports triggering an in-app APK package installer.
  bool get supportsDirectApkInstall;

  /// Opens an `https://` release or download URL in the system browser.
  Future<void> openExternalUrl(String url);

  /// Launches a downloaded installer or archive via the OS shell / APK installer.
  Future<UpdateInstallOutcome> launchDownloadedUpdate(String filePath);

  /// Opens the OS file manager highlighting [filePath] when supported.
  Future<void> revealDownloadedFile(String filePath);

  /// Opens Android's "Install unknown apps" settings screen for this app.
  Future<void> openUnknownSourcesSettings();

  /// Returns device CPU ABIs in priority order (e.g. `['arm64-v8a', 'armeabi-v7a']`)
  /// on Android, or an empty list on platforms that don't expose ABIs.
  Future<List<String>> getSupportedAbis();
}
