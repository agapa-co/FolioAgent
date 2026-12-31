import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/widgets/overlays/context_menu.dart';
import 'package:folio_agent/application/core/widgets/layout/split_pane_layout.dart';
import 'package:folio_agent/application/pages/library/widgets/document_diff_view.dart';
import 'package:folio_agent/application/pages/viewer/document_viewer_screen.dart';
import 'package:folio_agent/application/pages/viewer/panels/knowledge_annotation_panel.dart';
import 'package:folio_agent/application/pages/viewer/panels/related_documents_panel.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/entities/document_navigation_target.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/viewer/viewer_workspace_provider.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Multi-tab and side-by-side dual-split Document Viewer Workspace.
///
/// - On expanded layouts (`>= 720dp`), displays a compact horizontal tab strip
/// with click-to-switch, middle-click close, drag-to-reorder, `Ctrl/Cmd+W`
/// close, and `Ctrl/Cmd+Shift+T` reopen closed tab.
/// - On wide layouts (`>= 960dp`), enables Side-by-Side Dual Split Mode using
/// [SplitPaneLayout] so users can dock a second open tab or a live
/// [DocumentDiffView] beside the primary document with optional synchronized scrolling.
class ViewerWorkspaceScreen extends ConsumerStatefulWidget {
  const ViewerWorkspaceScreen({super.key, required this.documentId, this.initialTarget});

  final String documentId;
  final DocumentNavigationTarget? initialTarget;

  @override
  ConsumerState<ViewerWorkspaceScreen> createState() => _ViewerWorkspaceScreenState();
}

