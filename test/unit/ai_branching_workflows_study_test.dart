import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_embedding_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_workflows_study_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/ai/agent/tools/controlled_tool_executor.dart';
import 'package:folio_agent/services/ai/orchestration/conversation_branch_helper.dart';
import 'package:folio_agent/services/ai/orchestration/ephemeral_attachment_store.dart';
import 'package:folio_agent/services/ai/orchestration/flashcard_generator_service.dart';
import 'package:folio_agent/services/indexing/document_extraction_worker.dart';
import 'package:folio_agent/services/parsers/document_parser_registry.dart';
import 'package:folio_agent/services/search/keyword/fts_keyword_search_engine.dart';
import 'package:folio_agent/services/search/hybrid_search_engine.dart';
import 'package:folio_agent/services/search/vector/in_memory_vector_index.dart';

void main() {
  group('Quick Ask, Branching, Custom Workflows, Structured Export & SM-2 Flashcards', () {
    test('EphemeralAttachmentStore attaches unindexed files, builds context, and promotes to Inbox', () async {
      final db = FolioDatabase.inMemory();
      final scratchRoot = await Directory.systemTemp.createTemp('folio_ephemeral_');
      final inboxDir = await Directory.systemTemp.createTemp('folio_inbox_');
      addTearDown(() async {
        await db.close();
        if (await scratchRoot.exists()) await scratchRoot.delete(recursive: true);
        if (await inboxDir.exists()) await inboxDir.delete(recursive: true);
      });

      final conv = await db.conversationsDao.upsertConversation(
        AgentConversationsCompanion.insert(id: 'c1', title: 'Quick Ask', createdAt: DateTime.utc(2026), updatedAt: DateTime.utc(2026)),
      );
      conv;

      final repo = DriftEphemeralAttachmentRepository(db);
      final store = EphemeralAttachmentStore(
        repository: repo,
        extractionWorker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
        scratchRootProvider: () async => scratchRoot,
      );

      final result = await store.attachBytes(
        conversationId: 'c1',
        fileName: 'draft_notes.md',
        mimeType: 'text/markdown',
        bytes: Uint8List.fromList(utf8.encode('# Quick Notes\nEphemeral secret benchmark 42ms.')),
      );
      expect(result.attachment.chunkCount, greaterThan(0));
      final prompt = EphemeralAttachmentStore.buildContextPrompt(result.chunks);
      expect(prompt, contains('draft_notes.md'));
      expect(prompt, contains('42ms'));

      final promoted = await store.promoteToLibraryInbox(attachment: result.attachment, inboxDirectory: inboxDir);
      expect(await promoted.exists(), isTrue);
      expect(await promoted.readAsString(), contains('42ms'));
    });

    test('ConversationBranchHelper resolves sibling forks (< 1 / 2 >) and exports cited Markdown', () {
      final now = DateTime.utc(2026);
      final conv = AgentConversation(id: 'c1', title: 'Research Thread', isPinned: true, createdAt: now, updatedAt: now);
      final msgs = [
        AgentMessage(id: 'u1', conversationId: 'c1', role: ChatMessageRole.user, content: 'Explain RAG', createdAt: now, sequenceNumber: 1),
        AgentMessage(
          id: 'a1',
          conversationId: 'c1',
          role: ChatMessageRole.assistant,
          content: 'First draft [1].',
          parentMessageId: 'u1',
          createdAt: now,
          sequenceNumber: 2,
          citations: const [
            AgentCitation(id: 'cit1', messageId: 'a1', documentId: 'doc1', chunkId: 'ch1', citationOrder: 1, fileName: 'paper.pdf'),
          ],
        ),
        AgentMessage(
          id: 'a2',
          conversationId: 'c1',
          role: ChatMessageRole.assistant,
          content: 'Regenerated answer [1].',
          parentMessageId: 'u1',
          branchLabel: 'Regenerated',
          createdAt: now,
          sequenceNumber: 3,
          citations: const [
            AgentCitation(id: 'cit2', messageId: 'a2', documentId: 'doc1', chunkId: 'ch1', citationOrder: 1, fileName: 'paper.pdf'),
          ],
        ),
      ];

      final defaultBranch = ConversationBranchHelper.resolveActiveBranch(msgs);
      expect(defaultBranch.activeMessages.map((m) => m.id), ['u1', 'a2']);
      expect(defaultBranch.branchInfoByMessageId['a2']?.compactLabel, '2 / 2');

      final firstBranch = ConversationBranchHelper.resolveActiveBranch(msgs, selectedChildByParent: {'u1': 'a1'});
      expect(firstBranch.activeMessages.map((m) => m.id), ['u1', 'a1']);
      expect(firstBranch.branchInfoByMessageId['a1']?.compactLabel, '1 / 2');

      final md = ConversationBranchHelper.exportBranchToMarkdown(conversation: conv, messages: defaultBranch.activeMessages);
      expect(md, contains('# Research Thread'));
      expect(md, contains('Regenerated answer [1].'));
      expect(md, contains('## Source Bibliography'));
      expect(md, contains('paper.pdf'));
    });

    test('CustomAgentWorkflow renders placeholders and export_structured_data enforces schema & path safety', () async {
      final now = DateTime.utc(2026);
      final wf = CustomAgentWorkflow(
        id: 'wf1',
        title: 'Risk CSV',
        promptTemplate: 'Extract risks from {{file}} on {{topic}}',
        outputFormat: WorkflowOutputFormat.csv,
        createdAt: now,
        updatedAt: now,
      );
      expect(wf.placeholders, ['file', 'topic']);
      final rendered = wf.renderPrompt(file: 'contract.pdf', topic: 'SLA');
      expect(rendered, contains('Extract risks from contract.pdf on SLA'));
      expect(rendered, contains('RFC-4180 CSV'));
      final roundTrip = CustomAgentWorkflow.fromJson(wf.toJson());
      expect(roundTrip?.title, 'Risk CSV');
      expect(roundTrip?.outputFormat, WorkflowOutputFormat.csv);

      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      String? savedName;
      String? savedBody;
      final executor = ControlledToolExecutor(
        hybridSearchEngine: HybridSearchEngine(
          keywordEngine: FtsKeywordSearchEngine(chunksDao: db.chunksDao),
          chunksDao: db.chunksDao,
          vectorIndex: InMemoryVectorIndex(embeddingRepository: DriftEmbeddingRepository(db)),
          embeddingProviderResolver: () => null,
        ),
        documentRepository: DriftDocumentRepository(db),
        folderRepository: DriftFolderRepository(db),
        onExportMarkdown: ({required suggestedName, required content}) async {
          savedName = suggestedName;
          savedBody = content;
          return '/exports/$suggestedName';
        },
      );

      // Path traversal rejected BEFORE approval
      await expectLater(
        executor.execute(
          const AgentToolInvocation(
            callId: 'e1',
            toolName: 'export_structured_data',
            arguments: {'format': 'json', 'content': '{"ok":true}', 'suggested_filename': '../escape.json'},
          ),
          onApprovalRequired: (_, _) async => true,
        ),
        throwsA(isA<ToolPermissionDeniedException>()),
      );

      // Invalid JSON rejected
      await expectLater(
        executor.execute(
          const AgentToolInvocation(
            callId: 'e2',
            toolName: 'export_structured_data',
            arguments: {'format': 'json', 'content': '{broken json', 'suggested_filename': 'out.json'},
          ),
          onApprovalRequired: (_, _) async => true,
        ),
        throwsA(isA<ToolPermissionDeniedException>()),
      );

      // Valid CSV with approval succeeds
      final csvRes = await executor.execute(
        const AgentToolInvocation(
          callId: 'e3',
          toolName: 'export_structured_data',
          arguments: {'format': 'csv', 'content': 'Risk,Severity\nLatency,High', 'suggested_filename': 'risks.csv'},
        ),
        onApprovalRequired: (_, _) async => true,
      );
      expect(csvRes.succeeded, isTrue);
      expect(savedName, 'risks.csv');
      expect(savedBody, contains('Risk,Severity'));
    });

    test('FlashcardGeneratorService & Sm2Scheduler schedule reviews and export Anki TSV/CSV/Markdown', () {
      final now = DateTime.utc(2026, 12, 30);
      final doc = IndexedDocument(
        id: 'd1',
        folderId: 'f1',
        locator: DocumentLocator.nativePath('/tmp/notes.md'),
        relativePath: 'notes.md',
        fileName: 'notes.md',
        mimeType: 'text/markdown',
        fileSize: 200,
        lastModified: now,
      );
      final chunks = [
        const DocumentChunk(
          id: 'ch1',
          documentId: 'd1',
          chunkIndex: 0,
          extractedText: 'Reciprocal Rank Fusion blends BM25 and vector ranks without score calibration.',
          heading: 'Hybrid Ranking',
        ),
      ];

      final cards = FlashcardGeneratorService.generateOfflineFromChunks(document: doc, chunks: chunks, now: now);
      expect(cards, hasLength(1));
      expect(cards.single.chunkId, 'ch1');

      final review1 = Sm2Scheduler.review(cards.single, StudyRating.good, now: now);
      expect(review1.repetitions, 1);
      expect(review1.intervalDays, 1);

      final review2 = Sm2Scheduler.review(review1, StudyRating.good, now: now.add(const Duration(days: 1)));
      expect(review2.repetitions, 2);
      expect(review2.intervalDays, 6);

      final lapsed = Sm2Scheduler.review(review2, StudyRating.again, now: now.add(const Duration(days: 7)));
      expect(lapsed.repetitions, 0);
      expect(lapsed.intervalDays, 1);

      final tsv = Sm2Scheduler.exportToAnkiTsv([review2]);
      expect(tsv, contains('\t'));
      expect(tsv, contains('folioagent'));
      final csv = Sm2Scheduler.exportToAnkiCsv([review2]);
      expect(csv, contains('Front,Back,Hint,Source,DocumentId,ChunkId'));
      expect(csv, contains('ch1'));
      final md = Sm2Scheduler.exportToMarkdown([review2]);
      expect(md, contains('folio://viewer/d1'));
    });
  });
}
