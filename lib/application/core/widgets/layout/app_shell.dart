import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/widgets/components/app_badge.dart';
import 'package:folio_agent/application/core/widgets/components/app_logo.dart';
import 'package:folio_agent/application/core/widgets/overlays/command_palette_dialog.dart';
import 'package:folio_agent/application/core/widgets/layout/dock.dart';
import 'package:folio_agent/application/core/widgets/status/live_pulse_dot.dart';
import 'package:folio_agent/application/core/widgets/overlays/quick_capture_sheet.dart';
import 'package:folio_agent/application/core/widgets/overlays/quick_search_overlay.dart';
import 'package:folio_agent/domain/documents/entities/library_stats.dart';
import 'package:folio_agent/domain/platform/i_background_job_runner.dart';
import 'package:folio_agent/domain/platform/shared_capture.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/library/folders_notifier.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/library/share_capture_providers.dart';
import 'package:folio_agent/providers/ui/sidebar_collapsed_provider.dart';
import 'package:folio_agent/providers/system/update_providers.dart';
import 'package:folio_agent/services/indexing/indexing_pipeline.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';

/// Canonical branch indices for [StatefulShellRoute.indexedStack].
class AppBranchIndex {
  AppBranchIndex._();

  static const int search = 0;
  static const int library = 1;
  static const int assistant = 2;
  static const int settings = 3;

  /// Top-level mobile Dock tabs mapped 1:1 to their corresponding shell branch index.
  static const List<int> compactDockBranches = [search, library, assistant, settings];
}

class _SidebarEntry {
  const _SidebarEntry({
    required this.branchIndex,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.shortcutHint,
  });

  final int branchIndex;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String shortcutHint;
}

const _sidebarEntries = <_SidebarEntry>[
  _SidebarEntry(
    branchIndex: AppBranchIndex.search,
    label: 'Search',
    icon: Icons.search_rounded,
    selectedIcon: Icons.search_rounded,
    shortcutHint: 'Ctrl+K',
  ),
  _SidebarEntry(
    branchIndex: AppBranchIndex.library,
    label: 'Library',
    icon: Icons.folder_copy_rounded,
    selectedIcon: Icons.folder_copy_rounded,
    shortcutHint: 'Ctrl+2',
  ),
  _SidebarEntry(
    branchIndex: AppBranchIndex.assistant,
    label: 'Assistant',
    icon: Icons.auto_awesome_rounded,
    selectedIcon: Icons.auto_awesome_rounded,
    shortcutHint: 'Ctrl+3',
  ),
  _SidebarEntry(
    branchIndex: AppBranchIndex.settings,
    label: 'Settings',
    icon: Icons.settings_rounded,
    selectedIcon: Icons.settings_rounded,
    shortcutHint: 'Ctrl+4',
  ),
];

const _compactDestinations = <DockDestination>[
  DockDestination(icon: Icons.search_rounded, selectedIcon: Icons.search_rounded, label: 'Search'),
  DockDestination(icon: Icons.folder_copy_rounded, selectedIcon: Icons.folder_copy_rounded, label: 'Library'),
  DockDestination(icon: Icons.auto_awesome_rounded, selectedIcon: Icons.auto_awesome_rounded, label: 'Assistant'),
  DockDestination(icon: Icons.settings_rounded, selectedIcon: Icons.settings_rounded, label: 'Settings'),
];

