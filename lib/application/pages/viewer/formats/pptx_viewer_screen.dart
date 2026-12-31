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
import 'package:folio_agent/services/parsers/office/pptx_document_parser.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

class _PptxMatch {
  final int slideNumber;
  final String blockId;
  final bool isNote;

  const _PptxMatch({required this.slideNumber, required this.blockId, required this.isNote});
}

/// Ink-styled internal PPTX slide-text reader.
///
/// Renders each slide as a clean Ink card on `colors.ground` with slide title,
/// body bullets, tables, and distinct speaker notes, supports slide outline
/// navigation, in-presentation find, exact slide/block anchor jumping, reading
/// state persistence, and one-tap external open.
class PptxViewerScreen extends StatefulWidget {
  const PptxViewerScreen({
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
  final PptxPresentationModel model;
  final VoidCallback onOpenExternally;
  final DocumentNavigationTarget? initialTarget;
  final DocumentReadingState? initialReadingState;
  final ValueChanged<DocumentReadingState>? onReadingStateChanged;

  @override
  State<PptxViewerScreen> createState() => _PptxViewerScreenState();
}

class _PptxViewerScreenState extends State<PptxViewerScreen> {
  static const _excerptBuilder = ExcerptBuilder();

  final _scrollController = ScrollController();
  final _findController = TextEditingController();
  final _findFocusNode = FocusNode();
  final _activeTargetKey = GlobalKey();
  Timer? _readingStateDebounce;

  bool _findBarVisible = false;
  List<String> _activeNeedles = const [];
  List<_PptxMatch> _matches = const [];
  int _activeMatchIndex = -1;
  int? _activeSlideNumber;
  String? _activeBlockId;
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
        pageNumber: _activeSlideNumber,
        paragraphId: _activeBlockId,
        scrollOffset: scrollOffset,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }

  void _initializeTarget() {
    final target = widget.initialTarget;
    if (target != null) {
      _activeSlideNumber = target.slideNumber ?? target.pageNumber;
      _activeBlockId = target.paragraphId;

      final needles = <String>[
        if (target.matchedTerms.isNotEmpty) ...target.matchedTerms,
        if (target.matchedTerms.isEmpty && target.highlightQuery != null && target.highlightQuery!.trim().isNotEmpty)
          target.highlightQuery!.trim(),
      ];

      if (needles.isNotEmpty) {
        _activeNeedles = needles;
        _findController.text = needles.first;
        _findBarVisible = true;
        _matches = _findMatchesInPresentation(needles);
        if (_matches.isNotEmpty) {
          var bestIdx = 0;
          if (_activeBlockId != null) {
            final byBlock = _matches.indexWhere((m) => m.blockId == _activeBlockId);
            if (byBlock >= 0) bestIdx = byBlock;
          } else if (_activeSlideNumber != null) {
            final bySlide = _matches.indexWhere((m) => m.slideNumber == _activeSlideNumber);
            if (bySlide >= 0) bestIdx = bySlide;
          }
          _activeMatchIndex = bestIdx;
          _activeSlideNumber ??= _matches[bestIdx].slideNumber;
          _activeBlockId ??= _matches[bestIdx].blockId;
        }
      }
      return;
    }

    _activeSlideNumber = widget.initialReadingState?.pageNumber;
    _activeBlockId = widget.initialReadingState?.paragraphId;
  }

  List<_PptxMatch> _findMatchesInPresentation(List<String> needles) {
    final results = <_PptxMatch>[];
    for (final slide in widget.model.slides) {
      for (final block in slide.blocks) {
        if (_excerptBuilder.findMatchSpans(block.text, needles).isNotEmpty) {
          results.add(_PptxMatch(slideNumber: slide.slideNumber, blockId: block.id, isNote: false));
        }
      }
      for (final table in slide.tables) {
        for (final row in table.rows) {
          if (_excerptBuilder.findMatchSpans(row.rowText, needles).isNotEmpty) {
            results.add(_PptxMatch(slideNumber: slide.slideNumber, blockId: row.id, isNote: false));
          }
        }
      }
      for (final note in slide.notes) {
        if (_excerptBuilder.findMatchSpans(note.text, needles).isNotEmpty) {
          results.add(_PptxMatch(slideNumber: slide.slideNumber, blockId: note.id, isNote: true));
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
    final matches = _findMatchesInPresentation(needles);
    setState(() {
      _activeNeedles = needles;
      _matches = matches;
      _activeMatchIndex = matches.isEmpty ? -1 : 0;
      if (matches.isNotEmpty) {
        _activeSlideNumber = matches.first.slideNumber;
        _activeBlockId = matches.first.blockId;
      }
    });
    if (matches.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActiveTarget(animate: true));
    }
  }

  void _stepMatch(int delta) {
    if (_matches.isEmpty) return;
    setState(() {
      _activeMatchIndex = (_activeMatchIndex + delta) % _matches.length;
      if (_activeMatchIndex < 0) _activeMatchIndex += _matches.length;
      final m = _matches[_activeMatchIndex];
      _activeSlideNumber = m.slideNumber;
      _activeBlockId = m.blockId;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActiveTarget(animate: true));
  }

  void _jumpToSlide(int slideNumber, {bool animate = true}) {
    setState(() {
      _activeSlideNumber = slideNumber;
      _activeBlockId = null;
    });
    _hasDirtyReadingState = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActiveTarget(animate: animate));
  }

  void _scrollToInitialPosition() {
    if (!mounted) return;
    if (_activeBlockId != null || _activeSlideNumber != null) {
      _scrollToActiveTarget(animate: false);
      return;
    }
    final savedOffset = widget.initialReadingState?.scrollOffset;
    if (savedOffset != null && savedOffset > 0 && _scrollController.hasClients) {
      _scrollController.jumpTo(savedOffset.clamp(0.0, _scrollController.position.maxScrollExtent));
    }
  }

  void _scrollToActiveTarget({required bool animate}) {
    if (!mounted) return;
    final ctx = _activeTargetKey.currentContext;
    if (ctx != null) {
      final duration = (animate && context.animationsEnabled) ? AppMotion.fast : Duration.zero;
      unawaited(Scrollable.ensureVisible(ctx, alignment: 0.15, duration: duration, curve: AppMotion.standard));
    }
  }

  Future<void> _openOutlineSheet() async {
    final slides = widget.model.slides;
    if (slides.isEmpty) return;
    final chosenSlide = await showModalBottomSheet<int>(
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
                    Expanded(child: Text('Slides', style: textTheme.titleLarge)),
                    IconButton(tooltip: 'Close', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.of(sheetContext).pop()),
                  ],
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 24),
                  itemCount: slides.length,
                  itemBuilder: (_, index) {
                    final slide = slides[index];
                    final label = slide.title ?? 'Slide ${slide.slideNumber}';
                    return Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Navigator.of(sheetContext).pop(slide.slideNumber),
                        child: Padding(
                          padding: const EdgeInsetsDirectional.all(12),
                          child: Row(
                            children: [
                              StatusPill(label: '${slide.slideNumber}'),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  label,
                                  style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (slide.notes.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Icon(Icons.speaker_notes_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                              ],
                            ],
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

    if (chosenSlide != null && mounted) {
      _jumpToSlide(chosenSlide);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final slideCount = widget.model.slides.length;
    final summary =
        '${widget.folderName} · $slideCount ${slideCount == 1 ? 'slide' : 'slides'} · ${formatByteSize(widget.document.fileSize)}';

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
        backgroundColor: colors.ground,
        appBar: AppBar(
          backgroundColor: colors.background,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.document.fileName, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                summary,
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            if (slideCount > 1)
              IconButton(
                key: const Key('pptx_outline_button'),
                tooltip: 'Slide outline',
                icon: const Icon(Icons.toc_rounded),
                onPressed: _openOutlineSheet,
              ),
            IconButton(
              key: const Key('pptx_toggle_find_button'),
              tooltip: _findBarVisible ? 'Hide find' : 'Find in presentation',
              icon: Icon(_findBarVisible ? Icons.search_off_rounded : Icons.search_rounded),
              onPressed: () => setState(() => _findBarVisible = !_findBarVisible),
            ),
            IconButton(
              key: const Key('pptx_open_external_button'),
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
            if (_activeSlideNumber != null)
              Container(
                color: colors.background,
                padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 8),
                child: CenteredPageBody(
                  child: Row(
                    children: [
                      StatusPill(
                        key: const Key('pptx_active_anchor_pill'),
                        label: _activeBlockId != null && _activeBlockId!.contains('-n-')
                            ? 'Slide $_activeSlideNumber · Notes'
                            : 'Slide $_activeSlideNumber',
                        icon: Icons.slideshow_rounded,
                        tone: StatusPillTone.primary,
                      ),
                      const SizedBox(width: 8),
                      ShadButton.ghost(
                        size: ShadButtonSize.sm,
                        onPressed: () => _scrollToActiveTarget(animate: true),
                        child: const Text('Jump to slide'),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: widget.model.slides.isEmpty
                  ? Center(
                      child: Text(
                        'This presentation contains no readable slide text.',
                        style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
                      ),
                    )
                  : SelectionArea(
                      child: CenteredPageBody(
                        child: SingleChildScrollView(
                          controller: _scrollController,
                          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 32),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 16,
                            children: [
                              if (widget.model.author != null || widget.model.subject != null)
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    if (widget.model.author != null)
                                      StatusPill(label: widget.model.author!, icon: Icons.person_outline_rounded),
                                    if (widget.model.subject != null)
                                      Text(widget.model.subject!, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
                                  ],
                                ),
                              for (final slide in widget.model.slides) _buildSlideCard(context, slide),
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

  Widget _buildFindBar(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final matchLabel = _matches.isEmpty ? '0 / 0' : '${_activeMatchIndex + 1} / ${_matches.length}';

    return Container(
      color: colors.background,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
      child: CenteredPageBody(
        child: Row(
          children: [
            Expanded(
              child: ShadInput(
                key: const Key('pptx_find_input'),
                controller: _findController,
                focusNode: _findFocusNode,
                placeholder: const Text('Find in slides & speaker notes...'),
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
              key: const Key('pptx_find_counter'),
              style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            IconButton(
              key: const Key('pptx_find_prev'),
              tooltip: 'Previous match',
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
              onPressed: _matches.isEmpty ? null : () => _stepMatch(-1),
            ),
            IconButton(
              key: const Key('pptx_find_next'),
              tooltip: 'Next match',
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              onPressed: _matches.isEmpty ? null : () => _stepMatch(1),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSlideCard(BuildContext context, PptxSlideModel slide) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isSlideDirectTarget = _activeBlockId == null && _activeSlideNumber == slide.slideNumber;

    final card = DecoratedBox(
      key: Key('pptx_slide_${slide.slideNumber}'),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: isSlideDirectTarget ? Border.all(color: colors.ring, width: 2) : null,
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                StatusPill(
                  label: 'Slide ${slide.slideNumber}',
                  tone: isSlideDirectTarget ? StatusPillTone.primary : StatusPillTone.neutral,
                ),
                const Spacer(),
                Text(
                  '${slide.slideNumber} / ${widget.model.slides.length}',
                  style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (slide.blocks.isEmpty && slide.tables.isEmpty)
              Text('No text content on this slide.', style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
            for (final block in slide.blocks) _buildSlideBlock(context, block),
            for (final table in slide.tables) _buildSlideTable(context, table),
            if (slide.notes.isNotEmpty) ...[
              const SizedBox(height: 16),
              Container(
                key: Key('pptx_notes_${slide.slideNumber}'),
                padding: const EdgeInsetsDirectional.all(12),
                decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.speaker_notes_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                        const SizedBox(width: 8),
                        Text('Speaker notes', style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (final note in slide.notes) _buildSlideBlock(context, note),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );

    return isSlideDirectTarget ? KeyedSubtree(key: _activeTargetKey, child: card) : card;
  }

  Widget _buildSlideBlock(BuildContext context, PptxSlideBlock block) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isTarget = _activeBlockId == block.id;

    final TextStyle style = switch (block.sectionType) {
      PptxSlideSectionType.title => textTheme.headlineSmall!.copyWith(color: colors.foreground),
      PptxSlideSectionType.subtitle => textTheme.titleMedium!.copyWith(color: colors.mutedForeground),
      PptxSlideSectionType.notes => textTheme.bodyMedium!.copyWith(color: colors.foreground),
      _ => textTheme.bodyLarge!.copyWith(color: colors.foreground),
    };

    final spans = _activeNeedles.isEmpty ? const <HighlightSpan>[] : _excerptBuilder.findMatchSpans(block.text, _activeNeedles);
    final textWidget = spans.isNotEmpty
        ? HighlightedText(text: block.text, spans: spans, style: style)
        : SelectableText(block.text, style: style);

    Widget content = textWidget;
    if (block.isListItem) {
      final indent = (block.indentLevel.clamp(0, 4)) * 16.0;
      content = Padding(
        padding: EdgeInsetsDirectional.only(start: indent),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8, top: 2),
              child: Text('•', style: style.copyWith(color: colors.mutedForeground)),
            ),
            Expanded(child: textWidget),
          ],
        ),
      );
    }

    final wrapped = Container(
      key: Key('pptx_block_${block.id}'),
      margin: const EdgeInsetsDirectional.symmetric(vertical: 4),
      padding: isTarget ? const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8) : EdgeInsetsDirectional.zero,
      decoration: isTarget ? BoxDecoration(color: colors.accent, borderRadius: BorderRadius.circular(AppRadii.sm)) : null,
      child: content,
    );

    return isTarget ? KeyedSubtree(key: _activeTargetKey, child: wrapped) : wrapped;
  }

  Widget _buildSlideTable(BuildContext context, PptxSlideTable table) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    const minCellWidth = 132.0;
    final colCount = math.max(1, table.columnCount);

    return Padding(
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
    required PptxSlideTableRow row,
    required int colCount,
    required ShadColorScheme colors,
    required TextTheme textTheme,
  }) {
    final isHeader = row.rowIndex == 0;
    final isTarget = _activeBlockId == row.id;
    final bg = isTarget
        ? colors.accent
        : isHeader
        ? colors.secondary
        : (row.rowIndex.isOdd ? colors.background : colors.ground);

    final rowWidget = Container(
      key: Key('pptx_block_${row.id}'),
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
