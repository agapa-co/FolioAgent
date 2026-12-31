import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/i_document_renderer.dart';
import 'package:folio_agent/domain/search/entities/document_navigation_target.dart';
import 'package:folio_agent/providers/library/duplicates_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';

/// Interactive word- and page-level comparison view between two files in a [DuplicateGroup].
///
/// Defaults to **Changes only** (collapsing identical paragraphs/pages) so even
/// a 3-word edit in a 100-page PDF is surfaced immediately, with optional
/// side-by-side PDF visual page rendering and direct Exclude / Delete actions.
class DocumentDiffView extends ConsumerStatefulWidget {
  const DocumentDiffView({
    super.key,
    required this.group,
    required this.busyDocumentIds,
    required this.onExcludeDocument,
    required this.onDeleteDocument,
    this.onClose,
  });

  final DuplicateGroup group;
  final Set<String> busyDocumentIds;
  final Future<void> Function(IndexedDocument document) onExcludeDocument;
  final Future<void> Function(IndexedDocument document) onDeleteDocument;
  final VoidCallback? onClose;

  @override
  ConsumerState<DocumentDiffView> createState() => _DocumentDiffViewState();
}

class _DocumentDiffViewState extends ConsumerState<DocumentDiffView> {
  late String _docAId;
  late String _docBId;
  bool _showFullText = false;
  bool? _sideBySideOverride;
  int _activeHunkIndex = 0;
  final Set<int> _expandedCollapsedBlocks = {};
  final Map<int, GlobalKey> _hunkKeys = {};

  @override
  void initState() {
    super.initState();
    _syncDefaultPair();
  }

  @override
  void didUpdateWidget(covariant DocumentDiffView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = {for (final m in widget.group.members) m.document.id};
    if (oldWidget.group.id != widget.group.id || !ids.contains(_docAId) || !ids.contains(_docBId) || _docAId == _docBId) {
      _syncDefaultPair();
      _expandedCollapsedBlocks.clear();
      _activeHunkIndex = 0;
    }
  }

  void _syncDefaultPair() {
    final members = widget.group.members;
    if (members.length < 2) {
      _docAId = members.isNotEmpty ? members.first.document.id : '';
      _docBId = _docAId;
      return;
    }
    // Put the older / non-recommended file as A (left/before) and recommended/newer as B (right/after).
    final keepIdx = members.indexWhere((m) => m.isRecommendedKeep);
    if (keepIdx == 0) {
      _docAId = members[1].document.id;
      _docBId = members[0].document.id;
    } else if (keepIdx > 0) {
      _docAId = members[0].document.id;
      _docBId = members[keepIdx].document.id;
    } else {
      _docAId = members[0].document.id;
      _docBId = members[1].document.id;
    }
  }

  DuplicateMember? _memberById(String id) {
    for (final m in widget.group.members) {
      if (m.document.id == id) return m;
    }
    return null;
  }

  void _scrollToHunk(int index, int totalHunks) {
    if (totalHunks <= 0) return;
    final clamped = index.clamp(0, totalHunks - 1);
    setState(() => _activeHunkIndex = clamped);
    final key = _hunkKeys[clamped];
    final targetContext = key?.currentContext;
    if (targetContext != null) {
      unawaited(Scrollable.ensureVisible(targetContext, duration: AppMotion.normal, curve: AppMotion.standard, alignment: 0.12));
    }
  }

  void _openInViewer(IndexedDocument doc, {int? pageNumber}) {
    final encodedId = Uri.encodeComponent(doc.id);
    final target = pageNumber != null ? DocumentNavigationTarget(documentId: doc.id, pageNumber: pageNumber) : null;
    context.push('/viewer/$encodedId', extra: target);
  }

