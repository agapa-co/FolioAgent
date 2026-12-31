import 'dart:typed_data';

import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/parsers/office/docx_document_parser.dart';
import 'package:folio_agent/services/parsers/office/pptx_document_parser.dart';
import 'package:folio_agent/services/parsers/common/safe_zip_archive.dart';
import 'package:folio_agent/services/parsers/office/xlsx_document_parser.dart';
import 'package:xml/xml.dart';

/// Pure-Dart OpenDocument Text (`.odt`) parser producing a [DocxDocumentModel] AST
/// so `.odt` files render natively inside `DocxViewerScreen` with zero viewer duplication
///.
class OdtDocumentParser implements IDocumentParser {
  const OdtDocumentParser();

  @override
  String get id => 'odt';

  @override
  String get formatName => 'OpenDocument Text';

  @override
  Set<String> get supportedExtensions => const {'odt'};

  @override
  Set<String> get supportedMimeTypes => const {'application/vnd.oasis.opendocument.text'};

  @override
  int get maxFileBytes => DocumentParseInput.defaultRichDocumentMaxBytes;

  @override
  bool get runsInDedicatedWorker => false;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final lower = fileName.toLowerCase();
    return lower.endsWith('.odt') || mimeType.toLowerCase() == 'application/vnd.oasis.opendocument.text';
  }

  /// Parses raw `.odt` bytes into [DocxDocumentModel] for direct reuse in `DocxViewerScreen`.
  static DocxDocumentModel parseModel(Uint8List bytes, {int maxBytes = DocumentParseInput.defaultRichDocumentMaxBytes, String? locator}) {
    final zip = SafeZipArchive.open(bytes, format: 'odt', formatLabel: 'ODT', maxBytes: maxBytes, locator: locator);
    final xmlStr = zip.readUtf8('content.xml');
    if (xmlStr == null) {
      throw DocumentParseException('ODT archive is missing content.xml.', locator: locator, format: 'odt');
    }

    final XmlDocument xmlDoc;
    try {
      xmlDoc = XmlDocument.parse(xmlStr);
    } on XmlException catch (e) {
      throw DocumentParseException('Malformed ODT XML: ${e.message}', locator: locator, format: 'odt', cause: e);
    }

    final rawBuf = StringBuffer();
    final nodes = <DocxBlockNode>[];
    final outline = <DocxOutlineItem>[];
    String? currentHeading;
    String? title;
    var paraIndex = 0;
    var tableIndex = 0;

    final body = xmlDoc.descendants.whereType<XmlElement>().where((e) => e.name.local == 'text').firstOrNull;
    final children = body?.childElements ?? const <XmlElement>[];

    void walkElements(Iterable<XmlElement> elements) {
      for (final el in elements) {
        final local = el.name.local;
        if (local == 'h' || local == 'p') {
          final text = _extractOdfText(el).trim();
          if (text.isEmpty) continue;
          if (rawBuf.isNotEmpty) rawBuf.write('\n\n');
          final start = rawBuf.length;
          rawBuf.write(text);
          final end = rawBuf.length;

          final isHeading = local == 'h';
          int? headingLevel;
          if (isHeading) {
            headingLevel = (int.tryParse(_attrLocal(el, 'outline-level') ?? '') ?? 1).clamp(1, 6);
            currentHeading = text;
            title ??= text;
          }
          final pid = 'p-$paraIndex';
          if (isHeading && headingLevel != null) {
            outline.add(DocxOutlineItem(paragraphId: pid, title: text, level: headingLevel));
          }
          nodes.add(
            DocxParagraphNode(
              id: pid,
              paragraphIndex: paraIndex,
              text: text,
              runs: [DocxTextRun(text: text, bold: isHeading)],
              headingLevel: headingLevel,
              headingPath: currentHeading,
              startOffset: start,
              endOffset: end,
            ),
          );
          paraIndex += 1;
        } else if (local == 'list') {
          for (final item in el.descendants.whereType<XmlElement>().where((c) => c.name.local == 'p')) {
            final text = _extractOdfText(item).trim();
            if (text.isEmpty) continue;
            if (rawBuf.isNotEmpty) rawBuf.write('\n\n');
            final start = rawBuf.length;
            rawBuf.write(text);
            final end = rawBuf.length;
            nodes.add(
              DocxParagraphNode(
                id: 'p-$paraIndex',
                paragraphIndex: paraIndex,
                text: text,
                runs: [DocxTextRun(text: text)],
                isListItem: true,
                headingPath: currentHeading,
                startOffset: start,
                endOffset: end,
              ),
            );
            paraIndex += 1;
          }
        } else if (local == 'table') {
          final rows = <DocxTableRowNode>[];
          var maxCols = 0;
          var rIdx = 0;
          final tStart = rawBuf.isEmpty ? 0 : rawBuf.length + 1;
          for (final tr in el.childElements.where((c) => c.name.local == 'table-row')) {
            final cells = <String>[
              for (final tc in tr.childElements.where((c) => c.name.local == 'table-cell')) _extractOdfText(tc).trim(),
            ];
            if (cells.every((c) => c.isEmpty)) continue;
            if (cells.length > maxCols) maxCols = cells.length;
            final line = cells.join(' | ');
            if (rawBuf.isNotEmpty) rawBuf.write('\n');
            final rStart = rawBuf.length;
            rawBuf.write(line);
            final rEnd = rawBuf.length;
            rows.add(
              DocxTableRowNode(
                id: 't-$tableIndex-r-$rIdx',
                rowIndex: rIdx,
                cells: cells,
                rowText: line,
                startOffset: rStart,
                endOffset: rEnd,
              ),
            );
            rIdx += 1;
          }
          if (rows.isNotEmpty) {
            nodes.add(
              DocxTableNode(
                id: 't-$tableIndex',
                tableIndex: tableIndex,
                rows: rows,
                columnCount: maxCols,
                headingPath: currentHeading,
                startOffset: tStart,
                endOffset: rawBuf.length,
              ),
            );
            tableIndex += 1;
          }
        } else if (local == 'section') {
          walkElements(el.childElements);
        }
      }
    }

    walkElements(children);
    return DocxDocumentModel(title: title, rawText: rawBuf.toString(), nodes: nodes, outline: outline);
  }

  @override
  ExtractedDocument parse(DocumentParseInput input) {
    final model = parseModel(input.bytes, maxBytes: input.maxBytes, locator: input.locator);
    return _docxModelToExtracted(model, format: 'odt');
  }
}

