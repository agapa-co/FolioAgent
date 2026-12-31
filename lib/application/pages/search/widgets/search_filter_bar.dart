import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/search/search_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

const searchFileTypeOptions = <(String ext, String label)>[
  ('pdf', 'PDF'),
  ('md', 'Markdown'),
  ('code', 'Code'),
  ('docx', 'DOCX'),
  ('xlsx', 'XLSX'),
  ('pptx', 'PPTX'),
  ('epub', 'EPUB'),
  ('image', 'Images'),
  ('csv', 'CSV'),
  ('txt', 'TXT'),
];

/// Returns the number of active non-default filters on [filter].
int countActiveSearchFilters(SearchFilter filter) {
  var count = 0;
  if (filter.hasFolderFilters) count += filter.folderIds.length + filter.subfolderFilters.length + filter.folderNameQueries.length;
  count += filter.fileTypes.length;
  if (filter.hasDateFilters) count += 1;
  if (filter.hasSizeFilters) count += 1;
  if (filter.sortOrder != SearchSortOrder.relevance) count += 1;
  return count;
}

/// Top search input bar, mode/filters trigger row, active removable filter
/// chips, and linear search progress bar for [SearchScreen].
class SearchFilterBar extends StatelessWidget {
  const SearchFilterBar({
    super.key,
    required this.queryController,
    required this.queryFocusNode,
    required this.searchState,
    required this.folders,
    required this.onQueryChanged,
    required this.onQuerySubmitted,
    required this.onClearQuery,
    required this.onModeSelected,
    required this.onOpenFiltersDialog,
    required this.onResetAllFilters,
    required this.onClearFolderFilters,
    required this.onRemoveFileType,
    required this.onResetSortOrder,
    this.onClearDateFilters,
    this.onClearSizeFilters,
    this.onSaveSearch,
  });

  final TextEditingController queryController;
  final FocusNode queryFocusNode;
  final SearchUiState searchState;
  final List<IndexedFolder> folders;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<String> onQuerySubmitted;
  final VoidCallback onClearQuery;
  final ValueChanged<SearchMode> onModeSelected;
  final VoidCallback onOpenFiltersDialog;
  final VoidCallback onResetAllFilters;
  final VoidCallback onClearFolderFilters;
  final ValueChanged<String> onRemoveFileType;
  final VoidCallback onResetSortOrder;
  final VoidCallback? onClearDateFilters;
  final VoidCallback? onClearSizeFilters;
  final VoidCallback? onSaveSearch;

  String _folderSummary(SearchFilter filter) {
    final totalSelected = filter.folderIds.length + filter.subfolderFilters.length;
    if (totalSelected == 1) {
      if (filter.folderIds.length == 1) {
        final id = filter.folderIds.single;
        for (final f in folders) {
          if (f.id == id) return f.displayName;
        }
        return '1 folder';
      }
      final sub = filter.subfolderFilters.single;
      for (final f in folders) {
        if (f.id == sub.folderId) return '${f.displayName} / ${sub.normalizedPath}';
      }
      return sub.normalizedPath;
    }
    return '$totalSelected folders';
  }

  String _sortShortLabel(SearchSortOrder order) => switch (order) {
    SearchSortOrder.relevance => 'Relevance',
    SearchSortOrder.lastModifiedDesc => 'Modified',
    SearchSortOrder.fileNameAsc => 'Filename',
  };

