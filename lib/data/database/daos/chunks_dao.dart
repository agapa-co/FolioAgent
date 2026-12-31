import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';
import 'package:folio_agent/domain/documents/entities/source_code_language.dart';

part 'chunks_dao.g.dart';

/// Lightweight FTS5 match record returned by [ChunksDao.searchFts].
class FtsChunkMatch {
  final String chunkId;
  final String documentId;
  final double rank;

  const FtsChunkMatch({required this.chunkId, required this.documentId, required this.rank});
}

/// Rich joined record returned by [ChunksDao.searchFtsJoined] combining chunk,
/// document, folder, and weighted BM25 rank.
class FtsJoinedChunkRow {
  final String chunkId;
  final String documentId;
  final int chunkIndex;
  final String extractedText;
  final int? pageNumber;
  final String? heading;
  final int? startOffset;
  final int? endOffset;
  final String? locationMetadata;
  final String folderId;
  final String folderName;
  final String documentLocator;
  final String locatorKind;
  final String? rootTreeUri;
  final String relativePath;
  final String fileName;
  final String mimeType;
  final int fileSize;
  final DateTime lastModified;
  final double bm25Rank;

  const FtsJoinedChunkRow({
    required this.chunkId,
    required this.documentId,
    required this.chunkIndex,
    required this.extractedText,
    required this.pageNumber,
    required this.heading,
    required this.startOffset,
    required this.endOffset,
    required this.locationMetadata,
    required this.folderId,
    required this.folderName,
    required this.documentLocator,
    required this.locatorKind,
    required this.rootTreeUri,
    required this.relativePath,
    required this.fileName,
    required this.mimeType,
    required this.fileSize,
    required this.lastModified,
    required this.bm25Rank,
  });
}

/// Filename-matched document row returned by [ChunksDao.searchDocumentsByFilename].
class FilenameSearchMatchRow {
  final String documentId;
  final String folderId;
  final String folderName;
  final String documentLocator;
  final String locatorKind;
  final String? rootTreeUri;
  final String relativePath;
  final String fileName;
  final String mimeType;
  final int fileSize;
  final DateTime lastModified;
  final String? firstChunkId;
  final String? firstChunkText;
  final int? firstChunkPageNumber;
  final String? firstChunkHeading;
  final int? firstChunkStartOffset;
  final int? firstChunkEndOffset;
  final String? firstChunkLocationMetadata;

  const FilenameSearchMatchRow({
    required this.documentId,
    required this.folderId,
    required this.folderName,
    required this.documentLocator,
    required this.locatorKind,
    required this.rootTreeUri,
    required this.relativePath,
    required this.fileName,
    required this.mimeType,
    required this.fileSize,
    required this.lastModified,
    this.firstChunkId,
    this.firstChunkText,
    this.firstChunkPageNumber,
    this.firstChunkHeading,
    this.firstChunkStartOffset,
    this.firstChunkEndOffset,
    this.firstChunkLocationMetadata,
  });
}

@DriftAccessor(tables: [DocumentChunks, IndexedDocuments, IndexedFolders])
class ChunksDao extends DatabaseAccessor<FolioDatabase> with _$ChunksDaoMixin {
  ChunksDao(super.db);

  Future<void> replaceDocumentChunks(String documentId, List<DocumentChunksCompanion> chunks) {
    return transaction(() async {
      await (delete(documentChunks)..where((t) => t.documentId.equals(documentId))).go();
      if (chunks.isNotEmpty) {
        await batch((b) {
          b.insertAll(documentChunks, chunks);
        });
      }
    });
  }

  Future<List<DocumentChunkRow>> getChunksByDocument(String documentId) {
    return (select(documentChunks)
          ..where((t) => t.documentId.equals(documentId))
          ..orderBy([(t) => OrderingTerm.asc(t.chunkIndex)]))
        .get();
  }

