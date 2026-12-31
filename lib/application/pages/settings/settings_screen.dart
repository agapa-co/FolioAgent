import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/components/app_badge.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/layout/dock.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/models/models_screen.dart';
import 'package:folio_agent/application/pages/settings/sections/ai_providers_section.dart';
import 'package:folio_agent/application/pages/settings/sections/backup_diagnostics_section.dart';
import 'package:folio_agent/application/pages/settings/sections/general_section.dart';
import 'package:folio_agent/application/pages/settings/sections/search_ocr_section.dart';
import 'package:folio_agent/application/pages/settings/sections/support_section.dart';
import 'package:folio_agent/application/pages/settings/sections/sync_power_section.dart';
import 'package:folio_agent/application/pages/settings/sections/updates_section.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/app_version_info.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/updates/updates.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/ui/animations_enabled_provider.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/system/peer_sync_providers.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/ai/ocr_providers.dart';
import 'package:folio_agent/providers/search/search_settings_providers.dart';
import 'package:folio_agent/providers/ui/theme_mode_notifier.dart';
import 'package:folio_agent/providers/system/update_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Top-level categories inside the categorized Settings hub.
enum SettingsCategory {
  general(slug: 'general', title: 'General', icon: Icons.tune_rounded),
  aiProviders(slug: 'ai', title: 'AI & Providers', icon: Icons.auto_awesome_rounded),
  localModels(slug: 'models', title: 'Local Models', icon: Icons.memory_rounded),
  searchAndOcr(slug: 'search-ocr', title: 'Search & OCR', icon: Icons.manage_search_rounded),
  syncAndPower(slug: 'sync-power', title: 'Sync & Power', icon: Icons.sync_rounded),
  backupAndDiagnostics(slug: 'backup', title: 'Backup & Diagnostics', icon: Icons.backup_rounded),
  updates(slug: 'updates', title: 'Updates', icon: Icons.system_update_rounded),
  support(slug: 'support', title: 'Support & Donate', icon: Icons.favorite_rounded);

  const SettingsCategory({required this.slug, required this.title, required this.icon});

  final String slug;
  final String title;
  final IconData icon;

  String get routePath => '/settings/$slug';
}

