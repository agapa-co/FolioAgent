import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/widgets/status/active_tasks_banner.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/application/core/widgets/overlays/context_menu.dart';
import 'package:folio_agent/application/core/widgets/overlays/detail_popup.dart';
import 'package:folio_agent/application/core/widgets/layout/dock.dart';
import 'package:folio_agent/application/core/widgets/components/file_drop_target.dart';
import 'package:folio_agent/application/core/widgets/status/live_indexing_banner.dart';
import 'package:folio_agent/application/core/widgets/status/power_guard.dart';
import 'package:folio_agent/application/core/widgets/layout/split_pane_layout.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/guided_workflow_dialog.dart';
import 'package:folio_agent/application/pages/library/widgets/file_inspector_pane.dart';
import 'package:folio_agent/application/pages/library/widgets/files_tab_view.dart';
import 'package:folio_agent/application/pages/library/dialogs/folder_exclusions_dialog.dart';
import 'package:folio_agent/application/pages/library/widgets/folders_tab_view.dart';
import 'package:folio_agent/application/pages/library/dialogs/tag_collection_manager_dialog.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/documents_providers.dart';
import 'package:folio_agent/providers/library/folders_notifier.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/ai/ocr_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Unified Library Screen: combines Files (Documents + extraction status filters
/// + File Inspector + multi-select batch actions), Folders (watched folder cards
/// + exclusions + per-folder indexing), and a pinned live Indexing banner.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key, this.initialTab});

  final LibraryTab? initialTab;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _searchController = TextEditingController();
  final _filterFocusNode = FocusNode();
  final _filesScrollController = ScrollController();

  Timer? _searchDebounce;
  bool _hasSearchText = false;
  int? _lastLoadMoreRequestedAtLength;

  String? _inspectedDocumentId;
  bool _multiSelectMode = false;
  final Set<String> _selectedDocIds = {};
  bool _batchBusy = false;
  LibraryTab? _pendingInitialTab;

  @override
  void initState() {
    super.initState();
    _pendingInitialTab = widget.initialTab;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final initial = _pendingInitialTab;
      if (initial != null) {
        _pendingInitialTab = null;
        ref.read(libraryTabProvider.notifier).select(initial);
      }
      unawaited(ref.read(foldersControllerProvider.notifier).refreshAccessStatuses());
    });
  }

  @override
  void didUpdateWidget(covariant LibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != null && widget.initialTab != oldWidget.initialTab) {
      _pendingInitialTab = widget.initialTab;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final initial = _pendingInitialTab;
        if (initial != null) {
          _pendingInitialTab = null;
          ref.read(libraryTabProvider.notifier).select(initial);
        }
      });
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _filterFocusNode.dispose();
    _filesScrollController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    final hasText = value.isNotEmpty;
    if (hasText != _hasSearchText) {
      setState(() => _hasSearchText = hasText);
    }
    _searchDebounce?.cancel();
    if (!hasText) {
      ref.read(documentFilterProvider.notifier).setNameQuery('');
      return;
    }
    _searchDebounce = Timer(AppMotion.fast, () {
      if (!mounted) return;
      ref.read(documentFilterProvider.notifier).setNameQuery(value);
    });
  }

  void _clearSearchQuery() {
    _searchDebounce?.cancel();
    _searchController.clear();
    if (_hasSearchText) {
      setState(() => _hasSearchText = false);
    }
    ref.read(documentFilterProvider.notifier).setNameQuery('');
  }

  void _clearAllFilters() {
    _searchDebounce?.cancel();
    _searchController.clear();
    if (_hasSearchText) {
      setState(() => _hasSearchText = false);
    }
    ref.read(documentFilterProvider.notifier).clear();
  }

  void _maybeLoadMore(int loadedCount, int totalCount) {
    if (loadedCount >= totalCount) return;
    if (_lastLoadMoreRequestedAtLength == loadedCount) return;
    _lastLoadMoreRequestedAtLength = loadedCount;
    ref.read(documentListLimitProvider.notifier).loadMore();
  }

  void _toggleMultiSelectMode([bool? enabled]) {
    setState(() {
      _multiSelectMode = enabled ?? !_multiSelectMode;
      if (!_multiSelectMode) {
        _selectedDocIds.clear();
      }
    });
  }

  void _toggleDocSelected(String docId) {
    setState(() {
      _multiSelectMode = true;
      if (!_selectedDocIds.add(docId)) {
        _selectedDocIds.remove(docId);
        if (_selectedDocIds.isEmpty) {
          _multiSelectMode = false;
        }
      }
    });
  }

  void _toggleSelectAll(List<IndexedDocument> allDocs, List<IndexedDocument> selectedDocs) {
    final allSelected = allDocs.isNotEmpty && selectedDocs.length == allDocs.length;
    setState(() {
      if (allSelected) {
        _selectedDocIds.clear();
      } else {
        _selectedDocIds
          ..clear()
          ..addAll(allDocs.map((d) => d.id));
      }
    });
  }

  Future<void> _addFolders() async {
    try {
      final results = await ref.read(foldersControllerProvider.notifier).pickAndAddFolders();
      if (results.isEmpty) return;
      final totalFiles = results.fold<int>(0, (sum, r) => sum + r.discoveredFiles);
      final label = results.length == 1 ? '"${results.first.folder.displayName}"' : '${results.length} folders';
      showAppToast('Added $label ($totalFiles files discovered)', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e, st) {
      Log.e('Failed to add folder(s)', error: e, stackTrace: st);
      showAppToast('Could not add folder: $e', type: ToastificationType.error);
    }
  }

  Future<void> _handleDroppedPaths(List<String> paths) async {
    try {
      final results = await ref.read(foldersControllerProvider.notifier).addFoldersFromPaths(paths);
      if (results.isEmpty) {
        showAppToast('Drop folders to add them to your FolioAgent library.', type: ToastificationType.warning);
        return;
      }
      final total = results.fold<int>(0, (sum, r) => sum + r.discoveredFiles);
      final label = results.length == 1 ? '"${results.first.folder.displayName}"' : '${results.length} folders';
      showAppToast('Added $label ($total files discovered)', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _indexAll({bool forceFullReindex = false, bool bypassPowerGuard = false}) async {
    try {
      await ref
          .read(indexingControllerProvider.notifier)
          .indexAllEnabledFolders(forceFullReindex: forceFullReindex, bypassPowerGuard: bypassPowerGuard);
    } on PowerConstraintException catch (e) {
      if (!mounted) return;
      if (await showPowerOverrideDialog(context, e)) {
        await _indexAll(forceFullReindex: forceFullReindex, bypassPowerGuard: true);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _scanAndIndexFolder(IndexedFolder folder, {bool forceFullReindex = false, bool bypassPowerGuard = false}) async {
    try {
      await ref
          .read(indexingControllerProvider.notifier)
          .indexFolder(folder.id, forceFullReindex: forceFullReindex, bypassPowerGuard: bypassPowerGuard);
    } on PowerConstraintException catch (e) {
      if (!mounted) return;
      if (await showPowerOverrideDialog(context, e)) {
        await _scanAndIndexFolder(folder, forceFullReindex: forceFullReindex, bypassPowerGuard: true);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _resumeFolder(IndexedFolder folder, {bool bypassPowerGuard = false}) async {
    try {
      await ref.read(indexingControllerProvider.notifier).resumeFolder(folder.id, bypassPowerGuard: bypassPowerGuard);
    } on PowerConstraintException catch (e) {
      if (!mounted) return;
      if (await showPowerOverrideDialog(context, e, confirmLabel: 'Resume anyway')) {
        await _resumeFolder(folder, bypassPowerGuard: true);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _regrantFolder(IndexedFolder folder) async {
    try {
      final result = await ref.read(foldersControllerProvider.notifier).regrantFolderAccess(folder.id);
      if (result == null) return;
      showAppToast('Access restored for "${result.folder.displayName}"', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e, st) {
      Log.e('Failed to restore folder access for ${folder.id}', error: e, stackTrace: st);
      showAppToast('Could not restore folder access: $e', type: ToastificationType.error);
    }
  }

  Future<void> _confirmRemoveFolder(IndexedFolder folder) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Remove folder from index?',
      message:
          'Removing "${folder.displayName}" clears its ${folder.documentCount} indexed document records, extracted chunks, and exclusion rules from FolioAgent. Original files on your device are never deleted.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await ref.read(foldersControllerProvider.notifier).removeFolder(folder);
    showAppToast('Removed "${folder.displayName}" from index');
  }

  Future<void> _openExclusionsDialog(IndexedFolder folder) async {
    await showDialog<void>(
      context: context,
      builder: (_) => FolderExclusionsDialog(folderId: folder.id, folderName: folder.displayName),
    );
  }

  Future<void> _reindexSkippedOcr({bool bypassPowerGuard = false}) async {
    try {
      final count = await ref.read(indexingControllerProvider.notifier).reindexSkippedOcrDocuments(bypassPowerGuard: bypassPowerGuard);
      if (count > 0) {
        showAppToast('Re-indexed $count previously skipped document${count == 1 ? '' : 's'} with OCR', type: ToastificationType.success);
      }
    } on PowerConstraintException catch (e) {
      if (!mounted) return;
      if (await showPowerOverrideDialog(context, e, confirmLabel: 'Re-index anyway')) {
        await _reindexSkippedOcr(bypassPowerGuard: true);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _reindexSingleDoc(IndexedDocument doc) async {
    try {
      final updated = await ref.read(indexingControllerProvider.notifier).reindexDocument(doc.id);
      if (updated.extractionStatus == ExtractionStatus.indexed) {
        showAppToast('Re-indexed "${doc.fileName}"', type: ToastificationType.success);
      } else if (updated.extractionStatus == ExtractionStatus.failed) {
        showAppToast(updated.errorMessage ?? 'Could not index "${doc.fileName}"', type: ToastificationType.error);
      } else {
        showAppToast(updated.errorMessage ?? 'Updated "${doc.fileName}" (${updated.extractionStatus.name})');
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _openDocumentInspector(IndexedDocument doc, String folderName) async {
    final canSplit = MediaQuery.sizeOf(context).width >= 960;
    if (canSplit) {
      setState(() => _inspectedDocumentId = doc.id);
      return;
    }

    final details = FileInspectorPane(document: doc, folderName: folderName);
    if (context.isExpanded) {
      await showDetailPopup<void>(context, child: details);
    } else {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => SizedBox(height: MediaQuery.sizeOf(context).height * 0.72, child: details),
      );
    }
  }

  Future<void> _batchReindex(List<IndexedDocument> selectedDocs) async {
    if (_batchBusy || selectedDocs.isEmpty) return;
    setState(() => _batchBusy = true);
    var ok = 0;
    var failed = 0;
    try {
      final controller = ref.read(indexingControllerProvider.notifier);
      for (final doc in selectedDocs) {
        try {
          final updated = await controller.reindexDocument(doc.id);
          if (updated.extractionStatus == ExtractionStatus.indexed) {
            ok += 1;
          } else {
            failed += 1;
          }
        } catch (_) {
          failed += 1;
        }
      }
      showAppToast(
        failed > 0 ? 'Re-indexed $ok documents ($failed failed)' : 'Re-indexed $ok ${ok == 1 ? 'document' : 'documents'}',
        type: failed > 0 ? ToastificationType.warning : ToastificationType.success,
      );
      if (mounted) _toggleMultiSelectMode(false);
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _batchExclude(List<IndexedDocument> selectedDocs) async {
    if (_batchBusy || selectedDocs.isEmpty) return;
    final confirmed = await showConfirmDialog(
      context,
      title: selectedDocs.length == 1 ? 'Exclude document from index?' : 'Exclude ${selectedDocs.length} documents?',
      message:
          'Adds path exclusion rules so ${selectedDocs.length == 1 ? '"${selectedDocs.first.fileName}" is' : 'the selected ${selectedDocs.length} files are'} removed from your local index. Original files on your device are never deleted.',
      confirmLabel: 'Exclude',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _batchBusy = true);
    try {
      await ref.read(documentRemovalServiceProvider).excludeMultipleFromIndex(selectedDocs);
      if (selectedDocs.any((d) => d.id == _inspectedDocumentId)) {
        _inspectedDocumentId = null;
      }
      showAppToast('Excluded ${selectedDocs.length} ${selectedDocs.length == 1 ? 'file' : 'files'} from index');
      if (mounted) _toggleMultiSelectMode(false);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  void _batchCompareWithAi(List<IndexedDocument> selectedDocs) {
    if (selectedDocs.length < 2) {
      showAppToast('Select at least 2 documents to compare with AI.', type: ToastificationType.warning);
      return;
    }
    final workflow = AgentWorkflowBuilder.compareDocuments(
      documents: [for (final doc in selectedDocs) (id: doc.id, fileName: doc.fileName, folderId: doc.folderId)],
    );
    ref.read(pendingAgentWorkflowProvider.notifier).queue(workflow);
    _toggleMultiSelectMode(false);
    context.go('/assistant');
  }

  Future<void> _showDocContextMenu(Offset globalPosition, IndexedDocument doc, String folderName) async {
    final isSelected = _selectedDocIds.contains(doc.id);
    final opener = ref.read(documentOpenerProvider);
    final action = await showInkContextMenu<String>(
      context,
      globalPosition: globalPosition,
      actions: [
        const InkContextMenuAction(value: 'open_viewer', label: 'Open viewer', icon: Icons.visibility_rounded),
        if (opener.supportsRevealInExplorer)
          const InkContextMenuAction(value: 'open_in_explorer', label: 'Open in explorer', icon: Icons.folder_open_rounded),
        const InkContextMenuAction(value: 'open_external', label: 'Open externally', icon: Icons.open_in_new_rounded),
        const InkContextMenuAction(value: 'reindex', label: 'Re-index', icon: Icons.sync_rounded),
        const InkContextMenuAction(value: 'copy_path', label: 'Copy file path', icon: Icons.content_copy_rounded),
        InkContextMenuAction(
          value: 'toggle_select',
          label: isSelected ? 'Deselect' : 'Select for batch action',
          icon: isSelected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
        ),
        const InkContextMenuAction(value: 'compare_ai', label: 'Compare with AI...', icon: Icons.compare_arrows_rounded),
        const InkContextMenuAction(value: 'exclude', label: 'Exclude from folder', icon: Icons.filter_alt_off_rounded, destructive: true),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'open_viewer':
        unawaited(context.push('/viewer/${Uri.encodeComponent(doc.id)}'));
      case 'open_in_explorer':
        try {
          await opener.revealInExplorer(doc.locator);
        } on UserFacingException catch (e) {
          showAppToast(e.message, type: ToastificationType.error);
        }
      case 'open_external':
        try {
          await opener.openExternally(doc.locator, mimeType: doc.mimeType);
        } on UserFacingException catch (e) {
          showAppToast(e.message, type: ToastificationType.error);
        }
      case 'reindex':
        await _reindexSingleDoc(doc);
      case 'copy_path':
        await Clipboard.setData(ClipboardData(text: doc.locator.displayPath));
        showAppToast('Copied file path');
      case 'toggle_select':
        _toggleDocSelected(doc.id);
      case 'compare_ai':
        final folders = ref.read(enrichedFoldersProvider).asData?.value ?? await ref.read(folderRepositoryProvider).getFolders();
        final visibleDocs = ref.read(filteredDocumentsProvider).asData?.value ?? const <IndexedDocument>[];
        if (!mounted) return;
        final workflow = await showGuidedWorkflowDialog(
          context,
          kind: AgentWorkflowKind.compareDocuments,
          folders: folders,
          documents: visibleDocs,
          preselectedDocument: doc,
        );
        if (workflow != null && mounted) {
          ref.read(pendingAgentWorkflowProvider.notifier).queue(workflow);
          context.go('/assistant');
        }
      case 'exclude':
        await _batchExclude([doc]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final watchedTab = ref.watch(libraryTabProvider);
    final activeTab = _pendingInitialTab ?? watchedTab;
    final filter = ref.watch(documentFilterProvider);
    final foldersAsync = ref.watch(enrichedFoldersProvider);
    final isFoldersLoading = foldersAsync.isLoading && !foldersAsync.hasValue;
    final folders = foldersAsync.asData?.value ?? const <IndexedFolder>[];
    final folderNamesById = {for (final f in folders) f.id: f.displayName};
    final docsAsync = ref.watch(filteredDocumentsProvider);
    final docsList = docsAsync.asData?.value ?? const <IndexedDocument>[];
    final matchingCountAsync = ref.watch(filteredDocumentsCountProvider);
    final totalMatchingDocs = math.max(docsList.length, matchingCountAsync.asData?.value ?? 0);
    final stats = ref.watch(libraryStatsProvider).asData?.value ?? const LibraryStats();
    final isPickingFolder = ref.watch(foldersControllerProvider.select((s) => s.isPickingFolder));
    final reindexingDocumentIds = ref.watch(indexingControllerProvider.select((s) => s.reindexingDocumentIds));

    final isExpanded = context.isExpanded;
    final canSplit = MediaQuery.sizeOf(context).width >= 960;
    final bottomPadding = isExpanded ? 32.0 : Dock.listBottomPadding(context);
    final highTextScale = MediaQuery.textScalerOf(context).scale(14) >= 22;
    final largeText = !isExpanded && highTextScale;

    IndexedDocument? inspectedDoc;
    if (activeTab == LibraryTab.files && canSplit && _inspectedDocumentId != null) {
      for (final d in docsList) {
        if (d.id == _inspectedDocumentId) {
          inspectedDoc = d;
          break;
        }
      }
    }

    final selectedDocs = _multiSelectMode
        ? [
            for (final d in docsList)
              if (_selectedDocIds.contains(d.id)) d,
          ]
        : const <IndexedDocument>[];

    final pinnedBanners = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(padding: EdgeInsetsDirectional.symmetric(horizontal: 16), child: PowerGuardBanner()),
        const LiveIndexingBanner(padding: EdgeInsetsDirectional.fromSTEB(16, 8, 16, 0), showCancel: true),
        const ActiveBackgroundTasksBanner(
          allowedKinds: {BackgroundTaskKind.embedding},
          padding: EdgeInsetsDirectional.fromSTEB(16, 8, 16, 0),
        ),
        _RequeueSkippedOcrBanner(onReindex: () => unawaited(_reindexSkippedOcr())),
      ],
    );

    final tabSwitcher = Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
      child: _LibraryTabBar(
        activeTab: activeTab,
        fileCount: stats.totalDocuments,
        folderCount: stats.totalFolders,
        onSelect: (tab) {
          _pendingInitialTab = null;
          if (tab != LibraryTab.files && _multiSelectMode) {
            _toggleMultiSelectMode(false);
          }
          ref.read(libraryTabProvider.notifier).select(tab);
        },
      ),
    );

    final filesBody = FilesTabView(
      tabSwitcher: tabSwitcher,
      pinnedBanners: pinnedBanners,
      searchController: _searchController,
      filterFocusNode: _filterFocusNode,
      scrollController: _filesScrollController,
      hasSearchText: _hasSearchText,
      filter: filter,
      isFoldersLoading: isFoldersLoading,
      folders: folders,
      folderNamesById: folderNamesById,
      docsAsync: docsAsync,
      docsList: docsList,
      totalMatchingDocs: totalMatchingDocs,
      stats: stats,
      isPickingFolder: isPickingFolder,
      reindexingDocumentIds: reindexingDocumentIds,
      inspectedDocId: inspectedDoc?.id,
      multiSelectMode: _multiSelectMode,
      selectedDocIds: _selectedDocIds,
      selectedDocs: selectedDocs,
      batchBusy: _batchBusy,
      bottomPadding: bottomPadding,
      onSearchChanged: _onSearchChanged,
      onClearSearchQuery: _clearSearchQuery,
      onClearAllFilters: _clearAllFilters,
      onSelectFolder: (id) => ref.read(documentFilterProvider.notifier).selectFolder(id),
      onSelectStatusFilter: (status) => ref.read(documentFilterProvider.notifier).setStatusFilter(status),
      onAddFolders: () => unawaited(_addFolders()),
      onLoadMore: _maybeLoadMore,
      onToggleSelectAll: () => _toggleSelectAll(docsList, selectedDocs),
      onBatchReindex: () => unawaited(_batchReindex(selectedDocs)),
      onBatchCompareWithAi: () => _batchCompareWithAi(selectedDocs),
      onBatchTagAndCollect: () =>
          unawaited(showTagCollectionManagerDialog(context, targetDocumentIds: [for (final d in selectedDocs) d.id])),
      onBatchExclude: () => unawaited(_batchExclude(selectedDocs)),
      onOpenDocument: (doc, folderName) => unawaited(_openDocumentInspector(doc, folderName)),
      onToggleDocSelected: _toggleDocSelected,
      onShowDocContextMenu: (pos, doc, folderName) => unawaited(_showDocContextMenu(pos, doc, folderName)),
      onRetryIndex: (doc) => unawaited(_reindexSingleDoc(doc)),
    );

    final foldersBody = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tabSwitcher,
        pinnedBanners,
        Expanded(
          child: FoldersTabView(
            foldersAsync: foldersAsync,
            bottomPadding: bottomPadding,
            onAddFolders: () => unawaited(_addFolders()),
            onScanAndIndex: (folder) => unawaited(_scanAndIndexFolder(folder)),
            onForceReindex: (folder) => unawaited(_scanAndIndexFolder(folder, forceFullReindex: true)),
            onResume: (folder) => unawaited(_resumeFolder(folder)),
            onRegrantAccess: (folder) => unawaited(_regrantFolder(folder)),
            onManageExclusions: (folder) => unawaited(_openExclusionsDialog(folder)),
            onRemove: (folder) => unawaited(_confirmRemoveFolder(folder)),
          ),
        ),
      ],
    );

    return FileDropTarget(
      onPathsDropped: _handleDroppedPaths,
      overlayTitle: 'Drop folders to add to library',
      overlaySubtitle: 'Dropped folders are scanned and indexed locally on your device.',
      overlayIcon: Icons.create_new_folder_rounded,
      child: DocumentFindShortcutScope(
        onFind: () {
          if (activeTab != LibraryTab.files) {
            ref.read(libraryTabProvider.notifier).select(LibraryTab.files);
          }
          _filterFocusNode.requestFocus();
        },
        onEscape: () {
          if (_multiSelectMode) {
            _toggleMultiSelectMode(false);
            return true;
          }
          if (_inspectedDocumentId != null) {
            setState(() => _inspectedDocumentId = null);
            return true;
          }
          if (_hasSearchText || filter.nameQuery.isNotEmpty) {
            _clearSearchQuery();
            return true;
          }
          return false;
        },
        child: Scaffold(
          backgroundColor: colors.ground,
          appBar: AppBar(
            backgroundColor: colors.ground,
            title: Text('Library', style: textTheme.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              if (!highTextScale && isExpanded) ...[
                IconButton(
                  key: const Key('library_knowledge_graph_button'),
                  tooltip: 'Knowledge Graph',
                  icon: const Icon(Icons.hub_rounded),
                  onPressed: () => context.push('/graph'),
                ),
                IconButton(
                  key: const Key('library_activity_timeline_button'),
                  tooltip: 'Activity Timeline',
                  icon: const Icon(Icons.history_rounded),
                  onPressed: () => context.push('/library/activity'),
                ),
                IconButton(
                  key: const Key('library_tags_collections_button'),
                  tooltip: 'Tags & Collections',
                  icon: const Icon(Icons.bookmarks_rounded),
                  onPressed: () => unawaited(showTagCollectionManagerDialog(context)),
                ),
              ] else
                PopupMenuButton<String>(
                  key: const Key('library_knowledge_overflow_menu'),
                  tooltip: 'Knowledge & Discovery',
                  icon: const Icon(Icons.bookmarks_rounded),
                  onSelected: (action) {
                    switch (action) {
                      case 'graph':
                        context.push('/graph');
                      case 'activity':
                        context.push('/library/activity');
                      case 'tags':
                        unawaited(showTagCollectionManagerDialog(context));
                      case 'study':
                        context.push('/study');
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'tags', child: Text('Tags & Collections')),
                    PopupMenuItem(value: 'graph', child: Text('Knowledge Graph')),
                    PopupMenuItem(value: 'activity', child: Text('Activity Timeline')),
                    PopupMenuItem(value: 'study', child: Text('Study Deck')),
                  ],
                ),
              if (stats.totalDocuments >= 2)
                if (highTextScale || !isExpanded)
                  IconButton(
                    key: const Key('library_find_duplicates_button'),
                    tooltip: 'Find duplicates',
                    icon: const Icon(Icons.file_copy_rounded),
                    onPressed: () => context.push('/library/duplicates'),
                  )
                else
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: ShadButton.ghost(
                      key: const Key('library_find_duplicates_button'),
                      size: ShadButtonSize.sm,
                      leading: const Icon(Icons.file_copy_rounded, size: AppIconSize.control),
                      onPressed: () => context.push('/library/duplicates'),
                      child: const Text('Duplicates'),
                    ),
                  ),
              if (activeTab == LibraryTab.files && docsList.isNotEmpty)
                if (highTextScale || !isExpanded)
                  IconButton(
                    key: const Key('documents_toggle_multiselect'),
                    tooltip: _multiSelectMode ? 'Done selecting' : 'Select files',
                    icon: Icon(_multiSelectMode ? Icons.close_rounded : Icons.checklist_rounded),
                    onPressed: () => _toggleMultiSelectMode(),
                  )
                else
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: ShadButton.ghost(
                      key: const Key('documents_toggle_multiselect'),
                      size: ShadButtonSize.sm,
                      leading: Icon(_multiSelectMode ? Icons.close_rounded : Icons.checklist_rounded, size: AppIconSize.control),
                      onPressed: () => _toggleMultiSelectMode(),
                      child: Text(_multiSelectMode ? 'Done' : 'Select'),
                    ),
                  ),
              if (activeTab == LibraryTab.folders && folders.isNotEmpty)
                _IndexAllAppBarAction(largeText: largeText || highTextScale, onIndexAll: () => unawaited(_indexAll())),
              if (largeText || highTextScale)
                IconButton(
                  key: const Key('folders_add_button'),
                  tooltip: 'Add folder',
                  icon: const Icon(Icons.create_new_folder_rounded),
                  onPressed: isPickingFolder ? null : () => unawaited(_addFolders()),
                )
              else
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 16),
                  child: ShadButton(
                    key: const Key('folders_add_button'),
                    size: ShadButtonSize.sm,
                    enabled: !isPickingFolder,
                    leading: const Icon(Icons.create_new_folder_rounded, size: AppIconSize.control),
                    onPressed: () => unawaited(_addFolders()),
                    child: const Text('Add folder'),
                  ),
                ),
            ],
          ),
          body: activeTab == LibraryTab.folders
              ? CenteredPageBody(child: foldersBody)
              : (canSplit && inspectedDoc != null)
              ? SplitPaneLayout(
                  splitterKey: const Key('documents_split_pane_handle'),
                  masterWidth: 460,
                  minMasterWidth: 320,
                  maxMasterWidth: 640,
                  minDetailWidth: 340,
                  masterBackgroundColor: colors.ground,
                  detailBackgroundColor: colors.background,
                  master: filesBody,
                  detail: FileInspectorPane(
                    key: ValueKey('document_inspector_${inspectedDoc.id}'),
                    document: inspectedDoc,
                    folderName: folderNamesById[inspectedDoc.folderId] ?? 'Folder',
                    onClose: () => setState(() => _inspectedDocumentId = null),
                  ),
                )
              : CenteredPageBody(child: filesBody),
        ),
      ),
    );
  }
}

class _RequeueSkippedOcrBanner extends ConsumerWidget {
  const _RequeueSkippedOcrBanner({required this.onReindex});

  final VoidCallback onReindex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skippedOcrCount = ref.watch(skippedOcrDocumentsCountProvider);
    final ocrEnabled = ref.watch(ocrSettingsProvider.select((c) => c.enabled));
    final isAnyRunning = ref.watch(indexingSnapshotProvider.select((a) => a.asData?.value.isAnyRunning ?? false));
    final checkOcrForSkipped = skippedOcrCount > 0 && ocrEnabled && !isAnyRunning;
    final ocrStatus = checkOcrForSkipped ? ref.watch(ocrEngineStatusProvider).asData?.value : null;
    if (!checkOcrForSkipped || !(ocrStatus?.isAvailable ?? false)) {
      return const SizedBox.shrink();
    }

    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 0),
      child: DecoratedBox(
        key: const Key('indexing_requeue_skipped_ocr_banner'),
        decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.lg)),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(12),
          child: Row(
            children: [
              Icon(Icons.document_scanner_rounded, size: AppIconSize.control, color: colors.foreground),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Re-index $skippedOcrCount skipped ${skippedOcrCount == 1 ? 'file' : 'files'} with offline OCR',
                  style: textTheme.bodySmall!.copyWith(color: colors.foreground),
                ),
              ),
              const SizedBox(width: 8),
              ShadButton.secondary(
                key: const Key('indexing_requeue_skipped_ocr_button'),
                size: ShadButtonSize.sm,
                onPressed: onReindex,
                child: const Text('Re-index'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IndexAllAppBarAction extends ConsumerWidget {
  const _IndexAllAppBarAction({required this.largeText, required this.onIndexAll});

  final bool largeText;
  final VoidCallback onIndexAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAnyRunning = ref.watch(indexingSnapshotProvider.select((a) => a.asData?.value.isAnyRunning ?? false));
    if (largeText) {
      return IconButton(
        key: const Key('indexing_index_all_button'),
        tooltip: 'Index all folders',
        icon: const Icon(Icons.sync_rounded),
        onPressed: isAnyRunning ? null : onIndexAll,
      );
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: ShadButton.secondary(
        key: const Key('indexing_index_all_button'),
        size: ShadButtonSize.sm,
        enabled: !isAnyRunning,
        leading: const Icon(Icons.sync_rounded, size: AppIconSize.control),
        onPressed: onIndexAll,
        child: const Text('Index all'),
      ),
    );
  }
}

class _LibraryTabBar extends StatelessWidget {
  const _LibraryTabBar({required this.activeTab, required this.fileCount, required this.folderCount, required this.onSelect});

  final LibraryTab activeTab;
  final int fileCount;
  final int folderCount;
  final ValueChanged<LibraryTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    Widget buildTab(LibraryTab tab, String label, IconData icon) {
      final selected = activeTab == tab;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          excludeSemantics: true,
          label: label,
          child: Material(
            key: Key('library_tab_${tab.name}'),
            color: selected ? colors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadii.pill),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onSelect(tab),
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, size: AppIconSize.inline, color: selected ? colors.primaryForeground : colors.mutedForeground),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelLarge!.copyWith(
                            color: selected ? colors.primaryForeground : colors.foreground,
                            leadingDistribution: TextLeadingDistribution.even,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.pill)),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(4),
        child: Row(
          children: [
            buildTab(LibraryTab.files, fileCount > 0 ? 'Files ($fileCount)' : 'Files', Icons.description_rounded),
            buildTab(LibraryTab.folders, folderCount > 0 ? 'Folders ($folderCount)' : 'Folders', Icons.folder_rounded),
          ],
        ),
      ),
    );
  }
}
