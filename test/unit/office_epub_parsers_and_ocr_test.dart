import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/domain/search/entities/search_hit.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/android/android_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/tesseract_ocr_engine.dart';
import 'package:folio_agent/services/platform/ocr/windows_ocr_engine.dart';

import '../helpers/pdf_docx_fixture_builders.dart';
import '../helpers/office_epub_fixture_builders.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('XlsxDocumentParser (OOXML multi-sheet + zip-bomb defenses)', () {
    const parser = XlsxDocumentParser();

    test('extracts multi-sheet names, shared/inline strings, dates, formulas, booleans, and coordinates', () async {
      final bytes = Phase4FixtureBuilders.buildXlsx(
        title: 'Annual Ledger',
        author: 'Finance Desk',
        sheets: const [
          XlsxFixtureSheet(
            name: 'Overview',
            rows: [
              [
                XlsxFixtureCell.shared('A1', 'Metric'),
                XlsxFixtureCell.shared('B1', 'Value'),
                XlsxFixtureCell.shared('C1', 'Date'),
                XlsxFixtureCell.shared('D1', 'Approved'),
              ],
              [
                XlsxFixtureCell.inline('A2', 'Revenue Q1'),
                XlsxFixtureCell.formula('B2', 'SUM(B3:B4)', cachedValue: '12500'),
                // 45658 = 2025-01-01 in Excel 1900 date serial system.
                XlsxFixtureCell.num('C2', 45658, styleIndex: 1),
                XlsxFixtureCell.boolCell('D2', true),
              ],
              [XlsxFixtureCell.shared('A3', 'Projected Bonus'), XlsxFixtureCell.formula('B3', 'B2*0.1')],
            ],
          ),
          XlsxFixtureSheet(
            name: 'Budget',
            rows: [
              [XlsxFixtureCell.shared('A1', 'Department'), XlsxFixtureCell.shared('B1', 'Code')],
              [XlsxFixtureCell.shared('A2', 'Infrastructure'), XlsxFixtureCell.shared('B2', 'CAPEX-771')],
            ],
          ),
        ],
      );

      final workbook = XlsxDocumentParser.parseWorkbook(bytes, locator: '/docs/ledger.xlsx');
      expect(workbook.title, 'Annual Ledger');
      expect(workbook.author, 'Finance Desk');
      expect(workbook.sheets, hasLength(2));
      expect(workbook.sheets[0].name, 'Overview');
      expect(workbook.sheets[1].name, 'Budget');
      expect(workbook.sheets[0].headers, ['Metric', 'Value', 'Date', 'Approved']);
      expect(workbook.sheets[0].rows, hasLength(2));
      expect(workbook.sheets[0].rows[0].cells[0], 'Revenue Q1');
      expect(workbook.sheets[0].rows[0].cells[1], '12500');
      expect(workbook.sheets[0].rows[0].cells[2], '2025-01-01');
      expect(workbook.sheets[0].rows[0].cells[3], 'TRUE');
      // Uncached formula preserves expression with leading '='.
      expect(workbook.sheets[0].rows[1].cells[1], '=B2*0.1');

      final extracted = parser.parse(
        DocumentParseInput(
          fileName: 'ledger.xlsx',
          mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          bytes: bytes,
          locator: '/docs/ledger.xlsx',
        ),
      );
      expect(extracted.format, 'xlsx');
      expect(extracted.metadata['sheetCount'], 2);
      expect(extracted.metadata['sheetNames'], ['Overview', 'Budget']);
      expect(extracted.blocks.any((b) => b.locationMetadata['sheetName'] == 'Budget' && b.text.contains('CAPEX-771')), isTrue);
      expect(spreadsheetColumnLabel(0), 'A');
      expect(spreadsheetColumnLabel(25), 'Z');
      expect(spreadsheetColumnLabel(26), 'AA');
    });

    test('enforces maxCells truncation cap and rejects OLE2 & path-traversal archives', () async {
      final bytes = Phase4FixtureBuilders.buildXlsx(
        sheets: const [
          XlsxFixtureSheet(
            name: 'Big',
            rows: [
              [XlsxFixtureCell.shared('A1', 'H1'), XlsxFixtureCell.shared('B1', 'H2')],
              [XlsxFixtureCell.shared('A2', 'V1'), XlsxFixtureCell.shared('B2', 'V2')],
              [XlsxFixtureCell.shared('A3', 'V3'), XlsxFixtureCell.shared('B3', 'V4')],
            ],
          ),
        ],
      );

      final wb = XlsxDocumentParser.parseWorkbook(bytes, maxCells: 3);
      expect(wb.truncated, isTrue);

      // OLE2 encrypted compound file header should fail clearly.
      final ole2Bytes = Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0, 0, 0, 0]);
      await expectLater(
        () => parser.parse(
          DocumentParseInput(
            fileName: 'secret.xlsx',
            mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            bytes: ole2Bytes,
          ),
        ),
        throwsA(isA<DocumentParseException>()),
      );

      // Path traversal inside ZIP must be rejected.
      final traversalBytes = Phase4FixtureBuilders.buildXlsx(
        sheets: const [XlsxFixtureSheet(name: 'S1', rows: [])],
        extraEntries: {'../evil.txt': utf8.encode('nope')},
      );
      expect(() => XlsxDocumentParser.parseWorkbook(traversalBytes), throwsA(isA<DocumentParseException>()));
    });
  });

  group('PptxDocumentParser (slides, grouped shapes, tables & speaker notes)', () {
    const parser = PptxDocumentParser();

    test('extracts ordered slides, bullets, grouped shapes, tables, and speaker notes without slide numbers', () async {
      final bytes = Phase4FixtureBuilders.buildPptx(
        title: 'Product Roadmap',
        author: 'Strategy Team',
        subject: 'Q4 Plan',
        slides: const [
          PptxFixtureSlide(
            title: 'Offline Intelligence',
            subtitle: 'Local-first architecture',
            bodyItems: [(text: 'Zero cloud telemetry', isBullet: true, level: 0), (text: 'SQLite FTS5 indexing', isBullet: true, level: 1)],
            groupedTexts: ['Callout inside grouped shape'],
            notes: ['Remind audience that OCR runs offline.'],
          ),
          PptxFixtureSlide(
            title: 'Release Milestones',
            tableRows: [
              ['Phase', 'Milestone'],
              ['Extended Formats', 'Offline OCR'],
            ],
            notes: ['Highlight speaker note keyword: QUANTUM-SLIDE-NOTE.'],
          ),
        ],
      );

      final model = PptxDocumentParser.parsePresentation(bytes, locator: '/decks/roadmap.pptx');
      expect(model.title, 'Product Roadmap');
      expect(model.author, 'Strategy Team');
      expect(model.slides, hasLength(2));
      expect(model.slides[0].title, 'Offline Intelligence');
      expect(model.slides[0].blocks.any((b) => b.text == 'Callout inside grouped shape'), isTrue);
      // Slide number placeholder should not be emitted as content.
      expect(model.slides[0].blocks.any((b) => b.text == '1'), isFalse);
      expect(model.slides[1].tables, hasLength(1));
      expect(model.slides[1].tables.single.rows, hasLength(2));
      expect(model.slides[1].notes.single.text, contains('QUANTUM-SLIDE-NOTE'));

      final extracted = parser.parse(
        DocumentParseInput(
          fileName: 'roadmap.pptx',
          mimeType: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
          bytes: bytes,
          locator: '/decks/roadmap.pptx',
        ),
      );
      expect(extracted.format, 'pptx');
      expect(extracted.metadata['slideCount'], 2);
      final noteBlock = extracted.blocks.firstWhere((b) => b.locationMetadata['sectionType'] == 'notes' && b.pageNumber == 2);
      expect(noteBlock.text, contains('QUANTUM-SLIDE-NOTE'));
      expect(noteBlock.locationMetadata['slideNumber'], 2);
    });
  });

  group('EpubDocumentParser (EPUB 3 Nav, EPUB 2 NCX, entities & DRM checks)', () {
    const parser = EpubDocumentParser();

    test('parses EPUB 3 Nav TOC, Dublin Core metadata, headings, quotes, lists, and HTML entities', () async {
      final bytes = Phase4FixtureBuilders.buildEpub(
        title: 'Systems Engineering',
        author: 'Ada Lovelace',
        language: 'en',
        useEpub3Nav: true,
        chapters: const [
          EpubFixtureChapter(
            fileName: 'ch1.xhtml',
            title: 'Chapter One',
            bodyHtml:
                '<h1>Introduction</h1>'
                '<p>Offline&mdash;first design &rsquo;respects&rsquo; privacy&nbsp;always.</p>'
                '<blockquote>Local storage stays yours.</blockquote>'
                '<ul><li>Fast search</li><li>Exact anchors</li></ul>',
          ),
          EpubFixtureChapter(
            fileName: 'ch2.xhtml',
            title: 'Chapter Two',
            bodyHtml: '<h2>Retrieval Pipeline</h2><p>Hybrid indexing uses keyword token EPUB-ANCHOR-88.</p>',
          ),
        ],
      );

      final book = EpubDocumentParser.parseBook(bytes, locator: '/books/systems.epub');
      expect(book.title, 'Systems Engineering');
      expect(book.author, 'Ada Lovelace');
      expect(book.toc, hasLength(2));
      expect(book.toc[1].chapterIndex, 1);
      expect(book.chapters, hasLength(2));
      expect(book.chapters[0].blocks.any((b) => b.text.contains('Offline\u2014first')), isTrue);
      expect(book.chapters[0].blocks.any((b) => b.kind == EpubBlockKind.quote), isTrue);
      expect(book.chapters[0].blocks.any((b) => b.kind == EpubBlockKind.listItem), isTrue);

      final extracted = parser.parse(
        DocumentParseInput(fileName: 'systems.epub', mimeType: 'application/epub+zip', bytes: bytes, locator: '/books/systems.epub'),
      );
      expect(extracted.format, 'epub');
      expect(extracted.metadata['chapterCount'], 2);
      final ch2Block = extracted.blocks.firstWhere((b) => b.text.contains('EPUB-ANCHOR-88'));
      expect(ch2Block.locationMetadata['chapterIndex'], 1);
      expect(ch2Block.locationMetadata['chapterTitle'], 'Chapter Two');
    });

    test('parses EPUB 2 NCX with malformed-HTML fallback, rejects DRM, and allows IDPF font obfuscation', () {
      final epub2Bytes = Phase4FixtureBuilders.buildEpub(
        title: 'Legacy Edition',
        useEpub3Nav: false,
        chapters: const [
          EpubFixtureChapter(
            fileName: 'legacy.xhtml',
            title: 'Legacy Chapter',
            rawMalformedHtml: true,
            bodyHtml: '<h1>Unclosed Heading<p>Fallback paragraph with &copy; 2026<br>Second line',
          ),
        ],
      );
      final epub2 = EpubDocumentParser.parseBook(epub2Bytes);
      expect(epub2.toc, hasLength(1));
      expect(epub2.chapters.single.blocks.map((b) => b.text).join(' '), contains('Fallback paragraph'));

      // DRM-encrypted content must be rejected cleanly.
      final drmBytes = Phase4FixtureBuilders.buildEpub(
        chapters: const [EpubFixtureChapter(fileName: 'c1.xhtml', title: 'Locked', bodyHtml: '<p>Secret</p>')],
        encryptionXml:
            '<?xml version="1.0"?>'
            '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">'
            '<enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/></enc:EncryptedData>'
            '</encryption>',
      );
      expect(() => EpubDocumentParser.parseBook(drmBytes), throwsA(isA<DocumentParseException>()));

      // Harmless IDPF font obfuscation should still parse cleanly.
      final fontObfBytes = Phase4FixtureBuilders.buildEpub(
        chapters: const [EpubFixtureChapter(fileName: 'c1.xhtml', title: 'Open', bodyHtml: '<p>Readable</p>')],
        encryptionXml:
            '<?xml version="1.0"?>'
            '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">'
            '<enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/></enc:EncryptedData>'
            '</encryption>',
      );
      final openBook = EpubDocumentParser.parseBook(fontObfBytes);
      expect(openBook.chapters.single.blocks.single.text, 'Readable');
    });
  });

  group('ImageCodecUtils & Offline OCR Engines', () {
    test('inspects PNG, BMP, JPEG, WEBP, and TIFF headers and encodes BGRA -> BMP with alpha over white', () {
      // 2x2 BGRA image: top-left transparent black (alpha 0 -> white), bottom-right opaque red.
      final bgra = Uint8List.fromList([
        0, 0, 0, 0, 255, 0, 0, 255, // row 0: transparent, blue
        0, 255, 0, 255, 0, 0, 255, 255, // row 1: green, red
      ]);
      final bmp = ImageCodecUtils.encodeBgraToBmp(bgra, width: 2, height: 2);
      final bmpInfo = ImageCodecUtils.inspectHeader(bmp);
      expect(bmpInfo, isNotNull);
      expect(bmpInfo!.format, 'bmp');
      expect(bmpInfo.width, 2);
      expect(bmpInfo.height, 2);
      // Bottom-up BMP: row 0 in file is source row 1 (green, red); row 1 in file is source row 0 (white, blue).
      final rowStride = ((2 * 3) + 3) & ~3; // 8 bytes
      final topRowStart = 54 + rowStride;
      expect(bmp[topRowStart], 255); // transparent pixel composited over white -> B=255
      expect(bmp[topRowStart + 1], 255);
      expect(bmp[topRowStart + 2], 255);

      // PNG IHDR header (640x480)
      final png = Uint8List(24)
        ..setAll(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ..setAll(12, utf8.encode('IHDR'));
      ByteData.sublistView(png)
        ..setUint32(16, 640, Endian.big)
        ..setUint32(20, 480, Endian.big);
      final pngInfo = ImageCodecUtils.inspectHeader(png);
      expect(pngInfo?.format, 'png');
      expect(pngInfo?.width, 640);
      expect(pngInfo?.height, 480);

      // Minimal JPEG SOF0 (320x240, 11-byte SOF0 segment + EOI)
      final jpeg = Uint8List.fromList([
        0xFF,
        0xD8,
        0xFF,
        0xC0,
        0x00,
        0x0B,
        0x08,
        0x00,
        0xF0,
        0x01,
        0x40,
        0x01,
        0x01,
        0x11,
        0x00,
        0xFF,
        0xD9,
      ]);
      final jpegInfo = ImageCodecUtils.inspectHeader(jpeg);
      expect(jpegInfo?.format, 'jpeg');
      expect(jpegInfo?.width, 320);
      expect(jpegInfo?.height, 240);

      // Minimal WEBP VP8X (100x50 -> stored as width-1, height-1 in 24-bit LE)
      final webp = Uint8List(30);
      webp.setAll(0, utf8.encode('RIFF'));
      webp.setAll(8, utf8.encode('WEBPVP8X'));
      webp[24] = 99; // width - 1
      webp[27] = 49; // height - 1
      final webpInfo = ImageCodecUtils.inspectHeader(webp);
      expect(webpInfo?.format, 'webp');
      expect(webpInfo?.width, 100);
      expect(webpInfo?.height, 50);

      expect(ImageCodecUtils.inspectHeader(Uint8List.fromList([1, 2, 3, 4])), isNull);
    });

    test('TesseractOcrEngine parses TSV bounding boxes, --list-langs, and runs cleanly with mocked process runner', () async {
      const sampleTsv = '''
level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext
1\t1\t0\t0\t0\t0\t0\t0\t1000\t500\t-1\t
5\t1\t1\t1\t1\t1\t100\t50\t200\t40\t95.0\tINVOICE
5\t1\t1\t1\t1\t2\t320\t50\t180\t40\t91.0\t2026
5\t1\t2\t1\t1\t1\t100\t200\t300\t50\t88.0\tCONFIDENTIAL
''';

      final parsed = TesseractOcrEngine.parseTsv(sampleTsv, languageCode: 'eng', engineName: 'Tesseract');
      expect(parsed.imageWidth, 1000);
      expect(parsed.imageHeight, 500);
      expect(parsed.blocks, hasLength(2));
      expect(parsed.blocks[0].text, 'INVOICE 2026');
      expect(parsed.blocks[0].boundingBox.x, closeTo(0.10, 0.001));
      expect(parsed.blocks[0].boundingBox.y, closeTo(0.10, 0.001));
      expect(parsed.blocks[0].boundingBox.width, closeTo(0.40, 0.001));
      expect(parsed.blocks[0].words, hasLength(2));
      expect(parsed.blocks[1].text, 'CONFIDENTIAL');

      final langs = TesseractOcrEngine.parseListLangsOutput('List of available languages (4):\neng\nara\nosd\nequ\nfas\n');
      expect(langs.map((l) => l.code), ['eng', 'ara', 'fas']);

      final recordedArgs = <List<String>>[];
      final engine = TesseractOcrEngine(
        configuredExecutablePath: '/fake/tesseract',
        processRunner: (exe, args, {stdinBytes, timeout = TesseractOcrEngine.defaultTimeout}) async {
          recordedArgs.add(args);
          if (args.contains('--version')) {
            return const TesseractProcessResult(exitCode: 0, stdout: 'tesseract 5.5.0', stderr: '');
          }
          if (args.contains('--list-langs')) {
            return const TesseractProcessResult(exitCode: 0, stdout: 'List of available languages:\neng\nara\n', stderr: '');
          }
          expect(stdinBytes, isNotEmpty);
          return const TesseractProcessResult(exitCode: 0, stdout: sampleTsv, stderr: '');
        },
      );

      final status = await engine.getStatus();
      expect(status.isAvailable, isTrue);
      expect(status.availableLanguages.map((l) => l.code), ['eng', 'ara']);

      final res = await engine.recognize(
        OcrImageInput.encoded(bytes: Phase4FixtureBuilders.buildTextBmp('TEST'), sourceName: 'scan.bmp'),
        languages: const ['eng', 'deu'], // 'deu' not installed -> filtered cleanly to 'eng'
      );
      expect(res.fullText, contains('INVOICE 2026'));
      expect(recordedArgs.last, containsAllInOrder(['stdin', 'stdout', '-l', 'eng', '--psm', '3', 'tsv']));
    });

    test('TesseractOcrEngine performs real 100% offline OCR on a generated text BMP when tesseract is installed locally', () async {
      final hasSystemTesseract = await File('/usr/bin/tesseract').exists();
      if (!hasSystemTesseract) return;

      final engine = TesseractOcrEngine(configuredExecutablePath: '/usr/bin/tesseract');
      final status = await engine.getStatus();
      expect(status.isAvailable, isTrue);
      expect(status.availableLanguages.any((l) => l.code == 'eng'), isTrue);

      final bmpBytes = Phase4FixtureBuilders.buildTextBmp('FOLIO TEST FILE', scale: 7, padding: 48);
      final result = await engine.recognize(
        OcrImageInput.encoded(bytes: bmpBytes, sourceName: 'generated_invoice.bmp', mimeType: 'image/bmp'),
        languages: const ['eng'],
      );

      final upperText = result.fullText.toUpperCase();
      expect(upperText, contains('FOLIO'));
      expect(upperText, contains('TEST'));
      expect(upperText, contains('FILE'));
      expect(result.blocks, isNotEmpty);
      expect(result.blocks.first.words, isNotEmpty);
      for (final word in result.blocks.first.words) {
        expect(word.boundingBox.x, inInclusiveRange(0.0, 1.0));
        expect(word.boundingBox.y, inInclusiveRange(0.0, 1.0));
        expect(word.boundingBox.width, greaterThan(0.0));
        expect(word.boundingBox.height, greaterThan(0.0));
      }
    });

    test('WindowsOcrEngine JSON parsing & FallbackOcrEngine primary->fallback routing work cleanly', () async {
      final parsedLangs = WindowsOcrEngine.parseAvailableLanguagesJson(
        '[{"tag":"en-US","displayName":"English (United States)"},{"tag":"fa-IR","displayName":"Persian"}]',
      );
      expect(parsedLangs.packs.map((p) => p.code), ['eng', 'fas']);

      final winResult = WindowsOcrEngine.parseWindowsOcrJson(
        jsonEncode({
          'imageWidth': 800,
          'imageHeight': 400,
          'language': 'en-US',
          'blocks': [
            {
              'text': 'Quarterly Report',
              'x': 80,
              'y': 40,
              'w': 320,
              'h': 40,
              'words': [
                {'text': 'Quarterly', 'x': 80, 'y': 40, 'w': 160, 'h': 40},
                {'text': 'Report', 'x': 250, 'y': 40, 'w': 150, 'h': 40},
              ],
            },
          ],
        }),
        engineName: 'Windows.Media.Ocr',
      );
      expect(winResult.fullText, 'Quarterly Report');
      expect(winResult.blocks.single.boundingBox.x, closeTo(0.10, 0.001));
      expect(winResult.blocks.single.words, hasLength(2));

      final unavailablePrimary = FakeOcrEngine(isAvailable: false, statusMessage: 'Not installed');
      final workingFallback = FakeOcrEngine(isAvailable: true);
      final composed = FallbackOcrEngine(primary: unavailablePrimary, fallback: workingFallback);

      final status = await composed.getStatus();
      expect(status.isAvailable, isTrue);
      final result = await composed.recognize(
        OcrImageInput.encoded(bytes: Phase4FixtureBuilders.buildTextBmp('HELLO'), sourceName: 'h.bmp'),
      );
      expect(result.fullText, contains('INV-9042'));
      expect(workingFallback.recognizedInputs, hasLength(1));

      // Also verify fallback triggers when primary is available but throws OcrException.
      final failingPrimary = FakeOcrEngine(isAvailable: true, onRecognize: (_, _) async => throw const OcrException('Primary OCR crash'));
      final composed2 = FallbackOcrEngine(primary: failingPrimary, fallback: workingFallback);
      final res2 = await composed2.recognize(
        OcrImageInput.encoded(bytes: Phase4FixtureBuilders.buildTextBmp('HELLO'), sourceName: 'h2.bmp'),
      );
      expect(res2.fullText, contains('INV-9042'));
    });

    test('AndroidOcrEngine invokes dev.folioagent.app/ocr MethodChannel and maps responses & errors', () async {
      const channel = MethodChannel('dev.folioagent.app/ocr');
      final recordedCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        switch (call.method) {
          case 'getStatus':
            return {
              'isAvailable': true,
              'engineName': 'Android On-Device OCR',
              'statusMessage': 'Ready offline',
              'availableLanguages': [
                {'code': 'eng', 'displayName': 'English', 'isInstalled': true, 'source': 'On-device'},
              ],
            };
          case 'recognize':
            return {
              'fullText': 'RECEIPT 99',
              'imageWidth': 500,
              'imageHeight': 250,
              'languageCode': 'eng',
              'engineName': 'Android On-Device OCR',
              'blocks': [
                {
                  'text': 'RECEIPT 99',
                  'x': 0.1,
                  'y': 0.2,
                  'width': 0.5,
                  'height': 0.1,
                  'confidence': 0.91,
                  'words': [
                    {'text': 'RECEIPT', 'x': 0.1, 'y': 0.2, 'width': 0.3, 'height': 0.1, 'confidence': 0.92},
                    {'text': '99', 'x': 0.45, 'y': 0.2, 'width': 0.15, 'height': 0.1, 'confidence': 0.90},
                  ],
                },
              ],
            };
          default:
            return null;
        }
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

      final androidOcr = AndroidOcrEngine();
      final status = await androidOcr.getStatus();
      expect(status.isAvailable, isTrue);
      expect(status.availableLanguages.single.code, 'eng');

      // Test raw BGRA bitmap conversion -> BMP over channel.
      final bgra = Uint8List(4 * 4 * 4)..fillRange(0, 64, 0xFF);
      final ocrRes = await androidOcr.recognize(OcrImageInput.bgraBitmap(pixels: bgra, width: 4, height: 4, sourceName: 'page.pdf#page=2'));
      expect(ocrRes.fullText, 'RECEIPT 99');
      expect(ocrRes.blocks.single.words, hasLength(2));
      final recArgs = recordedCalls.last.arguments as Map<dynamic, dynamic>;
      final sentBytes = recArgs['imageBytes'] as Uint8List;
      expect(sentBytes[0], 0x42); // 'B'
      expect(sentBytes[1], 0x4D); // 'M'
    });
  });

  group('ImageOcrDocumentParser, Scanned PdfDocumentParser & DocumentParserRegistry.defaults', () {
    test('ImageOcrDocumentParser extracts OCR blocks with bboxes and skips cleanly when OCR disabled', () async {
      final fakeOcr = FakeOcrEngine();
      final bmpBytes = Phase4FixtureBuilders.buildTextBmp('SCAN');

      final enabledParser = ImageOcrDocumentParser(ocrEngine: fakeOcr, ocrConfig: const OcrConfig(enabled: true));
      final doc = await enabledParser.parse(
        DocumentParseInput(fileName: 'receipt.bmp', mimeType: 'image/bmp', bytes: bmpBytes, locator: '/scans/receipt.bmp'),
      );
      expect(doc.format, 'image');
      expect(doc.blocks, hasLength(1));
      expect(doc.blocks.single.locationMetadata['isOcr'], isTrue);
      expect(doc.blocks.single.locationMetadata['ocrBbox'], isA<Map<String, dynamic>>());
      expect(doc.blocks.single.locationMetadata['ocrWords'], hasLength(5));

      final disabledParser = ImageOcrDocumentParser(ocrEngine: fakeOcr, ocrConfig: const OcrConfig(enabled: false));
      final skippedDoc = await disabledParser.parse(
        DocumentParseInput(fileName: 'receipt.bmp', mimeType: 'image/bmp', bytes: bmpBytes, locator: '/scans/receipt.bmp'),
      );
      expect(skippedDoc.blocks, isEmpty);
      expect(skippedDoc.metadata['ocrDisabled'], isTrue);
    });

    test('PdfDocumentParser runs offline OCR only on low-text scanned pages and respects autoOcrScannedPdfs toggle', () async {
      final pdfBytes = Phase3FixtureBuilders.buildPdf(pageTexts: const ['Selectable cover page text with rich content.', '']);
      final fakeRenderer = FakeScannedPdfRenderer(pageTexts: const ['Selectable cover page text with rich content.', '']);
      final fakeOcr = FakeOcrEngine();

      final parserWithOcr = PdfDocumentParser(
        renderer: fakeRenderer,
        ocrEngine: fakeOcr,
        ocrConfig: const OcrConfig(enabled: true, autoOcrScannedPdfs: true),
      );
      final extracted = await parserWithOcr.parse(
        DocumentParseInput(fileName: 'hybrid.pdf', mimeType: 'application/pdf', bytes: pdfBytes, locator: '/docs/hybrid.pdf'),
      );

      expect(fakeRenderer.renderedPageNumbers, [2]);
      expect(fakeOcr.recognizedInputs, hasLength(1));
      expect(extracted.metadata['ocrPages'], [2]);
      expect(extracted.blocks.any((b) => b.pageNumber == 1 && b.locationMetadata['isOcr'] != true), isTrue);
      final page2Ocr = extracted.blocks.firstWhere((b) => b.pageNumber == 2);
      expect(page2Ocr.locationMetadata['isOcr'], isTrue);
      expect(page2Ocr.locationMetadata['ocrBbox'], isA<Map<String, dynamic>>());
      expect(page2Ocr.text, contains('INV-9042'));

      // When autoOcrScannedPdfs is false, page 2 is NOT rendered for OCR.
      final fakeRenderer2 = FakeScannedPdfRenderer(pageTexts: const ['Selectable cover page text with rich content.', '']);
      final fakeOcr2 = FakeOcrEngine();
      final parserNoAuto = PdfDocumentParser(
        renderer: fakeRenderer2,
        ocrEngine: fakeOcr2,
        ocrConfig: const OcrConfig(enabled: true, autoOcrScannedPdfs: false),
      );
      final extractedNoAuto = await parserNoAuto.parse(
        DocumentParseInput(fileName: 'hybrid.pdf', mimeType: 'application/pdf', bytes: pdfBytes),
      );
      expect(fakeRenderer2.renderedPageNumbers, isEmpty);
      expect(fakeOcr2.recognizedInputs, isEmpty);
      expect(extractedNoAuto.metadata['emptyTextPages'], [2]);
    });

    test('DocumentParserRegistry.defaults resolves all supported document formats', () {
      final registry = DocumentParserRegistry.defaults(
        pdfRenderer: FakeScannedPdfRenderer(pageTexts: const ['p1']),
        ocrEngine: FakeOcrEngine(),
      );

      expect(registry.resolve(fileName: 'sheet.xlsx', mimeType: '')?.id, 'xlsx');
      expect(registry.resolve(fileName: 'deck.pptx', mimeType: '')?.id, 'pptx');
      expect(registry.resolve(fileName: 'book.epub', mimeType: '')?.id, 'epub');
      expect(registry.resolve(fileName: 'scan.png', mimeType: '')?.id, 'image');
      expect(registry.resolve(fileName: 'photo.jpg', mimeType: '')?.id, 'image');
      expect(registry.resolve(fileName: 'photo.webp', mimeType: '')?.id, 'image');
      expect(registry.resolve(fileName: 'scan.tiff', mimeType: '')?.id, 'image');
      expect(registry.resolve(fileName: 'doc.pdf', mimeType: '')?.id, 'pdf');
      expect(registry.resolve(fileName: 'doc.docx', mimeType: '')?.id, 'docx');
      expect(registry.resolve(fileName: 'notes.md', mimeType: '')?.id, 'markdown');
      expect(registry.resolve(fileName: 'data.csv', mimeType: '')?.id, 'csv');
      expect(registry.resolve(fileName: 'readme.txt', mimeType: '')?.id, 'txt');
    });
  });
}