/// Categorized Settings Hub:
/// - **Wide Expanded (local width `>= 820dp`):** 2-pane split layout with a
/// persistent category rail on the left and the active category content on
/// the right.
/// - **Medium / Narrow Expanded (`context.isExpanded` with local width
/// `< 820dp`):** Full-width active category content with an inner Settings
/// menu drawer opened from the AppBar so the content is never crushed beside
/// the outer [AppShell] sidebar.
/// - **Compact (`< 720dp`):** Clean category menu pushing focused sub-pages.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.initialCategory});

  final SettingsCategory? initialCategory;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  /// Minimum local width required to dock the 248dp category rail beside
  /// settings content without cramping controls.
  static const double _inlineRailMinWidth = 820;

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late SettingsCategory _selectedCategory = widget.initialCategory ?? SettingsCategory.general;

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCategory != null && widget.initialCategory != oldWidget.initialCategory) {
      _selectedCategory = widget.initialCategory!;
    }
  }

  String _subtitleForCategory(SettingsCategory category, WidgetRef ref) {
    switch (category) {
      case SettingsCategory.general:
        final themeMode = ref.watch(themeModeProvider);
        final modeLabel = switch (themeMode) {
          ThemeMode.system => 'System theme',
          ThemeMode.light => 'Light theme',
          ThemeMode.dark => 'Dark theme',
        };
        final anims = ref.watch(animationsEnabledProvider);
        return anims ? '$modeLabel · Animations on' : '$modeLabel · Reduced motion';
      case SettingsCategory.aiProviders:
        final externalAi = ref.watch(externalAiEnabledProvider);
        final providers = ref.watch(configuredProvidersProvider).asData?.value ?? const <ProviderConfiguration>[];
        final privacyLabel = externalAi ? 'External opt-in' : 'Local-only';
        return providers.isEmpty
            ? '$privacyLabel · No providers'
            : '$privacyLabel · ${providers.length} ${providers.length == 1 ? 'provider' : 'providers'}';
      case SettingsCategory.localModels:
        final models = ref.watch(installedModelsProvider).asData?.value ?? const <ModelAsset>[];
        if (models.isEmpty) return 'Embedding, Chat LLM, Reranker & OCR';
        final totalBytes = models.fold<int>(0, (sum, m) => sum + m.modelSize);
        return '${models.length} installed · ${formatByteSize(totalBytes)}';
      case SettingsCategory.searchAndOcr:
        final searchConfig = ref.watch(searchSettingsProvider);
        final ocrConfig = ref.watch(ocrSettingsProvider);
        return '${searchConfig.profile.label} · OCR ${ocrConfig.enabled ? 'on' : 'off'}';
      case SettingsCategory.syncAndPower:
        final syncSettings = ref.watch(backgroundSyncSettingsProvider);
        final peerSync = ref.watch(peerSyncControllerProvider);
        if (peerSync.serverStatus.isRunning && peerSync.serverStatus.boundPort != null) {
          return 'LAN P2P :${peerSync.serverStatus.boundPort} · Power guards';
        }
        return syncSettings.liveWatchingEnabled ? 'Live watch on · LAN P2P · Power' : 'Manual scan · LAN P2P · Power';
      case SettingsCategory.backupAndDiagnostics:
        return 'Backups, Rust engine & debug logs';
      case SettingsCategory.updates:
        final updateState = ref.watch(appUpdateProvider);
        if (updateState.hasAvailableUpdate) {
          final tag = updateState.latestRelease?.parsedVersion?.displayLabel ?? updateState.latestRelease?.tagName ?? 'New release';
          return 'Update available · $tag';
        }
        if (updateState.isChecking) {
          return 'Checking GitHub Releases…';
        }
        if (updateState.status == UpdateCheckStatus.upToDate) {
          return 'Up to date · ${updateState.settings.frequency.shortLabel}';
        }
        return '${updateState.settings.frequency.shortLabel} · GitHub Releases';
      case SettingsCategory.support:
        return 'Voluntary crypto donations · Free & open-source';
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isExpanded = context.isExpanded;
    final versionInfo = ref.watch(appVersionInfoProvider).asData?.value;
    final hasAvailableUpdate = ref.watch(appUpdateProvider.select((s) => s.hasAvailableUpdate));

    if (!isExpanded) {
      final isShort = context.isShortViewport;
      final bottomPadding = isShort ? 24.0 : Dock.listBottomPadding(context);
      return Scaffold(
        backgroundColor: colors.ground,
        appBar: AppBar(
          backgroundColor: colors.ground,
          toolbarHeight: isShort ? 48 : null,
          title: Text('Settings', style: textTheme.titleLarge),
          actions: [
            IconButton(
              key: const Key('settings_quick_support_button'),
              tooltip: 'Support & Donate',
              icon: Icon(Icons.favorite_outline_rounded, size: AppIconSize.control, color: colors.foreground),
              onPressed: () => context.go(SettingsCategory.support.routePath),
            ),
          ],
        ),
        body: CenteredPageBody(
          child: ListView(
            padding: EdgeInsetsDirectional.only(top: 8, bottom: bottomPadding),
            children: [
              SettingsSection(
                children: [
                  for (final category in SettingsCategory.values)
                    SettingsTile(
                      key: Key('settings_category_${category.slug}'),
                      icon: category.icon,
                      title: category.title,
                      subtitle: _subtitleForCategory(category, ref),
                      trailing: (category == SettingsCategory.updates && hasAvailableUpdate)
                          ? const StatusPill(label: 'New', tone: StatusPillTone.primary, filled: true)
                          : null,
                      onTap: () => context.go(category.routePath),
                    ),
                ],
              ),
              if (versionInfo != null && versionInfo.hasVersion) ...[
                const SizedBox(height: 24),
                Center(
                  child: Text(
                    versionInfo.copyableSummary,
                    key: const Key('settings_version_footer'),
                    style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final showInlineRail = constraints.maxWidth >= _inlineRailMinWidth;
        if (showInlineRail && (_scaffoldKey.currentState?.isDrawerOpen ?? false)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _scaffoldKey.currentState?.closeDrawer();
          });
        }

        final openInnerMenu = showInlineRail ? null : () => _scaffoldKey.currentState?.openDrawer();
        final activeContent = _selectedCategory == SettingsCategory.localModels
            ? ModelsScreen(embedded: true, onOpenSettingsMenu: openInnerMenu)
            : _SettingsCategoryBody(
                key: ValueKey(_selectedCategory),
                category: _selectedCategory,
                embedded: true,
                onOpenSettingsMenu: openInnerMenu,
                onSelectCategory: (cat) => setState(() => _selectedCategory = cat),
              );

        if (showInlineRail) {
          return Scaffold(
            key: _scaffoldKey,
            backgroundColor: colors.ground,
            body: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  key: const Key('settings_category_rail'),
                  width: AppLayout.dockedOutlineWidth,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.background,
                      border: BorderDirectional(end: BorderSide(color: colors.border)),
                    ),
                    child: _SettingsCategoryMenuContent(
                      selectedCategory: _selectedCategory,
                      subtitleBuilder: (category) => _subtitleForCategory(category, ref),
                      hasAvailableUpdate: hasAvailableUpdate,
                      versionInfo: versionInfo,
                      onSelectCategory: (category) => setState(() => _selectedCategory = category),
                    ),
                  ),
                ),
                Expanded(child: activeContent),
              ],
            ),
          );
        }

        final isDark = ShadTheme.of(context).brightness == Brightness.dark;
        final drawerWidth = math.min(280.0, constraints.maxWidth * 0.82);

        return Scaffold(
          key: _scaffoldKey,
          backgroundColor: colors.ground,
          drawerScrimColor: colors.scrim,
          drawer: SizedBox(
            key: const Key('settings_category_drawer'),
            width: drawerWidth,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.background,
                border: isDark ? BorderDirectional(end: BorderSide(color: colors.border)) : null,
                boxShadow: isDark ? null : AppShadows.overlay,
              ),
              child: Material(
                color: colors.background,
                child: _SettingsCategoryMenuContent(
                  selectedCategory: _selectedCategory,
                  subtitleBuilder: (category) => _subtitleForCategory(category, ref),
                  hasAvailableUpdate: hasAvailableUpdate,
                  versionInfo: versionInfo,
                  showCloseButton: true,
                  onClose: () => _scaffoldKey.currentState?.closeDrawer(),
                  onSelectCategory: (category) {
                    setState(() => _selectedCategory = category);
                    _scaffoldKey.currentState?.closeDrawer();
                  },
                ),
              ),
            ),
          ),
          body: activeContent,
        );
      },
    );
  }
}

