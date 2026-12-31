import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/application/app.dart';
import 'package:folio_agent/application/core/routing/app_router.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryFileSystemAdapter implements IFileSystemAdapter {
  _InMemoryFileSystemAdapter({required this.filesByFolder, required this.contentsByPath, Map<String, FileAvailabilityStatus>? availability})
    : _availability = availability ?? {};

  final Map<String, List<FileEntryMetadata>> filesByFolder;
  final Map<String, Uint8List> contentsByPath;
  final Map<String, FileAvailabilityStatus> _availability;

  void setAvailability(String path, FileAvailabilityStatus status) {
    _availability[path] = status;
  }

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async {
    return _availability[documentLocator.rawValue] ??
        (contentsByPath.containsKey(documentLocator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing);
  }

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {
    final matcher = ExclusionMatcher(exclusions);
    for (final entry in filesByFolder[folderLocator.rawValue] ?? const <FileEntryMetadata>[]) {
      if (!matcher.isExcluded(entry.relativePath)) yield entry;
    }
  }

  @override
  Future<FileEntryMetadata?> getFileMetadata(DocumentLocator documentLocator) async {
    for (final list in filesByFolder.values) {
      for (final item in list) {
        if (item.locator == documentLocator) return item;
      }
    }
    return null;
  }

  @override
  Stream<List<int>> openReadStream(DocumentLocator documentLocator) async* {
    final bytes = contentsByPath[documentLocator.rawValue];
    if (bytes != null) yield bytes;
  }
}

class _SpyDocumentOpener implements IDocumentOpener {
  DocumentLocator? lastOpened;
  DocumentLocator? lastRevealed;

  @override
  bool get supportsRevealInExplorer => true;

  @override
  Future<void> openExternally(DocumentLocator locator, {String? mimeType}) async {
    lastOpened = locator;
  }

  @override
  Future<void> revealInExplorer(DocumentLocator locator) async {
    lastRevealed = locator;
  }
}

