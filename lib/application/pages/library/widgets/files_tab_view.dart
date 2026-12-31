import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/status/app_skeleton.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/components/horizontal_pill_strip.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/library/widgets/batch_actions_bar.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/providers/library/documents_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Files tab inside [LibraryScreen]: filename search input, folder/status filter
/// strip, optional multi-select [BatchActionsBar], and virtualized document list.
class FilesTabView extends StatelessWidget {
  const FilesTabView({
    super.key,
    required this.tabSwitcher,
    required this.pinnedBanners,
    required this.searchController,
    required this.filterFocusNode,
    required this.scrollController,
    required this.hasSearchText,
    required this.filter,
    required this.isFoldersLoading,
    required this.folders,
    required this.folderNamesById,
    required this.docsAsync,
    required this.docsList,
    required this.totalMatchingDocs,
    required this.stats,
    required this.isPickingFolder,
    required this.reindexingDocumentIds,
    required this.inspectedDocId,
    required this.multiSelectMode,
    required this.selectedDocIds,
    required this.selectedDocs,
    required this.batchBusy,
    required this.bottomPadding,
    required this.onSearchChanged,
    required this.onClearSearchQuery,
    required this.onClearAllFilters,
    required this.onSelectFolder,
    required this.onSelectStatusFilter,
    required this.onAddFolders,
    required this.onLoadMore,
    required this.onToggleSelectAll,
    required this.onBatchReindex,
    required this.onBatchCompareWithAi,
    this.onBatchTagAndCollect,
    required this.onBatchExclude,
    required this.onOpenDocument,
    required this.onToggleDocSelected,
    required this.onShowDocContextMenu,
    required this.onRetryIndex,
  });

  final Widget tabSwitcher;
  final Widget pinnedBanners;
  final TextEditingController searchController;
  final FocusNode filterFocusNode;
  final ScrollController scrollController;
  final bool hasSearchText;
  final DocumentFilterState filter;
  final bool isFoldersLoading;
  final List<IndexedFolder> folders;
  final Map<String, String> folderNamesById;
  final AsyncValue<List<IndexedDocument>> docsAsync;
  final List<IndexedDocument> docsList;
  final int totalMatchingDocs;
  final LibraryStats stats;
  final bool isPickingFolder;
  final Set<String> reindexingDocumentIds;
  final String? inspectedDocId;
  final bool multiSelectMode;
  final Set<String> selectedDocIds;
  final List<IndexedDocument> selectedDocs;
  final bool batchBusy;
  final double bottomPadding;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearchQuery;
  final VoidCallback onClearAllFilters;
  final ValueChanged<String?> onSelectFolder;
  final ValueChanged<ExtractionStatus?> onSelectStatusFilter;
  final VoidCallback onAddFolders;
  final void Function(int loadedCount, int totalCount) onLoadMore;
  final VoidCallback onToggleSelectAll;
  final VoidCallback onBatchReindex;
  final VoidCallback onBatchCompareWithAi;
  final VoidCallback? onBatchTagAndCollect;
  final VoidCallback onBatchExclude;
  final void Function(IndexedDocument doc, String folderName) onOpenDocument;
  final ValueChanged<String> onToggleDocSelected;
  final void Function(Offset globalPosition, IndexedDocument doc, String folderName) onShowDocContextMenu;
  final ValueChanged<IndexedDocument> onRetryIndex;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    Widget buildFilesListArea() {
      if (isFoldersLoading || (docsAsync.isLoading && !docsAsync.hasValue)) {
        return ListView(
          key: const Key('documents_loading_skeleton'),
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 8),
          children: [
            DecoratedBox(
              decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
              child: const Column(children: [AppSkeleton.row(), AppSkeleton.row(), AppSkeleton.row(), AppSkeleton.row()]),
            ),
          ],
        );
      }
      if (docsAsync.hasError && !docsAsync.hasValue) {
        return EmptyState(icon: Icons.error_outline_rounded, title: 'Could not load documents', subtitle: docsAsync.error.toString());
      }
      if (folders.isEmpty) {
        return EmptyState(
          key: const Key('documents_no_folders_state'),
          icon: Icons.create_new_folder_rounded,
          title: 'No indexed folders yet',
          subtitle: 'Add a folder (or drop one here on desktop) to discover and index local documents.',
          action: ShadButton(
            enabled: !isPickingFolder,
            leading: const Icon(Icons.add_rounded, size: AppIconSize.control),
            onPressed: onAddFolders,
            child: const Text('Add folder'),
          ),
        );
      }
      if (docsList.isEmpty) {
        return EmptyState(
          key: const Key('documents_empty_state'),
          icon: Icons.description_rounded,
          title: filter.hasActiveFilters ? 'No matching files' : 'No files discovered',
          subtitle: filter.hasActiveFilters
              ? 'Try clearing your filename, folder, or status filter.'
              : 'Scan your folders to discover local files.',
          action: filter.hasActiveFilters ? ShadButton.secondary(onPressed: onClearAllFilters, child: const Text('Clear filters')) : null,
        );
      }

