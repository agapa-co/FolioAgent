import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/entities/document_chunk.dart';
import 'package:folio_agent/domain/documents/entities/indexed_document.dart';
import 'package:folio_agent/domain/documents/entities/library_stats.dart';

/// Persistence contract for discovered documents, chunks, and library metrics.
abstract interface class IDocumentRepository {
  Stream<List<IndexedDocument>> watchDocuments({String? folderId, String? nameQuery, ExtractionStatus? statusFilter, int? limit});

  Stream<int> watchDocumentCount({String? folderId, String? nameQuery, ExtractionStatus? statusFilter});

  Stream<int> watchSkippedOcrDocumentCount();

  Future<List<IndexedDocument>> getDocumentsByFolder(String folderId);

  /// Returns all indexed documents across the library (or scoped to [folderId]).
  Future<List<IndexedDocument>> getAllDocuments({String? folderId});

  Future<IndexedDocument?> getDocumentById(String id);

  Future<IndexedDocument?> getDocumentByLocator(DocumentLocator locator);

  /// Finds indexed documents matching a SHA-256 [contentHash] (used for
  /// moved/renamed file detection hints).
  Future<List<IndexedDocument>> findDocumentsByContentHash(String contentHash);

  Future<void> upsertDocuments(List<IndexedDocument> documents);

  Future<void> deleteDocumentsByIds(List<String> ids);

  Future<void> updateExtractionStatus(
    String documentId, {
    required ExtractionStatus status,
    String? errorMessage,
    DateTime? lastIndexedAt,
    String? contentHash,
  });

  Stream<LibraryStats> watchLibraryStats();

  Future<LibraryStats> getLibraryStats();

  Future<void> replaceDocumentChunks(String documentId, List<DocumentChunk> chunks);

  Future<List<DocumentChunk>> getDocumentChunks(String documentId);

  /// Returns all persisted chunk IDs belonging to [documentIds] (used to purge
  /// live in-memory vector caches cleanly on document removal).
  Future<List<String>> getChunkIdsForDocuments(List<String> documentIds);

  /// Loads ordered chunks grouped by `documentId` for a batch of [documentIds].
  Future<Map<String, List<DocumentChunk>>> getChunksForDocuments(List<String> documentIds);

  Future<DocumentChunk?> getChunkById(String chunkId);

  /// Resets documents left in [ExtractionStatus.indexing] (e.g. after an app crash)
  /// back to [ExtractionStatus.pending] so recovery jobs re-process them cleanly.
  Future<int> resetInterruptedIndexingDocuments();
}
