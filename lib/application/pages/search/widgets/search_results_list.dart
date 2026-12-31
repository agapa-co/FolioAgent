import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/pages/search/widgets/search_onboarding_view.dart';
import 'package:folio_agent/application/pages/search/widgets/search_result_group_card.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/search/search_providers.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Displays active search results (loading indicator, empty/no-matches state,
/// fallback notices, result summary header, and grouped [SearchResultGroupCard] items).
class SearchResultsList extends StatelessWidget {
  const SearchResultsList({
    super.key,
    required this.searchState,
    required this.expandedDocumentIds,
    required this.canSplitPreview,
    required this.previewDocumentId,
    required this.bottomPadding,
    required this.onOpenModels,
    required this.onClearAllFilters,
    required this.onToggleGroupExpanded,
    required this.onOpenPassage,
    required this.onPreviewPassage,
    required this.onContextMenuPassage,
  });

  static const _excerptBuilder = ExcerptBuilder();

  final SearchUiState searchState;
  final Set<String> expandedDocumentIds;
  final bool canSplitPreview;
  final String? previewDocumentId;
  final double bottomPadding;
  final VoidCallback onOpenModels;
  final VoidCallback onClearAllFilters;
  final ValueChanged<String> onToggleGroupExpanded;
  final ValueChanged<SearchHit> onOpenPassage;
  final ValueChanged<SearchHit>? onPreviewPassage;
  final void Function(Offset globalPosition, SearchHit hit) onContextMenuPassage;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (searchState.isSearching && searchState.results == null) {
      return Center(
        key: const Key('search_loading_state'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: colors.primary),
            const SizedBox(height: 12),
            Text('Searching...', style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground)),
          ],
        ),
      );
    }

    final resultSet = searchState.results;
    if (resultSet == null) {
      return const SizedBox.shrink();
    }

    final groups = resultSet.groups;
    if (groups.isEmpty) {
      return AnimatedOpacity(
        opacity: searchState.isSearching ? 0.45 : 1.0,
        duration: AppMotion.fast,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (resultSet.fallbackNotice != null)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
                child: SearchFallbackNoticeBanner(message: resultSet.fallbackNotice!, onOpenModels: onOpenModels),
              ),
            Expanded(
              child: EmptyState(
                key: const Key('search_no_results_state'),
                icon: Icons.search_off_rounded,
                title: 'No matching passages',
                subtitle: searchState.filter.hasActiveFilters
                    ? 'No results matched "${searchState.queryText.trim()}" with the active filters.'
                    : 'No indexed documents matched "${searchState.queryText.trim()}".',
                action: searchState.filter.hasActiveFilters
                    ? ShadButton.secondary(onPressed: onClearAllFilters, child: const Text('Clear filters'))
                    : null,
              ),
            ),
          ],
        ),
      );
    }

    final totalPassages = resultSet.hits.length;
    final hasNotice = resultSet.fallbackNotice != null;
    final headerCount = hasNotice ? 2 : 1;

    return AnimatedOpacity(
      opacity: searchState.isSearching ? 0.45 : 1.0,
      duration: AppMotion.fast,
      child: ListView.separated(
        padding: EdgeInsetsDirectional.fromSTEB(16, 4, 16, bottomPadding),
        itemCount: groups.length + headerCount,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          if (hasNotice && index == 0) {
            return SearchFallbackNoticeBanner(message: resultSet.fallbackNotice!, onOpenModels: onOpenModels);
          }
          final headerIndex = hasNotice ? 1 : 0;
          if (index == headerIndex) {
            final ms = resultSet.elapsed.inMilliseconds;
            final docCountLabel = '${resultSet.totalMatches} ${resultSet.totalMatches == 1 ? 'result' : 'results'}';
            final passageSuffix = totalPassages > groups.length ? ' · $totalPassages passages' : '';
            final modeSuffix = resultSet.executedMode == SearchMode.keyword
                ? ''
                : (resultSet.rerankerApplied ? ' · ${resultSet.executedMode.label} + Reranked' : ' · ${resultSet.executedMode.label}');
            return Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 4),
              child: Text(
                '$docCountLabel$passageSuffix$modeSuffix · $ms ms',
                style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            );
          }

          final group = groups[index - headerCount];
          final isExpanded = expandedDocumentIds.contains(group.documentId);
          return SearchResultGroupCard(
            group: group,
            expanded: isExpanded,
            canSplitPreview: canSplitPreview,
            isPreviewed: previewDocumentId == group.documentId,
            filenameSpans: group.matchedFilename ? _excerptBuilder.findMatchSpans(group.fileName, group.primaryHit.matchedTerms) : const [],
            onToggleExpanded: () => onToggleGroupExpanded(group.documentId),
            onOpenPassage: onOpenPassage,
            onPreviewPassage: onPreviewPassage,
            onContextMenuPassage: onContextMenuPassage,
          );
        },
      ),
    );
  }
}