class _SettingsCategoryMenuContent extends StatelessWidget {
  const _SettingsCategoryMenuContent({
    required this.selectedCategory,
    required this.subtitleBuilder,
    required this.hasAvailableUpdate,
    required this.versionInfo,
    required this.onSelectCategory,
    this.showCloseButton = false,
    this.onClose,
  });

  final SettingsCategory selectedCategory;
  final String Function(SettingsCategory category) subtitleBuilder;
  final bool hasAvailableUpdate;
  final AppVersionInfo? versionInfo;
  final ValueChanged<SettingsCategory> onSelectCategory;
  final bool showCloseButton;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final topPadding = MediaQuery.paddingOf(context).top + (context.isShortViewport ? 8 : 16);
    final bottomPadding = MediaQuery.paddingOf(context).bottom + (context.isShortViewport ? 8 : 16);

    return Padding(
      padding: EdgeInsetsDirectional.only(top: topPadding, bottom: bottomPadding, start: 12, end: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text('Settings', style: textTheme.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                if (showCloseButton && onClose != null)
                  IconButton(
                    key: const Key('settings_close_menu_button'),
                    tooltip: 'Close settings menu',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: onClose,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              children: [
                for (final category in SettingsCategory.values) ...[
                  _SettingsRailTile(
                    key: Key('settings_category_${category.slug}'),
                    category: category,
                    subtitle: subtitleBuilder(category),
                    selected: selectedCategory == category,
                    badgeLabel: (category == SettingsCategory.updates && hasAvailableUpdate) ? 'New' : null,
                    onTap: () => onSelectCategory(category),
                  ),
                  const SizedBox(height: 4),
                ],
              ],
            ),
          ),
          if (versionInfo != null && versionInfo!.hasVersion)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 12, end: 12, top: 8),
              child: Text(
                versionInfo!.copyableSummary,
                key: const Key('settings_version_footer'),
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }
}

/// Focused sub-page for a single [SettingsCategory]:
/// renders inside the desktop 2-pane [SettingsScreen] when expanded, or as a
/// pushed sub-page with a Back button on compact screens.
class SettingsSectionScreen extends StatelessWidget {
  const SettingsSectionScreen({super.key, required this.category});

