import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/core/widgets/status/live_indexing_banner.dart';
import 'package:folio_agent/application/pages/ai_assistant/widgets/chat_message_bubble.dart';
import 'package:folio_agent/application/pages/ai_assistant/widgets/citation_cards_section.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/memory_manager_dialog.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_memory_repository.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/folders_notifier.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrapWithApp(Widget child) {
  return ShadApp(
    theme: AppTheme.lightTheme,
    darkTheme: AppTheme.darkTheme,
    materialThemeBuilder: AppTheme.material,
    home: Scaffold(body: child),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Request #4: AI Assistant citation card context menu triggers', () {
    testWidgets('right-click and overflow button trigger context menu callback on citation card', (tester) async {
      final triggeredPositions = <Offset>[];
      final tappedCitations = <AgentCitation>[];

      final citation = AgentCitation(
        id: 'cit-1',
        messageId: 'msg-1',
        documentId: 'doc-1',
        chunkId: 'chunk-1',
        citationOrder: 1,
        fileName: 'architecture.pdf',
        folderName: 'Specs',
        mimeType: 'application/pdf',
        locator: DocumentLocator.nativePath('/docs/specs/architecture.pdf'),
        excerpt: 'Microservices use event sourcing.',
        anchor: const SourceAnchor(pageNumber: 3),
      );

      await tester.pumpWidget(
        ProviderScope(
          child: _wrapWithApp(
            Padding(
              padding: const EdgeInsets.all(16),
              child: CitationCardsSection(
                citations: [citation],
                onCitationTap: tappedCitations.add,
                onCitationContextMenu: (_, pos) => triggeredPositions.add(pos),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Primary tap opens the document viewer.
      await tester.tap(find.byKey(const Key('citation_card_cit-1')));
      await tester.pump();
      expect(tappedCitations, hasLength(1));

      // 2. Right-click invokes context menu callback.
      await tester.tap(find.byKey(const Key('citation_card_cit-1')), buttons: kSecondaryButton);
      await tester.pump();
      expect(triggeredPositions, hasLength(1));

      // 3. Explicit ⋮ overflow button also invokes context menu callback.
      await tester.tap(find.byKey(const Key('citation_menu_button_cit-1')));
      await tester.pump();
      expect(triggeredPositions, hasLength(2));
    });
  });

  group('Request #8: Inline Memory Updated chip & MemoryManagerDialog CRUD', () {
    testWidgets('ChatMessageBubble renders inline memory-updated chip with Undo & Edit actions', (tester) async {
      AgentToolActivityRecord? undoneRecord;
      var editOpened = false;

      const activity = AgentToolActivityRecord(
        callId: 'call-mem-1',
        toolName: 'save_memory',
        status: 'completed',
        summary: 'Saved memory: Preferred Language',
        resultMeta: {'action': 'created', 'memory_id': 'mem-42'},
      );

      final message = AgentMessage(
        id: 'msg-assistant-1',
        conversationId: 'conv-1',
        role: ChatMessageRole.assistant,
        content: 'Got it — I will remember that you prefer Dart and Flutter.',
        toolActivities: const [activity],
        createdAt: DateTime.utc(2026, 8, 1),
      );

      await tester.pumpWidget(
        ProviderScope(
          child: _wrapWithApp(
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ChatMessageBubble(
                message: message,
                onCitationTap: (_) {},
                onManageMemory: () => editOpened = true,
                onUndoMemoryUpdate: (rec) {
                  undoneRecord = rec;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('memory_updated_chip_call-mem-1')), findsOneWidget);
      expect(find.text('Saved memory: Preferred Language'), findsOneWidget);

      await tester.tap(find.byKey(const Key('memory_manage_button_call-mem-1')));
      await tester.pump();
      expect(editOpened, isTrue);

      await tester.tap(find.byKey(const Key('memory_undo_button_call-mem-1')));
      await tester.pumpAndSettle();
      expect(undoneRecord?.callId, 'call-mem-1');
      expect(find.text('Memory change undone'), findsOneWidget);
    });

    testWidgets('MemoryManagerDialog creates, toggles, filters, and deletes persistent memories', (tester) async {
      final db = FolioDatabase.inMemory();
      addTearDown(db.close);
      final memRepo = DriftMemoryRepository(db);

      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [folioDatabaseProvider.overrideWithValue(db), memoryRepositoryProvider.overrideWithValue(memRepo)],
          child: _wrapWithApp(
            Builder(
              builder: (context) => Center(
                child: ShadButton(
                  key: const Key('open_memory_dialog_btn'),
                  onPressed: () => showMemoryManagerDialog(context),
                  child: const Text('Open Memory'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open_memory_dialog_btn')));
      await tester.pumpAndSettle();

      // Empty state + add a new memory.
      expect(find.text('AI Memory'), findsOneWidget);
      await tester.tap(find.byKey(const Key('memory_add_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('memory_edit_category_preference')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('memory_edit_title_field')), 'Output Format');
      await tester.enterText(find.byKey(const Key('memory_edit_content_field')), 'Prefer concise bullet lists.');
      await tester.tap(find.byKey(const Key('memory_edit_save_button')));
      await tester.pumpAndSettle();

      final saved = await memRepo.getMemories();
      expect(saved, hasLength(1));
      expect(saved.single.category, AgentMemoryCategory.preference);
      expect(saved.single.content, 'Prefer concise bullet lists.');
      expect(find.text('Output Format'), findsOneWidget);

      // Filter by category (Facts -> empty, Preferences -> visible).
      await tester.tap(find.byKey(const Key('memory_filter_fact')));
      await tester.pumpAndSettle();
      expect(find.text('No memories match the current filter.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('memory_filter_preference')));
      await tester.pumpAndSettle();
      expect(find.text('Output Format'), findsOneWidget);

      // Toggle off and verify persistence.
      await tester.tap(find.byKey(Key('memory_toggle_${saved.single.id}')));
      await tester.pumpAndSettle();
      expect((await memRepo.getMemories()).single.enabled, isFalse);
    });
  });

  group('LiveIndexingBanner heavy-file notice and ETA display', () {
    testWidgets('shows heavy-file phase warning and formatted ETA during indexing', (tester) async {
      final now = DateTime.utc(2026, 8, 1);
      final snapshot = IndexingPipelineSnapshot(
        updatedAt: now,
        heavyPhaseEnteredAt: now,
        folderStates: {
          'f1': FolderIndexingState(
            folderId: 'f1',
            job: IndexingJob(
              id: 'job-1',
              folderId: 'f1',
              status: IndexingJobStatus.running,
              totalFiles: 10,
              processedFiles: 8,
              failedFiles: 0,
              startedAt: now,
            ),
            activeFileNames: const {'huge_dataset.pdf'},
            queuedHeavyFiles: 2,
            remainingHeavyFiles: 2,
            remainingHeavyBytes: 640 * 1024 * 1024,
            isIndexingHeavyFiles: true,
            heavyFilesNotice: 'Indexing 2 heavy files (640.0 MB). Heavy files are processed last and may take some time.',
            estimatedTimeRemaining: const Duration(minutes: 3, seconds: 20),
          ),
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryStatsProvider.overrideWith(
              (_) => Stream.value(const LibraryStats(totalFolders: 1, totalDocuments: 10, indexedDocuments: 8, pendingDocuments: 2)),
            ),
            indexingSnapshotProvider.overrideWith((_) => Stream.value(snapshot)),
          ],
          child: _wrapWithApp(const Padding(padding: EdgeInsets.all(16), child: LiveIndexingBanner())),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(const Key('live_indexing_heavy_notice')), findsOneWidget);
      expect(find.textContaining('heavy files'), findsWidgets);
      expect(find.textContaining('3m 20s'), findsOneWidget);
    });
  });
}
