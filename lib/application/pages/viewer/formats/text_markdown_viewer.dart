import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/components/highlighted_text.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/parsers/text/markdown_document_parser.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

class _IndexedLine {
  final int lineNumber;
  final int start;
  final int end;
  final String text;

  const _IndexedLine({required this.lineNumber, required this.start, required this.end, required this.text});
}

/// Internal TXT and Markdown reader.
///
/// Renders live content loaded from the original document, jumps directly to
/// exact `startOffset`–`endOffset` matches, highlights matched text with Ink
/// `colors.selection` + `FontWeight.w600`, supports in-document find with
/// Previous/Next match stepping, and toggles Formatted/Raw views for Markdown.
class TextMarkdownViewer extends StatefulWidget {
  const TextMarkdownViewer({
    super.key,
    required this.document,
    required this.folderName,
    required this.rawText,
    required this.encoding,
    required this.isMarkdown,
    required this.onOpenExternally,
    this.initialTarget,
    this.initialReadingState,
    this.onReadingStateChanged,
    this.initialFindQuery,
    this.onFindQueryChanged,
    this.syncScrollFraction,
    this.syncScrollEnabled = false,
  });

  final IndexedDocument document;
  final String folderName;
  final String rawText;
  final String encoding;
  final bool isMarkdown;
  final VoidCallback onOpenExternally;
  final DocumentNavigationTarget? initialTarget;
  final DocumentReadingState? initialReadingState;
  final ValueChanged<DocumentReadingState>? onReadingStateChanged;
  final String? initialFindQuery;
  final ValueChanged<String>? onFindQueryChanged;
  final ValueNotifier<double>? syncScrollFraction;
  final bool syncScrollEnabled;

  @override
  State<TextMarkdownViewer> createState() => _TextMarkdownViewerState();
}

class _TextMarkdownViewerState extends State<TextMarkdownViewer> {
  static const _excerptBuilder = ExcerptBuilder();
  static const _markdownParser = MarkdownDocumentParser();
  static const int _directScrollLineLimit = 1500;

  final _scrollController = ScrollController();
  final _findController = TextEditingController();
  final _findFocusNode = FocusNode();
  final _activeTargetKey = GlobalKey();
  Timer? _readingStateDebounce;
  bool _hasDirtyReadingState = false;
  bool _isApplyingExternalSync = false;

  late bool _formattedMode;
  late List<_IndexedLine> _lines;
  late List<ExtractedBlock> _markdownBlocks;

  bool _findBarVisible = false;
  List<HighlightSpan> _matches = const [];
  int _activeMatchIndex = -1;

