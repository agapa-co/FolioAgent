import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/data/database/folio_database.dart';
import 'package:folio_agent/data/repositories/drift_document_repository.dart';
import 'package:folio_agent/data/repositories/drift_folder_repository.dart';
import 'package:folio_agent/data/repositories/drift_indexing_job_repository.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/services/indexing/indexing.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:path/path.dart' as p;

import '../helpers/pdf_docx_fixture_builders.dart';
import '../helpers/office_epub_fixture_builders.dart';

/// Creates a synthetic white BGRA bitmap with dark filled rectangles painted at
/// normalized `[left, top, right, bottom]` regions to simulate text & embedded pictures.
RenderedPageBitmap _buildSyntheticPageBitmap({
  required int pageNumber,
  int width = 200,
  int height = 280,
  List<RenderedTextRect> darkRects = const [],
}) {
  final pixels = Uint8List(width * height * 4)..fillRange(0, width * height * 4, 0xFF);
  for (final r in darkRects) {
    final x0 = (r.left * width).floor().clamp(0, width);
    final y0 = (r.top * height).floor().clamp(0, height);
    final x1 = (r.right * width).ceil().clamp(0, width);
    final y1 = (r.bottom * height).ceil().clamp(0, height);
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        final idx = (y * width + x) * 4;
        pixels[idx] = 20;
        pixels[idx + 1] = 20;
        pixels[idx + 2] = 20;
        pixels[idx + 3] = 255;
      }
    }
  }
  return RenderedPageBitmap(pageNumber: pageNumber, width: width, height: height, bgraPixels: pixels);
}

class _MixedPdfRenderer implements IDocumentRenderer {
  final List<RenderedPageTextLayout> layouts;
  final Map<int, RenderedPageBitmap> bitmaps;
  final List<int> renderedPages = [];

  _MixedPdfRenderer({required this.layouts, required this.bitmaps});

  @override
  String get engineName => 'FakeMixedPdfRenderer';

  @override
  bool supportsFormat({required String fileName, required String mimeType}) => fileName.toLowerCase().endsWith('.pdf');

  @override
  Future<IDocumentRenderSession> openPdfBytes({required Uint8List bytes, required String sourceName, String? password}) async =>
      _MixedPdfSession(layouts: layouts, bitmaps: bitmaps, renderedPages: renderedPages);

  @override
  Future<IDocumentRenderSession> openPdfFile({required String filePath, String? password}) async =>
      _MixedPdfSession(layouts: layouts, bitmaps: bitmaps, renderedPages: renderedPages);
}

class _MixedPdfSession implements IDocumentRenderSession {
  final List<RenderedPageTextLayout> layouts;
  final Map<int, RenderedPageBitmap> bitmaps;
  final List<int> renderedPages;

  _MixedPdfSession({required this.layouts, required this.bitmaps, required this.renderedPages});

  @override
  RenderedDocumentMetadata get metadata => RenderedDocumentMetadata(pageCount: layouts.length, title: 'Mixed Content PDF');

  @override
  Future<RenderedPageSize> getPageSize(int pageNumber) async => RenderedPageSize(pageNumber: pageNumber, width: 612, height: 792);

  @override
  Future<String> extractPageText(int pageNumber) async => layouts[pageNumber - 1].fullText;

  @override
  Future<RenderedPageTextLayout> extractPageTextLayout(int pageNumber) async => layouts[pageNumber - 1];

  @override
  Future<RenderedPageBitmap> renderPage(int pageNumber, {double scale = 1.5}) async {
    renderedPages.add(pageNumber);
    return bitmaps[pageNumber] ?? _buildSyntheticPageBitmap(pageNumber: pageNumber);
  }

  @override
  Future<List<RenderedTextMatch>> searchText(String query, {bool caseSensitive = false}) async => const [];

  @override
  Future<void> dispose() async {}
}

