import 'dart:async';

import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/search/contracts/i_vector_index.dart';
import 'package:folio_agent/services/indexing/embedding_queue_service.dart';
import 'package:folio_agent/services/logging/log.dart';

/// Centralized cleanup orchestrator for removing or excluding indexed documents.
///
/// Guarantees complete consistency across every persistence and search layer:
/// 1. SQLite `indexed_documents` row deletion (cascading `document_chunks`,
/// FTS5 `chunks_fts` delete triggers, `document_embeddings`,
/// `document_reading_states`, and `agent_citations`).
/// 2. Live in-memory [IVectorIndex] chunk eviction so semantic search never
/// returns stale hits for removed files.
/// 3. Pending [EmbeddingQueueService] dequeue so removed documents are never
/// embedded after deletion/exclusion.
class DocumentRemovalService {
  final IDocumentRepository _documentRepository;
  final IFolderRepository _folderRepository;
  final IFileDeleter? _fileDeleter;
  final IVectorIndex _vectorIndex;
  final EmbeddingQueueService? _embeddingQueue;

  const DocumentRemovalService({
    required IDocumentRepository documentRepository,
    required IFolderRepository folderRepository,
    required IVectorIndex vectorIndex,
    IFileDeleter? fileDeleter,
    EmbeddingQueueService? embeddingQueue,
  }) : _documentRepository = documentRepository,
       _folderRepository = folderRepository,
       _fileDeleter = fileDeleter,
       _vectorIndex = vectorIndex,
       _embeddingQueue = embeddingQueue;

  /// Permanently deletes [document] from device storage via [IFileDeleter], then
  /// purges all associated database records, FTS5 entries, embeddings, and live
  /// vector-index entries.
  ///
  /// If physical file deletion fails (e.g. missing Android SAF write permission
  /// or file lock), throws [StorageAccessException] without modifying the index.
  Future<void> deleteFromDevice(IndexedDocument document) async {
    final deleter = _fileDeleter;
    if (deleter == null) {
      throw StorageAccessException(
        'Device file deletion is not available on this platform. Exclude the file from the index instead.',
        locator: document.locator.rawValue,
      );
    }

    await deleter.deleteFile(document.locator);
    await purgeFromIndex([document.id]);
    Log.d('Deleted document "${document.fileName}" (${document.id}) from device and purged index/embeddings.');
  }

  /// Excludes [document] from FolioAgent's index without deleting the original
  /// file on disk: persists a root-anchored exact-file [FolderExclusion] rule
  /// and immediately purges all index/FTS/embedding/vector state.
  Future<void> excludeFromIndex(IndexedDocument document) async {
    await excludeMultipleFromIndex([document]);
  }

  /// Batch-excludes [documents] from FolioAgent's index without touching any
  /// files on disk.
  Future<void> excludeMultipleFromIndex(List<IndexedDocument> documents) async {
    if (documents.isEmpty) return;

    final byFolder = <String, List<IndexedDocument>>{};
    for (final doc in documents) {
      byFolder.putIfAbsent(doc.folderId, () => []).add(doc);
    }

    for (final entry in byFolder.entries) {
      final folder = await _folderRepository.getFolderById(entry.key);
      final existingPatterns = <String>{
        if (folder != null)
          for (final rule in folder.exclusions) rule.pattern.trim().toLowerCase(),
      };

      for (final doc in entry.value) {
        final pattern = ExclusionMatcher.exactFilePattern(doc.relativePath);
        if (pattern.isEmpty) continue;
        if (existingPatterns.add(pattern.toLowerCase())) {
          await _folderRepository.addExclusion(folderId: doc.folderId, pattern: pattern, isDirectory: false);
        }
      }
    }

    await purgeFromIndex([for (final doc in documents) doc.id]);
    Log.d('Excluded ${documents.length} document(s) from index and purged chunks/embeddings/vectors.');
  }

  /// Purges [documentIds] from SQLite (cascading chunks, FTS5, embeddings,
  /// reading states, citations), evicts their chunks from [IVectorIndex], and
  /// cancels any pending background embedding work.
  Future<void> purgeFromIndex(List<String> documentIds) async {
    if (documentIds.isEmpty) return;
    final uniqueIds = documentIds.toSet().toList();

    // 1. Capture chunk IDs BEFORE SQLite cascade deletion so we can evict RAM vectors.
    final chunkIds = await _documentRepository.getChunkIdsForDocuments(uniqueIds);

    // 2. Dequeue any pending incremental embedding jobs for these documents.
    _embeddingQueue?.cancelDocuments(uniqueIds);

    // 3. Delete rows from `indexed_documents` (triggers CASCADE on chunks, FTS5,
    // document_embeddings, document_reading_states, and agent_citations).
    await _documentRepository.deleteDocumentsByIds(uniqueIds);

    // 4. Evict removed chunks from the live in-memory vector index.
    if (chunkIds.isNotEmpty) {
      await _vectorIndex.removeChunks(chunkIds);
    }
  }
}
