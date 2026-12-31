import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/database/tables.dart';

part 'knowledge_dao.g.dart';

class JoinedAnnotationSearchRow {
  final String id;
  final String documentId;
  final String? chunkId;
  final String kind;
  final String quoteText;
  final String noteMarkdown;
  final String colorToken;
  final String anchorJson;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String fileName;
  final String folderName;
  final double rank;

  const JoinedAnnotationSearchRow({
    required this.id,
    required this.documentId,
    required this.chunkId,
    required this.kind,
    required this.quoteText,
    required this.noteMarkdown,
    required this.colorToken,
    required this.anchorJson,
    required this.createdAt,
    required this.updatedAt,
    required this.fileName,
    required this.folderName,
    required this.rank,
  });
}

@DriftAccessor(
  tables: [Tags, DocumentTags, Collections, CollectionDocuments, DocumentBookmarks, DocumentAnnotations, IndexedDocuments, IndexedFolders],
)
class KnowledgeDao extends DatabaseAccessor<FolioDatabase> with _$KnowledgeDaoMixin {
  KnowledgeDao(super.db);

  // --- Tags ---

  Stream<List<TagRow>> watchTags() => (select(tags)..orderBy([(t) => OrderingTerm.asc(t.name)])).watch();

  Future<List<TagRow>> getTags() => (select(tags)..orderBy([(t) => OrderingTerm.asc(t.name)])).get();

  Future<TagRow?> getTagByName(String name) {
    return (select(tags)..where((t) => t.name.lower().equals(name.toLowerCase()))).getSingleOrNull();
  }

  Future<void> upsertTag(TagsCompanion entry) => into(tags).insertOnConflictUpdate(entry);

  Future<int> deleteTagById(String id) => (delete(tags)..where((t) => t.id.equals(id))).go();

  Future<Map<String, int>> getTagDocumentCounts() async {
    final rows = await customSelect('SELECT tag_id, COUNT(*) AS cnt FROM document_tags GROUP BY tag_id', readsFrom: {documentTags}).get();
    return {for (final r in rows) r.read<String>('tag_id'): r.read<int>('cnt')};
  }

  Stream<List<TagRow>> watchTagsForDocument(String documentId) {
    final query = select(tags).join([innerJoin(documentTags, documentTags.tagId.equalsExp(tags.id))])
      ..where(documentTags.documentId.equals(documentId))
      ..orderBy([OrderingTerm.asc(tags.name)]);
    return query.watch().map((rows) => [for (final r in rows) r.readTable(tags)]);
  }

  Future<List<TagRow>> getTagsForDocument(String documentId) async {
    final query = select(tags).join([innerJoin(documentTags, documentTags.tagId.equalsExp(tags.id))])
      ..where(documentTags.documentId.equals(documentId))
      ..orderBy([OrderingTerm.asc(tags.name)]);
    final rows = await query.get();
    return [for (final r in rows) r.readTable(tags)];
  }

  Future<void> setDocumentTags(String documentId, List<String> tagIds) {
    final now = DateTime.now().toUtc();
    return transaction(() async {
      await (delete(documentTags)..where((t) => t.documentId.equals(documentId))).go();
      if (tagIds.isNotEmpty) {
        await batch((b) {
          b.insertAll(documentTags, [
            for (final tid in tagIds.toSet()) DocumentTagsCompanion.insert(documentId: documentId, tagId: tid, createdAt: now),
          ], mode: InsertMode.insertOrIgnore);
        });
      }
    });
  }

  Future<void> addTagToDocuments(String tagId, List<String> documentIds) {
    if (documentIds.isEmpty) return Future.value();
    final now = DateTime.now().toUtc();
    return batch((b) {
      b.insertAll(documentTags, [
        for (final docId in documentIds.toSet()) DocumentTagsCompanion.insert(documentId: docId, tagId: tagId, createdAt: now),
      ], mode: InsertMode.insertOrIgnore);
    });
  }

  Future<void> removeTagFromDocuments(String tagId, List<String> documentIds) {
    if (documentIds.isEmpty) return Future.value();
    return (delete(documentTags)..where((t) => t.tagId.equals(tagId) & t.documentId.isIn(documentIds))).go();
  }

  Future<Set<String>> getDocumentIdsForTagQueries(Set<String> tagQueries) async {
    if (tagQueries.isEmpty) return const {};
    final clauses = <String>[];
    final vars = <Variable<Object>>[];
    for (final raw in tagQueries) {
      final norm = raw.trim().toLowerCase();
      if (norm.isEmpty) continue;
      clauses.add('(LOWER(t.name) = ? OR LOWER(t.name) LIKE ? OR t.id = ?)');
      vars.add(Variable.withString(norm));
      vars.add(Variable.withString('$norm/%'));
      vars.add(Variable.withString(raw.trim()));
    }
    if (clauses.isEmpty) return const {};
    final rows = await customSelect(
      'SELECT DISTINCT dt.document_id FROM document_tags dt '
      'INNER JOIN tags t ON t.id = dt.tag_id '
      'WHERE ${clauses.join(' OR ')}',
      variables: vars,
      readsFrom: {documentTags, tags},
    ).get();
    return {for (final r in rows) r.read<String>('document_id')};
  }

