import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/daos/folders_dao.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:uuid/uuid.dart';

class DriftFolderRepository implements IFolderRepository {
  final FolioDatabase _db;
  final Uuid _uuid;

  DriftFolderRepository(this._db, {Uuid uuid = const Uuid()}) : _uuid = uuid;

  FoldersDao get _dao => _db.foldersDao;

  @override
  Stream<List<IndexedFolder>> watchFolders() {
    return _dao.watchFoldersWithDependencies().asyncMap(_hydrateFolders);
  }

  @override
  Future<List<IndexedFolder>> getFolders() async {
    final rows = await _dao.getAllFolders();
    return _hydrateFolders(rows);
  }

  @override
  Future<IndexedFolder?> getFolderById(String id) async {
    final row = await _dao.getFolderById(id);
    if (row == null) return null;
    final hydrated = await _hydrateFolders([row]);
    return hydrated.first;
  }

  @override
  Future<IndexedFolder?> getFolderByLocator(DocumentLocator locator) async {
    final row = await _dao.getFolderByLocator(locator.rawValue);
    if (row == null) return null;
    final hydrated = await _hydrateFolders([row]);
    return hydrated.first;
  }

  @override
  Future<IndexedFolder> addFolder({required String displayName, required DocumentLocator locator}) async {
    final existing = await _dao.getFolderByLocator(locator.rawValue);
    if (existing != null) {
      final hydrated = await _hydrateFolders([existing]);
      return hydrated.first;
    }

    final now = DateTime.now().toUtc();
    final id = _uuid.v4();
    await _dao.insertFolder(
      IndexedFoldersCompanion.insert(
        id: id,
        displayName: displayName.trim().isEmpty ? locator.displayLabel : displayName.trim(),
        platformLocator: locator.rawValue,
        locatorKind: locator.kind.name,
        enabled: const Value(true),
        createdAt: now,
      ),
    );
    return (await getFolderById(id))!;
  }

  @override
  Future<void> setFolderEnabled(String folderId, {required bool enabled}) {
    return _dao.setFolderEnabled(folderId, enabled: enabled);
  }

  @override
  Future<void> updateLastScannedAt(String folderId, DateTime scannedAt) {
    return _dao.updateLastScannedAt(folderId, scannedAt.toUtc());
  }

  @override
  Future<void> removeFolder(String folderId) async {
    await _dao.deleteFolder(folderId);
  }

  @override
  Future<List<FolderExclusion>> getExclusions(String folderId) async {
    final rows = await _dao.getExclusionsForFolder(folderId);
    return rows.map(_mapExclusion).toList();
  }

  @override
  Stream<List<FolderExclusion>> watchExclusions(String folderId) {
    return _dao.watchExclusionsForFolder(folderId).map((rows) => rows.map(_mapExclusion).toList());
  }

  @override
  Future<FolderExclusion> addExclusion({required String folderId, required String pattern, bool isDirectory = false}) async {
    final trimmedSlash = pattern.trim().replaceAll(r'\', '/');
    final keepLeadingSlash = !isDirectory && trimmedSlash.startsWith('/');
    final baseNormalized = ExclusionMatcher.normalizeRelativePath(pattern);
    if (baseNormalized.isEmpty) {
      throw ArgumentError.value(pattern, 'pattern', 'Exclusion pattern must not be empty');
    }
    final normalized = keepLeadingSlash ? '/$baseNormalized' : baseNormalized;

    final existing = await _dao.getExclusionsForFolder(folderId);
    for (final row in existing) {
      if (row.pattern.toLowerCase() == normalized.toLowerCase() && row.isDirectory == isDirectory) {
        return _mapExclusion(row);
      }
    }

    final now = DateTime.now().toUtc();
    final id = _uuid.v4();
    await _dao.insertExclusion(
      FolderExclusionsCompanion.insert(id: id, folderId: folderId, pattern: normalized, isDirectory: Value(isDirectory), createdAt: now),
    );
    return FolderExclusion(id: id, folderId: folderId, pattern: normalized, isDirectory: isDirectory, createdAt: now);
  }

  @override
  Future<void> removeExclusion(String exclusionId) async {
    await _dao.deleteExclusion(exclusionId);
  }

  Future<List<IndexedFolder>> _hydrateFolders(List<IndexedFolderRow> rows) async {
    if (rows.isEmpty) return const [];
    final allExclusions = await _dao.getAllExclusions();
    final statsMap = await _dao.getFolderStatsMap();

    final exclusionsByFolder = <String, List<FolderExclusion>>{};
    for (final ex in allExclusions) {
      exclusionsByFolder.putIfAbsent(ex.folderId, () => []).add(_mapExclusion(ex));
    }

    return [
      for (final row in rows)
        IndexedFolder(
          id: row.id,
          displayName: row.displayName,
          locator: DocumentLocator.fromStored(rawValue: row.platformLocator, kindKey: row.locatorKind),
          enabled: row.enabled,
          createdAt: row.createdAt,
          lastScannedAt: row.lastScannedAt,
          exclusions: exclusionsByFolder[row.id] ?? const [],
          documentCount: statsMap[row.id]?.documentCount ?? 0,
          totalSizeBytes: statsMap[row.id]?.totalSizeBytes ?? 0,
        ),
    ];
  }

  FolderExclusion _mapExclusion(FolderExclusionRow row) {
    return FolderExclusion(
      id: row.id,
      folderId: row.folderId,
      pattern: row.pattern,
      isDirectory: row.isDirectory,
      createdAt: row.createdAt,
    );
  }
}
