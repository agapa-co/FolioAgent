/// Immutable runtime application version metadata sourced from the platform
/// package bundle (`pubspec.yaml` version and build number).
class AppVersionInfo {
  const AppVersionInfo({required this.appName, required this.packageName, required this.version, required this.buildNumber});

  /// Sentinel value used when platform package metadata is unavailable (e.g. in
  /// headless tests without a registered plugin channel).
  static const AppVersionInfo unknown = AppVersionInfo(appName: 'FolioAgent', packageName: 'folio_agent', version: '', buildNumber: '');

  final String appName;
  final String packageName;
  final String version;
  final String buildNumber;

  bool get hasVersion => version.trim().isNotEmpty;

  /// Display name falling back to `FolioAgent` when platform app name is blank.
  String get displayAppName => appName.trim().isNotEmpty ? appName.trim() : 'FolioAgent';

  /// Short version label, e.g. `v0.2.1`, or empty when unavailable.
  String get shortLabel => hasVersion ? 'v${version.trim()}' : '';

  /// Human-readable version with build number, e.g. `v0.2.1 (13)`.
  String get fullLabel {
    if (!hasVersion) return '';
    final build = buildNumber.trim();
    return build.isNotEmpty ? 'v${version.trim()} ($build)' : 'v${version.trim()}';
  }

  /// Semver+build string, e.g. `0.2.1+13`, or empty when unavailable.
  String get versionWithBuild {
    if (!hasVersion) return '';
    final build = buildNumber.trim();
    return build.isNotEmpty ? '${version.trim()}+$build' : version.trim();
  }

  /// Formatted summary suitable for copying into bug reports, e.g.
  /// `FolioAgent v0.2.1 (13)`.
  String get copyableSummary => hasVersion ? '$displayAppName $fullLabel' : displayAppName;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AppVersionInfo &&
        other.appName == appName &&
        other.packageName == packageName &&
        other.version == version &&
        other.buildNumber == buildNumber;
  }

  @override
  int get hashCode => Object.hash(appName, packageName, version, buildNumber);

  @override
  String toString() => 'AppVersionInfo(appName: $appName, packageName: $packageName, version: $version, buildNumber: $buildNumber)';
}
