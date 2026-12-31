import 'dart:math' as math;
import 'dart:typed_data';

import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/search/entities/search_hit.dart';
import 'package:folio_agent/services/parsers/text/csv_document_parser.dart';
import 'package:folio_agent/services/parsers/common/embedded_image_extractor.dart';
import 'package:folio_agent/services/parsers/common/safe_zip_archive.dart';
import 'package:xml/xml.dart';

/// Single row inside a [SpreadsheetSheet] preserving exact 0-based row coordinates.
class SpreadsheetRow {
  /// 0-based display/data row index inside this sheet.
  final int rowIndex;

  /// Optional 1-based worksheet row number (e.g. Excel row `1..N`).
  final int? worksheetRowNumber;

  final List<String> cells;
  final int startOffset;
  final int endOffset;

  const SpreadsheetRow({
    required this.rowIndex,
    this.worksheetRowNumber,
    required this.cells,
    required this.startOffset,
    required this.endOffset,
  });
}

/// Single worksheet inside a [SpreadsheetWorkbook] (shared by XLSX and CSV viewers).
class SpreadsheetSheet {
  final int sheetIndex;
  final String name;
  final List<String> headers;
  final List<SpreadsheetRow> rows;
  final int columnCount;

  /// Optional CSV delimiter metadata (`null` for XLSX sheets).
  final String? delimiter;

  const SpreadsheetSheet({
    required this.sheetIndex,
    required this.name,
    required this.headers,
    required this.rows,
    required this.columnCount,
    this.delimiter,
  });
}

/// Extra non-cell text block extracted from an XLSX worksheet (comments or drawing shapes).
class SpreadsheetExtraBlock {
  final int sheetIndex;
  final String sheetName;
  final String kind;
  final String text;
  final int startOffset;
  final int endOffset;

  const SpreadsheetExtraBlock({
    required this.sheetIndex,
    required this.sheetName,
    required this.kind,
    required this.text,
    required this.startOffset,
    required this.endOffset,
  });
}

/// Unified workbook model shared between [XlsxDocumentParser], [CsvDocumentParser],
/// and the shared **Spreadsheet Viewer**.
class SpreadsheetWorkbook {
  final String format;
  final String? title;
  final String? author;
  final String rawText;
  final List<SpreadsheetSheet> sheets;
  final int totalCellsExtracted;
  final bool truncated;
  final List<SpreadsheetExtraBlock> extraBlocks;
  final List<EmbeddedImageAsset> embeddedImages;

  const SpreadsheetWorkbook({
    required this.format,
    this.title,
    this.author,
    required this.rawText,
    required this.sheets,
    required this.totalCellsExtracted,
    this.truncated = false,
    this.extraBlocks = const [],
    this.embeddedImages = const [],
  });

  /// Adapts a [CsvTableData] into a single-sheet [SpreadsheetWorkbook].
  factory SpreadsheetWorkbook.fromCsv(CsvTableData table, {required String rawText, String sheetName = 'Sheet1'}) {
    final rows = <SpreadsheetRow>[
      for (final r in table.rows)
        SpreadsheetRow(
          rowIndex: r.rowIndex,
          worksheetRowNumber: r.rowIndex + 2,
          cells: r.cells,
          startOffset: r.startOffset,
          endOffset: r.endOffset,
        ),
    ];
    final totalCells = rows.fold<int>(0, (sum, r) => sum + r.cells.length);
    return SpreadsheetWorkbook(
      format: 'csv',
      rawText: rawText,
      sheets: [
        SpreadsheetSheet(
          sheetIndex: 0,
          name: sheetName,
          headers: table.headers,
          rows: rows,
          columnCount: table.columnCount,
          delimiter: table.delimiter,
        ),
      ],
      totalCellsExtracted: totalCells,
      truncated: false,
    );
  }
}