/// Pure-Dart Rich Text Format (`.rtf`) parser producing a [DocxDocumentModel] AST
/// for direct rendering inside `DocxViewerScreen`.
class RtfDocumentParser implements IDocumentParser {
  static const Set<String> _skipDestinations = {
    'fonttbl',
    'colortbl',
    'stylesheet',
    'info',
    'pict',
    'object',
    'header',
    'footer',
    'headerl',
    'headerr',
    'headerf',
    'footerl',
    'footerr',
    'footerf',
    'listtable',
    'listoverridetable',
    'revtbl',
    'rsidtbl',
    'datastore',
    'themedata',
    'colorschememapping',
    'latentstyles',
  };

  const RtfDocumentParser();

  @override
  String get id => 'rtf';

  @override
  String get formatName => 'Rich Text';

  @override
  Set<String> get supportedExtensions => const {'rtf'};

  @override
  Set<String> get supportedMimeTypes => const {'application/rtf', 'text/rtf'};

  @override
  int get maxFileBytes => DocumentParseInput.defaultRichDocumentMaxBytes;

  @override
  bool get runsInDedicatedWorker => false;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final lower = fileName.toLowerCase();
    final m = mimeType.toLowerCase();
    return lower.endsWith('.rtf') || m == 'application/rtf' || m == 'text/rtf';
  }

  static DocxDocumentModel parseModel(Uint8List bytes, {int maxBytes = DocumentParseInput.defaultRichDocumentMaxBytes, String? locator}) {
    if (maxBytes > 0 && bytes.length > maxBytes) {
      throw DocumentParseException('RTF document exceeds maximum allowed size.', locator: locator, format: 'rtf');
    }
    final plain = _extractPlainText(bytes);
    final rawBuf = StringBuffer();
    final nodes = <DocxBlockNode>[];
    var paraIndex = 0;

    for (final line in plain.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (rawBuf.isNotEmpty) rawBuf.write('\n\n');
      final start = rawBuf.length;
      rawBuf.write(trimmed);
      final end = rawBuf.length;
      nodes.add(
        DocxParagraphNode(
          id: 'p-$paraIndex',
          paragraphIndex: paraIndex,
          text: trimmed,
          runs: [DocxTextRun(text: trimmed)],
          startOffset: start,
          endOffset: end,
        ),
      );
      paraIndex += 1;
    }
    return DocxDocumentModel(rawText: rawBuf.toString(), nodes: nodes, outline: const []);
  }

  static String _extractPlainText(Uint8List bytes) {
    final out = StringBuffer();
    var i = 0;
    final len = bytes.length;
    var depth = 0;
    var skipDepth = 0;
    var ucSkip = 1;
    final ucStack = <int>[];
    var ignorableNext = false;

    while (i < len) {
      final b = bytes[i];
      if (b == 0x7B) {
        depth += 1;
        ucStack.add(ucSkip);
        i += 1;
      } else if (b == 0x7D) {
        if (skipDepth > 0 && depth == skipDepth) skipDepth = 0;
        if (depth > 0) depth -= 1;
        ucSkip = ucStack.isNotEmpty ? ucStack.removeLast() : 1;
        ignorableNext = false;
        i += 1;
      } else if (b == 0x0D || b == 0x0A) {
        i += 1;
      } else if (b == 0x5C) {
        i += 1;
        if (i >= len) break;
        final next = bytes[i];
        if (next == 0x2A) {
          ignorableNext = true;
          i += 1;
          continue;
        }
        if (next == 0x5C || next == 0x7B || next == 0x7D) {
          if (skipDepth == 0) out.writeCharCode(next);
          i += 1;
          continue;
        }
        if (next == 0x7E) {
          if (skipDepth == 0) out.write('\u00A0');
          i += 1;
          continue;
        }
        if (next == 0x27) {
          if (i + 2 < len) {
            final hi = _hexVal(bytes[i + 1]);
            final lo = _hexVal(bytes[i + 2]);
            if (hi != null && lo != null && skipDepth == 0) {
              out.writeCharCode((hi << 4) | lo);
            }
            i += 3;
          } else {
            i += 1;
          }
          continue;
        }
        if (next == 0x0D || next == 0x0A) {
          if (skipDepth == 0) out.write('\n');
          i += 1;
          continue;
        }
        final wStart = i;
        while (i < len && ((bytes[i] >= 0x41 && bytes[i] <= 0x5A) || (bytes[i] >= 0x61 && bytes[i] <= 0x7A))) {
          i += 1;
        }
        final word = String.fromCharCodes(bytes.sublist(wStart, i));
        var sign = 1;
        if (i < len && bytes[i] == 0x2D) {
          sign = -1;
          i += 1;
        }
        final nStart = i;
        while (i < len && bytes[i] >= 0x30 && bytes[i] <= 0x39) {
          i += 1;
        }
        final int? param = i > nStart ? (int.tryParse(String.fromCharCodes(bytes.sublist(nStart, i))) ?? 0) * sign : null;
        if (i < len && bytes[i] == 0x20) i += 1;

        if (skipDepth == 0 && (ignorableNext || _skipDestinations.contains(word))) {
          skipDepth = depth;
          ignorableNext = false;
          continue;
        }
        ignorableNext = false;
        if (skipDepth > 0) continue;

        switch (word) {
          case 'par' || 'line' || 'row':
            out.write('\n');
          case 'tab' || 'cell':
            out.write('\t');
          case 'emdash':
            out.write('\u2014');
          case 'endash':
            out.write('\u2013');
          case 'uc':
            if (param != null) ucSkip = param.clamp(0, 8);
          case 'u':
            if (param != null) {
              final code = param < 0 ? param + 65536 : param;
              out.writeCharCode(code);
              var skipped = 0;
              while (skipped < ucSkip && i < len) {
                if (bytes[i] == 0x5C && i + 3 < len && bytes[i + 1] == 0x27) {
                  i += 4;
                } else {
                  i += 1;
                }
                skipped += 1;
              }
            }
        }
      } else {
        if (skipDepth == 0) out.writeCharCode(b);
        i += 1;
      }
    }
    return out.toString();
  }

  static int? _hexVal(int b) {
    if (b >= 0x30 && b <= 0x39) return b - 0x30;
    if (b >= 0x61 && b <= 0x66) return b - 0x61 + 10;
    if (b >= 0x41 && b <= 0x46) return b - 0x41 + 10;
    return null;
  }

  @override
  ExtractedDocument parse(DocumentParseInput input) {
    final model = parseModel(input.bytes, maxBytes: input.maxBytes, locator: input.locator);
    return _docxModelToExtracted(model, format: 'rtf');
  }
}

