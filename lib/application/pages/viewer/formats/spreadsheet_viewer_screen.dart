import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/overlays/context_menu.dart';
import 'package:folio_agent/application/core/widgets/components/highlighted_text.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/parsers/office/xlsx_document_parser.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

class _SpreadsheetCellMatch {
  final int sheetIndex;
  final int rowIndex;
  final int colIndex;

  const _SpreadsheetCellMatch({required this.sheetIndex, required this.rowIndex, required this.colIndex});
}

/// Shared virtualized Spreadsheet Viewer supporting both multi-sheet `.xlsx`
/// workbooks (with Ink [ShadTabs] sheet selector) and single-sheet `.csv`/`.tsv`
/// tables.
class SpreadsheetViewerScreen extends StatefulWidget {
  const SpreadsheetViewerScreen({
    super.key,
    required this.document,
    required this.folderName,
    required this.workbook,
    required this.encoding,
    required this.onOpenExternally,
    this.initialTarget,
    this.initialReadingState,
    this.onReadingStateChanged,
  });

  final IndexedDocument document;
  final String folderName;
  final SpreadsheetWorkbook workbook;
  final String encoding;
  final VoidCallback onOpenExternally;
  final DocumentNavigationTarget? initialTarget;
  final DocumentReadingState? initialReadingState;
  final ValueChanged<DocumentReadingState>? onReadingStateChanged;

  @override
  State<SpreadsheetViewerScreen> createState() => _SpreadsheetViewerScreenState();
}

class _SpreadsheetViewerScreenState extends State<SpreadsheetViewerScreen> {
  static const double _rowHeight = 48.0;
  static const double _rowNumberWidth = 64.0;
  static const double _columnWidth = 180.0;
  static const _excerptBuilder = ExcerptBuilder();

  final _verticalController = ScrollController();
  final _horizontalController = ScrollController();
  final _findController = TextEditingController();
  final _findFocusNode = FocusNode();
  late final ShadTabsController<int> _sheetTabsController;
  Timer? _readingStateDebounce;
  bool _hasDirtyReadingState = false;

  int _activeSheetIndex = 0;
  bool _findBarVisible = false;
  List<String> _activeNeedles = const [];
  List<_SpreadsheetCellMatch> _matches = const [];
  int _activeMatchIndex = -1;
  int? _targetRow;
  int? _targetColumn;

  bool get _isCsv => widget.workbook.format == 'csv';

  SpreadsheetSheet? get _activeSheet =>
      widget.workbook.sheets.isEmpty ? null : widget.workbook.sheets[_activeSheetIndex.clamp(0, widget.workbook.sheets.length - 1)];