      final hasMore = docsList.length < totalMatchingDocs;

      return NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (hasMore && notification is ScrollUpdateNotification && notification.metrics.extentAfter < 400) {
            onLoadMore(docsList.length, totalMatchingDocs);
          }
          return false;
        },
        child: CustomScrollView(
          key: const Key('documents_virtual_list'),
          controller: scrollController,
          slivers: [
            SliverToBoxAdapter(child: SettingsSectionHeader(text: '$totalMatchingDocs ${totalMatchingDocs == 1 ? 'file' : 'files'}')),
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(16, 0, 16, hasMore ? 12 : bottomPadding),
              sliver: SliverList.builder(
                itemCount: docsList.length,
                addAutomaticKeepAlives: false,
                itemBuilder: (context, index) {
                  final doc = docsList[index];
                  final folderName = folderNamesById[doc.folderId] ?? 'Folder';
                  final isSelected = selectedDocIds.contains(doc.id);
                  final isInspected = inspectedDocId == doc.id;
                  final isReindexing = reindexingDocumentIds.contains(doc.id);
                  return SettingsSegment(
                    index: index,
                    itemCount: docsList.length,
                    child: _DocumentRow(
                      doc: doc,
                      folderName: folderName,
                      isInspected: isInspected,
                      isSelected: isSelected,
                      isReindexing: isReindexing,
                      multiSelectMode: multiSelectMode,
                      onTap: () {
                        if (multiSelectMode) {
                          onToggleDocSelected(doc.id);
                        } else {
                          onOpenDocument(doc, folderName);
                        }
                      },
                      onLongPress: () => onToggleDocSelected(doc.id),
                      onSecondaryTapDown: (pos) => onShowDocContextMenu(pos, doc, folderName),
                      onToggleSelected: () => onToggleDocSelected(doc.id),
                      onRetryIndex: () => onRetryIndex(doc),
                    ),
                  );
                },
              ),
            ),
            if (hasMore)
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(16, 0, 16, bottomPadding),
                sliver: SliverToBoxAdapter(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsetsDirectional.symmetric(vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Showing ${docsList.length} of $totalMatchingDocs files',
                            style: textTheme.bodySmall!.copyWith(
                              color: colors.mutedForeground,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(width: 12),
                          ShadButton.secondary(
                            key: const Key('documents_load_more_button'),
                            size: ShadButtonSize.sm,
                            onPressed: () => onLoadMore(docsList.length, totalMatchingDocs),
                            child: const Text('Load more'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tabSwitcher,
        pinnedBanners,
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
          child: ShadInput(
            key: const Key('documents_filter_input'),
            controller: searchController,
            focusNode: filterFocusNode,
            placeholder: const Text('Filter by filename...'),
            leading: Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: Icon(Icons.search_rounded, size: AppIconSize.control, color: colors.mutedForeground),
            ),
            trailing: (hasSearchText || filter.nameQuery.isNotEmpty)
                ? IconButton(
                    tooltip: 'Clear filter',
                    icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                    onPressed: onClearSearchQuery,
                  )
                : null,
            onChanged: onSearchChanged,
          ),
        ),
        if (multiSelectMode)
          BatchActionsBar(
            allDocs: docsList,
            selectedDocs: selectedDocs,
            batchBusy: batchBusy,
            onToggleSelectAll: onToggleSelectAll,
            onReindex: onBatchReindex,
            onCompareWithAi: onBatchCompareWithAi,
            onTagAndCollect: onBatchTagAndCollect,
            onExclude: onBatchExclude,
          ),
        if (folders.isNotEmpty)
          HorizontalPillStrip(
            showScrollButtons: false,
            children: [
              _FolderFilterMenuPill(folders: folders, selectedFolderId: filter.folderId, onSelected: onSelectFolder),
              _FilterChipPill(
                key: const Key('indexing_filter_all'),
                label: 'All (${stats.totalDocuments})',
                selected: filter.statusFilter == null,
                onTap: () => onSelectStatusFilter(null),
              ),
              _FilterChipPill(
                key: const Key('indexing_filter_indexed'),
                label: 'Indexed (${stats.indexedDocuments})',
                selected: filter.statusFilter == ExtractionStatus.indexed,
                onTap: () => onSelectStatusFilter(ExtractionStatus.indexed),
              ),
              if (stats.pendingDocuments + stats.indexingDocuments > 0 || filter.statusFilter == ExtractionStatus.pending)
                _FilterChipPill(
                  key: const Key('indexing_filter_pending'),
                  label: 'Queued (${stats.pendingDocuments + stats.indexingDocuments})',
                  selected: filter.statusFilter == ExtractionStatus.pending,
                  onTap: () => onSelectStatusFilter(ExtractionStatus.pending),
                ),
              if (stats.failedDocuments > 0 || filter.statusFilter == ExtractionStatus.failed)
                _FilterChipPill(
                  key: const Key('indexing_filter_failed'),
                  label: 'Failed (${stats.failedDocuments})',
                  selected: filter.statusFilter == ExtractionStatus.failed,
                  onTap: () => onSelectStatusFilter(ExtractionStatus.failed),
                ),
              if (stats.skippedDocuments > 0 || filter.statusFilter == ExtractionStatus.skipped)
                _FilterChipPill(
                  key: const Key('indexing_filter_skipped'),
                  label: 'Skipped (${stats.skippedDocuments})',
                  selected: filter.statusFilter == ExtractionStatus.skipped,
                  onTap: () => onSelectStatusFilter(ExtractionStatus.skipped),
                ),
            ],
          ),
        const SizedBox(height: 8),
        Expanded(child: buildFilesListArea()),
      ],
    );
  }
}

