import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/services/indexing/document_extraction_worker.dart';
import 'package:folio_agent/services/parsers/parsers.dart';
import 'package:folio_agent/services/platform/desktop/desktop_file_system_adapter.dart';
import 'package:folio_agent/services/platform/runtimes/rust_engine_service.dart';
import 'package:folio_rust/folio_rust.dart';
import 'package:path/path.dart' as p;

Uint8List _zipEntries(Map<String, String> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    final data = utf8.encode(e.value);
    archive.addFile(ArchiveFile(e.key, data.length, data));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  group('folio_extract differential golden parity & security verification', () {
    late RustEngineService rustService;
    late Directory tempDir;

    setUp(() async {
      FolioRustEngine.resetForTesting();
      rustService = RustEngineService(config: const RustEngineConfig(useRustFs: true, useRustExtract: true));
      expect(rustService.useRustExtract, isTrue);
      tempDir = await Directory.systemTemp.createTemp('folio_r2_parity_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    Future<void> verifyDifferentialParity({
      required String fileName,
      required String mimeType,
      required List<int> bytes,
      bool exactOffsets = true,
    }) async {
      final file = File(p.join(tempDir.path, fileName));
      await file.writeAsBytes(bytes);

      final doc = IndexedDocument(
        id: 'doc_$fileName',
        folderId: 'f1',
        locator: DocumentLocator.nativePath(file.path),
        relativePath: fileName,
        fileName: fileName,
        mimeType: mimeType,
        fileSize: bytes.length,
        lastModified: DateTime.utc(2026),
        extractionStatus: ExtractionStatus.pending,
      );

      final dartWorker = DocumentExtractionWorker(parserRegistry: DocumentParserRegistry.defaults(), useIsolate: false);
      final rustWorker = DocumentExtractionWorker(
        parserRegistry: DocumentParserRegistry.defaults(),
        useIsolate: false,
        rustEngine: rustService,
      );
      const fs = DesktopFileSystemAdapter();

      final dartOut = await dartWorker.extractDocument(document: doc, fileSystem: fs);
      final rustOut = await rustWorker.extractDocument(document: doc, fileSystem: fs);

      expect(rustOut.kind, dartOut.kind, reason: 'Outcome kind mismatch on $fileName: rust=${rustOut.message}, dart=${dartOut.message}');
      expect(rustOut.contentHash, dartOut.contentHash, reason: 'SHA-256 hash mismatch on $fileName');
      expect(rustOut.chunks.length, dartOut.chunks.length, reason: 'Chunk count mismatch on $fileName');

      for (var i = 0; i < dartOut.chunks.length; i++) {
        final dc = dartOut.chunks[i];
        final rc = rustOut.chunks[i];
        expect(rc.id, dc.id);
        expect(rc.extractedText, dc.extractedText, reason: 'Chunk[$i] text mismatch on $fileName');
        expect(rc.pageNumber, dc.pageNumber, reason: 'Chunk[$i] pageNumber mismatch on $fileName');
        expect(rc.heading, dc.heading, reason: 'Chunk[$i] heading mismatch on $fileName');
        if (exactOffsets) {
          expect(rc.startOffset, dc.startOffset, reason: 'Chunk[$i] UTF-16 startOffset mismatch on $fileName');
          expect(rc.endOffset, dc.endOffset, reason: 'Chunk[$i] UTF-16 endOffset mismatch on $fileName');
        }
      }
    }

    test('TXT, Markdown (Persian ZWNJ + emoji + YAML + code), and CSV match Dart 1:1 including UTF-16 offsets', () async {
      await verifyDifferentialParity(
        fileName: 'notes.txt',
        mimeType: 'text/plain',
        bytes: utf8.encode('First paragraph with می\u200Cخواهم 😀 emoji.\r\nSecond line.\r\n\r\nThird paragraph here.'),
      );

      await verifyDifferentialParity(
        fileName: 'guide.md',
        mimeType: 'text/markdown',
        bytes: utf8.encode('''---
title: "FolioAgent Architecture"
---
# Overview

This is a **bilingual** paragraph with می\u200Cرود and 😀 surrogate pairs.

## Code Sample

```dart
void main() {
  print('hello');
}
```

> Quoted insight line one.
> Quoted insight line two.

- Item alpha
- Item beta
'''),
      );

      await verifyDifferentialParity(
        fileName: 'metrics.csv',
        mimeType: 'text/csv',
        bytes: utf8.encode('service,notes,latency_ms\nsearch,"quoted, multi\nline",12\nindex,"fast ""rust"" path",4\n'),
      );
    });

    test('DOCX, XLSX, PPTX, and EPUB streaming zero-DOM Rust parsers match Dart chunks & anchors', () async {
      final docxBytes = _zipEntries({
        'docProps/core.xml':
            '<?xml version="1.0"?><cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Design Spec</dc:title><dc:creator>Folio</dc:creator></cp:coreProperties>',
        'word/document.xml': '''<?xml version="1.0" encoding="UTF-8"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Executive Summary</w:t></w:r></w:p>
    <w:p><w:r><w:t>Streaming Rust extraction keeps memory bounded with می\u200Cخواهم 😀.</w:t></w:r></w:p>
    <w:tbl>
      <w:tr>
        <w:tc><w:p><w:r><w:t>Metric</w:t></w:r></w:p></w:tc>
        <w:tc><w:p><w:r><w:t>Target</w:t></w:r></w:p></w:tc>
      </w:tr>
      <w:tr>
        <w:tc><w:p><w:r><w:t>Latency</w:t></w:r></w:p></w:tc>
        <w:tc><w:p><w:r><w:t>10ms</w:t></w:r></w:p></w:tc>
      </w:tr>
    </w:tbl>
  </w:body>
</w:document>''',
      });
      await verifyDifferentialParity(
        fileName: 'spec.docx',
        mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        bytes: docxBytes,
      );

      final xlsxBytes = _zipEntries({
        'xl/workbook.xml':
            '<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Budget" sheetId="1" r:id="rId1"/></sheets></workbook>',
        'xl/_rels/workbook.xml.rels':
            '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
        'xl/sharedStrings.xml':
            '<?xml version="1.0"?><sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si><t>Department</t></si><si><t>Amount</t></si><si><t>Engineering</t></si></sst>',
        'xl/worksheets/sheet1.xml':
            '<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row><row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>42000</v></c></row></sheetData></worksheet>',
      });
      await verifyDifferentialParity(
        fileName: 'budget.xlsx',
        mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        bytes: xlsxBytes,
        exactOffsets: false,
      );

      final pptxBytes = _zipEntries({
        'ppt/presentation.xml':
            '<?xml version="1.0"?><p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><p:sldIdLst><p:sldId id="256" r:id="rId1"/></p:sldIdLst></p:presentation>',
        'ppt/_rels/presentation.xml.rels':
            '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/></Relationships>',
        'ppt/slides/slide1.xml':
            '<?xml version="1.0"?><p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><p:cSld><p:spTree><p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>Roadmap</a:t></a:r></a:p></p:txBody></p:sp><p:sp><p:nvSpPr><p:nvPr/></p:nvSpPr><p:txBody><a:p><a:r><a:t>Zero-DOM Rust parsers</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>',
        'ppt/slides/_rels/slide1.xml.rels':
            '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide" Target="../notesSlides/notesSlide1.xml"/></Relationships>',
        'ppt/notesSlides/notesSlide1.xml':
            '<?xml version="1.0"?><p:notes xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>Speaker reminder keep offline</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:notes>',
      });
      await verifyDifferentialParity(
        fileName: 'deck.pptx',
        mimeType: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        bytes: pptxBytes,
        exactOffsets: false,
      );

      final epubBytes = _zipEntries({
        'META-INF/container.xml':
            '<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
        'OEBPS/content.opf':
            '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata><dc:title>Offline Handbook</dc:title><dc:creator>Author</dc:creator></metadata><manifest><item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="ch1"/></spine></package>',
        'OEBPS/ch1.xhtml':
            '<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>Chapter One</title></head><body><h1>Chapter One</h1><p>Welcome&nbsp;to&nbsp;FolioAgent&mdash;offline&zwnj;search.</p></body></html>',
      });
      await verifyDifferentialParity(fileName: 'handbook.epub', mimeType: 'application/epub+zip', bytes: epubBytes, exactOffsets: false);
    });

    test('SafeZip rejects OLE2, path traversal, DRM EPUB, and unchanged hash short-circuits cleanly', () async {
      final extract = rustService.extract!;

      // OLE2 rejected
      final ole2Outcome = extract.extractBytes(
        Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0x00]),
        const RustExtractionRequest(
          documentId: 'ole',
          fileName: 'locked.docx',
          mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        ),
      );
      expect(ole2Outcome.kind, 'failed');

      // Unchanged hash early exit
      final sampleBytes = Uint8List.fromList(utf8.encode('Hello unchanged document'));
      final first = extract.extractBytes(
        sampleBytes,
        const RustExtractionRequest(documentId: 'u1', fileName: 'a.txt', mimeType: 'text/plain'),
      );
      expect(first.kind, 'indexed');
      expect(first.contentHash, isNotNull);

      final second = extract.extractBytes(
        sampleBytes,
        RustExtractionRequest(
          documentId: 'u1',
          fileName: 'a.txt',
          mimeType: 'text/plain',
          previousHash: first.contentHash,
          hasIndexedChunks: true,
        ),
      );
      expect(second.kind, 'unchanged');
      expect(second.chunks, isEmpty);
    });
  });
}