class _ViewerWorkspaceScreenState extends ConsumerState<ViewerWorkspaceScreen> {
  final ValueNotifier<double> _syncScrollFraction = ValueNotifier<double>(0.0);
  bool _showKnowledgePanel = false;
  bool _showRelatedPanel = false;
  IndexedDocument? _loadedPrimaryDocument;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleWorkspaceShortcuts);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(viewerWorkspaceProvider.notifier).openDocument(documentId: widget.documentId, target: widget.initialTarget);
    });
  }

  @override
  void didUpdateWidget(covariant ViewerWorkspaceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.documentId != widget.documentId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(viewerWorkspaceProvider.notifier).openDocument(documentId: widget.documentId, target: widget.initialTarget);
      });
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleWorkspaceShortcuts);
    _syncScrollFraction.dispose();
    super.dispose();
  }

  bool _handleWorkspaceShortcuts(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;

    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    final hasCtrlOrMeta =
        pressed.contains(LogicalKeyboardKey.controlLeft) ||
        pressed.contains(LogicalKeyboardKey.controlRight) ||
        pressed.contains(LogicalKeyboardKey.metaLeft) ||
        pressed.contains(LogicalKeyboardKey.metaRight);
    final hasShift = pressed.contains(LogicalKeyboardKey.shiftLeft) || pressed.contains(LogicalKeyboardKey.shiftRight);
    if (!hasCtrlOrMeta) return false;

    final notifier = ref.read(viewerWorkspaceProvider.notifier);
    final ws = ref.read(viewerWorkspaceProvider);

    // Ctrl/Cmd+W: close active tab (or exit viewer when last tab closes).
    if (!hasShift && event.logicalKey == LogicalKeyboardKey.keyW) {
      final active = ws.activeTab;
      if (active != null) {
        _closeTabOrPop(active.tabId);
        return true;
      }
    }

    // Ctrl/Cmd+Shift+T: reopen most recently closed tab.
    if (hasShift && event.logicalKey == LogicalKeyboardKey.keyT && ws.canReopenClosedTab) {
      notifier.reopenClosedTab();
      return true;
    }

    // Ctrl/Cmd+\: toggle side-by-side split pane on wide windows.
    if (!hasShift && event.logicalKey == LogicalKeyboardKey.backslash && MediaQuery.sizeOf(context).width >= 960) {
      notifier.toggleSplitMode();
      return true;
    }

    return false;
  }

  void _closeTabOrPop(String tabId) {
    final notifier = ref.read(viewerWorkspaceProvider.notifier);
    notifier.closeTab(tabId);
    final remaining = ref.read(viewerWorkspaceProvider).tabs;
    if (remaining.isEmpty && mounted) {
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/search');
      }
    }
  }

  Future<void> _showTabContextMenu(Offset pos, ViewerTab tab, ViewerWorkspaceState ws) async {
    final canSplit = MediaQuery.sizeOf(context).width >= 960;
    final action = await showInkContextMenu<String>(
      context,
      globalPosition: pos,
      actions: [
        if (canSplit)
          const InkContextMenuAction(value: 'dock_split', label: 'Dock in side-by-side pane', icon: Icons.vertical_split_rounded),
        const InkContextMenuAction(value: 'close', label: 'Close tab', icon: Icons.close_rounded),
        if (ws.tabs.length > 1)
          const InkContextMenuAction(value: 'close_others', label: 'Close other tabs', icon: Icons.tab_unselected_rounded),
      ],
    );
    if (!mounted || action == null) return;
    final notifier = ref.read(viewerWorkspaceProvider.notifier);
    switch (action) {
      case 'dock_split':
        notifier.dockSecondaryTab(tab.tabId);
      case 'close':
        _closeTabOrPop(tab.tabId);
      case 'close_others':
        notifier.closeOtherTabs(tab.tabId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final ws = ref.watch(viewerWorkspaceProvider);
    final notifier = ref.read(viewerWorkspaceProvider.notifier);
    final width = MediaQuery.sizeOf(context).width;
    final showTabStrip = width >= AppBreakpoints.expanded && ws.tabs.isNotEmpty;
    final canSplit = width >= 960;
    final activeTab = ws.activeTab;
    final activeDocId = activeTab?.documentId ?? widget.documentId;
    final activeTarget = activeTab != null && activeTab.documentId == widget.documentId
        ? activeTab.target
        : (activeTab?.target ?? widget.initialTarget);

    final primaryViewer = DocumentViewerScreen(
      key: ValueKey('workspace_primary_$activeDocId'),
      documentId: activeDocId,
      initialTarget: activeTarget,
      initialFindQuery: activeTab?.findQuery,
      onFindQueryChanged: activeTab == null ? null : (q) => notifier.updateTabFindQuery(activeTab.tabId, q),
      syncScrollFraction: _syncScrollFraction,
      syncScrollEnabled: ws.isSplitMode && !ws.isDiffCompareMode && ws.syncScrollEnabled,
      onDocumentLoaded: (doc) {
        if (_loadedPrimaryDocument?.id != doc.id) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _loadedPrimaryDocument = doc);
          });
        }
        notifier.updateTabMetadata(doc.id, title: doc.fileName, fileExtension: doc.fileExtension);
      },
    );

    final showDualSplit = canSplit && ws.isSplitMode && ws.secondaryTab != null;

    Widget content;
    if (showDualSplit) {
      final secondaryTab = ws.secondaryTab!;
      final secondaryPane = ws.isDiffCompareMode && activeTab != null && activeTab.documentId != secondaryTab.documentId
          ? _LiveSplitDiffPane(docIdA: activeTab.documentId, docIdB: secondaryTab.documentId, onCloseDiff: notifier.toggleDiffCompareMode)
          : _SecondarySplitPane(
              tabs: ws.tabs,
              secondaryTab: secondaryTab,
              syncScrollFraction: _syncScrollFraction,
              syncScrollEnabled: ws.syncScrollEnabled,
              onSelectTab: notifier.dockSecondaryTab,
              onCloseSplit: notifier.closeSecondaryPane,
              onFindQueryChanged: (q) => notifier.updateTabFindQuery(secondaryTab.tabId, q),
              onDocumentLoaded: (doc) => notifier.updateTabMetadata(doc.id, title: doc.fileName, fileExtension: doc.fileExtension),
            );

      content = SplitPaneLayout(
        splitterKey: const Key('viewer_dual_split_handle'),
        masterWidth: width * 0.5,
        minMasterWidth: 360,
        maxMasterWidth: width - 360,
        minDetailWidth: 360,
        masterBackgroundColor: colors.background,
        detailBackgroundColor: colors.background,
        master: primaryViewer,
        detail: secondaryPane,
      );
    } else {
      content = primaryViewer;
    }

    if ((_showKnowledgePanel || _showRelatedPanel) && _loadedPrimaryDocument != null) {
      content = Row(
        children: [
          Expanded(child: content),
          SizedBox(
            width: width >= 960 ? 320 : 280,
            child: _showRelatedPanel
                ? RelatedDocumentsPanel(
                    document: _loadedPrimaryDocument!,
                    onOpenDocument: (docId) => notifier.openDocument(documentId: docId),
                    onClose: () => setState(() => _showRelatedPanel = false),
                  )
                : KnowledgeAnnotationPanel(
                    document: _loadedPrimaryDocument!,
                    onNavigateToAnchor: (target) {
                      notifier.openDocument(documentId: target.documentId, target: target);
                    },
                    onExportMarkdown: (suggestedName, markdown) async {
                      final saver = ref.read(markdownFileSaverProvider);
                      await saver(suggestedName: suggestedName, content: markdown);
                    },
                    onClose: () => setState(() => _showKnowledgePanel = false),
                  ),
          ),
        ],
      );
    }

    return Material(
      color: colors.ground,
      child: SafeArea(
        bottom: false,
        top: showTabStrip,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showTabStrip)
              _WorkspaceTabStrip(
                state: ws,
                canSplit: canSplit,
                showKnowledgePanel: _showKnowledgePanel,
                showRelatedPanel: _showRelatedPanel,
                onActivateTab: notifier.activateTab,
                onCloseTab: _closeTabOrPop,
                onReorderTabs: notifier.reorderTabs,
                onReopenClosed: notifier.reopenClosedTab,
                onToggleSplit: notifier.toggleSplitMode,
                onToggleDiff: notifier.toggleDiffCompareMode,
                onToggleSyncScroll: notifier.toggleSyncScroll,
                onToggleKnowledgePanel: () => setState(() {
                  _showKnowledgePanel = !_showKnowledgePanel;
                  if (_showKnowledgePanel) _showRelatedPanel = false;
                }),
                onToggleRelatedPanel: () => setState(() {
                  _showRelatedPanel = !_showRelatedPanel;
                  if (_showRelatedPanel) _showKnowledgePanel = false;
                }),
                onTabContextMenu: (pos, tab) => unawaited(_showTabContextMenu(pos, tab, ws)),
              ),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }
}

