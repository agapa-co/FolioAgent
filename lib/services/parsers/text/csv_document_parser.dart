import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/parsers/common/text_decoding.dart';

/// Parsed row inside a [CsvTableData], retaining exact source offsets & line span.
class CsvTableRow {
  /// 0-based data row index (excluding the header row).
  final int rowIndex;
  final List<String> cells;
  final int startOffset;
  final int endOffset;
  final int lineStart;
  final int lineEnd;

  const CsvTableRow({
    required this.rowIndex,
    required this.cells,
    required this.startOffset,
    required this.endOffset,
    required this.lineStart,
    required this.lineEnd,
  });
}

/// Structured representation of a CSV/TSV table shared between
/// [CsvDocumentParser] and the internal CSV table viewer so row/column indices
/// match 1:1.
class CsvTableData {
  final String delimiter;
  final List<String> headers;
  final List<CsvTableRow> rows;
  final int columnCount;

  const CsvTableData({required this.delimiter, required this.headers, required this.rows, required this.columnCount});
}

/// Replaceable RFC-4180 CSV/TSV parser supporting delimiter detection, quoted
/// multiline fields, escaped quotes (`""`), header extraction, and exact row /
/// column anchors.
class CsvDocumentParser implements IDocumentParser {
  static const int maxRows = 200000;
  static const int maxColumns = 1000;
  static const int maxCellLength = 512 * 1024;

  const CsvDocumentParser();

  @override
  String get id => 'csv';

  @override
  String get formatName => 'CSV';

  @override
  Set<String> get supportedExtensions => const {'csv', 'tsv'};

  @override
  Set<String> get supportedMimeTypes => const {'text/csv', 'text/tab-separated-values', 'application/csv'};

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
    final decoded = decodeDocumentText(input.bytes, maxBytes: input.maxBytes, locator: input.locator, format: id);
    final raw = decoded.text;
    final preferredDelimiter = _extensionOf(input.fileName) == 'tsv' || input.mimeType.toLowerCase() == 'text/tab-separated-values'
        ? '\t'
        : null;

    final table = parseTable(raw, preferredDelimiter: preferredDelimiter, locator: input.locator);
    final blocks = <ExtractedBlock>[];

    for (final row in table.rows) {
      final parts = <String>[];
      for (var col = 0; col < row.cells.length; col++) {
        final cell = row.cells[col].trim();
        if (cell.isEmpty) continue;
        final header = col < table.headers.length && table.headers[col].trim().isNotEmpty ? table.headers[col].trim() : 'Column ${col + 1}';
        parts.add('$header: $cell');
      }
      if (parts.isEmpty) continue;

      blocks.add(
        ExtractedBlock(
          type: ExtractedBlockType.tableRow,
          text: parts.join(' | '),
          startOffset: row.startOffset,
          endOffset: row.endOffset,
          heading: table.headers.isEmpty ? null : table.headers.take(6).join(' · '),
          lineStart: row.lineStart,
          lineEnd: row.lineEnd,
          locationMetadata: {
            'kind': 'csv',
            'rowIndex': row.rowIndex,
            'rowStart': row.rowIndex,
            'rowEnd': row.rowIndex,
            'lineStart': row.lineStart,
            'lineEnd': row.lineEnd,
            'delimiter': table.delimiter,
            'columnCount': table.columnCount,
          },
        ),
      );
    }

    // If a CSV contains only a header row and zero data rows, keep the header searchable.
    if (blocks.isEmpty && table.headers.any((h) => h.trim().isNotEmpty)) {
      blocks.add(
        ExtractedBlock(
          type: ExtractedBlockType.heading,
          text: table.headers.join(' | '),
          startOffset: 0,
          endOffset: raw.length,
          lineStart: 1,
          lineEnd: 1,
          locationMetadata: {
            'kind': 'csv',
            'rowIndex': 0,
            'rowStart': 0,
            'rowEnd': 0,
            'lineStart': 1,
            'lineEnd': 1,
            'delimiter': table.delimiter,
            'columnCount': table.columnCount,
          },
        ),
      );
    }