/// Replaceable pure-Dart OOXML multi-sheet XLSX parser.
///
/// Extracts ordered sheet names, row/column coordinates, shared & inline strings,
/// formatted dates, formula-cached values (with formula expression fallback when
/// uncached), document metadata, and strict cell/sheet/zip-bomb safety caps.
class XlsxDocumentParser implements IDocumentParser {
  static const int defaultMaxCells = 250000;
  static const int maxSheets = 100;
  static const int maxRowsPerSheet = 100000;
  static const int maxColumnsPerSheet = 1000;

  final int maxCells;

  const XlsxDocumentParser({this.maxCells = defaultMaxCells});

  @override
  String get id => 'xlsx';

  @override
  String get formatName => 'Spreadsheet';

  @override
  Set<String> get supportedExtensions => const {'xlsx', 'xlsm'};

  @override
  Set<String> get supportedMimeTypes => const {
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'application/vnd.ms-excel.sheet.macroenabled.12',
  };

  @override
  int get maxFileBytes => DocumentParseInput.unlimitedMaxBytes;

  @override
  bool get runsInDedicatedWorker => false;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final ext = _extensionOf(fileName);
    if (supportedExtensions.contains(ext)) return true;
    return supportedMimeTypes.contains(mimeType.toLowerCase());
  }

  @override
  ExtractedDocument parse(DocumentParseInput input) {
    final effectiveLimit = input.maxBytes > 0 ? input.maxBytes : maxFileBytes;
    final workbook = parseWorkbook(input.bytes, maxBytes: effectiveLimit, maxCells: maxCells, locator: input.locator);

    final blocks = <ExtractedBlock>[];
    for (final sheet in workbook.sheets) {
      for (final row in sheet.rows) {
        final formattedRow = _formatRowText(sheet.headers, row.cells);
        if (formattedRow.isEmpty) continue;
        blocks.add(
          ExtractedBlock(
            type: ExtractedBlockType.tableRow,
            text: formattedRow,
            startOffset: row.startOffset,
            endOffset: row.endOffset,
            heading: sheet.name,
            locationMetadata: {
              'kind': 'xlsx',
              'sheetIndex': sheet.sheetIndex,
              'sheetName': sheet.name,
              'rowIndex': row.rowIndex,
              'rowStart': row.rowIndex,
              'rowEnd': row.rowIndex,
              if (row.worksheetRowNumber != null) 'worksheetRowNumber': row.worksheetRowNumber,
              'columnCount': sheet.columnCount,
              'headers': sheet.headers.take(32).toList(),
            },
          ),
        );
      }

      // If a sheet only contains headers and zero data rows, keep header labels searchable.
      if (sheet.rows.isEmpty && sheet.headers.any((h) => h.trim().isNotEmpty)) {
        final headerText = sheet.headers.join(' | ');
        final idx = workbook.rawText.indexOf(headerText);
        if (idx >= 0) {
          blocks.add(
            ExtractedBlock(
              type: ExtractedBlockType.heading,
              text: headerText,
              startOffset: idx,
              endOffset: idx + headerText.length,
              heading: sheet.name,
              locationMetadata: {
                'kind': 'xlsx',
                'sheetIndex': sheet.sheetIndex,
                'sheetName': sheet.name,
                'rowIndex': 0,
                'rowStart': 0,
                'rowEnd': 0,
                'columnCount': sheet.columnCount,
                'headers': sheet.headers.take(32).toList(),
              },
            ),
          );
        }
      }
    }

    for (final extra in workbook.extraBlocks) {
      blocks.add(
        ExtractedBlock(
          type: ExtractedBlockType.paragraph,
          text: extra.text,
          startOffset: extra.startOffset,
          endOffset: extra.endOffset,
          heading: extra.sheetName,
          locationMetadata: {'kind': 'xlsx', 'sheetIndex': extra.sheetIndex, 'sheetName': extra.sheetName, 'xlsxExtraKind': extra.kind},
        ),
      );
    }

    return ExtractedDocument(
      rawText: workbook.rawText,
      format: id,
      encoding: 'ooxml-utf-8',
      title: workbook.title,
      metadata: {
        if (workbook.title != null) 'title': workbook.title,
        if (workbook.author != null) 'author': workbook.author,
        'sheetCount': workbook.sheets.length,
        'sheetNames': [for (final s in workbook.sheets) s.name],
        'totalCells': workbook.totalCellsExtracted,
        'truncated': workbook.truncated,
        'embeddedImageCount': workbook.embeddedImages.length,
      },
      blocks: blocks,
      embeddedImages: workbook.embeddedImages,
    );
  }

  /// Parses raw `.xlsx` bytes into a structured [SpreadsheetWorkbook] shared
  /// between indexing and the internal Spreadsheet Viewer.
  static SpreadsheetWorkbook parseWorkbook(
    Uint8List bytes, {
    int maxBytes = DocumentParseInput.defaultRichDocumentMaxBytes,
    int maxCells = defaultMaxCells,
    int maxTotalDecompressedBytes = SafeZipArchive.defaultMaxTotalDecompressedBytes,
    int maxEntryDecompressedBytes = SafeZipArchive.defaultMaxEntryDecompressedBytes,
    String? locator,
  }) {
    final zip = SafeZipArchive.open(
      bytes,
      format: 'xlsx',
      formatLabel: 'XLSX',
      maxBytes: maxBytes,
      maxTotalDecompressedBytes: maxTotalDecompressedBytes,
      maxEntryDecompressedBytes: maxEntryDecompressedBytes,
      locator: locator,
      ole2Message: 'Spreadsheet is password-protected or uses the legacy binary .xls format, which cannot be indexed.',
    );

    final workbookXmlText = zip.readUtf8('xl/workbook.xml');
    if (workbookXmlText == null || workbookXmlText.trim().isEmpty) {
      throw DocumentParseException('XLSX archive is missing xl/workbook.xml.', locator: locator, format: 'xlsx');
    }

    final coreMeta = XmlNav.parseCoreProperties(zip.readUtf8('docProps/core.xml'));
    final sharedStrings = _parseSharedStrings(zip.readUtf8('xl/sharedStrings.xml'));
    final dateStyleIndices = _parseDateStyleIndices(zip.readUtf8('xl/styles.xml'));
    final rels = XmlNav.parseRelationships(zip.readUtf8('xl/_rels/workbook.xml.rels'));

    final XmlDocument wbDoc;
    try {
      wbDoc = XmlDocument.parse(workbookXmlText);
    } catch (e) {
      throw DocumentParseException('XLSX workbook XML is malformed.', locator: locator, format: 'xlsx', cause: e);
    }

    // Determine Excel 1904 date system flag if set.
    final wbPr = XmlNav.firstDescendant(wbDoc.rootElement, 'workbookPr');
    final date1904 = XmlNav.attr(wbPr ?? wbDoc.rootElement, 'date1904') == '1';

    final sheetSpecs = <({String name, String path})>[];
    for (final sheetEl in XmlNav.allDescendants(wbDoc.rootElement, 'sheet')) {
      final name = XmlNav.attr(sheetEl, 'name')?.trim();
      final rId = XmlNav.attr(sheetEl, 'id');
      String? targetPath;
      if (rId != null && rels.containsKey(rId)) {
        targetPath = SafeZipArchive.resolveRelativePath('xl/workbook.xml', rels[rId]!.target);
      }
      if (targetPath != null && zip.containsPath(targetPath)) {
        sheetSpecs.add((name: (name == null || name.isEmpty) ? 'Sheet ${sheetSpecs.length + 1}' : name, path: targetPath));
      }
      if (sheetSpecs.length >= maxSheets) break;
    }

    // Fallback: discover worksheets directly if workbook.xml.rels was missing or incomplete.
    if (sheetSpecs.isEmpty) {
      final discovered = zip.paths.where((p) {
        final lower = p.toLowerCase();
        return lower.startsWith('xl/worksheets/sheet') && lower.endsWith('.xml');
      }).toList()..sort(_naturalPathCompare);
      for (var i = 0; i < discovered.length && i < maxSheets; i++) {
        sheetSpecs.add((name: 'Sheet ${i + 1}', path: discovered[i]));
      }
    }

    if (sheetSpecs.isEmpty) {
      throw DocumentParseException('XLSX workbook contains no readable worksheets.', locator: locator, format: 'xlsx');
    }

    final rawBuffer = StringBuffer();
    final sheets = <SpreadsheetSheet>[];
    final extraBlocks = <SpreadsheetExtraBlock>[];
    final imageCollector = EmbeddedImageCollector();
    var totalCellsExtracted = 0;
    var truncated = false;

    for (var sIdx = 0; sIdx < sheetSpecs.length; sIdx++) {
      final spec = sheetSpecs[sIdx];
      final sheetXml = zip.readUtf8(spec.path);
      if (sheetXml == null || sheetXml.trim().isEmpty) {
        sheets.add(SpreadsheetSheet(sheetIndex: sIdx, name: spec.name, headers: const [], rows: const [], columnCount: 0));
      } else {
        final parsedSheet = _parseWorksheetXml(
          sheetXml: sheetXml,
          sheetIndex: sIdx,
          sheetName: spec.name,
          sharedStrings: sharedStrings,
          dateStyleIndices: dateStyleIndices,
          date1904: date1904,
          remainingCells: math.max(0, maxCells - totalCellsExtracted),
          rawBuffer: rawBuffer,
          locator: locator,
        );

        totalCellsExtracted += parsedSheet.cellsExtracted;
        if (parsedSheet.truncated) {
          truncated = true;
        }
        sheets.add(parsedSheet.sheet);
      }

      // Extract linked worksheet comments, drawing text boxes, and embedded pictures (`xl/media/*`).
      _extractWorksheetCommentsAndDrawings(
        zip: zip,
        sheetPath: spec.path,
        sheetIndex: sIdx,
        sheetName: spec.name,
        rawBuffer: rawBuffer,
        extraBlocks: extraBlocks,
        imageCollector: imageCollector,
        locator: locator,
      );

      if (totalCellsExtracted >= maxCells) {
        truncated = true;
        break;
      }
    }

    // Fallback: collect any remaining embedded raster images in `xl/media/*`.
    for (final path in zip.paths) {
      if (path.toLowerCase().startsWith('xl/media/')) {
        imageCollector.collectFromZip(
          zip,
          zipPath: path,
          sourceName: '${locator ?? 'workbook.xlsx'}#$path',
          heading: sheets.firstOrNull?.name,
          locationMetadata: {'kind': 'xlsx_image_ocr', 'sheetIndex': 0, if (sheets.isNotEmpty) 'sheetName': sheets.first.name},
        );
      }
    }

    return SpreadsheetWorkbook(
      format: 'xlsx',
      title: coreMeta.title,
      author: coreMeta.author,
      rawText: rawBuffer.toString(),
      sheets: sheets,
      totalCellsExtracted: totalCellsExtracted,
      truncated: truncated,
      extraBlocks: extraBlocks,
      embeddedImages: imageCollector.assets,
    );
  }

  static void _extractWorksheetCommentsAndDrawings({
    required SafeZipArchive zip,
    required String sheetPath,
    required int sheetIndex,
    required String sheetName,
    required StringBuffer rawBuffer,
    required List<SpreadsheetExtraBlock> extraBlocks,
    required EmbeddedImageCollector imageCollector,
    String? locator,
  }) {
    final lastSlash = sheetPath.lastIndexOf('/');
    final dir = lastSlash >= 0 ? sheetPath.substring(0, lastSlash) : '';
    final fileName = lastSlash >= 0 ? sheetPath.substring(lastSlash + 1) : sheetPath;
    final sheetRels = XmlNav.parseRelationships(zip.readUtf8(dir.isEmpty ? '_rels/$fileName.rels' : '$dir/_rels/$fileName.rels'));

    void appendExtra(String kind, String text) {
      final cleaned = text.trim();
      if (cleaned.isEmpty) return;
      if (rawBuffer.isNotEmpty) rawBuffer.write('\n\n');
      final start = rawBuffer.length;
      rawBuffer.write(cleaned);
      final end = rawBuffer.length;
      extraBlocks.add(
        SpreadsheetExtraBlock(sheetIndex: sheetIndex, sheetName: sheetName, kind: kind, text: cleaned, startOffset: start, endOffset: end),
      );
    }

    for (final rel in sheetRels.values) {
      final lowerType = rel.type.toLowerCase();
      final lowerTarget = rel.target.toLowerCase();
      final resolved = SafeZipArchive.resolveRelativePath(sheetPath, rel.target);
      if (resolved == null || !zip.containsPath(resolved)) continue;

      if (lowerType.endsWith('/comments') || lowerTarget.contains('comments')) {
        final commentXml = zip.readUtf8(resolved);
        if (commentXml == null || commentXml.trim().isEmpty) continue;
        try {
          final doc = XmlDocument.parse(commentXml);
          for (final comment in XmlNav.allDescendants(doc.rootElement, 'comment')) {
            final ref = XmlNav.attr(comment, 'ref');
            final buf = StringBuffer();
            for (final t in XmlNav.allDescendants(comment, 't')) {
              buf.write(t.innerText);
            }
            final body = buf.toString().trim();
            if (body.isNotEmpty) {
              appendExtra('comment', ref != null && ref.isNotEmpty ? 'Comment ($ref): $body' : body);
            }
          }
        } catch (_) {}
      } else if (lowerType.endsWith('/drawing') || lowerTarget.contains('drawings/drawing')) {
        final drawingXml = zip.readUtf8(resolved);
        if (drawingXml == null || drawingXml.trim().isEmpty) continue;
        final dSlash = resolved.lastIndexOf('/');
        final dDir = dSlash >= 0 ? resolved.substring(0, dSlash) : '';
        final dFile = dSlash >= 0 ? resolved.substring(dSlash + 1) : resolved;
        final drawingRels = XmlNav.parseRelationships(zip.readUtf8(dDir.isEmpty ? '_rels/$dFile.rels' : '$dDir/_rels/$dFile.rels'));

        try {
          final doc = XmlDocument.parse(drawingXml);
          // Text inside drawing shapes (<xdr:sp>).
          for (final sp in XmlNav.allDescendants(doc.rootElement, 'sp')) {
            final parts = <String>[];
            for (final pEl in XmlNav.allDescendants(sp, 'p')) {
              final line = XmlNav.allDescendants(pEl, 't').map((t) => t.innerText).join().trim();
              if (line.isNotEmpty) parts.add(line);
            }
            if (parts.isNotEmpty) {
              appendExtra('drawing_text', parts.join('\n'));
            }
          }
          // Embedded pictures (<xdr:pic>).
          for (final pic in XmlNav.allDescendants(doc.rootElement, 'pic')) {
            final cNvPr = XmlNav.firstDescendant(pic, 'cNvPr');
            final alt = cNvPr != null ? (XmlNav.attr(cNvPr, 'descr') ?? XmlNav.attr(cNvPr, 'title'))?.trim() : null;
            if (alt != null && alt.length >= 3) {
              appendExtra('image_alt', alt);
            }
            for (final blip in XmlNav.allDescendants(pic, 'blip')) {
              final rId = XmlNav.attr(blip, 'embed') ?? XmlNav.attr(blip, 'link');
              if (rId == null || !drawingRels.containsKey(rId)) continue;
              final mediaPath = SafeZipArchive.resolveRelativePath(resolved, drawingRels[rId]!.target);
              if (mediaPath == null || !zip.containsPath(mediaPath)) continue;
              imageCollector.collectFromZip(
                zip,
                zipPath: mediaPath,
                sourceName: '${locator ?? 'workbook.xlsx'}#$sheetName/$mediaPath',
                altText: alt,
                heading: sheetName,
                locationMetadata: {
                  'kind': 'xlsx_image_ocr',
                  'sheetIndex': sheetIndex,
                  'sheetName': sheetName,
                  if (alt != null && alt.isNotEmpty) 'altText': alt,
                },
              );
            }
          }
        } catch (_) {}
      }
    }
  }

  static ({SpreadsheetSheet sheet, int cellsExtracted, bool truncated}) _parseWorksheetXml({
    required String sheetXml,
    required int sheetIndex,
    required String sheetName,
    required List<String> sharedStrings,
    required Set<int> dateStyleIndices,
    required bool date1904,
    required int remainingCells,
    required StringBuffer rawBuffer,
    String? locator,
  }) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(sheetXml);
    } catch (e) {
      throw DocumentParseException('XLSX worksheet "$sheetName" XML is malformed.', locator: locator, format: 'xlsx', cause: e);
    }

    final sheetData = XmlNav.firstDescendant(doc.rootElement, 'sheetData');
    if (sheetData == null) {
      return (
        sheet: SpreadsheetSheet(sheetIndex: sheetIndex, name: sheetName, headers: const [], rows: const [], columnCount: 0),
        cellsExtracted: 0,
        truncated: false,
      );
    }

    final rawRows = <({int worksheetRow, Map<int, String> cellsByCol, int maxCol})>[];
    var maxColOverall = -1;
    var cellsExtracted = 0;
    var truncated = false;
    var implicitRow = 0;

    for (final rowEl in XmlNav.directChildren(sheetData, 'row')) {
      if (rawRows.length >= maxRowsPerSheet || cellsExtracted >= remainingCells) {
        truncated = true;
        break;
      }
      implicitRow += 1;
      final rowNum = int.tryParse(XmlNav.attr(rowEl, 'r') ?? '') ?? implicitRow;
      implicitRow = rowNum;

      final cellsByCol = <int, String>{};
      var rowMaxCol = -1;
      var implicitCol = 0;

      for (final cellEl in XmlNav.directChildren(rowEl, 'c')) {
        if (cellsExtracted >= remainingCells) {
          truncated = true;
          break;
        }
        final ref = XmlNav.attr(cellEl, 'r');
        final colIdx = ref != null ? (_parseColumnIndex(ref) ?? implicitCol) : implicitCol;
        implicitCol = colIdx + 1;
        if (colIdx < 0 || colIdx >= maxColumnsPerSheet) continue;

        final value = _extractCellValue(cellEl, sharedStrings: sharedStrings, dateStyleIndices: dateStyleIndices, date1904: date1904);
        if (value.isNotEmpty) {
          cellsByCol[colIdx] = value;
          if (colIdx > rowMaxCol) rowMaxCol = colIdx;
          if (colIdx > maxColOverall) maxColOverall = colIdx;
          cellsExtracted += 1;
        }
      }

      if (cellsByCol.isNotEmpty) {
        rawRows.add((worksheetRow: rowNum, cellsByCol: cellsByCol, maxCol: rowMaxCol));
      }
    }

    if (rawRows.isEmpty || maxColOverall < 0) {
      return (
        sheet: SpreadsheetSheet(sheetIndex: sheetIndex, name: sheetName, headers: const [], rows: const [], columnCount: 0),
        cellsExtracted: cellsExtracted,
        truncated: truncated,
      );
    }

    final columnCount = maxColOverall + 1;

    // First non-empty row serves as column header labels when it has text headers;
    // blank header cells fall back to Excel column letters (A, B, C...).
    final firstRow = rawRows.first;
    final headers = <String>[
      for (var c = 0; c < columnCount; c++)
        (firstRow.cellsByCol[c]?.trim().isNotEmpty ?? false) ? firstRow.cellsByCol[c]!.trim() : spreadsheetColumnLabel(c),
    ];

    final dataRows = <SpreadsheetRow>[];
    if (rawRows.length == 1) {
      // Single-row sheet: keep row 0 directly in rawText so its headers/values remain indexed and visible.
      final cells = <String>[for (var c = 0; c < columnCount; c++) firstRow.cellsByCol[c] ?? ''];
      final headerLine = headers.join(' | ');
      if (rawBuffer.isNotEmpty) rawBuffer.write('\n\n');
      final start = rawBuffer.length;
      rawBuffer.write(headerLine);
      final end = rawBuffer.length;
      dataRows.add(
        SpreadsheetRow(rowIndex: 0, worksheetRowNumber: firstRow.worksheetRow, cells: cells, startOffset: start, endOffset: end),
      );
    } else {
      for (var i = 1; i < rawRows.length; i++) {
        final rawRow = rawRows[i];
        final cells = <String>[for (var c = 0; c < columnCount; c++) rawRow.cellsByCol[c] ?? ''];
        final formatted = _formatRowText(headers, cells);
        if (formatted.isEmpty) continue;

        if (rawBuffer.isNotEmpty) {
          rawBuffer.write(dataRows.isEmpty ? '\n\n' : '\n');
        }
        final start = rawBuffer.length;
        rawBuffer.write(formatted);
        final end = rawBuffer.length;

        dataRows.add(
          SpreadsheetRow(
            rowIndex: dataRows.length,
            worksheetRowNumber: rawRow.worksheetRow,
            cells: cells,
            startOffset: start,
            endOffset: end,
          ),
        );
      }
    }

    return (
      sheet: SpreadsheetSheet(sheetIndex: sheetIndex, name: sheetName, headers: headers, rows: dataRows, columnCount: columnCount),
      cellsExtracted: cellsExtracted,
      truncated: truncated,
    );
  }

  static String _formatRowText(List<String> headers, List<String> cells) {
    final parts = <String>[];
    for (var col = 0; col < cells.length; col++) {
      final cell = cells[col].replaceAll('\r\n', ' ').replaceAll('\n', ' ').trim();
      if (cell.isEmpty) continue;
      final header = col < headers.length && headers[col].trim().isNotEmpty ? headers[col].trim() : spreadsheetColumnLabel(col);
      parts.add('$header: $cell');
    }
    return parts.join(' | ');
  }

  static List<String> _parseSharedStrings(String? xmlText) {
    if (xmlText == null || xmlText.trim().isEmpty) return const [];
    try {
      final doc = XmlDocument.parse(xmlText);
      final strings = <String>[];
      for (final si in XmlNav.directChildren(doc.rootElement, 'si')) {
        final buf = StringBuffer();
        for (final t in XmlNav.allDescendants(si, 't')) {
          buf.write(t.innerText);
        }
        strings.add(buf.toString());
      }
      return strings;
    } catch (_) {
      return const [];
    }
  }

  static Set<int> _parseDateStyleIndices(String? xmlText) {
    if (xmlText == null || xmlText.trim().isEmpty) return const {};
    try {
      final doc = XmlDocument.parse(xmlText);
      final customDateFmtIds = <int>{};
      final numFmts = XmlNav.firstDescendant(doc.rootElement, 'numFmts');
      if (numFmts != null) {
        for (final nf in XmlNav.directChildren(numFmts, 'numFmt')) {
          final id = int.tryParse(XmlNav.attr(nf, 'numFmtId') ?? '');
          final code = (XmlNav.attr(nf, 'formatCode') ?? '').toLowerCase();
          if (id != null && _looksLikeDateFormat(code)) {
            customDateFmtIds.add(id);
          }
        }
      }

      final dateStyles = <int>{};
      final cellXfs = XmlNav.firstDescendant(doc.rootElement, 'cellXfs');
      if (cellXfs != null) {
        var idx = 0;
        for (final xf in XmlNav.directChildren(cellXfs, 'xf')) {
          final numFmtId = int.tryParse(XmlNav.attr(xf, 'numFmtId') ?? '');
          if (numFmtId != null && (_isBuiltinDateNumFmt(numFmtId) || customDateFmtIds.contains(numFmtId))) {
            dateStyles.add(idx);
          }
          idx += 1;
        }
      }
      return dateStyles;
    } catch (_) {
      return const {};
    }
  }

  static bool _isBuiltinDateNumFmt(int id) => (id >= 14 && id <= 22) || (id >= 45 && id <= 47);

  static bool _looksLikeDateFormat(String formatCode) {
    // Strip quoted literals and bracketed locale/color codes.
    final stripped = formatCode.replaceAll(RegExp(r'"[^"]*"'), '').replaceAll(RegExp(r'\[[^\]]*\]'), '');
    return stripped.contains('yy') || stripped.contains('dd') || (stripped.contains('mm') && !stripped.contains('0'));
  }

  static String _extractCellValue(
    XmlElement cellEl, {
    required List<String> sharedStrings,
    required Set<int> dateStyleIndices,
    required bool date1904,
  }) {
    final type = XmlNav.attr(cellEl, 't');
    final styleIdx = int.tryParse(XmlNav.attr(cellEl, 's') ?? '');
    final vEl = XmlNav.directChild(cellEl, 'v');
    final fEl = XmlNav.directChild(cellEl, 'f');
    final isEl = XmlNav.directChild(cellEl, 'is');

    if (type == 'inlineStr' && isEl != null) {
      final buf = StringBuffer();
      for (final t in XmlNav.allDescendants(isEl, 't')) {
        buf.write(t.innerText);
      }
      return buf.toString().trim();
    }

    final rawValue = vEl?.innerText;
    if (type == 's') {
      final ssIdx = int.tryParse(rawValue?.trim() ?? '');
      if (ssIdx != null && ssIdx >= 0 && ssIdx < sharedStrings.length) {
        return sharedStrings[ssIdx].trim();
      }
      return '';
    }

    if (type == 'b') {
      if (rawValue == '1' || rawValue?.toLowerCase() == 'true') return 'TRUE';
      if (rawValue == '0' || rawValue?.toLowerCase() == 'false') return 'FALSE';
    }

    if (type == 'str' || type == 'e') {
      if (rawValue != null && rawValue.trim().isNotEmpty) return rawValue.trim();
    }

    // Numeric value or formula cached value `<v>`.
    if (rawValue != null && rawValue.trim().isNotEmpty) {
      final trimmed = rawValue.trim();
      if (styleIdx != null && dateStyleIndices.contains(styleIdx)) {
        final serial = double.tryParse(trimmed);
        if (serial != null && serial >= 0 && serial < 2958466) {
          return _formatExcelSerialDate(serial, date1904: date1904);
        }
      }
      return _normalizeNumericString(trimmed);
    }

    // Formula fallback when cached `<v>` is absent.
    if (fEl != null) {
      final formula = fEl.innerText.trim();
      if (formula.isNotEmpty) {
        return formula.startsWith('=') ? formula : '=$formula';
      }
    }

    return '';
  }

  static String _normalizeNumericString(String raw) {
    final parsed = double.tryParse(raw);
    if (parsed == null || parsed.isNaN || parsed.isInfinite) return raw;
    if (parsed == parsed.truncateToDouble() && !raw.contains('E') && !raw.contains('e')) {
      return parsed.toInt().toString();
    }
    return raw;
  }

  static String _formatExcelSerialDate(double serial, {required bool date1904}) {
    final days = serial.floor();
    final epoch = date1904 ? DateTime.utc(1904, 1, 1) : DateTime.utc(1899, 12, 30);
    // In 1900 date system, Excel treats 1900 as a leap year (serial 60 = Feb 29 1900).
    final adjustedDays = (!date1904 && days < 60 && days > 0) ? days + 1 : days;
    final dt = epoch.add(Duration(days: adjustedDays));
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Parses the column letters from an Excel cell reference (e.g. `'AA12' -> 26`).
  static int? _parseColumnIndex(String cellRef) {
    var col = 0;
    var hasLetters = false;
    for (var i = 0; i < cellRef.length; i++) {
      final c = cellRef.codeUnitAt(i);
      if (c >= 0x41 && c <= 0x5A) {
        hasLetters = true;
        col = col * 26 + (c - 0x40);
      } else if (c >= 0x61 && c <= 0x7A) {
        hasLetters = true;
        col = col * 26 + (c - 0x60);
      } else {
        break;
      }
    }
    return hasLetters ? col - 1 : null;
  }

  static int _naturalPathCompare(String a, String b) {
    final na = int.tryParse(RegExp(r'(\d+)').firstMatch(a)?.group(1) ?? '');
    final nb = int.tryParse(RegExp(r'(\d+)').firstMatch(b)?.group(1) ?? '');
    if (na != null && nb != null && na != nb) return na.compareTo(nb);
    return a.compareTo(b);
  }

  static String _extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }
}
