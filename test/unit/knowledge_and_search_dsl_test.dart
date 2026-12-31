import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/data/repositories/drift_knowledge_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/ai/agent/tools/controlled_tool_executor.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/document_extraction_worker.dart';
import 'package:folio_agent/services/indexing/indexing_pipeline.dart';
import 'package:folio_agent/services/knowledge/markdown_sidecar_service.dart';
import 'package:folio_agent/services/parsers/document_parser_registry.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/search/keyword/fts_keyword_search_engine.dart';
import 'package:folio_agent/services/search/hybrid_search_engine.dart';
import 'package:folio_agent/services/search/vector/in_memory_vector_index.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Active Reading, Search DSL Filters, Sidecar & AI Tools', () {
    test('Hierarchical tags, collections, bookmarks, annotations_fts, DSL search, sidecar export & AI tools', () async {
      final db = FolioDatabase.inMemory();
      final tempDir = await Directory.systemTemp.createTemp('folio_p3_p1_');
      final notesDir = await Directory.systemTemp.createTemp('folio_p3_notes_');
      addTearDown(() async {
        await db.close();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
        if (await notesDir.exists()) await notesDir.delete(recursive: true);
      });

      final docFile = File(p.join(tempDir.path, 'rag_paper.md'));
      await docFile.writeAsString('# Retrieval Augmented Generation\nHybrid search combines BM25 with dense embeddings.');
      final otherFile = File(p.join(tempDir.path, 'budget.md'));
      await otherFile.writeAsString('# Budget 2026\nQuarterly operational costs.');

      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final jobRepo = DriftIndexingJobRepository(db);
      final knowledgeRepo = DriftKnowledgeRepository(db);
      final embRepo = DriftEmbeddingRepository(db);
      const fs = DesktopFileSystemAdapter();

      final folder = await folderRepo.addFolder(displayName: 'Research', locator: DocumentLocator.nativePath(tempDir.path));
      final pipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: docRepo,
        jobRepository: jobRepo,
        fileSystem: fs,
        discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fs),
        worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
      );
      addTearDown(pipeline.dispose);
      await pipeline.indexFolder(folder.id);

      final docs = await docRepo.getAllDocuments();
      final ragDoc = docs.firstWhere((d) => d.fileName == 'rag_paper.md');
      final budgetDoc = docs.firstWhere((d) => d.fileName == 'budget.md');

      // 1. Hierarchical tags auto-create parent path (`research` -> `research/llm` -> `research/llm/rag`)
      final leafTag = await knowledgeRepo.createOrGetTag(name: 'research/llm/rag', colorToken: TagColorToken.cobalt);
      expect(leafTag.parentId, isNotNull);
      await knowledgeRepo.addTagToDocuments(leafTag.id, [ragDoc.id]);

      // 2. Cross-folder virtual collection
      final col = await knowledgeRepo.createCollection(name: 'Thesis Sources', description: 'Primary papers');
      await knowledgeRepo.addDocumentsToCollection(col.id, [ragDoc.id]);

      // 3. Bookmarks & Annotations (`annotations_fts`)
      await knowledgeRepo.createBookmark(
        documentId: ragDoc.id,
        label: 'Key architecture',
        anchor: const AnnotationAnchor(pageNumber: 2, lineNumber: 12),
      );
      final ann = await knowledgeRepo.createAnnotation(
        documentId: ragDoc.id,
        kind: AnnotationKind.highlight,
        quoteText: 'Hybrid search combines BM25 with dense embeddings.',
        noteMarkdown: 'Crucial insight for low-latency offline retrieval.',
        colorToken: TagColorToken.amber,
        anchor: const AnnotationAnchor(pageNumber: 2, startOffset: 30, endOffset: 78),
      );

      final annHits = await knowledgeRepo.searchAnnotations('low-latency');
      expect(annHits, hasLength(1));
      expect(annHits.single.annotation.id, ann.id);
      expect(annHits.single.documentFileName, 'rag_paper.md');

      // 4. DSL Search: hierarchical `tag:research` matches `research/llm/rag`, `collection:`, `has:notes/highlights/bookmarks`
      final fts = FtsKeywordSearchEngine(chunksDao: db.chunksDao);

      final byParentTag = await fts.search(const SearchQuery(rawText: 'tag:research', mode: SearchMode.keyword));
      expect(byParentTag.groups.map((g) => g.documentId), [ragDoc.id]);

      final byCollection = await fts.search(const SearchQuery(rawText: 'collection:"Thesis Sources"', mode: SearchMode.keyword));
      expect(byCollection.groups.map((g) => g.documentId), [ragDoc.id]);

      final byHasNotes = await fts.search(const SearchQuery(rawText: 'has:notes', mode: SearchMode.keyword));
      expect(byHasNotes.groups.map((g) => g.documentId), [ragDoc.id]);
      expect(byHasNotes.groups.map((g) => g.documentId), isNot(contains(budgetDoc.id)));

      final byHasBookmarks = await fts.search(const SearchQuery(rawText: 'has:bookmarks', mode: SearchMode.keyword));
      expect(byHasBookmarks.groups.map((g) => g.documentId), [ragDoc.id]);

      // 5. Obsidian Markdown sidecar export & round-trip parse (original file untouched)
      final sidecarSvc = MarkdownSidecarService();
      addTearDown(sidecarSvc.dispose);
      final sidecarFile = await sidecarSvc.writeSidecarNow(
        notesDirectoryPath: notesDir.path,
        document: ragDoc,
        tags: await knowledgeRepo.getTagsForDocument(ragDoc.id),
        collections: await knowledgeRepo.getCollectionsForDocument(ragDoc.id),
        bookmarks: await knowledgeRepo.getBookmarksForDocument(ragDoc.id),
        annotations: await knowledgeRepo.getAnnotationsForDocument(ragDoc.id),
      );
      final sidecarContent = await sidecarFile.readAsString();
      expect(sidecarContent, contains('document_id: "${ragDoc.id}"'));
      expect(sidecarContent, contains('folio://viewer/'));
      expect(sidecarContent, contains('> Hybrid search combines BM25'));
      final parsedBack = MarkdownSidecarService.parseSidecarAnnotations(sidecarContent);
      expect(parsedBack, hasLength(1));
      expect(parsedBack.single.annotationId, ann.id);
      expect(await docFile.readAsString(), contains('Hybrid search combines BM25')); // Original untouched

      // 6. AI tools: search_annotations, list_collections, and approval-gated create_note
      final hybrid = HybridSearchEngine(
        keywordEngine: fts,
        chunksDao: db.chunksDao,
        vectorIndex: InMemoryVectorIndex(embeddingRepository: embRepo),
        embeddingProviderResolver: () => null,
      );
      final executor = ControlledToolExecutor(
        hybridSearchEngine: hybrid,
        documentRepository: docRepo,
        folderRepository: folderRepo,
        knowledgeRepository: knowledgeRepo,
      );

      final searchAnnRes = await executor.execute(
        const AgentToolInvocation(callId: 'c1', toolName: 'search_annotations', arguments: {'query': 'offline'}),
      );
      expect(searchAnnRes.succeeded, isTrue);
      expect(searchAnnRes.payload['count'], 1);

      final listColRes = await executor.execute(const AgentToolInvocation(callId: 'c2', toolName: 'list_collections', arguments: {}));
      expect(listColRes.succeeded, isTrue);
      expect((listColRes.payload['collections'] as List), hasLength(1));

      // `create_note` MUST reject without explicit user approval
      await expectLater(
        executor.execute(
          AgentToolInvocation(callId: 'c3', toolName: 'create_note', arguments: {'document_id': ragDoc.id, 'note_markdown': 'Agent note'}),
        ),
        throwsA(isA<ToolPermissionDeniedException>()),
      );

      // With approval, saves strictly to SQLite annotations
      final noteRes = await executor.execute(
        AgentToolInvocation(callId: 'c4', toolName: 'create_note', arguments: {'document_id': ragDoc.id, 'note_markdown': 'Approved note'}),
        onApprovalRequired: (_, _) async => true,
      );
      expect(noteRes.succeeded, isTrue);
      expect((await knowledgeRepo.getAnnotationsForDocument(ragDoc.id)).length, 2);
    });
  });
}
