import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/widgets/layout/app_shell.dart';
import 'package:folio_agent/application/core/widgets/overlays/quick_search_overlay.dart';
import 'package:folio_agent/application/pages/settings/settings_screen.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/ui/animations_enabled_provider.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/search/search_providers.dart';
import 'package:folio_agent/providers/ui/theme_mode_notifier.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

enum _PaletteSection { documents, savedSearches, workflows, providers, togglesAndNavigation }

extension on _PaletteSection {
  String get heading => switch (this) {
    _PaletteSection.documents => 'Jump to Document',
    _PaletteSection.savedSearches => 'Saved Searches',
    _PaletteSection.workflows => 'Run AI Workflow',
    _PaletteSection.providers => 'Switch Active Model / Provider',
    _PaletteSection.togglesAndNavigation => 'Quick Toggles & Navigation',
  };
}

class _CommandItem {
  final String id;
  final _PaletteSection section;
  final String title;
  final String? subtitle;
  final IconData icon;
  final String? badge;
  final String searchHaystack;
  final FutureOr<void> Function() onInvoke;

  const _CommandItem({
    required this.id,
    required this.section,
    required this.title,
    this.subtitle,
    required this.icon,
    this.badge,
    required this.searchHaystack,
    required this.onInvoke,
  });
}

/// Opens the Ink monochrome Global Command Palette (`Ctrl/Cmd+Shift+P`).
Future<void> showCommandPaletteDialog(BuildContext context, {ValueChanged<int>? onSelectBranch}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _CommandPaletteDialog(onSelectBranch: onSelectBranch),
  );
}

class _CommandPaletteDialog extends ConsumerStatefulWidget {
  const _CommandPaletteDialog({this.onSelectBranch});

  final ValueChanged<int>? onSelectBranch;