  Future<void> _openVisualPdfCompare(DocumentDiffResult diff, {int? initialPage}) async {
    final pageA = initialPage ?? (diff.changedPagesA.isNotEmpty ? diff.changedPagesA.first : 1);
    final pageB = initialPage ?? (diff.changedPagesB.isNotEmpty ? diff.changedPagesB.first : pageA);
    await showDialog<void>(
      context: context,
      builder: (_) => _VisualPdfPageCompareDialog(
        docA: diff.docA,
        docB: diff.docB,
        initialPageA: pageA,
        initialPageB: pageB,
        changedPages: {...diff.changedPagesA, ...diff.changedPagesB}.toList()..sort(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final memberA = _memberById(_docAId);
    final memberB = _memberById(_docBId);

    if (memberA == null || memberB == null || memberA.document.id == memberB.document.id) {
      return Center(
        child: Padding(
          padding: const EdgeInsetsDirectional.all(24),
          child: Text('Select a duplicate group with at least 2 files to compare.', style: textTheme.bodyMedium),
        ),
      );
    }

    final diffAsync = ref.watch(documentDiffProvider((docA: memberA.document, docB: memberB.document)));
    final isWide = MediaQuery.sizeOf(context).width >= 760;
    final useSideBySide = _sideBySideOverride ?? isWide;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 12, 8),
          child: Row(
            children: [
              Icon(Icons.compare_arrows_rounded, size: AppIconSize.control, color: colors.foreground),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Compare differences',
                  style: textTheme.titleMedium!.copyWith(color: colors.foreground),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              StatusPill(
                label: '${widget.group.similarityPercent}% match',
                tone: widget.group.matchKind.isExact ? StatusPillTone.success : StatusPillTone.warning,
              ),
              if (widget.onClose != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Close comparison',
                  icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                  onPressed: widget.onClose,
                ),
              ],
            ],
          ),
        ),

        // File A & File B selector / metadata cards
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
          child: isWide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _ComparedFileCard(
                        slotLabel: 'File A (Original)',
                        member: memberA,
                        allMembers: widget.group.members,
                        excludeMemberId: memberB.document.id,
                        accentColor: colors.destructive,
                        isBusy: widget.busyDocumentIds.contains(memberA.document.id),
                        onChangeMember: (id) => setState(() {
                          _docAId = id;
                          _activeHunkIndex = 0;
                          _expandedCollapsedBlocks.clear();
                        }),
                        onOpen: () => _openInViewer(memberA.document),
                        onExclude: () => unawaited(widget.onExcludeDocument(memberA.document)),
                        onDelete: () => unawaited(widget.onDeleteDocument(memberA.document)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _ComparedFileCard(
                        slotLabel: 'File B (Compared)',
                        member: memberB,
                        allMembers: widget.group.members,
                        excludeMemberId: memberA.document.id,
                        accentColor: colors.success,
                        isBusy: widget.busyDocumentIds.contains(memberB.document.id),
                        onChangeMember: (id) => setState(() {
                          _docBId = id;
                          _activeHunkIndex = 0;
                          _expandedCollapsedBlocks.clear();
                        }),
                        onOpen: () => _openInViewer(memberB.document),
                        onExclude: () => unawaited(widget.onExcludeDocument(memberB.document)),
                        onDelete: () => unawaited(widget.onDeleteDocument(memberB.document)),
                      ),
                    ),
                  ],
                )
              : Column(
                  children: [
                    _ComparedFileCard(
                      slotLabel: 'File A (Original)',
                      member: memberA,
                      allMembers: widget.group.members,
                      excludeMemberId: memberB.document.id,
                      accentColor: colors.destructive,
                      isBusy: widget.busyDocumentIds.contains(memberA.document.id),
                      onChangeMember: (id) => setState(() {
                        _docAId = id;
                        _activeHunkIndex = 0;
                        _expandedCollapsedBlocks.clear();
                      }),
                      onOpen: () => _openInViewer(memberA.document),
                      onExclude: () => unawaited(widget.onExcludeDocument(memberA.document)),
                      onDelete: () => unawaited(widget.onDeleteDocument(memberA.document)),
                    ),
                    const SizedBox(height: 8),
                    _ComparedFileCard(
                      slotLabel: 'File B (Compared)',
                      member: memberB,
                      allMembers: widget.group.members,
                      excludeMemberId: memberA.document.id,
                      accentColor: colors.success,
                      isBusy: widget.busyDocumentIds.contains(memberB.document.id),
                      onChangeMember: (id) => setState(() {
                        _docBId = id;
                        _activeHunkIndex = 0;
                        _expandedCollapsedBlocks.clear();
                      }),
                      onOpen: () => _openInViewer(memberB.document),
                      onExclude: () => unawaited(widget.onExcludeDocument(memberB.document)),
                      onDelete: () => unawaited(widget.onDeleteDocument(memberB.document)),
                    ),
                  ],
                ),
        ),

        const SizedBox(height: 12),

        // Diff body
        Expanded(
          child: diffAsync.when(
            loading: () => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(strokeWidth: 2),
                  const SizedBox(height: 12),
                  Text('Computing word-level differences...', style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
                ],
              ),
            ),
            error: (err, _) => Center(
              child: Padding(
                padding: const EdgeInsetsDirectional.all(24),
                child: Text(
                  'Could not compute text diff: $err',
                  style: textTheme.bodyMedium!.copyWith(color: colors.destructive),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            data: (diff) => _buildDiffBody(context, diff, useSideBySide: useSideBySide),
          ),
        ),
      ],
    );
  }

  Widget _buildDiffBody(BuildContext context, DocumentDiffResult diff, {required bool useSideBySide}) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hunks = diff.hunks;

    if (!diff.hasTextDifferences) {
      return Center(
        child: Padding(
          padding: const EdgeInsetsDirectional.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle_outline_rounded, size: AppIconSize.emblem, color: colors.success),
              const SizedBox(height: 12),
              Text(
                diff.wordCountA == 0 && diff.wordCountB == 0 ? 'Binary match (no extracted text)' : 'Extracted text is 100% identical',
                style: textTheme.titleSmall!.copyWith(color: colors.foreground),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                diff.wordCountA == 0 && diff.wordCountB == 0
                    ? 'These files matched by byte size and SHA-256 hash. Compare metadata above or open them to decide which copy to keep.'
                    : 'All ${diff.wordCountA} words match across both files. Any file-size difference is metadata, compression, or formatting.',
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                textAlign: TextAlign.center,
              ),
              if (diff.areBothPdfs) ...[
                const SizedBox(height: 16),
                ShadButton.secondary(
                  key: const Key('diff_visual_compare_button'),
                  size: ShadButtonSize.sm,
                  leading: const Icon(Icons.picture_as_pdf_rounded, size: AppIconSize.control),
                  onPressed: () => unawaited(_openVisualPdfCompare(diff, initialPage: 1)),
                  child: const Text('Compare PDF pages visually'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Diff toolbar
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
          child: DecoratedBox(
            decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.lg)),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      StatusPill(
                        key: const Key('diff_removed_words_pill'),
                        label: '−${diff.totalRemovedWords} in A',
                        tone: StatusPillTone.destructive,
                      ),
                      StatusPill(
                        key: const Key('diff_added_words_pill'),
                        label: '+${diff.totalAddedWords} in B',
                        tone: StatusPillTone.success,
                      ),
                      Text(
                        '${hunks.length} ${hunks.length == 1 ? 'change' : 'changes'}',
                        style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (hunks.length > 1) ...[
                        IconButton(
                          key: const Key('diff_prev_hunk_button'),
                          tooltip: 'Previous change',
                          icon: Icon(Icons.keyboard_arrow_up_rounded, size: AppIconSize.control, color: colors.foreground),
                          onPressed: _activeHunkIndex > 0 ? () => _scrollToHunk(_activeHunkIndex - 1, hunks.length) : null,
                        ),
                        Text(
                          '${(_activeHunkIndex + 1).clamp(1, hunks.length)}/${hunks.length}',
                          style: textTheme.labelSmall!.copyWith(
                            color: colors.foreground,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        IconButton(
                          key: const Key('diff_next_hunk_button'),
                          tooltip: 'Next change',
                          icon: Icon(Icons.keyboard_arrow_down_rounded, size: AppIconSize.control, color: colors.foreground),
                          onPressed: _activeHunkIndex < hunks.length - 1 ? () => _scrollToHunk(_activeHunkIndex + 1, hunks.length) : null,
                        ),
                      ],
                      ShadButton.ghost(
                        key: const Key('diff_toggle_full_text_button'),
                        size: ShadButtonSize.sm,
                        onPressed: () => setState(() => _showFullText = !_showFullText),
                        child: Text(_showFullText ? 'Changes only' : 'Full text'),
                      ),
                      ShadButton.ghost(
                        key: const Key('diff_toggle_layout_button'),
                        size: ShadButtonSize.sm,
                        onPressed: () => setState(() => _sideBySideOverride = !useSideBySide),
                        child: Text(useSideBySide ? 'Unified' : 'Side-by-side'),
                      ),
                      if (diff.areBothPdfs)
                        ShadButton.outline(
                          key: const Key('diff_visual_compare_button'),
                          size: ShadButtonSize.sm,
                          leading: const Icon(Icons.picture_as_pdf_rounded, size: AppIconSize.inline),
                          onPressed: () => unawaited(_openVisualPdfCompare(diff)),
                          child: const Text('Visual PDF'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Scrollable diff segments
        Expanded(
          child: SingleChildScrollView(
            key: const Key('document_diff_scroll_view'),
            padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (diff.truncatedForPerformance)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(bottom: 8),
                    child: Text(
                      'Large document: using fast windowed paragraph alignment.',
                      style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                    ),
                  ),
                for (var idx = 0; idx < diff.segments.length; idx++) ...[
                  _buildSegment(context, diff: diff, segment: diff.segments[idx], segmentIndex: idx, useSideBySide: useSideBySide),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSegment(
    BuildContext context, {
    required DocumentDiffResult diff,
    required DiffSegment segment,
    required int segmentIndex,
    required bool useSideBySide,
  }) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    switch (segment) {
      case CollapsedUnchangedBlock():
        final isExpanded = _showFullText || _expandedCollapsedBlocks.contains(segmentIndex);
        final pageRange = segment.pageRangeLabel;
        final summary =
            '${segment.paragraphCount} unchanged ${segment.paragraphCount == 1 ? 'paragraph' : 'paragraphs'}${pageRange.isNotEmpty ? ' · $pageRange' : ''}';

        if (!isExpanded) {
          return Material(
            color: colors.secondary,
            borderRadius: BorderRadius.circular(AppRadii.md),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key('diff_collapsed_block_$segmentIndex'),
              onTap: () => setState(() => _expandedCollapsedBlocks.add(segmentIndex)),
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.unfold_more_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(summary, style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground)),
                    ),
                    Text('Show', style: textTheme.labelSmall!.copyWith(color: colors.foreground)),
                  ],
                ),
              ),
            ),
          );
        }

        return DecoratedBox(
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: colors.border),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(summary, style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground)),
                    ),
                    if (!_showFullText)
                      ShadButton.ghost(
                        size: ShadButtonSize.sm,
                        onPressed: () => setState(() => _expandedCollapsedBlocks.remove(segmentIndex)),
                        child: const Text('Collapse'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SelectableText(segment.paragraphs.join('\n\n'), style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
              ],
            ),
          ),
        );

      case DiffHunk():
        final hunkKey = _hunkKeys.putIfAbsent(segment.hunkIndex, GlobalKey.new);
        final isActive = _activeHunkIndex == segment.hunkIndex;
        final pageLabel = _formatHunkPageLabel(segment);

        return DecoratedBox(
          key: hunkKey,
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(color: isActive ? colors.primary : colors.border, width: isActive ? 1.5 : 1),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('Change ${segment.hunkIndex + 1}', style: textTheme.labelLarge!.copyWith(color: colors.foreground)),
                        if (pageLabel.isNotEmpty)
                          InkWell(
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                            onTap: () => _openInViewer(diff.docB, pageNumber: segment.pageB ?? segment.pageA),
                            child: StatusPill(label: pageLabel, icon: Icons.open_in_new_rounded),
                          ),
                        if (segment.heading != null && segment.heading!.trim().isNotEmpty)
                          Text(
                            segment.heading!,
                            style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (segment.removedWords > 0)
                          Text('−${segment.removedWords}', style: textTheme.labelSmall!.copyWith(color: colors.destructive)),
                        if (segment.addedWords > 0)
                          Text('+${segment.addedWords}', style: textTheme.labelSmall!.copyWith(color: colors.success)),
                        if (diff.areBothPdfs && (segment.pageA != null || segment.pageB != null))
                          ShadButton.ghost(
                            size: ShadButtonSize.sm,
                            onPressed: () => unawaited(_openVisualPdfCompare(diff, initialPage: segment.pageB ?? segment.pageA)),
                            child: const Text('View page'),
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (useSideBySide) _buildSideBySideHunk(context, segment) else _buildUnifiedHunk(context, segment),
              ],
            ),
          ),
        );
    }
  }

  Widget _buildUnifiedHunk(BuildContext context, DiffHunk hunk) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final baseStyle = textTheme.bodyMedium!.copyWith(color: colors.foreground);

    return SelectableText.rich(
      key: Key('diff_hunk_unified_${hunk.hunkIndex}'),
      TextSpan(
        style: baseStyle,
        children: [
          for (final span in hunk.spans)
            switch (span.op) {
              DiffOp.equal => TextSpan(text: span.text),
              DiffOp.delete => TextSpan(
                text: span.text,
                style: baseStyle.copyWith(
                  color: colors.destructive,
                  backgroundColor: colors.destructive.withValues(alpha: 0.14),
                  decoration: TextDecoration.lineThrough,
                  decorationColor: colors.destructive,
                ),
              ),
              DiffOp.insert => TextSpan(
                text: span.text,
                style: baseStyle.copyWith(
                  color: colors.success,
                  backgroundColor: colors.success.withValues(alpha: 0.14),
                  fontWeight: FontWeight.w500,
                ),
              ),
            },
        ],
      ),
    );
  }

  Widget _buildSideBySideHunk(BuildContext context, DiffHunk hunk) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final baseStyle = textTheme.bodySmall!.copyWith(color: colors.foreground);

    return Row(
      key: Key('diff_hunk_split_${hunk.hunkIndex}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
            child: Padding(
              padding: const EdgeInsetsDirectional.all(8),
              child: SelectableText.rich(
                TextSpan(
                  style: baseStyle,
                  children: [
                    for (final span in hunk.spans)
                      if (span.op == DiffOp.equal)
                        TextSpan(text: span.text)
                      else if (span.op == DiffOp.delete)
                        TextSpan(
                          text: span.text,
                          style: baseStyle.copyWith(
                            color: colors.destructive,
                            backgroundColor: colors.destructive.withValues(alpha: 0.16),
                            decoration: TextDecoration.lineThrough,
                            decorationColor: colors.destructive,
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
            child: Padding(
              padding: const EdgeInsetsDirectional.all(8),
              child: SelectableText.rich(
                TextSpan(
                  style: baseStyle,
                  children: [
                    for (final span in hunk.spans)
                      if (span.op == DiffOp.equal)
                        TextSpan(text: span.text)
                      else if (span.op == DiffOp.insert)
                        TextSpan(
                          text: span.text,
                          style: baseStyle.copyWith(
                            color: colors.success,
                            backgroundColor: colors.success.withValues(alpha: 0.16),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  static String _formatHunkPageLabel(DiffHunk hunk) {
    if (hunk.pageA == null && hunk.pageB == null) return '';
    if (hunk.pageA == hunk.pageB) return 'Page ${hunk.pageA}';
    if (hunk.pageA != null && hunk.pageB != null) return 'Page ${hunk.pageA} → ${hunk.pageB}';
    return 'Page ${hunk.pageA ?? hunk.pageB}';
  }
}

class _ComparedFileCard extends StatelessWidget {
  const _ComparedFileCard({
    required this.slotLabel,
    required this.member,
    required this.allMembers,
    required this.excludeMemberId,
    required this.accentColor,
    required this.isBusy,
    required this.onChangeMember,
    required this.onOpen,
    required this.onExclude,
    required this.onDelete,
  });

  final String slotLabel;
  final DuplicateMember member;
  final List<DuplicateMember> allMembers;
  final String excludeMemberId;
  final Color accentColor;
  final bool isBusy;
  final ValueChanged<String> onChangeMember;
  final VoidCallback onOpen;
  final VoidCallback onExclude;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final doc = member.document;
    final alternatives = [
      for (final m in allMembers)
        if (m.document.id != excludeMemberId) m,
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: colors.border),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: accentColor, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(slotLabel, style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground)),
                ),
                if (member.isRecommendedKeep) StatusPill(label: member.keepReason ?? 'Suggested', tone: StatusPillTone.success),
              ],
            ),
            const SizedBox(height: 8),
            if (alternatives.length > 1)
              DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isExpanded: true,
                  isDense: true,
                  value: doc.id,
                  items: [
                    for (final m in alternatives)
                      DropdownMenuItem(
                        value: m.document.id,
                        child: Text(m.document.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.titleSmall),
                      ),
                  ],
                  onChanged: (next) {
                    if (next != null) onChangeMember(next);
                  },
                ),
              )
            else
              Text(
                doc.fileName,
                style: textTheme.titleSmall!.copyWith(color: colors.foreground),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            const SizedBox(height: 4),
            Text(
              '${member.folderName} · ${doc.relativePath}',
              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              '${formatByteSize(doc.fileSize)} · ${formatTimestamp(doc.lastModified)}'
              '${member.wordCount > 0 ? ' · ${member.wordCount} words' : ''}'
              '${member.pageCount != null ? ' · ${member.pageCount}p' : ''}',
              style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ShadButton.ghost(
                  size: ShadButtonSize.sm,
                  leading: const Icon(Icons.open_in_new_rounded, size: AppIconSize.inline),
                  onPressed: onOpen,
                  child: const Text('Open'),
                ),
                ShadButton.secondary(
                  size: ShadButtonSize.sm,
                  enabled: !isBusy,
                  leading: const Icon(Icons.visibility_off_rounded, size: AppIconSize.inline),
                  onPressed: onExclude,
                  child: const Text('Exclude'),
                ),
                ShadButton.destructive(
                  size: ShadButtonSize.sm,
                  enabled: !isBusy,
                  leading: const Icon(Icons.delete_forever_rounded, size: AppIconSize.inline),
                  onPressed: onDelete,
                  child: const Text('Delete'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Side-by-side rendered PDF page comparison dialog backed by FolioAgent's existing
/// [IDocumentRenderer] (`PdfiumDocumentRenderer`) so users can also spot visual
/// differences (stamps, signatures, figures, formatting) on changed pages.
class _VisualPdfPageCompareDialog extends ConsumerStatefulWidget {
  const _VisualPdfPageCompareDialog({
    required this.docA,
    required this.docB,
    required this.initialPageA,
    required this.initialPageB,
    required this.changedPages,
  });

  final IndexedDocument docA;
  final IndexedDocument docB;
  final int initialPageA;
  final int initialPageB;
  final List<int> changedPages;

  @override
  ConsumerState<_VisualPdfPageCompareDialog> createState() => _VisualPdfPageCompareDialogState();
}

class _VisualPdfPageCompareDialogState extends ConsumerState<_VisualPdfPageCompareDialog> {
  IDocumentRenderSession? _sessionA;
  IDocumentRenderSession? _sessionB;
  int _page = 1;
  int _maxPage = 1;
  ui.Image? _imageA;
  ui.Image? _imageB;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _page = widget.initialPageA > 0 ? widget.initialPageA : 1;
    unawaited(_initSessions());
  }

  @override
  void dispose() {
    _imageA?.dispose();
    _imageB?.dispose();
    unawaited(_sessionA?.dispose());
    unawaited(_sessionB?.dispose());
    super.dispose();
  }

  Future<IDocumentRenderSession> _openDoc(IndexedDocument doc) async {
    final renderer = ref.read(documentRendererProvider);
    if (doc.locator.isNativePath) {
      return renderer.openPdfFile(filePath: doc.locator.rawValue);
    }
    final fs = ref.read(fileSystemAdapterProvider);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in fs.openReadStream(doc.locator)) {
      builder.add(chunk);
    }
    return renderer.openPdfBytes(bytes: builder.takeBytes(), sourceName: doc.fileName);
  }

  Future<void> _initSessions() async {
    try {
      final sA = await _openDoc(widget.docA);
      final sB = await _openDoc(widget.docB);
      if (!mounted) {
        await sA.dispose();
        await sB.dispose();
        return;
      }
      _sessionA = sA;
      _sessionB = sB;
      final countA = sA.metadata.pageCount;
      final countB = sB.metadata.pageCount;
      _maxPage = countA > countB ? countA : countB;
      if (_maxPage < 1) _maxPage = 1;
      await _renderCurrentPage();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not render PDF pages: $e';
      });
    }
  }

  Future<void> _renderCurrentPage() async {
    final sA = _sessionA;
    final sB = _sessionB;
    if (sA == null || sB == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      ui.Image? nextA;
      ui.Image? nextB;
      if (_page <= sA.metadata.pageCount) {
        final bmpA = await sA.renderPage(_page, scale: 1.4);
        nextA = await _decodeBgra(bmpA);
      }
      if (_page <= sB.metadata.pageCount) {
        final bmpB = await sB.renderPage(_page, scale: 1.4);
        nextB = await _decodeBgra(bmpB);
      }
      if (!mounted) {
        nextA?.dispose();
        nextB?.dispose();
        return;
      }
      final prevA = _imageA;
      final prevB = _imageB;
      setState(() {
        _imageA = nextA;
        _imageB = nextB;
        _loading = false;
      });
      prevA?.dispose();
      prevB?.dispose();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not render page $_page: $e';
      });
    }
  }

  static Future<ui.Image> _decodeBgra(RenderedPageBitmap bmp) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(bmp.bgraPixels, bmp.width, bmp.height, ui.PixelFormat.bgra8888, completer.complete);
    return completer.future;
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      title: 'Visual PDF page compare · Page $_page of $_maxPage',
      maxWidth: 920,
      actions: [ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
      child: SizedBox(
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ShadButton.secondary(
                  size: ShadButtonSize.sm,
                  enabled: !_loading && _page > 1,
                  onPressed: () {
                    setState(() => _page -= 1);
                    unawaited(_renderCurrentPage());
                  },
                  child: const Text('Prev page'),
                ),
                const SizedBox(width: 8),
                ShadButton.secondary(
                  size: ShadButtonSize.sm,
                  enabled: !_loading && _page < _maxPage,
                  onPressed: () {
                    setState(() => _page += 1);
                    unawaited(_renderCurrentPage());
                  },
                  child: const Text('Next page'),
                ),
                const SizedBox(width: 12),
                if (widget.changedPages.isNotEmpty)
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          Text('Changed pages: ', style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground)),
                          for (final pNum in widget.changedPages.take(12))
                            Padding(
                              padding: const EdgeInsetsDirectional.only(end: 4),
                              child: ShadButton.ghost(
                                size: ShadButtonSize.sm,
                                onPressed: _loading
                                    ? null
                                    : () {
                                        setState(() => _page = pNum);
                                        unawaited(_renderCurrentPage());
                                      },
                                child: Text('p.$pNum'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                  : _error != null
                  ? Center(
                      child: Text(_error!, style: textTheme.bodySmall!.copyWith(color: colors.destructive)),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: _RenderedPagePane(label: 'File A: ${widget.docA.fileName}', image: _imageA),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _RenderedPagePane(label: 'File B: ${widget.docB.fileName}', image: _imageB),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RenderedPagePane extends StatelessWidget {
  const _RenderedPagePane({required this.label, required this.image});

  final String label;
  final ui.Image? image;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.secondary,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.all(8),
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.labelMedium),
          ),
          Expanded(
            child: image == null
                ? Center(
                    child: Text('Page does not exist in this copy', style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
                  )
                : InteractiveViewer(
                    minScale: 0.5,
                    maxScale: 4.0,
                    child: Center(
                      child: RawImage(image: image, fit: BoxFit.contain),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
