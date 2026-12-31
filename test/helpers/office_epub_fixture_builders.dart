import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:folio_agent/domain/platform/i_document_renderer.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/parsers/common/image_codec_utils.dart';

/// Cell specification for [Phase4FixtureBuilders.buildXlsx].
class XlsxFixtureCell {
  final String ref;
  final String? sharedString;
  final String? inlineString;
  final num? number;
  final bool? booleanValue;
  final int? styleIndex;
  final String? formula;
  final String? cachedValue;

  const XlsxFixtureCell.shared(this.ref, String value)
    : sharedString = value,
      inlineString = null,
      number = null,
      booleanValue = null,
      styleIndex = null,
      formula = null,
      cachedValue = null;

  const XlsxFixtureCell.inline(this.ref, String value)
    : sharedString = null,
      inlineString = value,
      number = null,
      booleanValue = null,
      styleIndex = null,
      formula = null,
      cachedValue = null;

  const XlsxFixtureCell.num(this.ref, num value, {this.styleIndex})
    : sharedString = null,
      inlineString = null,
      number = value,
      booleanValue = null,
      formula = null,
      cachedValue = null;

  const XlsxFixtureCell.boolCell(this.ref, bool value)
    : sharedString = null,
      inlineString = null,
      number = null,
      booleanValue = value,
      styleIndex = null,
      formula = null,
      cachedValue = null;

  const XlsxFixtureCell.formula(this.ref, String expr, {this.cachedValue})
    : sharedString = null,
      inlineString = null,
      number = null,
      booleanValue = null,
      styleIndex = null,
      formula = expr;
}

/// Worksheet specification for [Phase4FixtureBuilders.buildXlsx].
class XlsxFixtureSheet {
  final String name;
  final List<List<XlsxFixtureCell>> rows;

  const XlsxFixtureSheet({required this.name, required this.rows});
}

/// Slide specification for [Phase4FixtureBuilders.buildPptx].
class PptxFixtureSlide {
  final String? title;
  final String? subtitle;
  final List<({String text, bool isBullet, int level})> bodyItems;
  final List<String> groupedTexts;
  final List<List<String>> tableRows;
  final List<String> notes;

  const PptxFixtureSlide({
    this.title,
    this.subtitle,
    this.bodyItems = const [],
    this.groupedTexts = const [],
    this.tableRows = const [],
    this.notes = const [],
  });
}

/// Chapter specification for [Phase4FixtureBuilders.buildEpub].
class EpubFixtureChapter {
  final String fileName;
  final String title;
  final String bodyHtml;
  final bool rawMalformedHtml;

  const EpubFixtureChapter({required this.fileName, required this.title, required this.bodyHtml, this.rawMalformedHtml = false});
}

/// Programmatic builders for OOXML `.xlsx`, `.pptx`, `.epub`, readable
/// OCR `.bmp` images, and deterministic test fakes.
class Phase4FixtureBuilders {
  const Phase4FixtureBuilders._();

