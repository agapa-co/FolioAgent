import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/components/highlighted_text.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/viewer/viewer_providers.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Ink-styled internal image viewer with visual OCR bounding-box highlight
/// overlays and toggleable extracted OCR text panel.
class ImageViewerScreen extends StatefulWidget {
  const ImageViewerScreen({
    super.key,
    required this.document,
    required this.folderName,
    required this.imageBytes,
    required this.imageFormat,
    required this.imageWidth,
    required this.imageHeight,
    required this.ocrBlocks,
    required this.onOpenExternally,
    this.onReindex,
    this.initialTarget,
  });

  final IndexedDocument document;
  final String folderName;
  final Uint8List imageBytes;
  final String imageFormat;
  final int imageWidth;
  final int imageHeight;
  final List<OcrOverlayBlock> ocrBlocks;
  final VoidCallback onOpenExternally;
  final Future<void> Function()? onReindex;
  final DocumentNavigationTarget? initialTarget;

  @override
  State<ImageViewerScreen> createState() => _ImageViewerScreenState();
}

class _ImageViewerScreenState extends State<ImageViewerScreen> {
  static const _excerptBuilder = ExcerptBuilder();

  final _transformController = TransformationController();
  final _findController = TextEditingController();
  final _findFocusNode = FocusNode();

  bool _showOcrTextPanel = false;
  bool _showBoundingBoxes = true;
  bool _findBarVisible = false;
  bool _isReindexing = false;

  List<String> _activeNeedles = const [];
  List<OcrBoundingBox> _highlightBoxes = const [];
  int? _focusedBlockIndex;

  @override
  void initState() {
    super.initState();
    _initializeFromTarget();
  }

  @override
  void dispose() {
    _transformController.dispose();
    _findController.dispose();
    _findFocusNode.dispose();
    super.dispose();
  }

  void _initializeFromTarget() {
    final target = widget.initialTarget;
    if (target == null) return;

    final needles = <String>[
      if (target.matchedTerms.isNotEmpty) ...target.matchedTerms,
      if (target.matchedTerms.isEmpty && target.highlightQuery != null && target.highlightQuery!.trim().isNotEmpty)
        target.highlightQuery!.trim(),
    ];

    if (needles.isNotEmpty) {
      _activeNeedles = needles;
      _findController.text = needles.first;
      _findBarVisible = true;
      _showOcrTextPanel = widget.ocrBlocks.isNotEmpty;
    }

    if (target.ocrHighlightBoxes.isNotEmpty) {
      _highlightBoxes = target.ocrHighlightBoxes;
    } else if (needles.isNotEmpty) {
      _highlightBoxes = findMatchingOcrBoxes(widget.ocrBlocks, needles);
    }
  }