  String _dateSummary(SearchFilter filter) {
    String fmt(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    if (filter.modifiedAfter != null && filter.modifiedBefore != null) {
      return '${fmt(filter.modifiedAfter!)} .. ${fmt(filter.modifiedBefore!)}';
    }
    if (filter.modifiedAfter != null) return 'After ${fmt(filter.modifiedAfter!)}';
    return 'Before ${fmt(filter.modifiedBefore!)}';
  }

  String _sizeSummary(SearchFilter filter) {
    String fmt(int bytes) {
      if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(bytes % (1024 * 1024) == 0 ? 0 : 1)} MB';
      if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
      return '$bytes B';
    }

    if (filter.minFileSizeBytes != null && filter.maxFileSizeBytes != null) {
      return '${fmt(filter.minFileSizeBytes!)} – ${fmt(filter.maxFileSizeBytes!)}';
    }
    if (filter.minFileSizeBytes != null) return 'Size ≥ ${fmt(filter.minFileSizeBytes!)}';
    return 'Size ≤ ${fmt(filter.maxFileSizeBytes!)}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final activeFilters = countActiveSearchFilters(searchState.filter);
    final hasAnyCustomFilter = activeFilters > 0;
    final parsedDsl = searchState.parsedDsl;
    final canSaveSearch = onSaveSearch != null && searchState.hasQuery;

    final pillDecoration = ShadDecoration(
      color: colors.card,
      border: ShadBorder.all(width: 0, radius: BorderRadius.circular(AppRadii.pill)),
      secondaryFocusedBorder: ShadBorder.all(width: 2, color: colors.ring, radius: BorderRadius.circular(AppRadii.pill)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 12),
          child: ShadInput(
            key: const Key('search_query_input'),
            controller: queryController,
            focusNode: queryFocusNode,
            decoration: pillDecoration,
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 12),
            placeholder: const Text('Search words, "exact phrases", type:cs, folder:docs, after:2026-01-01...'),
            textInputAction: TextInputAction.search,
            leading: Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: searchState.isSearching
                  ? SizedBox(
                      key: const Key('search_input_loading_indicator'),
                      width: AppIconSize.control,
                      height: AppIconSize.control,
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: CircularProgressIndicator(strokeWidth: 2, color: colors.primary),
                      ),
                    )
                  : Icon(Icons.search_rounded, size: AppIconSize.control, color: colors.mutedForeground),
            ),
            trailing: searchState.queryText.isNotEmpty
                ? IconButton(
                    key: const Key('search_clear_button'),
                    tooltip: 'Clear search',
                    icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                    onPressed: onClearQuery,
                  )
                : null,
            onChanged: onQueryChanged,
            onSubmitted: onQuerySubmitted,
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _SearchModePillMenu(activeMode: searchState.mode, onSelected: onModeSelected),
              _SearchFiltersTriggerPill(activeCount: activeFilters, onTap: onOpenFiltersDialog),
              if (canSaveSearch)
                ShadButton.secondary(
                  key: const Key('search_save_query_button'),
                  size: ShadButtonSize.sm,
                  leading: const Icon(Icons.bookmark_add_rounded, size: AppIconSize.inline),
                  onPressed: onSaveSearch,
                  child: const Text('Save'),
                ),
              if (hasAnyCustomFilter)
                ShadButton.ghost(
                  key: const Key('search_reset_filters_button'),
                  size: ShadButtonSize.sm,
                  onPressed: onResetAllFilters,
                  child: const Text('Reset'),
                ),
            ],
          ),
        ),
        if (parsedDsl.tokens.isNotEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
            child: Wrap(
              key: const Key('search_dsl_tokens_bar'),
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final token in parsedDsl.tokens)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.card,
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      border: Border.all(color: colors.border),
                    ),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            token.kind == SearchDslTokenKind.excluded ? Icons.remove_circle_outline_rounded : Icons.filter_alt_rounded,
                            size: AppIconSize.inline,
                            color: colors.mutedForeground,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            token.displayLabel,
                            style: textTheme.labelMedium!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (hasAnyCustomFilter)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (searchState.filter.hasFolderFilters)
                  _RemovableFilterChip(
                    key: const Key('search_active_folder_chip'),
                    icon: Icons.folder_rounded,
                    label: _folderSummary(searchState.filter),
                    onRemove: onClearFolderFilters,
                  ),
                for (final ext in searchState.filter.fileTypes)
                  _RemovableFilterChip(
                    key: Key('search_active_type_$ext'),
                    icon: Icons.description_rounded,
                    label: searchFileTypeOptions.firstWhere((e) => e.$1 == ext, orElse: () => (ext, ext.toUpperCase())).$2,
                    onRemove: () => onRemoveFileType(ext),
                  ),
                if (searchState.filter.hasDateFilters && onClearDateFilters != null)
                  _RemovableFilterChip(
                    key: const Key('search_active_date_chip'),
                    icon: Icons.calendar_today_rounded,
                    label: _dateSummary(searchState.filter),
                    onRemove: onClearDateFilters!,
                  ),
                if (searchState.filter.hasSizeFilters && onClearSizeFilters != null)
                  _RemovableFilterChip(
                    key: const Key('search_active_size_chip'),
                    icon: Icons.data_usage_rounded,
                    label: _sizeSummary(searchState.filter),
                    onRemove: onClearSizeFilters!,
                  ),
                if (searchState.filter.sortOrder != SearchSortOrder.relevance)
                  _RemovableFilterChip(
                    key: const Key('search_active_sort_chip'),
                    icon: Icons.sort_rounded,
                    label: 'Sort: ${_sortShortLabel(searchState.filter.sortOrder)}',
                    onRemove: onResetSortOrder,
                  ),
              ],
            ),
          ),
        if (searchState.isSearching)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 4),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: LinearProgressIndicator(
                key: const Key('search_progress_bar'),
                minHeight: 2,
                color: colors.primary,
                backgroundColor: colors.secondary,
              ),
            ),
          ),
      ],
    );
  }
}