  final SettingsCategory category;

  @override
  Widget build(BuildContext context) {
    if (context.isExpanded) {
      return SettingsScreen(initialCategory: category);
    }
    if (category == SettingsCategory.localModels) {
      return const ModelsScreen();
    }
    return _SettingsCategoryBody(category: category, embedded: false);
  }
}

class _SettingsRailTile extends StatelessWidget {
  const _SettingsRailTile({
    super.key,
    required this.category,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.badgeLabel,
  });

  final SettingsCategory category;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final String? badgeLabel;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final fg = selected ? colors.primaryForeground : colors.foreground;
    final subFg = selected ? colors.primaryForeground : colors.mutedForeground;

    return Semantics(
      button: true,
      selected: selected,
      excludeSemantics: true,
      label: '${category.title}, $subtitle',
      child: Material(
        color: selected ? colors.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.lg),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: [
                Icon(category.icon, size: AppIconSize.control, color: fg),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        category.title,
                        style: textTheme.labelLarge!.copyWith(color: fg),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: textTheme.bodySmall!.copyWith(color: subFg),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (badgeLabel != null) ...[const SizedBox(width: 8), AppBadge(label: badgeLabel!, muted: selected)],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsCategoryBody extends ConsumerWidget {
  const _SettingsCategoryBody({super.key, required this.category, required this.embedded, this.onOpenSettingsMenu, this.onSelectCategory});

  final SettingsCategory category;
  final bool embedded;
  final VoidCallback? onOpenSettingsMenu;
  final ValueChanged<SettingsCategory>? onSelectCategory;

  void _openCategory(BuildContext context, SettingsCategory target) {
    if (onSelectCategory != null) {
      onSelectCategory!(target);
    } else {
      context.go(target.routePath);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isShort = context.isShortViewport;

    return Scaffold(
      backgroundColor: colors.ground,
      appBar: AppBar(
        backgroundColor: colors.ground,
        toolbarHeight: isShort ? 48 : null,
        automaticallyImplyLeading: false,
        leading: onOpenSettingsMenu != null
            ? IconButton(
                key: const Key('settings_open_menu_button'),
                tooltip: 'Settings menu',
                icon: const Icon(Icons.menu_rounded),
                onPressed: onOpenSettingsMenu,
              )
            : (embedded
                  ? null
                  : IconButton(
                      tooltip: 'Back',
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: () {
                        if (context.canPop()) {
                          context.pop();
                        } else {
                          context.go('/settings');
                        }
                      },
                    )),
        title: Text(category.title, style: textTheme.titleLarge),
      ),
      body: CenteredListView(
        padding: EdgeInsetsDirectional.only(top: 8, bottom: isShort ? 24 : 32),
        children: switch (category) {
          SettingsCategory.general => buildGeneralSettingsSections(
            context,
            ref,
            onOpenUpdates: () => _openCategory(context, SettingsCategory.updates),
            onOpenSupport: () => _openCategory(context, SettingsCategory.support),
          ),
          SettingsCategory.aiProviders => buildAiProvidersSettingsSections(
            context,
            ref,
            onOpenLocalModels: () => _openCategory(context, SettingsCategory.localModels),
          ),
          SettingsCategory.localModels => const [],
          SettingsCategory.searchAndOcr => buildSearchOcrSettingsSections(
            context,
            ref,
            onOpenLocalModels: () => _openCategory(context, SettingsCategory.localModels),
          ),
          SettingsCategory.syncAndPower => buildSyncPowerSettingsSections(context, ref),
          SettingsCategory.backupAndDiagnostics => buildBackupDiagnosticsSettingsSections(context, ref),
          SettingsCategory.updates => buildUpdatesSettingsSections(context, ref),
          SettingsCategory.support => buildSupportSettingsSections(context, ref),
        },
      ),
    );
  }
}
