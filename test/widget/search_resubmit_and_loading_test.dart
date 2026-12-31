import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/pages/search/search_screen.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/domain/ai/contracts/i_embedding_provider.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/services/search/onnx/onnx_embedding_provider.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ControlledSearchCall {
  final SearchQuery query;
  final EmbeddingCancellationToken? cancelToken;
  final Completer<SearchResultSet> completer = Completer<SearchResultSet>();

  _ControlledSearchCall({required this.query, this.cancelToken});
}

class _ControlledHybridSearchEngine implements IHybridSearchEngine {
  final List<_ControlledSearchCall> calls = [];

  @override
  Future<SearchResultSet> search(SearchQuery query, {SearchRankingConfig? rankingConfig, EmbeddingCancellationToken? cancelToken}) async {
    final call = _ControlledSearchCall(query: query, cancelToken: cancelToken);
    calls.add(call);
    final result = await call.completer.future;
    if (cancelToken?.isCancelled ?? false) {
      throw const EmbeddingCancelledException();
    }
    return result;
  }

  SearchResultSet makeResult(SearchQuery query, String fileName, String excerpt) {
    final hit = SearchHit(
      chunkId: 'ch-${query.trimmed}',
      documentId: 'doc-${query.trimmed}',
      folderId: 'f1',
      folderName: 'Docs',
      locator: DocumentLocator.nativePath('/docs/$fileName'),
      fileName: fileName,
      relativePath: fileName,
      mimeType: 'application/pdf',
      fileSize: 1024,
      lastModified: DateTime.utc(2026, 12, 20),
      excerpt: excerpt,
      highlightSpans: const [],
      matchedTerms: [query.trimmed],
      anchor: const SourceAnchor(pageNumber: 1),
      score: 1.0,
    );
    final groups = SearchDocumentGroup.groupHits([hit]);
    return SearchResultSet(
      query: query,
      hits: [hit],
      groups: groups,
      totalMatches: groups.length,
      elapsed: const Duration(milliseconds: 12),
      executedMode: query.mode,
    );
  }
}

void main() {
  late FolioDatabase db;
  late _ControlledHybridSearchEngine fakeEngine;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = FolioDatabase.inMemory();
    fakeEngine = _ControlledHybridSearchEngine();

    final now = DateTime.utc(2026, 12, 20);
    final folder = await DriftFolderRepository(db).addFolder(displayName: 'Docs', locator: DocumentLocator.nativePath('/docs'));
    await DriftDocumentRepository(db).upsertDocuments([
      IndexedDocument(
        id: 'doc-alpha',
        folderId: folder.id,
        locator: DocumentLocator.nativePath('/docs/alpha.pdf'),
        relativePath: 'alpha.pdf',
        fileName: 'alpha.pdf',
        mimeType: 'application/pdf',
        fileSize: 2048,
        lastModified: now,
        extractionStatus: ExtractionStatus.indexed,
        lastIndexedAt: now,
      ),
    ]);
  });

  tearDown(() async {
    await db.close();
  });

  Widget buildHarness() {
    return ProviderScope(
      overrides: [folioDatabaseProvider.overrideWithValue(db), hybridSearchEngineProvider.overrideWithValue(fakeEngine)],
      child: ShadApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        materialThemeBuilder: AppTheme.material,
        home: const SearchScreen(),
      ),
    );
  }

  testWidgets(
    'Search shows loading indicators while searching, re-searches on edit + submit without clearing, and ignores duplicate IME onChanged',
    (tester) async {
      await tester.pumpWidget(buildHarness());
      await tester.pumpAndSettle();

      final inputFinder = find.byKey(const Key('search_query_input'));
      expect(inputFinder, findsOneWidget);

      // 1. First query + submit -> loading indicators appear immediately while in-flight.
      await tester.enterText(inputFinder, 'alpha');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();

      expect(fakeEngine.calls.length, 1);
      expect(fakeEngine.calls.first.query.trimmed, 'alpha');
      expect(find.byKey(const Key('search_input_loading_indicator')), findsOneWidget);
      expect(find.byKey(const Key('search_progress_bar')), findsOneWidget);
      expect(find.byKey(const Key('search_loading_state')), findsOneWidget);

      // Complete first search -> results render, loading indicators disappear.
      fakeEngine.calls.first.completer.complete(fakeEngine.makeResult(fakeEngine.calls.first.query, 'alpha.pdf', 'Alpha matching excerpt'));
      await tester.pumpAndSettle();

      expect(find.text('alpha.pdf'), findsOneWidget);
      expect(find.byKey(const Key('search_input_loading_indicator')), findsNothing);
      expect(find.byKey(const Key('search_progress_bar')), findsNothing);

      // 2. Edit the query WITHOUT clicking Clear, then press Enter / Submit.
      await tester.enterText(inputFinder, 'beta');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();

      // Simulate duplicate IME commit onChanged('beta') right after onSubmitted('beta').
      final element = tester.element(find.byType(SearchScreen));
      final container = ProviderScope.containerOf(element);
      container.read(searchControllerProvider.notifier).onQueryChanged('beta');
      await tester.pump(const Duration(milliseconds: 200));

      // Must have triggered exactly one search for 'beta' (not cancelled by duplicate onChanged!).
      expect(fakeEngine.calls.length, 2);
      expect(fakeEngine.calls.last.query.trimmed, 'beta');
      expect(fakeEngine.calls.last.cancelToken?.isCancelled, isFalse);

      // Loading indicators are visible during re-search!
      expect(find.byKey(const Key('search_input_loading_indicator')), findsOneWidget);
      expect(find.byKey(const Key('search_progress_bar')), findsOneWidget);
      expect(find.byKey(const Key('search_loading_state')), findsOneWidget);

      // Complete second search -> new results replace old results cleanly.
      fakeEngine.calls.last.completer.complete(fakeEngine.makeResult(fakeEngine.calls.last.query, 'beta.pdf', 'Beta matching excerpt'));
      await tester.pumpAndSettle();

      expect(find.text('beta.pdf'), findsOneWidget);
      expect(find.text('alpha.pdf'), findsNothing);
      expect(find.byKey(const Key('search_input_loading_indicator')), findsNothing);
      expect(find.byKey(const Key('search_progress_bar')), findsNothing);
    },
  );

  testWidgets('Editing and submitting while a previous search is still in-flight cancels the stale search token', (tester) async {
    await tester.pumpWidget(buildHarness());
    await tester.pumpAndSettle();

    final inputFinder = find.byKey(const Key('search_query_input'));
    await tester.enterText(inputFinder, 'first');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();

    expect(fakeEngine.calls.length, 1);
    final firstCall = fakeEngine.calls.first;
    expect(firstCall.cancelToken?.isCancelled, isFalse);

    // Edit and submit before first search completes.
    await tester.enterText(inputFinder, 'second');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();

    expect(firstCall.cancelToken?.isCancelled, isTrue);
    expect(fakeEngine.calls.length, 2);
    final secondCall = fakeEngine.calls.last;
    expect(secondCall.query.trimmed, 'second');

    // Complete stale first call late, then complete second call.
    firstCall.completer.complete(fakeEngine.makeResult(firstCall.query, 'first.pdf', 'Stale excerpt'));
    secondCall.completer.complete(fakeEngine.makeResult(secondCall.query, 'second.pdf', 'Fresh excerpt'));
    await tester.pumpAndSettle();

    expect(find.text('second.pdf'), findsOneWidget);
    expect(find.text('first.pdf'), findsNothing);
  });
}
