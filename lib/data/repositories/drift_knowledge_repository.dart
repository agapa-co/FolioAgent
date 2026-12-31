import 'package:drift/drift.dart';
import 'package:folio_agent/data/database/daos/knowledge_dao.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/services/search/keyword/fts_query_builder.dart';
import 'package:uuid/uuid.dart';

/// Drift-backed implementation of [IKnowledgeRepository].
class DriftKnowledgeRepository implements IKnowledgeRepository {
  static const Uuid _uuid = Uuid();
  static const FtsQueryBuilder _ftsBuilder = FtsQueryBuilder();

  final FolioDatabase _db;

  DriftKnowledgeRepository(this._db);

  KnowledgeDao get _dao => _db.knowledgeDao;

  // --- Tags ---

  @override
  Stream<List<KnowledgeTag>> watchTags() {
    return _dao.watchTags().asyncMap((rows) async {
      final counts = await _dao.getTagDocumentCounts();
      return [for (final r in rows) _mapTag(r, counts[r.id] ?? 0)];
    });
  }

  @override
  Future<List<KnowledgeTag>> getTags() async {
    final rows = await _dao.getTags();
    final counts = await _dao.getTagDocumentCounts();
    return [for (final r in rows) _mapTag(r, counts[r.id] ?? 0)];
  }

  @override
  Future<KnowledgeTag> createOrGetTag({required String name, TagColorToken colorToken = TagColorToken.neutral}) async {
    final normalized = KnowledgeTag.normalizeName(name);
    if (normalized.isEmpty) {
      throw ArgumentError('Tag name cannot be empty.');
    }
    final existing = await _dao.getTagByName(normalized);
    if (existing != null) {
      return _mapTag(existing, 0);
    }

    // Ensure hierarchical parent tags exist (e.g. `research` -> `research/llm` -> `research/llm/rag`).
    String? parentId;
    final segments = normalized.split('/');
    if (segments.length > 1) {
      final parentPath = segments.sublist(0, segments.length - 1).join('/');
      final parent = await createOrGetTag(name: parentPath, colorToken: colorToken);
      parentId = parent.id;
    }

    final now = DateTime.now().toUtc();
    final tag = KnowledgeTag(id: _uuid.v4(), name: normalized, parentId: parentId, colorToken: colorToken, createdAt: now);
    await _dao.upsertTag(
      TagsCompanion(
        id: Value(tag.id),
        name: Value(tag.name),
        parentId: Value(tag.parentId),
        colorToken: Value(tag.colorToken.storageKey),
        createdAt: Value(tag.createdAt),
      ),
    );
    return tag;
  }

  @override
  Future<void> updateTag(KnowledgeTag tag) {
    final normalized = KnowledgeTag.normalizeName(tag.name);
    return _dao.upsertTag(
      TagsCompanion(
        id: Value(tag.id),
        name: Value(normalized.isEmpty ? tag.name : normalized),
        parentId: Value(tag.parentId),
        colorToken: Value(tag.colorToken.storageKey),
        createdAt: Value(tag.createdAt.toUtc()),
      ),
    );
  }

  @override
  Future<void> deleteTag(String tagId) async {
    await _dao.deleteTagById(tagId);
  }

  @override
  Future<List<KnowledgeTag>> getTagsForDocument(String documentId) async {
    final rows = await _dao.getTagsForDocument(documentId);
    return [for (final r in rows) _mapTag(r, 0)];
  }

  @override
  Stream<List<KnowledgeTag>> watchTagsForDocument(String documentId) {
    return _dao.watchTagsForDocument(documentId).map((rows) => [for (final r in rows) _mapTag(r, 0)]);
  }

  @override
  Future<void> setDocumentTags(String documentId, List<String> tagIds) => _dao.setDocumentTags(documentId, tagIds);

  @override
  Future<void> addTagToDocuments(String tagId, List<String> documentIds) => _dao.addTagToDocuments(tagId, documentIds);

  @override
  Future<void> removeTagFromDocuments(String tagId, List<String> documentIds) => _dao.removeTagFromDocuments(tagId, documentIds);

  @override
  Future<Set<String>> getDocumentIdsForTagNames(Set<String> tagNames) => _dao.getDocumentIdsForTagQueries(tagNames);

  // --- Collections ---

  @override
  Stream<List<DocumentCollection>> watchCollections() {
    return _dao.watchCollections().asyncMap((rows) async {
      final counts = await _dao.getCollectionDocumentCounts();
      return [for (final r in rows) _mapCollection(r, counts[r.id] ?? 0)];
    });
  }

  @override
  Future<List<DocumentCollection>> getCollections() async {
    final rows = await _dao.getCollections();
    final counts = await _dao.getCollectionDocumentCounts();
    return [for (final r in rows) _mapCollection(r, counts[r.id] ?? 0)];
  }