  Future<List<String>> getChunkIdsForDocuments(List<String> documentIds) async {
    if (documentIds.isEmpty) return const [];
    final results = <String>[];
    const batchSize = 500;
    for (var start = 0; start < documentIds.length; start += batchSize) {
      final end = (start + batchSize) > documentIds.length ? documentIds.length : (start + batchSize);
      final slice = documentIds.sublist(start, end);
      final query = selectOnly(documentChunks)
        ..addColumns([documentChunks.id])
        ..where(documentChunks.documentId.isIn(slice));
      final rows = await query.get();
      for (final row in rows) {
        final id = row.read(documentChunks.id);
        if (id != null) results.add(id);
      }
    }
    return results;
  }

  Future<List<DocumentChunkRow>> getChunksForDocuments(List<String> documentIds) async {
    if (documentIds.isEmpty) return const [];
    final results = <DocumentChunkRow>[];
    const batchSize = 500;
    for (var start = 0; start < documentIds.length; start += batchSize) {
      final end = (start + batchSize) > documentIds.length ? documentIds.length : (start + batchSize);
      final slice = documentIds.sublist(start, end);
      final rows =
          await (select(documentChunks)
                ..where((t) => t.documentId.isIn(slice))
                ..orderBy([(t) => OrderingTerm.asc(t.documentId), (t) => OrderingTerm.asc(t.chunkIndex)]))
              .get();
      results.addAll(rows);
    }
    return results;
  }

  Future<DocumentChunkRow?> getChunkById(String chunkId) {
    return (select(documentChunks)..where((t) => t.id.equals(chunkId))).getSingleOrNull();
  }

  /// Hydrates a list of [chunkIds] with parent document and folder metadata for
  /// semantic and hybrid vector search hits.
  Future<List<FtsJoinedChunkRow>> getJoinedChunksByIds(List<String> chunkIds) async {
    if (chunkIds.isEmpty) return const [];
    final placeholders = List.filled(chunkIds.length, '?').join(', ');
    final variables = <Variable<Object>>[for (final id in chunkIds) Variable.withString(id)];

    final sql =
        'SELECT '
        'c.id AS chunk_id, '
        'c.document_id, '
        'c.chunk_index, '
        'c.extracted_text, '
        'c.page_number, '
        'c.heading, '
        'c.start_offset, '
        'c.end_offset, '
        'c.location_metadata, '
        'd.folder_id, '
        'f.display_name AS folder_name, '
        'd.document_locator, '
        'd.locator_kind, '
        'd.root_tree_uri, '
        'd.relative_path, '
        'd.file_name, '
        'd.mime_type, '
        'd.file_size, '
        'd.last_modified '
        'FROM document_chunks c '
        'INNER JOIN indexed_documents d ON d.id = c.document_id '
        'INNER JOIN indexed_folders f ON f.id = d.folder_id '
        'WHERE f.enabled = 1 AND c.id IN ($placeholders)';

    final rows = await customSelect(sql, variables: variables, readsFrom: {documentChunks, indexedDocuments, indexedFolders}).get();

    return [
      for (final row in rows)
        FtsJoinedChunkRow(
          chunkId: row.read<String>('chunk_id'),
          documentId: row.read<String>('document_id'),
          chunkIndex: row.read<int>('chunk_index'),
          extractedText: row.read<String>('extracted_text'),
          pageNumber: row.readNullable<int>('page_number'),
          heading: row.readNullable<String>('heading'),
          startOffset: row.readNullable<int>('start_offset'),
          endOffset: row.readNullable<int>('end_offset'),
          locationMetadata: row.readNullable<String>('location_metadata'),
          folderId: row.read<String>('folder_id'),
          folderName: row.read<String>('folder_name'),
          documentLocator: row.read<String>('document_locator'),
          locatorKind: row.read<String>('locator_kind'),
          rootTreeUri: row.readNullable<String>('root_tree_uri'),
          relativePath: row.read<String>('relative_path'),
          fileName: row.read<String>('file_name'),
          mimeType: row.read<String>('mime_type'),
          fileSize: row.read<int>('file_size'),
          lastModified: _readDateTime(row, 'last_modified'),
          bm25Rank: 0.0,
        ),
    ];
  }

