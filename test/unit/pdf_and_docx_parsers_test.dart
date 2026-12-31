import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_document_renderer.dart';
import 'package:folio_agent/services/indexing/structure_aware_chunker.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/runtimes/pdfium_document_renderer.dart';

import '../helpers/pdf_docx_fixture_builders.dart';

class _PasswordLockedPdfRenderer implements IDocumentRenderer {
  @override
  String get engineName => 'FakeLockedPdfRenderer';

  @override
  bool supportsFormat({required String fileName, required String mimeType}) => true;

  @override
  Future<IDocumentRenderSession> openPdfBytes({required Uint8List bytes, required String sourceName, String? password}) {
    throw DocumentParseException('PDF is password-protected and cannot be indexed without unlocking.', locator: sourceName, format: 'pdf');
  }

  @override
  Future<IDocumentRenderSession> openPdfFile({required String filePath, String? password}) {
    throw DocumentParseException('PDF is password-protected and cannot be indexed without unlocking.', locator: filePath, format: 'pdf');
  }
}

void main() {
  group('PdfDocumentParser & PdfiumDocumentRenderer (real PDFium)', () {
    const renderer = PdfiumDocumentRenderer();
    const parser = PdfDocumentParser(renderer: renderer);

    test('extracts multi-page text, metadata, bookmarks, per-page offsets, and empty-text-page OCR flags', () async {
      final pdfBytes = Phase3FixtureBuilders.buildPdf(
        title: 'Offline Search Specification',
        author: 'FolioAgent Engineering',
        subject: 'Architecture & Indexing',
        bookmarks: const [(title: 'Overview', pageNumber: 1), (title: 'Storage Engine', pageNumber: 2)],
        pageTexts: const [
          'Introduction to offline search engines.\nZero cloud calls are made at startup.',
          'SQLite FTS5 indexes every chunk cleanly.\nError code ERR-707 is preserved verbatim.',
          '', // Blank / scanned page with zero selectable text layer (offline OCR hook)
        ],
      );

      final extracted = await parser.parse(
        DocumentParseInput(bytes: pdfBytes, fileName: 'spec.pdf', mimeType: 'application/pdf', locator: '/docs/spec.pdf'),
      );

      expect(extracted.format, 'pdf');
      expect(extracted.title, 'Offline Search Specification');
      expect(extracted.metadata['author'], 'FolioAgent Engineering');
      expect(extracted.metadata['subject'], 'Architecture & Indexing');
      expect(extracted.metadata['pageCount'], 3);
      expect(extracted.metadata['emptyTextPages'], equals([3]));
      expect(extracted.metadata['hasEmptyTextPages'], isTrue);
      expect(extracted.metadata['isScannedOnly'], isFalse);

      expect(extracted.blocks, isNotEmpty);
      final page1Blocks = extracted.blocks.where((b) => b.pageNumber == 1).toList();
      final page2Blocks = extracted.blocks.where((b) => b.pageNumber == 2).toList();
      final page3Blocks = extracted.blocks.where((b) => b.pageNumber == 3).toList();

      expect(page1Blocks, isNotEmpty);
      expect(page2Blocks, isNotEmpty);
      expect(page3Blocks, isEmpty);

      expect(page1Blocks.first.text, contains('offline search engines'));
      expect(page1Blocks.first.heading, 'Overview');
      expect(page2Blocks.first.text, contains('ERR-707'));
      expect(page2Blocks.first.heading, 'Storage Engine');

      // Verify exact rawText offset parity.
      for (final block in extracted.blocks) {
        expect(extracted.rawText.substring(block.startOffset, block.endOffset), block.text);
        expect(block.locationMetadata['pageNumber'], block.pageNumber);
        expect(block.locationMetadata['pageStartOffset'], isA<int>());
        expect(block.locationMetadata['pageEndOffset'], isA<int>());
      }

      // Verify StructureAwareChunker never merges different PDF pages into one chunk.
      const chunker = StructureAwareChunker();
      final chunks = chunker.chunk(documentId: 'pdf-doc-1', document: extracted);
      expect(chunks.map((c) => c.pageNumber).toSet(), equals({1, 2}));
      expect(chunks.where((c) => c.pageNumber == 1).every((c) => !c.extractedText.contains('ERR-707')), isTrue);
      expect(chunks.where((c) => c.pageNumber == 2).any((c) => c.extractedText.contains('ERR-707')), isTrue);
    });

    test('renders page bitmap and finds normalized text match bounding rects via real PDFium', () async {
      final pdfBytes = Phase3FixtureBuilders.buildPdf(
        pageTexts: const ['Alpha telemetry node', 'Second page mentions FolioAgent PDFium bounds cleanly.'],
      );

      final session = await renderer.openPdfBytes(bytes: pdfBytes, sourceName: 'render_test.pdf');
      addTearDown(session.dispose);

      expect(session.metadata.pageCount, 2);
      final size = await session.getPageSize(2);
      expect(size.width, closeTo(612, 1));
      expect(size.height, closeTo(792, 1));

      final bitmap = await session.renderPage(2, scale: 0.5);
      expect(bitmap.width, greaterThan(100));
      expect(bitmap.height, greaterThan(100));
      expect(bitmap.bgraPixels.length, bitmap.width * bitmap.height * 4);

      final matches = await session.searchText('FolioAgent');
      expect(matches, hasLength(1));
      expect(matches.first.pageNumber, 2);
      expect(matches.first.bounds, isNotEmpty);
      final rect = matches.first.bounds.first;
      expect(rect.left, inInclusiveRange(0.0, 1.0));
      expect(rect.right, greaterThan(rect.left));
      expect(rect.top, inInclusiveRange(0.0, 1.0));
      expect(rect.bottom, greaterThan(rect.top));
    });

    test('detects scanned-only PDFs cleanly for offline OCR handoff', () async {
      final scannedPdf = Phase3FixtureBuilders.buildPdf(pageTexts: const ['', '   ']);
      final extracted = await parser.parse(DocumentParseInput(bytes: scannedPdf, fileName: 'scanned.pdf', mimeType: 'application/pdf'));

      expect(extracted.blocks, isEmpty);
      expect(extracted.metadata['pageCount'], 2);
      expect(extracted.metadata['emptyTextPages'], equals([1, 2]));
      expect(extracted.metadata['isScannedOnly'], isTrue);
    });

    test('rejects empty, non-PDF, corrupt, oversized, and password-protected PDFs with DocumentParseException', () async {
      await expectLater(
        () => parser.parse(DocumentParseInput(bytes: Uint8List(0), fileName: 'empty.pdf', mimeType: 'application/pdf')),
        throwsA(isA<DocumentParseException>()),
      );

      await expectLater(
        () => parser.parse(
          DocumentParseInput(bytes: Uint8List.fromList(utf8.encode('not a pdf')), fileName: 'fake.pdf', mimeType: 'application/pdf'),
        ),
        throwsA(isA<DocumentParseException>()),
      );

      await expectLater(
        () => parser.parse(
          DocumentParseInput(
            bytes: Uint8List.fromList(utf8.encode('%PDF-1.7\ncorrupted trailer and broken xref bytes')),
            fileName: 'corrupt.pdf',
            mimeType: 'application/pdf',
          ),
        ),
        throwsA(isA<DocumentParseException>()),
      );

      final validPdf = Phase3FixtureBuilders.buildPdf(pageTexts: const ['Small valid PDF']);
      await expectLater(
        () => parser.parse(DocumentParseInput(bytes: validPdf, fileName: 'huge.pdf', mimeType: 'application/pdf', maxBytes: 32)),
        throwsA(isA<DocumentParseException>()),
      );

      final lockedParser = PdfDocumentParser(renderer: _PasswordLockedPdfRenderer());
      await expectLater(
        () => lockedParser.parse(DocumentParseInput(bytes: validPdf, fileName: 'locked.pdf', mimeType: 'application/pdf')),
        throwsA(isA<DocumentParseException>().having((e) => e.message, 'message', contains('password'))),
      );
    });

    test('detects PDF /Encrypt trailer entries accurately and opens non-ASCII PDF file paths', () async {
      final plainPdf = Phase3FixtureBuilders.buildPdf(pageTexts: const ['Unencrypted Unicode path PDF']);
      expect(hasPdfEncryptDictionary(plainPdf), isFalse);
      expect(hasPdfEncryptDictionary(Uint8List.fromList(utf8.encode('%PDF-1.7\n<< /Size 5 /Root 1 0 R /Encrypt 4 0 R >>\n%%EOF'))), isTrue);
      expect(hasPdfEncryptDictionary(Uint8List.fromList(utf8.encode('%PDF-1.7\n<< /Encrypt << /Filter /Standard >> >>\n%%EOF'))), isTrue);
      expect(
        hasPdfEncryptDictionary(Uint8List.fromList(utf8.encode('%PDF-1.7\n(Mentions /Encrypted text without encrypt dict)\n%%EOF'))),
        isFalse,
      );

      final tmpDir = await Directory.systemTemp.createTemp('folio_pdf_unicode_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final unicodeFile = File('${tmpDir.path}/گزارش_فنی_café.pdf');
      await unicodeFile.writeAsBytes(plainPdf);

      final extracted = await parser.parse(
        DocumentParseInput(
          bytes: Uint8List(0),
          filePath: unicodeFile.path,
          fileSizeBytes: plainPdf.length,
          fileName: 'گزارش_فنی_café.pdf',
          mimeType: 'application/pdf',
          locator: unicodeFile.path,
        ),
      );
      expect(extracted.rawText, contains('Unencrypted Unicode path PDF'));
    });
  });

  group('DocxDocumentParser (OOXML ZIP + XML + zip-bomb defenses)', () {
    const parser = DocxDocumentParser();

    test('extracts headings (including inherited styles), paragraphs, runs, lists, tables, metadata & deterministic IDs', () {
      final docxBytes = Phase3FixtureBuilders.buildDocx(
        title: 'Quarterly Engineering Review',
        author: 'Sana Mir',
        subject: 'Platform Reliability',
        documentBodyXml: '''
          <w:p>
            <w:pPr><w:pStyle w:val="Heading1"/></w:pPr>
            <w:r><w:t>Architecture Overview</w:t></w:r>
          </w:p>
          <w:p>
            <w:r><w:rPr><w:b/></w:rPr><w:t>Offline-first</w:t></w:r>
            <w:r><w:t xml:space="preserve"> indexing keeps documents private.</w:t></w:r>
            <w:del><w:r><w:delText>REDACTED_DELETED_TEXT</w:delText></w:r></w:del>
            <w:ins><w:r><w:t xml:space="preserve"> Zero telemetry.</w:t></w:r></w:ins>
          </w:p>
          <w:p>
            <w:pPr><w:pStyle w:val="CustomSubheading"/></w:pPr>
            <w:r><w:t>Incident Matrix</w:t></w:r>
          </w:p>
          <w:p>
            <w:pPr><w:numPr><w:ilvl w:val="1"/></w:numPr></w:pPr>
            <w:r><w:t>Verify SHA-256 content hashes before chunking.</w:t></w:r>
          </w:p>
          <w:tbl>
            <w:tr>
              <w:tc><w:p><w:r><w:t>Service</w:t></w:r></w:p></w:tc>
              <w:tc><w:p><w:r><w:t>Error Code</w:t></w:r></w:p></w:tc>
            </w:tr>
            <w:tr>
              <w:tc><w:p><w:r><w:t>Gateway</w:t></w:r></w:p></w:tc>
              <w:tc><w:p><w:r><w:t>ERR-909</w:t></w:r></w:p></w:tc>
            </w:tr>
          </w:tbl>
        ''',
      );

      final extracted = parser.parse(
        DocumentParseInput(
          bytes: docxBytes,
          fileName: 'review.docx',
          mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
          locator: '/docs/review.docx',
        ),
      );

      expect(extracted.format, 'docx');
      expect(extracted.title, 'Quarterly Engineering Review');
      expect(extracted.metadata['author'], 'Sana Mir');
      expect(extracted.metadata['subject'], 'Platform Reliability');
      expect(extracted.rawText, isNot(contains('REDACTED_DELETED_TEXT')));
      expect(extracted.rawText, contains('Zero telemetry.'));

      // Verify structural types, heading inheritance, and deterministic paragraph/table IDs.
      expect(extracted.blocks[0].type, ExtractedBlockType.heading);
      expect(extracted.blocks[0].headingLevel, 1);
      expect(extracted.blocks[0].locationMetadata['paragraphId'], 'p-0');

      expect(extracted.blocks[1].type, ExtractedBlockType.paragraph);
      expect(extracted.blocks[1].locationMetadata['paragraphId'], 'p-1');
      expect(extracted.blocks[1].heading, 'Architecture Overview');

      // Inherited `CustomSubheading` -> basedOn `Heading2` -> level 2!
      expect(extracted.blocks[2].type, ExtractedBlockType.heading);
      expect(extracted.blocks[2].headingLevel, 2);
      expect(extracted.blocks[2].locationMetadata['paragraphId'], 'p-2');

      expect(extracted.blocks[3].type, ExtractedBlockType.listItem);
      expect(extracted.blocks[3].locationMetadata['paragraphId'], 'p-3');
      expect(extracted.blocks[3].locationMetadata['headingPath'], 'Architecture Overview > Incident Matrix');

      final tableBlocks = extracted.blocks.where((b) => b.type == ExtractedBlockType.tableRow).toList();
      expect(tableBlocks, hasLength(2));
      expect(tableBlocks[1].text, 'Gateway | ERR-909');
      expect(tableBlocks[1].locationMetadata['paragraphId'], 't-0-r-1');
      expect(tableBlocks[1].locationMetadata['tableIndex'], 0);
      expect(tableBlocks[1].locationMetadata['rowIndex'], 1);

      // Verify exact rawText offset parity across every extracted block.
      for (final block in extracted.blocks) {
        expect(extracted.rawText.substring(block.startOffset, block.endOffset), block.text);
      }

      // Verify shared DocxDocumentModel exposes formatted runs and outline parity.
      final model = DocxDocumentParser.parseDocumentModel(docxBytes);
      expect(model.outline.map((o) => o.paragraphId).toList(), equals(['p-0', 'p-2']));
      final p1 = model.nodes[1] as DocxParagraphNode;
      expect(p1.runs.first.bold, isTrue);
      expect(p1.runs.first.text, 'Offline-first');
    });

    test('blocks zip bombs, path traversal entries, OLE2/encrypted files, and corrupt archives', () {
      // 1. Decompressed size zip-bomb guard (highly compressible repeated XML payload).
      final hugeBody = '<w:p><w:r><w:t>${'A' * 60000}</w:t></w:r></w:p>';
      final bombDocx = Phase3FixtureBuilders.buildDocx(documentBodyXml: hugeBody);
      expect(
        () => DocxDocumentParser.parseDocumentModel(
          bombDocx,
          maxTotalDecompressedBytes: 8192,
          maxEntryDecompressedBytes: 8192,
          locator: 'bomb.docx',
        ),
        throwsA(isA<DocumentParseException>().having((e) => e.message, 'message', contains('decompressed'))),
      );

      // 2. Path traversal entry inside archive.
      final traversalArchive = Archive()
        ..addFile(ArchiveFile('../escape.txt', 4, utf8.encode('evil')))
        ..addFile(ArchiveFile('word/document.xml', 10, utf8.encode('<w:doc/>')));
      final traversalBytes = Uint8List.fromList(ZipEncoder().encode(traversalArchive));
      expect(
        () => parser.parse(DocumentParseInput(bytes: traversalBytes, fileName: 'evil.docx', mimeType: 'application/octet-stream')),
        throwsA(isA<DocumentParseException>().having((e) => e.message, 'message', contains('unsafe path'))),
      );

      // 3. Password-encrypted OOXML / legacy binary .doc OLE2 header.
      final ole2Bytes = Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0x00, 0x00]);
      expect(
        () => parser.parse(DocumentParseInput(bytes: ole2Bytes, fileName: 'encrypted.docx', mimeType: 'application/octet-stream')),
        throwsA(isA<DocumentParseException>().having((e) => e.message, 'message', contains('password-protected'))),
      );

      // 4. ZIP archive missing `word/document.xml`.
      final missingDocArchive = Archive()..addFile(ArchiveFile('readme.txt', 2, utf8.encode('hi')));
      final missingDocBytes = Uint8List.fromList(ZipEncoder().encode(missingDocArchive));
      expect(
        () => parser.parse(DocumentParseInput(bytes: missingDocBytes, fileName: 'bad.docx', mimeType: 'application/octet-stream')),
        throwsA(isA<DocumentParseException>().having((e) => e.message, 'message', contains('word/document.xml'))),
      );

      // 5. Corrupt non-ZIP payload.
      expect(
        () => parser.parse(
          DocumentParseInput(
            bytes: Uint8List.fromList(utf8.encode('not a zip')),
            fileName: 'corrupt.docx',
            mimeType: 'application/octet-stream',
          ),
        ),
        throwsA(isA<DocumentParseException>()),
      );
    });
  });

  group('DocumentParserRegistry.standardDefaults', () {
    test('resolves PDF, DOCX, Markdown, CSV, and TXT cleanly', () {
      final registry = DocumentParserRegistry.standardDefaults();
      expect(registry.resolve(fileName: 'report.pdf', mimeType: 'application/pdf')?.id, 'pdf');
      expect(
        registry.resolve(fileName: 'spec.docx', mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document')?.id,
        'docx',
      );
      expect(registry.resolve(fileName: 'guide.md', mimeType: 'text/markdown')?.id, 'markdown');
      expect(registry.resolve(fileName: 'metrics.csv', mimeType: 'text/csv')?.id, 'csv');
      expect(registry.resolve(fileName: 'notes.txt', mimeType: 'text/plain')?.id, 'txt');
      expect(registry.resolve(fileName: 'photo.png', mimeType: 'image/png'), isNull);
    });
  });
}
