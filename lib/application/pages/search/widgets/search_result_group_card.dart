import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/components/highlighted_text.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/library/documents_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Grouped search result card displaying a document's primary matching passage,
/// metadata badges, live source-availability indicator, and expandable
/// additional passages within the same document.
class SearchResultGroupCard extends ConsumerWidget {
  const SearchResultGroupCard({
    super.key,
    required this.group,
    required this.expanded,
    required this.canSplitPreview,
    required this.isPreviewed,
    required this.filenameSpans,
    required this.onToggleExpanded,
    required this.onOpenPassage,
    required this.onPreviewPassage,
    required this.onContextMenuPassage,
  });

  final SearchDocumentGroup group;
  final bool expanded;
  final bool canSplitPreview;
  final bool isPreviewed;
  final List<HighlightSpan> filenameSpans;
  final VoidCallback onToggleExpanded;
  final ValueChanged<SearchHit> onOpenPassage;
  final ValueChanged<SearchHit>? onPreviewPassage;
  final void Function(Offset globalPosition, SearchHit hit) onContextMenuPassage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final availabilityAsync = ref.watch(documentAvailabilityProvider(group.locator));
    final primary = group.primaryHit;
    final extraPassages = group.additionalPassages;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: (details) => onContextMenuPassage(details.globalPosition, primary),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          border: isPreviewed ? Border.all(color: colors.ring, width: 2) : null,
        ),
        child: Material(
          key: Key('search_group_${group.documentId}'),
          color: colors.card,
          borderRadius: BorderRadius.circular(AppRadii.xl),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                key: Key('search_hit_${primary.documentId}_${primary.chunkId ?? 'file'}'),
                onTap: () => onOpenPassage(primary),
                child: Padding(
                  padding: const EdgeInsetsDirectional.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Icon(iconForDocumentFormat(group.fileName, group.mimeType), size: AppIconSize.control, color: colors.foreground),
                          const SizedBox(width: 8),
                          Expanded(
                            child: HighlightedText(
                              text: group.fileName,
                              spans: filenameSpans,
                              style: textTheme.titleSmall!.copyWith(color: colors.foreground),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          StatusPill(label: formatFileTypeBadge(group.fileName, group.mimeType)),
                          const SizedBox(width: 4),
                          _CompactAvailabilityIndicator(availabilityAsync: availabilityAsync),
                          if (canSplitPreview && onPreviewPassage != null)
                            IconButton(
                              key: Key('search_preview_hit_${group.documentId}'),
                              tooltip: 'Preview in split pane',
                              icon: Icon(Icons.vertical_split_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                              onPressed: () => onPreviewPassage!(primary),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.folder_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                              const SizedBox(width: 4),
                              Text(group.folderName, style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground)),
                            ],
                          ),
                          if (primary.heading != null && primary.heading!.isNotEmpty)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.tag_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                                const SizedBox(width: 4),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 220),
                                  child: Text(
                                    primary.heading!,
                                    style: textTheme.labelMedium!.copyWith(color: colors.foreground),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          StatusPill(label: primary.anchor.displayLabel, icon: Icons.my_location_rounded),
                          if (primary.matchOrigin != SearchMatchOrigin.keyword)
                            StatusPill(
                              label: primary.matchOrigin.badgeLabel,
                              icon: primary.reranked ? Icons.auto_awesome_rounded : Icons.hub_rounded,
                              tone: primary.reranked ? StatusPillTone.success : StatusPillTone.neutral,
                            ),
                          Text(
                            formatTimestamp(group.lastModified),
                            style: textTheme.labelMedium!.copyWith(
                              color: colors.mutedForeground,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                      if (primary.excerpt.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        HighlightedText(
                          text: primary.excerpt,
                          spans: primary.highlightSpans,
                          style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (extraPassages.isNotEmpty) ...[
                if (expanded)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 8,
                      children: [
                        for (final passage in extraPassages)
                          _AdditionalPassageTile(
                            passage: passage,
                            onTap: () => onOpenPassage(passage),
                            onSecondaryTapDown: (details) => onContextMenuPassage(details.globalPosition, passage),
                          ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 12),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ShadButton.ghost(
                      key: Key('search_group_expand_${group.documentId}'),
                      size: ShadButtonSize.sm,
                      leading: Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: AppIconSize.control),
                      onPressed: onToggleExpanded,
                      child: Text(
                        expanded
                            ? 'Hide ${extraPassages.length} ${extraPassages.length == 1 ? 'additional passage' : 'additional passages'}'
                            : '+${extraPassages.length} more ${extraPassages.length == 1 ? 'passage' : 'passages'} in this document',
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AdditionalPassageTile extends StatelessWidget {
  const _AdditionalPassageTile({required this.passage, required this.onTap, required this.onSecondaryTapDown});

  final SearchHit passage;
  final VoidCallback onTap;
  final GestureTapDownCallback onSecondaryTapDown;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: onSecondaryTapDown,
      child: Material(
        key: Key('search_hit_${passage.documentId}_${passage.chunkId ?? 'extra'}'),
        color: colors.secondary,
        borderRadius: BorderRadius.circular(AppRadii.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsetsDirectional.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusPill(label: passage.anchor.displayLabel, icon: Icons.my_location_rounded),
                    if (passage.heading != null && passage.heading!.isNotEmpty)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 260),
                        child: Text(
                          passage.heading!,
                          style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
                if (passage.excerpt.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  HighlightedText(
                    text: passage.excerpt,
                    spans: passage.highlightSpans,
                    style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactAvailabilityIndicator extends StatelessWidget {
  const _CompactAvailabilityIndicator({required this.availabilityAsync});

  final AsyncValue<FileAvailabilityStatus> availabilityAsync;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    return availabilityAsync.when(
      loading: () =>
          Icon(Icons.schedule_rounded, size: AppIconSize.inline, color: colors.mutedForeground, semanticLabel: 'Checking source file'),
      error: (_, _) => Tooltip(
        message: 'Could not verify source file',
        child: Icon(Icons.warning_amber_rounded, size: AppIconSize.inline, color: colors.warning),
      ),
      data: (status) => switch (status) {
        FileAvailabilityStatus.accessible => Tooltip(
          message: 'Original file accessible',
          child: Icon(Icons.check_circle_rounded, size: AppIconSize.inline, color: colors.success),
        ),
        FileAvailabilityStatus.missing => Tooltip(
          message: 'Original file missing',
          child: Icon(Icons.error_outline_rounded, size: AppIconSize.inline, color: colors.destructive),
        ),
        FileAvailabilityStatus.permissionRevoked => Tooltip(
          message: 'Permission revoked',
          child: Icon(Icons.lock_rounded, size: AppIconSize.inline, color: colors.destructive),
        ),
        FileAvailabilityStatus.error => Tooltip(
          message: 'Source access error',
          child: Icon(Icons.warning_amber_rounded, size: AppIconSize.inline, color: colors.warning),
        ),
      },
    );
  }
}