    return ExtractedDocument(
      rawText: raw,
      format: id,
      encoding: decoded.encoding,
      metadata: {'delimiter': table.delimiter, 'headers': table.headers, 'rowCount': table.rows.length, 'columnCount': table.columnCount},
      blocks: blocks,
    );
  }

  /// Parses raw CSV/TSV text into structured headers and rows with exact offsets.
  static CsvTableData parseTable(String raw, {String? preferredDelimiter, String? locator}) {
    if (raw.trim().isEmpty) {
      return CsvTableData(delimiter: preferredDelimiter ?? ',', headers: const [], rows: const [], columnCount: 0);
    }

    final delimiter = preferredDelimiter ?? detectDelimiter(raw);
    final delimCode = delimiter.codeUnitAt(0);
    final lineIndex = LineOffsetIndex.build(raw);

    final parsedRecords = <({List<String> cells, int start, int end})>[];
    final len = raw.length;
    var i = 0;

    while (i < len) {
      if (parsedRecords.length >= maxRows) {
        throw DocumentParseException('CSV exceeds maximum supported row limit ($maxRows rows).', locator: locator, format: 'csv');
      }

      final recordStart = i;
      final cells = <String>[];
      final cellBuffer = StringBuffer();
      var inQuotes = false;
      var fieldStarted = false;
      var recordEnd = i;

      while (i < len) {
        final code = raw.codeUnitAt(i);

        if (inQuotes) {
          if (code == 0x22) {
            // Quote character inside quoted field
            if (i + 1 < len && raw.codeUnitAt(i + 1) == 0x22) {
              cellBuffer.writeCharCode(0x22);
              i += 2;
            } else {
              inQuotes = false;
              i += 1;
            }
          } else {
            if (cellBuffer.length >= maxCellLength) {
              throw DocumentParseException('CSV cell exceeds maximum supported length.', locator: locator, format: 'csv');
            }
            cellBuffer.writeCharCode(code);
            i += 1;
          }
          recordEnd = i;
          continue;
        }

        if (!fieldStarted && code == 0x22) {
          inQuotes = true;
          fieldStarted = true;
          i += 1;
          recordEnd = i;
          continue;
        }

        if (code == delimCode) {
          if (cells.length >= maxColumns) {
            throw DocumentParseException('CSV exceeds maximum supported column limit ($maxColumns).', locator: locator, format: 'csv');
          }
          cells.add(cellBuffer.toString());
          cellBuffer.clear();
          fieldStarted = false;
          i += 1;
          recordEnd = i;
          continue;
        }

        if (code == 0x0D || code == 0x0A) {
          recordEnd = i;
          if (code == 0x0D && i + 1 < len && raw.codeUnitAt(i + 1) == 0x0A) {
            i += 2;
          } else {
            i += 1;
          }
          break;
        }

        fieldStarted = true;
        if (cellBuffer.length >= maxCellLength) {
          throw DocumentParseException('CSV cell exceeds maximum supported length.', locator: locator, format: 'csv');
        }
        cellBuffer.writeCharCode(code);
        i += 1;
        recordEnd = i;
      }

      cells.add(cellBuffer.toString());
      final isBlankLine = cells.length == 1 && cells.first.trim().isEmpty;
      if (!isBlankLine) {
        parsedRecords.add((cells: cells, start: recordStart, end: recordEnd));
      }
    }

    if (parsedRecords.isEmpty) {
      return CsvTableData(delimiter: delimiter, headers: const [], rows: const [], columnCount: 0);
    }

    var columnCount = 0;
    for (final record in parsedRecords) {
      if (record.cells.length > columnCount) {
        columnCount = record.cells.length;
      }
    }

    final rawHeaders = parsedRecords.first.cells;
    final headers = <String>[
      for (var col = 0; col < columnCount; col++)
        (col < rawHeaders.length && rawHeaders[col].trim().isNotEmpty) ? rawHeaders[col].trim() : 'Column ${col + 1}',
    ];

    final dataRows = <CsvTableRow>[];
    for (var r = 1; r < parsedRecords.length; r++) {
      final record = parsedRecords[r];
      final padded = <String>[for (var col = 0; col < columnCount; col++) col < record.cells.length ? record.cells[col] : ''];
      final lineStart = lineIndex.lineNumberAt(record.start);
      final lineEnd = lineIndex.lineNumberAt(record.end > record.start ? record.end - 1 : record.start);
      dataRows.add(
        CsvTableRow(
          rowIndex: r - 1,
          cells: padded,
          startOffset: record.start,
          endOffset: record.end,
          lineStart: lineStart,
          lineEnd: lineEnd,
        ),
      );
    }

    return CsvTableData(delimiter: delimiter, headers: headers, rows: dataRows, columnCount: columnCount);
  }

  /// Auto-detects the most consistent delimiter among `,`, `;`, `\t`, and `|`
  /// across the first several non-empty lines while respecting quotes.
  static String detectDelimiter(String raw) {
    const candidates = [',', ';', '\t', '|'];
    final sampleLines = <String>[];
    for (final line in raw.split(RegExp(r'\r\n|\r|\n'))) {
      if (line.trim().isNotEmpty) {
        sampleLines.add(line);
        if (sampleLines.length >= 10) break;
      }
    }
    if (sampleLines.isEmpty) return ',';

    var bestDelimiter = ',';
    var bestScore = -1.0;

    for (final candidate in candidates) {
      final counts = <int>[for (final line in sampleLines) _countUnquotedDelimiter(line, candidate)];
      final total = counts.fold<int>(0, (a, b) => a + b);
      if (total == 0) continue;
      final first = counts.first;
      final consistentLines = counts.where((c) => c == first && c > 0).length;
      final score = (consistentLines * 100.0) + total;
      if (score > bestScore) {
        bestScore = score;
        bestDelimiter = candidate;
      }
    }

    return bestDelimiter;
  }

  static int _countUnquotedDelimiter(String line, String delimiter) {
    final delimCode = delimiter.codeUnitAt(0);
    var inQuotes = false;
    var count = 0;
    for (var i = 0; i < line.length; i++) {
      final code = line.codeUnitAt(i);
      if (code == 0x22) {
        if (inQuotes && i + 1 < line.length && line.codeUnitAt(i + 1) == 0x22) {
          i += 1;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (!inQuotes && code == delimCode) {
        count += 1;
      }
    }
    return count;
  }

  static String _extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }
}
