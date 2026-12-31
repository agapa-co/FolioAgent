/// Exclusion pattern scoped to a single [IndexedFolder].
class FolderExclusion {
  final String id;
  final String folderId;
  final String pattern;
  final bool isDirectory;
  final DateTime createdAt;

  const FolderExclusion({
    required this.id,
    required this.folderId,
    required this.pattern,
    this.isDirectory = false,
    required this.createdAt,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FolderExclusion &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          folderId == other.folderId &&
          pattern == other.pattern &&
          isDirectory == other.isDirectory &&
          createdAt == other.createdAt;

  @override
  int get hashCode => Object.hash(id, folderId, pattern, isDirectory, createdAt);
}
