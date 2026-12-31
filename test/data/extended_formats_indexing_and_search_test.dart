import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/search/search.dart';
import 'package:path/path.dart' as p;

import '../helpers/pdf_docx_fixture_builders.dart';
import '../helpers/office_epub_fixture_builders.dart';

void main() {
  group('End-to-end indexing, structure-aware chunking & FTS5 anchor refinement', () {
    late FolioDatabase db;
    late DriftFolderRepository folderRepo;
    late DriftDocumentRepository documentRepo;
    late DriftIndexingJobRepository jobRepo;
    late Directory tempDir;
    late DesktopFileSystemAdapter desktopFs;
    late FolderDiscoveryService discovery;
    late FakeOcrEngine fakeOcr;
    late FakeScannedPdfRenderer fakePdfRenderer;
    late IndexingPipeline pipeline;
    late FtsKeywordSearchEngine searchEngine;

    setUp(() async {
      db = FolioDatabase.inMemory();
      folderRepo = DriftFolderRepository(db);
      documentRepo = DriftDocumentRepository(db);
      jobRepo = DriftIndexingJobRepository(db);
      tempDir = await Directory.systemTemp.createTemp('folio_formats_e2e_');
      desktopFs = const DesktopFileSystemAdapter();
      discovery = FolderDiscoveryService(folderRepository: folderRepo, documentRepository: documentRepo, fileSystem: desktopFs);
      fakeOcr = FakeOcrEngine(
        onRecognize: (input, languages) async {
          if (input.sourceName.contains('scanned_packet.pdf')) {
            return OcrResult(
              fullText: 'SCANNED CERTIFICATE CERT-8841 VERIFIED',
              blocks: const [
                OcrTextBlock(
                  text: 'SCANNED CERTIFICATE CERT-8841 VERIFIED',
                  boundingBox: OcrBoundingBox(x: 0.12, y: 0.30, width: 0.72, height: 0.10),
                  confidence: 0.93,
                  words: [
                    OcrWordBox(text: 'SCANNED', boundingBox: OcrBoundingBox(x: 0.12, y: 0.30, width: 0.18, height: 0.10)),
                    OcrWordBox(text: 'CERTIFICATE', boundingBox: OcrBoundingBox(x: 0.32, y: 0.30, width: 0.22, height: 0.10)),
                    OcrWordBox(text: 'CERT-8841', boundingBox: OcrBoundingBox(x: 0.56, y: 0.30, width: 0.16, height: 0.10)),
                    OcrWordBox(text: 'VERIFIED', boundingBox: OcrBoundingBox(x: 0.74, y: 0.30, width: 0.10, height: 0.10)),
                  ],
                ),
              ],
              imageWidth: 800,
              imageHeight: 1000,
              languageCode: languages.join('+'),
              engineName: 'Fake Offline OCR',
            );
          }
          return OcrResult(
            fullText: 'INVOICE INV-9042 TOTAL DUE',
            blocks: const [
              OcrTextBlock(
                text: 'INVOICE INV-9042 TOTAL DUE',
                boundingBox: OcrBoundingBox(x: 0.08, y: 0.18, width: 0.78, height: 0.14),
                confidence: 0.95,
                words: [
                  OcrWordBox(text: 'INVOICE', boundingBox: OcrBoundingBox(x: 0.08, y: 0.18, width: 0.18, height: 0.14)),
                  OcrWordBox(text: 'INV-9042', boundingBox: OcrBoundingBox(x: 0.28, y: 0.18, width: 0.24, height: 0.14)),
                  OcrWordBox(text: 'TOTAL', boundingBox: OcrBoundingBox(x: 0.54, y: 0.18, width: 0.16, height: 0.14)),
                  OcrWordBox(text: 'DUE', boundingBox: OcrBoundingBox(x: 0.72, y: 0.18, width: 0.14, height: 0.14)),
                ],
              ),
            ],
            imageWidth: input.width ?? 600,
            imageHeight: input.height ?? 300,
            languageCode: languages.join('+'),
            engineName: 'Fake Offline OCR',
          );
        },
      );
      fakePdfRenderer = FakeScannedPdfRenderer(
        pageTexts: const ['Cover sheet selectable summary for quarterly packet.', ''],
        title: 'Scanned Packet',
      );
      pipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: documentRepo,
        jobRepository: jobRepo,
        fileSystem: desktopFs,
        discoveryService: discovery,
        worker: DocumentExtractionWorker(
          parserRegistry: DocumentParserRegistry.defaults(
            pdfRenderer: fakePdfRenderer,
            ocrEngine: fakeOcr,
            ocrConfig: const OcrConfig(enabled: true, autoOcrScannedPdfs: true),
          ),
          useIsolate: true,
        ),
        maxConcurrency: 2,
      );
      searchEngine = FtsKeywordSearchEngine(chunksDao: db.chunksDao);
    });

    tearDown(() async {
      await pipeline.dispose();
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('indexes XLSX, PPTX, EPUB, OCR images, and scanned PDFs with exact source anchors & filters', () async {
      // 1. Write extended-format fixtures into tempDir.
      await File(p.join(tempDir.path, 'finance.xlsx')).writeAsBytes(
        Phase4FixtureBuilders.buildXlsx(
          title: 'Finance Workbook',
          sheets: const [
            XlsxFixtureSheet(
              name: 'Summary',
              rows: [
                [XlsxFixtureCell.shared('A1', 'Region'), XlsxFixtureCell.shared('B1', 'Revenue')],
                [XlsxFixtureCell.shared('A2', 'EMEA'), XlsxFixtureCell.num('B2', 42000)],
              ],
            ),
            XlsxFixtureSheet(
              name: 'Budget',
              rows: [
                [XlsxFixtureCell.shared('A1', 'CostCenter'), XlsxFixtureCell.shared('B1', 'AccountCode')],
                [XlsxFixtureCell.shared('A2', 'Storage'), XlsxFixtureCell.shared('B2', 'CAPEX-771')],
              ],
            ),
          ],
        ),
      );

      await File(p.join(tempDir.path, 'briefing.pptx')).writeAsBytes(
        Phase4FixtureBuilders.buildPptx(
          title: 'Security Briefing',
          slides: const [
            PptxFixtureSlide(
              title: 'Zero Cloud Architecture',
              bodyItems: [(text: 'All documents stay local on device.', isBullet: true, level: 0)],
            ),
            PptxFixtureSlide(
              title: 'OCR Deployment',
              bodyItems: [(text: 'Offline engines run in background isolates.', isBullet: true, level: 0)],
              notes: ['Presenter reminder: mention QUANTUM-SLIDE-NOTE during Q&A.'],
            ),
          ],
        ),
      );

      await File(p.join(tempDir.path, 'guide.epub')).writeAsBytes(
        Phase4FixtureBuilders.buildEpub(
          title: 'Field Guide',
          chapters: const [
            EpubFixtureChapter(
              fileName: 'c1.xhtml',
              title: 'Getting Started',
              bodyHtml: '<h1>Getting Started</h1><p>Initial setup takes seconds offline.</p>',
            ),
            EpubFixtureChapter(
              fileName: 'c2.xhtml',
              title: 'Deep Retrieval',
              bodyHtml: '<h1>Deep Retrieval</h1><p>Anchor refinement locates token EPUB-ANCHOR-88 accurately.</p>',
            ),
          ],
        ),
      );

      await File(p.join(tempDir.path, 'receipt.bmp')).writeAsBytes(Phase4FixtureBuilders.buildTextBmp('INVOICE INV-9042'));

      await File(
        p.join(tempDir.path, 'scanned_packet.pdf'),
      ).writeAsBytes(Phase3FixtureBuilders.buildPdf(pageTexts: const ['Cover sheet selectable summary for quarterly packet.', '']));

      final folder = await folderRepo.addFolder(displayName: 'Extended Formats Library', locator: DocumentLocator.nativePath(tempDir.path));
      final job = await pipeline.indexFolder(folder.id);

      expect(job, isNotNull);
      expect(job!.status, IndexingJobStatus.completed);
      expect(job.failedFiles, 0);

      final docs = await documentRepo.getDocumentsByFolder(folder.id);
      expect(docs, hasLength(5));
      for (final doc in docs) {
        expect(doc.extractionStatus, ExtractionStatus.indexed, reason: '${doc.fileName} error: ${doc.errorMessage}');
      }

      // Verify XLSX sheet boundary isolation and sheet/row/col anchor refinement.
      final xlsxSearch = await searchEngine.search(
        const SearchQuery(
          rawText: 'CAPEX-771',
          filter: SearchFilter(fileTypes: {'xlsx'}),
        ),
      );
      expect(xlsxSearch.hits, hasLength(1));
      final xlsxAnchor = xlsxSearch.hits.single.anchor;
      expect(xlsxAnchor.sheetIndex, 1);
      expect(xlsxAnchor.sheetName, 'Budget');
      expect(xlsxAnchor.rowStart, 0);
      expect(xlsxAnchor.columnIndex, 1);
      expect(xlsxAnchor.displayLabel, contains('Budget'));
      expect(xlsxAnchor.displayLabel, contains('Col B'));

      // Verify PPTX speaker-notes isolation & anchor label.
      final pptxSearch = await searchEngine.search(
        const SearchQuery(
          rawText: 'QUANTUM-SLIDE-NOTE',
          filter: SearchFilter(fileTypes: {'pptx'}),
        ),
      );
      expect(pptxSearch.hits, hasLength(1));
      final pptxAnchor = pptxSearch.hits.single.anchor;
      expect(pptxAnchor.slideNumber, 2);
      expect(pptxAnchor.slideSection, 'notes');
      expect(pptxAnchor.displayLabel, 'Slide 2 · Notes');

      // Verify EPUB chapter anchor & filter.
      final epubSearch = await searchEngine.search(
        const SearchQuery(
          rawText: 'EPUB-ANCHOR-88',
          filter: SearchFilter(fileTypes: {'epub'}),
        ),
      );
      expect(epubSearch.hits, hasLength(1));
      final epubAnchor = epubSearch.hits.single.anchor;
      expect(epubAnchor.chapterIndex, 1);
      expect(epubAnchor.chapterTitle, 'Deep Retrieval');
      expect(epubAnchor.displayLabel, contains('Ch. 2'));

      // Verify Image OCR word pinpoint bounding box + image filter alias.
      final imgSearch = await searchEngine.search(
        const SearchQuery(
          rawText: 'INV-9042',
          filter: SearchFilter(fileTypes: {'image'}),
        ),
      );
      expect(imgSearch.hits, hasLength(1));
      final imgAnchor = imgSearch.hits.single.anchor;
      expect(imgAnchor.isOcr, isTrue);
      expect(imgAnchor.ocrBbox, isNotNull);
      expect(imgAnchor.ocrHighlightBoxes, hasLength(1));
      expect(imgAnchor.ocrHighlightBoxes.single.x, closeTo(0.28, 0.001));
      expect(imgAnchor.ocrHighlightBoxes.single.width, closeTo(0.24, 0.001));

      // Verify Scanned PDF Page 2 OCR pinpoint bounding box & Page 2 anchor.
      final pdfOcrSearch = await searchEngine.search(
        const SearchQuery(
          rawText: 'CERT-8841',
          filter: SearchFilter(fileTypes: {'pdf'}),
        ),
      );
      expect(pdfOcrSearch.hits, hasLength(1));
      final pdfOcrAnchor = pdfOcrSearch.hits.single.anchor;
      expect(pdfOcrAnchor.pageNumber, 2);
      expect(pdfOcrAnchor.isOcr, isTrue);
      expect(pdfOcrAnchor.ocrHighlightBoxes, hasLength(1));
      expect(pdfOcrAnchor.ocrHighlightBoxes.single.x, closeTo(0.56, 0.001));
      expect(pdfOcrAnchor.displayLabel, 'Page 2 · OCR');
    });

    test('records skipped status cleanly for images when offline OCR is disabled in config', () async {
      await File(p.join(tempDir.path, 'disabled_scan.bmp')).writeAsBytes(Phase4FixtureBuilders.buildTextBmp('SKIP ME'));

      final disabledPipeline = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: documentRepo,
        jobRepository: jobRepo,
        fileSystem: desktopFs,
        discoveryService: discovery,
        worker: DocumentExtractionWorker(
          parserRegistry: DocumentParserRegistry.defaults(
            pdfRenderer: fakePdfRenderer,
            ocrEngine: fakeOcr,
            ocrConfig: const OcrConfig(enabled: false),
          ),
          useIsolate: false,
        ),
      );
      addTearDown(disabledPipeline.dispose);

      final folder = await folderRepo.addFolder(displayName: 'Disabled OCR', locator: DocumentLocator.nativePath(tempDir.path));
      final job = await disabledPipeline.indexFolder(folder.id);
      expect(job, isNotNull);
      expect(job!.status, IndexingJobStatus.completed);
      expect(job.failedFiles, 0);

      final docs = await documentRepo.getDocumentsByFolder(folder.id);
      expect(docs.single.extractionStatus, ExtractionStatus.skipped);
      expect(docs.single.errorMessage, contains('Offline OCR is disabled'));
    });
  });
}
