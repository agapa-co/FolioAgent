import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/search/entities/document_navigation_target.dart';

/// State for a single open document tab inside the Multi-Tab Document Workspace.
class ViewerTab {
  final String tabId;
  final String documentId;
  final String title;
  final String fileExtension;
  final DocumentNavigationTarget? target;
  final String findQuery;
  final DateTime openedAt;

  const ViewerTab({
    required this.tabId,
    required this.documentId,
    required this.title,
    this.fileExtension = '',
    this.target,
    this.findQuery = '',
    required this.openedAt,
  });

  ViewerTab copyWith({
    String? title,
    String? fileExtension,
    DocumentNavigationTarget? target,
    bool clearTarget = false,
    String? findQuery,
  }) {
    return ViewerTab(
      tabId: tabId,
      documentId: documentId,
      title: title ?? this.title,
      fileExtension: fileExtension ?? this.fileExtension,
      target: clearTarget ? null : (target ?? this.target),
      findQuery: findQuery ?? this.findQuery,
      openedAt: openedAt,
    );
  }
}

/// Multi-tab and side-by-side split workspace state.
class ViewerWorkspaceState {
  final List<ViewerTab> tabs;
  final String? activeTabId;
  final String? secondaryTabId;
  final bool isSplitMode;
  final bool isDiffCompareMode;
  final bool syncScrollEnabled;
  final List<ViewerTab> closedHistory;

  const ViewerWorkspaceState({
    this.tabs = const [],
    this.activeTabId,
    this.secondaryTabId,
    this.isSplitMode = false,
    this.isDiffCompareMode = false,
    this.syncScrollEnabled = false,
    this.closedHistory = const [],
  });

  ViewerTab? get activeTab {
    if (tabs.isEmpty) return null;
    if (activeTabId != null) {
      for (final t in tabs) {
        if (t.tabId == activeTabId) return t;
      }
    }
    return tabs.first;
  }

  ViewerTab? get secondaryTab {
    if (secondaryTabId == null) return null;
    for (final t in tabs) {
      if (t.tabId == secondaryTabId) return t;
    }
    return null;
  }

  bool get canReopenClosedTab => closedHistory.isNotEmpty;

  ViewerWorkspaceState copyWith({
    List<ViewerTab>? tabs,
    String? activeTabId,
    bool clearActiveTab = false,
    String? secondaryTabId,
    bool clearSecondaryTab = false,
    bool? isSplitMode,
    bool? isDiffCompareMode,
    bool? syncScrollEnabled,
    List<ViewerTab>? closedHistory,
  }) {
    return ViewerWorkspaceState(
      tabs: tabs ?? this.tabs,
      activeTabId: clearActiveTab ? null : (activeTabId ?? this.activeTabId),
      secondaryTabId: clearSecondaryTab ? null : (secondaryTabId ?? this.secondaryTabId),
      isSplitMode: isSplitMode ?? this.isSplitMode,
      isDiffCompareMode: isDiffCompareMode ?? this.isDiffCompareMode,
      syncScrollEnabled: syncScrollEnabled ?? this.syncScrollEnabled,
      closedHistory: closedHistory ?? this.closedHistory,
    );
  }
}

/// Manages open document tabs, tab reordering, closed-tab history, side-by-side
/// dual split mode, live diff comparison, and synchronized scrolling.
class ViewerWorkspaceNotifier extends Notifier<ViewerWorkspaceState> {
  static const int _maxClosedHistory = 16;
  int _tabSeq = 0;

  @override
  ViewerWorkspaceState build() => const ViewerWorkspaceState();

