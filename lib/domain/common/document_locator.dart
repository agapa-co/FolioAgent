/// Discriminator for platform-native document and folder locators.
///
/// Shared code never assumes every file is backed by an ordinary POSIX path:
/// Android uses Storage Access Framework `content://` tree/document URIs,
/// macOS/iOS use security-scoped bookmarks, while Windows and Linux
/// use native filesystem paths.
enum DocumentLocatorKind {
  /// Windows (`C:\...`, `\\server\share\...`) or Linux/POSIX (`/...`) path.
  nativePath,

  /// Android Storage Access Framework tree URI (`content://.../tree/...`).
  androidSafTree,

  /// Android Storage Access Framework document URI (`content://.../document/...`).
  androidSafDocument,

  /// macOS/iOS security-scoped folder bookmark (`URL.bookmarkData`).
  appleSecurityScopedFolder,

  /// macOS/iOS security-scoped file bookmark (`URL.bookmarkData`).
  appleSecurityScopedFile;

  static DocumentLocatorKind fromStorageKey(String key) {
    return DocumentLocatorKind.values.firstWhere(
      (kind) => kind.name == key,
      orElse: () => throw ArgumentError.value(key, 'key', 'Unknown DocumentLocatorKind'),
    );
  }
}

/// Immutable cross-platform reference to a folder or original document.
class DocumentLocator {
  final DocumentLocatorKind kind;

  /// Verbatim platform identifier (native filesystem path, Apple bookmarked path, or `content://` URI).
  final String rawValue;

  /// Optional parent root locator:
  /// - Android SAF tree URI when [kind] is [DocumentLocatorKind.androidSafDocument].
  /// - Parent bookmarked folder path when [kind] is [DocumentLocatorKind.appleSecurityScopedFile].
  final String? rootTreeUri;

  const DocumentLocator({required this.kind, required this.rawValue, this.rootTreeUri});

  factory DocumentLocator.nativePath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(path, 'path', 'Native path must not be empty');
    }
    return DocumentLocator(kind: DocumentLocatorKind.nativePath, rawValue: trimmed);
  }

  factory DocumentLocator.androidSafTree(String treeUri) {
    final trimmed = treeUri.trim();
    if (!trimmed.startsWith('content://')) {
      throw ArgumentError.value(treeUri, 'treeUri', 'Android SAF tree URI must start with content://');
    }
    return DocumentLocator(kind: DocumentLocatorKind.androidSafTree, rawValue: trimmed, rootTreeUri: trimmed);
  }

  factory DocumentLocator.androidSafDocument(String documentUri, {String? rootTreeUri}) {
    final trimmed = documentUri.trim();
    if (!trimmed.startsWith('content://')) {
      throw ArgumentError.value(documentUri, 'documentUri', 'Android SAF document URI must start with content://');
    }
    return DocumentLocator(
      kind: DocumentLocatorKind.androidSafDocument,
      rawValue: trimmed,
      rootTreeUri: rootTreeUri?.trim().isEmpty == true ? null : rootTreeUri?.trim(),
    );
  }

  factory DocumentLocator.appleSecurityScopedFolder(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(path, 'path', 'Apple security-scoped folder path must not be empty');
    }
    return DocumentLocator(kind: DocumentLocatorKind.appleSecurityScopedFolder, rawValue: trimmed, rootTreeUri: trimmed);
  }

  factory DocumentLocator.appleSecurityScopedFile(String path, {String? rootFolderPath}) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(path, 'path', 'Apple security-scoped file path must not be empty');
    }
    return DocumentLocator(
      kind: DocumentLocatorKind.appleSecurityScopedFile,
      rawValue: trimmed,
      rootTreeUri: rootFolderPath?.trim().isEmpty == true ? null : rootFolderPath?.trim(),
    );
  }

  factory DocumentLocator.fromStored({required String rawValue, required String kindKey, String? rootTreeUri}) {
    return DocumentLocator(kind: DocumentLocatorKind.fromStorageKey(kindKey), rawValue: rawValue, rootTreeUri: rootTreeUri);
  }

  bool get isNativePath => kind == DocumentLocatorKind.nativePath;

  bool get isAndroidSaf => kind == DocumentLocatorKind.androidSafTree || kind == DocumentLocatorKind.androidSafDocument;

  bool get isAppleSecurityScoped =>
      kind == DocumentLocatorKind.appleSecurityScopedFolder || kind == DocumentLocatorKind.appleSecurityScopedFile;

  /// Extracts a human-readable leaf name from either native paths (POSIX,
  /// Windows drive, UNC) or URL-encoded Android SAF URIs.
  String get displayLabel {
    if (isAndroidSaf) {
      final decoded = _safeDecode(rawValue);
      final slashIndex = decoded.lastIndexOf('/');
      final tail = slashIndex >= 0 && slashIndex + 1 < decoded.length ? decoded.substring(slashIndex + 1) : decoded;
      final colonIndex = tail.lastIndexOf(':');
      final afterColon = colonIndex >= 0 && colonIndex + 1 < tail.length ? tail.substring(colonIndex + 1) : tail;
      final leafSegments = afterColon.split('/').where((s) => s.isNotEmpty).toList();
      if (leafSegments.isNotEmpty) return leafSegments.last;
      if (afterColon.isNotEmpty) return afterColon;
      return decoded;
    }

    // Strip trailing slashes/backslashes unless it's a root like `/` or `C:\`.
    var cleaned = rawValue;
    while (cleaned.length > 1 && (cleaned.endsWith('/') || cleaned.endsWith(r'\'))) {
      if (cleaned.length == 3 && cleaned[1] == ':') break;
      cleaned = cleaned.substring(0, cleaned.length - 1);
    }
    final segments = cleaned.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return rawValue;
    return segments.last;
  }

  /// Human-readable representation suitable for detail sheets and tooltips.
  String get displayPath => isAndroidSaf ? _safeDecode(rawValue) : rawValue;

  static String _safeDecode(String input) {
    try {
      return Uri.decodeFull(input);
    } catch (_) {
      return input;
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DocumentLocator &&
          runtimeType == other.runtimeType &&
          kind == other.kind &&
          rawValue == other.rawValue &&
          rootTreeUri == other.rootTreeUri;

  @override
  int get hashCode => Object.hash(kind, rawValue, rootTreeUri);

  @override
  String toString() => 'DocumentLocator(${kind.name}: $rawValue)';
}
