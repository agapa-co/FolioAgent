import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/components/highlighted_text.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/parsers/office/docx_document_parser.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

class _DocxMatch {
  final String nodeId;
  final int globalStart;
  final int globalEnd;

  const _DocxMatch({required this.nodeId, required this.globalStart, required this.globalEnd});
}

/// Ink-styled internal DOCX reader.
///
/// Renders structured headings (`H1`–`H6`), formatted paragraphs (`Vazirmatn`
/// bold/italic/underline/monospace runs), lists, and responsive tables directly
/// from the original `.docx` file stream, jumps directly to any matched
/// `paragraphId` / heading / offset with Ink highlighting, provides outline
/// navigation and in-document find, persists reading position via Drift v2
/// [DocumentReadingState], and offers one-tap external app opening.
class DocxViewerScreen extends StatefulWidget {
  const DocxViewerScreen({
    super.key,
    required this.document,
    required this.folderName,
    required this.model,
    required this.onOpenExternally,
    this.initialTarget,
    this.initialReadingState,
    this.onReadingStateChanged,
  });

  final IndexedDocument document;
  final String folderName;
  final DocxDocumentModel model;
  final VoidCallback onOpenExternally;
  final DocumentNavigationTarget? initialTarget;
  final DocumentReadingState? initialReadingState;
  final ValueChanged<DocumentReadingState>? onReadingStateChanged;

  @override
  State<DocxViewerScreen> createState() => _DocxViewerScreenState();
}

class _DocxViewerScreenState extends State<DocxViewerScreen> {
  static const _excerptBuilder = ExcerptBuilder();

  final _scrollController = ScrollController();
  final _findController = TextEditingController();
  final _findFocusNode = FocusNode();
  final _activeTargetKey = GlobalKey();
  Timer? _readingStateDebounce;