  /// Returns `documentId -> set of lowercase tag names and tag IDs` for vector index enrichment.
  Future<Map<String, Set<String>>> getAllDocumentTagLookup() async {
    final rows = await customSelect(
      'SELECT dt.document_id, t.id AS tag_id, LOWER(t.name) AS tag_name '
      'FROM document_tags dt INNER JOIN tags t ON t.id = dt.tag_id',
      readsFrom: {documentTags, tags},
    ).get();
    final map = <String, Set<String>>{};
    for (final r in rows) {
      final docId = r.read<String>('document_id');
      final tagId = r.read<String>('tag_id').toLowerCase();
      final tagName = r.read<String>('tag_name');
      final target = map[docId] ??= <String>{};
      target.add(tagId);
      target.add(tagName);
      // Include hierarchical ancestor prefixes so `tag:research` matches `research/llm/rag`.
      final parts = tagName.split('/');
      var prefix = '';
      for (var i = 0; i < parts.length - 1; i++) {
        prefix = prefix.isEmpty ? parts[i] : '$prefix/${parts[i]}';
        target.add(prefix);
      }
    }
    return map;
  }

  // --- Collections ---

  Stream<List<CollectionRow>> watchCollections() => (select(collections)..orderBy([(t) => OrderingTerm.asc(t.name)])).watch();

  Future<List<CollectionRow>> getCollections() => (select(collections)..orderBy([(t) => OrderingTerm.asc(t.name)])).get();