Uint8List _zipEntries(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  group('PDF mixed text + embedded image OCR & unlimited pages', () {
    test('extracts BOTH native selectable text and embedded image OCR on the same page without duplicating text', () async {
      // Page 1: Pure text (only ink inside native text rect) -> 0 OCR calls.
      const p1TextRect = RenderedTextRect(left: 0.08, top: 0.08, right: 0.90, bottom: 0.22);
      // Page 2: Mixed page — native prose at top + embedded chart/diagram at bottom half.
      const p2TextRect = RenderedTextRect(left: 0.08, top: 0.06, right: 0.90, bottom: 0.24);
      const p2ImageRect = RenderedTextRect(left: 0.12, top: 0.42, right: 0.88, bottom: 0.82);
      // Page 3: Scanned page with a long 38-char header (> 20 chars!) + full-page scan image.
      const p3HeaderRect = RenderedTextRect(left: 0.08, top: 0.03, right: 0.85, bottom: 0.07);
      const p3ScanRect = RenderedTextRect(left: 0.08, top: 0.16, right: 0.92, bottom: 0.90);

      final renderer = _MixedPdfRenderer(
        layouts: const [
          RenderedPageTextLayout(fullText: 'Pure selectable prose paragraph with no pictures on page one.', textRects: [p1TextRect]),
          RenderedPageTextLayout(
            fullText: 'Quarterly Architecture Overview — see figure below for latency metrics.',
            textRects: [p2TextRect],
          ),
          RenderedPageTextLayout(fullText: 'Confidential Scanned Exhibit — Page 3 of 3', textRects: [p3HeaderRect]),
        ],
        bitmaps: {
          1: _buildSyntheticPageBitmap(pageNumber: 1, darkRects: const [p1TextRect]),
          2: _buildSyntheticPageBitmap(pageNumber: 2, darkRects: const [p2TextRect, p2ImageRect]),
          3: _buildSyntheticPageBitmap(pageNumber: 3, darkRects: const [p3HeaderRect, p3ScanRect]),
        },
      );

      final ocrEngine = FakeOcrEngine(
        onRecognize: (input, _) async {
          if (input.sourceName.contains('#page=2')) {
            return const OcrResult(
              fullText: 'Latency P99: 14ms ONNX',
              blocks: [
                // Duplicate native text should be filtered; genuine diagram text kept!
                OcrTextBlock(
                  text: 'Quarterly Architecture Overview — see figure below for latency metrics.',
                  boundingBox: OcrBoundingBox(x: 0.0, y: 0.0, width: 1.0, height: 0.1),
                ),
                OcrTextBlock(text: 'Latency P99: 14ms ONNX', boundingBox: OcrBoundingBox(x: 0.1, y: 0.3, width: 0.8, height: 0.2)),
              ],
              imageWidth: 200,
              imageHeight: 200,
              languageCode: 'eng',
              engineName: 'FakeOCR',
            );
          }
          return const OcrResult(
            fullText: 'Signed Contract Clause 42B',
            blocks: [
              OcrTextBlock(text: 'Signed Contract Clause 42B', boundingBox: OcrBoundingBox(x: 0.1, y: 0.2, width: 0.8, height: 0.2)),
            ],
            imageWidth: 200,
            imageHeight: 280,
            languageCode: 'eng',
            engineName: 'FakeOCR',
          );
        },
      );

      final parser = PdfDocumentParser(
        renderer: renderer,
        ocrEngine: ocrEngine,
        ocrConfig: const OcrConfig(enabled: true, autoOcrScannedPdfs: true, ocrEmbeddedImages: true),
      );

      final doc = await parser.parse(
        DocumentParseInput(
          fileName: 'mixed_report.pdf',
          mimeType: 'application/pdf',
          bytes: Phase3FixtureBuilders.buildPdf(pageTexts: const ['p1', 'p2', 'p3']),
          locator: '/docs/mixed_report.pdf',
        ),
      );

      // Page 1 pure text -> 0 OCR calls for page 1.
      expect(ocrEngine.recognizedInputs.any((i) => i.sourceName.contains('#page=1')), isFalse);
      // Pages 2 & 3 -> BOTH native text and image OCR blocks exist!
      expect(doc.metadata['mixedOcrPages'], [2, 3]);
      expect(
        doc.blocks.any((b) => b.pageNumber == 2 && b.locationMetadata['isOcr'] != true && b.text.contains('Quarterly Architecture')),
        isTrue,
      );
      expect(
        doc.blocks.any((b) => b.pageNumber == 2 && b.locationMetadata['isOcr'] == true && b.text.contains('Latency P99: 14ms ONNX')),
        isTrue,
      );
      // Duplicate native text was filtered out of OCR blocks on page 2.
      expect(doc.blocks.where((b) => b.pageNumber == 2 && b.text.contains('Quarterly Architecture Overview')).length, equals(1));
      // Page 3 kept its 38-char header AND OCR'd the scanned body!
      expect(doc.blocks.any((b) => b.pageNumber == 3 && b.text.contains('Confidential Scanned Exhibit')), isTrue);
      expect(
        doc.blocks.any((b) => b.pageNumber == 3 && b.locationMetadata['isOcr'] == true && b.text.contains('Signed Contract Clause 42B')),
        isTrue,
      );

      // Remapped bounding box on page 2 lies inside the bottom image region (y >= 0.40).
      final p2OcrBlock = doc.blocks.firstWhere((b) => b.pageNumber == 2 && b.locationMetadata['isOcr'] == true);
      final bbox = OcrBoundingBox.fromJson(p2OcrBlock.locationMetadata['ocrBbox'])!;
      expect(bbox.y, greaterThan(0.40));
    });

    test('never skips pages on large scanned PDFs when maxScannedPdfPages is 0 (default unlimited)', () async {
      const pageCount = 160;
      final renderer = _MixedPdfRenderer(
        layouts: List.generate(pageCount, (_) => const RenderedPageTextLayout(fullText: '')),
        bitmaps: const {},
      );
      final ocrEngine = FakeOcrEngine(
        onRecognize: (input, _) async => OcrResult(
          fullText: 'Scanned text for ${input.sourceName}',
          blocks: [
            OcrTextBlock(
              text: 'Scanned text for ${input.sourceName}',
              boundingBox: const OcrBoundingBox(x: 0.1, y: 0.1, width: 0.8, height: 0.1),
            ),
          ],
          imageWidth: 100,
          imageHeight: 100,
          languageCode: 'eng',
          engineName: 'FakeOCR',
        ),
      );

      final parser = PdfDocumentParser(renderer: renderer, ocrEngine: ocrEngine, ocrConfig: const OcrConfig());
      final doc = await parser.parse(
        DocumentParseInput(
          fileName: 'big_scan.pdf',
          mimeType: 'application/pdf',
          bytes: Phase3FixtureBuilders.buildPdf(pageTexts: const ['']),
          locator: '/docs/big_scan.pdf',
        ),
      );

      expect((doc.metadata['ocrPages'] as List).length, pageCount);
      expect(doc.blocks.last.pageNumber, pageCount);
    });
  });

  group('DOCX, PPTX, XLSX, and EPUB complete text + embedded image OCR enrichment', () {
    test('DOCX extracts paragraphs, text boxes, headers, footnotes, comments, alt-text, and deduplicated embedded images', () async {
      final bmp1 = Phase4FixtureBuilders.buildTextBmp('DIAGRAM ONE');
      final bmp2 = Phase4FixtureBuilders.buildTextBmp('DIAGRAM TWO');

      final docxBytes = _zipEntries({
        'word/document.xml': utf8.encode('''
<?xml version="1.0" encoding="UTF-8"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
            xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
            xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"
            xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing">
  <w:body>
    <w:p><w:r><w:t>Primary contract body text.</w:t></w:r></w:p>
    <w:p>
      <w:r>
        <w:drawing>
          <wp:docPr id="1" name="Diagram" descr="System Flow Alt Text"/>
          <a:blip r:embed="rIdImg1"/>
          <w:txbxContent><w:p><w:r><w:t>Callout inside text box</w:t></w:r></w:p></w:txbxContent>
        </w:drawing>
      </w:r>
    </w:p>
    <w:p>
      <w:r><w:drawing><a:blip r:embed="rIdImg1Dup"/></w:drawing></w:r>
      <w:r><w:drawing><a:blip r:embed="rIdImg2"/></w:drawing></w:r>
    </w:p>
  </w:body>
</w:document>'''),
        'word/_rels/document.xml.rels': utf8.encode('''
<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rIdImg1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/image1.bmp"/>
  <Relationship Id="rIdImg1Dup" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/image1_copy.bmp"/>
  <Relationship Id="rIdImg2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/image2.bmp"/>
</Relationships>'''),
        'word/header1.xml': utf8.encode(
          '<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:p><w:r><w:t>Acme Legal Header</w:t></w:r></w:p></w:hdr>',
        ),
        'word/footnotes.xml': utf8.encode(
          '<w:footnotes xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:footnote><w:p><w:r><w:t>Footnote citation 99</w:t></w:r></w:p></w:footnote></w:footnotes>',
        ),
        'word/comments.xml': utf8.encode(
          '<w:comments xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:comment><w:p><w:r><w:t>Reviewer note: verify totals</w:t></w:r></w:p></w:comment></w:comments>',
        ),
        'word/media/image1.bmp': bmp1,
        'word/media/image1_copy.bmp': bmp1, // Identical SHA-256 -> deduplicated!
        'word/media/image2.bmp': bmp2,
      });

      final model = DocxDocumentParser.parseDocumentModel(docxBytes, locator: '/docs/spec.docx');
      expect(model.rawText, contains('Primary contract body text.'));
      expect(model.rawText, contains('Callout inside text box'));
      expect(model.rawText, contains('System Flow Alt Text'));
      expect(model.rawText, contains('Acme Legal Header'));
      expect(model.rawText, contains('Footnote citation 99'));
      expect(model.rawText, contains('Reviewer note: verify totals'));
      expect(model.embeddedImages, hasLength(2));

      // Verify end-to-end DocumentExtractionWorker runs offline OCR on embedded DOCX images!
      final tmpDir = await Directory.systemTemp.createTemp('folio_mixed_docx_');
      addTearDown(() async => tmpDir.delete(recursive: true));
      final docxFile = File(p.join(tmpDir.path, 'spec.docx'));
      await docxFile.writeAsBytes(docxBytes);

      final fakeOcr = FakeOcrEngine(
        onRecognize: (input, _) async => OcrResult(
          fullText: 'OCR_FROM_${p.basename(input.sourceName)}',
          blocks: [
            OcrTextBlock(
              text: 'OCR_FROM_${p.basename(input.sourceName)}',
              boundingBox: const OcrBoundingBox(x: 0.0, y: 0.0, width: 1.0, height: 1.0),
            ),
          ],
          imageWidth: 100,
          imageHeight: 50,
          languageCode: 'eng',
          engineName: 'FakeOCR',
        ),
      );
      final worker = DocumentExtractionWorker(
        parserRegistry: DocumentParserRegistry.defaults(ocrEngine: fakeOcr, ocrConfig: const OcrConfig()),
        useIsolate: false,
      );
      final outcome = await worker.extractDocument(
        document: IndexedDocument(
          id: 'doc-docx-1',
          folderId: 'f1',
          locator: DocumentLocator.nativePath(docxFile.path),
          relativePath: 'spec.docx',
          fileName: 'spec.docx',
          mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
          fileSize: docxBytes.length,
          lastModified: DateTime.now().toUtc(),
        ),
        fileSystem: const DesktopFileSystemAdapter(),
      );

      expect(outcome.kind, DocumentExtractionOutcomeKind.indexed);
      expect(fakeOcr.recognizedInputs, hasLength(2));
      final combinedChunks = outcome.chunks.map((c) => c.extractedText).join('\n');
      expect(combinedChunks, contains('Primary contract body text.'));
      expect(combinedChunks, contains('OCR_FROM_image1.bmp'));
      expect(combinedChunks, contains('OCR_FROM_image2.bmp'));
    });

    test('PPTX, XLSX, and EPUB extract both native text and embedded images for OCR enrichment', () async {
      final bmp = Phase4FixtureBuilders.buildTextBmp('EMBEDDED PIC');

      // 1. PPTX with slide text + chart + embedded picture
      final pptxBytes = _zipEntries({
        'ppt/presentation.xml': utf8.encode(
          '<p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><p:sldIdLst><p:sldId id="256" r:id="rId1"/></p:sldIdLst></p:presentation>',
        ),
        'ppt/_rels/presentation.xml.rels': utf8.encode(
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/></Relationships>',
        ),
        'ppt/slides/slide1.xml': utf8.encode('''
<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <p:cSld><p:spTree>
    <p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>Q4 Deck Title</a:t></a:r></a:p></p:txBody></p:sp>
    <p:pic><p:nvPicPr><p:cNvPr id="2" name="Img" descr="Slide diagram alt"/></p:nvPicPr><p:blipFill><a:blip r:embed="rIdPic1"/></p:blipFill></p:pic>
  </p:spTree></p:cSld>
</p:sld>'''),
        'ppt/slides/_rels/slide1.xml.rels': utf8.encode('''
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rIdPic1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/pic1.bmp"/>
  <Relationship Id="rIdChart1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart" Target="../charts/chart1.xml"/>
</Relationships>'''),
        'ppt/charts/chart1.xml': utf8.encode(
          '<c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><c:title><a:t>Revenue Growth 42%</a:t></c:title></c:chartSpace>',
        ),
        'ppt/media/pic1.bmp': bmp,
      });

      final pptxDoc = const PptxDocumentParser().parse(
        DocumentParseInput(fileName: 'deck.pptx', mimeType: '', bytes: pptxBytes, locator: '/deck.pptx'),
      );
      expect(pptxDoc.rawText, contains('Q4 Deck Title'));
      expect(pptxDoc.rawText, contains('Slide diagram alt'));
      expect(pptxDoc.rawText, contains('Revenue Growth 42%'));
      expect(pptxDoc.embeddedImages, hasLength(1));
      expect(pptxDoc.embeddedImages.single.pageNumber, 1);

      // 2. XLSX with cell + comment + drawing shape + embedded picture
      final xlsxBytes = _zipEntries({
        'xl/workbook.xml': utf8.encode(
          '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sales" sheetId="1" r:id="rId1"/></sheets></workbook>',
        ),
        'xl/_rels/workbook.xml.rels': utf8.encode(
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
        ),
        'xl/worksheets/sheet1.xml': utf8.encode(
          '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>Item</t></is></c></row><row r="2"><c r="A2" t="inlineStr"><is><t>Widget</t></is></c></row></sheetData></worksheet>',
        ),
        'xl/worksheets/_rels/sheet1.xml.rels': utf8.encode('''
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rIdC1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/comments" Target="../comments1.xml"/>
  <Relationship Id="rIdD1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing" Target="../drawings/drawing1.xml"/>
</Relationships>'''),
        'xl/comments1.xml': utf8.encode(
          '<comments xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><commentList><comment ref="A2"><text><t>Discount applied</t></text></comment></commentList></comments>',
        ),
        'xl/drawings/drawing1.xml': utf8.encode('''
<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <xdr:sp><xdr:txBody><a:p><a:r><a:t>Callout Note</a:t></a:r></a:p></xdr:txBody></xdr:sp>
  <xdr:pic><xdr:blipFill><a:blip r:embed="rIdImg1"/></xdr:blipFill></xdr:pic>
</xdr:wsDr>'''),
        'xl/drawings/_rels/drawing1.xml.rels': utf8.encode(
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rIdImg1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/sheet_pic.bmp"/></Relationships>',
        ),
        'xl/media/sheet_pic.bmp': bmp,
      });

      final xlsxDoc = const XlsxDocumentParser().parse(
        DocumentParseInput(fileName: 'sales.xlsx', mimeType: '', bytes: xlsxBytes, locator: '/sales.xlsx'),
      );
      expect(xlsxDoc.rawText, contains('Widget'));
      expect(xlsxDoc.rawText, contains('Discount applied'));
      expect(xlsxDoc.rawText, contains('Callout Note'));
      expect(xlsxDoc.embeddedImages, hasLength(1));
      expect(xlsxDoc.embeddedImages.single.locationMetadata['sheetName'], 'Sales');

      // 3. EPUB with chapter text + <img alt> + embedded image
      final epubBytes = _zipEntries({
        'META-INF/container.xml': utf8.encode(
          '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
        ),
        'OEBPS/content.opf': utf8.encode('''
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Illustrated Guide</dc:title></metadata>
  <manifest>
    <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="img1" href="images/fig1.bmp" media-type="image/bmp"/>
  </manifest>
  <spine><itemref idref="ch1"/></spine>
</package>'''),
        'OEBPS/ch1.xhtml': utf8.encode(
          '<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>Chapter One</h1><p>Book narrative text.</p><img src="images/fig1.bmp" alt="Diagram Caption"/></body></html>',
        ),
        'OEBPS/images/fig1.bmp': bmp,
      });

      final epubDoc = const EpubDocumentParser().parse(
        DocumentParseInput(fileName: 'guide.epub', mimeType: 'application/epub+zip', bytes: epubBytes, locator: '/guide.epub'),
      );
      expect(epubDoc.rawText, contains('Book narrative text.'));
      expect(epubDoc.rawText, contains('Diagram Caption'));
      expect(epubDoc.embeddedImages, hasLength(1));
      expect(epubDoc.embeddedImages.single.locationMetadata['chapterIndex'], 0);
    });
  });

  group('IndexingPipeline requeueSkippedOcrDocuments', () {
    test('requeues previously skipped scanned PDFs and indexes them once OCR becomes available', () async {
      final db = FolioDatabase.inMemory();
      final tmpDir = await Directory.systemTemp.createTemp('folio_requeue_ocr_');
      addTearDown(() async {
        await db.close();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final pdfPath = p.join(tmpDir.path, 'scanned_invoice.pdf');
      await File(pdfPath).writeAsBytes(Phase3FixtureBuilders.buildPdf(pageTexts: const ['']));

      final folderRepo = DriftFolderRepository(db);
      final docRepo = DriftDocumentRepository(db);
      final jobRepo = DriftIndexingJobRepository(db);
      const fs = DesktopFileSystemAdapter();
      final discovery = FolderDiscoveryService(folderRepository: folderRepo, documentRepository: docRepo, fileSystem: fs);

      final folder = await folderRepo.addFolder(displayName: 'Scans', locator: DocumentLocator.nativePath(tmpDir.path));

      // Phase 1: OCR fails/unavailable -> scanned PDF marked skipped.
      final renderer1 = _MixedPdfRenderer(
        layouts: const [RenderedPageTextLayout(fullText: '')],
        bitmaps: const {},
      );
      final failingOcr = FakeOcrEngine(isAvailable: false, onRecognize: (_, _) async => throw const OcrException('No OCR installed'));
      final pipeline1 = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: docRepo,
        jobRepository: jobRepo,
        fileSystem: fs,
        discoveryService: discovery,
        worker: DocumentExtractionWorker(
          parserRegistry: DocumentParserRegistry.defaults(pdfRenderer: renderer1, ocrEngine: failingOcr),
          useIsolate: false,
        ),
      );
      addTearDown(pipeline1.dispose);

      await pipeline1.indexFolder(folder.id);
      var docs = await docRepo.getDocumentsByFolder(folder.id);
      expect(docs.single.extractionStatus, ExtractionStatus.skipped);
      expect(IndexingPipeline.isOcrSkippedDocument(docs.single), isTrue);

      // Phase 2: OCR becomes available -> requeueSkippedOcrDocuments resets it & indexes it cleanly!
      final renderer2 = _MixedPdfRenderer(
        layouts: const [RenderedPageTextLayout(fullText: '')],
        bitmaps: const {},
      );
      final workingOcr = FakeOcrEngine();
      final pipeline2 = IndexingPipeline(
        folderRepository: folderRepo,
        documentRepository: docRepo,
        jobRepository: jobRepo,
        fileSystem: fs,
        discoveryService: discovery,
        worker: DocumentExtractionWorker(
          parserRegistry: DocumentParserRegistry.defaults(pdfRenderer: renderer2, ocrEngine: workingOcr),
          useIsolate: false,
        ),
      );
      addTearDown(pipeline2.dispose);

      final requeued = await pipeline2.requeueSkippedOcrDocuments();
      expect(requeued, 1);
      await pipeline2.indexAllEnabledFolders();

      docs = await docRepo.getDocumentsByFolder(folder.id);
      expect(docs.single.extractionStatus, ExtractionStatus.indexed);
      final chunks = await docRepo.getDocumentChunks(docs.single.id);
      expect(chunks, isNotEmpty);
      expect(chunks.first.extractedText, contains('INV-9042'));
    });
  });
}
