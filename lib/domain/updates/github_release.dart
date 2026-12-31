import 'package:folio_agent/domain/updates/semantic_version.dart';

/// Supported target platforms for matching downloadable GitHub Release assets.
enum UpdateTargetPlatform { android, windows, linux, macos, ios, web, unknown }

/// A single downloadable file attached to a GitHub Release.
class ReleaseAsset {
  const ReleaseAsset({
    required this.id,
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
    this.contentType = 'application/octet-stream',
    this.downloadCount = 0,
    this.sha256,
  });

  final int id;
  final String name;
  final String downloadUrl;
  final int sizeBytes;
  final String contentType;
  final int downloadCount;

  /// Optional lowercase hex SHA-256 checksum (parsed from GitHub's `digest`
  /// field when present, or enriched from `SHA256SUMS.txt`).
  final String? sha256;

  /// Whether this file is a checksum manifest rather than an app package.
  bool get isChecksumManifest {
    final lower = name.toLowerCase();
    return lower == 'sha256sums.txt' ||
        lower == 'sha256sums' ||
        lower == 'checksums.txt' ||
        lower.endsWith('.sha256') ||
        lower.endsWith('.sha256sum');
  }

  /// Whether this asset uses a secure `https://` download URL.
  bool get hasSecureDownloadUrl {
    final uri = Uri.tryParse(downloadUrl);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
  }

  ReleaseAsset copyWith({String? sha256}) {
    return ReleaseAsset(
      id: id,
      name: name,
      downloadUrl: downloadUrl,
      sizeBytes: sizeBytes,
      contentType: contentType,
      downloadCount: downloadCount,
      sha256: sha256 ?? this.sha256,
    );
  }

  factory ReleaseAsset.fromGitHubJson(Map<String, dynamic> json) {
    final digestRaw = json['digest']?.toString().trim();
    String? sha256;
    if (digestRaw != null && digestRaw.toLowerCase().startsWith('sha256:')) {
      final candidate = digestRaw.substring(7).trim().toLowerCase();
      if (RegExp(r'^[0-9a-f]{64}$').hasMatch(candidate)) {
        sha256 = candidate;
      }
    }

    return ReleaseAsset(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: json['name']?.toString() ?? '',
      downloadUrl: json['browser_download_url']?.toString() ?? '',
      sizeBytes: (json['size'] as num?)?.toInt() ?? 0,
      contentType: json['content_type']?.toString() ?? 'application/octet-stream',
      downloadCount: (json['download_count'] as num?)?.toInt() ?? 0,
      sha256: sha256 ?? json['sha256']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'browser_download_url': downloadUrl,
    'size': sizeBytes,
    'content_type': contentType,
    'download_count': downloadCount,
    if (sha256 != null) 'sha256': sha256,
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ReleaseAsset &&
        other.id == id &&
        other.name == name &&
        other.downloadUrl == downloadUrl &&
        other.sizeBytes == sizeBytes &&
        other.sha256 == sha256;
  }

  @override
  int get hashCode => Object.hash(id, name, downloadUrl, sizeBytes, sha256);
}

/// Immutable representation of a GitHub Release returned by the Releases API.
class GitHubRelease {
  const GitHubRelease({
    required this.tagName,
    required this.name,
    required this.body,
    required this.htmlUrl,
    this.publishedAt,
    this.isPrerelease = false,
    this.isDraft = false,
    this.assets = const [],
  });

  final String tagName;
  final String name;
  final String body;
  final String htmlUrl;
  final DateTime? publishedAt;
  final bool isPrerelease;
  final bool isDraft;
  final List<ReleaseAsset> assets;

  /// Human-readable title falling back to [tagName] when release name is empty.
  String get displayTitle => name.trim().isNotEmpty ? name.trim() : tagName.trim();

  /// Parsed semantic version derived from [tagName] (falling back to [name]).
  SemanticVersion? get parsedVersion => SemanticVersion.tryParse(tagName) ?? SemanticVersion.tryParse(name);

  /// Downloadable packages excluding checksum manifest files.
  List<ReleaseAsset> get downloadableAssets => [
    for (final asset in assets)
      if (!asset.isChecksumManifest && asset.hasSecureDownloadUrl) asset,
  ];

  /// Optional `SHA256SUMS.txt` or `.sha256` manifest attached to the release.
  ReleaseAsset? get checksumAsset {
    for (final asset in assets) {
      if (asset.isChecksumManifest && asset.hasSecureDownloadUrl) return asset;
    }
    return null;
  }

  /// Whether this release is newer than [installedVersion].
  bool isNewerThan(SemanticVersion installedVersion) {
    final candidate = parsedVersion;
    if (candidate == null) return false;
    return candidate.isNewerThan(installedVersion);
  }