/// Pure-Dart OpenDocument Spreadsheet (`.ods`) parser producing a [SpreadsheetWorkbook] AST
/// for direct rendering inside `SpreadsheetViewerScreen`.
class OdsDocumentParser implements IDocumentParser {
  const OdsDocumentParser();

  @override
  String get id => 'ods';

  @override
  String get formatName => 'OpenDocument Spreadsheet';

  @override
  Set<String> get supportedExtensions => const {'ods'};

  @override
  Set<String> get supportedMimeTypes => const {'application/vnd.oasis.opendocument.spreadsheet'};

  @override
  int get maxFileBytes => DocumentParseInput.defaultRichDocumentMaxBytes;

  @override
  bool get runsInDedicatedWorker => false;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final lower = fileName.toLowerCase();
    return lower.endsWith('.ods') || mimeType.toLowerCase() == 'application/vnd.oasis.opendocument.spreadsheet';
  }

  static SpreadsheetWorkbook parseWorkbook(
    Uint8List bytes, {
    int maxBytes = DocumentParseInput.defaultRichDocumentMaxBytes,
    String? locator,
  }) {
    final zip = SafeZipArchive.open(bytes, format: 'ods', formatLabel: 'ODS', maxBytes: maxBytes, locator: locator);
    final xmlStr = zip.readUtf8('content.xml');
    if (xmlStr == null) {
      throw DocumentParseException('ODS archive is missing content.xml.', locator: locator, format: 'ods');
    }
    final XmlDocument xmlDoc;
    try {
      xmlDoc = XmlDocument.parse(xmlStr);
    } on XmlException catch (e) {
      throw DocumentParseException('Malformed ODS XML: ${e.message}', locator: locator, format: 'ods', cause: e);
    }

    final rawBuf = StringBuffer();
    final sheets = <SpreadsheetSheet>[];
    var totalCells = 0;
    var truncated = false;
    const maxCells = 150000;

    var sheetIdx = 0;
    for (final table in xmlDoc.descendants.whereType<XmlElement>().where((e) => e.name.local == 'table')) {
      final name = _attrLocal(table, 'name') ?? 'Sheet ${sheetIdx + 1}';
      final rows = <SpreadsheetRow>[];
      var headers = <String>[];
      var maxCols = 0;
      var rowIdx = 0;

      for (final tr in table.childElements.where((e) => e.name.local == 'table-row')) {
        if (totalCells >= maxCells) {
          truncated = true;
          break;
        }
        final cells = <String>[];
        for (final tc in tr.childElements.where((e) => e.name.local == 'table-cell')) {
          final rep = (int.tryParse(_attrLocal(tc, 'number-columns-repeated') ?? '') ?? 1).clamp(1, 32);
          final txt = _extractOdfText(tc).trim();
          final effectiveRep = txt.isEmpty ? rep.clamp(1, 16) : rep;
          for (var r = 0; r < effectiveRep && cells.length < 128; r++) {
            cells.add(txt);
          }
        }
        while (cells.isNotEmpty && cells.last.isEmpty) {
          cells.removeLast();
        }
        if (cells.isEmpty) continue;
        totalCells += cells.length;
        if (cells.length > maxCols) maxCols = cells.length;
        if (headers.isEmpty) {
          headers = List<String>.of(cells);
        }
        final line = [
          for (var c = 0; c < cells.length; c++)
            if (cells[c].isNotEmpty) '${(c < headers.length && headers[c].isNotEmpty) ? headers[c] : 'Col ${c + 1}'}: ${cells[c]}',
        ].join(' | ');
        if (rawBuf.isNotEmpty) rawBuf.write('\n');
        final start = rawBuf.length;
        rawBuf.write(line);
        final end = rawBuf.length;
        rows.add(SpreadsheetRow(rowIndex: rowIdx, worksheetRowNumber: rowIdx + 1, cells: cells, startOffset: start, endOffset: end));
        rowIdx += 1;
      }

      sheets.add(SpreadsheetSheet(sheetIndex: sheetIdx, name: name, headers: headers, rows: rows, columnCount: maxCols));
      sheetIdx += 1;
    }

    return SpreadsheetWorkbook(
      format: 'ods',
      rawText: rawBuf.toString(),
      sheets: sheets,
      totalCellsExtracted: totalCells,
      truncated: truncated,
    );
  }

  @override
  ExtractedDocument parse(DocumentParseInput input) {
    final wb = parseWorkbook(input.bytes, maxBytes: input.maxBytes, locator: input.locator);
    final blocks = <ExtractedBlock>[];
    for (final sheet in wb.sheets) {
      for (final row in sheet.rows) {
        final slice = wb.rawText.substring(row.startOffset, row.endOffset);
        if (slice.trim().isEmpty) continue;
        blocks.add(
          ExtractedBlock(
            type: ExtractedBlockType.tableRow,
            text: slice,
            startOffset: row.startOffset,
            endOffset: row.endOffset,
            heading: sheet.name,
            locationMetadata: {
              'kind': 'ods',
              'sheetIndex': sheet.sheetIndex,
              'sheetName': sheet.name,
              'rowStart': row.rowIndex,
              'rowEnd': row.rowIndex,
              'headers': sheet.headers,
            },
          ),
        );
      }
    }
    return ExtractedDocument(rawText: wb.rawText, format: 'ods', encoding: 'utf-8', blocks: blocks);
  }
}