  @override
  void initState() {
    super.initState();
    _formattedMode = widget.isMarkdown;
    _lines = _indexLines(widget.rawText);
    _markdownBlocks = widget.isMarkdown ? _parseMarkdownBlocks(widget.rawText) : const [];
    _initializeMatchesFromTarget();
    _scrollController.addListener(_handleScrollChanged);
    widget.syncScrollFraction?.addListener(_handleExternalSyncScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.initialTarget != null) {
        _scrollToActiveMatch(animate: false);
      } else {
        final savedOffset = widget.initialReadingState?.scrollOffset;
        if (savedOffset != null && savedOffset > 0 && _scrollController.hasClients) {
          _scrollController.jumpTo(savedOffset.clamp(0.0, _scrollController.position.maxScrollExtent));
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant TextMarkdownViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.syncScrollFraction != widget.syncScrollFraction) {
      oldWidget.syncScrollFraction?.removeListener(_handleExternalSyncScroll);
      widget.syncScrollFraction?.addListener(_handleExternalSyncScroll);
    }
  }

  @override
  void dispose() {
    widget.syncScrollFraction?.removeListener(_handleExternalSyncScroll);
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

  void _handleExternalSyncScroll() {
    if (!widget.syncScrollEnabled || !_scrollController.hasClients || _isApplyingExternalSync) return;
    final fraction = widget.syncScrollFraction?.value;
    if (fraction == null) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    if (maxExtent <= 0) return;
    final target = (fraction * maxExtent).clamp(0.0, maxExtent);
    if ((target - _scrollController.offset).abs() < 2.0) return;
    _isApplyingExternalSync = true;
    _scrollController.jumpTo(target);
    _isApplyingExternalSync = false;
  }

  void _handleScrollChanged() {
    if (!_scrollController.hasClients) return;
    if (widget.syncScrollEnabled && !_isApplyingExternalSync && widget.syncScrollFraction != null) {
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (maxExtent > 0) {
        final nextFraction = (_scrollController.offset / maxExtent).clamp(0.0, 1.0);
        if ((nextFraction - widget.syncScrollFraction!.value).abs() >= 0.002) {
          _isApplyingExternalSync = true;
          widget.syncScrollFraction!.value = nextFraction;
          _isApplyingExternalSync = false;
        }
      }
    }
    if (widget.onReadingStateChanged == null) return;
    _hasDirtyReadingState = true;
    _readingStateDebounce?.cancel();
    _readingStateDebounce = Timer(AppMotion.slow, _persistReadingStateNow);
  }

  void _persistReadingStateNow() {
    _hasDirtyReadingState = false;
    final callback = widget.onReadingStateChanged;
    if (callback == null || !_scrollController.hasClients) return;
    callback(
      DocumentReadingState(documentId: widget.document.id, scrollOffset: _scrollController.offset, updatedAt: DateTime.now().toUtc()),
    );
  }

  void _initializeMatchesFromTarget() {
    final target = widget.initialTarget;
    final initialQuery = widget.initialFindQuery?.trim() ?? '';

    final needles = <String>[
      if (initialQuery.isNotEmpty) initialQuery,
      if (initialQuery.isEmpty && target != null && target.matchedTerms.isNotEmpty) ...target.matchedTerms,
      if (initialQuery.isEmpty &&
          target != null &&
          target.matchedTerms.isEmpty &&
          target.highlightQuery != null &&
          target.highlightQuery!.trim().isNotEmpty)
        target.highlightQuery!.trim(),
    ];

    if (needles.isNotEmpty) {
      _findController.text = needles.first;
      _findBarVisible = true;
      _matches = _excerptBuilder.findMatchSpans(widget.rawText, needles);
      if (_matches.isNotEmpty) {
        final hintOffset = target != null ? _resolveHintOffset(target) : 0;
        _activeMatchIndex = _findClosestMatchIndex(_matches, hintOffset);
        return;
      }
    }

    // Fallback: explicit character offset range from search anchor.
    if (target != null && target.startOffset != null) {
      final start = target.startOffset!.clamp(0, widget.rawText.length);
      final end = (target.endOffset ?? math.min(start + 40, widget.rawText.length)).clamp(start, widget.rawText.length);
      if (end > start) {
        _matches = [HighlightSpan(start: start, end: end)];
        _activeMatchIndex = 0;
      }
    }
  }

  int _resolveHintOffset(DocumentNavigationTarget target) {
    if (target.startOffset != null) {
      return target.startOffset!.clamp(0, widget.rawText.length);
    }
    if (target.lineNumber != null && _lines.isNotEmpty) {
      final idx = (target.lineNumber! - 1).clamp(0, _lines.length - 1);
      return _lines[idx].start;
    }
    return 0;
  }

  int _findClosestMatchIndex(List<HighlightSpan> spans, int hintOffset) {
    var bestIdx = 0;
    var bestDist = (spans.first.start - hintOffset).abs();
    for (var i = 1; i < spans.length; i++) {
      final dist = (spans[i].start - hintOffset).abs();
      if (dist < bestDist) {
        bestDist = dist;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  void _updateFindQuery(String query) {
    widget.onFindQueryChanged?.call(query);
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _matches = const [];
        _activeMatchIndex = -1;
      });
      return;
    }

    final found = _excerptBuilder.findMatchSpans(widget.rawText, [trimmed]);
    setState(() {
      _matches = found;
      _activeMatchIndex = found.isEmpty ? -1 : 0;
    });
    if (found.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActiveMatch(animate: true));
    }
  }

  void _stepMatch(int delta) {
    if (_matches.isEmpty) return;
    setState(() {
      _activeMatchIndex = (_activeMatchIndex + delta) % _matches.length;
      if (_activeMatchIndex < 0) _activeMatchIndex += _matches.length;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActiveMatch(animate: true));
  }

  void _scrollToActiveMatch({required bool animate}) {
    if (!mounted) return;
    final ctx = _activeTargetKey.currentContext;
    if (ctx != null) {
      final duration = (animate && context.animationsEnabled) ? AppMotion.fast : Duration.zero;
      unawaited(Scrollable.ensureVisible(ctx, alignment: 0.25, duration: duration, curve: AppMotion.standard));
      return;
    }

    if (!_scrollController.hasClients) return;
    final activeOffset = _activeMatchOffset;
    if (activeOffset == null) return;

    final ratio = widget.rawText.isEmpty ? 0.0 : (activeOffset / widget.rawText.length).clamp(0.0, 1.0);
    final maxScroll = _scrollController.position.maxScrollExtent;
    final targetPx = (maxScroll * ratio).clamp(0.0, maxScroll);
    if (animate && context.animationsEnabled) {
      unawaited(_scrollController.animateTo(targetPx, duration: AppMotion.fast, curve: AppMotion.standard));
    } else {
      _scrollController.jumpTo(targetPx);
    }
  }

  int? get _activeMatchOffset {
    if (_activeMatchIndex >= 0 && _activeMatchIndex < _matches.length) {
      return _matches[_activeMatchIndex].start;
    }
    if (widget.initialTarget?.startOffset != null) {
      return widget.initialTarget!.startOffset!.clamp(0, widget.rawText.length);
    }
    if (widget.initialTarget?.lineNumber != null && _lines.isNotEmpty) {
      final idx = (widget.initialTarget!.lineNumber! - 1).clamp(0, _lines.length - 1);
      return _lines[idx].start;
    }
    return null;
  }

  int? get _activeLineNumber {
    final offset = _activeMatchOffset;
    if (offset == null || _lines.isEmpty) return null;
    for (final line in _lines) {
      if (offset >= line.start && offset <= line.end) return line.lineNumber;
    }
    return _lines.last.lineNumber;
  }

  List<HighlightSpan> _spansWithinRange(int rangeStart, int rangeEnd) {
    if (_matches.isEmpty) return const [];
    final local = <HighlightSpan>[];
    for (final m in _matches) {
      if (m.end <= rangeStart) continue;
      if (m.start >= rangeEnd) break;
      local.add(
        HighlightSpan(
          start: (m.start - rangeStart).clamp(0, rangeEnd - rangeStart),
          end: (m.end - rangeStart).clamp(0, rangeEnd - rangeStart),
        ),
      );
    }
    return local;
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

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
                '${widget.folderName} · ${formatByteSize(widget.document.fileSize)} · ${_lines.length} lines · ${widget.encoding}',
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            if (widget.isMarkdown)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 4),
                child: _ModeTogglePill(
                  formatted: _formattedMode,
                  onChanged: (formatted) {
                    setState(() => _formattedMode = formatted);
                    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActiveMatch(animate: false));
                  },
                ),
              ),
            IconButton(
              key: const Key('viewer_toggle_find_button'),
              tooltip: _findBarVisible ? 'Hide find' : 'Find in document',
              icon: Icon(_findBarVisible ? Icons.search_off_rounded : Icons.search_rounded),
              onPressed: () => setState(() => _findBarVisible = !_findBarVisible),
            ),
            IconButton(
              key: const Key('viewer_open_external_button'),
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
            if (!_findBarVisible && _activeLineNumber != null)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 8),
                child: Row(
                  children: [
                    StatusPill(label: 'Matched at line $_activeLineNumber', icon: Icons.my_location_rounded, tone: StatusPillTone.primary),
                    const SizedBox(width: 8),
                    ShadButton.ghost(
                      size: ShadButtonSize.sm,
                      onPressed: () => _scrollToActiveMatch(animate: true),
                      child: const Text('Jump to match'),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: SelectionArea(
                child: _formattedMode && widget.isMarkdown ? _buildFormattedMarkdown(context) : _buildRawTextReader(context),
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
      color: colors.ground,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
      child: CenteredPageBody(
        child: Row(
          children: [
            Expanded(
              child: ShadInput(
                key: const Key('viewer_find_input'),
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
              key: const Key('viewer_find_counter'),
              style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            IconButton(
              key: const Key('viewer_find_prev'),
              tooltip: 'Previous match',
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
              onPressed: _matches.isEmpty ? null : () => _stepMatch(-1),
            ),
            IconButton(
              key: const Key('viewer_find_next'),
              tooltip: 'Next match',
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              onPressed: _matches.isEmpty ? null : () => _stepMatch(1),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRawTextReader(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final activeLine = _activeLineNumber;

    if (_lines.isEmpty) {
      return Center(
        child: Text('This file is empty.', style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground)),
      );
    }

    Widget buildLineRow(_IndexedLine line) {
      final isTargetLine = activeLine != null && line.lineNumber == activeLine;
      final spans = _spansWithinRange(line.start, line.end);

      final row = Container(
        key: ValueKey('raw_line_${line.lineNumber}'),
        color: isTargetLine ? colors.accent : Colors.transparent,
        padding: const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 48,
              child: Text(
                '${line.lineNumber}',
                textAlign: TextAlign.end,
                style: textTheme.bodySmall!.copyWith(
                  color: isTargetLine ? colors.foreground : colors.mutedForeground,
                  fontFamily: 'monospace',
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: HighlightedText(
                text: line.text.isEmpty ? ' ' : line.text,
                spans: spans,
                style: textTheme.bodyMedium!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
              ),
            ),
          ],
        ),
      );

      return isTargetLine ? KeyedSubtree(key: _activeTargetKey, child: row) : row;
    }

    if (_lines.length <= _directScrollLineLimit) {
      return CenteredPageBody(
        child: SingleChildScrollView(
          controller: _scrollController,
          padding: const EdgeInsetsDirectional.symmetric(vertical: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final line in _lines) buildLineRow(line)]),
        ),
      );
    }

    return CenteredPageBody(
      child: ListView.builder(
        controller: _scrollController,
        padding: const EdgeInsetsDirectional.symmetric(vertical: 12),
        itemCount: _lines.length,
        itemBuilder: (context, index) => buildLineRow(_lines[index]),
      ),
    );
  }

  Widget _buildFormattedMarkdown(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final activeOffset = _activeMatchOffset;

    if (_markdownBlocks.isEmpty) {
      return Center(
        child: Text('This Markdown document is empty.', style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground)),
      );
    }

    // Identify the block containing activeOffset so GlobalKey attaches unambiguously.
    var targetBlockIdx = -1;
    if (activeOffset != null) {
      for (var i = 0; i < _markdownBlocks.length; i++) {
        final b = _markdownBlocks[i];
        if (activeOffset >= b.startOffset && activeOffset <= b.endOffset) {
          targetBlockIdx = i;
          break;
        }
      }
      if (targetBlockIdx == -1) {
        // Pick nearest block by startOffset if activeOffset fell on whitespace between blocks.
        var bestDist = (widget.rawText.length + 1);
        for (var i = 0; i < _markdownBlocks.length; i++) {
          final dist = (_markdownBlocks[i].startOffset - activeOffset).abs();
          if (dist < bestDist) {
            bestDist = dist;
            targetBlockIdx = i;
          }
        }
      }
    }

    return CenteredPageBody(
      child: SingleChildScrollView(
        controller: _scrollController,
        padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < _markdownBlocks.length; i++)
              _buildMarkdownBlock(
                context: context,
                block: _markdownBlocks[i],
                isTargetBlock: i == targetBlockIdx,
                blockKey: i == targetBlockIdx ? _activeTargetKey : ValueKey('md_block_$i'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMarkdownBlock({
    required BuildContext context,
    required ExtractedBlock block,
    required bool isTargetBlock,
    required Key blockKey,
  }) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final rawSlice = widget.rawText.substring(
      block.startOffset.clamp(0, widget.rawText.length),
      block.endOffset.clamp(0, widget.rawText.length),
    );

    Widget content;

    switch (block.type) {
      case ExtractedBlockType.heading:
        final headingStyle = switch (block.headingLevel ?? 2) {
          1 => textTheme.headlineSmall!,
          2 => textTheme.titleLarge!,
          3 => textTheme.titleMedium!,
          _ => textTheme.titleSmall!,
        }.copyWith(color: colors.foreground);

        final spans = _excerptBuilder.findMatchSpans(
          block.text,
          _findController.text.trim().isNotEmpty ? [_findController.text.trim()] : (widget.initialTarget?.matchedTerms ?? const []),
        );
        content = Padding(
          padding: const EdgeInsetsDirectional.only(top: 16, bottom: 8),
          child: HighlightedText(text: block.text, spans: spans, style: headingStyle),
        );

      case ExtractedBlockType.codeBlock:
        final codeText = _stripMarkdownFences(rawSlice);
        final lang = block.locationMetadata['language'] as String?;
        final spans = _excerptBuilder.findMatchSpans(
          codeText,
          _findController.text.trim().isNotEmpty ? [_findController.text.trim()] : (widget.initialTarget?.matchedTerms ?? const []),
        );
        content = Padding(
          padding: const EdgeInsetsDirectional.symmetric(vertical: 8),
          child: Container(
            padding: const EdgeInsetsDirectional.all(12),
            decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.sm)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      (lang == null || lang.isEmpty) ? 'Code' : lang,
                      style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Copy code',
                      icon: Icon(Icons.content_copy_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                      onPressed: () {
                        unawaited(Clipboard.setData(ClipboardData(text: codeText)));
                        showAppToast('Copied code block');
                      },
                    ),
                  ],
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: HighlightedText(
                    text: codeText,
                    spans: spans,
                    style: textTheme.bodySmall!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
                  ),
                ),
              ],
            ),
          ),
        );

      case ExtractedBlockType.quote:
        final cleanQuote = rawSlice.split('\n').map((l) => l.replaceFirst(RegExp(r'^[ ]{0,3}>\s?'), '')).join('\n');
        final spans = _excerptBuilder.findMatchSpans(
          cleanQuote,
          _findController.text.trim().isNotEmpty ? [_findController.text.trim()] : (widget.initialTarget?.matchedTerms ?? const []),
        );
        content = Padding(
          padding: const EdgeInsetsDirectional.symmetric(vertical: 8),
          child: Container(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8),
            decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.sm)),
            child: HighlightedText(
              text: cleanQuote,
              spans: spans,
              style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground, fontStyle: FontStyle.italic),
            ),
          ),
        );

      case ExtractedBlockType.listItem:
      case ExtractedBlockType.paragraph:
      case ExtractedBlockType.tableRow:
        final spans = _spansWithinRange(block.startOffset, block.endOffset);
        content = Padding(
          padding: const EdgeInsetsDirectional.symmetric(vertical: 8),
          child: HighlightedText(
            text: rawSlice,
            spans: spans,
            style: textTheme.bodyLarge!.copyWith(color: colors.foreground),
          ),
        );
    }