  /// Queries the synchronized `chunks_fts` FTS5 virtual table ordered by BM25.
  Future<List<FtsChunkMatch>> searchFts(String ftsMatchQuery, {int limit = 50}) async {
    final rows = await customSelect(
      'SELECT id AS chunk_id, document_id, bm25(chunks_fts) AS rank '
      'FROM chunks_fts '
      'WHERE chunks_fts MATCH ? '
      'ORDER BY rank ASC '
      'LIMIT ?',
      variables: [Variable.withString(ftsMatchQuery), Variable.withInt(limit)],
      readsFrom: {documentChunks},
    ).get();

    return [
      for (final row in rows)
        FtsChunkMatch(chunkId: row.read<String>('chunk_id'), documentId: row.read<String>('document_id'), rank: row.read<double>('rank')),
    ];
  }

  /// Queries `chunks_fts` joined with `document_chunks`, `indexed_documents`,
  /// and enabled `indexed_folders`, weighting `heading` matches 2.5x over body text.
  Future<List<FtsJoinedChunkRow>> searchFtsJoined(
    String ftsMatchQuery, {
    Set<String> folderIds = const {},
    Set<({String folderId, String relativePath})> subfolderPaths = const {},
    Set<String> folderNameQueries = const {},
    Set<String> fileExtensions = const {},
    Set<String> tagQueries = const {},
    Set<String> collectionQueries = const {},
    Set<String> hasFlags = const {},
    DateTime? modifiedAfter,
    DateTime? modifiedBefore,
    int? minFileSizeBytes,
    int? maxFileSizeBytes,
    int limit = 150,
  }) async {
    final whereClauses = <String>['chunks_fts MATCH ?', 'f.enabled = 1'];
    final variables = <Variable<Object>>[Variable.withString(ftsMatchQuery)];

    _appendExtendedFilters(
      whereClauses: whereClauses,
      variables: variables,
      folderIds: folderIds,
      subfolderPaths: subfolderPaths,
      folderNameQueries: folderNameQueries,
      fileExtensions: fileExtensions,
      tagQueries: tagQueries,
      collectionQueries: collectionQueries,
      hasFlags: hasFlags,
      modifiedAfter: modifiedAfter,
      modifiedBefore: modifiedBefore,
      minFileSizeBytes: minFileSizeBytes,
      maxFileSizeBytes: maxFileSizeBytes,
    );

    variables.add(Variable.withInt(limit));

    final sql =
        'SELECT '
        'c.id AS chunk_id, '
        'c.document_id, '
        'c.chunk_index, '
        'c.extracted_text, '
        'c.page_number, '
        'c.heading, '
        'c.start_offset, '
        'c.end_offset, '
        'c.location_metadata, '
        'd.folder_id, '
        'f.display_name AS folder_name, '
        'd.document_locator, '
        'd.locator_kind, '
        'd.root_tree_uri, '
        'd.relative_path, '
        'd.file_name, '
        'd.mime_type, '
        'd.file_size, '
        'd.last_modified, '
        'bm25(chunks_fts, 1.0, 2.5) AS bm25_rank '
        'FROM chunks_fts '
        'INNER JOIN document_chunks c ON c.rowid = chunks_fts.rowid '
        'INNER JOIN indexed_documents d ON d.id = c.document_id '
        'INNER JOIN indexed_folders f ON f.id = d.folder_id '
        'WHERE ${whereClauses.join(' AND ')} '
        'ORDER BY bm25_rank ASC '
        'LIMIT ?';

    final rows = await customSelect(sql, variables: variables, readsFrom: {documentChunks, indexedDocuments, indexedFolders}).get();

    return [
      for (final row in rows)
        FtsJoinedChunkRow(
          chunkId: row.read<String>('chunk_id'),
          documentId: row.read<String>('document_id'),
          chunkIndex: row.read<int>('chunk_index'),
          extractedText: row.read<String>('extracted_text'),
          pageNumber: row.readNullable<int>('page_number'),
          heading: row.readNullable<String>('heading'),
          startOffset: row.readNullable<int>('start_offset'),
          endOffset: row.readNullable<int>('end_offset'),
          locationMetadata: row.readNullable<String>('location_metadata'),
          folderId: row.read<String>('folder_id'),
          folderName: row.read<String>('folder_name'),
          documentLocator: row.read<String>('document_locator'),
          locatorKind: row.read<String>('locator_kind'),
          rootTreeUri: row.readNullable<String>('root_tree_uri'),
          relativePath: row.read<String>('relative_path'),
          fileName: row.read<String>('file_name'),
          mimeType: row.read<String>('mime_type'),
          fileSize: row.read<int>('file_size'),
          lastModified: _readDateTime(row, 'last_modified'),
          bm25Rank: row.read<double>('bm25_rank'),
        ),
    ];
  }

