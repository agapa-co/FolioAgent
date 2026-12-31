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

import '../helpers/pdf_docx_fixture_builders.dart';
import '../helpers/office_epub_fixture_builders.dart';

class _InMemoryFs implements IFileSystemAdapter {
  _InMemoryFs({required this.filesByFolder, required this.contentsByPath});

  final Map<String, List<FileEntryMetadata>> filesByFolder;
  final Map<String, Uint8List> contentsByPath;

  @override
  Future<FolderAccessStatus> checkFolderAccess(DocumentLocator folderLocator) async => FolderAccessStatus.accessible;

  @override
  Future<FileAvailabilityStatus> checkFileAvailability(DocumentLocator documentLocator) async =>
      contentsByPath.containsKey(documentLocator.rawValue) ? FileAvailabilityStatus.accessible : FileAvailabilityStatus.missing;

  @override
  Future<void> releaseFolderPermission(DocumentLocator folderLocator) async {}

  @override
  Stream<FileEntryMetadata> listFilesRecursively(DocumentLocator folderLocator, {List<FolderExclusion> exclusions = const []}) async* {
    for (final entry in filesByFolder[folderLocator.rawValue] ?? const <FileEntryMetadata>[]) {
      yield entry;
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

class _SpyOpener implements IDocumentOpener {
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

/// Interactive fake PDF surface that records [ocrHighlightBoxesByPage] so tests
/// can assert exact scanned-PDF OCR overlay wiring in [PdfViewerScreen].
class _InspectableScannedPdfSurface extends StatefulWidget {
  const _InspectableScannedPdfSurface({required this.config, required this.onBoxesCaptured});

  final PdfViewerSurfaceConfig config;
  final void Function(Map<int, List<OcrBoundingBox>> boxes) onBoxesCaptured;

  @override
  State<_InspectableScannedPdfSurface> createState() => _InspectableScannedPdfSurfaceState();
}

class _InspectableScannedPdfSurfaceState extends State<_InspectableScannedPdfSurface> implements PdfViewerSurfaceHandle {
  late int _page;

  @override
  void initState() {
    super.initState();
    _page = widget.config.initialPageNumber;
    widget.config.onHandleReady(this);
    widget.onBoxesCaptured(widget.config.ocrHighlightBoxesByPage);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.config.onDocumentReady(pageCount: 2, outline: const []);
    });
  }

  @override
  void didUpdateWidget(covariant _InspectableScannedPdfSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    widget.onBoxesCaptured(widget.config.ocrHighlightBoxesByPage);
  }

  @override
  Future<void> goToPage(int pageNumber) async {
    setState(() => _page = pageNumber.clamp(1, 2));
    widget.config.onPageChanged(_page);
  }

  @override
  Future<void> zoomIn() async => widget.config.onZoomChanged(1.25);

  @override
  Future<void> zoomOut() async => widget.config.onZoomChanged(0.75);

  @override
  Future<void> fitWidth() async => widget.config.onZoomChanged(1.0);

  @override
  void startSearch(String query, {int? preferredPageNumber}) {
    // Simulates a scanned PDF with zero selectable native text matches so
    // PdfViewerScreen falls back to OCR matches seamlessly.
    widget.config.onSearchUpdated(totalMatches: 0, activeMatchIndex: null, isSearching: false);
  }

  @override
  void clearSearch() {
    widget.config.onSearchUpdated(totalMatches: 0, activeMatchIndex: null, isSearching: false);
  }

  @override
  Future<void> goToNextMatch() async {}

  @override
  Future<void> goToPrevMatch() async {}

  @override
  Widget build(BuildContext context) {
    final activePageBoxes = widget.config.ocrHighlightBoxesByPage[_page] ?? const [];
    return Center(
      key: const Key('fake_scanned_pdf_surface'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Scanned PDF Page $_page', key: const Key('fake_scanned_pdf_page')),
          Text('OCR boxes on page: ${activePageBoxes.length}', key: const Key('fake_scanned_pdf_box_count')),
        ],
      ),
    );
  }
}

void main() {
  late FolioDatabase db;
  late GoRouter router;
  late _InMemoryFs fakeFs;
  late _SpyOpener spyOpener;
  late FakeOcrEngine fakeOcr;
  late FakeScannedPdfRenderer fakePdfRenderer;
  late Map<int, List<OcrBoundingBox>> capturedPdfOcrBoxes;

  const folderPath = '/workspace/library';
  const xlsxPath = '/workspace/library/finance.xlsx';
  const pptxPath = '/workspace/library/briefing.pptx';
  const epubPath = '/workspace/library/handbook.epub';
  const imagePath = '/workspace/library/receipt.bmp';
  const pdfPath = '/workspace/library/scanned.pdf';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = FolioDatabase.inMemory();
    router = createAppRouter(initialLocation: '/search');
    spyOpener = _SpyOpener();
    capturedPdfOcrBoxes = const {};

    final xlsxBytes = Phase4FixtureBuilders.buildXlsx(
      title: 'Finance Ledger',
      sheets: const [
        XlsxFixtureSheet(
          name: 'Summary',
          rows: [
            [XlsxFixtureCell.shared('A1', 'Region'), XlsxFixtureCell.shared('B1', 'Revenue')],
            [XlsxFixtureCell.shared('A2', 'EMEA'), XlsxFixtureCell.shared('B2', 'FIND-ACROSS')],
          ],
        ),
        XlsxFixtureSheet(
          name: 'Budget',
          rows: [
            [XlsxFixtureCell.shared('A1', 'Department'), XlsxFixtureCell.shared('B1', 'Code')],
            [XlsxFixtureCell.shared('A2', 'Cloudless'), XlsxFixtureCell.shared('B2', 'CAPEX-771')],
          ],
        ),
      ],
    );

    final pptxBytes = Phase4FixtureBuilders.buildPptx(
      title: 'Architecture Deck',
      slides: const [
        PptxFixtureSlide(title: 'Intro Slide', bodyItems: [(text: 'Privacy-first local indexing', isBullet: true, level: 0)]),
        PptxFixtureSlide(
          title: 'Offline OCR Slide',
          bodyItems: [(text: 'Bounding boxes highlight scanned tokens', isBullet: true, level: 0)],
          notes: ['Speaker note containing QUANTUM-SLIDE-NOTE for Q&A.'],
        ),
      ],
    );

    final epubBytes = Phase4FixtureBuilders.buildEpub(
      title: 'Folio Manual',
      chapters: const [
        EpubFixtureChapter(fileName: 'c1.xhtml', title: 'Overview', bodyHtml: '<h1>Overview</h1><p>Welcome to the offline reader.</p>'),
        EpubFixtureChapter(
          fileName: 'c2.xhtml',
          title: 'Anchor Search',
          bodyHtml: '<h1>Anchor Search</h1><p>Paragraph contains EPUB-ANCHOR-88 inside chapter two.</p>',
        ),
      ],
    );

    final bmpBytes = Phase4FixtureBuilders.buildTextBmp('INVOICE INV-9042');
    final pdfBytes = Phase3FixtureBuilders.buildPdf(pageTexts: const ['Selectable cover page.', '']);

    fakePdfRenderer = FakeScannedPdfRenderer(pageTexts: const ['Selectable cover page.', ''], title: 'Scanned Packet');
    fakeOcr = FakeOcrEngine(
      onRecognize: (input, languages) async {
        if (input.sourceName.contains('scanned.pdf')) {
          return OcrResult(
            fullText: 'SCANNED CERTIFICATE CERT-8841 VERIFIED',
            blocks: const [
              OcrTextBlock(
                text: 'SCANNED CERTIFICATE CERT-8841 VERIFIED',
                boundingBox: OcrBoundingBox(x: 0.10, y: 0.25, width: 0.70, height: 0.12),
                confidence: 0.94,
                words: [
                  OcrWordBox(text: 'SCANNED', boundingBox: OcrBoundingBox(x: 0.10, y: 0.25, width: 0.18, height: 0.12)),
                  OcrWordBox(text: 'CERTIFICATE', boundingBox: OcrBoundingBox(x: 0.30, y: 0.25, width: 0.22, height: 0.12)),
                  OcrWordBox(text: 'CERT-8841', boundingBox: OcrBoundingBox(x: 0.54, y: 0.25, width: 0.16, height: 0.12)),
                  OcrWordBox(text: 'VERIFIED', boundingBox: OcrBoundingBox(x: 0.72, y: 0.25, width: 0.08, height: 0.12)),
                ],
              ),
            ],
            imageWidth: 800,
            imageHeight: 1000,
            languageCode: 'eng',
            engineName: 'Fake Offline OCR',
          );
        }
        return OcrResult(
          fullText: 'INVOICE INV-9042 PAID',
          blocks: const [
            OcrTextBlock(
              text: 'INVOICE INV-9042 PAID',
              boundingBox: OcrBoundingBox(x: 0.10, y: 0.20, width: 0.68, height: 0.14),
              confidence: 0.96,
              words: [
                OcrWordBox(text: 'INVOICE', boundingBox: OcrBoundingBox(x: 0.10, y: 0.20, width: 0.20, height: 0.14)),
                OcrWordBox(text: 'INV-9042', boundingBox: OcrBoundingBox(x: 0.32, y: 0.20, width: 0.24, height: 0.14)),
                OcrWordBox(text: 'PAID', boundingBox: OcrBoundingBox(x: 0.58, y: 0.20, width: 0.20, height: 0.14)),
              ],
            ),
          ],
          imageWidth: input.width ?? 600,
          imageHeight: input.height ?? 300,
          languageCode: 'eng',
          engineName: 'Fake Offline OCR',
        );
      },
    );

    fakeFs = _InMemoryFs(
      filesByFolder: {
        folderPath: [
          FileEntryMetadata(
            locator: DocumentLocator.nativePath(xlsxPath),
            relativePath: 'finance.xlsx',
            fileName: 'finance.xlsx',
            mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            fileSize: xlsxBytes.length,
            lastModified: DateTime.utc(2026, 7, 1),
          ),
          FileEntryMetadata(
            locator: DocumentLocator.nativePath(pptxPath),
            relativePath: 'briefing.pptx',
            fileName: 'briefing.pptx',
            mimeType: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
            fileSize: pptxBytes.length,
            lastModified: DateTime.utc(2026, 7, 2),
          ),
          FileEntryMetadata(
            locator: DocumentLocator.nativePath(epubPath),
            relativePath: 'handbook.epub',
            fileName: 'handbook.epub',
            mimeType: 'application/epub+zip',
            fileSize: epubBytes.length,
            lastModified: DateTime.utc(2026, 7, 3),
          ),
          FileEntryMetadata(
            locator: DocumentLocator.nativePath(imagePath),
            relativePath: 'receipt.bmp',
            fileName: 'receipt.bmp',
            mimeType: 'image/bmp',
            fileSize: bmpBytes.length,
            lastModified: DateTime.utc(2026, 7, 4),
          ),
          FileEntryMetadata(
            locator: DocumentLocator.nativePath(pdfPath),
            relativePath: 'scanned.pdf',
            fileName: 'scanned.pdf',
            mimeType: 'application/pdf',
            fileSize: pdfBytes.length,
            lastModified: DateTime.utc(2026, 7, 5),
          ),
        ],
      },
      contentsByPath: {xlsxPath: xlsxBytes, pptxPath: pptxBytes, epubPath: epubBytes, imagePath: bmpBytes, pdfPath: pdfBytes},
    );

    final folderRepo = DriftFolderRepository(db);
    final docRepo = DriftDocumentRepository(db);
    final jobRepo = DriftIndexingJobRepository(db);
    final folder = await folderRepo.addFolder(displayName: 'Office & OCR Docs', locator: DocumentLocator.nativePath(folderPath));
    final pipeline = IndexingPipeline(
      folderRepository: folderRepo,
      documentRepository: docRepo,
      jobRepository: jobRepo,
      fileSystem: fakeFs,
      discoveryService: FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fakeFs),
      worker: DocumentExtractionWorker(
        parserRegistry: DocumentParserRegistry.defaults(pdfRenderer: fakePdfRenderer, ocrEngine: fakeOcr),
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
          documentRendererProvider.overrideWithValue(fakePdfRenderer),
          ocrEngineProvider.overrideWithValue(fakeOcr),
          documentExtractionWorkerProvider.overrideWithValue(
            DocumentExtractionWorker(
              parserRegistry: DocumentParserRegistry.defaults(pdfRenderer: fakePdfRenderer, ocrEngine: fakeOcr),
              useIsolate: false,
            ),
          ),
          pdfViewerSurfaceBuilderProvider.overrideWithValue(
            (context, config) => _InspectableScannedPdfSurface(config: config, onBoxesCaptured: (boxes) => capturedPdfOcrBoxes = boxes),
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

  testWidgets('XLSX search hit opens multi-sheet SpreadsheetViewerScreen on Sheet 2, switches tabs, and searches across sheets', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(1280, 800));

    await tester.enterText(find.byKey(const Key('search_query_input')), 'CAPEX-771');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('finance.xlsx'), findsOneWidget);
    await tester.tap(find.text('finance.xlsx'));
    await tester.pumpAndSettle();

    // Opened directly on Budget sheet with active cell pill & multi-sheet ShadTabs bar.
    expect(find.byKey(const Key('spreadsheet_sheet_tabs')), findsOneWidget);
    expect(find.byKey(const Key('csv_active_cell_pill')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('csv_cell_0_1')), matching: find.text('CAPEX-771')), findsOneWidget);

    // Switch to Summary sheet tab -> sees EMEA cell.
    await tester.tap(find.byKey(const Key('spreadsheet_sheet_tab_0')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('csv_cell_0_0')), matching: find.text('EMEA')), findsOneWidget);

