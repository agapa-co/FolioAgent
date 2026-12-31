import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';
import 'package:folio_agent/domain/documents/entities/library_stats.dart';

part 'documents_dao.g.dart';

@DriftAccessor(tables: [IndexedFolders, IndexedDocuments])
class DocumentsDao extends DatabaseAccessor<FolioDatabase> with _$DocumentsDaoMixin {
  DocumentsDao(super.db);

  Expression<bool>? _buildFilterExpression(
    $IndexedDocumentsTable t, {
    String? folderId,
    String? nameQuery,
    List<String>? extractionStatuses,
  }) {
    Expression<bool>? predicate;
    void andPredicate(Expression<bool> expr) {
      predicate = predicate == null ? expr : (predicate! & expr);
    }

    if (folderId != null && folderId.isNotEmpty) {
      andPredicate(t.folderId.equals(folderId));
    }
    final trimmed = nameQuery?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      andPredicate(t.fileName.lower().contains(trimmed.toLowerCase()));
    }
    if (extractionStatuses != null && extractionStatuses.isNotEmpty) {
      andPredicate(t.extractionStatus.isIn(extractionStatuses));
    }
    return predicate;
  }

  Stream<List<IndexedDocumentRow>> watchDocuments({String? folderId, String? nameQuery, List<String>? extractionStatuses, int? limit}) {
    final query = select(indexedDocuments);
    final predicate = _buildFilterExpression(
      indexedDocuments,
      folderId: folderId,
      nameQuery: nameQuery,
      extractionStatuses: extractionStatuses,
    );
    if (predicate != null) {
      query.where((_) => predicate);
    }
    query.orderBy([(t) => OrderingTerm.desc(t.lastModified), (t) => OrderingTerm.asc(t.fileName)]);
    if (limit != null && limit > 0) {
      query.limit(limit);
    }
    return query.watch();
  }

  Stream<int> watchDocumentCount({String? folderId, String? nameQuery, List<String>? extractionStatuses}) {
    final countExp = indexedDocuments.id.count();
    final query = selectOnly(indexedDocuments)..addColumns([countExp]);
    final predicate = _buildFilterExpression(
      indexedDocuments,
      folderId: folderId,
      nameQuery: nameQuery,
      extractionStatuses: extractionStatuses,
    );
    if (predicate != null) {
      query.where(predicate);
    }
    return query.watchSingle().map((row) => row.read(countExp) ?? 0);
  }

  Stream<int> watchSkippedOcrDocumentCount() {
    return customSelect(
      'SELECT COUNT(*) AS cnt FROM indexed_documents '
      "WHERE extraction_status = 'skipped' "
      "AND LOWER(COALESCE(error_message, '')) NOT LIKE '%size limit%' "
      "AND LOWER(COALESCE(error_message, '')) NOT LIKE '%not supported%' "
      'AND ('
      "LOWER(file_name) LIKE '%.pdf' OR LOWER(file_name) LIKE '%.png' OR "
      "LOWER(file_name) LIKE '%.jpg' OR LOWER(file_name) LIKE '%.jpeg' OR "
      "LOWER(file_name) LIKE '%.webp' OR LOWER(file_name) LIKE '%.bmp' OR "
      "LOWER(file_name) LIKE '%.tif' OR LOWER(file_name) LIKE '%.tiff' OR "
      "LOWER(COALESCE(error_message, '')) LIKE '%ocr%' OR "
      "LOWER(COALESCE(error_message, '')) LIKE '%scanned%'"
      ')',
      readsFrom: {indexedDocuments},
    ).watchSingle().map((row) => row.read<int>('cnt'));
  }

  Future<List<IndexedDocumentRow>> getDocumentsByFolder(String folderId) {
    return (select(indexedDocuments)
          ..where((t) => t.folderId.equals(folderId))
          ..orderBy([(t) => OrderingTerm.asc(t.relativePath)]))
        .get();
  }

  Future<List<IndexedDocumentRow>> getAllDocuments({String? folderId}) {
    final query = select(indexedDocuments);
    if (folderId != null && folderId.isNotEmpty) {
      query.where((t) => t.folderId.equals(folderId));
    }
    query.orderBy([(t) => OrderingTerm.desc(t.lastModified), (t) => OrderingTerm.asc(t.fileName)]);
    return query.get();
  }

  Future<IndexedDocumentRow?> getDocumentById(String id) {
    return (select(indexedDocuments)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<IndexedDocumentRow?> getDocumentByLocator(String documentLocator) {
    return (select(indexedDocuments)..where((t) => t.documentLocator.equals(documentLocator))).getSingleOrNull();
  }

  Future<List<IndexedDocumentRow>> findDocumentsByContentHash(String contentHash) {
    return (select(indexedDocuments)
          ..where((t) => t.contentHash.equals(contentHash))
          ..orderBy([(t) => OrderingTerm.desc(t.lastModified)]))
        .get();
  }

  Future<void> upsertDocuments(List<IndexedDocumentsCompanion> entries) async {
    if (entries.isEmpty) return;
    await batch((b) {
      b.insertAllOnConflictUpdate(indexedDocuments, entries);
    });
  }

  Future<int> deleteDocumentsByIds(List<String> ids) async {
    if (ids.isEmpty) return 0;
    return (delete(indexedDocuments)..where((t) => t.id.isIn(ids))).go();
  }

  Future<void> updateExtractionStatus(
    String documentId, {
    required String status,
    String? errorMessage,
    DateTime? lastIndexedAt,
    String? contentHash,
  }) {
    return (update(indexedDocuments)..where((t) => t.id.equals(documentId))).write(
      IndexedDocumentsCompanion(
        extractionStatus: Value(status),
        errorMessage: Value(errorMessage),
        lastIndexedAt: lastIndexedAt != null ? Value(lastIndexedAt) : const Value.absent(),
        contentHash: contentHash != null ? Value(contentHash) : const Value.absent(),
      ),
    );
  }

  Future<int> resetInterruptedIndexingDocuments() {
    return (update(
      indexedDocuments,
    )..where((t) => t.extractionStatus.equals('indexing'))).write(const IndexedDocumentsCompanion(extractionStatus: Value('pending')));
  }

  Future<LibraryStats> getLibraryStats() async {
    final row = await customSelect(
      'SELECT '
      '(SELECT COUNT(*) FROM indexed_folders) AS total_folders, '
      '(SELECT COUNT(*) FROM indexed_folders WHERE enabled = 1) AS enabled_folders, '
      '(SELECT COUNT(*) FROM indexed_documents) AS total_docs, '
      "(SELECT COUNT(*) FROM indexed_documents WHERE extraction_status = 'indexed') AS indexed_docs, "
      "(SELECT COUNT(*) FROM indexed_documents WHERE extraction_status = 'indexing') AS indexing_docs, "
      "(SELECT COUNT(*) FROM indexed_documents WHERE extraction_status = 'pending') AS pending_docs, "
      "(SELECT COUNT(*) FROM indexed_documents WHERE extraction_status = 'failed') AS failed_docs, "
      "(SELECT COUNT(*) FROM indexed_documents WHERE extraction_status = 'skipped') AS skipped_docs, "
      '(SELECT COALESCE(SUM(file_size), 0) FROM indexed_documents) AS total_size',
      readsFrom: {indexedFolders, indexedDocuments},
    ).getSingle();

    return _mapStats(row);
  }

  Stream<LibraryStats> watchLibraryStats() {
    return customSelect(
      'SELECT '
      '(SELECT COUNT(*) FROM indexed_folders) AS total_folders, '
      '(SELECT COUNT(*) FROM indexed_folders WHERE enabled = 1) AS enabled_folders, '
      '(SELECT COUNT(*) FROM indexed_documents) AS total_docs, '
      "(SELECT COUNT(*) FROM indexed_documents WHERE extraction_status = 'indexed') AS indexed_docs, "
      "(SELECT COUNT(*) FROM indexed_documents WHERE extraction_status = 'indexing') AS indexing_docs, "
      "(SELECT COUNT(*) FROM indexed_documents WHERE extraction_status = 'pending') AS pending_docs, "
      "(SELECT COUNT(*) FROM indexed_documents WHERE extraction_status = 'failed') AS failed_docs, "
      "(SELECT COUNT(*) FROM indexed_documents WHERE extraction_status = 'skipped') AS skipped_docs, "
      '(SELECT COALESCE(SUM(file_size), 0) FROM indexed_documents) AS total_size',
      readsFrom: {indexedFolders, indexedDocuments},
    ).watchSingle().map(_mapStats);
  }

  LibraryStats _mapStats(QueryRow row) {
    return LibraryStats(
      totalFolders: row.read<int>('total_folders'),
      enabledFolders: row.read<int>('enabled_folders'),
      totalDocuments: row.read<int>('total_docs'),
      indexedDocuments: row.read<int>('indexed_docs'),
      indexingDocuments: row.read<int>('indexing_docs'),
      pendingDocuments: row.read<int>('pending_docs'),
      failedDocuments: row.read<int>('failed_docs'),
      skippedDocuments: row.read<int>('skipped_docs'),
      totalSizeBytes: row.read<int>('total_size'),
    );
  }
}