  @override
  void initState() {
    super.initState();
    _activeSheetIndex = _resolveInitialSheetIndex();
    _sheetTabsController = ShadTabsController<int>(value: _activeSheetIndex);
    _initializeFromTarget();
    _verticalController.addListener(_handleScrollChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.initialTarget != null) {
        _jumpToTargetCell(animate: false);
      } else {
        final savedOffset = widget.initialReadingState?.scrollOffset;
        if (savedOffset != null && savedOffset > 0 && _verticalController.hasClients) {
          _verticalController.jumpTo(savedOffset.clamp(0.0, _verticalController.position.maxScrollExtent));
        }
      }
    });
  }

  @override
  void dispose() {
    _readingStateDebounce?.cancel();
    if (_hasDirtyReadingState) {
      _persistReadingStateNow();
    }
    _verticalController.removeListener(_handleScrollChanged);
    _verticalController.dispose();
    _horizontalController.dispose();
    _findController.dispose();
    _findFocusNode.dispose();
    _sheetTabsController.dispose();
    super.dispose();
  }

  int _resolveInitialSheetIndex() {
    final sheets = widget.workbook.sheets;
    if (sheets.isEmpty) return 0;

    final target = widget.initialTarget;
    if (target != null) {
      if (target.sheetIndex != null && target.sheetIndex! >= 0 && target.sheetIndex! < sheets.length) {
        return target.sheetIndex!;
      }
      if (target.sheetName != null && target.sheetName!.trim().isNotEmpty) {
        final lower = target.sheetName!.trim().toLowerCase();
        final match = sheets.indexWhere((s) => s.name.toLowerCase() == lower);
        if (match >= 0) return match;
      }
    }

    final savedId = widget.initialReadingState?.paragraphId;
    if (savedId != null && savedId.startsWith('sheet-')) {
      final parsed = int.tryParse(savedId.substring(6));
      if (parsed != null && parsed >= 0 && parsed < sheets.length) {
        return parsed;
      }
    }
    return 0;
  }

  void _handleScrollChanged() {
    if (!_verticalController.hasClients || widget.onReadingStateChanged == null) return;
    _hasDirtyReadingState = true;
    _readingStateDebounce?.cancel();
    _readingStateDebounce = Timer(AppMotion.slow, _persistReadingStateNow);
  }

  void _persistReadingStateNow() {
    _hasDirtyReadingState = false;
    final callback = widget.onReadingStateChanged;
    if (callback == null) return;
    final offset = _verticalController.hasClients ? _verticalController.offset : widget.initialReadingState?.scrollOffset;
    callback(
      DocumentReadingState(
        documentId: widget.document.id,
        scrollOffset: offset,
        paragraphId: widget.workbook.sheets.length > 1 ? 'sheet-$_activeSheetIndex' : null,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }

  void _initializeFromTarget() {
    final target = widget.initialTarget;
    if (target == null) return;

    _targetRow = target.rowIndex;
    _targetColumn = target.columnIndex;

    final needles = <String>[
      if (target.matchedTerms.isNotEmpty) ...target.matchedTerms,
      if (target.matchedTerms.isEmpty && target.highlightQuery != null && target.highlightQuery!.trim().isNotEmpty)
        target.highlightQuery!.trim(),
    ];

    if (needles.isNotEmpty) {
      _activeNeedles = needles;
      _findController.text = needles.first;
      _findBarVisible = true;
      _matches = _findMatchingCells(needles);

      if (_matches.isNotEmpty) {
        var bestIdx = 0;
        for (var i = 0; i < _matches.length; i++) {
          final m = _matches[i];
          if (m.sheetIndex == _activeSheetIndex &&
              (_targetRow == null || m.rowIndex == _targetRow) &&
              (_targetColumn == null || m.colIndex == _targetColumn)) {
            bestIdx = i;
            break;
          }
          if (m.sheetIndex == _activeSheetIndex && _targetRow != null && m.rowIndex == _targetRow) {
            bestIdx = i;
          }
        }
        _activeMatchIndex = bestIdx;
        final chosen = _matches[bestIdx];
        _activeSheetIndex = chosen.sheetIndex;
        _sheetTabsController.select(_activeSheetIndex);
        _targetRow = chosen.rowIndex;
        _targetColumn = chosen.colIndex;
      }
    }
  }

  List<_SpreadsheetCellMatch> _findMatchingCells(List<String> needles) {
    final matches = <_SpreadsheetCellMatch>[];
    for (final sheet in widget.workbook.sheets) {
      for (var r = 0; r < sheet.rows.length; r++) {
        final cells = sheet.rows[r].cells;
        for (var c = 0; c < cells.length; c++) {
          if (_excerptBuilder.findMatchSpans(cells[c], needles).isNotEmpty) {
            matches.add(_SpreadsheetCellMatch(sheetIndex: sheet.sheetIndex, rowIndex: r, colIndex: c));
          }
        }
      }
    }
    return matches;
  }

  void _selectSheet(int sheetIndex, {bool clearTarget = true}) {
    if (sheetIndex < 0 || sheetIndex >= widget.workbook.sheets.length) return;
    if (_activeSheetIndex == sheetIndex && !clearTarget) return;
    setState(() {
      _activeSheetIndex = sheetIndex;
      _sheetTabsController.select(sheetIndex);
      if (clearTarget) {
        _targetRow = null;
        _targetColumn = null;
      }
    });
    _hasDirtyReadingState = true;
    _readingStateDebounce?.cancel();
    _readingStateDebounce = Timer(AppMotion.slow, _persistReadingStateNow);
    if (clearTarget) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_verticalController.hasClients) _verticalController.jumpTo(0);
        if (_horizontalController.hasClients) _horizontalController.jumpTo(0);
      });
    }
  }

  void _updateFindQuery(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _activeNeedles = const [];
        _matches = const [];
        _activeMatchIndex = -1;
      });
      return;
    }

    final needles = [trimmed];
    final matches = _findMatchingCells(needles);
    setState(() {
      _activeNeedles = needles;
      _matches = matches;
      _activeMatchIndex = matches.isEmpty ? -1 : 0;
      if (matches.isNotEmpty) {
        final first = matches.first;
        _activeSheetIndex = first.sheetIndex;
        _sheetTabsController.select(first.sheetIndex);
        _targetRow = first.rowIndex;
        _targetColumn = first.colIndex;
      }
    });
    if (matches.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToTargetCell(animate: true));
    }
  }

  void _stepMatch(int delta) {
    if (_matches.isEmpty) return;
    setState(() {
      _activeMatchIndex = (_activeMatchIndex + delta) % _matches.length;
      if (_activeMatchIndex < 0) _activeMatchIndex += _matches.length;
      final match = _matches[_activeMatchIndex];
      _activeSheetIndex = match.sheetIndex;
      _sheetTabsController.select(match.sheetIndex);
      _targetRow = match.rowIndex;
      _targetColumn = match.colIndex;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToTargetCell(animate: true));
  }

  void _jumpToTargetCell({required bool animate}) {
    if (!mounted) return;
    final row = _targetRow;
    if (row != null && _verticalController.hasClients) {
      final maxV = _verticalController.position.maxScrollExtent;
      final targetV = math.max(0.0, (row * _rowHeight) - (_rowHeight * 2)).clamp(0.0, maxV);
      if (animate && context.animationsEnabled) {
        unawaited(_verticalController.animateTo(targetV, duration: AppMotion.fast, curve: AppMotion.standard));
      } else {
        _verticalController.jumpTo(targetV);
      }
    }

    final col = _targetColumn;
    if (col != null && _horizontalController.hasClients) {
      final maxH = _horizontalController.position.maxScrollExtent;
      final targetH = math.max(0.0, (col * _columnWidth) - (_columnWidth * 0.5)).clamp(0.0, maxH);
      if (animate && context.animationsEnabled) {
        unawaited(_horizontalController.animateTo(targetH, duration: AppMotion.fast, curve: AppMotion.standard));
      } else {
        _horizontalController.jumpTo(targetH);
      }
    }
  }

  String _delimiterLabel(String delimiter) => switch (delimiter) {
    ',' => 'Comma',
    ';' => 'Semicolon',
    '\t' => 'Tab',
    '|' => 'Pipe',
    _ => delimiter,
  };

  String _activeCellLabel(SpreadsheetSheet sheet) {
    final rowLabel = 'Row ${_targetRow! + 1}';
    if (_isCsv) {
      return _targetColumn != null ? '$rowLabel · Col ${_targetColumn! + 1}' : rowLabel;
    }
    final colSuffix = _targetColumn != null ? ' · Col ${spreadsheetColumnLabel(_targetColumn!)}' : '';
    if (widget.workbook.sheets.length > 1) {
      return '${sheet.name} · $rowLabel$colSuffix';
    }
    return '$rowLabel$colSuffix';
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final sheet = _activeSheet;
    final sheets = widget.workbook.sheets;

    final subtitleParts = <String>[
      widget.folderName,
      if (sheets.length > 1) '${sheets.length} sheets',
      if (sheet != null) '${sheet.rows.length} rows · ${sheet.columnCount} cols',
      if (sheet?.delimiter != null) _delimiterLabel(sheet!.delimiter!),
      formatByteSize(widget.document.fileSize),
    ];

    return DocumentFindShortcutScope(
      onFind: () {
        if (!_findBarVisible) {
          setState(() => _findBarVisible = true);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _findFocusNode.requestFocus();
        });
      },
      onEscape: () {
        if (_findBarVisible) {
          setState(() => _findBarVisible = false);
          return true;
        }
        return false;
      },
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: AppBar(
          backgroundColor: colors.background,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.document.fileName, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                subtitleParts.join(' · '),
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            IconButton(
              key: const Key('csv_toggle_find_button'),
              tooltip: _findBarVisible ? 'Hide find' : 'Find in spreadsheet',
              icon: Icon(_findBarVisible ? Icons.search_off_rounded : Icons.search_rounded),
              onPressed: () => setState(() => _findBarVisible = !_findBarVisible),
            ),
            IconButton(
              key: const Key('csv_open_external_button'),
              tooltip: 'Open in external app',
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: widget.onOpenExternally,
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_findBarVisible) _buildFindBar(context),
            if (sheets.length > 1) _buildSheetTabsBar(context, sheets),
            if (widget.workbook.truncated)
              Container(
                color: colors.ground,
                padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 4),
                child: Row(
                  children: [
                    Icon(Icons.info_outline_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Large workbook preview capped at ${widget.workbook.totalCellsExtracted} cells. Open externally for full spreadsheet.',
                        style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                      ),
                    ),
                  ],
                ),
              ),
            if (_targetRow != null && sheet != null)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 8),
                child: Row(
                  children: [
                    StatusPill(
                      key: const Key('csv_active_cell_pill'),
                      label: _activeCellLabel(sheet),
                      icon: Icons.my_location_rounded,
                      tone: StatusPillTone.primary,
                    ),
                    const SizedBox(width: 8),
                    ShadButton.ghost(
                      size: ShadButtonSize.sm,
                      onPressed: () => _jumpToTargetCell(animate: true),
                      child: const Text('Jump to row'),
                    ),
                    if (_targetRow != null && _targetRow! < sheet.rows.length)
                      IconButton(
                        key: const Key('csv_copy_active_button'),
                        tooltip: _targetColumn != null ? 'Copy cell value' : 'Copy row',
                        icon: const Icon(Icons.content_copy_rounded, size: AppIconSize.control),
                        onPressed: () {
                          final row = sheet.rows[_targetRow!];
                          final text = (_targetColumn != null && _targetColumn! < row.cells.length)
                              ? row.cells[_targetColumn!]
                              : row.cells.join('\t');
                          unawaited(Clipboard.setData(ClipboardData(text: text)));
                          showAppToast(_targetColumn != null ? 'Copied cell value' : 'Copied row to clipboard');
                        },
                      ),
                  ],
                ),
              ),
            Expanded(
              child: sheet == null || sheet.columnCount == 0
                  ? Center(
                      child: Text(
                        _isCsv ? 'This CSV file contains no rows.' : 'This worksheet contains no cells.',
                        style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final computedWidth = _rowNumberWidth + (sheet.columnCount * _columnWidth);
                        final totalWidth = math.max(constraints.maxWidth, computedWidth);

                        return SingleChildScrollView(
                          controller: _horizontalController,
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: totalWidth,
                            height: constraints.maxHeight,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _buildHeaderRow(context, sheet),
                                Expanded(
                                  child: ListView.builder(
                                    key: ValueKey('spreadsheet_grid_${sheet.sheetIndex}'),
                                    controller: _verticalController,
                                    itemCount: sheet.rows.length,
                                    itemExtent: _rowHeight,
                                    itemBuilder: (context, index) => _buildDataRow(context, sheet.rows[index]),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSheetTabsBar(BuildContext context, List<SpreadsheetSheet> sheets) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      color: colors.ground,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tabsMinWidth = sheets.length * 132.0;
          final barWidth = math.max(constraints.maxWidth, tabsMinWidth);

          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: barWidth,
              child: ShadTabs<int>(
                key: const Key('spreadsheet_sheet_tabs'),
                controller: _sheetTabsController,
                padding: const EdgeInsetsDirectional.all(4),
                decoration: ShadDecoration(
                  color: colors.secondary,
                  border: ShadBorder.all(width: 0, radius: BorderRadius.circular(AppRadii.md)),
                ),
                onChanged: (sheetIdx) => _selectSheet(sheetIdx),
                tabs: [
                  for (final sheet in sheets)
                    ShadTab<int>(
                      value: sheet.sheetIndex,
                      height: 36,
                      padding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
                      decoration: ShadDecoration(
                        color: Colors.transparent,
                        border: ShadBorder.all(width: 0, radius: BorderRadius.circular(AppRadii.sm)),
                      ),
                      selectedDecoration: ShadDecoration(
                        color: colors.card,
                        border: ShadBorder.all(width: 0, radius: BorderRadius.circular(AppRadii.sm)),
                      ),
                      child: KeyedSubtree(
                        key: Key('spreadsheet_sheet_tab_${sheet.sheetIndex}'),
                        child: Text(
                          sheet.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelLarge!.copyWith(
                            color: _activeSheetIndex == sheet.sheetIndex ? colors.foreground : colors.mutedForeground,
                            leadingDistribution: TextLeadingDistribution.even,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFindBar(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final matchLabel = _matches.isEmpty ? '0 / 0' : '${_activeMatchIndex + 1} / ${_matches.length}';

    return Container(
      color: colors.ground,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: ShadInput(
              key: const Key('csv_find_input'),
              controller: _findController,
              focusNode: _findFocusNode,
              placeholder: const Text('Find in cells...'),
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
              constraints: const BoxConstraints(minHeight: 40),
              leading: Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: Icon(Icons.search_rounded, size: AppIconSize.control, color: colors.mutedForeground),
              ),
              onChanged: _updateFindQuery,
              onSubmitted: (_) => _stepMatch(1),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            matchLabel,
            key: const Key('csv_find_counter'),
            style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          IconButton(
            key: const Key('csv_find_prev'),
            tooltip: 'Previous cell',
            icon: const Icon(Icons.keyboard_arrow_up_rounded),
            onPressed: _matches.isEmpty ? null : () => _stepMatch(-1),
          ),
          IconButton(
            key: const Key('csv_find_next'),
            tooltip: 'Next cell',
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
            onPressed: _matches.isEmpty ? null : () => _stepMatch(1),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderRow(BuildContext context, SpreadsheetSheet sheet) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      height: _rowHeight,
      color: colors.secondary,
      child: Row(
        children: [
          SizedBox(
            width: _rowNumberWidth,
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
              child: Text(
                '#',
                textAlign: TextAlign.end,
                style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
          ),
          for (var c = 0; c < sheet.headers.length; c++)
            SizedBox(
              width: _columnWidth,
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
                child: Text(
                  sheet.headers[c],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall!.copyWith(color: colors.foreground),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDataRow(BuildContext context, SpreadsheetRow row) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isTargetRow = _targetRow == row.rowIndex;
    final rowBg = isTargetRow ? colors.accent : (row.rowIndex.isEven ? colors.background : colors.ground);

    return Container(
      key: Key('csv_row_${row.rowIndex}'),
      height: _rowHeight,
      color: rowBg,
      child: Row(
        children: [
          SizedBox(
            width: _rowNumberWidth,
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
              child: Text(
                '${row.rowIndex + 1}',
                textAlign: TextAlign.end,
                style: textTheme.bodySmall!.copyWith(
                  color: isTargetRow ? colors.foreground : colors.mutedForeground,
                  fontFamily: 'monospace',
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          for (var c = 0; c < row.cells.length; c++) _buildCell(context, row: row, colIndex: c, text: row.cells[c]),
        ],
      ),
    );
  }

  Widget _buildCell(BuildContext context, {required SpreadsheetRow row, required int colIndex, required String text}) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isFocusedCell = _targetRow == row.rowIndex && _targetColumn == colIndex;
    final spans = _activeNeedles.isEmpty ? const <HighlightSpan>[] : _excerptBuilder.findMatchSpans(text, _activeNeedles);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() {
        _targetRow = row.rowIndex;
        _targetColumn = colIndex;
      }),
      onSecondaryTapDown: (details) => unawaited(_showCellContextMenu(context, details.globalPosition, row, colIndex, text)),
      child: Container(
        key: Key('csv_cell_${row.rowIndex}_$colIndex'),
        width: _columnWidth,
        height: _rowHeight,
        alignment: AlignmentDirectional.centerStart,
        padding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
        decoration: isFocusedCell
            ? BoxDecoration(
                color: colors.selection,
                border: Border.all(color: colors.ring, width: 2),
                borderRadius: BorderRadius.circular(AppRadii.xs),
              )
            : null,
        child: HighlightedText(
          text: text,
          spans: spans,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodyMedium!.copyWith(color: colors.foreground, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ),
    );
  }

  Future<void> _showCellContextMenu(BuildContext context, Offset globalPosition, SpreadsheetRow row, int colIndex, String cellText) async {
    setState(() {
      _targetRow = row.rowIndex;
      _targetColumn = colIndex;
    });
    final chosen = await showInkContextMenu<String>(
      context,
      globalPosition: globalPosition,
      actions: const [
        InkContextMenuAction(value: 'copy_cell', label: 'Copy cell', icon: Icons.content_copy_rounded),
        InkContextMenuAction(value: 'copy_row', label: 'Copy row (TSV)', icon: Icons.table_rows_rounded),
      ],
    );
    if (chosen == 'copy_cell') {
      await Clipboard.setData(ClipboardData(text: cellText));
      showAppToast('Copied cell value');
    } else if (chosen == 'copy_row') {
      await Clipboard.setData(ClipboardData(text: row.cells.join('\t')));
      showAppToast('Copied row to clipboard');
    }
  }
}
