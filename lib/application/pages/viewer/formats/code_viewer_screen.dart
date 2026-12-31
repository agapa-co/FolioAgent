import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/parsers/text/code_document_parser.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

class _CodeLine {
  final int lineNumber;
  final int start;
  final int end;
  final String text;

  const _CodeLine({required this.lineNumber, required this.start, required this.end, required this.text});
}

/// Offline Ink-themed source-code reader.
///
/// Features:
/// - Line numbers with tabular numerals
/// - Ink-token syntax highlighting (keywords, strings, comments, numbers, attributes)
/// - Sticky enclosing symbol scope header (namespace/class/struct/fn/method)
/// - Collapsible Symbol Outline drawer jumping directly to declarations
/// - Exact line/offset search match highlighting & `Ctrl/Cmd+F` in-file find
/// - Optional synchronized scroll coordination for side-by-side comparison
class CodeViewerScreen extends StatefulWidget {
  const CodeViewerScreen({
    super.key,
    required this.document,
    required this.folderName,
    required this.rawText,
    required this.encoding,
    required this.language,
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
  final SourceCodeLanguage language;
  final VoidCallback onOpenExternally;
  final DocumentNavigationTarget? initialTarget;
  final DocumentReadingState? initialReadingState;
  final ValueChanged<DocumentReadingState>? onReadingStateChanged;
  final String? initialFindQuery;
  final ValueChanged<String>? onFindQueryChanged;
  final ValueNotifier<double>? syncScrollFraction;
  final bool syncScrollEnabled;

  @override
  State<CodeViewerScreen> createState() => _CodeViewerScreenState();
}

class _CodeViewerScreenState extends State<CodeViewerScreen> {
  static const _excerptBuilder = ExcerptBuilder();
  static const double _estimatedLineHeight = 22.0;

  final _scrollController = ScrollController();
  final _findController = TextEditingController();
  final _findFocusNode = FocusNode();
  Timer? _readingStateDebounce;
  bool _hasDirtyReadingState = false;
  bool _isApplyingExternalSync = false;

  late List<_CodeLine> _lines;
  late List<CodeSymbolOutlineEntry> _symbols;

  bool _findBarVisible = false;
  bool _outlineVisible = false;
  List<HighlightSpan> _matches = const [];
  int _activeMatchIndex = -1;
  int? _focusedLineNumber;
  String? _stickySymbol;

  @override
  void initState() {
    super.initState();
    _lines = _indexLines(widget.rawText);
    _symbols = CodeDocumentParser.extractSymbols(widget.rawText, widget.language.id);
    if (_symbols.isNotEmpty) {
      _stickySymbol = _symbols.first.label;
    }
    _initializeMatchesFromTarget();
    _scrollController.addListener(_handleScrollChanged);
    widget.syncScrollFraction?.addListener(_handleExternalSyncScroll);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.initialTarget != null) {
        _scrollToLine(_activeLineNumber ?? widget.initialTarget?.lineNumber, animate: false);
      } else {
        final savedOffset = widget.initialReadingState?.scrollOffset;
        if (savedOffset != null && savedOffset > 0 && _scrollController.hasClients) {
          _scrollController.jumpTo(savedOffset.clamp(0.0, _scrollController.position.maxScrollExtent));
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant CodeViewerScreen oldWidget) {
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

    // Update sticky symbol scope based on approximate top visible line.
    if (_symbols.isNotEmpty) {
      final approxTopLine = (_scrollController.offset / _estimatedLineHeight).floor() + 1;
      String? resolved;
      for (final sym in _symbols) {
        if (sym.lineNumber <= approxTopLine) {
          resolved = sym.label;
        } else {
          break;
        }
      }
      if (resolved != _stickySymbol) {
        setState(() => _stickySymbol = resolved);
      }
    }

    // Broadcast normalized scroll fraction for side-by-side sync scrolling.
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
        final hintOffset = _resolveHintOffset(target);
        _activeMatchIndex = _findClosestMatchIndex(_matches, hintOffset);
        _focusedLineNumber = _lineNumberAtOffset(_matches[_activeMatchIndex].start);
        return;
      }
    }

    if (target != null && target.startOffset != null) {
      final start = target.startOffset!.clamp(0, widget.rawText.length);
      final end = (target.endOffset ?? math.min(start + 40, widget.rawText.length)).clamp(start, widget.rawText.length);
      if (end > start) {
        _matches = [HighlightSpan(start: start, end: end)];
        _activeMatchIndex = 0;
        _focusedLineNumber = _lineNumberAtOffset(start);
      }
    } else if (target?.lineNumber != null) {
      _focusedLineNumber = target!.lineNumber!.clamp(1, math.max(1, _lines.length));
    }
  }

  int _resolveHintOffset(DocumentNavigationTarget? target) {
    if (target == null) return 0;
    if (target.startOffset != null) return target.startOffset!.clamp(0, widget.rawText.length);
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

  int? _lineNumberAtOffset(int offset) {
    if (_lines.isEmpty) return null;
    var lo = 0;
    var hi = _lines.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final line = _lines[mid];
      if (offset < line.start) {
        hi = mid - 1;
      } else if (offset > line.end) {
        lo = mid + 1;
      } else {
        return line.lineNumber;
      }
    }
    return _lines[lo.clamp(0, _lines.length - 1)].lineNumber;
  }

  int? get _activeLineNumber {
    if (_activeMatchIndex >= 0 && _activeMatchIndex < _matches.length) {
      return _lineNumberAtOffset(_matches[_activeMatchIndex].start);
    }
    return _focusedLineNumber;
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
      _focusedLineNumber = found.isEmpty ? null : _lineNumberAtOffset(found.first.start);
    });
    if (found.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToLine(_focusedLineNumber, animate: true));
    }
  }

  void _stepMatch(int delta) {
    if (_matches.isEmpty) return;
    setState(() {
      _activeMatchIndex = (_activeMatchIndex + delta) % _matches.length;
      if (_activeMatchIndex < 0) _activeMatchIndex += _matches.length;
      _focusedLineNumber = _lineNumberAtOffset(_matches[_activeMatchIndex].start);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToLine(_focusedLineNumber, animate: true));
  }

  void _jumpToSymbol(CodeSymbolOutlineEntry entry) {
    setState(() {
      _focusedLineNumber = entry.lineNumber;
      _stickySymbol = entry.label;
    });
    _scrollToLine(entry.lineNumber, animate: true);
  }

  void _scrollToLine(int? lineNumber, {required bool animate}) {
    if (!mounted || lineNumber == null || !_scrollController.hasClients || _lines.isEmpty) return;
    final ratio = ((lineNumber - 1) / math.max(1, _lines.length)).clamp(0.0, 1.0);
    final maxScroll = _scrollController.position.maxScrollExtent;
    final targetPx = (maxScroll * ratio).clamp(0.0, maxScroll);
    if (animate && context.animationsEnabled) {
      unawaited(_scrollController.animateTo(targetPx, duration: AppMotion.fast, curve: AppMotion.standard));
    } else {
      _scrollController.jumpTo(targetPx);
    }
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
    final showDockedOutline = _outlineVisible && MediaQuery.sizeOf(context).width >= 760;

    return DocumentFindShortcutScope(
      onFind: () {
        if (!_findBarVisible) setState(() => _findBarVisible = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _findFocusNode.requestFocus();
        });
      },
      onEscape: () {
        if (_findBarVisible) {
          setState(() => _findBarVisible = false);
          return true;
        }
        if (_outlineVisible) {
          setState(() => _outlineVisible = false);
          return true;
        }
        return false;
      },
      child: Scaffold(
        key: const Key('code_viewer_screen'),
        backgroundColor: colors.background,
        appBar: AppBar(
          backgroundColor: colors.background,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(widget.document.fileName, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: 8),
                  StatusPill(key: const Key('code_viewer_language_badge'), label: widget.language.displayName),
                ],
              ),
              Text(
                '${widget.folderName} · ${formatByteSize(widget.document.fileSize)} · ${_lines.length} lines · ${widget.encoding}',
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            if (_symbols.isNotEmpty)
              IconButton(
                key: const Key('code_viewer_outline_toggle'),
                tooltip: _outlineVisible ? 'Hide symbol outline' : 'Show symbol outline (${_symbols.length})',
                icon: Icon(Icons.account_tree_rounded, color: _outlineVisible ? colors.primary : colors.foreground),
                onPressed: () {
                  if (MediaQuery.sizeOf(context).width < 760) {
                    _showMobileOutlineSheet(context);
                  } else {
                    setState(() => _outlineVisible = !_outlineVisible);
                  }
                },
              ),
            IconButton(
              key: const Key('code_viewer_copy_all'),
              tooltip: 'Copy source file',
              icon: const Icon(Icons.content_copy_rounded),
              onPressed: () {
                unawaited(Clipboard.setData(ClipboardData(text: widget.rawText)));
                showAppToast('Copied ${widget.document.fileName}');
              },
            ),
            IconButton(
              key: const Key('viewer_toggle_find_button'),
              tooltip: _findBarVisible ? 'Hide find' : 'Find in file',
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
            if (_stickySymbol != null)
              Container(
                key: const Key('code_viewer_sticky_scope'),
                color: colors.ground,
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: [
                    Icon(Icons.code_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _stickySymbol!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelMedium!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
                      ),
                    ),
                    if (_activeLineNumber != null)
                      Text(
                        'Line $_activeLineNumber',
                        style: textTheme.labelSmall!.copyWith(
                          color: colors.mutedForeground,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showDockedOutline) ...[
                    SizedBox(
                      width: AppLayout.dockedOutlineWidth,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.ground,
                          border: Border(right: BorderSide(color: colors.border)),
                        ),
                        child: _buildOutlineList(context),
                      ),
                    ),
                  ],
                  Expanded(child: SelectionArea(child: _buildCodeList(context))),
                ],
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
      child: Row(
        children: [
          Expanded(
            child: ShadInput(
              key: const Key('viewer_find_input'),
              controller: _findController,
              focusNode: _findFocusNode,
              placeholder: const Text('Find in source file...'),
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
    );
  }

  Widget _buildOutlineList(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      key: const Key('code_viewer_symbol_outline'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text('Symbols (${_symbols.length})', style: textTheme.labelLarge!.copyWith(color: colors.foreground)),
              ),
              IconButton(
                tooltip: 'Close outline',
                icon: Icon(Icons.close_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                onPressed: () => setState(() => _outlineVisible = false),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _symbols.length,
            itemBuilder: (context, index) {
              final entry = _symbols[index];
              final selected = _stickySymbol == entry.label;
              return InkWell(
                key: Key('code_symbol_$index'),
                onTap: () => _jumpToSymbol(entry),
                child: Container(
                  color: selected ? colors.accent : Colors.transparent,
                  padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall!.copyWith(
                            color: colors.foreground,
                            fontFamily: 'monospace',
                            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        ':${entry.lineNumber}',
                        style: textTheme.labelSmall!.copyWith(
                          color: colors.mutedForeground,
                          fontFeatures: const [FontFeature.tabularFigures()],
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
    );
  }

  Future<void> _showMobileOutlineSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        final colors = ShadTheme.of(sheetContext).colorScheme;
        final textTheme = Theme.of(sheetContext).textTheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(20, 4, 20, 12),
                child: Text('Symbol outline (${_symbols.length})', style: textTheme.titleMedium),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _symbols.length,
                  itemBuilder: (ctx, i) {
                    final entry = _symbols[i];
                    return InkWell(
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        _jumpToSymbol(entry);
                      },
                      child: Padding(
                        padding: const EdgeInsetsDirectional.symmetric(horizontal: 20, vertical: 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                entry.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodyMedium!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
                              ),
                            ),
                            Text('Line ${entry.lineNumber}', style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground)),
                          ],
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
  }

  Widget _buildCodeList(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final activeLine = _activeLineNumber;

    if (_lines.isEmpty) {
      return Center(
        child: Text('This source file is empty.', style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground)),
      );
    }

    final baseStyle = textTheme.bodySmall!.copyWith(color: colors.foreground, fontFamily: 'monospace');

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsetsDirectional.symmetric(vertical: 12),
      itemCount: _lines.length,
      itemBuilder: (context, index) {
        final line = _lines[index];
        final isTarget = activeLine != null && line.lineNumber == activeLine;
        final matchSpans = _spansWithinRange(line.start, line.end);

        return Container(
          key: ValueKey('code_line_${line.lineNumber}'),
          color: isTarget ? colors.accent : Colors.transparent,
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 48,
                child: Text(
                  '${line.lineNumber}',
                  textAlign: TextAlign.end,
                  style: textTheme.bodySmall!.copyWith(
                    color: isTarget ? colors.foreground : colors.mutedForeground,
                    fontFamily: 'monospace',
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text.rich(
                  _highlightCodeLine(line.text.isEmpty ? ' ' : line.text, baseStyle: baseStyle, colors: colors, matchSpans: matchSpans),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  TextSpan _highlightCodeLine(
    String text, {
    required TextStyle baseStyle,
    required ShadColorScheme colors,
    required List<HighlightSpan> matchSpans,
  }) {
    final syntaxSpans = _tokenizeSyntax(text, language: widget.language, baseStyle: baseStyle, colors: colors);
    if (matchSpans.isEmpty) {
      return TextSpan(style: baseStyle, children: syntaxSpans);
    }

    // Overlay search match highlights while preserving readable Ink contrast.
    final overlayChildren = <InlineSpan>[];
    var cursor = 0;
    for (final span in matchSpans) {
      final start = span.start.clamp(cursor, text.length);
      final end = span.end.clamp(start, text.length);
      if (start > cursor) {
        overlayChildren.addAll(
          _tokenizeSyntax(text.substring(cursor, start), language: widget.language, baseStyle: baseStyle, colors: colors),
        );
      }
      if (end > start) {
        overlayChildren.add(
          TextSpan(
            text: text.substring(start, end),
            style: baseStyle.copyWith(backgroundColor: colors.selection, fontWeight: FontWeight.w600, color: colors.foreground),
          ),
        );
      }
      cursor = end;
    }
    if (cursor < text.length) {
      overlayChildren.addAll(_tokenizeSyntax(text.substring(cursor), language: widget.language, baseStyle: baseStyle, colors: colors));
    }
    return TextSpan(style: baseStyle, children: overlayChildren);
  }

  static List<TextSpan> _tokenizeSyntax(
    String line, {
    required SourceCodeLanguage language,
    required TextStyle baseStyle,
    required ShadColorScheme colors,
  }) {
    if (line.isEmpty) return const [];
    final spans = <TextSpan>[];
    final len = line.length;
    final commentPrefix = language.lineCommentPrefix;
    final keywords = language.keywords;

    final commentStyle = baseStyle.copyWith(color: colors.mutedForeground, fontStyle: FontStyle.italic);
    final stringStyle = baseStyle.copyWith(color: colors.success);
    final numberStyle = baseStyle.copyWith(color: colors.warning);
    final keywordStyle = baseStyle.copyWith(color: colors.primary, fontWeight: FontWeight.w600);

    var i = 0;
    var plainStart = 0;

    void flushPlain(int end) {
      if (end > plainStart) {
        spans.add(TextSpan(text: line.substring(plainStart, end)));
      }
    }

    while (i < len) {
      // Line comment
      if (commentPrefix != null && line.startsWith(commentPrefix, i)) {
        flushPlain(i);
        spans.add(TextSpan(text: line.substring(i), style: commentStyle));
        return spans;
      }

      final ch = line.codeUnitAt(i);

      // String literal ("...", '...', `...`)
      if (ch == 0x22 || ch == 0x27 || ch == 0x60) {
        flushPlain(i);
        final quote = ch;
        var j = i + 1;
        while (j < len) {
          final c = line.codeUnitAt(j);
          if (c == 0x5C && j + 1 < len) {
            j += 2;
            continue;
          }
          if (c == quote) {
            j += 1;
            break;
          }
          j += 1;
        }
        spans.add(TextSpan(text: line.substring(i, j), style: stringStyle));
        i = j;
        plainStart = i;
        continue;
      }

      // Identifier or keyword (or `@annotation`)
      if (_isIdentStart(ch) || ch == 0x40) {
        var j = i + 1;
        while (j < len && _isIdentPart(line.codeUnitAt(j))) {
          j += 1;
        }
        final word = line.substring(i, j);
        if (keywords.contains(word) || (ch == 0x40 && word.length > 1)) {
          flushPlain(i);
          spans.add(TextSpan(text: word, style: keywordStyle));
          plainStart = j;
        }
        i = j;
        continue;
      }

      // Number literal
      if (ch >= 0x30 && ch <= 0x39 && (i == 0 || !_isIdentPart(line.codeUnitAt(i - 1)))) {
        var j = i + 1;
        while (j < len && (_isHexOrDigit(line.codeUnitAt(j)) || line.codeUnitAt(j) == 0x2E || line.codeUnitAt(j) == 0x5F)) {
          j += 1;
        }
        flushPlain(i);
        spans.add(TextSpan(text: line.substring(i, j), style: numberStyle));
        i = j;
        plainStart = i;
        continue;
      }

      i += 1;
    }

    flushPlain(len);
    return spans;
  }

  static bool _isIdentStart(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F;
  static bool _isIdentPart(int c) => _isIdentStart(c) || (c >= 0x30 && c <= 0x39);
  static bool _isHexOrDigit(int c) =>
      (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66) || c == 0x78 || c == 0x58;

  static List<_CodeLine> _indexLines(String raw) {
    if (raw.isEmpty) return const [];
    final result = <_CodeLine>[];
    final len = raw.length;
    var cursor = 0;
    var lineNumber = 1;
    while (cursor < len) {
      final start = cursor;
      var end = cursor;
      while (end < len && raw.codeUnitAt(end) != 0x0A && raw.codeUnitAt(end) != 0x0D) {
        end += 1;
      }
      result.add(_CodeLine(lineNumber: lineNumber, start: start, end: end, text: raw.substring(start, end)));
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
}