  /// Searches enabled indexed documents whose `file_name` or `relative_path`
  /// contains every term in [terms] (case-insensitive) for filename search & boost.
  Future<List<FilenameSearchMatchRow>> searchDocumentsByFilename(
    List<String> terms, {
    Set<String> folderIds = const {},
    Set<({String folderId, String relativePath})> subfolderPaths = const {},
    Set<String> folderNameQueries = const {},
    Set<String> fileExtensions = const {},
    Set<String> tagQueries = const {},
    Set<String> collectionQueries = const {},
    Set<String> hasFlags = const {},
    DateTime? modifiedAfter,
    DateTime? modifiedBefore,
    int? minFileSizeBytes,
    int? maxFileSizeBytes,
    int limit = 50,
  }) async {
    if (terms.isEmpty) return const [];

    final whereClauses = <String>['f.enabled = 1'];
    final variables = <Variable<Object>>[];

    for (final term in terms) {
      final escaped = _escapeLike(term.toLowerCase());
      whereClauses.add("(LOWER(d.file_name) LIKE ? ESCAPE '\\' OR LOWER(d.relative_path) LIKE ? ESCAPE '\\')");
      variables.add(Variable.withString('%$escaped%'));
      variables.add(Variable.withString('%$escaped%'));
    }

    _appendExtendedFilters(
      whereClauses: whereClauses,
      variables: variables,
      folderIds: folderIds,
      subfolderPaths: subfolderPaths,
      folderNameQueries: folderNameQueries,
      fileExtensions: fileExtensions,
      tagQueries: tagQueries,
      collectionQueries: collectionQueries,
      hasFlags: hasFlags,
      modifiedAfter: modifiedAfter,
      modifiedBefore: modifiedBefore,
      minFileSizeBytes: minFileSizeBytes,
      maxFileSizeBytes: maxFileSizeBytes,
    );

    variables.add(Variable.withInt(limit));

    final sql =
        'SELECT '
        'd.id AS document_id, '
        'd.folder_id, '
        'f.display_name AS folder_name, '
        'd.document_locator, '
        'd.locator_kind, '
        'd.root_tree_uri, '
        'd.relative_path, '
        'd.file_name, '
        'd.mime_type, '
        'd.file_size, '
        'd.last_modified, '
        'c.id AS first_chunk_id, '
        'c.extracted_text AS first_chunk_text, '
        'c.page_number AS first_chunk_page_number, '
        'c.heading AS first_chunk_heading, '
        'c.start_offset AS first_chunk_start_offset, '
        'c.end_offset AS first_chunk_end_offset, '
        'c.location_metadata AS first_chunk_location_metadata '
        'FROM indexed_documents d '
        'INNER JOIN indexed_folders f ON f.id = d.folder_id '
        'LEFT JOIN document_chunks c ON c.document_id = d.id AND c.chunk_index = 0 '
        'WHERE ${whereClauses.join(' AND ')} '
        'ORDER BY d.last_modified DESC '
        'LIMIT ?';

    final rows = await customSelect(sql, variables: variables, readsFrom: {documentChunks, indexedDocuments, indexedFolders}).get();

    return [
      for (final row in rows)
        FilenameSearchMatchRow(
          documentId: row.read<String>('document_id'),
          folderId: row.read<String>('folder_id'),
          folderName: row.read<String>('folder_name'),
          documentLocator: row.read<String>('document_locator'),
          locatorKind: row.read<String>('locator_kind'),
          rootTreeUri: row.readNullable<String>('root_tree_uri'),
          relativePath: row.read<String>('relative_path'),
          fileName: row.read<String>('file_name'),
          mimeType: row.read<String>('mime_type'),
          fileSize: row.read<int>('file_size'),
          lastModified: _readDateTime(row, 'last_modified'),
          firstChunkId: row.readNullable<String>('first_chunk_id'),
          firstChunkText: row.readNullable<String>('first_chunk_text'),
          firstChunkPageNumber: row.readNullable<int>('first_chunk_page_number'),
          firstChunkHeading: row.readNullable<String>('first_chunk_heading'),
          firstChunkStartOffset: row.readNullable<int>('first_chunk_start_offset'),
          firstChunkEndOffset: row.readNullable<int>('first_chunk_end_offset'),
          firstChunkLocationMetadata: row.readNullable<String>('first_chunk_location_metadata'),
        ),
    ];
  }