class _WorkspaceTabStrip extends StatelessWidget {
  const _WorkspaceTabStrip({
    required this.state,
    required this.canSplit,
    required this.showKnowledgePanel,
    required this.showRelatedPanel,
    required this.onActivateTab,
    required this.onCloseTab,
    required this.onReorderTabs,
    required this.onReopenClosed,
    required this.onToggleSplit,
    required this.onToggleDiff,
    required this.onToggleSyncScroll,
    required this.onToggleKnowledgePanel,
    required this.onToggleRelatedPanel,
    required this.onTabContextMenu,
  });

  final ViewerWorkspaceState state;
  final bool canSplit;
  final bool showKnowledgePanel;
  final bool showRelatedPanel;
  final ValueChanged<String> onActivateTab;
  final ValueChanged<String> onCloseTab;
  final void Function(int oldIndex, int newIndex) onReorderTabs;
  final VoidCallback onReopenClosed;
  final VoidCallback onToggleSplit;
  final VoidCallback onToggleDiff;
  final VoidCallback onToggleSyncScroll;
  final VoidCallback onToggleKnowledgePanel;
  final VoidCallback onToggleRelatedPanel;
  final void Function(Offset pos, ViewerTab tab) onTabContextMenu;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final canDiff = canSplit && state.tabs.length >= 2;