  Future<CollectionRow?> getCollectionById(String id) {
    return (select(collections)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<void> upsertCollection(CollectionsCompanion entry) => into(collections).insertOnConflictUpdate(entry);

  Future<int> deleteCollectionById(String id) => (delete(collections)..where((t) => t.id.equals(id))).go();

  Future<Map<String, int>> getCollectionDocumentCounts() async {
    final rows = await customSelect(
      'SELECT collection_id, COUNT(*) AS cnt FROM collection_documents GROUP BY collection_id',
      readsFrom: {collectionDocuments},
    ).get();
    return {for (final r in rows) r.read<String>('collection_id'): r.read<int>('cnt')};
  }

  Stream<List<CollectionRow>> watchCollectionsForDocument(String documentId) {
    final query = select(collections).join([innerJoin(collectionDocuments, collectionDocuments.collectionId.equalsExp(collections.id))])
      ..where(collectionDocuments.documentId.equals(documentId))
      ..orderBy([OrderingTerm.asc(collections.name)]);
    return query.watch().map((rows) => [for (final r in rows) r.readTable(collections)]);
  }

  Future<List<CollectionRow>> getCollectionsForDocument(String documentId) async {
    final query = select(collections).join([innerJoin(collectionDocuments, collectionDocuments.collectionId.equalsExp(collections.id))])
      ..where(collectionDocuments.documentId.equals(documentId))
      ..orderBy([OrderingTerm.asc(collections.name)]);
    final rows = await query.get();
    return [for (final r in rows) r.readTable(collections)];
  }

  Future<List<String>> getDocumentIdsInCollection(String collectionId) async {
    final rows = await (select(collectionDocuments)..where((t) => t.collectionId.equals(collectionId))).get();
    return [for (final r in rows) r.documentId];
  }

  Future<void> addDocumentsToCollection(String collectionId, List<String> documentIds) {
    if (documentIds.isEmpty) return Future.value();
    final now = DateTime.now().toUtc();
    return batch((b) {
      b.insertAll(collectionDocuments, [
        for (final docId in documentIds.toSet())
          CollectionDocumentsCompanion.insert(collectionId: collectionId, documentId: docId, addedAt: now),
      ], mode: InsertMode.insertOrIgnore);
    });
  }

  Future<void> removeDocumentsFromCollection(String collectionId, List<String> documentIds) {
    if (documentIds.isEmpty) return Future.value();
    return (delete(collectionDocuments)..where((t) => t.collectionId.equals(collectionId) & t.documentId.isIn(documentIds))).go();
  }

  Future<Set<String>> getDocumentIdsForCollectionQueries(Set<String> queries) async {
    if (queries.isEmpty) return const {};
    final clauses = <String>[];
    final vars = <Variable<Object>>[];
    for (final raw in queries) {
      final norm = raw.trim().toLowerCase();
      if (norm.isEmpty) continue;
      clauses.add('(LOWER(c.name) = ? OR c.id = ?)');
      vars.add(Variable.withString(norm));
      vars.add(Variable.withString(raw.trim()));
    }
    if (clauses.isEmpty) return const {};
    final rows = await customSelect(
      'SELECT DISTINCT cd.document_id FROM collection_documents cd '
      'INNER JOIN collections c ON c.id = cd.collection_id '
      'WHERE ${clauses.join(' OR ')}',
      variables: vars,
      readsFrom: {collectionDocuments, collections},
    ).get();
    return {for (final r in rows) r.read<String>('document_id')};
  }

  Future<Map<String, Set<String>>> getAllDocumentCollectionLookup() async {
    final rows = await customSelect(
      'SELECT cd.document_id, c.id AS col_id, LOWER(c.name) AS col_name '
      'FROM collection_documents cd INNER JOIN collections c ON c.id = cd.collection_id',
      readsFrom: {collectionDocuments, collections},
    ).get();
    final map = <String, Set<String>>{};
    for (final r in rows) {
      final target = map[r.read<String>('document_id')] ??= <String>{};
      target.add(r.read<String>('col_id').toLowerCase());
      target.add(r.read<String>('col_name'));
    }
    return map;
  }

  // --- Bookmarks ---

  Stream<List<DocumentBookmarkRow>> watchBookmarksForDocument(String documentId) {
    return (select(documentBookmarks)
          ..where((t) => t.documentId.equals(documentId))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .watch();
  }

  Future<List<DocumentBookmarkRow>> getBookmarksForDocument(String documentId) {
    return (select(documentBookmarks)
          ..where((t) => t.documentId.equals(documentId))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
  }

  Future<void> upsertBookmark(DocumentBookmarksCompanion entry) => into(documentBookmarks).insertOnConflictUpdate(entry);

  Future<int> deleteBookmarkById(String id) => (delete(documentBookmarks)..where((t) => t.id.equals(id))).go();

  // --- Annotations ---

  Stream<List<DocumentAnnotationRow>> watchAnnotationsForDocument(String documentId) {
    return (select(documentAnnotations)
          ..where((t) => t.documentId.equals(documentId))
          ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
        .watch();
  }

  Future<List<DocumentAnnotationRow>> getAnnotationsForDocument(String documentId) {
    return (select(documentAnnotations)
          ..where((t) => t.documentId.equals(documentId))
          ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
        .get();
  }

  Future<List<DocumentAnnotationRow>> getAllAnnotations({int limit = 200}) {
    return (select(documentAnnotations)
          ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])
          ..limit(limit))
        .get();
  }

  Future<void> upsertAnnotation(DocumentAnnotationsCompanion entry) => into(documentAnnotations).insertOnConflictUpdate(entry);

  Future<int> deleteAnnotationById(String id) => (delete(documentAnnotations)..where((t) => t.id.equals(id))).go();

  /// Returns the set of document IDs that have at least one annotation or bookmark.
  Future<Set<String>> getAnnotatedDocumentIds() async {
    final rows = await customSelect(
      'SELECT DISTINCT document_id FROM document_annotations '
      'UNION '
      'SELECT DISTINCT document_id FROM document_bookmarks',
      readsFrom: {documentAnnotations, documentBookmarks},
    ).get();
    return {for (final r in rows) r.read<String>('document_id')};
  }

  /// Queries `annotations_fts` (external-content FTS5 virtual table) joined with document metadata.
  Future<List<JoinedAnnotationSearchRow>> searchAnnotationsFts(String ftsMatchQuery, {String? documentId, int limit = 40}) async {
    final where = <String>['annotations_fts MATCH ?', 'f.enabled = 1'];
    final vars = <Variable<Object>>[Variable.withString(ftsMatchQuery)];
    if (documentId != null && documentId.isNotEmpty) {
      where.add('a.document_id = ?');
      vars.add(Variable.withString(documentId));
    }
    vars.add(Variable.withInt(limit.clamp(1, 200)));

    final sql =
        'SELECT a.id, a.document_id, a.chunk_id, a.kind, a.quote_text, a.note_markdown, '
        'a.color_token, a.anchor_json, a.created_at, a.updated_at, '
        'd.file_name, f.display_name AS folder_name, bm25(annotations_fts) AS rank '
        'FROM annotations_fts '
        'INNER JOIN document_annotations a ON a.rowid = annotations_fts.rowid '
        'INNER JOIN indexed_documents d ON d.id = a.document_id '
        'INNER JOIN indexed_folders f ON f.id = d.folder_id '
        'WHERE ${where.join(' AND ')} '
        'ORDER BY rank ASC '
        'LIMIT ?';

    final rows = await customSelect(sql, variables: vars, readsFrom: {documentAnnotations, indexedDocuments, indexedFolders}).get();
    return [
      for (final r in rows)
        JoinedAnnotationSearchRow(
          id: r.read<String>('id'),
          documentId: r.read<String>('document_id'),
          chunkId: r.readNullable<String>('chunk_id'),
          kind: r.read<String>('kind'),
          quoteText: r.read<String>('quote_text'),
          noteMarkdown: r.read<String>('note_markdown'),
          colorToken: r.read<String>('color_token'),
          anchorJson: r.read<String>('anchor_json'),
          createdAt: _readDateTime(r, 'created_at'),
          updatedAt: _readDateTime(r, 'updated_at'),
          fileName: r.read<String>('file_name'),
          folderName: r.read<String>('folder_name'),
          rank: r.read<double>('rank'),
        ),
    ];
  }

  DateTime _readDateTime(QueryRow row, String col) {
    final v = row.data[col];
    if (v is int) return DateTime.fromMillisecondsSinceEpoch(v * 1000, isUtc: true);
    if (v is String) return DateTime.tryParse(v)?.toUtc() ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return row.read<DateTime>(col).toUtc();
  }
}