/// Adaptive Ink Design System 4-tab shell.
///
/// - **Compact (`< 720dp`):** Floating opaque [Dock] with 4 destinations
/// (`Search`, `Library`, `Assistant`, `Settings`). Hidden on pushed
/// Settings sub-pages so drill-in screens get full vertical room.
/// - **Expanded (`>= 720dp`):** Persistent flat sidebar listing the same 4
/// destinations plus a live background-task/indexing status chip whenever
/// work is active or queued. Collapsible to a compact icon-only rail
/// (`AppLayout.collapsedNavigationRailWidth`) via the toggle button or
/// `Ctrl/Cmd+B`.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell, required this.currentPath});

  final StatefulNavigationShell navigationShell;
  final String currentPath;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const Duration _exitConfirmWindow = Duration(seconds: 2);
  static const int _maxBranchHistory = 32;

  late int _currentBranch;
  final List<int> _branchHistory = <int>[];
  bool _isNavigatingBack = false;
  bool _exitConfirmationPending = false;
  bool _isCommandPaletteOpen = false;
  bool _isQuickSearchOpen = false;
  String? _presentedShareId;
  Timer? _exitConfirmTimer;
  StreamSubscription<String>? _trayEventSub;

  @override
  void initState() {
    super.initState();
    _currentBranch = widget.navigationShell.currentIndex;
    HardwareKeyboard.instance.addHandler(_handleGlobalCommandPaletteKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(indexingControllerProvider.notifier).recoverInterruptedJobsIfNeeded());
      if (isDesktop) {
        final tray = ref.read(desktopTrayHotkeyServiceProvider);
        tray.attachListener();
        _trayEventSub = tray.events.listen((action) {
          if (!mounted) return;
          if (action == 'show_quick_search') {
            unawaited(_openQuickSearchOverlay());
          }
        });
      }
    });
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextBranch = widget.navigationShell.currentIndex;
    if (nextBranch != _currentBranch) {
      if (_isNavigatingBack) {
        _isNavigatingBack = false;
      } else if (nextBranch == AppBranchIndex.search) {
        _branchHistory.clear();
      } else if (_branchHistory.isEmpty || _branchHistory.last != _currentBranch) {
        _branchHistory.add(_currentBranch);
        if (_branchHistory.length > _maxBranchHistory) {
          _branchHistory.removeAt(0);
        }
      }
      _currentBranch = nextBranch;
      _resetExitConfirmation();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalCommandPaletteKey);
    unawaited(_trayEventSub?.cancel());
    _exitConfirmTimer?.cancel();
    super.dispose();
  }

  bool _handleGlobalCommandPaletteKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    final hasCtrlOrMeta =
        pressed.contains(LogicalKeyboardKey.controlLeft) ||
        pressed.contains(LogicalKeyboardKey.controlRight) ||
        pressed.contains(LogicalKeyboardKey.metaLeft) ||
        pressed.contains(LogicalKeyboardKey.metaRight);
    final hasShift = pressed.contains(LogicalKeyboardKey.shiftLeft) || pressed.contains(LogicalKeyboardKey.shiftRight);
    final hasAlt = pressed.contains(LogicalKeyboardKey.altLeft) || pressed.contains(LogicalKeyboardKey.altRight);
    if (!_isCommandPaletteOpen && hasCtrlOrMeta && hasShift && event.logicalKey == LogicalKeyboardKey.keyP) {
      unawaited(_openCommandPalette());
      return true;
    }
    if (!_isQuickSearchOpen && !hasCtrlOrMeta && hasAlt && event.logicalKey == LogicalKeyboardKey.space) {
      unawaited(_openQuickSearchOverlay());
      return true;
    }
    return false;
  }

  Future<void> _openQuickSearchOverlay() async {
    if (_isQuickSearchOpen || !mounted) return;
    _isQuickSearchOpen = true;
    try {
      await showQuickSearchOverlay(context);
    } finally {
      _isQuickSearchOpen = false;
    }
  }

  Future<void> _openCommandPalette() async {
    if (_isCommandPaletteOpen || !mounted) return;
    _isCommandPaletteOpen = true;
    try {
      await showCommandPaletteDialog(context, onSelectBranch: _selectBranch);
    } finally {
      _isCommandPaletteOpen = false;
    }
  }

  void _resetExitConfirmation() {
    _exitConfirmTimer?.cancel();
    _exitConfirmTimer = null;
    if (_exitConfirmationPending) {
      _exitConfirmationPending = false;
    }
  }

  void _handleBackPressed() {
    if (!context.isExpanded && widget.currentPath.startsWith('/settings/')) {
      context.go('/settings');
      return;
    }

    while (_branchHistory.isNotEmpty && _branchHistory.last == _currentBranch) {
      _branchHistory.removeLast();
    }

    if (_branchHistory.isNotEmpty) {
      final previousBranch = _branchHistory.removeLast();
      _isNavigatingBack = true;
      _resetExitConfirmation();
      widget.navigationShell.goBranch(previousBranch);
      return;
    }

    if (_currentBranch != AppBranchIndex.search) {
      _isNavigatingBack = true;
      _resetExitConfirmation();
      widget.navigationShell.goBranch(AppBranchIndex.search);
      return;
    }

    setState(() {
      _exitConfirmationPending = true;
    });
    _exitConfirmTimer?.cancel();
    _exitConfirmTimer = Timer(_exitConfirmWindow, () {
      if (!mounted) return;
      setState(() {
        _exitConfirmationPending = false;
        _exitConfirmTimer = null;
      });
    });
    showAppToast('Press back again to exit', duration: _exitConfirmWindow);
  }

  void _selectBranch(int branchIndex) {
    widget.navigationShell.goBranch(branchIndex, initialLocation: branchIndex == widget.navigationShell.currentIndex);
  }

  @override
  Widget build(BuildContext context) {
    final navigationShell = widget.navigationShell;
    final hasAvailableUpdate = ref.watch(appUpdateProvider.select((s) => s.hasAvailableUpdate));
    ref.listen<SharedCapturePayload?>(pendingSharedCaptureProvider, (previous, next) {
      if (next == null || next.isEmpty || _presentedShareId == next.id) return;
      _presentedShareId = next.id;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await showQuickCaptureSheet(context, payload: next, onSelectBranch: _selectBranch);
        if (mounted) {
          ref.read(pendingSharedCaptureProvider.notifier).dismiss();
          _presentedShareId = null;
        }
      });
    });
    Widget shellBody;
    if (context.isExpanded) {
      shellBody = _ExpandedShell(
        currentBranch: navigationShell.currentIndex,
        currentPath: widget.currentPath,
        onSelectBranch: _selectBranch,
        onOpenCommandPalette: () => unawaited(_openCommandPalette()),
        onOpenSupport: () => context.go('/settings/support'),
        body: navigationShell,
      );
    } else {
      final currentBranch = navigationShell.currentIndex;
      final dockIndex = AppBranchIndex.compactDockBranches.indexOf(currentBranch);
      final isNestedSettingsSubPage = widget.currentPath.startsWith('/settings/');
      final isKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
      final showDock = dockIndex >= 0 && !isNestedSettingsSubPage && !isKeyboardOpen && !context.isShortViewport;
      final dockDestinations = [
        for (var i = 0; i < _compactDestinations.length; i++)
          i == _compactDestinations.length - 1
              ? DockDestination(
                  icon: _compactDestinations[i].icon,
                  selectedIcon: _compactDestinations[i].selectedIcon,
                  label: _compactDestinations[i].label,
                  showDot: hasAvailableUpdate,
                )
              : _compactDestinations[i],
      ];

      shellBody = Scaffold(
        backgroundColor: ShadTheme.of(context).colorScheme.ground,
        body: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: FocusTraversalOrder(order: const NumericFocusOrder(1), child: navigationShell),
                ),
              ),
              if (showDock)
                PositionedDirectional(
                  start: 0,
                  end: 0,
                  bottom: Dock.bottomMargin + MediaQuery.paddingOf(context).bottom,
                  child: FocusTraversalOrder(
                    order: const NumericFocusOrder(2),
                    child: Dock(
                      key: const Key('compact_navigation_dock'),
                      destinations: dockDestinations,
                      selectedIndex: dockIndex,
                      onSelected: (index) => _selectBranch(AppBranchIndex.compactDockBranches[index]),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    final isNestedSettingsSubPage = !context.isExpanded && widget.currentPath.startsWith('/settings/');
    final canPopApp =
        !isNestedSettingsSubPage && _exitConfirmationPending && _branchHistory.isEmpty && _currentBranch == AppBranchIndex.search;

    return PopScope(
      canPop: canPopApp,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBackPressed();
      },
      child: Shortcuts(
        shortcuts: AppShortcutBindings.globalShellShortcuts(),
        child: Actions(
          actions: <Type, Action<Intent>>{
            OpenCommandPaletteIntent: CallbackAction<OpenCommandPaletteIntent>(
              onInvoke: (_) {
                unawaited(_openCommandPalette());
                return null;
              },
            ),
            FocusSearchIntent: CallbackAction<FocusSearchIntent>(
              onInvoke: (_) {
                _selectBranch(AppBranchIndex.search);
                ref.read(searchFocusRequestProvider.notifier).requestFocus();
                return null;
              },
            ),
            NewChatIntent: CallbackAction<NewChatIntent>(
              onInvoke: (_) {
                _selectBranch(AppBranchIndex.assistant);
                ref.read(newChatRequestProvider.notifier).requestNewChat();
                return null;
              },
            ),
            NavigateBranchIntent: CallbackAction<NavigateBranchIntent>(
              onInvoke: (intent) {
                if (intent.branchIndex >= 0 && intent.branchIndex <= AppBranchIndex.settings) {
                  _selectBranch(intent.branchIndex);
                }
                return null;
              },
            ),
            ToggleSidebarIntent: CallbackAction<ToggleSidebarIntent>(
              onInvoke: (_) {
                if (context.isExpanded) {
                  unawaited(ref.read(sidebarCollapsedProvider.notifier).toggle());
                }
                return null;
              },
            ),
          },
          child: Focus(autofocus: false, canRequestFocus: false, child: shellBody),
        ),
      ),
    );
  }
}