    return Container(
      key: const Key('viewer_workspace_tab_strip'),
      height: 44,
      decoration: BoxDecoration(
        color: colors.ground,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: ReorderableListView.builder(
              scrollDirection: Axis.horizontal,
              buildDefaultDragHandles: false,
              itemCount: state.tabs.length,
              onReorderItem: (oldIndex, newIndex) => onReorderTabs(oldIndex, newIndex > oldIndex ? newIndex + 1 : newIndex),
              itemBuilder: (context, index) {
                final tab = state.tabs[index];
                final isActive = tab.tabId == state.activeTabId;
                final isSecondary = state.isSplitMode && tab.tabId == state.secondaryTabId;

                return ReorderableDragStartListener(
                  key: ValueKey('viewer_tab_${tab.tabId}'),
                  index: index,
                  child: Listener(
                    onPointerDown: (event) {
                      if (event.buttons == kMiddleMouseButton) {
                        onCloseTab(tab.tabId);
                      }
                    },
                    child: GestureDetector(
                      onSecondaryTapUp: (details) => onTabContextMenu(details.globalPosition, tab),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(end: 4, top: 4, bottom: 4),
                        child: Material(
                          color: isActive ? colors.card : (isSecondary ? colors.secondary : Colors.transparent),
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => onActivateTab(tab.tabId),
                            borderRadius: BorderRadius.circular(AppRadii.md),
                            child: Container(
                              constraints: const BoxConstraints(maxWidth: 220, minWidth: 96),
                              padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 4, 0),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(AppRadii.md),
                                border: Border.all(color: isActive ? colors.border : Colors.transparent),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _iconForExt(tab.fileExtension),
                                    size: AppIconSize.inline,
                                    color: isActive ? colors.foreground : colors.mutedForeground,
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      tab.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.labelMedium!.copyWith(
                                        color: isActive ? colors.foreground : colors.mutedForeground,
                                        fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  InkWell(
                                    key: Key('viewer_tab_close_${tab.tabId}'),
                                    borderRadius: BorderRadius.circular(AppRadii.pill),
                                    onTap: () => onCloseTab(tab.tabId),
                                    child: Padding(
                                      padding: const EdgeInsetsDirectional.all(4),
                                      child: Icon(Icons.close_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (state.canReopenClosedTab)
            IconButton(
              key: const Key('viewer_reopen_closed_tab'),
              tooltip: 'Reopen closed tab (Ctrl+Shift+T)',
              icon: Icon(Icons.restore_rounded, size: AppIconSize.control, color: colors.mutedForeground),
              onPressed: onReopenClosed,
            ),
          if (canSplit && state.isSplitMode && !state.isDiffCompareMode)
            IconButton(
              key: const Key('viewer_sync_scroll_toggle'),
              tooltip: state.syncScrollEnabled ? 'Disable synchronized scrolling' : 'Enable synchronized scrolling',
              icon: Icon(
                Icons.sync_rounded,
                size: AppIconSize.control,
                color: state.syncScrollEnabled ? colors.primary : colors.mutedForeground,
              ),
              onPressed: onToggleSyncScroll,
            ),
          if (canDiff)
            IconButton(
              key: const Key('viewer_split_diff_toggle'),
              tooltip: state.isDiffCompareMode ? 'Exit live diff comparison' : 'Compare open tabs (Diff)',
              icon: Icon(
                Icons.compare_arrows_rounded,
                size: AppIconSize.control,
                color: state.isDiffCompareMode ? colors.primary : colors.mutedForeground,
              ),
              onPressed: onToggleDiff,
            ),
          IconButton(
            key: const Key('viewer_knowledge_panel_toggle'),
            tooltip: showKnowledgePanel ? 'Hide Active Reading notes' : 'Active Reading notes, bookmarks & tags',
            icon: Icon(
              Icons.bookmarks_rounded,
              size: AppIconSize.control,
              color: showKnowledgePanel ? colors.primary : colors.mutedForeground,
            ),
            onPressed: onToggleKnowledgePanel,
          ),
          IconButton(
            key: const Key('viewer_related_panel_toggle'),
            tooltip: showRelatedPanel ? 'Hide Related Across Library' : 'Related Across Library',
            icon: Icon(Icons.hub_rounded, size: AppIconSize.control, color: showRelatedPanel ? colors.primary : colors.mutedForeground),
            onPressed: onToggleRelatedPanel,
          ),
          if (canSplit)
            IconButton(
              key: const Key('viewer_split_mode_toggle'),
              tooltip: state.isSplitMode ? 'Close side-by-side split' : 'Side-by-side split view (Ctrl+\\)',
              icon: Icon(
                Icons.vertical_split_rounded,
                size: AppIconSize.control,
                color: state.isSplitMode ? colors.primary : colors.mutedForeground,
              ),
              onPressed: onToggleSplit,
            ),
        ],
      ),
    );
  }

  static IconData _iconForExt(String ext) {
    return switch (ext.toLowerCase()) {
      'pdf' => Icons.picture_as_pdf_rounded,
      'md' || 'markdown' => Icons.article_rounded,
      'csv' || 'tsv' || 'xlsx' || 'xlsm' => Icons.table_chart_rounded,
      'pptx' => Icons.slideshow_rounded,
      'epub' => Icons.menu_book_rounded,
      'png' || 'jpg' || 'jpeg' || 'webp' || 'bmp' || 'tif' || 'tiff' => Icons.image_rounded,
      'cs' ||
      'dart' ||
      'rs' ||
      'ts' ||
      'tsx' ||
      'js' ||
      'jsx' ||
      'py' ||
      'go' ||
      'java' ||
      'kt' ||
      'swift' ||
      'cpp' ||
      'c' ||
      'h' ||
      'sql' ||
      'json' ||
      'yaml' ||
      'toml' => Icons.code_rounded,
      _ => Icons.description_rounded,
    };
  }
}

class _SecondarySplitPane extends StatelessWidget {
  const _SecondarySplitPane({
    required this.tabs,
    required this.secondaryTab,
    required this.syncScrollFraction,
    required this.syncScrollEnabled,
    required this.onSelectTab,
    required this.onCloseSplit,
    required this.onFindQueryChanged,
    required this.onDocumentLoaded,
  });

  final List<ViewerTab> tabs;
  final ViewerTab secondaryTab;
  final ValueNotifier<double> syncScrollFraction;
  final bool syncScrollEnabled;
  final ValueChanged<String> onSelectTab;
  final VoidCallback onCloseSplit;
  final ValueChanged<String> onFindQueryChanged;
  final ValueChanged<IndexedDocument> onDocumentLoaded;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      key: const Key('viewer_secondary_split_pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: colors.ground,
          padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 8, 4),
          child: Row(
            children: [
              Icon(Icons.vertical_split_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    key: const Key('viewer_secondary_tab_selector'),
                    isExpanded: true,
                    isDense: true,
                    value: secondaryTab.tabId,
                    items: [
                      for (final t in tabs)
                        DropdownMenuItem(
                          value: t.tabId,
                          child: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.labelMedium),
                        ),
                    ],
                    onChanged: (next) {
                      if (next != null) onSelectTab(next);
                    },
                  ),
                ),
              ),
              IconButton(
                key: const Key('viewer_close_secondary_split'),
                tooltip: 'Close split pane',
                icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                onPressed: onCloseSplit,
              ),
            ],
          ),
        ),
        Expanded(
          child: DocumentViewerScreen(
            key: ValueKey('workspace_secondary_${secondaryTab.tabId}'),
            documentId: secondaryTab.documentId,
            initialTarget: secondaryTab.target,
            initialFindQuery: secondaryTab.findQuery,
            onFindQueryChanged: onFindQueryChanged,
            syncScrollFraction: syncScrollFraction,
            syncScrollEnabled: syncScrollEnabled,
            onDocumentLoaded: onDocumentLoaded,
          ),
        ),
      ],
    );
  }
}

class _LiveSplitDiffPane extends ConsumerWidget {
  const _LiveSplitDiffPane({required this.docIdA, required this.docIdB, required this.onCloseDiff});