  @override
  ConsumerState<_CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends ConsumerState<_CommandPaletteDialog> {
  final TextEditingController _queryController = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();
  final ScrollController _listScrollController = ScrollController();

  String _query = '';
  int _selectedIndex = 0;
  List<IndexedDocument> _documents = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadDocuments());
  }

  @override
  void dispose() {
    _queryController.dispose();
    _inputFocusNode.dispose();
    _listScrollController.dispose();
    super.dispose();
  }

  Future<void> _loadDocuments() async {
    try {
      final folders = await ref.read(folderRepositoryProvider).getFolders();
      final docRepo = ref.read(documentRepositoryProvider);
      final loaded = <IndexedDocument>[];
      for (final folder in folders) {
        if (!folder.enabled) continue;
        loaded.addAll(await docRepo.getDocumentsByFolder(folder.id));
      }
      loaded.sort((a, b) => b.lastModified.compareTo(a.lastModified));
      if (mounted) {
        setState(() => _documents = loaded);
      }
    } catch (_) {}
  }

  void _navigateBranch(int branchIndex, String fallbackPath) {
    if (widget.onSelectBranch != null) {
      widget.onSelectBranch!(branchIndex);
    } else {
      context.go(fallbackPath);
    }
  }

  List<_CommandItem> _buildAllItems() {
    final savedSearches = ref.watch(savedSearchesStreamProvider).asData?.value ?? const <SavedSearch>[];
    final usableProviders = ref.watch(usableProvidersProvider);
    final installedChatModels =
        ref.watch(installedModelsProvider).asData?.value.where((m) => m.role == ModelRole.chatLlm).toList() ?? const <ModelAsset>[];
    final themeMode = ref.watch(themeModeProvider);
    final animationsEnabled = ref.watch(animationsEnabledProvider);
    final syncSettings = ref.watch(backgroundSyncSettingsProvider);
    final router = GoRouter.of(context);

    final items = <_CommandItem>[];

    // 1. Jump to Document (top 12 matching documents when searching, or 6 recent when empty)
    final docLimit = _query.trim().isEmpty ? 6 : 12;
    var docCount = 0;
    for (final doc in _documents) {
      if (_query.trim().isNotEmpty && !_fuzzyMatches('${doc.fileName} ${doc.relativePath}', _query)) {
        continue;
      }
      items.add(
        _CommandItem(
          id: 'doc_${doc.id}',
          section: _PaletteSection.documents,
          title: doc.fileName,
          subtitle: doc.relativePath,
          icon: Icons.description_rounded,
          badge: doc.fileExtension.isNotEmpty ? doc.fileExtension.toUpperCase() : null,
          searchHaystack: '${doc.fileName} ${doc.relativePath} ${doc.fileExtension}',
          onInvoke: () {
            unawaited(router.push('/viewer/${Uri.encodeComponent(doc.id)}'));
          },
        ),
      );
      docCount += 1;
      if (docCount >= docLimit) break;
    }

    // 2. Saved Searches
    for (final saved in savedSearches) {
      items.add(
        _CommandItem(
          id: 'saved_${saved.id}',
          section: _PaletteSection.savedSearches,
          title: saved.name,
          subtitle: saved.rawQuery.isNotEmpty ? saved.rawQuery : '${saved.mode.label} filter',
          icon: Icons.bookmark_rounded,
          badge: saved.mode.label,
          searchHaystack: '${saved.name} ${saved.rawQuery} saved search',
          onInvoke: () async {
            _navigateBranch(AppBranchIndex.search, '/search');
            await ref.read(searchControllerProvider.notifier).applySavedSearch(saved);
          },
        ),
      );
    }

    // 3. Run AI Workflows
    for (final kind in AgentWorkflowKind.values) {
      items.add(
        _CommandItem(
          id: 'workflow_${kind.name}',
          section: _PaletteSection.workflows,
          title: kind.title,
          subtitle: kind.subtitle,
          icon: Icons.auto_awesome_rounded,
          badge: 'AI',
          searchHaystack: '${kind.title} ${kind.subtitle} workflow ai',
          onInvoke: () {
            ref
                .read(pendingAgentWorkflowProvider.notifier)
                .queue(
                  PendingAgentWorkflow(
                    kind: kind,
                    conversationTitle: kind.title,
                    prompt: '${kind.title}: ',
                    recommendedMode: kind.recommendedMode,
                    autoSend: false,
                  ),
                );
            _navigateBranch(AppBranchIndex.assistant, '/assistant');
          },
        ),
      );
    }

    // 4. Switch Active Model / Provider
    for (final provider in usableProviders) {
      items.add(
        _CommandItem(
          id: 'provider_${provider.id}',
          section: _PaletteSection.providers,
          title: 'Use provider: ${provider.name}',
          subtitle: provider.modelIdentifier,
          icon: Icons.memory_rounded,
          badge: provider.isDefault ? 'Active' : null,
          searchHaystack: '${provider.name} ${provider.modelIdentifier} provider model switch',
          onInvoke: () async {
            await ref.read(aiProviderManagerProvider.notifier).setDefaultProvider(provider.id);
            showAppToast('Switched default provider to ${provider.name}', type: ToastificationType.success);
          },
        ),
      );
    }

    for (final model in installedChatModels) {
      items.add(
        _CommandItem(
          id: 'model_${model.id}',
          section: _PaletteSection.providers,
          title: 'Activate local model: ${model.name}',
          subtitle: '${model.modelArchitecture} · ${model.format.name.toUpperCase()}',
          icon: Icons.smart_toy_rounded,
          badge: 'Local',
          searchHaystack: '${model.name} ${model.modelArchitecture} local gguf litert model switch',
          onInvoke: () async {
            await ref.read(modelRepositoryProvider).setActiveModelForRole(ModelRole.chatLlm, model.id);
            showAppToast('Activated local model ${model.name}', type: ToastificationType.success);
          },
        ),
      );
    }

    // 5. Quick Toggles & Navigation
    items.addAll([
      _CommandItem(
        id: 'toggle_theme',
        section: _PaletteSection.togglesAndNavigation,
        title: 'Toggle theme (Light / Dark)',
        subtitle: 'Current: ${themeMode.name}',
        icon: Icons.contrast_rounded,
        searchHaystack: 'theme dark light appearance mode toggle',
        onInvoke: () async {
          await ref.read(themeModeProvider.notifier).toggleTheme();
        },
      ),
      _CommandItem(
        id: 'toggle_animations',
        section: _PaletteSection.togglesAndNavigation,
        title: animationsEnabled ? 'Disable UI animations' : 'Enable UI animations',
        subtitle: animationsEnabled ? 'Currently enabled' : 'Reduced motion active',
        icon: Icons.animation_rounded,
        searchHaystack: 'animations motion reduce toggle',
        onInvoke: () async {
          await ref.read(animationsEnabledProvider.notifier).toggle();
          showAppToast(animationsEnabled ? 'Reduced motion enabled' : 'UI animations enabled');
        },
      ),
      _CommandItem(
        id: 'toggle_live_watching',
        section: _PaletteSection.togglesAndNavigation,
        title: syncSettings.liveWatchingEnabled ? 'Disable live file watching' : 'Enable live file watching',
        subtitle: 'Automatically re-index changed files in watched folders',
        icon: Icons.visibility_rounded,
        searchHaystack: 'live file watching watcher sync toggle',
        onInvoke: () async {
          final next = !syncSettings.liveWatchingEnabled;
          await ref.read(backgroundSyncSettingsProvider.notifier).setLiveWatchingEnabled(next);
          showAppToast(next ? 'Live file watching enabled' : 'Live file watching paused');
        },
      ),
      _CommandItem(
        id: 'nav_search',
        section: _PaletteSection.togglesAndNavigation,
        title: 'Go to Search',
        subtitle: 'Ctrl+K',
        icon: Icons.search_rounded,
        searchHaystack: 'search find query go navigate',
        onInvoke: () {
          _navigateBranch(AppBranchIndex.search, '/search');
          ref.read(searchFocusRequestProvider.notifier).requestFocus();
        },
      ),
      _CommandItem(
        id: 'open_quick_search_overlay',
        section: _PaletteSection.togglesAndNavigation,
        title: 'Open Quick-Search Overlay',
        subtitle: 'Alt+Space · Spotlight-style instant search',
        icon: Icons.bolt_rounded,
        searchHaystack: 'quick search spotlight overlay instant find',
        onInvoke: () => unawaited(showQuickSearchOverlay(context)),
      ),
      _CommandItem(
        id: 'nav_library',
        section: _PaletteSection.togglesAndNavigation,
        title: 'Go to Library',
        subtitle: 'Ctrl+2',
        icon: Icons.folder_copy_rounded,
        searchHaystack: 'library folders files documents go navigate',
        onInvoke: () => _navigateBranch(AppBranchIndex.library, '/library'),
      ),
      _CommandItem(
        id: 'nav_duplicates',
        section: _PaletteSection.togglesAndNavigation,
        title: 'Open Duplicate Files Inspector',
        subtitle: 'Find exact & near-duplicate documents',
        icon: Icons.difference_rounded,
        searchHaystack: 'duplicates diff compare cleanup',
        onInvoke: () => unawaited(router.push('/library/duplicates')),
      ),
      _CommandItem(
        id: 'nav_knowledge_graph',
        section: _PaletteSection.togglesAndNavigation,
        title: 'Open Knowledge Graph',
        subtitle: 'Interactive offline document relationship canvas',
        icon: Icons.hub_rounded,
        searchHaystack: 'knowledge graph links entities clusters visual discovery',
        onInvoke: () => unawaited(router.push('/graph')),
      ),
      _CommandItem(
        id: 'nav_activity_timeline',
        section: _PaletteSection.togglesAndNavigation,
        title: 'Open Activity Timeline & What Changed',
        subtitle: 'Recent library changes, notes, and revision diffs',
        icon: Icons.history_rounded,
        searchHaystack: 'activity timeline history what changed revision diff',
        onInvoke: () => unawaited(router.push('/library/activity')),
      ),
      _CommandItem(
        id: 'nav_study_deck',
        section: _PaletteSection.togglesAndNavigation,
        title: 'Open Study Flashcards Deck',
        subtitle: 'SM-2 spaced repetition review & Anki export',
        icon: Icons.school_rounded,
        searchHaystack: 'study flashcards anki recall review deck',
        onInvoke: () => unawaited(router.push('/study')),
      ),
      _CommandItem(
        id: 'nav_assistant',
        section: _PaletteSection.togglesAndNavigation,
        title: 'New AI Assistant Chat',
        subtitle: 'Ctrl+N',
        icon: Icons.chat_bubble_outline_rounded,
        searchHaystack: 'ai assistant new chat conversation',
        onInvoke: () {
          _navigateBranch(AppBranchIndex.assistant, '/assistant');
          ref.read(newChatRequestProvider.notifier).requestNewChat();
        },
      ),
      _CommandItem(
        id: 'open_shortcuts',
        section: _PaletteSection.togglesAndNavigation,
        title: 'View Keyboard Shortcuts',
        subtitle: 'Show all desktop shortcuts',
        icon: Icons.keyboard_rounded,
        searchHaystack: 'keyboard shortcuts hotkeys help',
        onInvoke: () {
          final navContext = Navigator.of(context, rootNavigator: true).context;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (navContext.mounted) {
              unawaited(showKeyboardShortcutsDialog(navContext));
            }
          });
        },
      ),
      for (final category in SettingsCategory.values)
        _CommandItem(
          id: 'settings_${category.slug}',
          section: _PaletteSection.togglesAndNavigation,
          title: 'Settings: ${category.title}',
          subtitle: 'Open ${category.title} settings',
          icon: category.icon,
          searchHaystack: 'settings ${category.title} ${category.slug} diagnostics rust models',
          onInvoke: () => router.go('/settings/${category.slug}'),
        ),
    ]);

    return items;
  }

  List<_CommandItem> _filterItems(List<_CommandItem> all) {
    final q = _query.trim();
    if (q.isEmpty) return all;
    return [
      for (final item in all)
        if (_fuzzyMatches(item.searchHaystack, q)) item,
    ];
  }

  static bool _fuzzyMatches(String haystack, String query) {
    final h = haystack.toLowerCase();
    final terms = query.toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
    for (final term in terms) {
      if (h.contains(term)) continue;
      // Subsequence fuzzy fallback for quick typing (e.g. `sd` -> `saved`).
      var hi = 0;
      var matched = true;
      for (var ti = 0; ti < term.length; ti++) {
        final idx = h.indexOf(term[ti], hi);
        if (idx < 0) {
          matched = false;
          break;
        }
        hi = idx + 1;
      }
      if (!matched) return false;
    }
    return true;
  }

  void _invokeItem(_CommandItem item) {
    Navigator.of(context).pop();
    unawaited(Future<void>.sync(item.onInvoke));
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event, List<_CommandItem> filtered) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (filtered.isEmpty) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() => _selectedIndex = (_selectedIndex + 1) % filtered.length);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() => _selectedIndex = (_selectedIndex - 1 + filtered.length) % filtered.length);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      final safeIdx = _selectedIndex.clamp(0, filtered.length - 1);
      _invokeItem(filtered[safeIdx]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final allItems = _buildAllItems();
    final filtered = _filterItems(allItems);
    final activeIndex = filtered.isEmpty ? -1 : _selectedIndex.clamp(0, filtered.length - 1);

    // Group visible items by section preserving declaration order.
    final rows = <({bool isHeader, _PaletteSection? section, _CommandItem? item, int flatIndex})>[];
    _PaletteSection? lastSection;
    for (var i = 0; i < filtered.length; i++) {
      final item = filtered[i];
      if (item.section != lastSection) {
        lastSection = item.section;
        rows.add((isHeader: true, section: item.section, item: null, flatIndex: -1));
      }
      rows.add((isHeader: false, section: item.section, item: item, flatIndex: i));
    }

    return Dialog(
      key: const Key('command_palette_dialog'),
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Focus(
        onKeyEvent: (node, event) => _handleKeyEvent(node, event, filtered),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620, maxHeight: 540),
          child: DecoratedBox(
            decoration: AppShadows.overlayDecoration(context, borderRadius: BorderRadius.circular(AppRadii.xxl), color: colors.popover),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.xxl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 12),
                    child: ShadInput(
                      key: const Key('command_palette_input'),
                      controller: _queryController,
                      focusNode: _inputFocusNode,
                      autofocus: true,
                      placeholder: const Text('Type a command, document name, saved search, or model...'),
                      leading: Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: Icon(Icons.terminal_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                      ),
                      trailing: _query.isNotEmpty
                          ? IconButton(
                              tooltip: 'Clear',
                              icon: Icon(Icons.close_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                              onPressed: () {
                                _queryController.clear();
                                setState(() {
                                  _query = '';
                                  _selectedIndex = 0;
                                });
                              },
                            )
                          : null,
                      onChanged: (value) {
                        setState(() {
                          _query = value;
                          _selectedIndex = 0;
                        });
                      },
                      onSubmitted: (_) {
                        if (activeIndex >= 0 && activeIndex < filtered.length) {
                          _invokeItem(filtered[activeIndex]);
                        }
                      },
                    ),
                  ),
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 20, 8),
                      child: Row(
                        children: [
                          Text(
                            '${filtered.length} ${filtered.length == 1 ? 'result' : 'results'}',
                            key: const Key('command_palette_result_count'),
                            style: textTheme.labelSmall!.copyWith(
                              color: colors.mutedForeground,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                          const Spacer(),
                          Text('↑↓ navigate · Enter run · Esc close', style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground)),
                        ],
                      ),
                    ),
                  ),
                  Divider(height: 1, color: colors.border),
                  Flexible(
                    child: filtered.isEmpty
                        ? Padding(
                            padding: const EdgeInsetsDirectional.all(32),
                            child: Center(
                              child: Text(
                                'No commands or documents match "$_query".',
                                style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: _listScrollController,
                            shrinkWrap: true,
                            padding: const EdgeInsetsDirectional.symmetric(vertical: 8),
                            itemCount: rows.length,
                            itemBuilder: (context, idx) {
                              final row = rows[idx];
                              if (row.isHeader) {
                                return Padding(
                                  padding: const EdgeInsetsDirectional.fromSTEB(20, 12, 20, 4),
                                  child: Text(row.section!.heading, style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground)),
                                );
                              }
                              final item = row.item!;
                              final isSelected = row.flatIndex == activeIndex;
                              return Padding(
                                padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 2),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: isSelected ? colors.accent : Colors.transparent,
                                    borderRadius: BorderRadius.circular(AppRadii.md),
                                    border: isSelected ? Border.all(color: colors.ring, width: 1.5) : null,
                                  ),
                                  child: Material(
                                    color: Colors.transparent,
                                    borderRadius: BorderRadius.circular(AppRadii.md),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      key: Key('command_palette_item_${item.id}'),
                                      onTap: () => _invokeItem(item),
                                      onHover: (hovered) {
                                        if (hovered && _selectedIndex != row.flatIndex) {
                                          setState(() => _selectedIndex = row.flatIndex);
                                        }
                                      },
                                      borderRadius: BorderRadius.circular(AppRadii.md),
                                      child: Padding(
                                        padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                                        child: Row(
                                          children: [
                                            Icon(item.icon, size: AppIconSize.control, color: colors.foreground),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    item.title,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: textTheme.labelLarge!.copyWith(color: colors.foreground),
                                                  ),
                                                  if (item.subtitle != null && item.subtitle!.isNotEmpty)
                                                    Text(
                                                      item.subtitle!,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                                                    ),
                                                ],
                                              ),
                                            ),
                                            if (item.badge != null) ...[
                                              const SizedBox(width: 8),
                                              Container(
                                                padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 4),
                                                decoration: BoxDecoration(
                                                  color: colors.secondary,
                                                  borderRadius: BorderRadius.circular(AppRadii.pill),
                                                ),
                                                child: Text(item.badge!, style: textTheme.labelSmall!.copyWith(color: colors.foreground)),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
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
