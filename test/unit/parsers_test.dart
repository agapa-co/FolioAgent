import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/parsers/parsers.dart';

void main() {
  group('decodeDocumentText & malformed-input guards', () {
    test('decodes UTF-8, UTF-8 BOM, UTF-16 LE BOM, UTF-16 BE BOM, and Windows-1252', () {
      final utf8Res = decodeDocumentText(Uint8List.fromList(utf8.encode('Hello سلام')), maxBytes: 1024);
      expect(utf8Res.encoding, 'utf-8');
      expect(utf8Res.text, 'Hello سلام');

      final bomBytes = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode('BOM text')]);
      final bomRes = decodeDocumentText(bomBytes, maxBytes: 1024);
      expect(bomRes.encoding, 'utf-8-bom');
      expect(bomRes.text, 'BOM text');

      // UTF-16 LE "Hi" = FF FE 48 00 69 00
      final utf16Le = Uint8List.fromList([0xFF, 0xFE, 0x48, 0x00, 0x69, 0x00]);
      final leRes = decodeDocumentText(utf16Le, maxBytes: 1024);
      expect(leRes.encoding, 'utf-16le');
      expect(leRes.text, 'Hi');

      // UTF-16 BE "Hi" = FE FF 00 48 00 69
      final utf16Be = Uint8List.fromList([0xFE, 0xFF, 0x00, 0x48, 0x00, 0x69]);
      final beRes = decodeDocumentText(utf16Be, maxBytes: 1024);
      expect(beRes.encoding, 'utf-16be');
      expect(beRes.text, 'Hi');

      // Windows-1252: 0x80 (€), 0x93 (“), 'A', 0x94 (”)
      final win1252 = Uint8List.fromList([0x80, 0x20, 0x93, 0x41, 0x94]);
      final cpRes = decodeDocumentText(win1252, maxBytes: 1024);
      expect(cpRes.encoding, 'windows-1252');
      expect(cpRes.text, '€ \u201CA\u201D');
    });

    test('rejects oversized inputs and binary NUL-byte payloads with DocumentParseException', () {
      expect(() => decodeDocumentText(Uint8List(2048), maxBytes: 1024, format: 'txt'), throwsA(isA<DocumentParseException>()));

      final binary = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02]);
      expect(() => decodeDocumentText(binary, maxBytes: 1024, format: 'txt'), throwsA(isA<DocumentParseException>()));
    });
  });

  group('TxtDocumentParser', () {
    const parser = TxtDocumentParser();

    test('splits paragraphs with exact character offsets and 1-based line numbers across CRLF', () {
      const content = 'First paragraph line 1\r\nFirst paragraph line 2\r\n\r\nSecond paragraph here.\r\n';
      final extracted = parser.parse(
        DocumentParseInput(bytes: Uint8List.fromList(utf8.encode(content)), fileName: 'notes.txt', mimeType: 'text/plain'),
      );

      expect(extracted.format, 'txt');
      expect(extracted.blocks, hasLength(2));

      final b0 = extracted.blocks[0];
      expect(extracted.rawText.substring(b0.startOffset, b0.endOffset), 'First paragraph line 1\r\nFirst paragraph line 2');
      expect(b0.lineStart, 1);
      expect(b0.lineEnd, 2);

      final b1 = extracted.blocks[1];
      expect(extracted.rawText.substring(b1.startOffset, b1.endOffset), 'Second paragraph here.');
      expect(b1.lineStart, 4);
      expect(b1.lineEnd, 4);
    });
  });

  group('MarkdownDocumentParser', () {
    const parser = MarkdownDocumentParser();

    test('tracks H1-H6 hierarchy, section anchors, fenced code blocks without false headings, and exact raw offsets', () {
      const md = '''---
title: Architecture Spec
---

# Overview

Intro paragraph with details.

## Broker Security

Configure MQTT with TLS 1.3.

```python
# Not a markdown heading inside code block
def connect():
    return True
```

### Certificates

> Always verify client certificates.

## Broker Security

Second section with duplicate title gets deduplicated anchor.
''';

      final extracted = parser.parse(
        DocumentParseInput(bytes: Uint8List.fromList(utf8.encode(md)), fileName: 'spec.md', mimeType: 'text/markdown'),
      );

      expect(extracted.format, 'markdown');
      expect(extracted.title, 'Architecture Spec');

      final headings = extracted.blocks.where((b) => b.type == ExtractedBlockType.heading).toList();
      expect(headings.map((h) => h.text).toList(), equals(['Overview', 'Broker Security', 'Certificates', 'Broker Security']));
      expect(
        headings.map((h) => h.locationMetadata['sectionAnchor']).toList(),
        equals(['overview', 'broker-security', 'certificates', 'broker-security-2']),
      );

      final codeBlocks = extracted.blocks.where((b) => b.type == ExtractedBlockType.codeBlock).toList();
      expect(codeBlocks, hasLength(1));
      expect(codeBlocks.first.heading, 'Broker Security');
      expect(codeBlocks.first.locationMetadata['language'], 'python');
      expect(
        extracted.rawText.substring(codeBlocks.first.startOffset, codeBlocks.first.endOffset),
        contains('# Not a markdown heading inside code block'),
      );

      final quotes = extracted.blocks.where((b) => b.type == ExtractedBlockType.quote).toList();
      expect(quotes, hasLength(1));
      expect(quotes.first.heading, 'Certificates');
      expect(quotes.first.locationMetadata['headingPath'], equals(['Overview', 'Broker Security', 'Certificates']));

      // Verify every block's offset range matches rawText cleanly.
      for (final block in extracted.blocks) {
        expect(block.startOffset, greaterThanOrEqualTo(0));
        expect(block.endOffset, greaterThan(block.startOffset));
        expect(block.endOffset, lessThanOrEqualTo(extracted.rawText.length));
      }
    });
  });

  group('CsvDocumentParser', () {
    const parser = CsvDocumentParser();

    test('parses quoted multiline cells, escaped quotes, headers, and exact row offsets', () {
      const csv =
          'ID,Name,Notes,Status\n'
          '101,"Alice ""A."" Smith","Line one\nLine two",Active\n'
          '102,Bob,,Pending\n';

      final table = CsvDocumentParser.parseTable(csv);
      expect(table.delimiter, ',');
      expect(table.headers, equals(['ID', 'Name', 'Notes', 'Status']));
      expect(table.rows, hasLength(2));
      expect(table.rows[0].cells, equals(['101', 'Alice "A." Smith', 'Line one\nLine two', 'Active']));
      expect(table.rows[0].rowIndex, 0);
      expect(table.rows[0].lineStart, 2);
      expect(table.rows[0].lineEnd, 3);
      expect(table.rows[1].cells, equals(['102', 'Bob', '', 'Pending']));
      expect(table.rows[1].lineStart, 4);

      final extracted = parser.parse(
        DocumentParseInput(bytes: Uint8List.fromList(utf8.encode(csv)), fileName: 'users.csv', mimeType: 'text/csv'),
      );
      expect(extracted.blocks, hasLength(2));
      expect(extracted.blocks[0].type, ExtractedBlockType.tableRow);
      expect(extracted.blocks[0].text, contains('Name: Alice "A." Smith'));
      expect(extracted.blocks[1].locationMetadata['rowIndex'], 1);
      expect(extracted.rawText.substring(extracted.blocks[1].startOffset, extracted.blocks[1].endOffset), '102,Bob,,Pending');
    });

    test('auto-detects semicolon and tab delimiters cleanly', () {
      const semiCsv = 'Code;Region;Amount\nERR-404;EU;1250\nERR-500;US;900\n';
      final semiTable = CsvDocumentParser.parseTable(semiCsv);
      expect(semiTable.delimiter, ';');
      expect(semiTable.headers, equals(['Code', 'Region', 'Amount']));
      expect(semiTable.rows[0].cells[0], 'ERR-404');

      const tsv = 'Key\tValue\nmode\toffline\n';
      final tsvTable = CsvDocumentParser.parseTable(tsv, preferredDelimiter: '\t');
      expect(tsvTable.delimiter, '\t');
      expect(tsvTable.rows.single.cells, equals(['mode', 'offline']));
    });
  });

  group('DocumentParserRegistry', () {
    test('resolves TXT, Markdown, and CSV by extension or MIME and rejects unsupported formats', () {
      final registry = DocumentParserRegistry.plainTextDefaults();

      expect(registry.resolve(fileName: 'readme.md', mimeType: 'application/octet-stream')?.id, 'markdown');
      expect(registry.resolve(fileName: 'data.csv', mimeType: 'application/octet-stream')?.id, 'csv');
      expect(registry.resolve(fileName: 'notes.txt', mimeType: 'application/octet-stream')?.id, 'txt');
      expect(registry.resolve(fileName: 'notes', mimeType: 'text/plain')?.id, 'txt');
      expect(registry.resolve(fileName: 'manual.pdf', mimeType: 'application/pdf'), isNull);
      expect(
        registry.isSupported(fileName: 'report.docx', mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
        isFalse,
      );
    });
  });
}
