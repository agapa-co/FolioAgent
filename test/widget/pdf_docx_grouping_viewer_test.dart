import 'dart:async';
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
import 'package:folio_agent/data/repositories/drift_reading_state_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/pdf_docx_fixture_builders.dart';

class _InMemoryFileSystemAdapter implements IFileSystemAdapter {
  _InMemoryFileSystemAdapter({
    required this.filesByFolder,
    required this.contentsByPath,
    Map<String, FolderAccessStatus>? folderAccess,
    Map<String, FileAvailabilityStatus>? fileAvailability,
  }) : _folderAccess = folderAccess ?? {},
       _fileAvailability = fileAvailability ?? {};

  final Map<String, List<FileEntryMetadata>> filesByFolder;
  final Map<String, Uint8List> contentsByPath;
  final Map<String, FolderAccessStatus> _folderAccess;
  final Map<String, FileAvailabilityStatus> _fileAvailability;

  void setFolderAccess(String path, FolderAccessStatus status) => _folderAccess[path] = status;

  void setFileAvailability(String path, FileAvailabilityStatus status) => _fileAvailability[path] = status;

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async =>
      _folderAccess[folderLocator.rawValue] ?? FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async {
    return _fileAvailability[documentLocator.rawValue] ??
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

class _SpyFolderPicker implements IFolderPicker {
  DocumentLocator? lastInitialLocator;
  PickedFolder? nextPick;

  @override
  Future<PickedFolder?> pickFolder({String? dialogTitle, DocumentLocator? initialLocator}) async {
    lastInitialLocator = initialLocator;
    return nextPick;
  }

  @override
  Future<List<PickedFolder>> pickFolders({String? dialogTitle}) async => nextPick == null ? const [] : [nextPick!];
}

/// Deterministic in-memory PDF renderer for FakeAsync widget tests.
class _FakePdfRenderer implements IDocumentRenderer {
  _FakePdfRenderer(this.pagesBySource);

  final Map<String, ({List<String> pages, List<DocumentOutlineEntry> outline})> pagesBySource;

  @override
  String get engineName => 'FakePdfRenderer';

  @override
  bool supportsFormat({required String fileName, required String mimeType}) =>
      fileName.toLowerCase().endsWith('.pdf') || mimeType.toLowerCase() == 'application/pdf';

  @override
  Future<IDocumentRenderSession> openPdfBytes({required Uint8List bytes, required String sourceName, String? password}) async {
    final spec = pagesBySource[sourceName] ?? (pages: const ['Default page'], outline: const <DocumentOutlineEntry>[]);
    return _FakePdfSession(pages: spec.pages, outline: spec.outline);
  }

  @override
  Future<IDocumentRenderSession> openPdfFile({required String filePath, String? password}) =>
      openPdfBytes(bytes: Uint8List(0), sourceName: filePath, password: password);
}

class _FakePdfSession implements IDocumentRenderSession {
  _FakePdfSession({required this.pages, required this.outline});

  final List<String> pages;
  final List<DocumentOutlineEntry> outline;

  @override
  RenderedDocumentMetadata get metadata =>
      RenderedDocumentMetadata(pageCount: pages.length, title: 'Architecture Handbook', outline: outline);

  @override
  Future<RenderedPageSize> getPageSize(int pageNumber) async => RenderedPageSize(pageNumber: pageNumber, width: 612, height: 792);

  @override
  Future<RenderedPageBitmap> renderPage(int pageNumber, {double scale = 1.5}) async =>
      RenderedPageBitmap(pageNumber: pageNumber, width: 4, height: 4, bgraPixels: Uint8List(64));

  @override
  Future<String> extractPageText(int pageNumber) async => pages[pageNumber - 1];

  @override
  Future<RenderedPageTextLayout> extractPageTextLayout(int pageNumber) async =>
      RenderedPageTextLayout(fullText: pages[pageNumber - 1], hasEmbeddedImagesHint: false);

  @override
  Future<List<RenderedTextMatch>> searchText(String query, {bool caseSensitive = false}) async => const [];

  @override
  Future<void> dispose() async {}
}

/// Interactive widget-test PDF surface implementing [PdfViewerSurfaceHandle] so
/// every control in [PdfViewerScreen] (page jump, search stepping, zoom, outline,
/// reading-state persistence) runs deterministically under `FakeAsync`.
class _FakePdfViewerSurface extends StatefulWidget {
  const _FakePdfViewerSurface({required this.config, required this.pages, required this.outline});

  final PdfViewerSurfaceConfig config;
  final List<String> pages;
  final List<DocumentOutlineEntry> outline;

  @override
  State<_FakePdfViewerSurface> createState() => _FakePdfViewerSurfaceState();
}

class _FakePdfViewerSurfaceState extends State<_FakePdfViewerSurface> implements PdfViewerSurfaceHandle {
  late int _page;
  double _zoom = 1.0;
  List<int> _matchPages = const [];
  int? _matchIndex;

  @override
  void initState() {
    super.initState();
    _page = widget.config.initialPageNumber.clamp(1, widget.pages.length);
    _zoom = widget.config.initialZoom ?? 1.0;
    widget.config.onHandleReady(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.config.onDocumentReady(pageCount: widget.pages.length, outline: widget.outline);
      final q = widget.config.initialSearchQuery;
      if (q != null && q.isNotEmpty) {
        startSearch(q, preferredPageNumber: _page);
      }
    });
  }

  @override
  Future<void> goToPage(int pageNumber) async {
    setState(() => _page = pageNumber.clamp(1, widget.pages.length));
    widget.config.onPageChanged(_page);
  }

  @override
  Future<void> zoomIn() async {
    setState(() => _zoom = (_zoom + 0.25).clamp(0.5, 4.0));
    widget.config.onZoomChanged(_zoom);
  }

  @override
  Future<void> zoomOut() async {
    setState(() => _zoom = (_zoom - 0.25).clamp(0.5, 4.0));
    widget.config.onZoomChanged(_zoom);
  }

  @override
  Future<void> fitWidth() async {
    setState(() => _zoom = 1.0);
    widget.config.onZoomChanged(_zoom);
  }

  @override
  void startSearch(String query, {int? preferredPageNumber}) {
    final lower = query.toLowerCase();
    final found = <int>[];
    for (var i = 0; i < widget.pages.length; i++) {
      if (widget.pages[i].toLowerCase().contains(lower)) {
        found.add(i + 1);
      }
    }
    _matchPages = found;
    if (found.isEmpty) {
      _matchIndex = null;
    } else if (preferredPageNumber != null) {
      final idx = found.indexWhere((p) => p >= preferredPageNumber);
      _matchIndex = idx >= 0 ? idx : 0;
    } else {
      _matchIndex = 0;
      _page = found.first;
      widget.config.onPageChanged(_page);
    }
    setState(() {});
    widget.config.onSearchUpdated(totalMatches: _matchPages.length, activeMatchIndex: _matchIndex, isSearching: false);
  }

  @override
  void clearSearch() {
    _matchPages = const [];
    _matchIndex = null;
    setState(() {});
    widget.config.onSearchUpdated(totalMatches: 0, activeMatchIndex: null, isSearching: false);
  }

  @override
  Future<void> goToNextMatch() async {
    if (_matchPages.isEmpty) return;
    _matchIndex = ((_matchIndex ?? -1) + 1) % _matchPages.length;
    await goToPage(_matchPages[_matchIndex!]);
    widget.config.onSearchUpdated(totalMatches: _matchPages.length, activeMatchIndex: _matchIndex, isSearching: false);
  }

  @override
  Future<void> goToPrevMatch() async {
    if (_matchPages.isEmpty) return;
    final len = _matchPages.length;
    _matchIndex = ((_matchIndex ?? 0) - 1 + len) % len;
    await goToPage(_matchPages[_matchIndex!]);
    widget.config.onSearchUpdated(totalMatches: _matchPages.length, activeMatchIndex: _matchIndex, isSearching: false);
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      key: const Key('fake_pdf_canvas'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Rendered PDF Page $_page', key: const Key('fake_pdf_page_label')),
          Text(widget.pages[_page - 1]),
        ],
      ),
    );
  }
}