  void _updateFindQuery(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _activeNeedles = const [];
        _highlightBoxes = const [];
        _focusedBlockIndex = null;
      });
      return;
    }

    final needles = [trimmed];
    final boxes = findMatchingOcrBoxes(widget.ocrBlocks, needles);
    setState(() {
      _activeNeedles = needles;
      _highlightBoxes = boxes;
      _focusedBlockIndex = null;
      if (widget.ocrBlocks.isNotEmpty) {
        _showOcrTextPanel = true;
      }
    });
  }

  void _focusBlock(int index) {
    final block = widget.ocrBlocks[index];
    setState(() {
      _focusedBlockIndex = index;
      _showBoundingBoxes = true;
      if (block.boundingBox != null) {
        _highlightBoxes = [block.boundingBox!];
      }
    });
  }

  void _zoomBy(double factor) {
    final currentScale = _transformController.value.getMaxScaleOnAxis();
    final nextScale = (currentScale * factor).clamp(0.5, 5.0);
    _transformController.value = Matrix4.diagonal3Values(nextScale, nextScale, 1.0);
    setState(() {});
  }

  void _resetZoom() {
    _transformController.value = Matrix4.identity();
    setState(() {});
  }

  Future<void> _copyAllOcrText() async {
    final allText = widget.ocrBlocks.map((b) => b.text).join('\n\n').trim();
    if (allText.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: allText));
    showAppToast('Copied OCR text to clipboard', type: ToastificationType.success);
  }

  Future<void> _triggerReindex() async {
    final callback = widget.onReindex;
    if (callback == null || _isReindexing) return;
    setState(() => _isReindexing = true);
    try {
      await callback();
    } finally {
      if (mounted) setState(() => _isReindexing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasOcr = widget.ocrBlocks.isNotEmpty;
    final isExpanded = context.isExpanded;

    final dimLabel = (widget.imageWidth > 0 && widget.imageHeight > 0) ? '${widget.imageWidth}×${widget.imageHeight}' : null;
    final subtitleParts = <String>[
      widget.folderName,
      widget.imageFormat.toUpperCase(),
      ?dimLabel,
      formatByteSize(widget.document.fileSize),
    ];

    final allBlockBoxes = [
      for (final b in widget.ocrBlocks)
        if (b.boundingBox != null) b.boundingBox!,
    ];

    return DocumentFindShortcutScope(
      onFind: hasOcr
          ? () {
              if (!_findBarVisible) {
                setState(() => _findBarVisible = true);
              }
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _findFocusNode.requestFocus();
              });
            }
          : null,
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
                subtitleParts.join(' · '),
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            if (hasOcr)
              IconButton(
                key: const Key('image_toggle_boxes_button'),
                tooltip: _showBoundingBoxes ? 'Hide OCR highlight overlays' : 'Show OCR highlight overlays',
                icon: Icon(_showBoundingBoxes ? Icons.layers_rounded : Icons.layers_clear_rounded),
                onPressed: () => setState(() => _showBoundingBoxes = !_showBoundingBoxes),
              ),
            IconButton(
              key: const Key('image_toggle_ocr_text_button'),
              tooltip: _showOcrTextPanel ? 'Hide extracted OCR text' : 'Show extracted OCR text',
              icon: Icon(_showOcrTextPanel ? Icons.article_rounded : Icons.text_snippet_rounded),
              onPressed: () => setState(() => _showOcrTextPanel = !_showOcrTextPanel),
            ),
            if (hasOcr)
              IconButton(
                key: const Key('image_toggle_find_button'),
                tooltip: _findBarVisible ? 'Hide find' : 'Find in OCR text',
                icon: Icon(_findBarVisible ? Icons.search_off_rounded : Icons.search_rounded),
                onPressed: () => setState(() => _findBarVisible = !_findBarVisible),
              ),
            if (widget.onReindex != null)
              IconButton(
                key: const Key('image_rerun_ocr_button'),
                tooltip: 'Re-run offline OCR',
                icon: const Icon(Icons.document_scanner_rounded),
                onPressed: _isReindexing ? null : () => unawaited(_triggerReindex()),
              ),
            IconButton(
              key: const Key('image_open_external_button'),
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
            Expanded(
              child: _showOcrTextPanel
                  ? (isExpanded
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(flex: 3, child: _buildImageCanvas(context, allBlockBoxes)),
                              SizedBox(width: 360, child: _buildOcrTextPanel(context)),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(flex: 3, child: _buildImageCanvas(context, allBlockBoxes)),
                              Expanded(flex: 2, child: _buildOcrTextPanel(context)),
                            ],
                          ))
                  : _buildImageCanvas(context, allBlockBoxes),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFindBar(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final boxCountLabel = '${_highlightBoxes.length} ${_highlightBoxes.length == 1 ? 'region' : 'regions'}';

    return Container(
      color: colors.background,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: ShadInput(
              key: const Key('image_find_input'),
              controller: _findController,
              focusNode: _findFocusNode,
              placeholder: const Text('Find in extracted OCR text...'),
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
              constraints: const BoxConstraints(minHeight: 40),
              leading: Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: Icon(Icons.search_rounded, size: AppIconSize.control, color: colors.mutedForeground),
              ),
              onChanged: _updateFindQuery,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            boxCountLabel,
            key: const Key('image_find_counter'),
            style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ],
      ),
    );
  }

  Widget _buildImageCanvas(BuildContext context, List<OcrBoundingBox> allBlockBoxes) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final currentZoomPct = '${(_transformController.value.getMaxScaleOnAxis() * 100).round()}%';

    return Stack(
      children: [
        Positioned.fill(
          child: InteractiveViewer(
            key: const Key('image_interactive_viewer'),
            transformationController: _transformController,
            minScale: 0.5,
            maxScale: 5.0,
            onInteractionEnd: (_) => setState(() {}),
            child: Center(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final imgSize = Size(
                    widget.imageWidth > 0 ? widget.imageWidth.toDouble() : constraints.maxWidth,
                    widget.imageHeight > 0 ? widget.imageHeight.toDouble() : constraints.maxHeight,
                  );

                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(
                        widget.imageBytes,
                        key: const Key('image_viewer_memory'),
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => Center(
                          child: Padding(
                            padding: const EdgeInsetsDirectional.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.broken_image_rounded, size: AppIconSize.emblem, color: colors.mutedForeground),
                                const SizedBox(height: 12),
                                Text(
                                  'Preview unavailable for this ${widget.imageFormat.toUpperCase()} image.',
                                  style: textTheme.titleMedium,
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Open the original file externally or inspect the extracted offline OCR text.',
                                  style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_showBoundingBoxes && (_highlightBoxes.isNotEmpty || allBlockBoxes.isNotEmpty))
                        IgnorePointer(
                          child: CustomPaint(
                            key: const Key('image_ocr_bbox_overlay'),
                            painter: OcrBoundingBoxOverlayPainter(
                              imageSize: imgSize,
                              allBlockBoxes: allBlockBoxes,
                              highlightBoxes: _highlightBoxes,
                              highlightFillColor: colors.selection,
                              highlightBorderColor: colors.ring,
                              subtleBorderColor: colors.mutedForeground.withValues(alpha: 0.35),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        PositionedDirectional(
          start: 16,
          end: 16,
          bottom: 16 + MediaQuery.paddingOf(context).bottom,
          child: Center(
            child: Container(
              key: const Key('image_zoom_controls'),
              decoration: AppShadows.floatingDecoration(context, borderRadius: BorderRadius.circular(AppRadii.pill)),
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: const Key('image_zoom_out_button'),
                    tooltip: 'Zoom out',
                    icon: const Icon(Icons.remove_rounded),
                    onPressed: () => _zoomBy(0.8),
                  ),
                  Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const Key('image_zoom_reset_button'),
                      onTap: _resetZoom,
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 8),
                        child: Text(
                          currentZoomPct,
                          style: textTheme.labelMedium!.copyWith(
                            color: colors.mutedForeground,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            leadingDistribution: TextLeadingDistribution.even,
                          ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('image_zoom_in_button'),
                    tooltip: 'Zoom in',
                    icon: const Icon(Icons.add_rounded),
                    onPressed: () => _zoomBy(1.25),
                  ),
                  if (widget.ocrBlocks.isNotEmpty) ...[
                    const SizedBox(width: 4),
                    ShadButton.ghost(
                      size: ShadButtonSize.sm,
                      onPressed: () => setState(() => _showOcrTextPanel = !_showOcrTextPanel),
                      child: Text(_showOcrTextPanel ? 'Hide OCR' : 'OCR text'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOcrTextPanel(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final metaBlock = widget.ocrBlocks.firstOrNull;

    return Container(
      key: const Key('image_ocr_text_panel'),
      color: colors.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: colors.ground,
            padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 12),
            child: Row(
              children: [
                const StatusPill(label: 'Extracted OCR', icon: Icons.document_scanner_rounded, tone: StatusPillTone.primary),
                const SizedBox(width: 8),
                if (metaBlock?.languageCode != null)
                  Expanded(
                    child: Text(
                      metaBlock!.languageCode!,
                      style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  )
                else
                  const Spacer(),
                if (widget.ocrBlocks.isNotEmpty)
                  IconButton(
                    key: const Key('image_copy_ocr_text_button'),
                    tooltip: 'Copy OCR text',
                    icon: const Icon(Icons.content_copy_rounded, size: AppIconSize.control),
                    onPressed: () => unawaited(_copyAllOcrText()),
                  ),
              ],
            ),
          ),
          Expanded(
            child: widget.ocrBlocks.isEmpty
                ? Padding(
                    padding: const EdgeInsetsDirectional.all(20),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.document_scanner_rounded, size: AppIconSize.emblem, color: colors.mutedForeground),
                        const SizedBox(height: 12),
                        Text('No extracted OCR text', style: textTheme.titleSmall),
                        const SizedBox(height: 4),
                        Text(
                          'Enable Offline OCR in Settings or run OCR indexing to extract searchable text from this image.',
                          style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                          textAlign: TextAlign.center,
                        ),
                        if (widget.onReindex != null) ...[
                          const SizedBox(height: 16),
                          ShadButton.secondary(
                            size: ShadButtonSize.sm,
                            enabled: !_isReindexing,
                            leading: const Icon(Icons.document_scanner_rounded, size: AppIconSize.control),
                            onPressed: () => unawaited(_triggerReindex()),
                            child: Text(_isReindexing ? 'Running OCR...' : 'Run offline OCR'),
                          ),
                        ],
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsetsDirectional.all(16),
                    itemCount: widget.ocrBlocks.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final block = widget.ocrBlocks[index];
                      final isFocused = _focusedBlockIndex == index;
                      final spans = _activeNeedles.isEmpty
                          ? const <HighlightSpan>[]
                          : _excerptBuilder.findMatchSpans(block.text, _activeNeedles);
                      return Material(
                        key: Key('image_ocr_block_$index'),
                        color: isFocused ? colors.accent : colors.card,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _focusBlock(index),
                          child: Padding(
                            padding: const EdgeInsetsDirectional.all(12),
                            child: HighlightedText(
                              text: block.text,
                              spans: spans,
                              style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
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
  }
}

/// Paints pixel-aligned normalized [OcrBoundingBox] overlays onto a `BoxFit.contain`
/// image viewport.
class OcrBoundingBoxOverlayPainter extends CustomPainter {
  final Size imageSize;
  final List<OcrBoundingBox> allBlockBoxes;
  final List<OcrBoundingBox> highlightBoxes;
  final Color highlightFillColor;
  final Color highlightBorderColor;
  final Color subtleBorderColor;

  const OcrBoundingBoxOverlayPainter({
    required this.imageSize,
    required this.allBlockBoxes,
    required this.highlightBoxes,
    required this.highlightFillColor,
    required this.highlightBorderColor,
    required this.subtleBorderColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || imageSize.isEmpty) return;

    final fitted = applyBoxFit(BoxFit.contain, imageSize, size);
    final dstRect = AlignmentDirectional.center.resolve(TextDirection.ltr).inscribe(fitted.destination, Offset.zero & size);

    final subtlePaint = Paint()
      ..color = subtleBorderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    for (final box in allBlockBoxes) {
      if (box.isEmpty) continue;
      final rect = _mapBox(dstRect, box);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(AppRadii.xs)), subtlePaint);
    }

    final fillPaint = Paint()
      ..color = highlightFillColor
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = highlightBorderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    for (final box in highlightBoxes) {
      if (box.isEmpty) continue;
      final rect = _mapBox(dstRect, box);
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(AppRadii.xs));
      canvas.drawRRect(rrect, fillPaint);
      canvas.drawRRect(rrect, strokePaint);
    }
  }

  Rect _mapBox(Rect dst, OcrBoundingBox box) {
    return Rect.fromLTWH(dst.left + box.x * dst.width, dst.top + box.y * dst.height, box.width * dst.width, box.height * dst.height);
  }

  @override
  bool shouldRepaint(covariant OcrBoundingBoxOverlayPainter oldDelegate) {
    return oldDelegate.imageSize != imageSize ||
        oldDelegate.allBlockBoxes != allBlockBoxes ||
        oldDelegate.highlightBoxes != highlightBoxes ||
        oldDelegate.highlightFillColor != highlightFillColor ||
        oldDelegate.highlightBorderColor != highlightBorderColor;
  }
}
