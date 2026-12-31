import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/overlays/context_menu.dart';
import 'package:folio_agent/application/core/widgets/layout/dock.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/components/file_drop_target.dart';
import 'package:folio_agent/application/core/widgets/status/live_indexing_banner.dart';
import 'package:folio_agent/application/core/widgets/status/power_guard.dart';
import 'package:folio_agent/application/core/widgets/layout/split_pane_layout.dart';
import 'package:folio_agent/application/pages/search/widgets/search_filter_bar.dart';
import 'package:folio_agent/application/pages/search/widgets/search_onboarding_view.dart';
import 'package:folio_agent/application/pages/search/widgets/search_results_list.dart';
import 'package:folio_agent/application/pages/viewer/document_viewer_screen.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/folders_notifier.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/search/search_providers.dart';
import 'package:folio_agent/services/indexing/indexing_pipeline.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Landing & Search Screen: clean search input + compact single filter row
/// (Mode + Filters popover/sheet), active indexing banner when needed,
/// recent searches, first-run folder onboarding, grouped passages, and
/// desktop split-pane document preview.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _queryController = TextEditingController();
  final _queryFocusNode = FocusNode();
  final _expandedDocumentIds = <String>{};

  bool _splitPreviewEnabled = false;
  DocumentNavigationTarget? _previewTarget;
  int _handledFocusRequestSeq = 0;

  @override
  void initState() {
    super.initState();
    _handledFocusRequestSeq = ref.read(searchFocusRequestProvider);
    final initial = ref.read(searchControllerProvider).queryText;
    if (initial.isNotEmpty) {
      _queryController.text = initial;
    }
  }

  @override
  void dispose() {
    _queryController.dispose();
    _queryFocusNode.dispose();
    super.dispose();
  }

  Future<void> _addFirstFolder() async {
    try {
      final results = await ref.read(foldersControllerProvider.notifier).pickAndAddFolders();
      if (results.isEmpty) return;
      final totalFiles = results.fold<int>(0, (sum, r) => sum + r.discoveredFiles);
      final label = results.length == 1 ? '"${results.first.folder.displayName}"' : '${results.length} folders';
      showAppToast('Added $label ($totalFiles files discovered)', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e, st) {
      Log.e('Failed to add folder from search screen', error: e, stackTrace: st);
      showAppToast('Could not add folder: $e', type: ToastificationType.error);
    }
  }

  Future<void> _scanAndIndexAll({bool bypassPowerGuard = false}) async {
    try {
      final jobs = await ref.read(indexingControllerProvider.notifier).indexAllEnabledFolders(bypassPowerGuard: bypassPowerGuard);
      if (!mounted) return;
      final ranNewWork = jobs.any((j) => !j.id.startsWith('noop_'));
      if (!ranNewWork && jobs.isNotEmpty) {
        showAppToast('Library is up to date', type: ToastificationType.success);
      }
    } on PowerConstraintException catch (e) {
      if (!mounted) return;
      if (await showPowerOverrideDialog(context, e)) {
        await _scanAndIndexAll(bypassPowerGuard: true);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e, st) {
      Log.e('Failed to scan and index from search screen', error: e, stackTrace: st);
      showAppToast('Could not scan and index: $e', type: ToastificationType.error);
    }
  }

  Future<void> _handleDroppedPaths(List<String> paths) async {
    try {
      final results = await ref.read(foldersControllerProvider.notifier).addFoldersFromPaths(paths);
      if (results.isEmpty) {
        showAppToast('Drop folders to add them to your FolioAgent library.', type: ToastificationType.warning);
        return;
      }
      final totalFiles = results.fold<int>(0, (sum, r) => sum + r.discoveredFiles);
      final label = results.length == 1 ? '"${results.first.folder.displayName}"' : '${results.length} folders';
      showAppToast('Added $label ($totalFiles files discovered)', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  void _runRecentQuery(String query) {
    _queryController.text = query;
    _queryController.selection = TextSelection.collapsed(offset: query.length);
    setState(_expandedDocumentIds.clear);
    unawaited(ref.read(searchControllerProvider.notifier).submitSearch(query));
  }

  void _openSearchHit(SearchHit hit, String rawQuery, {bool forceFullScreen = false}) {
    final target = DocumentNavigationTarget.fromSearchHit(hit, rawQuery: rawQuery);
    if (!forceFullScreen && _splitPreviewEnabled && MediaQuery.sizeOf(context).width >= 960) {
      setState(() => _previewTarget = target);
      return;
    }
    unawaited(context.push('/viewer/${Uri.encodeComponent(hit.documentId)}', extra: target));
  }

  void _previewHitInSplitPane(SearchHit hit, String rawQuery) {
    final target = DocumentNavigationTarget.fromSearchHit(hit, rawQuery: rawQuery);
    setState(() {
      _splitPreviewEnabled = true;
      _previewTarget = target;
    });
  }

  void _openEmbeddingModels() {
    ref.read(modelManagerControllerProvider.notifier).selectRoleTab(ModelRole.embedding);
    context.go('/settings/models');
  }

  Future<void> _showHitContextMenu(Offset globalPosition, SearchHit hit, String rawQuery) async {
    final canSplit = MediaQuery.sizeOf(context).width >= 960;
    final opener = ref.read(documentOpenerProvider);
    final action = await showInkContextMenu<String>(
      context,
      globalPosition: globalPosition,
      actions: [
        const InkContextMenuAction(value: 'open', label: 'Open at match', icon: Icons.visibility_rounded),
        if (canSplit) const InkContextMenuAction(value: 'preview', label: 'Preview in split pane', icon: Icons.vertical_split_rounded),
        if (opener.supportsRevealInExplorer)
          const InkContextMenuAction(value: 'open_in_explorer', label: 'Open in explorer', icon: Icons.folder_open_rounded),
        if (hit.excerpt.isNotEmpty)
          const InkContextMenuAction(value: 'copy_excerpt', label: 'Copy matching excerpt', icon: Icons.content_copy_rounded),
        const InkContextMenuAction(value: 'copy_path', label: 'Copy file path', icon: Icons.link_rounded),
        const InkContextMenuAction(value: 'open_external', label: 'Open externally', icon: Icons.open_in_new_rounded),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'open':
        _openSearchHit(hit, rawQuery, forceFullScreen: true);
      case 'preview':
        _previewHitInSplitPane(hit, rawQuery);
      case 'open_in_explorer':
        try {
          await opener.revealInExplorer(hit.locator);
        } on UserFacingException catch (e) {
          showAppToast(e.message, type: ToastificationType.error);
        }
      case 'copy_excerpt':
        await Clipboard.setData(ClipboardData(text: hit.excerpt));
        showAppToast('Copied matching excerpt');
      case 'copy_path':
        await Clipboard.setData(ClipboardData(text: hit.locator.displayPath));
        showAppToast('Copied file path');
      case 'open_external':
        try {
          await opener.openExternally(hit.locator, mimeType: hit.mimeType);
        } on UserFacingException catch (e) {
          showAppToast(e.message, type: ToastificationType.error);
        }
    }
  }

  void _toggleGroupExpanded(String documentId) {
    setState(() {
      if (!_expandedDocumentIds.add(documentId)) {
        _expandedDocumentIds.remove(documentId);
      }
    });
  }

  Future<void> _openFiltersDialog(List<IndexedFolder> folders, SearchFilter currentFilter) async {
    final relPathsByFolder = await ref.read(folioDatabaseProvider).chunksDao.getRelativePathsByEnabledFolder();
    if (!mounted) return;
    final updated = await showSearchFiltersDialog(
      context,
      folders: folders,
      relativePathsByFolder: relPathsByFolder,
      initialFilter: currentFilter,
    );
    if (updated == null || !mounted) return;
    await ref.read(searchControllerProvider.notifier).applyFilter(updated);
  }

  Future<void> _promptSaveSearch(SearchUiState searchState) async {
    final defaultName = searchState.queryText.trim().isNotEmpty ? searchState.queryText.trim() : 'Filtered Search';
    final nameController = TextEditingController(text: defaultName);
    final confirmedName = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final dialogColors = ShadTheme.of(dialogContext).colorScheme;
        final dialogText = Theme.of(dialogContext).textTheme;
        return AppDialog(
          key: const Key('save_search_dialog'),
          title: 'Save search',
          actions: [
            ShadButton.ghost(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
            ShadButton(
              key: const Key('save_search_confirm_button'),
              onPressed: () => Navigator.of(dialogContext).pop(nameController.text.trim()),
              child: const Text('Save'),
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Pin this query and active filters for one-tap access from Search and the Command Palette.',
                style: dialogText.bodySmall!.copyWith(color: dialogColors.mutedForeground),
              ),
              const SizedBox(height: 12),
              ShadInput(
                key: const Key('save_search_name_input'),
                controller: nameController,
                autofocus: true,
                placeholder: const Text('Saved search name'),
                onSubmitted: (v) => Navigator.of(dialogContext).pop(v.trim()),
              ),
            ],
          ),
        );
      },
    );
    nameController.dispose();
    if (confirmedName == null || !mounted) return;
    final saved = await ref.read(searchControllerProvider.notifier).saveCurrentSearch(confirmedName);
    showAppToast('Saved "${saved.name}"', type: ToastificationType.success);
  }

  void _runSavedSearch(SavedSearch saved) {
    _queryController.text = saved.rawQuery;
    _queryController.selection = TextSelection.collapsed(offset: saved.rawQuery.length);
    setState(_expandedDocumentIds.clear);
    unawaited(ref.read(searchControllerProvider.notifier).applySavedSearch(saved));
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final statsAsync = ref.watch(libraryStatsProvider);
    final stats = statsAsync.asData?.value ?? const LibraryStats();
    final isStatsLoading = statsAsync.isLoading && !statsAsync.hasValue;
    final folders = ref.watch(enrichedFoldersProvider).asData?.value ?? const <IndexedFolder>[];
    final controllerState = ref.watch(foldersControllerProvider);
    final searchState = ref.watch(searchControllerProvider);
    final history = ref.watch(searchHistoryStreamProvider).asData?.value ?? const <SearchHistoryEntry>[];
    final savedSearches = ref.watch(savedSearchesStreamProvider).asData?.value ?? const <SavedSearch>[];
    final activeEmbeddingModel = ref.watch(activeEmbeddingModelProvider).asData?.value;
    final snapshot = ref.watch(indexingSnapshotProvider).asData?.value ?? IndexingPipelineSnapshot(updatedAt: DateTime.now().toUtc());
    final focusSeq = ref.watch(searchFocusRequestProvider);
    final bottomPadding = context.isExpanded ? 32.0 : Dock.listBottomPadding(context);
    final canSplitPreview = MediaQuery.sizeOf(context).width >= 960;

    if (focusSeq != _handledFocusRequestSeq) {
      _handledFocusRequestSeq = focusSeq;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _queryFocusNode.requestFocus();
      });
    }
    // Keep text field synchronized when a saved search is triggered from the Command Palette.
    if (!_queryFocusNode.hasFocus && _queryController.text != searchState.queryText) {
      _queryController.text = searchState.queryText;
      _queryController.selection = TextSelection.collapsed(offset: searchState.queryText.length);
    }

    if (!isStatsLoading && stats.totalFolders == 0) {
      return SearchOnboardingView(
        isPickingFolder: controllerState.isPickingFolder,
        bottomPadding: bottomPadding,
        onAddFirstFolder: () => unawaited(_addFirstFolder()),
        onPathsDropped: _handleDroppedPaths,
      );
    }

    final showSplitPane = canSplitPreview && _splitPreviewEnabled && _previewTarget != null;
    final showIndexingBanner = !isStatsLoading && LiveIndexingBanner.shouldShow(snapshot, stats);

    final Widget resultsArea;
    if (searchState.errorMessage != null) {
      resultsArea = EmptyState(icon: Icons.error_outline_rounded, title: 'Search unavailable', subtitle: searchState.errorMessage!);
    } else if (!searchState.hasQuery) {
      resultsArea = SearchIdleHistoryView(
        stats: stats,
        searchMode: searchState.mode,
        hasEmbeddingModel: activeEmbeddingModel != null,
        showIndexingBanner: showIndexingBanner,
        history: history,
        savedSearches: savedSearches,
        bottomPadding: bottomPadding,
        onOpenModels: _openEmbeddingModels,
        onOpenLibrary: () => context.go('/library'),
        onRunRecentQuery: _runRecentQuery,
        onDeleteHistoryEntry: (id) => unawaited(ref.read(searchControllerProvider.notifier).deleteHistoryEntry(id)),
        onClearHistory: () => unawaited(ref.read(searchControllerProvider.notifier).clearHistory()),
        onRunSavedSearch: _runSavedSearch,
        onDeleteSavedSearch: (id) => unawaited(ref.read(searchControllerProvider.notifier).deleteSavedSearch(id)),
      );
    } else {
      resultsArea = SearchResultsList(
        searchState: searchState,
        expandedDocumentIds: _expandedDocumentIds,
        canSplitPreview: canSplitPreview,
        previewDocumentId: _previewTarget?.documentId,
        bottomPadding: bottomPadding,
        onOpenModels: _openEmbeddingModels,
        onClearAllFilters: () => unawaited(ref.read(searchControllerProvider.notifier).clearAllFilters()),
        onToggleGroupExpanded: _toggleGroupExpanded,
        onOpenPassage: (hit) => _openSearchHit(hit, searchState.queryText),
        onPreviewPassage: canSplitPreview ? (hit) => _previewHitInSplitPane(hit, searchState.queryText) : null,
        onContextMenuPassage: (pos, hit) => unawaited(_showHitContextMenu(pos, hit, searchState.queryText)),
      );
    }

    final searchPaneContent = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SearchFilterBar(
          queryController: _queryController,
          queryFocusNode: _queryFocusNode,
          searchState: searchState,
          folders: folders,
          onQueryChanged: (value) => ref.read(searchControllerProvider.notifier).onQueryChanged(value),
          onQuerySubmitted: (value) {
            final submitted = value.isNotEmpty ? value : _queryController.text;
            setState(_expandedDocumentIds.clear);
            unawaited(ref.read(searchControllerProvider.notifier).submitSearch(submitted));
          },
          onClearQuery: () {
            _queryController.clear();
            setState(_expandedDocumentIds.clear);
            ref.read(searchControllerProvider.notifier).clearQuery();
          },
          onModeSelected: (mode) => unawaited(ref.read(searchControllerProvider.notifier).setSearchMode(mode)),
          onOpenFiltersDialog: () => unawaited(_openFiltersDialog(folders, searchState.filter)),
          onResetAllFilters: () => unawaited(ref.read(searchControllerProvider.notifier).clearAllFilters()),
          onClearFolderFilters: () => unawaited(ref.read(searchControllerProvider.notifier).clearFolderFilters()),
          onRemoveFileType: (ext) => unawaited(ref.read(searchControllerProvider.notifier).toggleFileTypeFilter(ext)),
          onResetSortOrder: () => unawaited(ref.read(searchControllerProvider.notifier).setSortOrder(SearchSortOrder.relevance)),
          onClearDateFilters: () => unawaited(ref.read(searchControllerProvider.notifier).clearDateFilters()),
          onClearSizeFilters: () => unawaited(ref.read(searchControllerProvider.notifier).clearSizeFilters()),
          onSaveSearch: () => unawaited(_promptSaveSearch(searchState)),
        ),
        Expanded(child: resultsArea),
      ],
    );

    return FileDropTarget(
      onPathsDropped: _handleDroppedPaths,
      overlayTitle: 'Drop folders to add to library',
      overlaySubtitle: 'Dropped folders are scanned and indexed locally on your device.',
      overlayIcon: Icons.create_new_folder_rounded,
      child: DocumentFindShortcutScope(
        onFind: () => _queryFocusNode.requestFocus(),
        onEscape: () {
          if (_previewTarget != null) {
            setState(() => _previewTarget = null);
            return true;
          }
          if (searchState.queryText.isNotEmpty) {
            _queryController.clear();
            setState(_expandedDocumentIds.clear);
            ref.read(searchControllerProvider.notifier).clearQuery();
            return true;
          }
          return false;
        },
        child: Scaffold(
          backgroundColor: colors.ground,
          appBar: AppBar(
            backgroundColor: colors.ground,
            title: Text('Search', style: textTheme.titleLarge),
            actions: [
              if (context.isExpanded)
                Padding(
                  padding: EdgeInsetsDirectional.only(end: canSplitPreview ? 8 : 16),
                  child: ShadButton.secondary(
                    key: const Key('search_scan_and_index_button'),
                    size: ShadButtonSize.sm,
                    enabled: !snapshot.isAnyRunning,
                    leading: snapshot.isAnyRunning
                        ? SizedBox(
                            width: AppIconSize.inline,
                            height: AppIconSize.inline,
                            child: CircularProgressIndicator(strokeWidth: 2, color: colors.foreground),
                          )
                        : const Icon(Icons.sync_rounded, size: AppIconSize.control),
                    onPressed: () => unawaited(_scanAndIndexAll()),
                    child: Text(snapshot.isAnyRunning ? 'Indexing...' : 'Refresh Index'),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: IconButton(
                    key: const Key('search_scan_and_index_button'),
                    tooltip: snapshot.isAnyRunning ? 'Indexing library...' : 'Scan & index folders',
                    onPressed: snapshot.isAnyRunning ? null : () => unawaited(_scanAndIndexAll()),
                    icon: snapshot.isAnyRunning
                        ? SizedBox(
                            width: AppIconSize.control,
                            height: AppIconSize.control,
                            child: CircularProgressIndicator(strokeWidth: 2, color: colors.primary),
                          )
                        : Icon(Icons.sync_rounded, color: colors.foreground),
                  ),
                ),
              if (canSplitPreview)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 12),
                  child: IconButton(
                    key: const Key('search_toggle_split_preview'),
                    tooltip: _splitPreviewEnabled ? 'Disable split preview' : 'Enable live document split preview',
                    icon: Icon(Icons.vertical_split_rounded, color: _splitPreviewEnabled ? colors.primary : colors.mutedForeground),
                    onPressed: () {
                      setState(() {
                        _splitPreviewEnabled = !_splitPreviewEnabled;
                        if (!_splitPreviewEnabled) {
                          _previewTarget = null;
                        } else if (_previewTarget == null && (searchState.results?.groups.isNotEmpty ?? false)) {
                          _previewTarget = DocumentNavigationTarget.fromSearchHit(
                            searchState.results!.groups.first.primaryHit,
                            rawQuery: searchState.queryText,
                          );
                        }
                      });
                    },
                  ),
                ),
            ],
          ),
          body: showSplitPane
              ? SplitPaneLayout(
                  splitterKey: const Key('search_split_pane_handle'),
                  masterWidth: 440,
                  minMasterWidth: 320,
                  maxMasterWidth: 640,
                  minDetailWidth: 360,
                  masterBackgroundColor: colors.ground,
                  detailBackgroundColor: colors.background,
                  master: searchPaneContent,
                  detail: DocumentViewerScreen(
                    key: ValueKey(
                      'search_preview_${_previewTarget!.documentId}_${_previewTarget!.pageNumber}_${_previewTarget!.startOffset}',
                    ),
                    documentId: _previewTarget!.documentId,
                    initialTarget: _previewTarget,
                    embedded: true,
                    onCloseEmbedded: () => setState(() => _previewTarget = null),
                    onExpandEmbedded: () {
                      final target = _previewTarget!;
                      unawaited(context.push('/viewer/${Uri.encodeComponent(target.documentId)}', extra: target));
                    },
                  ),
                )
              : CenteredPageBody(child: searchPaneContent),
        ),
      ),
    );
  }
}
