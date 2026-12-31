import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/entities/folder_exclusion.dart';
import 'package:folio_agent/domain/documents/entities/indexed_folder.dart';

/// Persistence contract for user-selected folders and their exclusion rules.
abstract interface class IFolderRepository {
  Stream<List<IndexedFolder>> watchFolders();

  Future<List<IndexedFolder>> getFolders();

  Future<IndexedFolder?> getFolderById(String id);

  Future<IndexedFolder?> getFolderByLocator(DocumentLocator locator);

  Future<IndexedFolder> addFolder({required String displayName, required DocumentLocator locator});

  Future<void> setFolderEnabled(String folderId, {required bool enabled});

  Future<void> updateLastScannedAt(String folderId, DateTime scannedAt);

  /// Removes a folder and cascades deletion to its exclusions, documents,
  /// chunks, and indexing jobs (never deletes files on disk).
  Future<void> removeFolder(String folderId);

  Future<List<FolderExclusion>> getExclusions(String folderId);

  Stream<List<FolderExclusion>> watchExclusions(String folderId);

  Future<FolderExclusion> addExclusion({required String folderId, required String pattern, bool isDirectory = false});

  Future<void> removeExclusion(String exclusionId);
}
