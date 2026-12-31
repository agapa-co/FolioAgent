/// Parsed semantic version supporting standard SemVer 2.0.0 strings, `+build`
/// metadata, and CI tag conventions such as `v0.4.0-build.17`.
///
/// Pure Dart with zero Flutter or platform dependencies so it can be reused
/// directly across any Dart/Flutter project.
class SemanticVersion implements Comparable<SemanticVersion> {
  const SemanticVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.preRelease,
    this.buildNumber,
    this.buildMetadata,
    this.raw = '',
  });

  final int major;
  final int minor;
  final int patch;

  /// Optional SemVer pre-release label (e.g. `beta.1`, `rc.2`).
  ///
  /// CI build-suffix tags like `v0.4.0-build.17` map `17` onto [buildNumber]
  /// with `preRelease == null` so they compare properly against installed
  /// `pubspec.yaml` versions like `0.4.0+16`.
  final String? preRelease;

  /// Optional numeric build number extracted from `+17` or `-build.17`.
  final int? buildNumber;

  /// Optional raw build metadata string after `+`.
  final String? buildMetadata;

  /// Original unparsed input string.
  final String raw;

  bool get isPrerelease => preRelease != null && preRelease!.isNotEmpty;

  static final RegExp _versionPattern = RegExp(
    r'(?:^|[^0-9A-Za-z])v?(\d+)\.(\d+)(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?(?:\+([0-9A-Za-z.-]+))?$',
  );

  static final RegExp _ciBuildSuffixPattern = RegExp(r'^build\.?(\d+)$', caseSensitive: false);

  /// Parses a version string or GitHub release tag such as:
  /// - `v0.4.0`
  /// - `0.4.0+17`
  /// - `v0.4.0-build.17`
  /// - `v1.2.0-beta.2+42`
  /// - `release-v2.1`
  ///
  /// Returns `null` if no valid semantic version can be extracted.
  static SemanticVersion? tryParse(String? input, {String? buildNumberOverride}) {
    if (input == null) return null;
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;

    final match = _versionPattern.firstMatch(trimmed);
    if (match == null) return null;

    final major = int.tryParse(match.group(1) ?? '');
    final minor = int.tryParse(match.group(2) ?? '');
    final patch = match.group(3) != null ? int.tryParse(match.group(3)!) : 0;
    if (major == null || minor == null || patch == null) return null;

    var preRelease = match.group(4)?.trim();
    final buildMeta = match.group(5)?.trim();
    int? buildNum;

    // Interpret `-build.<N>` as a numeric build suffix rather than a pre-release
    // so CI release tags (`v0.4.0-build.18`) compare cleanly against `0.4.0+17`.
    if (preRelease != null && preRelease.isNotEmpty) {
      final ciBuildMatch = _ciBuildSuffixPattern.firstMatch(preRelease);
      if (ciBuildMatch != null) {
        buildNum = int.tryParse(ciBuildMatch.group(1)!);
        preRelease = null;
      }
    }

    if (buildMeta != null && buildMeta.isNotEmpty) {
      final firstToken = buildMeta.split('.').first;
      buildNum ??= int.tryParse(firstToken);
    }

    if (buildNumberOverride != null && buildNumberOverride.trim().isNotEmpty) {
      buildNum = int.tryParse(buildNumberOverride.trim()) ?? buildNum;
    }

    return SemanticVersion(
      major: major,
      minor: minor,
      patch: patch,
      preRelease: (preRelease == null || preRelease.isEmpty) ? null : preRelease,
      buildNumber: buildNum,
      buildMetadata: (buildMeta == null || buildMeta.isEmpty) ? null : buildMeta,
      raw: trimmed,
    );
  }

  /// Canonical display string, e.g. `0.4.0`, `0.4.0-beta.1`, or `0.4.0+17`.
  String get canonical {
    final core = '$major.$minor.$patch';
    final withPre = isPrerelease ? '$core-$preRelease' : core;
    if (buildNumber != null) return '$withPre+$buildNumber';
    if (buildMetadata != null && buildMetadata!.isNotEmpty) return '$withPre+$buildMetadata';
    return withPre;
  }

  /// Human-friendly label prefixed with `v`, e.g. `v0.4.0 (17)` or `v0.4.0-beta.1`.
  String get displayLabel {
    final core = isPrerelease ? 'v$major.$minor.$patch-$preRelease' : 'v$major.$minor.$patch';
    return buildNumber != null ? '$core ($buildNumber)' : core;
  }

  bool isNewerThan(SemanticVersion other) => compareTo(other) > 0;

  @override
  int compareTo(SemanticVersion other) {
    final majorCmp = major.compareTo(other.major);
    if (majorCmp != 0) return majorCmp;

    final minorCmp = minor.compareTo(other.minor);
    if (minorCmp != 0) return minorCmp;

    final patchCmp = patch.compareTo(other.patch);
    if (patchCmp != 0) return patchCmp;

    // SemVer 2.0.0 §11.3: a normal version has higher precedence than a pre-release.
    if (!isPrerelease && other.isPrerelease) return 1;
    if (isPrerelease && !other.isPrerelease) return -1;

    if (isPrerelease && other.isPrerelease) {
      final preCmp = _comparePreRelease(preRelease!, other.preRelease!);
      if (preCmp != 0) return preCmp;
    }

    // Build number tie-breaker when both sides provide a numeric build number.
    if (buildNumber != null && other.buildNumber != null) {
      return buildNumber!.compareTo(other.buildNumber!);
    }
    return 0;
  }

  static int _comparePreRelease(String a, String b) {
    final aParts = a.split('.');
    final bParts = b.split('.');
    final minLen = aParts.length < bParts.length ? aParts.length : bParts.length;

    for (var i = 0; i < minLen; i++) {
      final aSeg = aParts[i];
      final bSeg = bParts[i];
      if (aSeg == bSeg) continue;

      final aNum = int.tryParse(aSeg);
      final bNum = int.tryParse(bSeg);
      if (aNum != null && bNum != null) {
        return aNum.compareTo(bNum);
      }
      // Numeric identifiers always have lower precedence than non-numeric.
      if (aNum != null) return -1;
      if (bNum != null) return 1;
      return aSeg.compareTo(bSeg);
    }

    return aParts.length.compareTo(bParts.length);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SemanticVersion &&
        other.major == major &&
        other.minor == minor &&
        other.patch == patch &&
        other.preRelease == preRelease &&
        other.buildNumber == buildNumber;
  }

  @override
  int get hashCode => Object.hash(major, minor, patch, preRelease, buildNumber);

  @override
  String toString() => canonical;
}