class _ExpandedShell extends ConsumerWidget {
  const _ExpandedShell({
    required this.currentBranch,
    required this.currentPath,
    required this.onSelectBranch,
    required this.onOpenCommandPalette,
    required this.onOpenSupport,
    required this.body,
  });

  final int currentBranch;
  final String currentPath;
  final ValueChanged<int> onSelectBranch;
  final VoidCallback onOpenCommandPalette;
  final VoidCallback onOpenSupport;
  final Widget body;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ShadTheme.of(context).colorScheme;
    final stats = ref.watch(libraryStatsProvider).asData?.value;
    final snapshot = ref.watch(indexingSnapshotProvider).asData?.value;
    final activeTasks = ref.watch(activeBackgroundTasksProvider).asData?.value ?? const <BackgroundTaskDescriptor>[];
    final isCollapsed = ref.watch(sidebarCollapsedProvider);
    final hasAvailableUpdate = ref.watch(appUpdateProvider.select((s) => s.hasAvailableUpdate));
    final targetWidth = isCollapsed ? AppLayout.collapsedNavigationRailWidth : context.adaptiveSidebarWidth;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: colors.ground,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedContainer(
            key: const Key('expanded_navigation_sidebar'),
            width: targetWidth,
            duration: context.animationsEnabled ? AppMotion.normal : Duration.zero,
            curve: AppMotion.standard,
            color: colors.background,
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Inner content width after start(12) + end(12) padding.
                // Reveal text labels only once expanded with enough room so
                // intermediate animation frames never trigger RenderFlex overflow.
                final innerWidth = (constraints.maxWidth - 24).clamp(0.0, double.infinity);
                final showLabels = !isCollapsed && innerWidth >= 140;

                return Padding(
                  padding: EdgeInsetsDirectional.only(top: topInset + 16, bottom: bottomInset + 16, start: 12, end: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _SidebarHeader(showLabels: showLabels, onOpenCommandPalette: onOpenCommandPalette),
                      const SizedBox(height: 16),
                      Expanded(
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final entry in _sidebarEntries) ...[
                                _SidebarTile(
                                  entry: entry,
                                  selected: entry.branchIndex == currentBranch,
                                  showLabel: showLabels,
                                  badgeLabel: (entry.branchIndex == AppBranchIndex.library && (stats?.totalDocuments ?? 0) > 0)
                                      ? AppBadge.formatCount(stats!.totalDocuments)
                                      : (entry.branchIndex == AppBranchIndex.settings && hasAvailableUpdate)
                                      ? 'New'
                                      : null,
                                  onTap: () => onSelectBranch(entry.branchIndex),
                                ),
                                const SizedBox(height: 4),
                              ],
                            ],
                          ),
                        ),
                      ),
                      _SidebarLiveStatusChip(
                        stats: stats,
                        snapshot: snapshot,
                        activeTasks: activeTasks,
                        showLabel: showLabels,
                        onOpenLibrary: () => onSelectBranch(AppBranchIndex.library),
                      ),
                      const SizedBox(height: 8),
                      _SidebarSupportButton(selected: currentPath == '/settings/support', showLabel: showLabels, onTap: onOpenSupport),
                      const SizedBox(height: 4),
                      _SidebarCollapseButton(
                        collapsed: isCollapsed,
                        showLabel: showLabels,
                        onToggle: () => unawaited(ref.read(sidebarCollapsedProvider.notifier).toggle()),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class _SidebarHeader extends StatelessWidget {
  const _SidebarHeader({required this.showLabels, required this.onOpenCommandPalette});

  final bool showLabels;
  final VoidCallback onOpenCommandPalette;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          const SizedBox(width: 48, height: 48, child: Center(child: AppLogo(size: 32))),
          if (showLabels) ...[
            const SizedBox(width: 4),
            Expanded(
              child: Text('FolioAgent', style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            IconButton(
              key: const Key('sidebar_command_palette_button'),
              tooltip: 'Command Palette (Ctrl+Shift+P)',
              icon: Icon(Icons.terminal_rounded, size: AppIconSize.control, color: colors.mutedForeground),
              onPressed: onOpenCommandPalette,
            ),
          ],
        ],
      ),
    );
  }
}

