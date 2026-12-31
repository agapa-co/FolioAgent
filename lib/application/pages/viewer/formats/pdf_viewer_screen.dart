import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/components/highlighted_text.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/i_document_renderer.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/viewer/viewer_providers.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:pdfrx/pdfrx.dart';

/// Ink-styled internal PDF viewer.
///
/// Opens original PDFs via native path (desktop) or streamed SAF bytes (Android),
/// jumps directly to the matching [DocumentNavigationTarget.pageNumber], paints
/// Ink match highlights where PDFium text bounds exist, provides page jumper,
/// zoom/fit controls, bookmark outline, in-document find, external app opening,
/// and persists reading position via Drift v2 [DocumentReadingState].
class PdfViewerScreen extends ConsumerStatefulWidget {
  const PdfViewerScreen({
    super.key,
    required this.document,
    required this.folderName,
    this.filePath,
    this.pdfBytes,
    this.ocrBlocksByPage = const {},
    this.initialTarget,
    this.initialReadingState,
    required this.onReadingStateChanged,
    required this.onOpenExternally,
  }) : assert(filePath != null || pdfBytes != null);

  final IndexedDocument document;
  final String folderName;
  final String? filePath;
  final Uint8List? pdfBytes;

  /// Persisted OCR blocks keyed by 1-based page number for scanned-PDF OCR mode.
  final Map<int, List<OcrOverlayBlock>> ocrBlocksByPage;
  final DocumentNavigationTarget? initialTarget;
  final DocumentReadingState? initialReadingState;
  final ValueChanged<DocumentReadingState> onReadingStateChanged;
  final VoidCallback onOpenExternally;

