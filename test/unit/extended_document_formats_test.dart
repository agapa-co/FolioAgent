import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/platform/i_speech_to_text_engine.dart';
import 'package:folio_agent/domain/search/entities/search_hit.dart';
import 'package:folio_agent/services/parsers/parsers.dart';

Uint8List _zipWithContentXml(String contentXml) {
  final archive = Archive();
  final bytes = utf8.encode(contentXml);
  archive.addFile(ArchiveFile('content.xml', bytes.length, bytes));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _buildMinimalWav({required int durationMs, String? embeddedTranscript}) {
  const sampleRate = 16000;
  final numSamples = (sampleRate * durationMs) ~/ 1000;
  final dataLen = numSamples * 2;
  final extra = embeddedTranscript != null ? utf8.encode('FOLIO_TRANSCRIPT:$embeddedTranscript\x00') : <int>[];
  final extraChunkLen = extra.isEmpty ? 0 : (8 + extra.length + (extra.length & 1));
  final totalSize = 36 + dataLen + extraChunkLen;
  final out = BytesBuilder();
  final hdr = ByteData(44);
  // RIFF
  hdr.setUint8(0, 0x52);
  hdr.setUint8(1, 0x49);
  hdr.setUint8(2, 0x46);
  hdr.setUint8(3, 0x46);
  hdr.setUint32(4, totalSize, Endian.little);
  // WAVE
  hdr.setUint8(8, 0x57);
  hdr.setUint8(9, 0x41);
  hdr.setUint8(10, 0x56);
  hdr.setUint8(11, 0x45);
  // fmt
  hdr.setUint8(12, 0x66);
  hdr.setUint8(13, 0x6D);
  hdr.setUint8(14, 0x74);
  hdr.setUint8(15, 0x20);
  hdr.setUint32(16, 16, Endian.little);
  hdr.setUint16(20, 1, Endian.little); // PCM
  hdr.setUint16(22, 1, Endian.little); // Mono
  hdr.setUint32(24, sampleRate, Endian.little);
  hdr.setUint32(28, sampleRate * 2, Endian.little);
  hdr.setUint16(32, 2, Endian.little);
  hdr.setUint16(34, 16, Endian.little);
  // data
  hdr.setUint8(36, 0x64);
  hdr.setUint8(37, 0x61);
  hdr.setUint8(38, 0x74);
  hdr.setUint8(39, 0x61);
  hdr.setUint32(40, dataLen, Endian.little);
  out.add(hdr.buffer.asUint8List());
  out.add(Uint8List(dataLen));
  if (extra.isNotEmpty) {
    final cHdr = ByteData(8);
    cHdr.setUint8(0, 0x49);
    cHdr.setUint8(1, 0x43);
    cHdr.setUint8(2, 0x4D);
    cHdr.setUint8(3, 0x54);
    cHdr.setUint32(4, extra.length, Endian.little);
    out.add(cHdr.buffer.asUint8List());
    out.add(extra);
    if ((extra.length & 1) == 1) out.addByte(0);
  }
  return out.toBytes();
}

class _FakeAsrEngine implements ISpeechToTextEngine {
  @override
  String get engineName => 'FakeWhisper';

  @override
  bool get isReady => true;

  @override
  Future<AudioTranscriptionResult> transcribeBytes({required Uint8List bytes, required String fileName, String? languageHint}) async {
    return const AudioTranscriptionResult(
      durationMs: 12000,
      language: 'en',
      engineName: 'FakeWhisper',
      waveformPeaks: [0.2, 0.7, 0.5, 0.9],
      segments: [
        AudioTranscriptSegment(startMs: 0, endMs: 5000, text: 'Welcome to the offline research briefing.'),
        AudioTranscriptSegment(startMs: 5000, endMs: 12000, text: 'All transcription runs locally with zero telemetry.'),
      ],
    );
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  group('Expanded File Format Coverage (ODF, RTF, Web/Email, Audio)', () {
    test('ODT, ODS, ODP, and RTF parse into shared viewer ASTs and ExtractedDocument blocks', () {
      // ODT
      final odtBytes = _zipWithContentXml(
        '<?xml version="1.0"?>'
        '<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
        'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">'
        '<office:body><office:text>'
        '<text:h text:outline-level="1">Architecture Overview</text:h>'
        '<text:p>FolioAgent supports OpenDocument Text offline.</text:p>'
        '</office:text></office:body></office:document-content>',
      );
      final odtModel = OdtDocumentParser.parseModel(odtBytes);
      expect(odtModel.title, 'Architecture Overview');
      expect(odtModel.nodes, hasLength(2));
      expect(const OdtDocumentParser().parse(DocumentParseInput(bytes: odtBytes, fileName: 'spec.odt', mimeType: '')).blocks, hasLength(2));

      // ODS
      final odsBytes = _zipWithContentXml(
        '<?xml version="1.0"?>'
        '<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
        'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" '
        'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">'
        '<office:body><office:spreadsheet>'
        '<table:table table:name="Metrics">'
        '<table:table-row><table:table-cell><text:p>Metric</text:p></table:table-cell><table:table-cell><text:p>Value</text:p></table:table-cell></table:table-row>'
        '<table:table-row><table:table-cell><text:p>Latency</text:p></table:table-cell><table:table-cell><text:p>12ms</text:p></table:table-cell></table:table-row>'
        '</table:table></office:spreadsheet></office:body></office:document-content>',
      );
      final odsWb = OdsDocumentParser.parseWorkbook(odsBytes);
      expect(odsWb.sheets, hasLength(1));
      expect(odsWb.sheets.first.name, 'Metrics');
      expect(odsWb.sheets.first.rows, hasLength(2));

      // ODP
      final odpBytes = _zipWithContentXml(
        '<?xml version="1.0"?>'
        '<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
        'xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" '
        'xmlns:presentation="urn:oasis:names:tc:opendocument:xmlns:presentation:1.0" '
        'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">'
        '<office:body><office:presentation>'
        '<draw:page draw:name="Slide 1"><draw:frame><draw:text-box><text:p>Roadmap Review</text:p></draw:text-box></draw:frame>'
        '<presentation:notes><draw:frame><draw:text-box><text:p>Speaker note reminder</text:p></draw:text-box></draw:frame></presentation:notes>'
        '</draw:page></office:presentation></office:body></office:document-content>',
      );
      final odpModel = OdpDocumentParser.parsePresentation(odpBytes);
      expect(odpModel.slides, hasLength(1));
      expect(odpModel.slides.first.notes.single.text, 'Speaker note reminder');

      // RTF
      final rtfBytes = Uint8List.fromList(
        utf8.encode(r'{\rtf1\ansi{\fonttbl\f0 Arial;}Hello \b FolioAgent\b0\par Second paragraph with \u9731? star.}'),
      );
      final rtfModel = RtfDocumentParser.parseModel(rtfBytes);
      expect(rtfModel.nodes, hasLength(2));
      expect(rtfModel.rawText, contains('Hello FolioAgent'));
      expect(rtfModel.rawText, isNot(contains('Arial')));
    });

    test('HTML & EML/MBOX strip scripts/remote assets offline with zero network traffic', () async {
      var outbound = 0;
      await HttpOverrides.runZoned(
        () async {
          final htmlBytes = Uint8List.fromList(
            utf8.encode(
              '<html><head><title>Offline Spec</title><script>alert("xss");fetch("https://evil.test")</script>'
              '<style>body{background:url(https://tracker.test/p.png)}</style></head>'
              '<body><h1>Clean Heading</h1><p>Readable offline paragraph.</p><iframe src="https://evil.test"></iframe></body></html>',
            ),
          );
          final webModel = WebPageDocumentParser.parseModel(htmlBytes, fileName: 'spec.html');
          expect(webModel.title, 'Offline Spec');
          expect(webModel.rawText, contains('Clean Heading'));
          expect(webModel.rawText, contains('Readable offline paragraph.'));
          expect(webModel.rawText, isNot(contains('alert')));
          expect(webModel.rawText, isNot(contains('tracker.test')));

          final emlBytes = Uint8List.fromList(
            utf8.encode(
              'From: alice@example.com\r\n'
              'To: bob@example.com\r\n'
              'Subject: Q4 Audit Summary\r\n'
              'Date: Wed, 30 Dec 2026 10:00:00 +0000\r\n'
              'Message-ID: <msg-1@example.com>\r\n'
              'Content-Type: multipart/mixed; boundary="b1"\r\n\r\n'
              '--b1\r\n'
              'Content-Type: text/plain; charset=utf-8\r\n\r\n'
              'Please review the attached audit report.\r\n'
              '--b1\r\n'
              'Content-Type: application/pdf; name="audit.pdf"\r\n'
              'Content-Disposition: attachment; filename="audit.pdf"\r\n\r\n'
              'JVBERi0x\r\n'
              '--b1--\r\n',
            ),
          );
          final emailModel = EmailArchiveDocumentParser.parseModel(emlBytes, fileName: 'audit.eml');
          expect(emailModel.isEmail, isTrue);
          expect(emailModel.emailMessages, hasLength(1));
          expect(emailModel.emailMessages.single.subject, 'Q4 Audit Summary');
          expect(emailModel.emailMessages.single.attachments, ['audit.pdf']);
          expect(emailModel.rawText, contains('Please review the attached audit report.'));
        },
        createHttpClient: (_) {
          outbound += 1;
          throw const SocketException('Network blocked');
        },
      );
      expect(outbound, 0);
    });

    test('AudioDocumentParser extracts WAV duration, timestamped ASR segments, and [mm:ss] SourceAnchor', () async {
      final wavBytes = _buildMinimalWav(durationMs: 2000, embeddedTranscript: 'Offline voice memo note.');
      final parser = AudioDocumentParser(speechToTextEngine: _FakeAsrEngine());
      final extracted = await parser.parse(DocumentParseInput(bytes: wavBytes, fileName: 'memo.wav', mimeType: 'audio/wav'));

      expect(extracted.blocks, hasLength(2));
      expect(extracted.blocks[1].locationMetadata['audioStartMs'], 5000);
      final anchor = SourceAnchor.fromChunkMetadata(
        startOffset: extracted.blocks[1].startOffset,
        endOffset: extracted.blocks[1].endOffset,
        locationMetadataJson: jsonEncode(extracted.blocks[1].locationMetadata),
      );
      expect(anchor.audioStartMs, 5000);
      expect(anchor.displayLabel, '[00:05]');

      final registry = DocumentParserRegistry.defaults();
      expect(registry.isSupported(fileName: 'doc.odt', mimeType: ''), isTrue);
      expect(registry.isSupported(fileName: 'sheet.ods', mimeType: ''), isTrue);
      expect(registry.isSupported(fileName: 'deck.odp', mimeType: ''), isTrue);
      expect(registry.isSupported(fileName: 'memo.rtf', mimeType: ''), isTrue);
      expect(registry.isSupported(fileName: 'page.html', mimeType: ''), isTrue);
      expect(registry.isSupported(fileName: 'mail.eml', mimeType: ''), isTrue);
      expect(registry.isSupported(fileName: 'voice.mp3', mimeType: ''), isTrue);
    });
  });
}