    return Container(
      key: blockKey,
      decoration: isTargetBlock ? BoxDecoration(color: colors.accent, borderRadius: BorderRadius.circular(AppRadii.md)) : null,
      padding: isTargetBlock ? const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 4) : EdgeInsetsDirectional.zero,
      child: content,
    );
  }

  static List<_IndexedLine> _indexLines(String raw) {
    if (raw.isEmpty) return const [];
    final result = <_IndexedLine>[];
    final len = raw.length;
    var cursor = 0;
    var lineNumber = 1;
    while (cursor < len) {
      final start = cursor;
      var end = cursor;
      while (end < len && raw.codeUnitAt(end) != 0x0A && raw.codeUnitAt(end) != 0x0D) {
        end += 1;
      }
      result.add(_IndexedLine(lineNumber: lineNumber, start: start, end: end, text: raw.substring(start, end)));
      lineNumber += 1;
      cursor = end;
      if (cursor < len) {
        if (raw.codeUnitAt(cursor) == 0x0D && cursor + 1 < len && raw.codeUnitAt(cursor + 1) == 0x0A) {
          cursor += 2;
        } else {
          cursor += 1;
        }
      }
    }
    return result;
  }

  static List<ExtractedBlock> _parseMarkdownBlocks(String raw) {
    final doc = _markdownParser.parse(
      DocumentParseInput(bytes: Uint8List.fromList(utf8.encode(raw)), fileName: 'doc.md', mimeType: 'text/markdown'),
    );
    return doc.blocks;
  }

  static String _stripMarkdownFences(String rawCodeBlock) {
    final lines = rawCodeBlock.split(RegExp(r'\r\n|\r|\n'));
    if (lines.length <= 1) return rawCodeBlock;
    var start = 0;
    var end = lines.length;
    if (lines.first.trimLeft().startsWith('```') || lines.first.trimLeft().startsWith('~~~')) {
      start = 1;
    }
    if (end > start && (lines.last.trimLeft().startsWith('```') || lines.last.trimLeft().startsWith('~~~'))) {
      end -= 1;
    }
    return lines.sublist(start, end).join('\n');
  }
}

class _ModeTogglePill extends StatelessWidget {
  const _ModeTogglePill({required this.formatted, required this.onChanged});

  final bool formatted;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return DecoratedBox(
      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.pill)),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SegmentButton(
              key: const Key('viewer_mode_formatted'),
              label: 'Formatted',
              selected: formatted,
              colors: colors,
              textTheme: textTheme,
              onTap: () => onChanged(true),
            ),
            _SegmentButton(
              key: const Key('viewer_mode_raw'),
              label: 'Raw',
              selected: !formatted,
              colors: colors,
              textTheme: textTheme,
              onTap: () => onChanged(false),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    super.key,
    required this.label,
    required this.selected,
    required this.colors,
    required this.textTheme,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final ShadColorScheme colors;
  final TextTheme textTheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? colors.primary : Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadii.pill),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 4),
          child: Text(
            label,
            style: textTheme.labelMedium!.copyWith(
              color: selected ? colors.primaryForeground : colors.mutedForeground,
              leadingDistribution: TextLeadingDistribution.even,
            ),
          ),
        ),
      ),
    );
  }
}