  factory GitHubRelease.fromGitHubJson(Map<String, dynamic> json) {
    final rawAssets = json['assets'];
    final assets = <ReleaseAsset>[
      if (rawAssets is List)
        for (final item in rawAssets)
          if (item is Map) ReleaseAsset.fromGitHubJson(item.map((k, v) => MapEntry(k.toString(), v))),
    ];
    final tagName = json['tag_name']?.toString().trim() ?? '';
    final rawName = json['name']?.toString().trim() ?? '';

    return GitHubRelease(
      tagName: tagName,
      name: rawName.isNotEmpty ? rawName : tagName,
      body: json['body']?.toString() ?? '',
      htmlUrl: json['html_url']?.toString() ?? '',
      publishedAt: DateTime.tryParse(json['published_at']?.toString() ?? '')?.toUtc(),
      isPrerelease: json['prerelease'] as bool? ?? false,
      isDraft: json['draft'] as bool? ?? false,
      assets: List<ReleaseAsset>.unmodifiable(assets),
    );
  }

  Map<String, dynamic> toJson() => {
    'tag_name': tagName,
    'name': name,
    'body': body,
    'html_url': htmlUrl,
    'published_at': publishedAt?.toUtc().toIso8601String(),
    'prerelease': isPrerelease,
    'draft': isDraft,
    'assets': [for (final a in assets) a.toJson()],
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is GitHubRelease &&
        other.tagName == tagName &&
        other.name == name &&
        other.body == body &&
        other.htmlUrl == htmlUrl &&
        other.publishedAt == publishedAt &&
        other.isPrerelease == isPrerelease &&
        other.isDraft == isDraft &&
        other.assets.length == assets.length;
  }

  @override
  int get hashCode => Object.hash(tagName, name, body, htmlUrl, publishedAt, isPrerelease, isDraft, assets.length);
}

/// Parses standard `sha256sum` text manifests (`<64-hex> <filename>` or
/// `<64-hex> *<filename>`) into a filename -> lowercase SHA-256 map.
class ChecksumManifestParser {
  ChecksumManifestParser._();

  static final RegExp _linePattern = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$');

  static Map<String, String> parse(String content) {
    final result = <String, String>{};
    for (final rawLine in content.replaceAll('\r\n', '\n').split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final match = _linePattern.firstMatch(line);
      if (match == null) continue;
      final hash = match.group(1)!.toLowerCase();
      final rawFile = match.group(2)!.trim();
      final normalizedName = rawFile.split('/').last.split(r'\').last;
      if (normalizedName.isNotEmpty) {
        result[normalizedName] = hash;
      }
    }
    return Map<String, String>.unmodifiable(result);
  }
}

/// Selects the best matching [ReleaseAsset] for the active platform, CPU ABI,
/// and installation mode (e.g. Windows Portable Mode vs Installer).
class PlatformAssetMatcher {
  PlatformAssetMatcher._();

  static ReleaseAsset? selectBestAsset(
    List<ReleaseAsset> assets, {
    required UpdateTargetPlatform platform,
    List<String> supportedAbis = const [],
    bool isPortableMode = false,
    String? cpuArchitecture,
  }) {
    final candidates = [
      for (final asset in assets)
        if (!asset.isChecksumManifest && asset.hasSecureDownloadUrl) asset,
    ];
    if (candidates.isEmpty) return null;

    switch (platform) {
      case UpdateTargetPlatform.android:
        return _matchAndroid(candidates, supportedAbis);
      case UpdateTargetPlatform.windows:
        return _matchWindows(candidates, isPortableMode: isPortableMode);
      case UpdateTargetPlatform.linux:
        return _matchLinux(candidates, cpuArchitecture: cpuArchitecture);
      case UpdateTargetPlatform.macos:
        return _matchMacos(candidates, cpuArchitecture: cpuArchitecture);
      case UpdateTargetPlatform.ios:
      case UpdateTargetPlatform.web:
      case UpdateTargetPlatform.unknown:
        return null;
    }
  }

  static ReleaseAsset? _matchAndroid(List<ReleaseAsset> candidates, List<String> supportedAbis) {
    final apks = [
      for (final a in candidates)
        if (a.name.toLowerCase().endsWith('.apk')) a,
    ];
    if (apks.isEmpty) return null;

    for (final abi in supportedAbis) {
      final needle = abi.trim().toLowerCase();
      if (needle.isEmpty) continue;
      for (final apk in apks) {
        if (apk.name.toLowerCase().contains(needle)) return apk;
      }
    }

    // Prefer universal APK when exact ABI is unavailable or unmatched.
    for (final apk in apks) {
      if (apk.name.toLowerCase().contains('universal')) return apk;
    }

    // Prefer arm64-v8a on modern Android if no ABI list was supplied.
    for (final apk in apks) {
      if (apk.name.toLowerCase().contains('arm64')) return apk;
    }

    return apks.first;
  }

