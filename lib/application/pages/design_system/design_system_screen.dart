import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/components/accent_color_selector.dart';
import 'package:folio_agent/application/core/widgets/motion/app_animated_switcher.dart';
import 'package:folio_agent/application/core/widgets/components/app_avatar.dart';
import 'package:folio_agent/application/core/widgets/components/app_badge.dart';
import 'package:folio_agent/application/core/widgets/status/app_skeleton.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/application/core/widgets/overlays/detail_popup.dart';
import 'package:folio_agent/application/core/widgets/layout/dock.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/providers/providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Interactive living guide to the Ink Design System.
///
/// Use this screen as a reference while building your product screens, then
/// replace `/` in `lib/application/core/routing/app_router.dart` with your app's home
/// route.
class DesignSystemScreen extends ConsumerStatefulWidget {
  const DesignSystemScreen({super.key});

  @override
  ConsumerState<DesignSystemScreen> createState() => _DesignSystemScreenState();
}

class _DesignSystemScreenState extends ConsumerState<DesignSystemScreen> {
  int _tabIndex = 0;
  bool _switchValue = true;
  bool _checkboxValue = true;
  String _radioValue = 'compact';
  String _selectValue = 'system';
  final ShadTabsController<String> _tabsController = ShadTabsController<String>(value: 'overview');
  final TextEditingController _inputController = TextEditingController();

  @override
  void dispose() {
    _tabsController.dispose();
    _inputController.dispose();
    super.dispose();
  }