class _DocumentRow extends StatelessWidget {
  const _DocumentRow({
    required this.doc,
    required this.folderName,
    required this.isInspected,
    required this.isSelected,
    required this.isReindexing,
    required this.multiSelectMode,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTapDown,
    required this.onToggleSelected,
    required this.onRetryIndex,
  });

  final IndexedDocument doc;
  final String folderName;
  final bool isInspected;
  final bool isSelected;
  final bool isReindexing;
  final bool multiSelectMode;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final ValueChanged<Offset> onSecondaryTapDown;
  final VoidCallback onToggleSelected;
  final VoidCallback onRetryIndex;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final showStatusBadge = doc.extractionStatus != ExtractionStatus.indexed;

    final (StatusPillTone statusTone, String statusLabel) = switch (doc.extractionStatus) {
      ExtractionStatus.indexed => (StatusPillTone.success, 'Indexed'),
      ExtractionStatus.indexing => (StatusPillTone.primary, 'Indexing'),
      ExtractionStatus.pending => (StatusPillTone.neutral, 'Queued'),
      ExtractionStatus.failed => (StatusPillTone.destructive, 'Failed'),
      ExtractionStatus.skipped => (StatusPillTone.warning, 'Skipped'),
      ExtractionStatus.missing => (StatusPillTone.destructive, 'Missing'),
    };