  /// Queries enabled indexed documents matching structured DSL / UI filters
  /// without requiring free-text terms (e.g. `type:cs size:>10kb after:2026-01-01`).
  Future<List<FilenameSearchMatchRow>> searchDocumentsByFilterOnly({
    Set<String> folderIds = const {},
    Set<({String folderId, String relativePath})> subfolderPaths = const {},
    Set<String> folderNameQueries = const {},
    Set<String> fileExtensions = const {},
    Set<String> tagQueries = const {},
    Set<String> collectionQueries = const {},
    Set<String> hasFlags = const {},
    DateTime? modifiedAfter,
    DateTime? modifiedBefore,
    int? minFileSizeBytes,
    int? maxFileSizeBytes,
    int limit = 50,
  }) async {
    final whereClauses = <String>['f.enabled = 1'];
    final variables = <Variable<Object>>[];

    _appendExtendedFilters(
      whereClauses: whereClauses,
      variables: variables,
      folderIds: folderIds,
      subfolderPaths: subfolderPaths,
      folderNameQueries: folderNameQueries,
      fileExtensions: fileExtensions,
      tagQueries: tagQueries,
      collectionQueries: collectionQueries,
      hasFlags: hasFlags,
      modifiedAfter: modifiedAfter,
      modifiedBefore: modifiedBefore,
      minFileSizeBytes: minFileSizeBytes,
      maxFileSizeBytes: maxFileSizeBytes,
    );

    variables.add(Variable.withInt(limit));

    final sql =
        'SELECT '
        'd.id AS document_id, '
        'd.folder_id, '
        'f.display_name AS folder_name, '
        'd.document_locator, '
        'd.locator_kind, '
        'd.root_tree_uri, '
        'd.relative_path, '
        'd.file_name, '
        'd.mime_type, '
        'd.file_size, '
        'd.last_modified, '
        'c.id AS first_chunk_id, '
        'c.extracted_text AS first_chunk_text, '
        'c.page_number AS first_chunk_page_number, '
        'c.heading AS first_chunk_heading, '
        'c.start_offset AS first_chunk_start_offset, '
        'c.end_offset AS first_chunk_end_offset, '
        'c.location_metadata AS first_chunk_location_metadata '
        'FROM indexed_documents d '
        'INNER JOIN indexed_folders f ON f.id = d.folder_id '
        'LEFT JOIN document_chunks c ON c.document_id = d.id AND c.chunk_index = 0 '
        'WHERE ${whereClauses.join(' AND ')} '
        'ORDER BY d.last_modified DESC '
        'LIMIT ?';

    final rows = await customSelect(sql, variables: variables, readsFrom: {documentChunks, indexedDocuments, indexedFolders}).get();

    return [
      for (final row in rows)
        FilenameSearchMatchRow(
          documentId: row.read<String>('document_id'),
          folderId: row.read<String>('folder_id'),
          folderName: row.read<String>('folder_name'),
          documentLocator: row.read<String>('document_locator'),
          locatorKind: row.read<String>('locator_kind'),
          rootTreeUri: row.readNullable<String>('root_tree_uri'),
          relativePath: row.read<String>('relative_path'),
          fileName: row.read<String>('file_name'),
          mimeType: row.read<String>('mime_type'),
          fileSize: row.read<int>('file_size'),
          lastModified: _readDateTime(row, 'last_modified'),
          firstChunkId: row.readNullable<String>('first_chunk_id'),
          firstChunkText: row.readNullable<String>('first_chunk_text'),
          firstChunkPageNumber: row.readNullable<int>('first_chunk_page_number'),
          firstChunkHeading: row.readNullable<String>('first_chunk_heading'),
          firstChunkStartOffset: row.readNullable<int>('first_chunk_start_offset'),
          firstChunkEndOffset: row.readNullable<int>('first_chunk_end_offset'),
          firstChunkLocationMetadata: row.readNullable<String>('first_chunk_location_metadata'),
        ),
    ];
  }