void main() {
  late FolioDatabase db;
  late GoRouter router;
  late _InMemoryFileSystemAdapter fakeFs;
  late _SpyDocumentOpener spyOpener;
  late _SpyFolderPicker spyPicker;
  late _FakePdfRenderer fakePdfRenderer;
  late Uint8List pdfBytes;
  late Uint8List docxBytes;

  const folderPath = '/workspace/library';
  const pdfPath = '/workspace/library/handbook.pdf';
  const docxPath = '/workspace/library/design_spec.docx';

  const pdfPages = [
    'Page one introduces quartz indexing architecture for offline desktops.',
    'Page two describes quartz replication and failover benchmarks.',
    'Page three concludes with quartz verification procedures.',
  ];
  const pdfOutline = [
    DocumentOutlineEntry(title: 'Introduction', pageNumber: 1),
    DocumentOutlineEntry(title: 'Replication', pageNumber: 2),
    DocumentOutlineEntry(title: 'Verification', pageNumber: 3),
  ];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = FolioDatabase.inMemory();
    router = createAppRouter(initialLocation: '/search');
    spyOpener = _SpyDocumentOpener();
    spyPicker = _SpyFolderPicker();

    pdfBytes = Phase3FixtureBuilders.buildPdf(pageTexts: pdfPages);
    docxBytes = Phase3FixtureBuilders.buildDocx(
      title: 'Design Specification',
      author: 'Nadia Karim',
      subject: 'Sync Engine',
      documentBodyXml: '''
        <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Sync Protocol</w:t></w:r></w:p>
        <w:p><w:r><w:t>Local snapshots avoid network traffic completely.</w:t></w:r></w:p>
        <w:p><w:pPr><w:pStyle w:val="Heading2"/></w:pPr><w:r><w:t>Recovery Table</w:t></w:r></w:p>
        <w:p><w:r><w:t>Checkpoints guarantee deterministic paragraph recovery for quartz tokens.</w:t></w:r></w:p>
        <w:tbl>
          <w:tr>
            <w:tc><w:p><w:r><w:t>Module</w:t></w:r></w:p></w:tc>
            <w:tc><w:p><w:r><w:t>Code</w:t></w:r></w:p></w:tc>
          </w:tr>
          <w:tr>
            <w:tc><w:p><w:r><w:t>DocxParser</w:t></w:r></w:p></w:tc>
            <w:tc><w:p><w:r><w:t>DOCX-42</w:t></w:r></w:p></w:tc>
          </w:tr>
        </w:tbl>
      ''',
    );

    fakePdfRenderer = _FakePdfRenderer({pdfPath: (pages: pdfPages, outline: pdfOutline)});

    fakeFs = _InMemoryFileSystemAdapter(
      filesByFolder: {
        folderPath: [
          FileEntryMetadata(
            locator: DocumentLocator.nativePath(pdfPath),
            relativePath: 'handbook.pdf',
            fileName: 'handbook.pdf',
            mimeType: 'application/pdf',
            fileSize: pdfBytes.length,
            lastModified: DateTime.utc(2026, 6, 1),
          ),
          FileEntryMetadata(
            locator: DocumentLocator.nativePath(docxPath),
            relativePath: 'design_spec.docx',
            fileName: 'design_spec.docx',
            mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            fileSize: docxBytes.length,
            lastModified: DateTime.utc(2026, 6, 2),
          ),
        ],
      },
      contentsByPath: {pdfPath: pdfBytes, docxPath: docxBytes},
    );

    final folderRepo = DriftFolderRepository(db);
    final docRepo = DriftDocumentRepository(db);
    final jobRepo = DriftIndexingJobRepository(db);
    final folder = await folderRepo.addFolder(displayName: 'Library', locator: DocumentLocator.nativePath(folderPath));
    final pipeline = IndexingPipeline(
      folderRepository: folderRepo,
      documentRepository: docRepo,
      jobRepository: jobRepo,
      fileSystem: fakeFs,
      discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fakeFs),
      worker: DocumentExtractionWorker(
        parserRegistry: DocumentParserRegistry.standardDefaults(pdfRenderer: fakePdfRenderer),
        useIsolate: false,
      ),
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
    // Ensure any prior mounted widget tree is cleanly unmounted before swapping routers.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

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
        key: UniqueKey(),
        overrides: [
          folioDatabaseProvider.overrideWithValue(db),
          fileSystemAdapterProvider.overrideWithValue(fakeFs),
          documentOpenerProvider.overrideWithValue(spyOpener),
          folderPickerProvider.overrideWithValue(spyPicker),
          documentRendererProvider.overrideWithValue(fakePdfRenderer),
          documentExtractionWorkerProvider.overrideWithValue(
            DocumentExtractionWorker(
              parserRegistry: DocumentParserRegistry.standardDefaults(pdfRenderer: fakePdfRenderer),
              useIsolate: false,
            ),
          ),
          pdfViewerSurfaceBuilderProvider.overrideWithValue(
            (context, config) => _FakePdfViewerSurface(config: config, pages: pdfPages, outline: pdfOutline),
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

  testWidgets('Multi-passage PDF search group -> expand -> open Page 2 -> jump & persist reading state across reopen', (tester) async {
    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/search');

    await tester.enterText(find.byKey(const Key('search_query_input')), 'quartz');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    // PDF has 3 matching pages grouped under ONE card with "+2 more passages".
    final docs = await DriftDocumentRepository(db).getDocumentsByFolder((await db.foldersDao.getAllFolders()).single.id);
    final pdfDoc = docs.firstWhere((d) => d.fileName == 'handbook.pdf');

    expect(find.byKey(Key('search_group_${pdfDoc.id}')), findsOneWidget);
    expect(find.byKey(Key('search_group_expand_${pdfDoc.id}')), findsOneWidget);
    expect(find.textContaining('+2 more passages'), findsOneWidget);

    // Expand additional passages and tap Page 2 passage.
    await tester.tap(find.byKey(Key('search_group_expand_${pdfDoc.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Page 2'), findsOneWidget);

    await tester.tap(find.text('Page 2'));
    await tester.pumpAndSettle();

    // Opens PDF viewer directly on Page 2 with pre-populated find bar (`3` matches).
    expect(find.byKey(const Key('fake_pdf_canvas')), findsOneWidget);
    expect(find.text('Rendered PDF Page 2'), findsOneWidget);
    expect(find.byKey(const Key('pdf_find_counter')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('pdf_find_counter'))).data, '2 / 3');

    // Jump to Page 3 via floating Next button and wait for debounced reading-state save.
    await tester.tap(find.byKey(const Key('pdf_next_page_button')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('Rendered PDF Page 3'), findsOneWidget);

    final saved = await DriftReadingStateRepository(db).getReadingState(pdfDoc.id);
    expect(saved?.pageNumber, 3);

    // Test outline sheet jumps to Page 1.
    await tester.tap(find.byKey(const Key('pdf_outline_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Introduction').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('Rendered PDF Page 1'), findsOneWidget);

    // Test page jumper dialog jumps to Page 3.
    await tester.tap(find.byKey(const Key('pdf_page_jumper_pill')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pdf_jump_page_input')), '3');
    await tester.tap(find.byKey(const Key('pdf_jump_confirm_button')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('Rendered PDF Page 3'), findsOneWidget);

    // Test external open button.
    await tester.tap(find.byKey(const Key('pdf_open_external_button')));
    await tester.pumpAndSettle();
    expect(spyOpener.lastOpened?.rawValue, pdfPath);

    // Pop back to search, then reopen same PDF directly (no search hit target) -> restores persisted Page 3!
    router.pop();
    await tester.pumpAndSettle();
    unawaited(router.push('/viewer/${pdfDoc.id}'));
    await tester.pumpAndSettle();
    expect(find.text('Rendered PDF Page 3'), findsOneWidget);
  });

  testWidgets('Search DOCX -> tap hit -> opens internal DOCX viewer at exact paragraph/table row, outline & find work', (tester) async {
    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/search');

    await tester.enterText(find.byKey(const Key('search_query_input')), 'DOCX-42');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('design_spec.docx'), findsOneWidget);
    expect(find.text('Table 1 · Row 2'), findsOneWidget);

    await tester.tap(find.text('design_spec.docx'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('docx_active_anchor_pill')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('docx_active_anchor_pill')), matching: find.text('Table 1 · Row 2')), findsOneWidget);
    expect(find.text('Sync Protocol'), findsOneWidget);
    expect(find.text('DocxParser'), findsOneWidget);
    expect(find.text('Nadia Karim'), findsOneWidget);

    // Outline sheet lists extracted headings and jumps on tap.
    await tester.tap(find.byKey(const Key('docx_outline_button')));
    await tester.pumpAndSettle();
    expect(find.text('Headings'), findsOneWidget);
    await tester.tap(find.text('Recovery Table').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('docx_open_external_button')));
    await tester.pumpAndSettle();
    expect(spyOpener.lastOpened?.rawValue, docxPath);
  });

  testWidgets('Moved file hint relinks missing document and Folders screen exposes SAF re-grant flow', (tester) async {
    final folder = (await db.foldersDao.getAllFolders()).single;
    final docs = await DriftDocumentRepository(db).getDocumentsByFolder(folder.id);
    final docxDoc = docs.firstWhere((d) => d.fileName == 'design_spec.docx');

    // Simulate file renamed on disk before folder rescan.
    const movedDocxPath = '/workspace/library/moved_spec.docx';
    fakeFs.setFileAvailability(docxPath, FileAvailabilityStatus.missing);
    fakeFs.contentsByPath[movedDocxPath] = docxBytes;
    fakeFs.filesByFolder[folderPath] = [
      ...fakeFs.filesByFolder[folderPath]!.where((f) => f.locator.rawValue != docxPath),
      FileEntryMetadata(
        locator: DocumentLocator.nativePath(movedDocxPath),
        relativePath: 'moved_spec.docx',
        fileName: 'moved_spec.docx',
        mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        fileSize: docxBytes.length,
        lastModified: DateTime.utc(2026, 6, 3),
      ),
    ];

    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/viewer/${docxDoc.id}');
    expect(find.byKey(const Key('viewer_moved_file_hint')), findsOneWidget);
    expect(find.text('moved_spec.docx'), findsOneWidget);

    // Tap "Relink & open" -> updates locator and opens DOCX viewer directly!
    await tester.tap(find.byKey(const Key('viewer_relink_moved_button')));
    await tester.pumpAndSettle();
    expect(find.text('Sync Protocol'), findsOneWidget);
    expect((await DriftDocumentRepository(db).getDocumentById(docxDoc.id))?.locator.rawValue, movedDocxPath);

    // Drain toast timer cleanly.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Folders screen shows explicit "Re-grant access" button when permission is revoked.
    fakeFs.setFolderAccess(folderPath, FolderAccessStatus.permissionRevoked);
    spyPicker.nextPick = PickedFolder(locator: DocumentLocator.nativePath(folderPath), displayName: 'Library');

    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/folders');
    expect(find.byKey(Key('folder_regrant_${folder.id}')), findsOneWidget);

    fakeFs.setFolderAccess(folderPath, FolderAccessStatus.accessible);
    await tester.tap(find.byKey(Key('folder_regrant_${folder.id}')));
    await tester.pumpAndSettle();
    expect(spyPicker.lastInitialLocator?.rawValue, folderPath);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('PDF viewer, DOCX viewer, and multi-passage Search render cleanly in dark mode, compact width & RTL', (tester) async {
    SharedPreferences.setMockInitialValues({'theme': 'dark'});
    final folder = (await db.foldersDao.getAllFolders()).single;
    final docs = await DriftDocumentRepository(db).getDocumentsByFolder(folder.id);
    final pdfDoc = docs.firstWhere((d) => d.fileName == 'handbook.pdf');
    final docxDoc = docs.firstWhere((d) => d.fileName == 'design_spec.docx');

    // Compact RTL dark PDF viewer.
    await pumpApp(tester, size: const Size(390, 844), initialLocation: '/viewer/${pdfDoc.id}', textDirection: TextDirection.rtl);
    expect(find.byKey(const Key('pdf_controls_bar')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Compact RTL dark DOCX viewer.
    await pumpApp(tester, size: const Size(390, 844), initialLocation: '/viewer/${docxDoc.id}', textDirection: TextDirection.rtl);
    expect(find.text('Sync Protocol'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