  void _cycleThemeMode() {
    HapticFeedback.selectionClick();
    final current = ref.read(themeModeProvider);
    final next = switch (current) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    ref.read(themeModeProvider.notifier).setTheme(next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final themeMode = ref.watch(themeModeProvider);
    final accentColor = ref.watch(accentColorProvider);
    final animationsEnabled = ref.watch(animationsEnabledProvider);

    final themeIcon = switch (themeMode) {
      ThemeMode.system => Icons.brightness_auto_rounded,
      ThemeMode.light => Icons.light_mode_rounded,
      ThemeMode.dark => Icons.dark_mode_rounded,
    };

    return Scaffold(
      backgroundColor: colors.ground,
      appBar: AppBar(
        title: Text('Ink Design System', style: text.titleLarge),
        actions: [
          IconButton(
            tooltip: 'Switch theme (${themeMode.name})',
            onPressed: _cycleThemeMode,
            icon: Icon(themeIcon, size: AppIconSize.standard),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: AppAnimatedSwitcher(
              child: KeyedSubtree(
                key: ValueKey(_tabIndex),
                child: CenteredPageBody(
                  child: ListView(
                    padding: EdgeInsetsDirectional.fromSTEB(0, 16, 0, Dock.listBottomPadding(context)),
                    children: switch (_tabIndex) {
                      0 => _buildTokensTab(context, colors, text, themeMode, accentColor, animationsEnabled),
                      1 => _buildControlsTab(context, colors, text),
                      _ => _buildPatternsTab(context, colors, text),
                    },
                  ),
                ),
              ),
            ),
          ),
          PositionedDirectional(
            start: 0,
            end: 0,
            bottom: Dock.bottomMargin + MediaQuery.paddingOf(context).bottom,
            child: Dock(
              selectedIndex: _tabIndex,
              onSelected: (index) {
                HapticFeedback.selectionClick();
                setState(() => _tabIndex = index);
              },
              destinations: const [
                DockDestination(icon: Icons.palette_rounded, selectedIcon: Icons.palette_rounded, label: 'Tokens'),
                DockDestination(icon: Icons.tune_rounded, selectedIcon: Icons.tune_rounded, label: 'Controls'),
                DockDestination(icon: Icons.widgets_rounded, selectedIcon: Icons.widgets_rounded, label: 'Patterns'),
              ],
              action: _tabIndex == 2
                  ? DockAction(
                      icon: Icons.notifications_active_rounded,
                      tooltip: 'Show sample toast',
                      onPressed: () => showAppToast('Toast from the Dock companion action', type: ToastificationType.success),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildTokensTab(
    BuildContext context,
    ShadColorScheme colors,
    TextTheme text,
    ThemeMode themeMode,
    AppAccentColor accentColor,
    bool animationsEnabled,
  ) {
    final colorTokens = <(String, Color, Color)>[
      ('ground', colors.ground, colors.foreground),
      ('background', colors.background, colors.foreground),
      ('card', colors.card, colors.foreground),
      ('popover', colors.popover, colors.foreground),
      ('secondary', colors.secondary, colors.foreground),
      ('accent', colors.accent, colors.foreground),
      ('primary', colors.primary, colors.primaryForeground),
      ('destructive', colors.destructive, colors.destructiveForeground),
      ('success', colors.success, colors.onSemantic),
      ('warning', colors.warning, colors.onSemantic),
    ];

    final typeSlots = <(String, TextStyle)>[
      ('headlineLarge · 32/40 · w600', text.headlineLarge!),
      ('headlineSmall · 24/32 · w600', text.headlineSmall!),
      ('titleLarge · 20/28 · w600', text.titleLarge!),
      ('titleMedium · 16/24 · w600', text.titleMedium!),
      ('titleSmall · 14/20 · w600', text.titleSmall!),
      ('bodyLarge · 16/24 · w400', text.bodyLarge!),
      ('bodyMedium · 14/20 · w400', text.bodyMedium!),
      ('bodySmall · 12/16 · w400', text.bodySmall!),
      ('labelLarge · 14/20 · w500', text.labelLarge!),
      ('labelMedium · 12/16 · w500', text.labelMedium!),
      ('labelSmall · 11/16 · w600', text.labelSmall!),
    ];

    return [
      SettingsSection(
        header: 'Environment',
        children: [
          SettingsTile(
            icon: Icons.dark_mode_rounded,
            title: 'Theme mode',
            subtitle: 'Current: ${themeMode.name}',
            trailing: Text(themeMode.name, style: text.bodyMedium!.copyWith(color: colors.mutedForeground)),
            onTap: _cycleThemeMode,
          ),
          SettingsTile(
            icon: Icons.animation_rounded,
            title: 'Animations',
            subtitle: 'Applies globally via MediaQuery.disableAnimations',
            trailing: ShadSwitch(
              value: animationsEnabled,
              onChanged: (v) {
                HapticFeedback.selectionClick();
                ref.read(animationsEnabledProvider.notifier).setEnabled(v);
              },
            ),
            onTap: () {
              HapticFeedback.selectionClick();
              ref.read(animationsEnabledProvider.notifier).setEnabled(!animationsEnabled);
            },
          ),
          Padding(
            padding: const EdgeInsetsDirectional.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Accent color', style: text.bodyLarge),
                const SizedBox(height: 12),
                AccentColorSelector(
                  selected: accentColor,
                  onSelected: (accent) => ref.read(accentColorProvider.notifier).setAccent(accent),
                ),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 24),
      _SectionCard(
        title: 'Color roles',
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (name, bg, fg) in colorTokens)
              Container(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(color: colors.border),
                ),
                child: Text(name, style: text.labelMedium!.copyWith(color: fg)),
              ),
          ],
        ),
      ),
      const SizedBox(height: 24),
      _SectionCard(
        title: 'Avatar mineral tones',
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (var i = 0; i < AppColors.avatarTones.length; i++)
              AppAvatar(id: 'demo-tone-$i', name: 'User ${String.fromCharCode(65 + i)}', size: 48, online: i == 0),
          ],
        ),
      ),
      const SizedBox(height: 24),
      _SectionCard(
        title: 'Typography (Vazirmatn)',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (label, style) in typeSlots) ...[Text(label, style: style), const SizedBox(height: 8)],
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildControlsTab(BuildContext context, ShadColorScheme colors, TextTheme text) {
    return [
      _SectionCard(
        title: 'Buttons',
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ShadButton(
              onPressed: () => showAppToast('Primary action triggered'),
              leading: const Icon(Icons.check_rounded, size: AppIconSize.control),
              child: const Text('Primary'),
            ),
            ShadButton.secondary(onPressed: () {}, child: const Text('Secondary')),
            ShadButton.outline(onPressed: () {}, child: const Text('Outline')),
            ShadButton.ghost(onPressed: () {}, child: const Text('Ghost')),
            ShadButton.destructive(onPressed: () {}, child: const Text('Destructive')),
            const ShadButton(enabled: false, child: Text('Disabled')),
          ],
        ),
      ),
      const SizedBox(height: 24),
      _SectionCard(
        title: 'Inputs & Select',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Text field', style: text.labelLarge),
            const SizedBox(height: 8),
            ShadInput(
              controller: _inputController,
              placeholder: const Text('Type something…'),
              leading: Icon(Icons.search_rounded, size: AppIconSize.control, color: colors.mutedForeground),
            ),
            const SizedBox(height: 16),
            Text('Select', style: text.labelLarge),
            const SizedBox(height: 8),
            ShadSelect<String>(
              initialValue: _selectValue,
              placeholder: const Text('Choose option'),
              selectedOptionBuilder: (context, value) => Text(value, style: text.bodyLarge),
              options: const [
                ShadOption(value: 'system', child: Text('System default')),
                ShadOption(value: 'compact', child: Text('Compact density')),
                ShadOption(value: 'comfortable', child: Text('Comfortable density')),
              ],
              onChanged: (value) {
                if (value == null) return;
                HapticFeedback.selectionClick();
                setState(() => _selectValue = value);
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 24),
      _SectionCard(
        title: 'Selection controls & Badges',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ShadSwitch(
                  value: _switchValue,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    setState(() => _switchValue = v);
                  },
                ),
                const SizedBox(width: 12),
                Text('Switch', style: text.bodyLarge),
                const Spacer(),
                AppBadge(label: AppBadge.formatCount(3)),
                const SizedBox(width: 8),
                AppBadge(label: AppBadge.formatCount(128), muted: true),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ShadCheckbox(
                  value: _checkboxValue,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    setState(() => _checkboxValue = v);
                  },
                ),
                const SizedBox(width: 12),
                Text('Checkbox option', style: text.bodyLarge),
              ],
            ),
            const SizedBox(height: 16),
            ShadRadioGroup<String>(
              initialValue: _radioValue,
              onChanged: (v) {
                if (v == null) return;
                HapticFeedback.selectionClick();
                setState(() => _radioValue = v);
              },
              items: [
                ShadRadio(
                  value: 'compact',
                  label: Text('Compact', style: text.bodyLarge),
                ),
                const SizedBox(height: 8),
                ShadRadio(
                  value: 'expanded',
                  label: Text('Expanded', style: text.bodyLarge),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ShadTabs<String>(
              controller: _tabsController,
              onChanged: (_) => HapticFeedback.selectionClick(),
              tabs: const [
                ShadTab(value: 'overview', child: Text('Overview')),
                ShadTab(value: 'activity', child: Text('Activity')),
                ShadTab(value: 'settings', child: Text('Settings')),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildPatternsTab(BuildContext context, ShadColorScheme colors, TextTheme text) {
    return [
      SettingsSection(
        header: 'Feedback & Overlays',
        children: [
          SettingsTile(
            icon: Icons.info_outline_rounded,
            title: 'Info toast',
            subtitle: 'Inverse primary surface, bottom-centred',
            onTap: () => showAppToast('Saved changes to workspace'),
          ),
          SettingsTile(
            icon: Icons.check_circle_outline_rounded,
            title: 'Success toast',
            subtitle: 'Semantic success glyph on inverse ink',
            onTap: () => showAppToast('Operation completed', type: ToastificationType.success),
          ),
          SettingsTile(
            icon: Icons.warning_amber_rounded,
            title: 'Warning toast',
            subtitle: 'Semantic warning glyph on inverse ink',
            onTap: () => showAppToast('Connection is unstable', type: ToastificationType.warning),
          ),
          SettingsTile(
            icon: Icons.error_outline_rounded,
            title: 'Error toast',
            subtitle: 'Semantic destructive glyph on inverse ink',
            onTap: () => showAppToast('Could not complete request', type: ToastificationType.error),
          ),
          SettingsTile(
            icon: Icons.help_outline_rounded,
            title: 'Confirmation dialog',
            subtitle: 'AppDialog + showConfirmDialog helper',
            onTap: () async {
              final confirmed = await showConfirmDialog(
                context,
                title: 'Delete item?',
                message: 'This action cannot be undone. Confirming uses the destructive button variant.',
                confirmLabel: 'Delete',
                destructive: true,
              );
              if (confirmed) {
                showAppToast('Confirmed destructive action', type: ToastificationType.success);
              }
            },
          ),
          SettingsTile(
            icon: Icons.open_in_new_rounded,
            title: 'Detail popup (wide) / route',
            subtitle: 'Centred 460dp card via showDetailPopup',
            onTap: () => showDetailPopup<void>(
              context,
              child: Scaffold(
                backgroundColor: colors.ground,
                appBar: AppBar(title: const Text('Detail Popup')),
                body: const EmptyState(
                  icon: Icons.layers_rounded,
                  title: 'Reusable detail surface',
                  subtitle: 'Use showDetailPopup for secondary details on expanded layouts.',
                ),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 24),
      const _SectionCard(
        title: 'Skeleton loading',
        child: Column(children: [AppSkeleton.row(), AppSkeleton.row()]),
      ),
      const SizedBox(height: 24),
      _SectionCard(
        title: 'Empty state',
        child: EmptyState(
          icon: Icons.inbox_rounded,
          title: 'Nothing here yet',
          subtitle: 'Start adding screens under lib/application/pages/ using Ink theme tokens.',
          action: ShadButton.secondary(onPressed: () => showAppToast('Ready to build!'), child: const Text('Create first item')),
        ),
      ),
    ];
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 16, bottom: 8),
            child: Text(title, style: text.titleSmall!.copyWith(color: colors.mutedForeground)),
          ),
          Container(
            padding: const EdgeInsetsDirectional.all(16),
            decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
            child: child,
          ),
        ],
      ),
    );
  }
}
