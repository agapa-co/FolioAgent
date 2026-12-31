import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Builds genuine, spec-compliant PDF 1.4 documents and OOXML `.docx` archives
/// in memory so tests exercise real native PDFium (`pdfrx_engine`) and
/// real OOXML ZIP + XML parsing without checking binary blobs into git.
class Phase3FixtureBuilders {
  const Phase3FixtureBuilders._();

  /// Builds a valid multi-page PDF 1.4 byte buffer with optional `/Info`
  /// metadata and `/Outlines` bookmark entries pointing to 1-based page numbers.
  ///
  /// Passing an empty string for a page's text produces a genuine empty-text /
  /// scanned-like page with zero text operators.
  static Uint8List buildPdf({
    required List<String> pageTexts,
    String? title,
    String? author,
    String? subject,
    List<({String title, int pageNumber})> bookmarks = const [],
  }) {
    assert(pageTexts.isNotEmpty);

    // Object numbering:
    // 1: Catalog
    // 2: Pages
    // 3: Font (Helvetica)
    // 4..4+2*N-1: Page i (even) and Content stream i (odd)
    // Next: Optional Outlines root + Outline items
    // Last: Optional Info dictionary
    final objects = <int, String>{};
    final pageCount = pageTexts.length;
    final pageObjectIds = <int>[];
    var nextObjId = 4;

    for (var i = 0; i < pageCount; i++) {
      final pageObjId = nextObjId++;
      final contentObjId = nextObjId++;
      pageObjectIds.add(pageObjId);

      final text = pageTexts[i];
      final streamBuf = StringBuffer();
      if (text.trim().isNotEmpty) {
        final lines = text.split('\n');
        streamBuf.writeln('BT');
        streamBuf.writeln('/F1 12 Tf');
        streamBuf.writeln('72 740 Td');
        streamBuf.writeln('16 TL');
        for (var l = 0; l < lines.length; l++) {
          final escaped = _escapePdfLiteral(lines[l]);
          if (l == 0) {
            streamBuf.writeln('($escaped) Tj');
          } else {
            streamBuf.writeln('T* ($escaped) Tj');
          }
        }
        streamBuf.writeln('ET');
      }
      final streamStr = streamBuf.toString();
      final streamBytesLen = utf8.encode(streamStr).length;

      objects[pageObjId] =
          '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
          '/Resources << /Font << /F1 3 0 R >> >> '
          '/Contents $contentObjId 0 R >>';
      objects[contentObjId] = '<< /Length $streamBytesLen >>\nstream\n$streamStr\nendstream';
    }

    int? outlinesObjId;
    if (bookmarks.isNotEmpty) {
      outlinesObjId = nextObjId++;
      final itemIds = [for (var i = 0; i < bookmarks.length; i++) nextObjId++];
      objects[outlinesObjId] = '<< /Type /Outlines /First ${itemIds.first} 0 R /Last ${itemIds.last} 0 R /Count ${bookmarks.length} >>';
      for (var i = 0; i < bookmarks.length; i++) {
        final b = bookmarks[i];
        final targetPageObj = pageObjectIds[(b.pageNumber - 1).clamp(0, pageCount - 1)];
        final prevPart = i > 0 ? ' /Prev ${itemIds[i - 1]} 0 R' : '';
        final nextPart = i + 1 < bookmarks.length ? ' /Next ${itemIds[i + 1]} 0 R' : '';
        objects[itemIds[i]] =
            '<< /Title (${_escapePdfLiteral(b.title)}) /Parent $outlinesObjId 0 R'
            '$prevPart$nextPart /Dest [$targetPageObj 0 R /Fit] >>';
      }
    }

    int? infoObjId;
    if (title != null || author != null || subject != null) {
      infoObjId = nextObjId++;
      final entries = <String>[
        if (title != null) '/Title (${_escapePdfLiteral(title)})',
        if (author != null) '/Author (${_escapePdfLiteral(author)})',
        if (subject != null) '/Subject (${_escapePdfLiteral(subject)})',
      ];
      objects[infoObjId] = '<< ${entries.join(' ')} >>';
    }

    final outlinesRef = outlinesObjId != null ? ' /Outlines $outlinesObjId 0 R' : '';
    objects[1] = '<< /Type /Catalog /Pages 2 0 R$outlinesRef >>';
    objects[2] = '<< /Type /Pages /Kids [${pageObjectIds.map((id) => '$id 0 R').join(' ')}] /Count $pageCount >>';
    objects[3] = '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>';

    final out = BytesBuilder(copy: false);
    void writeAscii(String s) => out.add(latin1.encode(s));

    writeAscii('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n');

    final maxId = nextObjId - 1;
    final offsets = List<int>.filled(maxId + 1, 0);
    for (var id = 1; id <= maxId; id++) {
      offsets[id] = out.length;
      writeAscii('$id 0 obj\n${objects[id]}\nendobj\n');
    }

    final xrefOffset = out.length;
    writeAscii('xref\n0 ${maxId + 1}\n');
    writeAscii('0000000000 65535 f \n');
    for (var id = 1; id <= maxId; id++) {
      final padded = offsets[id].toString().padLeft(10, '0');
      writeAscii('$padded 00000 n \n');
    }

    final infoRef = infoObjId != null ? ' /Info $infoObjId 0 R' : '';
    writeAscii('trailer\n<< /Size ${maxId + 1} /Root 1 0 R$infoRef >>\nstartxref\n$xrefOffset\n%%EOF\n');
    return out.takeBytes();
  }

  /// Builds a genuine OOXML `.docx` archive with `docProps/core.xml`,
  /// `word/styles.xml`, and `word/document.xml`.
  static Uint8List buildDocx({
    String? title,
    String? author,
    String? subject,
    required String documentBodyXml,
    String? stylesXml,
    Map<String, String> extraEntries = const {},
  }) {
    final archive = Archive();

    void addXml(String path, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }

    addXml(
      '[Content_Types].xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
          '</Types>',
    );

    addXml(
      '_rels/.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
          '</Relationships>',
    );

    addXml(
      'docProps/core.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
          'xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '${title != null ? '<dc:title>$title</dc:title>' : ''}'
          '${author != null ? '<dc:creator>$author</dc:creator>' : ''}'
          '${subject != null ? '<dc:subject>$subject</dc:subject>' : ''}'
          '</cp:coreProperties>',
    );

    addXml(
      'word/styles.xml',
      stylesXml ??
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
              '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
              '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:pPr><w:outlineLvl w:val="0"/></w:pPr></w:style>'
              '<w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:pPr><w:outlineLvl w:val="1"/></w:pPr></w:style>'
              '<w:style w:type="paragraph" w:styleId="CustomSubheading"><w:name w:val="Custom Subheading"/><w:basedOn w:val="Heading2"/></w:style>'
              '</w:styles>',
    );

    addXml(
      'word/document.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
          '<w:body>$documentBodyXml</w:body>'
          '</w:document>',
    );

    for (final entry in extraEntries.entries) {
      addXml(entry.key, entry.value);
    }

    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  static String _escapePdfLiteral(String input) {
    return input.replaceAll(r'\', r'\\').replaceAll('(', r'\(').replaceAll(')', r'\)');
  }
}