class _SidebarLiveStatusChip extends StatelessWidget {
  const _SidebarLiveStatusChip({
    required this.stats,
    required this.snapshot,
    required this.activeTasks,
    required this.showLabel,
    required this.onOpenLibrary,
  });

  final LibraryStats? stats;
  final IndexingPipelineSnapshot? snapshot;
  final List<BackgroundTaskDescriptor> activeTasks;
  final bool showLabel;
  final VoidCallback onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final backgroundTasks = [
      for (final task in activeTasks)
        if (task.kind != BackgroundTaskKind.aiGeneration) task,
    ];
    final isRunning = snapshot?.isAnyRunning ?? false;
    final isPaused = snapshot?.isAnyPaused ?? false;
    final pending = stats?.pendingDocuments ?? 0;
    final failed = stats?.failedDocuments ?? 0;
    final hasOtherTasks = backgroundTasks.isNotEmpty;

    if (!isRunning && !isPaused && pending == 0 && failed == 0 && !hasOtherTasks) {
      return const SizedBox.shrink();
    }

    final String label;
    final Color dotColor;
    final bool pulse;

    if (isRunning) {
      label = 'Indexing ${snapshot!.processedFiles}/${snapshot!.totalFiles}';
      dotColor = colors.primary;
      pulse = true;
    } else if (hasOtherTasks) {
      final first = backgroundTasks.first;
      label = backgroundTasks.length == 1 ? first.title : '${backgroundTasks.length} tasks active';
      dotColor = colors.primary;
      pulse = true;
    } else if (isPaused) {
      label = 'Indexing paused';
      dotColor = colors.warning;
      pulse = false;
    } else if (pending > 0) {
      label = '$pending ${pending == 1 ? 'file' : 'files'} queued';
      dotColor = colors.primary;
      pulse = false;
    } else {
      label = '$failed ${failed == 1 ? 'file' : 'files'} failed';
      dotColor = colors.destructive;
      pulse = false;
    }

