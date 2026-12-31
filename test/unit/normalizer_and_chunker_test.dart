import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/services/indexing/structure_aware_chunker.dart';
import 'package:folio_agent/services/indexing/text_normalizer.dart';
import 'package:folio_agent/services/parsers/parsers.dart';

void main() {
  group('TextNormalizer offset preservation', () {
    const normalizer = TextNormalizer();

    test('maps normalized ranges back to exact raw character offsets across CRLF and collapsed spaces', () {
      const raw = '   Hello   \t  MQTT\r\n\r\n  Broker   TLS 1.3  ';
      final normalized = normalizer.normalize(raw, baseOffset: 100);

      expect(normalized.text, 'Hello MQTT\n\nBroker TLS 1.3');
      expect(normalized.originalOffsets.length, normalized.text.length + 1);

      final mqttIdx = normalized.text.indexOf('MQTT');
      final mqttRange = normalized.mapRangeToOriginal(mqttIdx, mqttIdx + 4);
      expect(raw.substring(mqttRange.start - 100, mqttRange.end - 100), 'MQTT');

      final tlsIdx = normalized.text.indexOf('TLS 1.3');
      final tlsRange = normalized.mapRangeToOriginal(tlsIdx, tlsIdx + 7);
      expect(raw.substring(tlsRange.start - 100, tlsRange.end - 100), 'TLS 1.3');
    });

    test('preserves Persian ZWNJ (U+200C) while stripping BOM and control artifacts', () {
      const persian = '\uFEFFمی\u200Cخواهم   جستجو   کنم';
      final normalized = normalizer.normalize(persian);
      expect(normalized.text, 'می\u200Cخواهم جستجو کنم');
      expect(normalized.text.contains('\u200C'), isTrue);
    });
  });

  group('StructureAwareChunker', () {
    test('splits Markdown cleanly on heading boundaries and retains heading & offset metadata', () {
      const md =
          '# Section One\n\nParagraph in section one about offline indexing.\n\n'
          '## Section Two\n\nParagraph in section two about SQLite FTS5.\n';
      final parsed = const MarkdownDocumentParser().parse(
        DocumentParseInput(bytes: Uint8List.fromList(utf8.encode(md)), fileName: 'guide.md', mimeType: 'text/markdown'),
      );

      final chunks = const StructureAwareChunker().chunk(documentId: 'doc-md', document: parsed);
      expect(chunks, hasLength(2));

      expect(chunks[0].heading, 'Section One');
      expect(chunks[0].extractedText, contains('offline indexing'));
      expect(chunks[0].extractedText, isNot(contains('SQLite FTS5')));
      expect(md.substring(chunks[0].startOffset!, chunks[0].endOffset!), contains('offline indexing'));

      expect(chunks[1].heading, 'Section Two');
      expect(chunks[1].extractedText, contains('SQLite FTS5'));
      final meta1 = jsonDecode(chunks[1].locationMetadata!) as Map<String, dynamic>;
      expect(meta1['sectionAnchor'], 'section-two');
      expect(meta1['lineStart'], 5);
    });

    test('splits oversized single paragraphs with overlap while keeping accurate source offsets', () {
      final sentence = 'The quick brown fox jumps over the lazy local index node. ';
      final longParagraph = List.filled(40, sentence).join(); // ~2320 chars
      final parsed = const TxtDocumentParser().parse(
        DocumentParseInput(bytes: Uint8List.fromList(utf8.encode(longParagraph)), fileName: 'long.txt', mimeType: 'text/plain'),
      );

      const chunker = StructureAwareChunker(config: ChunkingConfig(targetChunkChars: 500, maxChunkChars: 700, overlapChars: 100));
      final chunks = chunker.chunk(documentId: 'doc-long', document: parsed);

      expect(chunks.length, greaterThanOrEqualTo(4));
      for (var i = 0; i < chunks.length; i++) {
        final chunk = chunks[i];
        expect(chunk.chunkIndex, i);
        expect(chunk.startOffset, isNotNull);
        expect(chunk.endOffset, isNotNull);
        expect(chunk.endOffset!, greaterThan(chunk.startOffset!));
        // Raw substring matches chunk text verbatim for clean whitespace input.
        expect(longParagraph.substring(chunk.startOffset!, chunk.endOffset!), chunk.extractedText);
      }

      // Consecutive chunks overlap in source character offsets.
      expect(chunks[1].startOffset!, lessThan(chunks[0].endOffset!));
    });

    test('groups CSV rows without splitting mid-row and preserves row ranges & headers', () {
      final rows = List.generate(30, (i) => '$i,Item_$i,Category_${i % 3},${(i + 1) * 100}').join('\n');
      final csv = 'ID,Name,Category,Price\n$rows\n';
      final parsed = const CsvDocumentParser().parse(
        DocumentParseInput(bytes: Uint8List.fromList(utf8.encode(csv)), fileName: 'catalog.csv', mimeType: 'text/csv'),
      );

      const chunker = StructureAwareChunker(config: ChunkingConfig(targetChunkChars: 400, maxChunkChars: 600, overlapChars: 50));
      final chunks = chunker.chunk(documentId: 'doc-csv', document: parsed);

      expect(chunks.length, greaterThan(1));
      var expectedNextRow = 0;
      for (final chunk in chunks) {
        final meta = jsonDecode(chunk.locationMetadata!) as Map<String, dynamic>;
        expect(meta['kind'], 'csv');
        expect(meta['rowStart'], expectedNextRow);
        final rowEnd = meta['rowEnd'] as int;
        expect(rowEnd, greaterThanOrEqualTo(expectedNextRow));
        // Exactly 1 line per CSV row inside chunk text.
        final lineCount = chunk.extractedText.split('\n').length;
        expect(lineCount, rowEnd - expectedNextRow + 1);
        expectedNextRow = rowEnd + 1;
      }
      expect(expectedNextRow, 30);
    });
  });
}