  /// Lazily queries `(folderId, relativePath)` pairs for enabled folders so the
  /// Search folder picker can present nested subfolders without background cost.
  Future<Map<String, List<String>>> getRelativePathsByEnabledFolder() async {
    final rows = await customSelect(
      'SELECT d.folder_id, d.relative_path '
      'FROM indexed_documents d '
      'INNER JOIN indexed_folders f ON f.id = d.folder_id '
      'WHERE f.enabled = 1',
      readsFrom: {indexedDocuments, indexedFolders},
    ).get();

    final result = <String, List<String>>{};
    for (final row in rows) {
      final folderId = row.read<String>('folder_id');
      final relPath = row.read<String>('relative_path');
      (result[folderId] ??= <String>[]).add(relPath);
    }
    return result;
  }

  static void _appendExtendedFilters({
    required List<String> whereClauses,
    required List<Variable<Object>> variables,
    required Set<String> folderIds,
    required Set<({String folderId, String relativePath})> subfolderPaths,
    required Set<String> folderNameQueries,
    required Set<String> fileExtensions,
    Set<String> tagQueries = const {},
    Set<String> collectionQueries = const {},
    Set<String> hasFlags = const {},
    DateTime? modifiedAfter,
    DateTime? modifiedBefore,
    int? minFileSizeBytes,
    int? maxFileSizeBytes,
  }) {
    if (folderIds.isNotEmpty || subfolderPaths.isNotEmpty) {
      final scopeClauses = <String>[];
      if (folderIds.isNotEmpty) {
        final placeholders = List.filled(folderIds.length, '?').join(', ');
        scopeClauses.add('d.folder_id IN ($placeholders)');
        for (final id in folderIds) {
          variables.add(Variable.withString(id));
        }
      }
      for (final sub in subfolderPaths) {
        final norm = sub.relativePath.replaceAll(r'\', '/').trim().replaceAll(RegExp(r'^/+|/+$'), '');
        if (norm.isEmpty) {
          scopeClauses.add('d.folder_id = ?');
          variables.add(Variable.withString(sub.folderId));
        } else {
          final escaped = _escapeLike(norm);
          scopeClauses.add("(d.folder_id = ? AND REPLACE(d.relative_path, '\\', '/') LIKE ? ESCAPE '\\')");
          variables.add(Variable.withString(sub.folderId));
          variables.add(Variable.withString('$escaped/%'));
        }
      }
      if (scopeClauses.isNotEmpty) {
        whereClauses.add('(${scopeClauses.join(' OR ')})');
      }
    }

    for (final rawQuery in folderNameQueries) {
      final norm = rawQuery.replaceAll(r'\', '/').trim().replaceAll(RegExp(r'^/+|/+$'), '').toLowerCase();
      if (norm.isEmpty) continue;
      final escaped = _escapeLike(norm);
      whereClauses.add(
        "(LOWER(f.display_name) LIKE ? ESCAPE '\\' OR LOWER(REPLACE(d.relative_path, '\\', '/')) LIKE ? ESCAPE '\\' OR LOWER(f.display_name || '/' || REPLACE(d.relative_path, '\\', '/')) LIKE ? ESCAPE '\\')",
      );
      variables.add(Variable.withString('%$escaped%'));
      variables.add(Variable.withString('%$escaped/%'));
      variables.add(Variable.withString('%$escaped/%'));
    }

    if (fileExtensions.isNotEmpty) {
      final expanded = SourceCodeLanguageRegistry.expandFileTypeAliases(fileExtensions);
      final extClauses = <String>[];
      for (final ext in expanded) {
        extClauses.add("LOWER(d.file_name) LIKE ? ESCAPE '\\'");
        variables.add(Variable.withString('%.${_escapeLike(ext)}'));
      }
      if (extClauses.isNotEmpty) {
        whereClauses.add('(${extClauses.join(' OR ')})');
      }
    }

    if (modifiedAfter != null) {
      whereClauses.add('d.last_modified >= ?');
      variables.add(Variable.withInt(modifiedAfter.toUtc().millisecondsSinceEpoch ~/ 1000));
    }
    if (modifiedBefore != null) {
      whereClauses.add('d.last_modified <= ?');
      variables.add(Variable.withInt(modifiedBefore.toUtc().millisecondsSinceEpoch ~/ 1000));
    }
    if (minFileSizeBytes != null) {
      whereClauses.add('d.file_size >= ?');
      variables.add(Variable.withInt(minFileSizeBytes));
    }
    if (maxFileSizeBytes != null) {
      whereClauses.add('d.file_size <= ?');
      variables.add(Variable.withInt(maxFileSizeBytes));
    }

    if (tagQueries.isNotEmpty) {
      final tagClauses = <String>[];
      for (final rawTag in tagQueries) {
        final norm = rawTag.trim().toLowerCase();
        if (norm.isEmpty) continue;
        final escaped = _escapeLike(norm);
        tagClauses.add("(LOWER(t.name) = ? OR LOWER(t.name) LIKE ? ESCAPE '\\' OR t.id = ?)");
        variables.add(Variable.withString(norm));
        variables.add(Variable.withString('$escaped/%'));
        variables.add(Variable.withString(rawTag.trim()));
      }
      if (tagClauses.isNotEmpty) {
        whereClauses.add(
          'EXISTS (SELECT 1 FROM document_tags dt INNER JOIN tags t ON t.id = dt.tag_id WHERE dt.document_id = d.id AND (${tagClauses.join(' OR ')}))',
        );
      }
    }

    if (collectionQueries.isNotEmpty) {
      final colClauses = <String>[];
      for (final rawCol in collectionQueries) {
        final norm = rawCol.trim().toLowerCase();
        if (norm.isEmpty) continue;
        colClauses.add('(LOWER(col.name) = ? OR col.id = ?)');
        variables.add(Variable.withString(norm));
        variables.add(Variable.withString(rawCol.trim()));
      }
      if (colClauses.isNotEmpty) {
        whereClauses.add(
          'EXISTS (SELECT 1 FROM collection_documents cd INNER JOIN collections col ON col.id = cd.collection_id WHERE cd.document_id = d.id AND (${colClauses.join(' OR ')}))',
        );
      }
    }

    for (final flag in hasFlags) {
      switch (flag.trim().toLowerCase()) {
        case 'notes':
          whereClauses.add(
            "EXISTS (SELECT 1 FROM document_annotations a WHERE a.document_id = d.id AND (a.kind = 'note' OR TRIM(a.note_markdown) != ''))",
          );
        case 'highlights':
          whereClauses.add("EXISTS (SELECT 1 FROM document_annotations a WHERE a.document_id = d.id AND a.kind = 'highlight')");
        case 'bookmarks':
          whereClauses.add('EXISTS (SELECT 1 FROM document_bookmarks b WHERE b.document_id = d.id)');
        default:
          whereClauses.add(
            '(EXISTS (SELECT 1 FROM document_annotations a WHERE a.document_id = d.id) OR EXISTS (SELECT 1 FROM document_bookmarks b WHERE b.document_id = d.id))',
          );
      }
    }
  }

  static String _escapeLike(String input) {
    return input.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');
  }

  DateTime _readDateTime(QueryRow row, String column) {
    final value = row.data[column];
    if (value is int) {
      // Drift stores DateTime columns as Unix epoch seconds by default.
      return DateTime.fromMillisecondsSinceEpoch(value * 1000, isUtc: true);
    }
    if (value is String) {
      return DateTime.tryParse(value)?.toUtc() ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    }
    return row.read<DateTime>(column).toUtc();
  }
}