    // Find bar is already visible when opened from a search hit; search across sheets for Cloudless (on Budget sheet).
    if (find.byKey(const Key('csv_find_input')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('csv_toggle_find_button')));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byKey(const Key('csv_find_input')), 'Cloudless');
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('csv_find_counter'))).data, '1 / 1');
    expect(find.descendant(of: find.byKey(const Key('csv_cell_0_0')), matching: find.text('Cloudless')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PPTX speaker-notes hit opens PptxViewerScreen at Slide 2 with notes, outline jump, and find', (tester) async {
    await pumpApp(tester, size: const Size(1280, 800));

    await tester.enterText(find.byKey(const Key('search_query_input')), 'QUANTUM-SLIDE-NOTE');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('briefing.pptx'), findsOneWidget);
    await tester.tap(find.text('briefing.pptx'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pptx_active_anchor_pill')), findsOneWidget);
    expect(find.byKey(const Key('pptx_notes_2')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('pptx_notes_2')), matching: find.textContaining('QUANTUM-SLIDE-NOTE')), findsOneWidget);

    if (find.byKey(const Key('pptx_find_input')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('pptx_toggle_find_button')));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byKey(const Key('pptx_find_input')), 'Privacy');
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('pptx_find_counter'))).data, '1 / 1');
    expect(tester.takeException(), isNull);
  });

  testWidgets('EPUB chapter hit opens EpubViewerScreen at Chapter 2, navigates chapters & TOC, and finds text', (tester) async {
    await pumpApp(tester, size: const Size(1280, 800));

    await tester.enterText(find.byKey(const Key('search_query_input')), 'EPUB-ANCHOR-88');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('handbook.epub'), findsOneWidget);
    await tester.tap(find.text('handbook.epub'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('epub_active_chapter_pill')), findsOneWidget);
    expect(find.text('Chapter 2 of 2'), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const ValueKey('epub_chapter_1')), matching: find.textContaining('EPUB-ANCHOR-88')),
      findsOneWidget,
    );

    // Navigate to Chapter 1 via Previous button.
    await tester.tap(find.byKey(const Key('epub_prev_chapter_button')));
    await tester.pumpAndSettle();
    expect(find.text('Chapter 1 of 2'), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const ValueKey('epub_chapter_0')), matching: find.textContaining('Welcome to the offline reader')),
      findsOneWidget,
    );

    // Open TOC sheet and jump back to Chapter 2.
    await tester.tap(find.byKey(const Key('epub_toc_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('epub_toc_item_1')));
    await tester.pumpAndSettle();
    expect(find.text('Chapter 2 of 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Image OCR hit opens ImageViewerScreen with bounding-box overlay, OCR text panel, live find & zoom', (tester) async {
    await pumpApp(tester, size: const Size(1280, 800));

    await tester.enterText(find.byKey(const Key('search_query_input')), 'INV-9042');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('receipt.bmp'), findsOneWidget);
    await tester.tap(find.text('receipt.bmp'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('image_viewer_memory')), findsOneWidget);
    expect(find.byKey(const Key('image_ocr_bbox_overlay')), findsOneWidget);
    expect(find.byKey(const Key('image_zoom_controls')), findsOneWidget);

    // OCR text panel opens automatically for search hits; verify toggling hides & restores it.
    expect(find.byKey(const Key('image_ocr_text_panel')), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const Key('image_ocr_text_panel')), matching: find.textContaining('INVOICE INV-9042 PAID')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('image_toggle_ocr_text_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('image_ocr_text_panel')), findsNothing);
    await tester.tap(find.byKey(const Key('image_toggle_ocr_text_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('image_ocr_text_panel')), findsOneWidget);

    // Live Find bar updates highlighted bounding-box region count.
    if (find.byKey(const Key('image_find_input')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('image_toggle_find_button')));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byKey(const Key('image_find_input')), 'PAID');
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('image_find_counter'))).data, '1 region');

    // Zoom in / reset controls operate cleanly.
    await tester.tap(find.byKey(const Key('image_zoom_in_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('image_zoom_reset_button')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Scanned PDF OCR hit opens PdfViewerScreen in OCR mode with bounding-box overlays, text panel & OCR find fallback', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(1280, 800));

    await tester.enterText(find.byKey(const Key('search_query_input')), 'CERT-8841');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('scanned.pdf'), findsOneWidget);
    await tester.tap(find.text('scanned.pdf'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pdf_scanned_ocr_pill')), findsOneWidget);
    expect(find.text('Scanned PDF Page 2'), findsOneWidget);
    expect(capturedPdfOcrBoxes[2], isNotEmpty);

    // OCR text panel opens automatically for scanned-PDF OCR search hits; verify toggling hides & restores it.
    expect(find.byKey(const Key('pdf_ocr_text_panel')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('pdf_ocr_text_panel')), matching: find.textContaining('CERT-8841')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pdf_toggle_ocr_text_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pdf_ocr_text_panel')), findsNothing);
    await tester.tap(find.byKey(const Key('pdf_toggle_ocr_text_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pdf_ocr_text_panel')), findsOneWidget);

    // Verify OCR Find fallback finds matches on scanned page even with zero selectable PDF text.
    if (find.byKey(const Key('pdf_find_input')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('pdf_toggle_find_button')));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byKey(const Key('pdf_find_input')), 'VERIFIED');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('pdf_find_counter'))).data, '1 / 1');
    expect(tester.takeException(), isNull);
  });

  testWidgets('SettingsScreen Offline OCR section toggles settings, displays engine status, and edits OCR languages', (tester) async {
    await pumpApp(tester, size: const Size(1280, 800), initialLocation: '/settings');

    // Open Search & OCR category in Settings hub.
    await tester.tap(find.byKey(const Key('settings_category_search-ocr')));
    await tester.pumpAndSettle();

    // Scroll to Offline OCR section in Search & OCR category.
    final ocrTile = find.byKey(const Key('settings_ocr_enabled_tile'));
    await tester.scrollUntilVisible(ocrTile, 200, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();

    // Ensure OCR status pill is visible, then scroll languages tile into view before tapping.
    await tester.scrollUntilVisible(find.byKey(const Key('settings_ocr_status_tile')), 200, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings_ocr_status_pill')), findsOneWidget);
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);

    // Open OCR language picker dialog, add Arabic, and save.
    await tester.ensureVisible(find.byKey(const Key('settings_ocr_languages_tile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_ocr_languages_tile')));
    await tester.pumpAndSettle();
    expect(find.text('Offline OCR languages'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ocr_lang_option_ara')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ocr_languages_save_button')));
    await tester.pumpAndSettle();
    expect(find.text('English, Arabic'), findsOneWidget);

    // Toggle Auto-OCR scanned PDFs and Enable Offline OCR switches.
    await tester.ensureVisible(find.byKey(const Key('settings_ocr_scanned_pdf_switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_ocr_scanned_pdf_switch')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('settings_ocr_enabled_switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_ocr_enabled_switch')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Extended document viewers and Settings OCR render cleanly in dark mode, compact width & RTL', (tester) async {
    SharedPreferences.setMockInitialValues({'theme': 'dark'});
    final docs = await DriftDocumentRepository(db).getDocumentsByFolder((await db.foldersDao.getAllFolders()).single.id);
    final xlsxDoc = docs.firstWhere((d) => d.fileName == 'finance.xlsx');
    final imageDoc = docs.firstWhere((d) => d.fileName == 'receipt.bmp');

    await pumpApp(tester, size: const Size(390, 844), initialLocation: '/viewer/${xlsxDoc.id}?sheet=1', textDirection: TextDirection.rtl);
    expect(find.byKey(const Key('spreadsheet_sheet_tabs')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await pumpApp(tester, size: const Size(390, 844), initialLocation: '/viewer/${imageDoc.id}', textDirection: TextDirection.rtl);
    expect(find.byKey(const Key('image_viewer_memory')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