/// Shows the Search Filters modal dialog (sort order, file types, folders &
/// subfolders) and returns the applied [SearchFilter], or `null` if cancelled.
Future<SearchFilter?> showSearchFiltersDialog(
  BuildContext context, {
  required List<IndexedFolder> folders,
  required Map<String, List<String>> relativePathsByFolder,
  required SearchFilter initialFilter,
}) {
  final subfoldersByFolder = _extractSubfoldersByFolder(relativePathsByFolder);
  return showDialog<SearchFilter>(
    context: context,
    builder: (_) => _SearchFiltersDialog(folders: folders, subfoldersByFolder: subfoldersByFolder, initialFilter: initialFilter),
  );
}

class _SearchModePillMenu extends StatelessWidget {
  const _SearchModePillMenu({required this.activeMode, required this.onSelected});

  final SearchMode activeMode;
  final ValueChanged<SearchMode> onSelected;

  IconData _iconFor(SearchMode mode) => switch (mode) {
    SearchMode.keyword => Icons.text_fields_rounded,
    SearchMode.semantic => Icons.hub_rounded,
    SearchMode.hybrid => Icons.merge_type_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return PopupMenuButton<SearchMode>(
      key: const Key('search_mode_menu'),
      useRootNavigator: true,
      tooltip: 'Search mode',
      initialValue: activeMode,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final mode in SearchMode.values)
          PopupMenuItem(
            key: Key('search_mode_${mode.name}'),
            value: mode,
            child: Row(
              children: [
                Icon(_iconFor(mode), size: AppIconSize.control, color: colors.foreground),
                const SizedBox(width: 8),
                Expanded(child: Text(mode.label)),
                if (mode == activeMode) Icon(Icons.check_rounded, size: AppIconSize.inline, color: colors.primary),
              ],
            ),
          ),
      ],
      child: DecoratedBox(
        decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.pill)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_iconFor(activeMode), size: AppIconSize.inline, color: colors.foreground),
                const SizedBox(width: 8),
                Text(
                  activeMode.label,
                  style: textTheme.labelLarge!.copyWith(color: colors.foreground, leadingDistribution: TextLeadingDistribution.even),
                ),
                const SizedBox(width: 4),
                Icon(Icons.keyboard_arrow_down_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchFiltersTriggerPill extends StatelessWidget {
  const _SearchFiltersTriggerPill({required this.activeCount, required this.onTap});

  final int activeCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final active = activeCount > 0;
    final fg = active ? colors.primaryForeground : colors.foreground;

    return Semantics(
      button: true,
      selected: active,
      label: active ? 'Filters, $activeCount active' : 'Filters',
      child: Material(
        color: active ? colors.primary : colors.card,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('search_filters_button'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.tune_rounded, size: AppIconSize.inline, color: fg),
                  const SizedBox(width: 8),
                  Text(
                    active ? 'Filters ($activeCount)' : 'Filters',
                    style: textTheme.labelLarge!.copyWith(
                      color: fg,
                      leadingDistribution: TextLeadingDistribution.even,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RemovableFilterChip extends StatelessWidget {
  const _RemovableFilterChip({super.key, required this.icon, required this.label, required this.onRemove});

  final IconData icon;
  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: colors.secondary,
      borderRadius: BorderRadius.circular(AppRadii.pill),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onRemove,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: AppIconSize.inline, color: colors.foreground),
              const SizedBox(width: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium!.copyWith(color: colors.foreground),
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.close_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchFiltersDialog extends StatefulWidget {
  const _SearchFiltersDialog({required this.folders, required this.subfoldersByFolder, required this.initialFilter});

  final List<IndexedFolder> folders;
  final Map<String, List<_SubfolderNode>> subfoldersByFolder;
  final SearchFilter initialFilter;

  @override
  State<_SearchFiltersDialog> createState() => _SearchFiltersDialogState();
}

class _SearchFiltersDialogState extends State<_SearchFiltersDialog> {
  late final Set<String> _selectedFolderIds = Set<String>.of(widget.initialFilter.folderIds);
  late final Set<SearchSubfolderFilter> _selectedSubfolders = Set<SearchSubfolderFilter>.of(widget.initialFilter.subfolderFilters);
  late final Set<String> _selectedFileTypes = Set<String>.of(widget.initialFilter.fileTypes);
  late SearchSortOrder _sortOrder = widget.initialFilter.sortOrder;
  late DateTime? _modifiedAfter = widget.initialFilter.modifiedAfter;
  late DateTime? _modifiedBefore = widget.initialFilter.modifiedBefore;
  late int? _minFileSizeBytes = widget.initialFilter.minFileSizeBytes;
  late int? _maxFileSizeBytes = widget.initialFilter.maxFileSizeBytes;
  late final Set<String> _expandedFolderIds = {for (final sub in widget.initialFilter.subfolderFilters) sub.folderId};

  void _toggleRootFolder(String folderId) {
    setState(() {
      if (!_selectedFolderIds.add(folderId)) {
        _selectedFolderIds.remove(folderId);
      } else {
        _selectedSubfolders.removeWhere((s) => s.folderId == folderId);
      }
    });
  }

  void _toggleSubfolder(String folderId, String relativePath) {
    final target = SearchSubfolderFilter(folderId: folderId, relativePath: relativePath);
    setState(() {
      if (_selectedFolderIds.remove(folderId)) {
        _selectedSubfolders.add(target);
        return;
      }
      if (!_selectedSubfolders.add(target)) {
        _selectedSubfolders.remove(target);
      }
    });
  }

  void _resetAll() {
    setState(() {
      _selectedFolderIds.clear();
      _selectedSubfolders.clear();
      _selectedFileTypes.clear();
      _sortOrder = SearchSortOrder.relevance;
      _modifiedAfter = null;
      _modifiedBefore = null;
      _minFileSizeBytes = null;
      _maxFileSizeBytes = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasAny =
        _selectedFolderIds.isNotEmpty ||
        _selectedSubfolders.isNotEmpty ||
        _selectedFileTypes.isNotEmpty ||
        _modifiedAfter != null ||
        _modifiedBefore != null ||
        _minFileSizeBytes != null ||
        _maxFileSizeBytes != null ||
        _sortOrder != SearchSortOrder.relevance;

    return AppDialog(
      key: const Key('search_filters_dialog'),
      title: 'Search filters',
      maxWidth: 480,
      actions: [
        ShadButton.ghost(key: const Key('search_filters_clear_all'), enabled: hasAny, onPressed: _resetAll, child: const Text('Clear all')),
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(
          key: const Key('search_filters_apply_button'),
          onPressed: () => Navigator.of(context).pop(
            SearchFilter(
              folderIds: Set<String>.unmodifiable(_selectedFolderIds),
              subfolderFilters: Set<SearchSubfolderFilter>.unmodifiable(_selectedSubfolders),
              fileTypes: Set<String>.unmodifiable(_selectedFileTypes),
              modifiedAfter: _modifiedAfter,
              modifiedBefore: _modifiedBefore,
              minFileSizeBytes: _minFileSizeBytes,
              maxFileSizeBytes: _maxFileSizeBytes,
              sortOrder: _sortOrder,
            ),
          ),
          child: const Text('Apply'),
        ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Sort by', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in const [
                    (SearchSortOrder.relevance, 'Relevance'),
                    (SearchSortOrder.lastModifiedDesc, 'Last modified'),
                    (SearchSortOrder.fileNameAsc, 'Filename (A–Z)'),
                  ])
                    _DialogChoicePill(
                      key: Key('search_sort_${option.$1.name}'),
                      label: option.$2,
                      selected: _sortOrder == option.$1,
                      onTap: () => setState(() => _sortOrder = option.$1),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text('File types', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _DialogChoicePill(
                    key: const Key('search_type_all'),
                    label: 'All types',
                    selected: _selectedFileTypes.isEmpty,
                    onTap: () => setState(_selectedFileTypes.clear),
                  ),
                  for (final ext in searchFileTypeOptions)
                    _DialogChoicePill(
                      key: Key('search_type_${ext.$1}'),
                      label: ext.$2,
                      selected: _selectedFileTypes.contains(ext.$1),
                      onTap: () {
                        setState(() {
                          if (!_selectedFileTypes.add(ext.$1)) {
                            _selectedFileTypes.remove(ext.$1);
                          }
                        });
                      },
                    ),
                ],
              ),
              if (widget.folders.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Folders', style: AppDialog.fieldLabelStyle(colors)),
                const SizedBox(height: 4),
                Text(
                  'Leave unchecked to search across all indexed folders.',
                  style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                ),
                const SizedBox(height: 8),
                for (final folder in widget.folders) ...[
                  Builder(
                    builder: (context) {
                      final subfolders = widget.subfoldersByFolder[folder.id] ?? const <_SubfolderNode>[];
                      final hasSubfolders = subfolders.isNotEmpty;
                      final isExpanded = _expandedFolderIds.contains(folder.id);
                      final rootChecked = _selectedFolderIds.contains(folder.id);

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          InkWell(
                            key: Key('search_folder_${folder.id}'),
                            borderRadius: BorderRadius.circular(AppRadii.md),
                            onTap: () => _toggleRootFolder(folder.id),
                            child: Padding(
                              padding: const EdgeInsetsDirectional.symmetric(horizontal: 4, vertical: 8),
                              child: Row(
                                children: [
                                  ShadCheckbox(value: rootChecked, onChanged: (_) => _toggleRootFolder(folder.id)),
                                  const SizedBox(width: 8),
                                  Icon(Icons.folder_rounded, size: AppIconSize.control, color: colors.foreground),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      folder.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '${folder.documentCount}',
                                    style: textTheme.labelMedium!.copyWith(
                                      color: colors.mutedForeground,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                  if (hasSubfolders)
                                    IconButton(
                                      key: Key('search_folder_expand_${folder.id}'),
                                      tooltip: isExpanded ? 'Collapse subfolders' : 'Show subfolders',
                                      onPressed: () {
                                        setState(() {
                                          if (!_expandedFolderIds.add(folder.id)) {
                                            _expandedFolderIds.remove(folder.id);
                                          }
                                        });
                                      },
                                      icon: Icon(
                                        isExpanded ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
                                        size: AppIconSize.control,
                                        color: colors.mutedForeground,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          if (hasSubfolders && isExpanded)
                            for (final sub in subfolders)
                              Builder(
                                builder: (context) {
                                  final subFilter = SearchSubfolderFilter(folderId: folder.id, relativePath: sub.relativePath);
                                  final subChecked = rootChecked || _selectedSubfolders.contains(subFilter);
                                  final indentStart = 24.0 + (sub.depth.clamp(0, 4) * 12.0);
                                  return InkWell(
                                    key: Key('search_subfolder_${folder.id}_${sub.relativePath}'),
                                    borderRadius: BorderRadius.circular(AppRadii.md),
                                    onTap: () => _toggleSubfolder(folder.id, sub.relativePath),
                                    child: Padding(
                                      padding: EdgeInsetsDirectional.fromSTEB(indentStart, 8, 8, 8),
                                      child: Row(
                                        children: [
                                          ShadCheckbox(value: subChecked, onChanged: (_) => _toggleSubfolder(folder.id, sub.relativePath)),
                                          const SizedBox(width: 8),
                                          Icon(
                                            Icons.subdirectory_arrow_right_rounded,
                                            size: AppIconSize.inline,
                                            color: colors.mutedForeground,
                                          ),
                                          const SizedBox(width: 4),
                                          Expanded(
                                            child: Text(
                                              sub.relativePath,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: textTheme.bodySmall!.copyWith(color: colors.foreground),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '${sub.documentCount}',
                                            style: textTheme.labelMedium!.copyWith(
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
                        ],
                      );
                    },
                  ),
                ],
              ],
              const SizedBox(height: 16),
              Text('Modified date', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _DialogChoicePill(
                    key: const Key('search_date_any'),
                    label: 'Any time',
                    selected: _modifiedAfter == null && _modifiedBefore == null,
                    onTap: () => setState(() {
                      _modifiedAfter = null;
                      _modifiedBefore = null;
                    }),
                  ),
                  _DialogChoicePill(
                    key: const Key('search_date_7d'),
                    label: 'Last 7 days',
                    selected: _modifiedAfter != null && DateTime.now().toUtc().difference(_modifiedAfter!).inDays <= 8,
                    onTap: () => setState(() {
                      _modifiedAfter = DateTime.now().toUtc().subtract(const Duration(days: 7));
                      _modifiedBefore = null;
                    }),
                  ),
                  _DialogChoicePill(
                    key: const Key('search_date_30d'),
                    label: 'Last 30 days',
                    selected:
                        _modifiedAfter != null &&
                        DateTime.now().toUtc().difference(_modifiedAfter!).inDays > 8 &&
                        DateTime.now().toUtc().difference(_modifiedAfter!).inDays <= 32,
                    onTap: () => setState(() {
                      _modifiedAfter = DateTime.now().toUtc().subtract(const Duration(days: 30));
                      _modifiedBefore = null;
                    }),
                  ),
                  _DialogChoicePill(
                    key: const Key('search_date_year'),
                    label: 'This year',
                    selected:
                        _modifiedAfter != null &&
                        _modifiedAfter!.month == 1 &&
                        _modifiedAfter!.day == 1 &&
                        _modifiedAfter!.year == DateTime.now().toUtc().year,
                    onTap: () => setState(() {
                      _modifiedAfter = DateTime.utc(DateTime.now().toUtc().year);
                      _modifiedBefore = null;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text('File size', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _DialogChoicePill(
                    key: const Key('search_size_any'),
                    label: 'Any size',
                    selected: _minFileSizeBytes == null && _maxFileSizeBytes == null,
                    onTap: () => setState(() {
                      _minFileSizeBytes = null;
                      _maxFileSizeBytes = null;
                    }),
                  ),
                  _DialogChoicePill(
                    key: const Key('search_size_small'),
                    label: '< 500 KB',
                    selected: _maxFileSizeBytes == 500 * 1024 && _minFileSizeBytes == null,
                    onTap: () => setState(() {
                      _minFileSizeBytes = null;
                      _maxFileSizeBytes = 500 * 1024;
                    }),
                  ),
                  _DialogChoicePill(
                    key: const Key('search_size_1mb'),
                    label: '> 1 MB',
                    selected: _minFileSizeBytes == 1024 * 1024 && _maxFileSizeBytes == null,
                    onTap: () => setState(() {
                      _minFileSizeBytes = 1024 * 1024;
                      _maxFileSizeBytes = null;
                    }),
                  ),
                  _DialogChoicePill(
                    key: const Key('search_size_10mb'),
                    label: '> 10 MB',
                    selected: _minFileSizeBytes == 10 * 1024 * 1024 && _maxFileSizeBytes == null,
                    onTap: () => setState(() {
                      _minFileSizeBytes = 10 * 1024 * 1024;
                      _maxFileSizeBytes = null;
                    }),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DialogChoicePill extends StatelessWidget {
  const _DialogChoicePill({super.key, required this.label, required this.selected, required this.onTap});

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
        color: selected ? colors.primary : colors.secondary,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              label,
              style: textTheme.labelMedium!.copyWith(
                color: selected ? colors.primaryForeground : colors.foreground,
                leadingDistribution: TextLeadingDistribution.even,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SubfolderNode {
  const _SubfolderNode({required this.relativePath, required this.depth, required this.documentCount});

  final String relativePath;
  final int depth;
  final int documentCount;
}

Map<String, List<_SubfolderNode>> _extractSubfoldersByFolder(Map<String, List<String>> relativePathsByFolder) {
  final result = <String, List<_SubfolderNode>>{};
  for (final entry in relativePathsByFolder.entries) {
    final counts = <String, int>{};
    for (final raw in entry.value) {
      final norm = SearchSubfolderFilter.normalizeRelativePath(raw);
      if (norm.isEmpty) continue;
      final segments = norm.split('/');
      if (segments.length < 2) continue;
      var prefix = '';
      for (var i = 0; i < segments.length - 1; i++) {
        final seg = segments[i].trim();
        if (seg.isEmpty) continue;
        prefix = prefix.isEmpty ? seg : '$prefix/$seg';
        counts[prefix] = (counts[prefix] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) continue;
    final sortedKeys = counts.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    result[entry.key] = [
      for (final path in sortedKeys)
        _SubfolderNode(relativePath: path, depth: path.split('/').length - 1, documentCount: counts[path] ?? 0),
    ];
  }
  return result;
}
