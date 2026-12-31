import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/shortcuts/app_shortcuts.dart';
import 'package:folio_agent/application/core/widgets/components/accent_color_selector.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/application/core/widgets/overlays/quick_search_overlay.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/settings/widgets/settings_option_button.dart';
import 'package:folio_agent/domain/common/app_version_info.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/providers/ui/animations_enabled_provider.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/ui/theme_mode_notifier.dart';
import 'package:folio_agent/providers/system/update_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Builds all Ink-styled sections for `Settings -> General`.
List<Widget> buildGeneralSettingsSections(
  BuildContext context,
  WidgetRef ref, {
  required VoidCallback onOpenUpdates,
  VoidCallback? onOpenSupport,
}) {
  final colors = ShadTheme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final themeMode = ref.watch(themeModeProvider);
  final accentColor = ref.watch(accentColorProvider);
  final animationsEnabled = ref.watch(animationsEnabledProvider);
  final portableConfig = ref.watch(portableModeConfigProvider);
  final trayConfig = ref.watch(trayHotkeyConfigProvider);
  final versionInfo = ref.watch(appVersionInfoProvider).asData?.value ?? AppVersionInfo.unknown;

  return [
    SettingsSection(
      header: 'Appearance',
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.contrast_rounded, size: AppIconSize.standard, color: colors.foreground),
                  const SizedBox(width: 12),
                  Expanded(child: Text('Theme', style: textTheme.bodyLarge)),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: SettingsOptionButton(
                      key: const Key('theme_mode_system'),
                      label: 'System',
                      selected: themeMode == ThemeMode.system,
                      onTap: () => ref.read(themeModeProvider.notifier).setTheme(ThemeMode.system),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SettingsOptionButton(
                      key: const Key('theme_mode_light'),
                      label: 'Light',
                      selected: themeMode == ThemeMode.light,
                      onTap: () => ref.read(themeModeProvider.notifier).setTheme(ThemeMode.light),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SettingsOptionButton(
                      key: const Key('theme_mode_dark'),
                      label: 'Dark',
                      selected: themeMode == ThemeMode.dark,
                      onTap: () => ref.read(themeModeProvider.notifier).setTheme(ThemeMode.dark),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.palette_rounded, size: AppIconSize.standard, color: colors.foreground),
                  const SizedBox(width: 12),
                  Expanded(child: Text('Accent color', style: textTheme.bodyLarge)),
                ],
              ),
              const SizedBox(height: 12),
              AccentColorSelector(
                key: const Key('settings_accent_color_selector'),
                selected: accentColor,
                onSelected: (accent) => unawaited(ref.read(accentColorProvider.notifier).setAccent(accent)),
              ),
            ],
          ),
        ),
        SettingsTile(
          icon: Icons.animation_rounded,
          title: 'Animations',
          subtitle: 'Disable motion for reduced-motion accessibility',
          trailing: ShadSwitch(
            key: const Key('settings_animations_switch'),
            semanticLabel: 'Enable animations',
            value: animationsEnabled,
            onChanged: (value) => ref.read(animationsEnabledProvider.notifier).setEnabled(value),
          ),
          onTap: () => ref.read(animationsEnabledProvider.notifier).toggle(),
        ),
      ],
    ),
    const SizedBox(height: 24),
    SettingsSection(
      header: 'Desktop & storage',
      children: [
        SettingsTile(
          key: const Key('settings_portable_mode_tile'),
          icon: portableConfig.isPortable ? Icons.usb_rounded : Icons.storage_rounded,
          title: portableConfig.isPortable ? 'Windows Portable Mode' : 'Storage mode',
          subtitle: portableConfig.isPortable
              ? 'Storing SQLite database, settings & models beside executable (${portableConfig.rootDirectoryPath})'
              : 'Standard user storage. Place a portable.flag file beside the Windows executable to enable Portable Mode.',
          trailing: StatusPill(
            label: portableConfig.isPortable ? 'Portable' : 'Standard',
            tone: portableConfig.isPortable ? StatusPillTone.success : StatusPillTone.neutral,
            filled: portableConfig.isPortable,
          ),
          showChevron: false,
        ),
        SettingsTile(
          key: const Key('settings_keyboard_shortcuts_tile'),
          icon: Icons.keyboard_rounded,
          title: 'Keyboard shortcuts',
          subtitle: 'Ctrl+K search, Alt+Space quick overlay, Ctrl+N new chat, Ctrl+1..4 tabs, Ctrl+F find',
          onTap: () => unawaited(showKeyboardShortcutsDialog(context)),
        ),
        if (isDesktop) ...[
          SettingsTile(
            key: const Key('settings_tray_enabled_tile'),
            icon: Icons.dock_rounded,
            title: 'Desktop system tray / menu-bar icon',
            subtitle: 'Keep a lightweight resident tray shortcut when supported by the OS window manager',
            trailing: ShadSwitch(
              key: const Key('settings_tray_enabled_switch'),
              semanticLabel: 'Enable desktop system tray icon',
              value: trayConfig.trayEnabled,
              onChanged: (value) => unawaited(ref.read(trayHotkeyConfigProvider.notifier).setTrayEnabled(value)),
            ),
            showChevron: false,
            onTap: () => unawaited(ref.read(trayHotkeyConfigProvider.notifier).setTrayEnabled(!trayConfig.trayEnabled)),
          ),
          SettingsTile(
            key: const Key('settings_global_hotkey_tile'),
            icon: Icons.bolt_rounded,
            title: 'Global Quick-Search hotkey (${trayConfig.hotkeyAccelerator})',
            subtitle: 'Summon the compact Quick-Search overlay via native hotkey bridge or Alt+Space in-app',
            trailing: ShadSwitch(
              key: const Key('settings_global_hotkey_switch'),
              semanticLabel: 'Enable global Quick-Search hotkey',
              value: trayConfig.globalHotkeyEnabled,
              onChanged: (value) => unawaited(ref.read(trayHotkeyConfigProvider.notifier).setGlobalHotkeyEnabled(value)),
            ),
            showChevron: false,
            onTap: () => unawaited(ref.read(trayHotkeyConfigProvider.notifier).setGlobalHotkeyEnabled(!trayConfig.globalHotkeyEnabled)),
          ),
          SettingsTile(
            key: const Key('settings_open_quick_search_tile'),
            icon: Icons.search_rounded,
            title: 'Open Quick-Search overlay',
            subtitle: 'Test the compact Spotlight-style instant search dialog',
            onTap: () => unawaited(showQuickSearchOverlay(context)),
          ),
        ],
      ],
    ),
    const SizedBox(height: 24),
    SettingsSection(
      header: 'About',
      children: [
        SettingsTile(
          key: const Key('settings_app_version_tile'),
          icon: Icons.info_outline_rounded,
          title: versionInfo.displayAppName,
          subtitle: versionInfo.hasVersion
              ? 'Tap to copy version info (${versionInfo.versionWithBuild})'
              : 'Privacy-first offline document intelligence',
          trailing: versionInfo.hasVersion ? StatusPill(key: const Key('settings_app_version_pill'), label: versionInfo.fullLabel) : null,
          showChevron: false,
          onTap: versionInfo.hasVersion
              ? () {
                  unawaited(Clipboard.setData(ClipboardData(text: versionInfo.copyableSummary)));
                  showAppToast('Copied ${versionInfo.copyableSummary}', type: ToastificationType.success);
                }
              : null,
        ),
        Builder(
          builder: (context) {
            final rustHealth = ref.watch(rustEngineHealthProvider);
            final info = rustHealth.info;
            final subtitle = info != null
                ? 'v${info.engineVersion} · ${info.targetArch} · SIMD: ${info.simdSummary} · ${info.rayonMaxThreads} threads'
                : 'Running pure-Dart compute paths (${rustHealth.statusLabel})';
            return SettingsTile(
              key: const Key('settings_rust_engine_tile'),
              icon: Icons.memory_rounded,
              title: 'Native compute engine',
              subtitle: subtitle,
              trailing: StatusPill(
                key: const Key('settings_rust_engine_pill'),
                label: rustHealth.statusLabel,
                tone: rustHealth.isAvailable && rustHealth.pingOk ? StatusPillTone.success : StatusPillTone.neutral,
              ),
              showChevron: false,
              onTap: () {
                unawaited(Clipboard.setData(ClipboardData(text: rustHealth.copyableSummary)));
                showAppToast('Copied native engine diagnostics', type: ToastificationType.success);
              },
            );
          },
        ),
        Builder(
          builder: (context) {
            final updateState = ref.watch(appUpdateProvider);
            final hasUpdate = updateState.hasAvailableUpdate;
            final tag = updateState.latestRelease?.parsedVersion?.displayLabel ?? updateState.latestRelease?.tagName;
            return SettingsTile(
              key: const Key('settings_general_updates_tile'),
              icon: Icons.system_update_rounded,
              title: 'Software updates',
              subtitle: hasUpdate && tag != null
                  ? '$tag available on GitHub Releases'
                  : '${updateState.settings.frequency.shortLabel} · GitHub Releases',
              trailing: hasUpdate ? const StatusPill(label: 'Update available', tone: StatusPillTone.primary, filled: true) : null,
              onTap: onOpenUpdates,
            );
          },
        ),
        if (onOpenSupport != null)
          SettingsTile(
            key: const Key('settings_general_support_tile'),
            icon: Icons.favorite_outline_rounded,
            title: 'Support & Donate',
            subtitle: 'Keep FolioAgent free, private & offline-first',
            onTap: onOpenSupport,
          ),
      ],
    ),
  ];
}