    final hasError = doc.errorMessage != null && doc.errorMessage!.isNotEmpty && doc.extractionStatus != ExtractionStatus.indexed;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: (details) => onSecondaryTapDown(details.globalPosition),
      onLongPress: onLongPress,
      child: ColoredBox(
        color: (isInspected || isSelected) ? colors.accent : Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsTile(
              key: Key('document_row_${doc.id}'),
              icon: iconForDocumentFormat(doc.fileName, doc.mimeType),
              title: doc.fileName,
              subtitle: '$folderName · ${formatByteSize(doc.fileSize)} · ${formatTimestamp(doc.lastModified)}',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showStatusBadge) ...[
                    StatusPill(label: statusLabel, tone: statusTone),
                    const SizedBox(width: 4),
                  ] else
                    StatusPill(label: formatFileTypeBadge(doc.fileName, doc.mimeType)),
                  if (doc.extractionStatus == ExtractionStatus.failed && !multiSelectMode)
                    IconButton(
                      key: Key('indexing_retry_doc_${doc.id}'),
                      tooltip: 'Retry indexing',
                      onPressed: isReindexing ? null : onRetryIndex,
                      icon: Icon(Icons.refresh_rounded, size: AppIconSize.control, color: colors.foreground),
                    ),
                  if (multiSelectMode) ...[
                    const SizedBox(width: 8),
                    ShadCheckbox(
                      key: Key('document_checkbox_${doc.id}'),
                      semanticLabel: 'Select ${doc.fileName}',
                      value: isSelected,
                      onChanged: (_) => onToggleSelected(),
                    ),
                  ],
                ],
              ),
              showChevron: !multiSelectMode && doc.extractionStatus != ExtractionStatus.failed,
              onTap: onTap,
            ),
            if (hasError)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(52, 0, 16, 12),
                child: Text(
                  doc.errorMessage!,
                  style: textTheme.bodySmall!.copyWith(
                    color: doc.extractionStatus == ExtractionStatus.failed ? colors.destructive : colors.mutedForeground,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FolderFilterMenuPill extends StatelessWidget {
  const _FolderFilterMenuPill({required this.folders, required this.selectedFolderId, required this.onSelected});

  final List<IndexedFolder> folders;
  final String? selectedFolderId;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    String label = 'All folders';
    if (selectedFolderId != null) {
      for (final f in folders) {
        if (f.id == selectedFolderId) {
          label = f.displayName;
          break;
        }
      }
    }
    final active = selectedFolderId != null;
    final fg = active ? colors.primaryForeground : colors.foreground;

    return PopupMenuButton<String>(
      key: const Key('library_folder_filter_menu'),
      useRootNavigator: true,
      tooltip: 'Filter by folder',
      onSelected: (value) => onSelected(value.isEmpty ? null : value),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: '',
          child: Row(
            children: [
              const Expanded(child: Text('All folders')),
              if (selectedFolderId == null) Icon(Icons.check_rounded, size: AppIconSize.inline, color: colors.primary),
            ],
          ),
        ),
        for (final folder in folders)
          PopupMenuItem(
            value: folder.id,
            child: Row(
              children: [
                Expanded(child: Text(folder.displayName, maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (selectedFolderId == folder.id) Icon(Icons.check_rounded, size: AppIconSize.inline, color: colors.primary),
              ],
            ),
          ),
      ],
      child: DecoratedBox(
        decoration: BoxDecoration(color: active ? colors.primary : colors.card, borderRadius: BorderRadius.circular(AppRadii.pill)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.folder_rounded, size: AppIconSize.inline, color: fg),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelLarge!.copyWith(color: fg, leadingDistribution: TextLeadingDistribution.even),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.keyboard_arrow_down_rounded, size: AppIconSize.inline, color: active ? fg : colors.mutedForeground),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterChipPill extends StatelessWidget {
  const _FilterChipPill({super.key, required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Semantics(
      button: true,
      selected: selected,
      excludeSemantics: true,
      label: label,
      child: Material(
        color: selected ? colors.primary : colors.card,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40, minWidth: 48),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
              child: Center(
                child: Text(
                  label,
                  style: textTheme.labelLarge!.copyWith(
                    color: selected ? colors.primaryForeground : colors.foreground,
                    leadingDistribution: TextLeadingDistribution.even,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
