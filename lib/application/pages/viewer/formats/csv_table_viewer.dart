import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/pages/viewer/formats/spreadsheet_viewer_screen.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/parsers/text/csv_document_parser.dart';
import 'package:folio_agent/services/parsers/office/xlsx_document_parser.dart';

/// Virtualized internal CSV/TSV table viewer.
///
/// Delegates to the shared [SpreadsheetViewerScreen] while preserving the
/// single-sheet CSV adapter signature and row/column navigation semantics.
class CsvTableViewer extends StatelessWidget {
  const CsvTableViewer({
    super.key,
    required this.document,
    required this.folderName,
    required this.table,
    required this.encoding,
    required this.onOpenExternally,
    this.initialTarget,
    this.initialReadingState,
    this.onReadingStateChanged,
  });

  final IndexedDocument document;
  final String folderName;
  final CsvTableData table;
  final String encoding;
  final VoidCallback onOpenExternally;
  final DocumentNavigationTarget? initialTarget;
  final DocumentReadingState? initialReadingState;
  final ValueChanged<DocumentReadingState>? onReadingStateChanged;

  @override
  Widget build(BuildContext context) {
    final workbook = SpreadsheetWorkbook.fromCsv(table, rawText: '');
    return SpreadsheetViewerScreen(
      document: document,
      folderName: folderName,
      workbook: workbook,
      encoding: encoding,
      onOpenExternally: onOpenExternally,
      initialTarget: initialTarget,
      initialReadingState: initialReadingState,
      onReadingStateChanged: onReadingStateChanged,
    );
  }
}
