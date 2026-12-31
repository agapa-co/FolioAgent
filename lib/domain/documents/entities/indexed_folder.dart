import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/entities/folder_exclusion.dart';

/// Live availability status of an indexed folder on the current platform.
enum FolderAccessStatus {
  /// Accessibility has not yet been probed in the current session.
  unknown,

  /// Folder exists and read permission is valid.
  accessible,

  /// Android SAF persistable URI permission was revoked or OS denied read access.
  permissionRevoked,

  /// Folder no longer exists at its stored path or tree URI.
  missing,

  /// Unexpected filesystem error occurred while checking access.
  error,
}

/// User-selected folder tracked by FolioAgent's local index.
class IndexedFolder {
  final String id;
  final String displayName;
  final DocumentLocator locator;
  final bool enabled;
  final DateTime createdAt;
  final DateTime? lastScannedAt;
  final List<FolderExclusion> exclusions;
  final int documentCount;
  final int totalSizeBytes;
  final FolderAccessStatus accessStatus;

  const IndexedFolder({
    required this.id,
    required this.displayName,
    required this.locator,
    required this.enabled,
    required this.createdAt,
    this.lastScannedAt,
    this.exclusions = const [],
    this.documentCount = 0,
    this.totalSizeBytes = 0,
    this.accessStatus = FolderAccessStatus.unknown,
  });

  IndexedFolder copyWith({
    String? displayName,
    DocumentLocator? locator,
    bool? enabled,
    DateTime? lastScannedAt,
    bool clearLastScannedAt = false,
    List<FolderExclusion>? exclusions,
    int? documentCount,
    int? totalSizeBytes,
    FolderAccessStatus? accessStatus,
  }) {
    return IndexedFolder(
      id: id,
      displayName: displayName ?? this.displayName,
      locator: locator ?? this.locator,
      enabled: enabled ?? this.enabled,
      createdAt: createdAt,
      lastScannedAt: clearLastScannedAt ? null : (lastScannedAt ?? this.lastScannedAt),
      exclusions: exclusions ?? this.exclusions,
      documentCount: documentCount ?? this.documentCount,
      totalSizeBytes: totalSizeBytes ?? this.totalSizeBytes,
      accessStatus: accessStatus ?? this.accessStatus,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IndexedFolder &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          displayName == other.displayName &&
          locator == other.locator &&
          enabled == other.enabled &&
          createdAt == other.createdAt &&
          lastScannedAt == other.lastScannedAt &&
          documentCount == other.documentCount &&
          totalSizeBytes == other.totalSizeBytes &&
          accessStatus == other.accessStatus &&
          _listEquals(exclusions, other.exclusions);

  @override
  int get hashCode => Object.hash(
    id,
    displayName,
    locator,
    enabled,
    createdAt,
    lastScannedAt,
    documentCount,
    totalSizeBytes,
    accessStatus,
    Object.hashAll(exclusions),
  );

  static bool _listEquals<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
