import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/components/highlighted_text.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/parsers/office/epub_document_parser.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

class _EpubMatch {
  final int chapterIndex;
  final String nodeId;

  const _EpubMatch({required this.chapterIndex, required this.nodeId});
}

/// Ink-styled internal EPUB chapter reader.
///
/// Renders chapters in reading spine order with clean `Vazirmatn` typography,
/// Table of Contents drawer/sheet, Previous/Next chapter controls, cross-chapter
/// Find with automatic chapter switching, direct chapter & paragraph jumping,
/// reading-state persistence, and external app open option.
class EpubViewerScreen extends StatefulWidget {
  const EpubViewerScreen({
    super.key,
    required this.document,
    required this.folderName,
    required this.book,
    required this.onOpenExternally,
    this.initialTarget,
    this.initialReadingState,
    this.onReadingStateChanged,
  });

  final IndexedDocument document;
  final String folderName;
  final EpubBookModel book;
  final VoidCallback onOpenExternally;
  final DocumentNavigationTarget? initialTarget;
  final DocumentReadingState? initialReadingState;
  final ValueChanged<DocumentReadingState>? onReadingStateChanged;

  @override
  State<EpubViewerScreen> createState() => _EpubViewerScreenState();
}

class _EpubViewerScreenState extends State<EpubViewerScreen> {
  static const _excerptBuilder = ExcerptBuilder();

  final _scrollController = ScrollController();
  final _findController = TextEditingController();
  final _findFocusNode = FocusNode();
  final _activeTargetKey = GlobalKey();
  Timer? _readingStateDebounce;

  int _chapterIndex = 0;
  bool _findBarVisible = false;
  List<String> _activeNeedles = const [];
  List<_EpubMatch> _matches = const [];
  int _activeMatchIndex = -1;
  String? _activeNodeId;
  bool _hasDirtyReadingState = false;