void main() {
  late FolioDatabase db;
  late GoRouter router;
  late _InMemoryFileSystemAdapter fakeFs;
  late _SpyDocumentOpener spyOpener;

  const folderPath = '/workspace/knowledge';
  const mdPath = '/workspace/knowledge/mqtt_guide.md';
  const csvPath = '/workspace/knowledge/metrics.csv';
  const corruptPath = '/workspace/knowledge/broken.txt';

  const mdContent = '# MQTT Broker\n\n## TLS Setup\n\nAlways enable TLS 1.3 for local broker links.\n';
  const csvContent = 'Service,Region,Code,Status\nGateway,EU,ERR-404,Alert\nWorker,US,OK-200,Healthy\n';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = FolioDatabase.inMemory();
    router = createAppRouter(initialLocation: '/search');
    spyOpener = _SpyDocumentOpener();

    fakeFs = _InMemoryFileSystemAdapter(
      filesByFolder: {
        folderPath: [
          FileEntryMetadata(
            locator: DocumentLocator.nativePath(mdPath),
            relativePath: 'mqtt_guide.md',
            fileName: 'mqtt_guide.md',
            mimeType: 'text/markdown',
            fileSize: mdContent.length,
            lastModified: DateTime.utc(2026, 4, 1),
          ),
          FileEntryMetadata(
            locator: DocumentLocator.nativePath(csvPath),
            relativePath: 'metrics.csv',
            fileName: 'metrics.csv',
            mimeType: 'text/csv',
            fileSize: csvContent.length,
            lastModified: DateTime.utc(2026, 4, 2),
          ),
          FileEntryMetadata(
            locator: DocumentLocator.nativePath(corruptPath),
            relativePath: 'broken.txt',
            fileName: 'broken.txt',
            mimeType: 'text/plain',
            fileSize: 6,
            lastModified: DateTime.utc(2026, 4, 3),
          ),
        ],
      },
      contentsByPath: {
        mdPath: Uint8List.fromList(utf8.encode(mdContent)),
        csvPath: Uint8List.fromList(utf8.encode(csvContent)),
        corruptPath: Uint8List.fromList([0x41, 0x00, 0x00, 0x42, 0x00, 0x43]),
      },
    );

    // Seed and index folder synchronously (no background isolate needed in widget FakeAsync).
    final folderRepo = DriftFolderRepository(db);
    final docRepo = DriftDocumentRepository(db);
    final jobRepo = DriftIndexingJobRepository(db);
    final folder = await folderRepo.addFolder(displayName: 'Knowledge', locator: DocumentLocator.nativePath(folderPath));
    final pipeline = IndexingPipeline(
      folderRepository: folderRepo,
      documentRepository: docRepo,
      jobRepository: jobRepo,
      fileSystem: fakeFs,
      discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fakeFs),
      worker: DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
    );
    await pipeline.indexFolder(folder.id);
    await pipeline.dispose();
  });

  tearDown(() async {
    router.dispose();
    await db.close();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    required Size size,
    String initialLocation = '/search',
    TextDirection textDirection = TextDirection.ltr,
  }) async {
    router.dispose();
    router = createAppRouter(initialLocation: initialLocation);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          fileSystemAdapterProvider.overrideWithValue(fakeFs),
          documentOpenerProvider.overrideWithValue(spyOpener),
          documentExtractionWorkerProvider.overrideWithValue(
            DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.plainTextDefaults(), useIsolate: false),
          ),
        ],
        child: Directionality(
          textDirection: textDirection,
          child: App(routerConfig: router),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Search -> tap Markdown hit -> opens formatted viewer, toggles raw mode, and opens externally', (tester) async {
    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/search');

    await tester.enterText(find.byKey(const Key('search_query_input')), 'broker');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('mqtt_guide.md'), findsOneWidget);
    expect(find.text('Knowledge'), findsWidgets);
    expect(find.text('1 result', findRichText: true), findsNothing); // includes latency e.g. "1 result · X ms"
    expect(find.textContaining('1 result'), findsOneWidget);

    // Tap the hit -> opens internal Markdown viewer with find bar pre-populated.
    await tester.tap(find.text('mqtt_guide.md'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('viewer_mode_formatted')), findsOneWidget);
    expect(find.byKey(const Key('viewer_mode_raw')), findsOneWidget);
    expect(find.byKey(const Key('viewer_find_counter')), findsOneWidget);

    // Toggle to Raw mode and verify line numbers + external open action.
    await tester.tap(find.byKey(const Key('viewer_mode_raw')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('raw_line_1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('viewer_open_external_button')));
    await tester.pumpAndSettle();
    expect(spyOpener.lastOpened?.rawValue, mdPath);
  });

  testWidgets('Search CSV -> tap CSV hit -> opens virtualized CSV table viewer at exact matched row & column', (tester) async {
    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/search');

    await tester.enterText(find.byKey(const Key('search_query_input')), 'ERR-404');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('metrics.csv'), findsOneWidget);
    await tester.tap(find.text('metrics.csv'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('csv_active_cell_pill')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('csv_active_cell_pill')), matching: find.text('Row 1 · Col 3')), findsOneWidget);
    expect(find.text('Service'), findsOneWidget);
    expect(find.text('Gateway'), findsOneWidget);
  });

  testWidgets('Opening missing or permission-revoked document shows recovery UI and never shows cached DB chunks', (tester) async {
    final folders = await db.foldersDao.getAllFolders();
    final docs = await DriftDocumentRepository(db).getDocumentsByFolder(folders.single.id);
    final mdDoc = docs.firstWhere((d) => d.fileName == 'mqtt_guide.md');

    fakeFs.setAvailability(mdPath, FileAvailabilityStatus.missing);
    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/viewer/${mdDoc.id}');

    expect(find.byKey(const Key('viewer_source_unavailable')), findsOneWidget);
    expect(find.text('Original file missing'), findsOneWidget);
    expect(find.byKey(const Key('viewer_recover_rescan')), findsOneWidget);
    expect(find.byKey(const Key('viewer_recover_relocate')), findsOneWidget);
    expect(find.byKey(const Key('viewer_recover_remove')), findsOneWidget);
    // Must never silently render cached chunk body text as the original document.
    expect(find.textContaining('Always enable TLS 1.3'), findsNothing);

    // Remove from index with confirmation dialog.
    await tester.tap(find.byKey(const Key('viewer_recover_remove')));
    await tester.pumpAndSettle();
    expect(find.text('Remove document from index?'), findsOneWidget);
    await tester.tap(find.widgetWithText(GestureDetector, 'Remove').last);
    await tester.pumpAndSettle();

    expect(await DriftDocumentRepository(db).getDocumentById(mdDoc.id), isNull);

    // Drain auto-dismiss toast timer before teardown.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('Library Files shows live indexing banner, inline error for failed file, and works across compact/expanded/RTL', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/indexing');

    expect(find.byKey(const Key('live_indexing_banner')), findsOneWidget);
    expect(find.text('broken.txt'), findsOneWidget);
    expect(find.textContaining('binary null bytes'), findsOneWidget);

    // Filter to Failed only -> shows broken.txt and hides metrics.csv.
    await tester.tap(find.byKey(const Key('indexing_filter_failed')));
    await tester.pumpAndSettle();
    expect(find.text('broken.txt'), findsOneWidget);
    expect(find.text('metrics.csv'), findsNothing);

    // Search landing screen displays live indexing banner for the failed file without overflow in compact RTL.
    await pumpApp(tester, size: const Size(390, 844), initialLocation: '/search', textDirection: TextDirection.rtl);
    expect(find.byKey(const Key('live_indexing_banner')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Search filters and recent history reuse/clear work in dark mode & compact width', (tester) async {
    SharedPreferences.setMockInitialValues({'theme': 'dark'});
    await pumpApp(tester, size: const Size(390, 844), initialLocation: '/search');

    // Submit a query to record history.
    await tester.enterText(find.byKey(const Key('search_query_input')), 'ERR-404');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('metrics.csv'), findsOneWidget);

    // Open Filters dialog and filter to Markdown only -> CSV result disappears.
    await tester.tap(find.byKey(const Key('search_filters_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('search_type_md')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('search_filters_apply_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search_no_results_state')), findsOneWidget);

    // Reset filters -> CSV result returns.
    await tester.tap(find.byKey(const Key('search_reset_filters_button')));
    await tester.pumpAndSettle();
    expect(find.text('metrics.csv'), findsOneWidget);

    // Clear query -> recent search history appears, tap to reuse, then clear all.
    await tester.tap(find.byKey(const Key('search_clear_button')));
    await tester.pumpAndSettle();
    expect(find.text('Recent searches'), findsOneWidget);
    expect(find.text('ERR-404'), findsOneWidget);

    await tester.tap(find.text('ERR-404'));
    await tester.pumpAndSettle();
    expect(find.text('metrics.csv'), findsOneWidget);

    await tester.tap(find.byKey(const Key('search_clear_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('search_clear_history_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search_ready_state')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Permission-revoked viewer recovery banner renders cleanly in dark mode & compact width', (tester) async {
    SharedPreferences.setMockInitialValues({'theme': 'dark'});
    final folders = await db.foldersDao.getAllFolders();
    final docs = await DriftDocumentRepository(db).getDocumentsByFolder(folders.single.id);
    final csvDoc = docs.firstWhere((d) => d.fileName == 'metrics.csv');
    fakeFs.setAvailability(csvPath, FileAvailabilityStatus.permissionRevoked);

    await pumpApp(tester, size: const Size(390, 844), initialLocation: '/viewer/${csvDoc.id}');
    expect(find.text('Folder permission revoked'), findsOneWidget);
    expect(find.text('Permission revoked'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Search page always shows folder/subfolder selector and scrolls types strip on desktop', (tester) async {
    // Seed a second nested subfolder file inside the same root folder so subfolder filtering is verified.
    final folders = await db.foldersDao.getAllFolders();
    final rootFolder = folders.single;
    final subDocPath = '$folderPath/sub/notes.txt';
    fakeFs.contentsByPath[subDocPath] = Uint8List.fromList(utf8.encode('ERR-404 inside nested subfolder alpha'));
    await DriftDocumentRepository(db).upsertDocuments([
      IndexedDocument(
        id: 'doc-sub-1',
        folderId: rootFolder.id,
        locator: DocumentLocator.nativePath(subDocPath),
        relativePath: 'sub/notes.txt',
        fileName: 'notes.txt',
        mimeType: 'text/plain',
        fileSize: 38,
        lastModified: DateTime.utc(2026, 2, 1),
        extractionStatus: ExtractionStatus.indexed,
      ),
    ]);
    await db.chunksDao.replaceDocumentChunks('doc-sub-1', [
      DocumentChunksCompanion.insert(
        id: 'chunk-sub-1',
        documentId: 'doc-sub-1',
        chunkIndex: 0,
        extractedText: 'ERR-404 inside nested subfolder alpha',
      ),
    ]);

    await pumpApp(tester, size: const Size(760, 800), initialLocation: '/search');

    // 1. Filters trigger button is always visible in the compact single filter row.
    expect(find.byKey(const Key('search_filters_button')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('search_query_input')), 'ERR-404');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('metrics.csv'), findsOneWidget);
    expect(find.text('notes.txt'), findsOneWidget);

    // Open unified Filters dialog, expand nested subfolders, select 'sub', and apply.
    await tester.tap(find.byKey(const Key('search_filters_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search_filters_dialog')), findsOneWidget);
    await tester.tap(find.byKey(Key('search_folder_expand_${rootFolder.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('search_subfolder_${rootFolder.id}_sub')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('search_filters_apply_button')));
    await tester.pumpAndSettle();

    // Results are narrowed strictly to nested subfolder 'sub'.
    expect(find.text('notes.txt'), findsOneWidget);
    expect(find.text('metrics.csv'), findsNothing);

    // Remove active folder filter chip -> both results return.
    await tester.tap(find.byKey(const Key('search_active_folder_chip')));
    await tester.pumpAndSettle();
    expect(find.text('metrics.csv'), findsOneWidget);
    expect(find.text('notes.txt'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });
}
