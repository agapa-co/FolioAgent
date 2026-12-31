import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/daos/chunks_dao.dart';
import 'package:folio_agent/data/database/daos/documents_dao.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';

class DriftDocumentRepository implements IDocumentRepository {
  final FolioDatabase _db;

  DriftDocumentRepository(this._db);

  DocumentsDao get _documentsDao => _db.documentsDao;
  ChunksDao get _chunksDao => _db.chunksDao;

  List<String>? _statusStorageKeys(ExtractionStatus? statusFilter) {
    if (statusFilter == null) return null;
    if (statusFilter == ExtractionStatus.pending) {
      return [ExtractionStatus.pending.name, ExtractionStatus.indexing.name];
    }
    return [statusFilter.name];
  }

  @override
  Stream<List<IndexedDocument>> watchDocuments({String? folderId, String? nameQuery, ExtractionStatus? statusFilter, int? limit}) {
    return _documentsDao
        .watchDocuments(folderId: folderId, nameQuery: nameQuery, extractionStatuses: _statusStorageKeys(statusFilter), limit: limit)
        .map((rows) => rows.map(_mapDocument).toList());
  }

  @override
  Stream<int> watchDocumentCount({String? folderId, String? nameQuery, ExtractionStatus? statusFilter}) {
    return _documentsDao.watchDocumentCount(folderId: folderId, nameQuery: nameQuery, extractionStatuses: _statusStorageKeys(statusFilter));
  }

  @override
  Stream<int> watchSkippedOcrDocumentCount() => _documentsDao.watchSkippedOcrDocumentCount();

  @override
  Future<List<IndexedDocument>> getDocumentsByFolder(String folderId) async {
    final rows = await _documentsDao.getDocumentsByFolder(folderId);
    return rows.map(_mapDocument).toList();
  }

  @override
  Future<List<IndexedDocument>> getAllDocuments({String? folderId}) async {
    final rows = await _documentsDao.getAllDocuments(folderId: folderId);
    return rows.map(_mapDocument).toList();
  }

  @override
  Future<IndexedDocument?> getDocumentById(String id) async {
    final row = await _documentsDao.getDocumentById(id);
    return row == null ? null : _mapDocument(row);
  }

  @override
  Future<IndexedDocument?> getDocumentByLocator(DocumentLocator locator) async {
    final row = await _documentsDao.getDocumentByLocator(locator.rawValue);
    return row == null ? null : _mapDocument(row);
  }

  @override
  Future<List<IndexedDocument>> findDocumentsByContentHash(String contentHash) async {
    final rows = await _documentsDao.findDocumentsByContentHash(contentHash);
    return rows.map(_mapDocument).toList();
  }

  @override
  Future<void> upsertDocuments(List<IndexedDocument> documents) {
    final companions = [
      for (final doc in documents)
        IndexedDocumentsCompanion(
          id: Value(doc.id),
          folderId: Value(doc.folderId),
          documentLocator: Value(doc.locator.rawValue),
          locatorKind: Value(doc.locator.kind.name),
          rootTreeUri: Value(doc.locator.rootTreeUri),
          relativePath: Value(doc.relativePath),
          fileName: Value(doc.fileName),
          mimeType: Value(doc.mimeType),
          fileSize: Value(doc.fileSize),
          lastModified: Value(doc.lastModified.toUtc()),
          contentHash: Value(doc.contentHash),
          extractionStatus: Value(doc.extractionStatus.name),
          lastIndexedAt: Value(doc.lastIndexedAt?.toUtc()),
          errorMessage: Value(doc.errorMessage),
        ),
    ];
    return _documentsDao.upsertDocuments(companions);
  }

  @override
  Future<void> deleteDocumentsByIds(List<String> ids) async {
    await _documentsDao.deleteDocumentsByIds(ids);
  }

  @override
  Future<void> updateExtractionStatus(
    String documentId, {
    required ExtractionStatus status,
    String? errorMessage,
    DateTime? lastIndexedAt,
    String? contentHash,
  }) {
    return _documentsDao.updateExtractionStatus(
      documentId,
      status: status.name,
      errorMessage: errorMessage,
      lastIndexedAt: lastIndexedAt?.toUtc(),
      contentHash: contentHash,
    );
  }

  @override
  Stream<LibraryStats> watchLibraryStats() => _documentsDao.watchLibraryStats();

  @override
  Future<LibraryStats> getLibraryStats() => _documentsDao.getLibraryStats();

  @override
  Future<void> replaceDocumentChunks(String documentId, List<DocumentChunk> chunks) {
    final companions = [
      for (final chunk in chunks)
        DocumentChunksCompanion.insert(
          id: chunk.id,
          documentId: documentId,
          chunkIndex: chunk.chunkIndex,
          extractedText: chunk.extractedText,
          pageNumber: Value(chunk.pageNumber),
          heading: Value(chunk.heading),
          startOffset: Value(chunk.startOffset),
          endOffset: Value(chunk.endOffset),
          locationMetadata: Value(chunk.locationMetadata),
        ),
    ];
    return _chunksDao.replaceDocumentChunks(documentId, companions);
  }

  @override
  Future<List<DocumentChunk>> getDocumentChunks(String documentId) async {
    final rows = await _chunksDao.getChunksByDocument(documentId);
    return [for (final row in rows) _mapChunk(row)];
  }

  @override
  Future<List<String>> getChunkIdsForDocuments(List<String> documentIds) {
    return _chunksDao.getChunkIdsForDocuments(documentIds);
  }

  @override
  Future<Map<String, List<DocumentChunk>>> getChunksForDocuments(List<String> documentIds) async {
    final rows = await _chunksDao.getChunksForDocuments(documentIds);
    final grouped = <String, List<DocumentChunk>>{};
    for (final row in rows) {
      grouped.putIfAbsent(row.documentId, () => []).add(_mapChunk(row));
    }
    return grouped;
  }

  @override
  Future<DocumentChunk?> getChunkById(String chunkId) async {
    final row = await _chunksDao.getChunkById(chunkId);
    return row == null ? null : _mapChunk(row);
  }

  @override
  Future<int> resetInterruptedIndexingDocuments() => _documentsDao.resetInterruptedIndexingDocuments();

  DocumentChunk _mapChunk(DocumentChunkRow row) {
    return DocumentChunk(
      id: row.id,
      documentId: row.documentId,
      chunkIndex: row.chunkIndex,
      extractedText: row.extractedText,
      pageNumber: row.pageNumber,
      heading: row.heading,
      startOffset: row.startOffset,
      endOffset: row.endOffset,
      locationMetadata: row.locationMetadata,
    );
  }

  IndexedDocument _mapDocument(IndexedDocumentRow row) {
    return IndexedDocument(
      id: row.id,
      folderId: row.folderId,
      locator: DocumentLocator.fromStored(rawValue: row.documentLocator, kindKey: row.locatorKind, rootTreeUri: row.rootTreeUri),
      relativePath: row.relativePath,
      fileName: row.fileName,
      mimeType: row.mimeType,
      fileSize: row.fileSize,
      lastModified: row.lastModified,
      contentHash: row.contentHash,
      extractionStatus: ExtractionStatus.fromStorageKey(row.extractionStatus),
      lastIndexedAt: row.lastIndexedAt,
      errorMessage: row.errorMessage,
    );
  }
}