  /// Opens [documentId] (reusing an existing tab for the same document unless
  /// it is already docked in the opposite split pane, or creating a new tab).
  ViewerTab openDocument({
    required String documentId,
    String? title,
    String fileExtension = '',
    DocumentNavigationTarget? target,
    bool openInSecondary = false,
  }) {
    final existingIdx = state.tabs.indexWhere((t) => t.documentId == documentId);
    if (existingIdx >= 0) {
      final existing = state.tabs[existingIdx];
      final updated = existing.copyWith(
        title: (title != null && title.isNotEmpty) ? title : existing.title,
        fileExtension: fileExtension.isNotEmpty ? fileExtension : existing.fileExtension,
        target: target,
        clearTarget: target == null,
        findQuery: target?.highlightQuery ?? '',
      );
      final nextTabs = List<ViewerTab>.of(state.tabs)..[existingIdx] = updated;
      if (openInSecondary) {
        state = state.copyWith(tabs: List.unmodifiable(nextTabs), secondaryTabId: updated.tabId, isSplitMode: true);
      } else {
        state = state.copyWith(tabs: List.unmodifiable(nextTabs), activeTabId: updated.tabId);
      }
      return updated;
    }

    final tabId = 'tab_${++_tabSeq}_$documentId';
    final tab = ViewerTab(
      tabId: tabId,
      documentId: documentId,
      title: (title != null && title.isNotEmpty) ? title : documentId,
      fileExtension: fileExtension,
      target: target,
      findQuery: target?.highlightQuery ?? '',
      openedAt: DateTime.now().toUtc(),
    );
    final nextTabs = [...state.tabs, tab];
    if (openInSecondary) {
      state = state.copyWith(
        tabs: List.unmodifiable(nextTabs),
        activeTabId: state.activeTabId ?? tab.tabId,
        secondaryTabId: tab.tabId,
        isSplitMode: true,
      );
    } else {
      state = state.copyWith(tabs: List.unmodifiable(nextTabs), activeTabId: tab.tabId);
    }
    return tab;
  }

  void activateTab(String tabId) {
    if (!state.tabs.any((t) => t.tabId == tabId)) return;
    state = state.copyWith(activeTabId: tabId);
  }

  void dockSecondaryTab(String tabId) {
    if (!state.tabs.any((t) => t.tabId == tabId)) return;
    state = state.copyWith(secondaryTabId: tabId, isSplitMode: true, isDiffCompareMode: false);
  }

  /// Closes [tabId], pushes it onto `closedHistory` for "Reopen closed tab",
  /// and selects the nearest remaining tab.
  void closeTab(String tabId) {
    final idx = state.tabs.indexWhere((t) => t.tabId == tabId);
    if (idx < 0) return;

    final removed = state.tabs[idx];
    final nextTabs = List<ViewerTab>.of(state.tabs)..removeAt(idx);
    final nextClosed = [removed, ...state.closedHistory];
    if (nextClosed.length > _maxClosedHistory) {
      nextClosed.removeRange(_maxClosedHistory, nextClosed.length);
    }

    String? nextActive = state.activeTabId;
    if (nextActive == tabId) {
      if (nextTabs.isEmpty) {
        nextActive = null;
      } else {
        final fallbackIdx = idx >= nextTabs.length ? nextTabs.length - 1 : idx;
        nextActive = nextTabs[fallbackIdx].tabId;
      }
    }

    var nextSecondary = state.secondaryTabId;
    var nextSplit = state.isSplitMode;
    var nextDiff = state.isDiffCompareMode;
    if (nextSecondary == tabId) {
      nextSecondary = _pickAlternateTabId(nextTabs, excludeTabId: nextActive);
      if (nextSecondary == null) {
        nextSplit = false;
        nextDiff = false;
      }
    }
    if (nextTabs.length < 2 && nextDiff) {
      nextDiff = false;
    }

    state = state.copyWith(
      tabs: List.unmodifiable(nextTabs),
      activeTabId: nextActive,
      clearActiveTab: nextActive == null,
      secondaryTabId: nextSecondary,
      clearSecondaryTab: nextSecondary == null,
      isSplitMode: nextSplit,
      isDiffCompareMode: nextDiff,
      closedHistory: List.unmodifiable(nextClosed),
    );
  }

  /// Closes every tab except [keepTabId].
  void closeOtherTabs(String keepTabId) {
    final kept = state.tabs.where((t) => t.tabId == keepTabId).toList();
    if (kept.isEmpty) return;
    final closed = state.tabs.where((t) => t.tabId != keepTabId).toList();
    final nextClosed = [...closed, ...state.closedHistory];
    if (nextClosed.length > _maxClosedHistory) {
      nextClosed.removeRange(_maxClosedHistory, nextClosed.length);
    }
    state = state.copyWith(
      tabs: List.unmodifiable(kept),
      activeTabId: keepTabId,
      clearSecondaryTab: true,
      isSplitMode: false,
      isDiffCompareMode: false,
      closedHistory: List.unmodifiable(nextClosed),
    );
  }

