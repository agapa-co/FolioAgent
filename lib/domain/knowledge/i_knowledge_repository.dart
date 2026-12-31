import 'package:folio_agent/domain/knowledge/knowledge_models.dart';

/// Pure-Dart repository port for Active Reading & Knowledge Organization
/// (hierarchical tags, virtual collections, bookmarks, highlights, notes, and `annotations_fts`).
abstract interface class IKnowledgeRepository {
  // --- Tags ---
  Stream<List<KnowledgeTag>> watchTags();
  Future<List<KnowledgeTag>> getTags();
  Future<KnowledgeTag> createOrGetTag({required String name, TagColorToken colorToken = TagColorToken.neutral});
  Future<void> updateTag(KnowledgeTag tag);
  Future<void> deleteTag(String tagId);
  Future<List<KnowledgeTag>> getTagsForDocument(String documentId);
  Stream<List<KnowledgeTag>> watchTagsForDocument(String documentId);
  Future<void> setDocumentTags(String documentId, List<String> tagIds);
  Future<void> addTagToDocuments(String tagId, List<String> documentIds);
  Future<void> removeTagFromDocuments(String tagId, List<String> documentIds);
  Future<Set<String>> getDocumentIdsForTagNames(Set<String> tagNames);

  // --- Collections ---
  Stream<List<DocumentCollection>> watchCollections();
  Future<List<DocumentCollection>> getCollections();
  Future<DocumentCollection?> getCollectionById(String collectionId);
  Future<DocumentCollection> createCollection({required String name, String description = ''});
  Future<void> updateCollection(DocumentCollection collection);
  Future<void> deleteCollection(String collectionId);
  Future<List<DocumentCollection>> getCollectionsForDocument(String documentId);
  Stream<List<DocumentCollection>> watchCollectionsForDocument(String documentId);
  Future<List<String>> getDocumentIdsInCollection(String collectionId);
  Future<void> addDocumentsToCollection(String collectionId, List<String> documentIds);
  Future<void> removeDocumentsFromCollection(String collectionId, List<String> documentIds);
  Future<Set<String>> getDocumentIdsForCollectionNamesOrIds(Set<String> namesOrIds);

  // --- Bookmarks ---
  Stream<List<DocumentBookmark>> watchBookmarksForDocument(String documentId);
  Future<List<DocumentBookmark>> getBookmarksForDocument(String documentId);
  Future<DocumentBookmark> createBookmark({required String documentId, required String label, required AnnotationAnchor anchor});
  Future<void> upsertBookmark(DocumentBookmark bookmark);
  Future<void> deleteBookmark(String bookmarkId);

  // --- Annotations (Highlights & Notes) ---
  Stream<List<DocumentAnnotation>> watchAnnotationsForDocument(String documentId);
  Future<List<DocumentAnnotation>> getAnnotationsForDocument(String documentId);
  Future<List<DocumentAnnotation>> getAllAnnotations({int limit = 200});
  Future<DocumentAnnotation> createAnnotation({
    required String documentId,
    String? chunkId,
    AnnotationKind kind = AnnotationKind.highlight,
    String quoteText = '',
    String noteMarkdown = '',
    TagColorToken colorToken = TagColorToken.amber,
    AnnotationAnchor anchor = const AnnotationAnchor(),
  });
  Future<void> updateAnnotation(DocumentAnnotation annotation);
  Future<void> deleteAnnotation(String annotationId);

  /// Queries the external-content `annotations_fts` FTS5 table.
  Future<List<AnnotationSearchHit>> searchAnnotations(String query, {String? documentId, int limit = 40});
}