/// Pure-Dart OpenDocument Presentation (`.odp`) parser producing a [PptxPresentationModel] AST
/// for direct rendering inside `PptxViewerScreen`.
class OdpDocumentParser implements IDocumentParser {
  const OdpDocumentParser();

  @override
  String get id => 'odp';

  @override
  String get formatName => 'OpenDocument Presentation';

  @override
  Set<String> get supportedExtensions => const {'odp'};

  @override
  Set<String> get supportedMimeTypes => const {'application/vnd.oasis.opendocument.presentation'};

  @override
  int get maxFileBytes => DocumentParseInput.defaultRichDocumentMaxBytes;

  @override
  bool get runsInDedicatedWorker => false;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final lower = fileName.toLowerCase();
    return lower.endsWith('.odp') || mimeType.toLowerCase() == 'application/vnd.oasis.opendocument.presentation';
  }

  static PptxPresentationModel parsePresentation(
    Uint8List bytes, {
    int maxBytes = DocumentParseInput.defaultRichDocumentMaxBytes,
    String? locator,
  }) {
    final zip = SafeZipArchive.open(bytes, format: 'odp', formatLabel: 'ODP', maxBytes: maxBytes, locator: locator);
    final xmlStr = zip.readUtf8('content.xml');
    if (xmlStr == null) {
      throw DocumentParseException('ODP archive is missing content.xml.', locator: locator, format: 'odp');
    }
    final XmlDocument xmlDoc;
    try {
      xmlDoc = XmlDocument.parse(xmlStr);
    } on XmlException catch (e) {
      throw DocumentParseException('Malformed ODP XML: ${e.message}', locator: locator, format: 'odp', cause: e);
    }

    final rawBuf = StringBuffer();
    final slides = <PptxSlideModel>[];
    var slideNum = 0;

    for (final page in xmlDoc.descendants.whereType<XmlElement>().where((e) => e.name.local == 'page')) {
      slideNum += 1;
      final slideStart = rawBuf.length;
      final blocks = <PptxSlideBlock>[];
      final notes = <PptxSlideBlock>[];
      String? slideTitle = _attrLocal(page, 'name');
      var blockIdx = 0;

      for (final pEl in page.descendants.whereType<XmlElement>().where((e) => e.name.local == 'p' || e.name.local == 'h')) {
        final text = _extractOdfText(pEl).trim();
        if (text.isEmpty) continue;
        final isNote = _hasAncestorLocal(pEl, 'notes');
        if (rawBuf.isNotEmpty) rawBuf.write('\n\n');
        final start = rawBuf.length;
        rawBuf.write(text);
        final end = rawBuf.length;
        final isFirstTitle = !isNote && blocks.isEmpty;
        if (isFirstTitle && (slideTitle == null || slideTitle.startsWith('page'))) {
          slideTitle = text;
        }
        final slideBlock = PptxSlideBlock(
          id: 's$slideNum-b$blockIdx',
          slideNumber: slideNum,
          sectionType: isNote ? PptxSlideSectionType.notes : (isFirstTitle ? PptxSlideSectionType.title : PptxSlideSectionType.body),
          text: text,
          startOffset: start,
          endOffset: end,
        );
        if (isNote) {
          notes.add(slideBlock);
        } else {
          blocks.add(slideBlock);
        }
        blockIdx += 1;
      }

      slides.add(
        PptxSlideModel(
          slideNumber: slideNum,
          slideIndex: slideNum - 1,
          title: slideTitle,
          blocks: blocks,
          tables: const [],
          notes: notes,
          startOffset: slideStart,
          endOffset: rawBuf.length,
        ),
      );
    }

    return PptxPresentationModel(rawText: rawBuf.toString(), slides: slides);
  }

  @override
  ExtractedDocument parse(DocumentParseInput input) {
    final model = parsePresentation(input.bytes, maxBytes: input.maxBytes, locator: input.locator);
    final blocks = <ExtractedBlock>[];
    for (final slide in model.slides) {
      final heading = slide.title ?? 'Slide ${slide.slideNumber}';
      for (final b in [...slide.blocks, ...slide.notes]) {
        blocks.add(
          ExtractedBlock(
            type: b.sectionType == PptxSlideSectionType.title ? ExtractedBlockType.heading : ExtractedBlockType.paragraph,
            text: b.text,
            startOffset: b.startOffset,
            endOffset: b.endOffset,
            pageNumber: slide.slideNumber,
            heading: heading,
            locationMetadata: {'kind': 'odp', 'slideNumber': slide.slideNumber, 'sectionType': b.sectionType.name, 'paragraphId': b.id},
          ),
        );
      }
    }
    return ExtractedDocument(rawText: model.rawText, format: 'odp', encoding: 'utf-8', blocks: blocks);
  }
}