  @override
  Future<DocumentCollection?> getCollectionById(String collectionId) async {
    final row = await _dao.getCollectionById(collectionId);
    if (row == null) return null;
    final counts = await _dao.getCollectionDocumentCounts();
    return _mapCollection(row, counts[row.id] ?? 0);
  }

  @override
  Future<DocumentCollection> createCollection({required String name, String description = ''}) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Collection name cannot be empty.');
    }
    final now = DateTime.now().toUtc();
    final col = DocumentCollection(id: _uuid.v4(), name: trimmed, description: description.trim(), createdAt: now, updatedAt: now);
    await _dao.upsertCollection(
      CollectionsCompanion(
        id: Value(col.id),
        name: Value(col.name),
        description: Value(col.description),
        createdAt: Value(col.createdAt),
        updatedAt: Value(col.updatedAt),
      ),
    );
    return col;
  }

  @override
  Future<void> updateCollection(DocumentCollection collection) {
    return _dao.upsertCollection(
      CollectionsCompanion(
        id: Value(collection.id),
        name: Value(collection.name.trim()),
        description: Value(collection.description.trim()),
        createdAt: Value(collection.createdAt.toUtc()),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  @override
  Future<void> deleteCollection(String collectionId) async {
    await _dao.deleteCollectionById(collectionId);
  }

  @override
  Future<List<DocumentCollection>> getCollectionsForDocument(String documentId) async {
    final rows = await _dao.getCollectionsForDocument(documentId);
    return [for (final r in rows) _mapCollection(r, 0)];
  }

  @override
  Stream<List<DocumentCollection>> watchCollectionsForDocument(String documentId) {
    return _dao.watchCollectionsForDocument(documentId).map((rows) => [for (final r in rows) _mapCollection(r, 0)]);
  }

  @override
  Future<List<String>> getDocumentIdsInCollection(String collectionId) => _dao.getDocumentIdsInCollection(collectionId);

  @override
  Future<void> addDocumentsToCollection(String collectionId, List<String> documentIds) =>
      _dao.addDocumentsToCollection(collectionId, documentIds);

  @override
  Future<void> removeDocumentsFromCollection(String collectionId, List<String> documentIds) =>
      _dao.removeDocumentsFromCollection(collectionId, documentIds);

  @override
  Future<Set<String>> getDocumentIdsForCollectionNamesOrIds(Set<String> namesOrIds) => _dao.getDocumentIdsForCollectionQueries(namesOrIds);

  // --- Bookmarks ---

  @override
  Stream<List<DocumentBookmark>> watchBookmarksForDocument(String documentId) {
    return _dao.watchBookmarksForDocument(documentId).map((rows) => [for (final r in rows) _mapBookmark(r)]);
  }

  @override
  Future<List<DocumentBookmark>> getBookmarksForDocument(String documentId) async {
    final rows = await _dao.getBookmarksForDocument(documentId);
    return [for (final r in rows) _mapBookmark(r)];
  }

  @override
  Future<DocumentBookmark> createBookmark({required String documentId, required String label, required AnnotationAnchor anchor}) async {
    final now = DateTime.now().toUtc();
    final effectiveLabel = label.trim().isEmpty ? anchor.displayLabel : label.trim();
    final bookmark = DocumentBookmark(id: _uuid.v4(), documentId: documentId, label: effectiveLabel, anchor: anchor, createdAt: now);
    await _dao.upsertBookmark(
      DocumentBookmarksCompanion(
        id: Value(bookmark.id),
        documentId: Value(bookmark.documentId),
        label: Value(bookmark.label),
        anchorJson: Value(bookmark.anchor.toJsonString()),
        createdAt: Value(bookmark.createdAt),
      ),
    );
    return bookmark;
  }

  @override
  Future<void> upsertBookmark(DocumentBookmark bookmark) {
    final effectiveLabel = bookmark.label.trim().isEmpty ? bookmark.anchor.displayLabel : bookmark.label.trim();
    return _dao.upsertBookmark(
      DocumentBookmarksCompanion(
        id: Value(bookmark.id),
        documentId: Value(bookmark.documentId),
        label: Value(effectiveLabel),
        anchorJson: Value(bookmark.anchor.toJsonString()),
        createdAt: Value(bookmark.createdAt.toUtc()),
      ),
    );
  }

  @override
  Future<void> deleteBookmark(String bookmarkId) async {
    await _dao.deleteBookmarkById(bookmarkId);
  }

  // --- Annotations ---

  @override
  Stream<List<DocumentAnnotation>> watchAnnotationsForDocument(String documentId) {
    return _dao.watchAnnotationsForDocument(documentId).map((rows) => [for (final r in rows) _mapAnnotation(r)]);
  }

  @override
  Future<List<DocumentAnnotation>> getAnnotationsForDocument(String documentId) async {
    final rows = await _dao.getAnnotationsForDocument(documentId);
    return [for (final r in rows) _mapAnnotation(r)];
  }

  @override
  Future<List<DocumentAnnotation>> getAllAnnotations({int limit = 200}) async {
    final rows = await _dao.getAllAnnotations(limit: limit);
    return [for (final r in rows) _mapAnnotation(r)];
  }

  @override
  Future<DocumentAnnotation> createAnnotation({
    required String documentId,
    String? chunkId,
    AnnotationKind kind = AnnotationKind.highlight,
    String quoteText = '',
    String noteMarkdown = '',
    TagColorToken colorToken = TagColorToken.amber,
    AnnotationAnchor anchor = const AnnotationAnchor(),
  }) async {
    final now = DateTime.now().toUtc();
    final annotation = DocumentAnnotation(
      id: _uuid.v4(),
      documentId: documentId,
      chunkId: chunkId,
      kind: kind,
      quoteText: quoteText.trim(),
      noteMarkdown: noteMarkdown.trim(),
      colorToken: colorToken,
      anchor: anchor,
      createdAt: now,
      updatedAt: now,
    );
    await _dao.upsertAnnotation(
      DocumentAnnotationsCompanion(
        id: Value(annotation.id),
        documentId: Value(annotation.documentId),
        chunkId: Value(annotation.chunkId),
        kind: Value(annotation.kind.storageKey),
        quoteText: Value(annotation.quoteText),
        noteMarkdown: Value(annotation.noteMarkdown),
        colorToken: Value(annotation.colorToken.storageKey),
        anchorJson: Value(annotation.anchor.toJsonString()),
        createdAt: Value(annotation.createdAt),
        updatedAt: Value(annotation.updatedAt),
      ),
    );
    return annotation;
  }

  @override
  Future<void> updateAnnotation(DocumentAnnotation annotation) {
    return _dao.upsertAnnotation(
      DocumentAnnotationsCompanion(
        id: Value(annotation.id),
        documentId: Value(annotation.documentId),
        chunkId: Value(annotation.chunkId),
        kind: Value(annotation.kind.storageKey),
        quoteText: Value(annotation.quoteText.trim()),
        noteMarkdown: Value(annotation.noteMarkdown.trim()),
        colorToken: Value(annotation.colorToken.storageKey),
        anchorJson: Value(annotation.anchor.toJsonString()),
        createdAt: Value(annotation.createdAt.toUtc()),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  @override
  Future<void> deleteAnnotation(String annotationId) async {
    await _dao.deleteAnnotationById(annotationId);
  }

  @override
  Future<List<AnnotationSearchHit>> searchAnnotations(String query, {String? documentId, int limit = 40}) async {
    final parsed = _ftsBuilder.parse(query);
    if (parsed.ftsMatchExpression == null || parsed.ftsMatchExpression!.isEmpty) {
      return const [];
    }
    final rows = await _dao.searchAnnotationsFts(parsed.ftsMatchExpression!, documentId: documentId, limit: limit);
    return [
      for (final r in rows)
        AnnotationSearchHit(
          annotation: DocumentAnnotation(
            id: r.id,
            documentId: r.documentId,
            chunkId: r.chunkId,
            kind: AnnotationKind.fromStorageKey(r.kind),
            quoteText: r.quoteText,
            noteMarkdown: r.noteMarkdown,
            colorToken: TagColorToken.fromStorageKey(r.colorToken),
            anchor: AnnotationAnchor.fromJsonString(r.anchorJson),
            createdAt: r.createdAt,
            updatedAt: r.updatedAt,
          ),
          documentFileName: r.fileName,
          folderName: r.folderName,
          rank: -r.rank,
        ),
    ];
  }

  KnowledgeTag _mapTag(TagRow row, int docCount) => KnowledgeTag(
    id: row.id,
    name: row.name,
    parentId: row.parentId,
    colorToken: TagColorToken.fromStorageKey(row.colorToken),
    documentCount: docCount,
    createdAt: row.createdAt,
  );

  DocumentCollection _mapCollection(CollectionRow row, int docCount) => DocumentCollection(
    id: row.id,
    name: row.name,
    description: row.description,
    documentCount: docCount,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  );

  DocumentBookmark _mapBookmark(DocumentBookmarkRow row) => DocumentBookmark(
    id: row.id,
    documentId: row.documentId,
    label: row.label,
    anchor: AnnotationAnchor.fromJsonString(row.anchorJson),
    createdAt: row.createdAt,
  );

  DocumentAnnotation _mapAnnotation(DocumentAnnotationRow row) => DocumentAnnotation(
    id: row.id,
    documentId: row.documentId,
    chunkId: row.chunkId,
    kind: AnnotationKind.fromStorageKey(row.kind),
    quoteText: row.quoteText,
    noteMarkdown: row.noteMarkdown,
    colorToken: TagColorToken.fromStorageKey(row.colorToken),
    anchor: AnnotationAnchor.fromJsonString(row.anchorJson),
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  );
}