    return Padding(
      padding: const EdgeInsetsDirectional.only(top: 12),
      child: Semantics(
        button: true,
        excludeSemantics: true,
        label: label,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: Material(
            key: const Key('sidebar_live_status_chip'),
            color: colors.secondary,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onOpenLibrary,
              borderRadius: BorderRadius.circular(AppRadii.lg),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: LivePulseDot(active: pulse, color: dotColor),
                      ),
                    ),
                    if (showLabel) ...[
                      Expanded(
                        child: Text(
                          label,
                          style: textTheme.labelMedium!.copyWith(
                            color: colors.foreground,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.chevron_right_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                      const SizedBox(width: 12),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarTile extends StatefulWidget {
  const _SidebarTile({required this.entry, required this.selected, required this.showLabel, required this.onTap, this.badgeLabel});

  final _SidebarEntry entry;
  final bool selected;
  final bool showLabel;
  final VoidCallback onTap;
  final String? badgeLabel;

  @override
  State<_SidebarTile> createState() => _SidebarTileState();
}

class _SidebarTileState extends State<_SidebarTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final fg = widget.selected ? colors.primaryForeground : colors.foreground;
    final tooltipMessage = (!widget.showLabel && widget.badgeLabel != null)
        ? '${widget.entry.label} · ${widget.badgeLabel} (${widget.entry.shortcutHint})'
        : '${widget.entry.label} (${widget.entry.shortcutHint})';

    return Semantics(
      button: true,
      selected: widget.selected,
      excludeSemantics: true,
      label: widget.badgeLabel != null
          ? '${widget.entry.label}, ${widget.badgeLabel} (${widget.entry.shortcutHint})'
          : '${widget.entry.label} (${widget.entry.shortcutHint})',
      child: Tooltip(
        message: tooltipMessage,
        excludeFromSemantics: true,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: _focused
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                  border: Border.all(color: widget.selected ? colors.primaryForeground : colors.ring, width: 2),
                )
              : const BoxDecoration(),
          child: Material(
            color: widget.selected ? colors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key('sidebar_nav_${widget.entry.branchIndex}'),
              onTap: widget.onTap,
              onFocusChange: (focused) => setState(() => _focused = focused),
              borderRadius: BorderRadius.circular(AppRadii.lg),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: Icon(widget.selected ? widget.entry.selectedIcon : widget.entry.icon, size: AppIconSize.control, color: fg),
                      ),
                    ),
                    if (widget.showLabel) ...[
                      Expanded(
                        child: Text(
                          widget.entry.label,
                          style: textTheme.labelLarge!.copyWith(color: fg),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.badgeLabel != null) ...[
                        const SizedBox(width: 8),
                        AppBadge(label: widget.badgeLabel!, muted: !widget.selected),
                      ],
                      const SizedBox(width: 12),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarSupportButton extends StatefulWidget {
  const _SidebarSupportButton({required this.selected, required this.showLabel, required this.onTap});

  final bool selected;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  State<_SidebarSupportButton> createState() => _SidebarSupportButtonState();
}

class _SidebarSupportButtonState extends State<_SidebarSupportButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final fg = widget.selected ? colors.primaryForeground : colors.foreground;
    final bg = widget.selected ? colors.primary : colors.secondary;

    return Semantics(
      button: true,
      selected: widget.selected,
      excludeSemantics: true,
      label: 'Support & Donate',
      child: Tooltip(
        message: 'Support & Donate',
        excludeFromSemantics: true,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: _focused
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                  border: Border.all(color: widget.selected ? colors.primaryForeground : colors.ring, width: 2),
                )
              : const BoxDecoration(),
          child: Material(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const Key('sidebar_support_button'),
              onTap: widget.onTap,
              onFocusChange: (focused) => setState(() => _focused = focused),
              borderRadius: BorderRadius.circular(AppRadii.lg),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: Icon(
                          widget.selected ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
                          size: AppIconSize.control,
                          color: widget.selected ? fg : colors.primary,
                        ),
                      ),
                    ),
                    if (widget.showLabel) ...[
                      Expanded(
                        child: Text(
                          'Support',
                          style: textTheme.labelLarge!.copyWith(color: fg),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarCollapseButton extends StatefulWidget {
  const _SidebarCollapseButton({required this.collapsed, required this.showLabel, required this.onToggle});

  final bool collapsed;
  final bool showLabel;
  final VoidCallback onToggle;

  @override
  State<_SidebarCollapseButton> createState() => _SidebarCollapseButtonState();
}

class _SidebarCollapseButtonState extends State<_SidebarCollapseButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final collapseIcon = isRtl ? Icons.keyboard_double_arrow_right_rounded : Icons.keyboard_double_arrow_left_rounded;
    final expandIcon = isRtl ? Icons.keyboard_double_arrow_left_rounded : Icons.keyboard_double_arrow_right_rounded;
    final icon = widget.collapsed ? expandIcon : collapseIcon;
    final tooltip = widget.collapsed ? 'Expand menu (Ctrl+B)' : 'Collapse menu (Ctrl+B)';

    return Semantics(
      button: true,
      excludeSemantics: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: _focused
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                  border: Border.all(color: colors.ring, width: 2),
                )
              : const BoxDecoration(),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const Key('sidebar_collapse_toggle'),
              onTap: widget.onToggle,
              onFocusChange: (focused) => setState(() => _focused = focused),
              borderRadius: BorderRadius.circular(AppRadii.lg),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: Icon(icon, size: AppIconSize.control, color: colors.mutedForeground),
                      ),
                    ),
                    if (widget.showLabel) ...[
                      Expanded(
                        child: Text(
                          'Collapse',
                          style: textTheme.labelLarge!.copyWith(color: colors.mutedForeground),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