  EpubChapterModel? get _currentChapter =>
      widget.book.chapters.isEmpty ? null : widget.book.chapters[_chapterIndex.clamp(0, widget.book.chapters.length - 1)];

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
        pageNumber: _chapterIndex + 1,
        paragraphId: _activeNodeId,
        scrollOffset: scrollOffset,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }

  void _initializeTarget() {
    final chapters = widget.book.chapters;
    if (chapters.isEmpty) return;

    final target = widget.initialTarget;
    if (target != null) {
      if (target.chapterIndex != null && target.chapterIndex! >= 0 && target.chapterIndex! < chapters.length) {
        _chapterIndex = target.chapterIndex!;
      } else if (target.startOffset != null) {
        for (final ch in chapters) {
          if (target.startOffset! >= ch.startOffset && target.startOffset! <= ch.endOffset) {
            _chapterIndex = ch.chapterIndex;
            break;
          }
        }
      }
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
        _matches = _findMatchesInBook(needles);
        if (_matches.isNotEmpty) {
          var bestIdx = 0;
          if (_activeNodeId != null) {
            final byNode = _matches.indexWhere((m) => m.nodeId == _activeNodeId);
            if (byNode >= 0) bestIdx = byNode;
          } else {
            final byCh = _matches.indexWhere((m) => m.chapterIndex == _chapterIndex);
            if (byCh >= 0) bestIdx = byCh;
          }
          _activeMatchIndex = bestIdx;
          _chapterIndex = _matches[bestIdx].chapterIndex;
          _activeNodeId ??= _matches[bestIdx].nodeId;
        }
      }
      return;
    }

    final savedPage = widget.initialReadingState?.pageNumber;
    if (savedPage != null && savedPage >= 1 && savedPage <= chapters.length) {
      _chapterIndex = savedPage - 1;
    }
    _activeNodeId = widget.initialReadingState?.paragraphId;
  }

  List<_EpubMatch> _findMatchesInBook(List<String> needles) {
    final matches = <_EpubMatch>[];
    for (final ch in widget.book.chapters) {
      for (final node in ch.blocks) {
        if (_excerptBuilder.findMatchSpans(node.text, needles).isNotEmpty) {
          matches.add(_EpubMatch(chapterIndex: ch.chapterIndex, nodeId: node.id));
        }
      }
    }
    return matches;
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
    final matches = _findMatchesInBook(needles);
    setState(() {
      _activeNeedles = needles;
      _matches = matches;
      _activeMatchIndex = matches.isEmpty ? -1 : 0;
      if (matches.isNotEmpty) {
        _chapterIndex = matches.first.chapterIndex;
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
      final m = _matches[_activeMatchIndex];
      _chapterIndex = m.chapterIndex;
      _activeNodeId = m.nodeId;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActiveNode(animate: true));
  }

  void _goToChapter(int index) {
    if (index < 0 || index >= widget.book.chapters.length) return;
    setState(() {
      _chapterIndex = index;
      _activeNodeId = null;
    });
    _hasDirtyReadingState = true;
    _readingStateDebounce?.cancel();
    _readingStateDebounce = Timer(AppMotion.slow, _persistReadingStateNow);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    });
  }

  void _scrollToInitialPosition() {
    if (!mounted) return;
    if (_activeNodeId != null) {
      _scrollToActiveNode(animate: false);
      return;
    }
    final savedOffset = widget.initialReadingState?.scrollOffset;
    if (savedOffset != null && savedOffset > 0 && _scrollController.hasClients) {
      _scrollController.jumpTo(savedOffset.clamp(0.0, _scrollController.position.maxScrollExtent));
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

  Future<void> _openTocSheet() async {
    final toc = widget.book.toc;
    if (toc.isEmpty) return;

    final chosenChapter = await showModalBottomSheet<int>(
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
                    Expanded(child: Text('Table of contents', style: textTheme.titleLarge)),
                    IconButton(tooltip: 'Close', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.of(sheetContext).pop()),
                  ],
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 24),
                  itemCount: toc.length,
                  itemBuilder: (_, index) {
                    final item = toc[index];
                    final isCurrent = item.chapterIndex == _chapterIndex;
                    final indent = ((item.level - 1).clamp(0, 4)) * 16.0;
                    return Material(
                      color: isCurrent ? colors.accent : Colors.transparent,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: Key('epub_toc_item_$index'),
                        onTap: () => Navigator.of(sheetContext).pop(item.chapterIndex),
                        child: Padding(
                          padding: EdgeInsetsDirectional.fromSTEB(12 + indent, 12, 12, 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  item.title,
                                  style: (isCurrent ? textTheme.titleSmall! : textTheme.bodyMedium!).copyWith(color: colors.foreground),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Ch. ${item.chapterIndex + 1}',
                                style: textTheme.labelMedium!.copyWith(
                                  color: colors.mutedForeground,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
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

    if (chosenChapter != null && mounted) {
      _goToChapter(chosenChapter);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final chapter = _currentChapter;
    final totalChapters = widget.book.chapters.length;
    final headerTitle = widget.book.title ?? widget.document.fileName;
    final subtitle = totalChapters > 0
        ? '${widget.folderName} · Ch. ${_chapterIndex + 1} / $totalChapters · ${formatByteSize(widget.document.fileSize)}'
        : '${widget.folderName} · ${formatByteSize(widget.document.fileSize)}';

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
              Text(headerTitle, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                subtitle,
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            if (widget.book.toc.isNotEmpty)
              IconButton(
                key: const Key('epub_toc_button'),
                tooltip: 'Table of contents',
                icon: const Icon(Icons.toc_rounded),
                onPressed: _openTocSheet,
              ),
            IconButton(
              key: const Key('epub_toggle_find_button'),
              tooltip: _findBarVisible ? 'Hide find' : 'Find in book',
              icon: Icon(_findBarVisible ? Icons.search_off_rounded : Icons.search_rounded),
              onPressed: () => setState(() => _findBarVisible = !_findBarVisible),
            ),
            IconButton(
              key: const Key('epub_open_external_button'),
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
            if (chapter != null)
              Container(
                color: colors.ground,
                padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
                child: CenteredPageBody(
                  child: Row(
                    children: [
                      StatusPill(
                        key: const Key('epub_active_chapter_pill'),
                        label: 'Chapter ${_chapterIndex + 1}',
                        icon: Icons.menu_book_rounded,
                        tone: StatusPillTone.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          chapter.title,
                          style: textTheme.titleSmall!.copyWith(color: colors.foreground),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: chapter == null
                  ? Center(
                      child: Text(
                        'This EPUB book contains no readable chapters.',
                        style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
                      ),
                    )
                  : CenteredPageBody(
                      child: SingleChildScrollView(
                        key: ValueKey('epub_chapter_${chapter.chapterIndex}'),
                        controller: _scrollController,
                        padding: const EdgeInsetsDirectional.fromSTEB(20, 20, 20, 32),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_chapterIndex == 0 && widget.book.author != null)
                              Padding(
                                padding: const EdgeInsetsDirectional.only(bottom: 16),
                                child: Wrap(
                                  spacing: 8,
                                  children: [StatusPill(label: widget.book.author!, icon: Icons.person_outline_rounded)],
                                ),
                              ),
                            for (final node in chapter.blocks) _buildBlockNode(context, node),
                          ],
                        ),
                      ),
                    ),
            ),
            if (totalChapters > 1) _buildChapterNavBar(context, totalChapters),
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
      color: colors.ground,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
      child: CenteredPageBody(
        child: Row(
          children: [
            Expanded(
              child: ShadInput(
                key: const Key('epub_find_input'),
                controller: _findController,
                focusNode: _findFocusNode,
                placeholder: const Text('Find across all chapters...'),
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
              key: const Key('epub_find_counter'),
              style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            IconButton(
              key: const Key('epub_find_prev'),
              tooltip: 'Previous match',
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
              onPressed: _matches.isEmpty ? null : () => _stepMatch(-1),
            ),
            IconButton(
              key: const Key('epub_find_next'),
              tooltip: 'Next match',
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              onPressed: _matches.isEmpty ? null : () => _stepMatch(1),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBlockNode(BuildContext context, EpubBlockNode node) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isTarget = _activeNodeId == node.id;

    final TextStyle style = switch (node.kind) {
      EpubBlockKind.heading => switch (node.headingLevel ?? 2) {
        1 => textTheme.headlineSmall!,
        2 => textTheme.titleLarge!,
        3 => textTheme.titleMedium!,
        _ => textTheme.titleSmall!,
      }.copyWith(color: colors.foreground),
      EpubBlockKind.codeBlock => textTheme.bodyMedium!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
      EpubBlockKind.quote => textTheme.bodyLarge!.copyWith(color: colors.mutedForeground, fontStyle: FontStyle.italic),
      _ => textTheme.bodyLarge!.copyWith(color: colors.foreground),
    };

    final spans = _activeNeedles.isEmpty ? const <HighlightSpan>[] : _excerptBuilder.findMatchSpans(node.text, _activeNeedles);
    final textWidget = spans.isNotEmpty
        ? HighlightedText(text: node.text, spans: spans, style: style)
        : SelectableText(node.text, style: style);

    Widget body = textWidget;
    if (node.kind == EpubBlockKind.listItem) {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8, top: 2),
            child: Text('•', style: style.copyWith(color: colors.mutedForeground)),
          ),
          Expanded(child: textWidget),
        ],
      );
    } else if (node.kind == EpubBlockKind.quote || node.kind == EpubBlockKind.codeBlock) {
      body = Container(
        width: double.infinity,
        padding: const EdgeInsetsDirectional.all(12),
        decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
        child: textWidget,
      );
    }

    final pad = node.kind == EpubBlockKind.heading
        ? const EdgeInsetsDirectional.only(top: 16, bottom: 8)
        : const EdgeInsetsDirectional.symmetric(vertical: 8);

    final wrapped = Container(
      key: Key('epub_node_${node.id}'),
      decoration: isTarget ? BoxDecoration(color: colors.accent, borderRadius: BorderRadius.circular(AppRadii.md)) : null,
      padding: isTarget ? const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 4) : EdgeInsetsDirectional.zero,
      child: Padding(padding: pad, child: body),
    );

    return isTarget ? KeyedSubtree(key: _activeTargetKey, child: wrapped) : wrapped;
  }

  Widget _buildChapterNavBar(BuildContext context, int totalChapters) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      color: colors.ground,
      padding: EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8 + MediaQuery.paddingOf(context).bottom),
      child: CenteredPageBody(
        child: Row(
          children: [
            ShadButton.secondary(
              key: const Key('epub_prev_chapter_button'),
              size: ShadButtonSize.sm,
              enabled: _chapterIndex > 0,
              leading: const Icon(Icons.chevron_left_rounded, size: AppIconSize.control),
              onPressed: _chapterIndex > 0 ? () => _goToChapter(_chapterIndex - 1) : null,
              child: const Text('Previous'),
            ),
            Expanded(
              child: Center(
                child: Text(
                  'Chapter ${_chapterIndex + 1} of $totalChapters',
                  style: textTheme.labelLarge!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
            ),
            ShadButton.secondary(
              key: const Key('epub_next_chapter_button'),
              size: ShadButtonSize.sm,
              enabled: _chapterIndex < totalChapters - 1,
              onPressed: _chapterIndex < totalChapters - 1 ? () => _goToChapter(_chapterIndex + 1) : null,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Next'),
                  SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, size: AppIconSize.control),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
