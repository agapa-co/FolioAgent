/// Aggregate counters for the user's local document library.
class LibraryStats {
  final int totalFolders;
  final int enabledFolders;
  final int totalDocuments;
  final int indexedDocuments;
  final int indexingDocuments;
  final int pendingDocuments;
  final int failedDocuments;
  final int skippedDocuments;
  final int totalSizeBytes;

  const LibraryStats({
    this.totalFolders = 0,
    this.enabledFolders = 0,
    this.totalDocuments = 0,
    this.indexedDocuments = 0,
    this.indexingDocuments = 0,
    this.pendingDocuments = 0,
    this.failedDocuments = 0,
    this.skippedDocuments = 0,
    this.totalSizeBytes = 0,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LibraryStats &&
          runtimeType == other.runtimeType &&
          totalFolders == other.totalFolders &&
          enabledFolders == other.enabledFolders &&
          totalDocuments == other.totalDocuments &&
          indexedDocuments == other.indexedDocuments &&
          indexingDocuments == other.indexingDocuments &&
          pendingDocuments == other.pendingDocuments &&
          failedDocuments == other.failedDocuments &&
          skippedDocuments == other.skippedDocuments &&
          totalSizeBytes == other.totalSizeBytes;

  @override
  int get hashCode => Object.hash(
    totalFolders,
    enabledFolders,
    totalDocuments,
    indexedDocuments,
    indexingDocuments,
    pendingDocuments,
    failedDocuments,
    skippedDocuments,
    totalSizeBytes,
  );
}
