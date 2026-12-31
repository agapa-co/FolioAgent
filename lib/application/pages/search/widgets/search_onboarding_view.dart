import 'package:folio_agent/application/core/widgets/status/active_tasks_banner.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/components/file_drop_target.dart';
import 'package:folio_agent/application/core/widgets/status/live_indexing_banner.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/services/indexing/live_library_sync_service.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Shared notice banner rendered when semantic/hybrid search falls back to
/// offline keyword retrieval because no local embedding model is active.
class SearchFallbackNoticeBanner extends StatelessWidget {
  const SearchFallbackNoticeBanner({super.key, required this.message, required this.onOpenModels});

  final String message;
  final VoidCallback onOpenModels;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return DecoratedBox(
      key: const Key('search_fallback_notice'),
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.lg)),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(12),
        child: Row(
          children: [
            Icon(Icons.info_outline_rounded, size: AppIconSize.control, color: colors.warning),
            const SizedBox(width: 12),
            Expanded(
              child: Text(message, style: textTheme.bodySmall!.copyWith(color: colors.foreground)),
            ),
            const SizedBox(width: 8),
            ShadButton.secondary(
              key: const Key('search_fallback_models_button'),
              size: ShadButtonSize.sm,
              onPressed: onOpenModels,
              child: const Text('Models'),
            ),
          ],
        ),
      ),
    );
  }
}

/// First-run onboarding view shown on [SearchScreen] before any folders have been added.
class SearchOnboardingView extends StatelessWidget {
  const SearchOnboardingView({
    super.key,
    required this.isPickingFolder,
    required this.bottomPadding,
    required this.onAddFirstFolder,
    required this.onPathsDropped,
  });

  final bool isPickingFolder;
  final double bottomPadding;
  final VoidCallback onAddFirstFolder;
  final Future<void> Function(List<String> paths) onPathsDropped;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return FileDropTarget(
      onPathsDropped: onPathsDropped,
      overlayTitle: 'Drop folders to add to library',
      overlaySubtitle: 'Dropped folders are scanned and indexed locally on your device.',
      overlayIcon: Icons.create_new_folder_rounded,
      child: Scaffold(
        backgroundColor: colors.ground,
        appBar: AppBar(
          backgroundColor: colors.ground,
          title: Text('Search', style: textTheme.titleLarge),
        ),
        body: CenteredPageBody(
          child: Padding(
            padding: EdgeInsetsDirectional.only(bottom: bottomPadding),
            child: EmptyState(
              key: const Key('search_empty_state'),
              icon: Icons.create_new_folder_rounded,
              title: 'Add your first folder',
              subtitle:
                  'Select local folders to index and search PDF, DOCX, XLSX, PPTX, EPUB, source code (C#, Rust, Dart, TS, Python, ...), images (offline OCR), TXT, Markdown, and CSV files. Everything stays on your device.',
              action: ShadButton(
                key: const Key('search_add_first_folder_button'),
                enabled: !isPickingFolder,
                leading: const Icon(Icons.add_rounded, size: AppIconSize.control),
                onPressed: onAddFirstFolder,
                child: const Text('Add folder'),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Idle search view shown when folders exist but no active query has been entered:
/// surfaces embedding fallback hints, live indexing / background task banners,
/// recent search history, or the ready prompt.
class SearchIdleHistoryView extends StatelessWidget {
  const SearchIdleHistoryView({
    super.key,
    required this.stats,
    required this.searchMode,
    required this.hasEmbeddingModel,
    required this.showIndexingBanner,
    required this.history,
    this.savedSearches = const [],
    required this.bottomPadding,
    required this.onOpenModels,
    required this.onOpenLibrary,
    required this.onRunRecentQuery,
    required this.onDeleteHistoryEntry,
    required this.onClearHistory,
    this.onRunSavedSearch,
    this.onDeleteSavedSearch,
  });

  final LibraryStats stats;
  final SearchMode searchMode;
  final bool hasEmbeddingModel;
  final bool showIndexingBanner;
  final List<SearchHistoryEntry> history;
  final List<SavedSearch> savedSearches;
  final double bottomPadding;
  final VoidCallback onOpenModels;
  final VoidCallback onOpenLibrary;
  final ValueChanged<String> onRunRecentQuery;
  final ValueChanged<String> onDeleteHistoryEntry;
  final VoidCallback onClearHistory;
  final ValueChanged<SavedSearch>? onRunSavedSearch;
  final ValueChanged<String>? onDeleteSavedSearch;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return ListView(
      padding: EdgeInsetsDirectional.only(top: 4, bottom: bottomPadding),
      children: [
        if (searchMode != SearchMode.keyword && !hasEmbeddingModel)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
            child: SearchFallbackNoticeBanner(
              message:
                  'No local embedding model is active yet. Offline keyword search remains ready — install an ONNX embedding model in Local Models to unlock ${searchMode.label.toLowerCase()} retrieval.',
              onOpenModels: onOpenModels,
            ),
          ),
        if (showIndexingBanner)
          LiveIndexingBanner(padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12), onOpenLibrary: onOpenLibrary),
        ActiveBackgroundTasksBanner(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
          excludedTaskIds: showIndexingBanner ? const {LiveLibrarySyncService.indexingForegroundTaskId} : const {},
        ),
        if (savedSearches.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(20, 4, 16, 8),
            child: Text('Saved searches', style: textTheme.titleSmall!.copyWith(color: colors.mutedForeground)),
          ),
          SettingsSection(
            children: [
              for (final saved in savedSearches)
                SettingsTile(
                  key: Key('search_saved_${saved.id}'),
                  icon: Icons.bookmark_rounded,
                  title: saved.name,
                  subtitle: saved.rawQuery.isNotEmpty ? '${saved.rawQuery} · ${saved.mode.label}' : '${saved.mode.label} filter',
                  trailing: onDeleteSavedSearch == null
                      ? null
                      : IconButton(
                          tooltip: 'Remove saved search',
                          icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                          onPressed: () => onDeleteSavedSearch!(saved.id),
                        ),
                  showChevron: false,
                  onTap: onRunSavedSearch == null ? null : () => onRunSavedSearch!(saved),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (history.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(20, 4, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text('Recent searches', style: textTheme.titleSmall!.copyWith(color: colors.mutedForeground)),
                ),
                ShadButton.ghost(
                  key: const Key('search_clear_history_button'),
                  size: ShadButtonSize.sm,
                  onPressed: onClearHistory,
                  child: const Text('Clear all'),
                ),
              ],
            ),
          ),
          SettingsSection(
            children: [
              for (final entry in history)
                SettingsTile(
                  key: Key('search_history_${entry.id}'),
                  icon: Icons.history_rounded,
                  title: entry.query,
                  trailing: IconButton(
                    tooltip: 'Remove from history',
                    icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                    onPressed: () => onDeleteHistoryEntry(entry.id),
                  ),
                  showChevron: false,
                  onTap: () => onRunRecentQuery(entry.query),
                ),
            ],
          ),
        ] else if (savedSearches.isEmpty)
          EmptyState(
            key: const Key('search_ready_state'),
            icon: Icons.manage_search_rounded,
            title: 'Search your local library',
            subtitle:
                'Try keywords, "exact phrases", type:cs, folder:docs, after:2026-01-01, or filenames across ${stats.indexedDocuments} indexed ${stats.indexedDocuments == 1 ? 'document' : 'documents'}.',
          ),
      ],
    );
  }
}