  bool _findBarVisible = false;
  List<String> _activeNeedles = const [];
  List<_DocxMatch> _matches = const [];
  int _activeMatchIndex = -1;
  String? _activeNodeId;
  bool _hasDirtyReadingState = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScrollChanged);
    _initializeTarget();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToInitialPosition());
  }

  @override
  void dispose() {
    _readingStateDebounce?.cancel();
    if (_hasDirtyReadingState) {
      _persistReadingStateNow();
    }
    _scrollController.removeListener(_handleScrollChanged);
    _scrollController.dispose();
    _findController.dispose();
    _findFocusNode.dispose();
    super.dispose();
  }

  void _handleScrollChanged() {
    if (!_scrollController.hasClients) return;
    _hasDirtyReadingState = true;
    _readingStateDebounce?.cancel();
    _readingStateDebounce = Timer(AppMotion.slow, _persistReadingStateNow);
  }

  void _persistReadingStateNow() {
    _hasDirtyReadingState = false;
    final callback = widget.onReadingStateChanged;
    if (callback == null) return;
    final scrollOffset = _scrollController.hasClients ? _scrollController.offset : widget.initialReadingState?.scrollOffset;
    callback(
      DocumentReadingState(
        documentId: widget.document.id,
        scrollOffset: scrollOffset,
        paragraphId: _activeNodeId,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }

  void _initializeTarget() {
    final target = widget.initialTarget;
    if (target != null) {
      _activeNodeId = target.paragraphId;
      final needles = <String>[
        if (target.matchedTerms.isNotEmpty) ...target.matchedTerms,
        if (target.matchedTerms.isEmpty && target.highlightQuery != null && target.highlightQuery!.trim().isNotEmpty)
          target.highlightQuery!.trim(),
      ];

      if (needles.isNotEmpty) {
        _activeNeedles = needles;
        _findController.text = needles.first;
        _findBarVisible = true;
        _matches = _findMatchesInModel(needles);
        if (_matches.isNotEmpty) {
          _activeMatchIndex = _pickBestMatchIndex(_matches, target);
          _activeNodeId ??= _matches[_activeMatchIndex].nodeId;
          return;
        }
      }

      if (_activeNodeId == null && target.startOffset != null) {
        _activeNodeId = _findNodeIdForOffset(target.startOffset!);
      }
      if (_activeNodeId == null && target.heading != null && target.heading!.isNotEmpty) {
        final targetHeadingLower = target.heading!.toLowerCase();
        for (final item in widget.model.outline) {
          if (item.title.toLowerCase() == targetHeadingLower) {
            _activeNodeId = item.paragraphId;
            break;
          }
        }
      }
      return;
    }

    // Restore persisted reading position when opened without a search hit target.
    _activeNodeId = widget.initialReadingState?.paragraphId;
  }

  int _pickBestMatchIndex(List<_DocxMatch> matches, DocumentNavigationTarget target) {
    if (target.paragraphId != null) {
      final exact = matches.indexWhere((m) => m.nodeId == target.paragraphId);
      if (exact >= 0) return exact;
    }
    if (target.startOffset != null) {
      var bestIdx = 0;
      var bestDist = (matches.first.globalStart - target.startOffset!).abs();
      for (var i = 1; i < matches.length; i++) {
        final dist = (matches[i].globalStart - target.startOffset!).abs();
        if (dist < bestDist) {
          bestDist = dist;
          bestIdx = i;
        }
      }
      return bestIdx;
    }
    return 0;
  }

  String? _findNodeIdForOffset(int offset) {
    for (final node in widget.model.nodes) {
      switch (node) {
        case DocxParagraphNode():
          if (offset >= node.startOffset && offset <= node.endOffset) return node.id;
        case DocxTableNode():
          for (final row in node.rows) {
            if (offset >= row.startOffset && offset <= row.endOffset) return row.id;
          }
      }
    }
    return null;
  }

  List<_DocxMatch> _findMatchesInModel(List<String> needles) {
    final results = <_DocxMatch>[];
    for (final node in widget.model.nodes) {
      switch (node) {
        case DocxParagraphNode():
          for (final span in _excerptBuilder.findMatchSpans(node.text, needles)) {
            results.add(_DocxMatch(nodeId: node.id, globalStart: node.startOffset + span.start, globalEnd: node.startOffset + span.end));
          }
        case DocxTableNode():
          for (final row in node.rows) {
            for (final span in _excerptBuilder.findMatchSpans(row.rowText, needles)) {
              results.add(_DocxMatch(nodeId: row.id, globalStart: row.startOffset + span.start, globalEnd: row.startOffset + span.end));
            }
          }
      }
    }
    return results;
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
    final matches = _findMatchesInModel(needles);
    setState(() {
      _activeNeedles = needles;
      _matches = matches;
      _activeMatchIndex = matches.isEmpty ? -1 : 0;
      if (matches.isNotEmpty) {
        _activeNodeId = matches.first.nodeId;
      }
    });
    if (matches.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActiveNode(animate: true));
    }
  }

  void _stepMatch(int delta) {
    if (_matches.isEmpty) return;
    setState(() {
      _activeMatchIndex = (_activeMatchIndex + delta) % _matches.length;
      if (_activeMatchIndex < 0) _activeMatchIndex += _matches.length;
      _activeNodeId = _matches[_activeMatchIndex].nodeId;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActiveNode(animate: true));
  }

  void _jumpToNodeId(String nodeId, {bool animate = true}) {
    setState(() => _activeNodeId = nodeId);
    _hasDirtyReadingState = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActiveNode(animate: animate));
  }

  void _scrollToInitialPosition() {
    if (!mounted) return;
    if (_activeNodeId != null) {
      _scrollToActiveNode(animate: false);
      return;
    }
    final savedOffset = widget.initialReadingState?.scrollOffset;
    if (savedOffset != null && savedOffset > 0 && _scrollController.hasClients) {
      final maxScroll = _scrollController.position.maxScrollExtent;
      _scrollController.jumpTo(savedOffset.clamp(0.0, maxScroll));
    }
  }

  void _scrollToActiveNode({required bool animate}) {
    if (!mounted) return;
    final ctx = _activeTargetKey.currentContext;
    if (ctx != null) {
      final duration = (animate && context.animationsEnabled) ? AppMotion.fast : Duration.zero;
      unawaited(Scrollable.ensureVisible(ctx, alignment: 0.2, duration: duration, curve: AppMotion.standard));
    }
  }

  Future<void> _openOutlineSheet() async {
    final outline = widget.model.outline;
    if (outline.isEmpty) return;
    final selectedId = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        final colors = ShadTheme.of(sheetContext).colorScheme;
        final textTheme = Theme.of(sheetContext).textTheme;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 12, 8),
                child: Row(
                  children: [
                    Expanded(child: Text('Headings', style: textTheme.titleLarge)),
                    IconButton(tooltip: 'Close', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.of(sheetContext).pop()),
                  ],
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 24),
                  itemCount: outline.length,
                  itemBuilder: (_, index) {
                    final item = outline[index];
                    final indent = ((item.level - 1).clamp(0, 4)) * 12.0;
                    return Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Navigator.of(sheetContext).pop(item.paragraphId),
                        child: Padding(
                          padding: EdgeInsetsDirectional.fromSTEB(12 + indent, 12, 12, 12),
                          child: Text(
                            item.title,
                            style: item.level == 1
                                ? textTheme.titleSmall!.copyWith(color: colors.foreground)
                                : textTheme.bodyMedium!.copyWith(color: colors.foreground),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );

    if (selectedId != null && mounted) {
      _jumpToNodeId(selectedId);
    }
  }

  String _activeNodeLabel() {
    final id = _activeNodeId;
    if (id == null) return '';
    if (id.startsWith('p-')) {
      final idx = int.tryParse(id.substring(2));
      if (idx != null) return 'Paragraph ${idx + 1}';
    }
    if (id.startsWith('t-')) {
      final parts = id.split('-');
      if (parts.length == 4) {
        final t = int.tryParse(parts[1]);
        final r = int.tryParse(parts[3]);
        if (t != null && r != null) return 'Table ${t + 1} · Row ${r + 1}';
      }
    }
    return 'Matched section';
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final paraCount = widget.model.nodes.whereType<DocxParagraphNode>().length;
    final tableCount = widget.model.nodes.whereType<DocxTableNode>().length;
    final summaryParts = <String>[
      widget.folderName,
      formatByteSize(widget.document.fileSize),
      '$paraCount ${paraCount == 1 ? 'paragraph' : 'paragraphs'}',
      if (tableCount > 0) '$tableCount ${tableCount == 1 ? 'table' : 'tables'}',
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
                summaryParts.join(' · '),
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            if (widget.model.outline.isNotEmpty)
              IconButton(
                key: const Key('docx_outline_button'),
                tooltip: 'Document headings',
                icon: const Icon(Icons.toc_rounded),
                onPressed: _openOutlineSheet,
              ),
            IconButton(
              key: const Key('docx_toggle_find_button'),
              tooltip: _findBarVisible ? 'Hide find' : 'Find in document',
              icon: Icon(_findBarVisible ? Icons.search_off_rounded : Icons.search_rounded),
              onPressed: () => setState(() => _findBarVisible = !_findBarVisible),
            ),
            IconButton(
              key: const Key('docx_open_external_button'),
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
            if (_activeNodeId != null)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 8),
                child: CenteredPageBody(
                  child: Row(
                    children: [
                      StatusPill(
                        key: const Key('docx_active_anchor_pill'),
                        label: _activeNodeLabel(),
                        icon: Icons.my_location_rounded,
                        tone: StatusPillTone.primary,
                      ),
                      const SizedBox(width: 8),
                      ShadButton.ghost(
                        size: ShadButtonSize.sm,
                        onPressed: () => _scrollToActiveNode(animate: true),
                        child: const Text('Jump to match'),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: widget.model.nodes.isEmpty
                  ? Center(
                      child: Text(
                        'This Word document contains no readable text.',
                        style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
                      ),
                    )
                  : SelectionArea(
                      child: CenteredPageBody(
                        child: SingleChildScrollView(
                          controller: _scrollController,
                          padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 20, 32),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (widget.model.author != null || widget.model.subject != null) _buildMetadataHeader(context),
                              for (final node in widget.model.nodes) _buildBlockNode(context, node),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetadataHeader(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (widget.model.author != null) StatusPill(label: widget.model.author!, icon: Icons.person_outline_rounded),
          if (widget.model.subject != null)
            Text(widget.model.subject!, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
        ],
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
      child: CenteredPageBody(
        child: Row(
          children: [
            Expanded(
              child: ShadInput(
                key: const Key('docx_find_input'),
                controller: _findController,
                focusNode: _findFocusNode,
                placeholder: const Text('Find in document...'),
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
              key: const Key('docx_find_counter'),
              style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            IconButton(
              key: const Key('docx_find_prev'),
              tooltip: 'Previous match',
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
              onPressed: _matches.isEmpty ? null : () => _stepMatch(-1),
            ),
            IconButton(
              key: const Key('docx_find_next'),
              tooltip: 'Next match',
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              onPressed: _matches.isEmpty ? null : () => _stepMatch(1),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBlockNode(BuildContext context, DocxBlockNode node) {
    return switch (node) {
      DocxParagraphNode() => _buildParagraphNode(context, node),
      DocxTableNode() => _buildTableNode(context, node),
    };
  }

  Widget _buildParagraphNode(BuildContext context, DocxParagraphNode node) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isTarget = _activeNodeId == node.id;

    final baseStyle = node.isHeading
        ? switch (node.headingLevel!) {
            1 => textTheme.headlineSmall!,
            2 => textTheme.titleLarge!,
            3 => textTheme.titleMedium!,
            _ => textTheme.titleSmall!,
          }.copyWith(color: colors.foreground)
        : textTheme.bodyLarge!.copyWith(color: colors.foreground);

    final matchSpans = _activeNeedles.isEmpty ? const <HighlightSpan>[] : _excerptBuilder.findMatchSpans(node.text, _activeNeedles);
    final Widget textWidget = matchSpans.isNotEmpty
        ? HighlightedText(text: node.text, spans: matchSpans, style: baseStyle)
        : _buildStyledRuns(node.runs, baseStyle);

    Widget body = textWidget;
    if (node.isListItem) {
      final indent = (node.listIndentLevel.clamp(0, 4) * 16.0);
      body = Padding(
        padding: EdgeInsetsDirectional.only(start: indent),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8, top: 2),
              child: Text('•', style: baseStyle.copyWith(color: colors.mutedForeground)),
            ),
            Expanded(child: textWidget),
          ],
        ),
      );
    }

    final verticalPadding = node.isHeading
        ? const EdgeInsetsDirectional.only(top: 16, bottom: 8)
        : const EdgeInsetsDirectional.symmetric(vertical: 8);

    final child = Padding(padding: verticalPadding, child: body);

    final wrapped = Container(
      key: Key('docx_node_${node.id}'),
      decoration: isTarget ? BoxDecoration(color: colors.accent, borderRadius: BorderRadius.circular(AppRadii.md)) : null,
      padding: isTarget ? const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 4) : EdgeInsetsDirectional.zero,
      child: child,
    );

    return isTarget ? KeyedSubtree(key: _activeTargetKey, child: wrapped) : wrapped;
  }

  Widget _buildStyledRuns(List<DocxTextRun> runs, TextStyle baseStyle) {
    if (runs.isEmpty) return const SizedBox.shrink();
    if (runs.length == 1 && !runs.first.bold && !runs.first.italic && !runs.first.underline && !runs.first.monospace) {
      return SelectableText(runs.first.text, style: baseStyle);
    }
    return SelectableText.rich(
      TextSpan(
        style: baseStyle,
        children: [
          for (final run in runs)
            TextSpan(
              text: run.text,
              style: baseStyle.copyWith(
                fontWeight: run.bold ? FontWeight.w600 : baseStyle.fontWeight,
                fontStyle: run.italic ? FontStyle.italic : baseStyle.fontStyle,
                decoration: run.underline ? TextDecoration.underline : baseStyle.decoration,
                fontFamily: run.monospace ? 'monospace' : baseStyle.fontFamily,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTableNode(BuildContext context, DocxTableNode table) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    const minCellWidth = 140.0;
    final colCount = math.max(1, table.columnCount);

    return Padding(
      key: Key('docx_table_${table.id}'),
      padding: const EdgeInsetsDirectional.symmetric(vertical: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tableWidth = math.max(constraints.maxWidth, colCount * minCellWidth);
          return ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.md),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final row in table.rows)
                      _buildTableRow(context, row: row, colCount: colCount, colors: colors, textTheme: textTheme),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTableRow(
    BuildContext context, {
    required DocxTableRowNode row,
    required int colCount,
    required ShadColorScheme colors,
    required TextTheme textTheme,
  }) {
    final isHeader = row.rowIndex == 0;
    final isTarget = _activeNodeId == row.id;
    final bg = isTarget
        ? colors.accent
        : isHeader
        ? colors.secondary
        : (row.rowIndex.isOdd ? colors.background : colors.ground);

    final rowWidget = Container(
      key: Key('docx_node_${row.id}'),
      color: bg,
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var c = 0; c < colCount; c++)
            Expanded(
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 4),
                child: HighlightedText(
                  text: c < row.cells.length ? row.cells[c] : '',
                  spans: _activeNeedles.isEmpty || c >= row.cells.length
                      ? const []
                      : _excerptBuilder.findMatchSpans(row.cells[c], _activeNeedles),
                  style: (isHeader ? textTheme.titleSmall! : textTheme.bodyMedium!).copyWith(color: colors.foreground),
                ),
              ),
            ),
        ],
      ),
    );

    return isTarget ? KeyedSubtree(key: _activeTargetKey, child: rowWidget) : rowWidget;
  }
}