  static ReleaseAsset? _matchWindows(List<ReleaseAsset> candidates, {required bool isPortableMode}) {
    final winAssets = [
      for (final a in candidates)
        if (_isWindowsAsset(a.name.toLowerCase())) a,
    ];
    if (winAssets.isEmpty) return null;

    if (isPortableMode) {
      return _firstMatching(winAssets, (n) => n.contains('portable') && n.endsWith('.zip')) ??
          _firstMatching(winAssets, (n) => n.endsWith('.zip')) ??
          _firstMatching(winAssets, (n) => n.endsWith('.exe')) ??
          winAssets.first;
    }

    return _firstMatching(winAssets, (n) => (n.contains('setup') || n.contains('installer')) && n.endsWith('.exe')) ??
        _firstMatching(winAssets, (n) => n.endsWith('.msix') || n.endsWith('.msi')) ??
        _firstMatching(winAssets, (n) => n.endsWith('.exe')) ??
        _firstMatching(winAssets, (n) => n.endsWith('.zip')) ??
        winAssets.first;
  }

  static bool _isWindowsAsset(String lowerName) {
    return lowerName.contains('windows') ||
        lowerName.contains('win64') ||
        lowerName.contains('win32') ||
        lowerName.endsWith('.exe') ||
        lowerName.endsWith('.msi') ||
        lowerName.endsWith('.msix');
  }

  static ReleaseAsset? _matchLinux(List<ReleaseAsset> candidates, {String? cpuArchitecture}) {
    final linuxAssets = [
      for (final a in candidates)
        if (_isLinuxAsset(a.name.toLowerCase())) a,
    ];
    if (linuxAssets.isEmpty) return null;

    final arch = cpuArchitecture?.toLowerCase();
    final archMatches = arch == null
        ? linuxAssets
        : [
            for (final a in linuxAssets)
              if (a.name.toLowerCase().contains(arch) ||
                  (arch == 'x64' && (a.name.toLowerCase().contains('x86_64') || a.name.toLowerCase().contains('amd64'))))
                a,
          ];
    final pool = archMatches.isNotEmpty ? archMatches : linuxAssets;

    return _firstMatching(pool, (n) => n.endsWith('.appimage')) ??
        _firstMatching(pool, (n) => n.endsWith('.deb')) ??
        _firstMatching(pool, (n) => n.endsWith('.tar.gz') || n.endsWith('.tgz')) ??
        _firstMatching(pool, (n) => n.endsWith('.rpm')) ??
        pool.first;
  }

  static bool _isLinuxAsset(String lowerName) {
    return lowerName.contains('linux') ||
        lowerName.endsWith('.appimage') ||
        lowerName.endsWith('.deb') ||
        lowerName.endsWith('.rpm') ||
        lowerName.endsWith('.tar.gz') ||
        lowerName.endsWith('.tgz');
  }

  static ReleaseAsset? _matchMacos(List<ReleaseAsset> candidates, {String? cpuArchitecture}) {
    final macAssets = [
      for (final a in candidates)
        if (_isMacAsset(a.name.toLowerCase())) a,
    ];
    if (macAssets.isEmpty) return null;

    final arch = cpuArchitecture?.toLowerCase();
    final archMatches = arch == null
        ? macAssets
        : [
            for (final a in macAssets)
              if (a.name.toLowerCase().contains(arch) || a.name.toLowerCase().contains('universal')) a,
          ];
    final pool = archMatches.isNotEmpty ? archMatches : macAssets;

    return _firstMatching(pool, (n) => n.endsWith('.dmg')) ??
        _firstMatching(pool, (n) => n.endsWith('.pkg')) ??
        _firstMatching(pool, (n) => n.endsWith('.zip')) ??
        pool.first;
  }

  static bool _isMacAsset(String lowerName) {
    return lowerName.contains('macos') ||
        lowerName.contains('darwin') ||
        lowerName.contains('osx') ||
        lowerName.endsWith('.dmg') ||
        lowerName.endsWith('.pkg');
  }

  static ReleaseAsset? _firstMatching(List<ReleaseAsset> list, bool Function(String lowerName) predicate) {
    for (final item in list) {
      if (predicate(item.name.toLowerCase())) return item;
    }
    return null;
  }
}