  /// Builds a genuine OOXML `.xlsx` archive with shared strings, date styles,
  /// formulas, multiple worksheets, and optional extra ZIP entries.
  static Uint8List buildXlsx({
    required List<XlsxFixtureSheet> sheets,
    String? title,
    String? author,
    Map<String, List<int>> extraEntries = const {},
  }) {
    final archive = Archive();
    void addXml(String path, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }

    final sharedStrings = <String>[];
    final sharedMap = <String, int>{};
    int intern(String text) {
      return sharedMap.putIfAbsent(text, () {
        final idx = sharedStrings.length;
        sharedStrings.add(text);
        return idx;
      });
    }

    // Pre-intern all shared strings.
    for (final sheet in sheets) {
      for (final row in sheet.rows) {
        for (final cell in row) {
          if (cell.sharedString != null) {
            intern(cell.sharedString!);
          }
        }
      }
    }

    final sheetOverrides = StringBuffer();
    final workbookSheets = StringBuffer();
    final workbookRels = StringBuffer();
    for (var i = 0; i < sheets.length; i++) {
      final num = i + 1;
      sheetOverrides.write(
        '<Override PartName="/xl/worksheets/sheet$num.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>',
      );
      workbookSheets.write('<sheet name="${_xmlEscape(sheets[i].name)}" sheetId="$num" r:id="rId$num"/>');
      workbookRels.write(
        '<Relationship Id="rId$num" '
        'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" '
        'Target="worksheets/sheet$num.xml"/>',
      );
    }

    addXml(
      '[Content_Types].xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
          '<Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>'
          '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
          '$sheetOverrides'
          '</Types>',
    );

    addXml(
      '_rels/.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
          '</Relationships>',
    );

    addXml(
      'docProps/core.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
          'xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '${title != null ? '<dc:title>${_xmlEscape(title)}</dc:title>' : ''}'
          '${author != null ? '<dc:creator>${_xmlEscape(author)}</dc:creator>' : ''}'
          '</cp:coreProperties>',
    );

    addXml(
      'xl/workbook.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
          '<sheets>$workbookSheets</sheets>'
          '</workbook>',
    );

    addXml(
      'xl/_rels/workbook.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '$workbookRels'
          '</Relationships>',
    );

    // Style index 0 = general, Style index 1 = built-in short date (numFmtId 14).
    addXml(
      'xl/styles.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
          '<cellXfs count="2">'
          '<xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>'
          '<xf numFmtId="14" fontId="0" fillId="0" borderId="0" applyNumberFormat="1"/>'
          '</cellXfs>'
          '</styleSheet>',
    );

    final sstBuf = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write(
        '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'count="${sharedStrings.length}" uniqueCount="${sharedStrings.length}">',
      );
    for (final s in sharedStrings) {
      sstBuf.write('<si><t>${_xmlEscape(s)}</t></si>');
    }
    sstBuf.write('</sst>');
    addXml('xl/sharedStrings.xml', sstBuf.toString());

    for (var sIdx = 0; sIdx < sheets.length; sIdx++) {
      final sheet = sheets[sIdx];
      final rowsBuf = StringBuffer();
      for (var rIdx = 0; rIdx < sheet.rows.length; rIdx++) {
        final rowNum = rIdx + 1;
        rowsBuf.write('<row r="$rowNum">');
        for (final cell in sheet.rows[rIdx]) {
          final styleAttr = cell.styleIndex != null ? ' s="${cell.styleIndex}"' : '';
          if (cell.sharedString != null) {
            rowsBuf.write('<c r="${cell.ref}" t="s"$styleAttr><v>${sharedMap[cell.sharedString!]}</v></c>');
          } else if (cell.inlineString != null) {
            rowsBuf.write('<c r="${cell.ref}" t="inlineStr"$styleAttr><is><t>${_xmlEscape(cell.inlineString!)}</t></is></c>');
          } else if (cell.booleanValue != null) {
            rowsBuf.write('<c r="${cell.ref}" t="b"$styleAttr><v>${cell.booleanValue! ? 1 : 0}</v></c>');
          } else if (cell.formula != null) {
            final cached = cell.cachedValue != null ? '<v>${_xmlEscape(cell.cachedValue!)}</v>' : '';
            rowsBuf.write('<c r="${cell.ref}"$styleAttr><f>${_xmlEscape(cell.formula!)}</f>$cached</c>');
          } else if (cell.number != null) {
            rowsBuf.write('<c r="${cell.ref}"$styleAttr><v>${cell.number}</v></c>');
          }
        }
        rowsBuf.write('</row>');
      }
      addXml(
        'xl/worksheets/sheet${sIdx + 1}.xml',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
            '<sheetData>$rowsBuf</sheetData>'
            '</worksheet>',
      );
    }

    for (final entry in extraEntries.entries) {
      archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }

    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// Builds a genuine OOXML `.pptx` archive with slides, titles, subtitles,
  /// bullets, grouped shapes, `<a:tbl>` tables, slide-number fields, and speaker notes.
  static Uint8List buildPptx({
    required List<PptxFixtureSlide> slides,
    String? title,
    String? author,
    String? subject,
    Map<String, List<int>> extraEntries = const {},
  }) {
    final archive = Archive();
    void addXml(String path, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }

    final sldIdList = StringBuffer();
    final presRels = StringBuffer();
    for (var i = 0; i < slides.length; i++) {
      final n = i + 1;
      sldIdList.write('<p:sldId id="${255 + n}" r:id="rId$n"/>');
      presRels.write(
        '<Relationship Id="rId$n" '
        'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" '
        'Target="slides/slide$n.xml"/>',
      );
    }

    addXml(
      '[Content_Types].xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>'
          '</Types>',
    );

    addXml(
      '_rels/.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>'
          '</Relationships>',
    );

    addXml(
      'docProps/core.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
          'xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '${title != null ? '<dc:title>${_xmlEscape(title)}</dc:title>' : ''}'
          '${author != null ? '<dc:creator>${_xmlEscape(author)}</dc:creator>' : ''}'
          '${subject != null ? '<dc:subject>${_xmlEscape(subject)}</dc:subject>' : ''}'
          '</cp:coreProperties>',
    );

    addXml(
      'ppt/presentation.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
          '<p:sldIdLst>$sldIdList</p:sldIdLst>'
          '</p:presentation>',
    );

    addXml(
      'ppt/_rels/presentation.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '$presRels'
          '</Relationships>',
    );

    for (var i = 0; i < slides.length; i++) {
      final n = i + 1;
      final s = slides[i];
      final shapes = StringBuffer();

      if (s.title != null) {
        shapes.write(
          '<p:sp><p:nvSpPr><p:cNvPr id="2" name="Title"/><p:cNvSpPr/><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>'
          '<p:txBody><a:p><a:r><a:t>${_xmlEscape(s.title!)}</a:t></a:r></a:p></p:txBody></p:sp>',
        );
      }

      if (s.subtitle != null) {
        shapes.write(
          '<p:sp><p:nvSpPr><p:cNvPr id="3" name="Subtitle"/><p:cNvSpPr/><p:nvPr><p:ph type="subTitle"/></p:nvPr></p:nvSpPr>'
          '<p:txBody><a:p><a:r><a:t>${_xmlEscape(s.subtitle!)}</a:t></a:r></a:p></p:txBody></p:sp>',
        );
      }

      if (s.bodyItems.isNotEmpty) {
        final paras = StringBuffer();
        for (final item in s.bodyItems) {
          final bulletXml = item.isBullet ? '<a:pPr lvl="${item.level}"><a:buChar char="•"/></a:pPr>' : '';
          paras.write('<a:p>$bulletXml<a:r><a:t>${_xmlEscape(item.text)}</a:t></a:r></a:p>');
        }
        shapes.write(
          '<p:sp><p:nvSpPr><p:cNvPr id="4" name="Content"/><p:cNvSpPr/><p:nvPr><p:ph type="body"/></p:nvPr></p:nvSpPr>'
          '<p:txBody>$paras</p:txBody></p:sp>',
        );
      }

      if (s.groupedTexts.isNotEmpty) {
        final grpShapes = StringBuffer();
        for (var g = 0; g < s.groupedTexts.length; g++) {
          grpShapes.write(
            '<p:sp><p:nvSpPr><p:cNvPr id="${20 + g}" name="GroupText$g"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>'
            '<p:txBody><a:p><a:r><a:t>${_xmlEscape(s.groupedTexts[g])}</a:t></a:r></a:p></p:txBody></p:sp>',
          );
        }
        shapes.write('<p:grpSp><p:nvGrpSpPr/><p:grpSpPr/>$grpShapes</p:grpSp>');
      }

      if (s.tableRows.isNotEmpty) {
        final trBuf = StringBuffer();
        for (final row in s.tableRows) {
          trBuf.write('<a:tr>');
          for (final cell in row) {
            trBuf.write('<a:tc><a:txBody><a:p><a:r><a:t>${_xmlEscape(cell)}</a:t></a:r></a:p></a:txBody></a:tc>');
          }
          trBuf.write('</a:tr>');
        }
        shapes.write('<p:graphicFrame><a:graphic><a:graphicData><a:tbl>$trBuf</a:tbl></a:graphicData></a:graphic></p:graphicFrame>');
      }

      // Slide number placeholder (should be ignored by PptxDocumentParser).
      shapes.write(
        '<p:sp><p:nvSpPr><p:cNvPr id="99" name="Slide Number"/><p:cNvSpPr/><p:nvPr><p:ph type="sldNum"/></p:nvPr></p:nvSpPr>'
        '<p:txBody><a:p><a:fld type="slidenum"><a:t>$n</a:t></a:fld></a:p></p:txBody></p:sp>',
      );

      addXml(
        'ppt/slides/slide$n.xml',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
            'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
            '<p:cSld><p:spTree>$shapes</p:spTree></p:cSld>'
            '</p:sld>',
      );

      if (s.notes.isNotEmpty) {
        addXml(
          'ppt/slides/_rels/slide$n.xml.rels',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
              '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
              '<Relationship Id="rIdNotes1" '
              'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide" '
              'Target="../notesSlides/notesSlide$n.xml"/>'
              '</Relationships>',
        );

        final noteParas = s.notes.map((line) => '<a:p><a:r><a:t>${_xmlEscape(line)}</a:t></a:r></a:p>').join();
        addXml(
          'ppt/notesSlides/notesSlide$n.xml',
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
              '<p:notes xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
              'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
              '<p:cSld><p:spTree>'
              '<p:sp><p:nvSpPr><p:cNvPr id="2" name="Notes"/><p:cNvSpPr/><p:nvPr><p:ph type="body"/></p:nvPr></p:nvSpPr>'
              '<p:txBody>$noteParas</p:txBody></p:sp>'
              '<p:sp><p:nvSpPr><p:cNvPr id="3" name="SlideNum"/><p:cNvSpPr/><p:nvPr><p:ph type="sldNum"/></p:nvPr></p:nvSpPr>'
              '<p:txBody><a:p><a:fld type="slidenum"><a:t>$n</a:t></a:fld></a:p></p:txBody></p:sp>'
              '</p:spTree></p:cSld></p:notes>',
        );
      }
    }

    for (final entry in extraEntries.entries) {
      archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }

    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// Builds a genuine EPUB 3 (Nav) or EPUB 2 (NCX) archive with optional DRM
  /// or harmless font-obfuscation `META-INF/encryption.xml`.
  static Uint8List buildEpub({
    required List<EpubFixtureChapter> chapters,
    String title = 'Offline Handbook',
    String? author = 'Folio Authors',
    String language = 'en',
    String? description,
    bool useEpub3Nav = true,
    String? encryptionXml,
  }) {
    final archive = Archive();
    void addText(String path, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }

    addText('mimetype', 'application/epub+zip');
    addText(
      'META-INF/container.xml',
      '<?xml version="1.0" encoding="UTF-8"?>'
          '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
          '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>'
          '</container>',
    );

    if (encryptionXml != null) {
      addText('META-INF/encryption.xml', encryptionXml);
    }

    final manifest = StringBuffer();
    final spine = StringBuffer();
    final navItems = StringBuffer();
    final ncxPoints = StringBuffer();

    if (useEpub3Nav) {
      manifest.write('<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>');
    } else {
      manifest.write('<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>');
    }

    for (var i = 0; i < chapters.length; i++) {
      final ch = chapters[i];
      final id = 'ch${i + 1}';
      manifest.write('<item id="$id" href="${ch.fileName}" media-type="application/xhtml+xml"/>');
      spine.write('<itemref idref="$id"/>');
      navItems.write('<li><a href="${ch.fileName}">${_xmlEscape(ch.title)}</a></li>');
      ncxPoints.write(
        '<navPoint id="np${i + 1}" playOrder="${i + 1}">'
        '<navLabel><text>${_xmlEscape(ch.title)}</text></navLabel>'
        '<content src="${ch.fileName}"/>'
        '</navPoint>',
      );

      final chapterContent = ch.rawMalformedHtml
          ? '<html><body>${ch.bodyHtml}</body></html>'
          : '<?xml version="1.0" encoding="UTF-8"?>'
                '<html xmlns="http://www.w3.org/1999/xhtml">'
                '<head><title>${_xmlEscape(ch.title)}</title></head>'
                '<body>${ch.bodyHtml}</body>'
                '</html>';
      addText('OEBPS/${ch.fileName}', chapterContent);
    }

    if (useEpub3Nav) {
      addText(
        'OEBPS/nav.xhtml',
        '<?xml version="1.0" encoding="UTF-8"?>'
            '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
            '<head><title>Table of Contents</title></head>'
            '<body><nav epub:type="toc"><ol>$navItems</ol></nav></body>'
            '</html>',
      );
    } else {
      addText(
        'OEBPS/toc.ncx',
        '<?xml version="1.0" encoding="UTF-8"?>'
            '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">'
            '<navMap>$ncxPoints</navMap>'
            '</ncx>',
      );
    }

    final tocAttr = useEpub3Nav ? '' : ' toc="ncx"';
    addText(
      'OEBPS/content.opf',
      '<?xml version="1.0" encoding="UTF-8"?>'
          '<package xmlns="http://www.idpf.org/2007/opf" version="${useEpub3Nav ? '3.0' : '2.0'}">'
          '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '<dc:title>${_xmlEscape(title)}</dc:title>'
          '${author != null ? '<dc:creator>${_xmlEscape(author)}</dc:creator>' : ''}'
          '<dc:language>${_xmlEscape(language)}</dc:language>'
          '${description != null ? '<dc:description>${_xmlEscape(description)}</dc:description>' : ''}'
          '</metadata>'
          '<manifest>$manifest</manifest>'
          '<spine$tocAttr>$spine</spine>'
          '</package>',
    );

    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// Renders crisp uppercase 5x7 block-font text in pure black on white into a
  /// valid uncompressed 24-bit BMP image readable by both Flutter `Image.memory`
  /// and real local Tesseract OCR.
  static Uint8List buildTextBmp(String text, {int scale = 6, int padding = 32}) {
    final upper = text.toUpperCase();
    const glyphW = 5;
    const glyphH = 7;
    const spacing = 2;

    final charPixelW = (glyphW + spacing) * scale;
    final width = (padding * 2 + upper.length * charPixelW).clamp(64, 4096);
    final height = (padding * 2 + glyphH * scale).clamp(64, 1024);

    // Fill BGRA canvas with opaque white.
    final bgra = Uint8List(width * height * 4);
    bgra.fillRange(0, bgra.length, 0xFF);

    for (var i = 0; i < upper.length; i++) {
      final rows = _font5x7[upper[i]];
      if (rows == null) continue;
      final baseX = padding + i * charPixelW;
      for (var gy = 0; gy < glyphH; gy++) {
        final pattern = rows[gy];
        for (var gx = 0; gx < glyphW; gx++) {
          if (pattern[gx] != '#') continue;
          for (var sy = 0; sy < scale; sy++) {
            final py = padding + gy * scale + sy;
            if (py < 0 || py >= height) continue;
            for (var sx = 0; sx < scale; sx++) {
              final px = baseX + gx * scale + sx;
              if (px < 0 || px >= width) continue;
              final offset = (py * width + px) * 4;
              bgra[offset] = 0; // B
              bgra[offset + 1] = 0; // G
              bgra[offset + 2] = 0; // R
              bgra[offset + 3] = 255; // A
            }
          }
        }
      }
    }

    return ImageCodecUtils.encodeBgraToBmp(bgra, width: width, height: height);
  }

  static String _xmlEscape(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll("'", '&apos;');

  static const Map<String, List<String>> _font5x7 = {
    'A': [' ### ', '#   #', '#   #', '#####', '#   #', '#   #', '#   #'],
    'B': ['#### ', '#   #', '#   #', '#### ', '#   #', '#   #', '#### '],
    'C': [' ####', '#    ', '#    ', '#    ', '#    ', '#    ', ' ####'],
    'D': ['#### ', '#   #', '#   #', '#   #', '#   #', '#   #', '#### '],
    'E': ['#####', '#    ', '#    ', '#### ', '#    ', '#    ', '#####'],
    'F': ['#####', '#    ', '#    ', '#### ', '#    ', '#    ', '#    '],
    'G': [' ####', '#    ', '#    ', '# ###', '#   #', '#   #', ' ####'],
    'H': ['#   #', '#   #', '#   #', '#####', '#   #', '#   #', '#   #'],
    'I': ['#####', '  #  ', '  #  ', '  #  ', '  #  ', '  #  ', '#####'],
    'J': ['  ###', '   # ', '   # ', '   # ', '#  # ', '#  # ', ' ##  '],
    'K': ['#   #', '#  # ', '# #  ', '##   ', '# #  ', '#  # ', '#   #'],
    'L': ['#    ', '#    ', '#    ', '#    ', '#    ', '#    ', '#####'],
    'M': ['#   #', '## ##', '# # #', '# # #', '#   #', '#   #', '#   #'],
    'N': ['#   #', '##  #', '# # #', '#  ##', '#   #', '#   #', '#   #'],
    'O': [' ### ', '#   #', '#   #', '#   #', '#   #', '#   #', ' ### '],
    'P': ['#### ', '#   #', '#   #', '#### ', '#    ', '#    ', '#    '],
    'Q': [' ### ', '#   #', '#   #', '#   #', '# # #', '#  # ', ' ## #'],
    'R': ['#### ', '#   #', '#   #', '#### ', '# #  ', '#  # ', '#   #'],
    'S': [' ####', '#    ', '#    ', ' ### ', '    #', '    #', '#### '],
    'T': ['#####', '  #  ', '  #  ', '  #  ', '  #  ', '  #  ', '  #  '],
    'U': ['#   #', '#   #', '#   #', '#   #', '#   #', '#   #', ' ### '],
    'V': ['#   #', '#   #', '#   #', '#   #', ' # # ', ' # # ', '  #  '],
    'W': ['#   #', '#   #', '#   #', '# # #', '# # #', '## ##', '#   #'],
    'X': ['#   #', '#   #', ' # # ', '  #  ', ' # # ', '#   #', '#   #'],
    'Y': ['#   #', '#   #', ' # # ', '  #  ', '  #  ', '  #  ', '  #  '],
    'Z': ['#####', '    #', '   # ', '  #  ', ' #   ', '#    ', '#####'],
    '0': [' ### ', '#   #', '#   #', '#   #', '#   #', '#   #', ' ### '],
    '1': ['  #  ', ' ##  ', '  #  ', '  #  ', '  #  ', '  #  ', '#####'],
    '2': [' ### ', '#   #', '    #', '  ## ', ' #   ', '#    ', '#####'],
    '3': ['#### ', '    #', '    #', ' ### ', '    #', '    #', '#### '],
    '4': ['#   #', '#   #', '#   #', '#####', '    #', '    #', '    #'],
    '5': ['#####', '#    ', '#### ', '    #', '    #', '#   #', ' ### '],
    '6': [' ### ', '#    ', '#### ', '#   #', '#   #', '#   #', ' ### '],
    '7': ['#####', '    #', '   # ', '  #  ', ' #   ', ' #   ', ' #   '],
    '8': [' ### ', '#   #', '#   #', ' ### ', '#   #', '#   #', ' ### '],
    '9': [' ### ', '#   #', '#   #', ' ####', '    #', '   # ', ' ##  '],
    '-': ['     ', '     ', '     ', '#####', '     ', '     ', '     '],
    ' ': ['     ', '     ', '     ', '     ', '     ', '     ', '     '],
  };
}

/// Deterministic offline [IOcrEngine] fake for unit, data, and widget tests.
class FakeOcrEngine implements IOcrEngine {
  FakeOcrEngine({
    this.isAvailable = true,
    this.statusMessage = 'Ready offline (2 local language packs)',
    this.availableLanguages = const [
      OcrLanguagePack(code: 'eng', displayName: 'English', isInstalled: true, source: 'Test pack'),
      OcrLanguagePack(code: 'ara', displayName: 'Arabic', isInstalled: true, source: 'Test pack'),
      OcrLanguagePack(code: 'fas', displayName: 'Persian (Farsi)', isInstalled: true, source: 'Test pack'),
    ],
    this.onRecognize,
    this.defaultResult,
  });

  final bool isAvailable;
  final String? statusMessage;
  final List<OcrLanguagePack> availableLanguages;
  final Future<OcrResult> Function(OcrImageInput input, List<String> languages)? onRecognize;
  final OcrResult? defaultResult;

  final List<OcrImageInput> recognizedInputs = [];
  final List<List<String>> requestedLanguages = [];

  @override
  String get engineName => 'Fake Offline OCR';

  @override
  Future<OcrEngineStatus> getStatus() async => OcrEngineStatus(
    isAvailable: isAvailable,
    engineName: engineName,
    statusMessage: statusMessage,
    availableLanguages: availableLanguages,
  );

  @override
  Future<List<OcrLanguagePack>> getAvailableLanguages() async => availableLanguages;

  @override
  Future<OcrResult> recognize(OcrImageInput input, {List<String> languages = const ['eng']}) async {
    recognizedInputs.add(input);
    requestedLanguages.add(List<String>.of(languages));
    if (onRecognize != null) {
      return onRecognize!(input, languages);
    }
    return defaultResult ??
        OcrResult(
          fullText: 'INVOICE INV-9042 Total Due 4500',
          blocks: const [
            OcrTextBlock(
              text: 'INVOICE INV-9042 Total Due 4500',
              boundingBox: OcrBoundingBox(x: 0.1, y: 0.2, width: 0.75, height: 0.12),
              confidence: 0.94,
              words: [
                OcrWordBox(text: 'INVOICE', boundingBox: OcrBoundingBox(x: 0.10, y: 0.20, width: 0.18, height: 0.12), confidence: 0.96),
                OcrWordBox(text: 'INV-9042', boundingBox: OcrBoundingBox(x: 0.30, y: 0.20, width: 0.22, height: 0.12), confidence: 0.95),
                OcrWordBox(text: 'Total', boundingBox: OcrBoundingBox(x: 0.54, y: 0.20, width: 0.12, height: 0.12), confidence: 0.93),
                OcrWordBox(text: 'Due', boundingBox: OcrBoundingBox(x: 0.67, y: 0.20, width: 0.08, height: 0.12), confidence: 0.92),
                OcrWordBox(text: '4500', boundingBox: OcrBoundingBox(x: 0.76, y: 0.20, width: 0.09, height: 0.12), confidence: 0.94),
              ],
            ),
          ],
          imageWidth: input.width ?? 600,
          imageHeight: input.height ?? 400,
          languageCode: languages.join('+'),
          engineName: engineName,
        );
  }

  @override
  Future<void> dispose() async {}
}

/// Deterministic [IDocumentRenderer] returning pages with selectable or scanned
/// (empty-text + BGRA bitmap) content for PDF OCR tests.
class FakeScannedPdfRenderer implements IDocumentRenderer {
  FakeScannedPdfRenderer({required this.pageTexts, this.title = 'Scanned Packet'});

  final List<String> pageTexts;
  final String title;
  final List<int> renderedPageNumbers = [];

  @override
  String get engineName => 'FakeScannedPdfRenderer';

  @override
  bool supportsFormat({required String fileName, required String mimeType}) =>
      fileName.toLowerCase().endsWith('.pdf') || mimeType.toLowerCase() == 'application/pdf';

  @override
  Future<IDocumentRenderSession> openPdfBytes({required Uint8List bytes, required String sourceName, String? password}) async {
    return _FakeScannedPdfSession(pageTexts: pageTexts, title: title, renderedPageNumbers: renderedPageNumbers);
  }

  @override
  Future<IDocumentRenderSession> openPdfFile({required String filePath, String? password}) =>
      openPdfBytes(bytes: Uint8List(0), sourceName: filePath, password: password);
}

class _FakeScannedPdfSession implements IDocumentRenderSession {
  _FakeScannedPdfSession({required this.pageTexts, required this.title, required this.renderedPageNumbers});

  final List<String> pageTexts;
  final String title;
  final List<int> renderedPageNumbers;

  @override
  RenderedDocumentMetadata get metadata => RenderedDocumentMetadata(pageCount: pageTexts.length, title: title);

  @override
  Future<RenderedPageSize> getPageSize(int pageNumber) async => RenderedPageSize(pageNumber: pageNumber, width: 612, height: 792);

  @override
  Future<RenderedPageBitmap> renderPage(int pageNumber, {double scale = 1.5}) async {
    renderedPageNumbers.add(pageNumber);
    const w = 16;
    const h = 16;
    final pixels = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 0xFF);
    return RenderedPageBitmap(pageNumber: pageNumber, width: w, height: h, bgraPixels: pixels);
  }

  @override
  Future<String> extractPageText(int pageNumber) async => pageTexts[pageNumber - 1];

  @override
  Future<RenderedPageTextLayout> extractPageTextLayout(int pageNumber) async =>
      RenderedPageTextLayout(fullText: pageTexts[pageNumber - 1], hasEmbeddedImagesHint: false);

  @override
  Future<List<RenderedTextMatch>> searchText(String query, {bool caseSensitive = false}) async => const [];

  @override
  Future<void> dispose() async {}
}