String? _attrLocal(XmlElement el, String localName) {
  for (final attr in el.attributes) {
    if (attr.name.local == localName) return attr.value;
  }
  return null;
}

bool _hasAncestorLocal(XmlNode node, String localName) {
  var cur = node.parent;
  while (cur != null) {
    if (cur is XmlElement && cur.name.local == localName) return true;
    cur = cur.parent;
  }
  return false;
}

String _extractOdfText(XmlElement root) {
  final buf = StringBuffer();
  void walk(XmlNode node) {
    if (node is XmlText) {
      buf.write(node.value);
    } else if (node is XmlElement) {
      final local = node.name.local;
      if (local == 'tab') {
        buf.write('\t');
      } else if (local == 'line-break') {
        buf.write('\n');
      } else if (local == 's') {
        final count = (int.tryParse(_attrLocal(node, 'c') ?? '') ?? 1).clamp(1, 64);
        buf.write(' ' * count);
      } else {
        for (final child in node.children) {
          walk(child);
        }
      }
    }
  }

  for (final child in root.children) {
    walk(child);
  }
  return buf.toString();
}

ExtractedDocument _docxModelToExtracted(DocxDocumentModel model, {required String format}) {
  final blocks = <ExtractedBlock>[];
  for (final node in model.nodes) {
    switch (node) {
      case DocxParagraphNode():
        blocks.add(
          ExtractedBlock(
            type: node.isHeading
                ? ExtractedBlockType.heading
                : (node.isListItem ? ExtractedBlockType.listItem : ExtractedBlockType.paragraph),
            text: node.text,
            startOffset: node.startOffset,
            endOffset: node.endOffset,
            heading: node.headingPath,
            headingLevel: node.headingLevel,
            locationMetadata: {'kind': format, 'paragraphId': node.id, 'paragraphIndex': node.paragraphIndex},
          ),
        );
      case DocxTableNode():
        for (final row in node.rows) {
          blocks.add(
            ExtractedBlock(
              type: ExtractedBlockType.tableRow,
              text: row.rowText,
              startOffset: row.startOffset,
              endOffset: row.endOffset,
              heading: node.headingPath,
              locationMetadata: {'kind': format, 'tableIndex': node.tableIndex, 'rowIndex': row.rowIndex, 'paragraphId': row.id},
            ),
          );
        }
    }
  }
  return ExtractedDocument(rawText: model.rawText, format: format, encoding: 'utf-8', title: model.title, blocks: blocks);
}