  final String docIdA;
  final String docIdB;
  final VoidCallback onCloseDiff;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final docRepo = ref.watch(documentRepositoryProvider);
    final folderRepo = ref.watch(folderRepositoryProvider);

    return FutureBuilder<DuplicateGroup?>(
      future: () async {
        final docA = await docRepo.getDocumentById(docIdA);
        final docB = await docRepo.getDocumentById(docIdB);
        if (docA == null || docB == null) return null;
        final folderA = await folderRepo.getFolderById(docA.folderId);
        final folderB = await folderRepo.getFolderById(docB.folderId);
        return DuplicateGroup(
          id: 'split_diff_${docA.id}_${docB.id}',
          matchKind: DuplicateMatchKind.nearDuplicate,
          similarity: 0.5,
          members: [
            DuplicateMember(document: docA, folderName: folderA?.displayName ?? 'Folder', isRecommendedKeep: false),
            DuplicateMember(document: docB, folderName: folderB?.displayName ?? 'Folder', isRecommendedKeep: true),
          ],
        );
      }(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final group = snapshot.data;
        if (group == null) {
          return const Center(child: Text('Unable to load documents for comparison.'));
        }
        return DocumentDiffView(
          key: const Key('viewer_live_diff_pane'),
          group: group,
          busyDocumentIds: const {},
          onExcludeDocument: (_) async {},
          onDeleteDocument: (_) async {},
          onClose: onCloseDiff,
        );
      },
    );
  }
}