  /// Reopens the most recently closed tab and activates it (`Ctrl/Cmd+Shift+T`).
  ViewerTab? reopenClosedTab() {
    if (state.closedHistory.isEmpty) return null;
    final restored = state.closedHistory.first;
    final remainingClosed = state.closedHistory.sublist(1);
    final alreadyOpen = state.tabs.any((t) => t.documentId == restored.documentId);
    final nextTabs = alreadyOpen ? state.tabs : [...state.tabs, restored];
    final targetId = alreadyOpen ? state.tabs.firstWhere((t) => t.documentId == restored.documentId).tabId : restored.tabId;
    state = state.copyWith(tabs: List.unmodifiable(nextTabs), activeTabId: targetId, closedHistory: List.unmodifiable(remainingClosed));
    return restored;
  }

  void reorderTabs(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= state.tabs.length) return;
    var adjusted = newIndex;
    if (adjusted > oldIndex) adjusted -= 1;
    if (adjusted < 0 || adjusted >= state.tabs.length || adjusted == oldIndex) return;
    final nextTabs = List<ViewerTab>.of(state.tabs);
    final moved = nextTabs.removeAt(oldIndex);
    nextTabs.insert(adjusted, moved);
    state = state.copyWith(tabs: List.unmodifiable(nextTabs));
  }

  void toggleSplitMode() {
    if (state.isSplitMode) {
      state = state.copyWith(isSplitMode: false, isDiffCompareMode: false);
      return;
    }
    final secondary = state.secondaryTabId != null && state.tabs.any((t) => t.tabId == state.secondaryTabId)
        ? state.secondaryTabId
        : (_pickAlternateTabId(state.tabs, excludeTabId: state.activeTabId) ?? state.activeTabId);
    state = state.copyWith(isSplitMode: true, secondaryTabId: secondary);
  }

  void closeSecondaryPane() {
    state = state.copyWith(isSplitMode: false, isDiffCompareMode: false);
  }

  void toggleDiffCompareMode() {
    if (state.isDiffCompareMode) {
      state = state.copyWith(isDiffCompareMode: false);
      return;
    }
    final alt = state.secondaryTabId != null && state.secondaryTabId != state.activeTabId
        ? state.secondaryTabId
        : _pickAlternateTabId(state.tabs, excludeTabId: state.activeTabId);
    if (alt == null) return;
    state = state.copyWith(isSplitMode: true, secondaryTabId: alt, isDiffCompareMode: true);
  }

  void toggleSyncScroll() {
    state = state.copyWith(syncScrollEnabled: !state.syncScrollEnabled);
  }

  /// Updates tab title & extension once the document metadata loads.
  void updateTabMetadata(String documentId, {required String title, required String fileExtension}) {
    var changed = false;
    final nextTabs = [
      for (final t in state.tabs)
        if (t.documentId == documentId && (t.title != title || t.fileExtension != fileExtension)) ...[
          (() {
            changed = true;
            return t.copyWith(title: title, fileExtension: fileExtension);
          })(),
        ] else
          t,
    ];
    if (changed) {
      state = state.copyWith(tabs: List.unmodifiable(nextTabs));
    }
  }

  void updateTabFindQuery(String tabId, String query) {
    final idx = state.tabs.indexWhere((t) => t.tabId == tabId);
    if (idx < 0 || state.tabs[idx].findQuery == query) return;
    final nextTabs = List<ViewerTab>.of(state.tabs)..[idx] = state.tabs[idx].copyWith(findQuery: query);
    state = state.copyWith(tabs: List.unmodifiable(nextTabs));
  }

  static String? _pickAlternateTabId(List<ViewerTab> tabs, {String? excludeTabId}) {
    for (final t in tabs) {
      if (t.tabId != excludeTabId) return t.tabId;
    }
    return null;
  }
}

final viewerWorkspaceProvider = NotifierProvider<ViewerWorkspaceNotifier, ViewerWorkspaceState>(ViewerWorkspaceNotifier.new);
