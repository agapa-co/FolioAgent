import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';

part 'folders_dao.g.dart';

/// Aggregate statistics row for a single folder.
class FolderAggregateStats {
  final String folderId;
  final int documentCount;
  final int totalSizeBytes;

  const FolderAggregateStats({required this.folderId, required this.documentCount, required this.totalSizeBytes});
}

@DriftAccessor(tables: [IndexedFolders, FolderExclusions, IndexedDocuments])
class FoldersDao extends DatabaseAccessor<FolioDatabase> with _$FoldersDaoMixin {
  FoldersDao(super.db);

  Future<List<IndexedFolderRow>> getAllFolders() {
    return (select(indexedFolders)..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();
  }

  Stream<List<IndexedFolderRow>> watchAllFolders() {
    return (select(indexedFolders)..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).watch();
  }

  Future<IndexedFolderRow?> getFolderById(String id) {
    return (select(indexedFolders)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<IndexedFolderRow?> getFolderByLocator(String platformLocator) {
    return (select(indexedFolders)..where((t) => t.platformLocator.equals(platformLocator))).getSingleOrNull();
  }

  Future<void> insertFolder(IndexedFoldersCompanion entry) {
    return into(indexedFolders).insert(entry);
  }

  Future<void> setFolderEnabled(String folderId, {required bool enabled}) {
    return (update(indexedFolders)..where((t) => t.id.equals(folderId))).write(IndexedFoldersCompanion(enabled: Value(enabled)));
  }

  Future<void> updateLastScannedAt(String folderId, DateTime scannedAt) {
    return (update(indexedFolders)..where((t) => t.id.equals(folderId))).write(IndexedFoldersCompanion(lastScannedAt: Value(scannedAt)));
  }

  Future<int> deleteFolder(String folderId) {
    return (delete(indexedFolders)..where((t) => t.id.equals(folderId))).go();
  }

  Future<List<FolderExclusionRow>> getAllExclusions() {
    return (select(folderExclusions)..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();
  }

  Stream<List<FolderExclusionRow>> watchAllExclusions() {
    return (select(folderExclusions)..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).watch();
  }

  Future<List<FolderExclusionRow>> getExclusionsForFolder(String folderId) {
    return (select(folderExclusions)
          ..where((t) => t.folderId.equals(folderId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();
  }

  Stream<List<FolderExclusionRow>> watchExclusionsForFolder(String folderId) {
    return (select(folderExclusions)
          ..where((t) => t.folderId.equals(folderId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .watch();
  }

  Future<void> insertExclusion(FolderExclusionsCompanion entry) {
    return into(folderExclusions).insert(entry);
  }

  Future<int> deleteExclusion(String exclusionId) {
    return (delete(folderExclusions)..where((t) => t.id.equals(exclusionId))).go();
  }

  Future<Map<String, FolderAggregateStats>> getFolderStatsMap() async {
    final rows = await customSelect(
      'SELECT folder_id, COUNT(*) AS doc_count, COALESCE(SUM(file_size), 0) AS total_size '
      'FROM indexed_documents GROUP BY folder_id',
      readsFrom: {indexedDocuments},
    ).get();

    return {
      for (final row in rows)
        row.read<String>('folder_id'): FolderAggregateStats(
          folderId: row.read<String>('folder_id'),
          documentCount: row.read<int>('doc_count'),
          totalSizeBytes: row.read<int>('total_size'),
        ),
    };
  }

  /// Watches folders along with any change to exclusions or indexed documents
  /// so aggregate folder statistics stay live.
  Stream<List<IndexedFolderRow>> watchFoldersWithDependencies() {
    return customSelect(
      'SELECT * FROM indexed_folders ORDER BY created_at ASC',
      readsFrom: {indexedFolders, folderExclusions, indexedDocuments},
    ).watch().map((rows) => rows.map((r) => indexedFolders.map(r.data)).toList());
  }
}