  @override
  ConsumerState<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends ConsumerState<PdfViewerScreen> {
  static const _excerptBuilder = ExcerptBuilder();

  final _findController = TextEditingController();
  final _findFocusNode = FocusNode();

  PdfViewerSurfaceHandle? _surfaceHandle;
  Timer? _readingStateDebounce;

  late int _currentPage;
  int _pageCount = 0;
  double _currentZoom = 1.0;
  List<DocumentOutlineEntry> _outline = const [];

  bool _findBarVisible = false;
  int _totalMatches = 0;
  int? _activeMatchIndex;
  bool _isSearching = false;
  String? _password;
  String? _renderError;
  bool _passwordPromptOpen = false;
  bool _hasDirtyReadingState = false;

  // Scanned-PDF OCR overlay & panel state.
  bool _showOcrTextPanel = false;
  List<String> _ocrSearchNeedles = const [];
  List<int> _ocrMatchedPages = const [];
  int _activeOcrMatchIdx = -1;

  bool get _hasOcrData => widget.ocrBlocksByPage.isNotEmpty;

  List<OcrOverlayBlock> get _currentPageOcrBlocks => widget.ocrBlocksByPage[_currentPage] ?? const [];

  int get _resolvedInitialPage {
    final targetPage = widget.initialTarget?.pageNumber;
    if (targetPage != null && targetPage >= 1) return targetPage;
    final savedPage = widget.initialReadingState?.pageNumber;
    if (savedPage != null && savedPage >= 1) return savedPage;
    return 1;
  }

  String? get _initialSearchTerm {
    final target = widget.initialTarget;
    if (target == null) return null;
    if (target.matchedTerms.isNotEmpty) return target.matchedTerms.first;
    final raw = target.highlightQuery?.trim();
    if (raw != null && raw.isNotEmpty) return raw;
    return null;
  }

  @override
  void initState() {
    super.initState();
    _currentPage = _resolvedInitialPage;
    _currentZoom = widget.initialReadingState?.zoomScale ?? 1.0;
    final initialQuery = _initialSearchTerm;
    if (initialQuery != null && initialQuery.isNotEmpty) {
      _findController.text = initialQuery;
      _findBarVisible = true;
      _ocrSearchNeedles = widget.initialTarget?.matchedTerms.isNotEmpty == true ? widget.initialTarget!.matchedTerms : [initialQuery];
      _recomputeOcrMatches();
    }
    if (widget.initialTarget?.isOcr == true && _hasOcrData) {
      _showOcrTextPanel = true;
    }
  }

  void _recomputeOcrMatches() {
    if (!_hasOcrData || _ocrSearchNeedles.isEmpty) {
      _ocrMatchedPages = const [];
      _activeOcrMatchIdx = -1;
      return;
    }
    final pages = <int>[];
    final sortedPages = widget.ocrBlocksByPage.keys.toList()..sort();
    for (final page in sortedPages) {
      final blocks = widget.ocrBlocksByPage[page]!;
      final hasMatch = blocks.any((b) => _excerptBuilder.findMatchSpans(b.text, _ocrSearchNeedles).isNotEmpty);
      if (hasMatch) pages.add(page);
    }
    _ocrMatchedPages = pages;
    if (pages.isEmpty) {
      _activeOcrMatchIdx = -1;
    } else {
      final onCurrent = pages.indexOf(_currentPage);
      _activeOcrMatchIdx = onCurrent >= 0 ? onCurrent : 0;
    }
  }

  Map<int, List<OcrBoundingBox>> _buildOcrHighlightBoxesByPage() {
    final map = <int, List<OcrBoundingBox>>{};
    final target = widget.initialTarget;
    if (_ocrSearchNeedles.isNotEmpty) {
      for (final entry in widget.ocrBlocksByPage.entries) {
        final boxes = findMatchingOcrBoxes(entry.value, _ocrSearchNeedles);
        if (boxes.isNotEmpty) {
          map[entry.key] = boxes;
        }
      }
    }
    if (target != null && target.pageNumber != null && target.ocrHighlightBoxes.isNotEmpty) {
      map.putIfAbsent(target.pageNumber!, () => target.ocrHighlightBoxes);
    }
    return map;
  }

  void _stepOcrMatch(int delta) {
    if (_ocrMatchedPages.isEmpty) return;
    setState(() {
      _activeOcrMatchIdx = (_activeOcrMatchIdx + delta) % _ocrMatchedPages.length;
      if (_activeOcrMatchIdx < 0) _activeOcrMatchIdx += _ocrMatchedPages.length;
    });
    _goToPage(_ocrMatchedPages[_activeOcrMatchIdx]);
  }

  Future<void> _copyCurrentPageOcrText() async {
    final text = _currentPageOcrBlocks.map((b) => b.text).join('\n\n').trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    showAppToast('Copied page $_currentPage OCR text', type: ToastificationType.success);
  }

  @override
  void dispose() {
    _readingStateDebounce?.cancel();
    if (_hasDirtyReadingState) {
      _persistReadingStateNow();
    }
    _findController.dispose();
    _findFocusNode.dispose();
    super.dispose();
  }

  void _scheduleReadingStateSave() {
    _hasDirtyReadingState = true;
    _readingStateDebounce?.cancel();
    _readingStateDebounce = Timer(AppMotion.slow, _persistReadingStateNow);
  }

  void _persistReadingStateNow() {
    _hasDirtyReadingState = false;
    widget.onReadingStateChanged(
      DocumentReadingState(
        documentId: widget.document.id,
        pageNumber: _currentPage,
        zoomScale: _currentZoom,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }

  void _onPageChanged(int pageNumber) {
    if (!mounted || pageNumber < 1) return;
    if (_currentPage == pageNumber) return;
    setState(() => _currentPage = pageNumber);
    _scheduleReadingStateSave();
  }

  void _onZoomChanged(double zoom) {
    if (!mounted || (zoom - _currentZoom).abs() < 0.01) return;
    setState(() => _currentZoom = zoom);
    _scheduleReadingStateSave();
  }

  void _goToPage(int pageNumber) {
    if (_pageCount > 0) {
      final clamped = pageNumber.clamp(1, _pageCount);
      setState(() => _currentPage = clamped);
      _scheduleReadingStateSave();
      unawaited(_surfaceHandle?.goToPage(clamped));
    }
  }

  Future<void> _openPageJumpDialog() async {
    if (_pageCount <= 0) return;
    final chosen = await showDialog<int>(
      context: context,
      builder: (_) => _PdfPageJumpDialog(currentPage: _currentPage, pageCount: _pageCount),
    );
    if (chosen != null && mounted) {
      _goToPage(chosen);
    }
  }

  Future<void> _openOutlineSheet() async {
    if (_outline.isEmpty) return;
    final flatEntries = <({DocumentOutlineEntry entry, int depth})>[];

    void flatten(List<DocumentOutlineEntry> items, int depth) {
      for (final item in items) {
        flatEntries.add((entry: item, depth: depth));
        if (item.children.isNotEmpty) {
          flatten(item.children, depth + 1);
        }
      }
    }

    flatten(_outline, 0);

    final selectedPage = await showModalBottomSheet<int>(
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
                    Expanded(child: Text('Contents', style: textTheme.titleLarge)),
                    IconButton(tooltip: 'Close', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.of(sheetContext).pop()),
                  ],
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 24),
                  itemCount: flatEntries.length,
                  itemBuilder: (_, index) {
                    final item = flatEntries[index];
                    final page = item.entry.pageNumber;
                    final indent = (item.depth.clamp(0, 3) * 16.0);
                    return Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: page == null ? null : () => Navigator.of(sheetContext).pop(page),
                        child: Padding(
                          padding: EdgeInsetsDirectional.fromSTEB(12 + indent, 12, 12, 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  item.entry.title,
                                  style: item.depth == 0
                                      ? textTheme.titleSmall!.copyWith(color: colors.foreground)
                                      : textTheme.bodyMedium!.copyWith(color: colors.foreground),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (page != null) ...[
                                const SizedBox(width: 12),
                                Text(
                                  'p. $page',
                                  style: textTheme.labelMedium!.copyWith(
                                    color: colors.mutedForeground,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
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

    if (selectedPage != null && mounted) {
      _goToPage(selectedPage);
    }
  }

  Future<void> _promptPassword() async {
    if (_passwordPromptOpen || !mounted) return;
    _passwordPromptOpen = true;
    final entered = await showDialog<String>(
      context: context,
      builder: (_) => _PdfPasswordDialog(fileName: widget.document.fileName),
    );
    _passwordPromptOpen = false;
    if (!mounted) return;
    if (entered != null && entered.isNotEmpty) {
      setState(() {
        _password = entered;
        _renderError = null;
      });
    } else {
      setState(() {
        _renderError = 'This PDF is password-protected and remains locked.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final surfaceOverride = ref.watch(pdfViewerSurfaceBuilderProvider);
    final pageSummary = _pageCount > 0 ? 'Page $_currentPage / $_pageCount' : 'Page $_currentPage';
    final zoomPct = '${(_currentZoom * 100).round()}%';

    final ocrHighlightMap = _buildOcrHighlightBoxesByPage();

    final surfaceConfig = PdfViewerSurfaceConfig(
      document: widget.document,
      filePath: widget.filePath,
      pdfBytes: widget.pdfBytes,
      initialPageNumber: _currentPage,
      initialZoom: widget.initialReadingState?.zoomScale,
      initialSearchQuery: _initialSearchTerm,
      password: _password,
      ocrHighlightBoxesByPage: ocrHighlightMap,
      onHandleReady: (handle) {
        _surfaceHandle = handle;
      },
      onDocumentReady: ({required int pageCount, required List<DocumentOutlineEntry> outline}) {
        if (!mounted) return;
        setState(() {
          _pageCount = pageCount;
          _outline = outline;
          _currentPage = _currentPage.clamp(1, pageCount > 0 ? pageCount : 1);
          _renderError = null;
        });
        _scheduleReadingStateSave();
      },
      onPageChanged: _onPageChanged,
      onZoomChanged: _onZoomChanged,
      onSearchUpdated: ({required int totalMatches, required int? activeMatchIndex, required bool isSearching}) {
        if (!mounted) return;
        setState(() {
          _totalMatches = totalMatches;
          _activeMatchIndex = activeMatchIndex;
          _isSearching = isSearching;
        });
      },
      onPasswordRequired: () => unawaited(_promptPassword()),
      onRenderError: (message) {
        if (!mounted) return;
        setState(() => _renderError = message);
      },
    );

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
          setState(() {
            _findBarVisible = false;
            _ocrSearchNeedles = const [];
            _ocrMatchedPages = const [];
            _activeOcrMatchIdx = -1;
          });
          _surfaceHandle?.clearSearch();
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
                '${widget.folderName} · $pageSummary · ${formatByteSize(widget.document.fileSize)}',
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            if (_hasOcrData)
              IconButton(
                key: const Key('pdf_toggle_ocr_text_button'),
                tooltip: _showOcrTextPanel ? 'Hide extracted OCR text' : 'Show extracted OCR text',
                icon: Icon(_showOcrTextPanel ? Icons.article_rounded : Icons.text_snippet_rounded),
                onPressed: () => setState(() => _showOcrTextPanel = !_showOcrTextPanel),
              ),
            if (_outline.isNotEmpty)
              IconButton(
                key: const Key('pdf_outline_button'),
                tooltip: 'Table of contents',
                icon: const Icon(Icons.toc_rounded),
                onPressed: _openOutlineSheet,
              ),
            IconButton(
              key: const Key('pdf_toggle_find_button'),
              tooltip: _findBarVisible ? 'Hide find' : 'Find in PDF',
              icon: Icon(_findBarVisible ? Icons.search_off_rounded : Icons.search_rounded),
              onPressed: () {
                setState(() {
                  _findBarVisible = !_findBarVisible;
                  if (!_findBarVisible) {
                    _ocrSearchNeedles = const [];
                    _ocrMatchedPages = const [];
                    _activeOcrMatchIdx = -1;
                  }
                });
                if (!_findBarVisible) {
                  _surfaceHandle?.clearSearch();
                }
              },
            ),
            IconButton(
              key: const Key('pdf_open_external_button'),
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
            if (_currentPageOcrBlocks.isNotEmpty || (!_findBarVisible && widget.initialTarget?.pageNumber != null))
              Container(
                color: colors.background,
                padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_currentPageOcrBlocks.isNotEmpty)
                      const StatusPill(
                        key: Key('pdf_scanned_ocr_pill'),
                        label: 'Scanned · OCR',
                        icon: Icons.document_scanner_rounded,
                        tone: StatusPillTone.primary,
                      ),
                    if (!_findBarVisible && widget.initialTarget?.pageNumber != null) ...[
                      StatusPill(
                        key: const Key('pdf_target_page_pill'),
                        label: 'Matched on page ${widget.initialTarget!.pageNumber}',
                        icon: Icons.my_location_rounded,
                        tone: StatusPillTone.primary,
                      ),
                      ShadButton.ghost(
                        size: ShadButtonSize.sm,
                        onPressed: () => _goToPage(widget.initialTarget!.pageNumber!),
                        child: const Text('Jump to match'),
                      ),
                    ],
                  ],
                ),
              ),
            Expanded(
              child: _renderError != null
                  ? CenteredPageBody(
                      child: EmptyState(
                        key: const Key('pdf_render_error_state'),
                        icon: Icons.picture_as_pdf_rounded,
                        title: 'Could not render PDF',
                        subtitle: _renderError!,
                        action: ShadButton(
                          leading: const Icon(Icons.open_in_new_rounded, size: AppIconSize.control),
                          onPressed: widget.onOpenExternally,
                          child: const Text('Open externally'),
                        ),
                      ),
                    )
                  : _buildPdfAndOptionalOcrSplit(context, surfaceOverride, surfaceConfig, zoomPct),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPdfAndOptionalOcrSplit(
    BuildContext context,
    PdfViewerSurfaceBuilder? surfaceOverride,
    PdfViewerSurfaceConfig surfaceConfig,
    String zoomPct,
  ) {
    final pdfStack = Stack(
      children: [
        Positioned.fill(
          key: ValueKey('pdf_surface_${_password ?? ''}'),
          child: surfaceOverride != null ? surfaceOverride(context, surfaceConfig) : _PdfrxPdfSurface(config: surfaceConfig),
        ),
        if (_pageCount > 0)
          PositionedDirectional(
            start: 16,
            end: 16,
            bottom: 16 + MediaQuery.paddingOf(context).bottom,
            child: Center(
              child: _PdfFloatingControlsBar(
                currentPage: _currentPage,
                pageCount: _pageCount,
                zoomLabel: zoomPct,
                onPrevPage: _currentPage > 1 ? () => _goToPage(_currentPage - 1) : null,
                onNextPage: _currentPage < _pageCount ? () => _goToPage(_currentPage + 1) : null,
                onJumpPage: _openPageJumpDialog,
                onZoomOut: () => unawaited(_surfaceHandle?.zoomOut()),
                onFitWidth: () => unawaited(_surfaceHandle?.fitWidth()),
                onZoomIn: () => unawaited(_surfaceHandle?.zoomIn()),
              ),
            ),
          ),
      ],
    );

    if (!_showOcrTextPanel || !_hasOcrData) return pdfStack;

    if (context.isExpanded) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 3, child: pdfStack),
          SizedBox(width: 340, child: _buildOcrTextPanel(context)),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(flex: 3, child: pdfStack),
        Expanded(flex: 2, child: _buildOcrTextPanel(context)),
      ],
    );
  }

  Widget _buildOcrTextPanel(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final pageBlocks = _currentPageOcrBlocks;

    return Container(
      key: const Key('pdf_ocr_text_panel'),
      color: colors.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: colors.ground,
            padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
            child: Row(
              children: [
                StatusPill(label: 'Page $_currentPage OCR', icon: Icons.document_scanner_rounded, tone: StatusPillTone.primary),
                const Spacer(),
                if (pageBlocks.isNotEmpty)
                  IconButton(
                    key: const Key('pdf_copy_ocr_text_button'),
                    tooltip: 'Copy page OCR text',
                    icon: const Icon(Icons.content_copy_rounded, size: AppIconSize.control),
                    onPressed: () => unawaited(_copyCurrentPageOcrText()),
                  ),
              ],
            ),
          ),
          Expanded(
            child: pageBlocks.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsetsDirectional.all(16),
                      child: Text(
                        'Page $_currentPage uses selectable PDF text or has no OCR text.',
                        style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsetsDirectional.all(16),
                    itemCount: pageBlocks.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final block = pageBlocks[index];
                      final spans = _ocrSearchNeedles.isEmpty
                          ? const <HighlightSpan>[]
                          : _excerptBuilder.findMatchSpans(block.text, _ocrSearchNeedles);
                      return DecoratedBox(
                        decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.md)),
                        child: Padding(
                          padding: const EdgeInsetsDirectional.all(12),
                          child: HighlightedText(
                            text: block.text,
                            spans: spans,
                            style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFindBar(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final usingOcrMatches = _totalMatches == 0 && _ocrMatchedPages.isNotEmpty;
    final effectiveTotal = usingOcrMatches ? _ocrMatchedPages.length : _totalMatches;
    final effectiveActive = usingOcrMatches ? _activeOcrMatchIdx : (_activeMatchIndex ?? 0);
    final matchLabel = _isSearching ? '...' : (effectiveTotal == 0 ? '0 / 0' : '${effectiveActive + 1} / $effectiveTotal');

    return Container(
      color: colors.background,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
      child: CenteredPageBody(
        child: Row(
          children: [
            Expanded(
              child: ShadInput(
                key: const Key('pdf_find_input'),
                controller: _findController,
                focusNode: _findFocusNode,
                placeholder: const Text('Find in PDF...'),
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                constraints: const BoxConstraints(minHeight: 40),
                leading: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: Icon(Icons.search_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                ),
                onChanged: (value) {
                  final trimmed = value.trim();
                  if (trimmed.isEmpty) {
                    setState(() {
                      _ocrSearchNeedles = const [];
                      _ocrMatchedPages = const [];
                      _activeOcrMatchIdx = -1;
                    });
                    _surfaceHandle?.clearSearch();
                  } else {
                    setState(() {
                      _ocrSearchNeedles = [trimmed];
                      _recomputeOcrMatches();
                    });
                    _surfaceHandle?.startSearch(trimmed);
                  }
                },
                onSubmitted: (_) {
                  if (usingOcrMatches) {
                    _stepOcrMatch(1);
                  } else {
                    unawaited(_surfaceHandle?.goToNextMatch());
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            Text(
              matchLabel,
              key: const Key('pdf_find_counter'),
              style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            IconButton(
              key: const Key('pdf_find_prev'),
              tooltip: 'Previous match',
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
              onPressed: effectiveTotal == 0
                  ? null
                  : () {
                      if (usingOcrMatches) {
                        _stepOcrMatch(-1);
                      } else {
                        unawaited(_surfaceHandle?.goToPrevMatch());
                      }
                    },
            ),
            IconButton(
              key: const Key('pdf_find_next'),
              tooltip: 'Next match',
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              onPressed: effectiveTotal == 0
                  ? null
                  : () {
                      if (usingOcrMatches) {
                        _stepOcrMatch(1);
                      } else {
                        unawaited(_surfaceHandle?.goToNextMatch());
                      }
                    },
            ),
          ],
        ),
      ),
    );
  }
}

class _PdfPageJumpDialog extends StatefulWidget {
  const _PdfPageJumpDialog({required this.currentPage, required this.pageCount});

  final int currentPage;
  final int pageCount;

  @override
  State<_PdfPageJumpDialog> createState() => _PdfPageJumpDialogState();
}

class _PdfPageJumpDialogState extends State<_PdfPageJumpDialog> {
  late final TextEditingController _controller = TextEditingController(text: '${widget.currentPage}');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = int.tryParse(_controller.text.trim());
    if (parsed != null && parsed >= 1 && parsed <= widget.pageCount) {
      Navigator.of(context).pop(parsed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return AppDialog(
      title: 'Jump to page',
      maxWidth: 360,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(key: const Key('pdf_jump_confirm_button'), onPressed: _submit, child: const Text('Go')),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Enter a page number between 1 and ${widget.pageCount}.',
            style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
          ),
          const SizedBox(height: 12),
          ShadInput(
            key: const Key('pdf_jump_page_input'),
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            placeholder: Text('1 – ${widget.pageCount}'),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    );
  }
}

class _PdfPasswordDialog extends StatefulWidget {
  const _PdfPasswordDialog({required this.fileName});

  final String fileName;

  @override
  State<_PdfPasswordDialog> createState() => _PdfPasswordDialogState();
}

class _PdfPasswordDialogState extends State<_PdfPasswordDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return AppDialog(
      title: 'Password-protected PDF',
      maxWidth: 400,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(
          key: const Key('pdf_unlock_button'),
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Unlock'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Enter the password to open "${widget.fileName}" locally. Passwords are never stored.',
            style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
          ),
          const SizedBox(height: 12),
          ShadInput(
            key: const Key('pdf_password_input'),
            controller: _controller,
            autofocus: true,
            obscureText: true,
            placeholder: const Text('Document password'),
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
        ],
      ),
    );
  }
}

class _PdfFloatingControlsBar extends StatelessWidget {
  const _PdfFloatingControlsBar({
    required this.currentPage,
    required this.pageCount,
    required this.zoomLabel,
    required this.onPrevPage,
    required this.onNextPage,
    required this.onJumpPage,
    required this.onZoomOut,
    required this.onFitWidth,
    required this.onZoomIn,
  });

  final int currentPage;
  final int pageCount;
  final String zoomLabel;
  final VoidCallback? onPrevPage;
  final VoidCallback? onNextPage;
  final VoidCallback onJumpPage;
  final VoidCallback onZoomOut;
  final VoidCallback onFitWidth;
  final VoidCallback onZoomIn;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      key: const Key('pdf_controls_bar'),
      decoration: AppShadows.floatingDecoration(context, borderRadius: BorderRadius.circular(AppRadii.pill)),
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              key: const Key('pdf_prev_page_button'),
              tooltip: 'Previous page',
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: onPrevPage,
            ),
            Material(
              color: colors.secondary,
              borderRadius: BorderRadius.circular(AppRadii.pill),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const Key('pdf_page_jumper_pill'),
                onTap: onJumpPage,
                borderRadius: BorderRadius.circular(AppRadii.pill),
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                  child: Text(
                    '$currentPage / $pageCount',
                    style: textTheme.labelLarge!.copyWith(
                      color: colors.foreground,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      leadingDistribution: TextLeadingDistribution.even,
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              key: const Key('pdf_next_page_button'),
              tooltip: 'Next page',
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: onNextPage,
            ),
            const SizedBox(width: 8),
            IconButton(
              key: const Key('pdf_zoom_out_button'),
              tooltip: 'Zoom out',
              icon: const Icon(Icons.remove_rounded),
              onPressed: onZoomOut,
            ),
            Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadii.pill),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const Key('pdf_fit_width_button'),
                onTap: onFitWidth,
                borderRadius: BorderRadius.circular(AppRadii.pill),
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 8),
                  child: Text(
                    zoomLabel,
                    style: textTheme.labelMedium!.copyWith(
                      color: colors.mutedForeground,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      leadingDistribution: TextLeadingDistribution.even,
                    ),
                  ),
                ),
              ),
            ),
            IconButton(key: const Key('pdf_zoom_in_button'), tooltip: 'Zoom in', icon: const Icon(Icons.add_rounded), onPressed: onZoomIn),
          ],
        ),
      ),
    );
  }
}

/// Production `pdfrx` PDFium rendering surface isolated behind [PdfViewerSurfaceHandle].
class _PdfrxPdfSurface extends StatefulWidget {
  const _PdfrxPdfSurface({required this.config});

  final PdfViewerSurfaceConfig config;

  @override
  State<_PdfrxPdfSurface> createState() => _PdfrxPdfSurfaceState();
}

class _PdfrxPdfSurfaceState extends State<_PdfrxPdfSurface> implements PdfViewerSurfaceHandle {
  final _controller = PdfViewerController();
  PdfTextSearcher? _textSearcher;
  bool _initialSearchApplied = false;
  int? _preferredMatchPage;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_handleControllerChanged);
    widget.config.onHandleReady(this);
  }

  @override
  void dispose() {
    _controller.removeListener(_handleControllerChanged);
    _textSearcher?.removeListener(_handleSearchChanged);
    _textSearcher?.dispose();
    super.dispose();
  }

  void _handleControllerChanged() {
    if (!_controller.isReady) return;
    widget.config.onZoomChanged(_controller.currentZoom);
  }

  void _handleSearchChanged() {
    final searcher = _textSearcher;
    if (searcher == null) return;

    // When navigated from a search hit on page P, focus the first match on or after page P
    // rather than jumping backward to page 1.
    if (_preferredMatchPage != null && searcher.matches.isNotEmpty && !searcher.isSearching) {
      final targetPage = _preferredMatchPage!;
      _preferredMatchPage = null;
      var targetIdx = searcher.matches.indexWhere((m) => m.pageNumber == targetPage);
      if (targetIdx == -1) {
        targetIdx = searcher.matches.indexWhere((m) => m.pageNumber > targetPage);
      }
      if (targetIdx >= 0) {
        unawaited(searcher.goToMatchOfIndex(targetIdx));
      }
    }

    widget.config.onSearchUpdated(
      totalMatches: searcher.matches.length,
      activeMatchIndex: searcher.currentIndex,
      isSearching: searcher.isSearching,
    );
  }

  @override
  Future<void> goToPage(int pageNumber) async {
    if (!_controller.isReady) return;
    final duration = context.animationsEnabled ? AppMotion.fast : Duration.zero;
    await _controller.goToPage(pageNumber: pageNumber, duration: duration);
  }

  @override
  Future<void> zoomIn() async {
    if (!_controller.isReady) return;
    final duration = context.animationsEnabled ? AppMotion.fast : Duration.zero;
    await _controller.zoomUp(duration: duration);
  }

  @override
  Future<void> zoomOut() async {
    if (!_controller.isReady) return;
    final duration = context.animationsEnabled ? AppMotion.fast : Duration.zero;
    await _controller.zoomDown(duration: duration);
  }

  @override
  Future<void> fitWidth() async {
    if (!_controller.isReady) return;
    final page = _controller.pageNumber ?? widget.config.initialPageNumber;
    final matrix = _controller.calcMatrixFitWidthForPage(pageNumber: page);
    if (matrix != null) {
      final duration = context.animationsEnabled ? AppMotion.fast : Duration.zero;
      await _controller.goTo(matrix, duration: duration);
    }
  }

  @override
  void startSearch(String query, {int? preferredPageNumber}) {
    final searcher = _textSearcher;
    if (searcher == null) return;
    _preferredMatchPage = preferredPageNumber;
    searcher.startTextSearch(query, caseInsensitive: true, goToFirstMatch: preferredPageNumber == null, searchImmediately: true);
  }

  @override
  void clearSearch() {
    _preferredMatchPage = null;
    _textSearcher?.resetTextSearch();
  }

  @override
  Future<void> goToNextMatch() async {
    await _textSearcher?.goToNextMatch();
  }

  @override
  Future<void> goToPrevMatch() async {
    await _textSearcher?.goToPrevMatch();
  }

  List<DocumentOutlineEntry> _mapOutline(List<PdfOutlineNode> nodes, {int level = 1}) {
    final clamped = level.clamp(1, 6);
    return [
      for (final node in nodes)
        if (node.title.trim().isNotEmpty)
          DocumentOutlineEntry(
            title: node.title.trim(),
            pageNumber: node.dest?.pageNumber,
            level: clamped,
            children: _mapOutline(node.children, level: clamped + 1),
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final params = PdfViewerParams(
      backgroundColor: colors.ground,
      matchTextColor: colors.selection,
      activeMatchTextColor: colors.primary.withValues(alpha: 0.35),
      pageDropShadow: isDark ? null : AppShadows.floating.first,
      pagePaintCallbacks: [
        (canvas, pageRect, page) {
          _textSearcher?.pageTextMatchPaintCallback(canvas, pageRect, page);
          final ocrBoxes = widget.config.ocrHighlightBoxesByPage[page.pageNumber];
          if (ocrBoxes != null && ocrBoxes.isNotEmpty) {
            final fillPaint = Paint()
              ..color = colors.selection
              ..style = PaintingStyle.fill;
            final strokePaint = Paint()
              ..color = colors.ring
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.0;
            for (final box in ocrBoxes) {
              if (box.isEmpty) continue;
              final rect = Rect.fromLTWH(
                pageRect.left + box.x * pageRect.width,
                pageRect.top + box.y * pageRect.height,
                box.width * pageRect.width,
                box.height * pageRect.height,
              );
              final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(AppRadii.xs));
              canvas.drawRRect(rrect, fillPaint);
              canvas.drawRRect(rrect, strokePaint);
            }
          }
        },
      ],
      onViewerReady: (document, controller) {
        _textSearcher?.dispose();
        final searcher = PdfTextSearcher(controller)..addListener(_handleSearchChanged);
        _textSearcher = searcher;

        unawaited(() async {
          List<DocumentOutlineEntry> outline = const [];
          try {
            outline = _mapOutline(await document.loadOutline());
          } catch (_) {
            outline = const [];
          }
          if (!mounted) return;
          widget.config.onDocumentReady(pageCount: document.pages.length, outline: outline);

          final initialQuery = widget.config.initialSearchQuery;
          if (!_initialSearchApplied && initialQuery != null && initialQuery.isNotEmpty) {
            _initialSearchApplied = true;
            startSearch(initialQuery, preferredPageNumber: widget.config.initialPageNumber);
          }
        }());
      },
      onPageChanged: (pageNumber) {
        if (pageNumber != null) {
          widget.config.onPageChanged(pageNumber);
        }
      },
      loadingBannerBuilder: (context, bytesDownloaded, totalBytes) => const Center(child: CircularProgressIndicator()),
      errorBannerBuilder: (context, error, stackTrace, documentRef) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (error is PdfPasswordException || error.toString().toLowerCase().contains('password')) {
            widget.config.onPasswordRequired();
          } else {
            widget.config.onRenderError('This PDF could not be rendered locally ($error).');
          }
        });
        return const SizedBox.shrink();
      },
    );

    final passwordProvider = widget.config.password == null ? null : createSimplePasswordProvider(widget.config.password);
    final filePath = widget.config.filePath;

    if (filePath != null) {
      return PdfViewer.file(
        filePath,
        controller: _controller,
        params: params,
        initialPageNumber: widget.config.initialPageNumber,
        passwordProvider: passwordProvider,
        firstAttemptByEmptyPassword: widget.config.password == null,
      );
    }

    return PdfViewer.data(
      widget.config.pdfBytes!,
      sourceName: widget.config.document.locator.rawValue,
      controller: _controller,
      params: params,
      initialPageNumber: widget.config.initialPageNumber,
      passwordProvider: passwordProvider,
      firstAttemptByEmptyPassword: widget.config.password == null,
    );
  }
}
