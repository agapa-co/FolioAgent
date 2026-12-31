import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/settings/sections/peer_sync_section.dart';
import 'package:folio_agent/application/pages/settings/widgets/settings_option_button.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_background_job_runner.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/providers/library/knowledge_providers.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Builds all Ink-styled sections for `Settings -> Sync & Power`.
List<Widget> buildSyncPowerSettingsSections(BuildContext context, WidgetRef ref) {
  final colors = ShadTheme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final syncSettings = ref.watch(backgroundSyncSettingsProvider);
  final powerState = ref.watch(batteryPowerStateProvider).asData?.value;
  final powerPolicy = syncSettings.powerPolicy;
  final watchSnapshot = ref.watch(fileWatchSnapshotProvider).asData?.value;
  final sidecarConfig = ref.watch(markdownSidecarControllerProvider);

  return [
    SettingsSection(
      header: 'Folder monitoring & background sync',
      children: [
        SettingsTile(
          key: const Key('settings_live_watching_tile'),
          icon: Icons.visibility_rounded,
          title: 'Live folder watching',
          subtitle: watchSnapshot != null && watchSnapshot.activeWatchCount > 0
              ? 'Monitoring ${watchSnapshot.activeWatchCount} active ${watchSnapshot.activeWatchCount == 1 ? 'folder' : 'folders'} for file edits, renames & deletions'
              : 'Automatically detect file changes on desktop (SAF hints + scheduled rescans on Android)',
          trailing: ShadSwitch(
            key: const Key('settings_live_watching_switch'),
            value: syncSettings.liveWatchingEnabled,
            onChanged: (value) => unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setLiveWatchingEnabled(value)),
          ),
          showChevron: false,
          onTap: () =>
              unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setLiveWatchingEnabled(!syncSettings.liveWatchingEnabled)),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.schedule_rounded, size: AppIconSize.standard, color: colors.foreground),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Periodic background rescan', style: textTheme.bodyLarge),
                        Text(
                          'Uses WorkManager on Android and non-blocking background scheduling on desktop',
                          style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ShadSelect<BackgroundRescanInterval>(
                key: const Key('settings_rescan_interval_select'),
                semanticLabel: 'Periodic background rescan interval',
                minWidth: 220,
                initialValue: syncSettings.rescanInterval,
                onChanged: (val) {
                  if (val != null) {
                    unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setRescanInterval(val));
                  }
                },
                selectedOptionBuilder: (_, val) => Text(
                  val.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                ),
                options: [for (final opt in BackgroundRescanInterval.values) ShadOption(value: opt, child: Text(opt.label))],
              ),
            ],
          ),
        ),
        if (!isAndroid)
          Padding(
            padding: const EdgeInsetsDirectional.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.memory_rounded, size: AppIconSize.standard, color: colors.foreground),
                    const SizedBox(width: 12),
                    Expanded(child: Text('Desktop indexing concurrency', style: textTheme.bodyLarge)),
                    StatusPill(key: const Key('settings_concurrency_pill'), label: '${syncSettings.clampedDesktopConcurrency} workers'),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Parallel extraction workers on Windows and Linux (1–8). Lower values keep older CPUs quieter.',
                  style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                ),
                Semantics(
                  label: 'Desktop indexing concurrency workers',
                  child: Slider(
                    key: const Key('settings_concurrency_slider'),
                    value: syncSettings.clampedDesktopConcurrency.toDouble(),
                    min: 1,
                    max: 8,
                    divisions: 7,
                    semanticFormatterCallback: (v) => '${v.round()} workers',
                    activeColor: colors.primary,
                    inactiveColor: colors.secondary,
                    onChanged: (value) =>
                        unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setDesktopIndexingConcurrency(value.round())),
                  ),
                ),
              ],
            ),
          ),
        SettingsTile(
          key: const Key('settings_notifications_tile'),
          icon: Icons.notifications_rounded,
          title: 'Completion notifications',
          subtitle: 'Show OS notifications after long indexing jobs, model downloads, or watch warnings',
          trailing: ShadSwitch(
            key: const Key('settings_notifications_switch'),
            value: syncSettings.notificationsEnabled,
            onChanged: (value) => unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setNotificationsEnabled(value)),
          ),
          showChevron: false,
          onTap: () =>
              unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setNotificationsEnabled(!syncSettings.notificationsEnabled)),
        ),
      ],
    ),
    const SizedBox(height: 24),
    buildPeerSyncSettingsSection(context, ref),
    const SizedBox(height: 24),
    SettingsSection(
      header: 'Obsidian Markdown sidecar mirror',
      children: [
        SettingsTile(
          key: const Key('settings_markdown_sidecar_tile'),
          icon: Icons.description_rounded,
          title: 'Auto-mirror reading notes to Markdown',
          subtitle: sidecarConfig.isActive
              ? 'Debounced `.notes.md` mirror active in ${sidecarConfig.notesDirectoryPath}'
              : 'Automatically mirror highlights, notes, bookmarks & tags into a dedicated Notes/ folder without touching original files',
          trailing: ShadSwitch(
            key: const Key('settings_markdown_sidecar_switch'),
            semanticLabel: 'Auto-mirror reading notes to Markdown',
            value: sidecarConfig.enabled,
            onChanged: (value) => unawaited(_toggleMarkdownSidecar(ref, value)),
          ),
          showChevron: false,
          onTap: () => unawaited(_toggleMarkdownSidecar(ref, !sidecarConfig.enabled)),
        ),
        SettingsTile(
          key: const Key('settings_markdown_sidecar_folder_tile'),
          icon: Icons.folder_open_rounded,
          title: 'Sidecar Notes folder',
          subtitle: sidecarConfig.notesDirectoryPath ?? 'Choose an Obsidian vault or Notes/ directory',
          trailing: sidecarConfig.notesDirectoryPath != null
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ShadButton.secondary(
                      key: const Key('settings_markdown_sidecar_mirror_now_button'),
                      size: ShadButtonSize.sm,
                      onPressed: () => unawaited(_mirrorAllNotesNow(ref)),
                      child: const Text('Mirror now'),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      key: const Key('settings_markdown_sidecar_clear_button'),
                      tooltip: 'Clear sidecar folder',
                      icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                      onPressed: () => unawaited(ref.read(markdownSidecarControllerProvider.notifier).setNotesDirectoryPath(null)),
                    ),
                  ],
                )
              : null,
          onTap: () => unawaited(_pickSidecarFolder(ref)),
        ),
      ],
    ),
    const SizedBox(height: 24),
    SettingsSection(
      header: 'Battery & power guards',
      children: [
        SettingsTile(
          key: const Key('settings_power_status_tile'),
          icon: (powerState?.isPowerConstrained(thresholdPercent: powerPolicy.clampedThreshold) ?? false)
              ? Icons.battery_alert_rounded
              : ((powerState?.isCharging ?? true) ? Icons.battery_charging_full_rounded : Icons.battery_std_rounded),
          title: 'Power status',
          subtitle: 'Indexing and local AI models respect low battery and OS Power Saver mode',
          trailing: StatusPill(
            label: powerState == null ? 'Checking' : powerState.summaryLabel(thresholdPercent: powerPolicy.clampedThreshold),
            tone: (powerState?.isPowerConstrained(thresholdPercent: powerPolicy.clampedThreshold) ?? false)
                ? StatusPillTone.warning
                : StatusPillTone.neutral,
          ),
          showChevron: false,
        ),
        SettingsTile(
          key: const Key('settings_power_low_battery_tile'),
          icon: Icons.battery_2_bar_rounded,
          title: 'Pause indexing on low battery',
          subtitle: 'Pause indexing and embedding at or below ${powerPolicy.clampedThreshold}% when unplugged',
          trailing: ShadSwitch(
            key: const Key('settings_power_low_battery_switch'),
            semanticLabel: 'Pause indexing on low battery',
            value: powerPolicy.pauseIndexingOnLowBattery,
            onChanged: (value) => unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setPauseIndexingOnLowBattery(value)),
          ),
          showChevron: false,
          onTap: () => unawaited(
            ref.read(backgroundSyncSettingsProvider.notifier).setPauseIndexingOnLowBattery(!powerPolicy.pauseIndexingOnLowBattery),
          ),
        ),
        SettingsTile(
          key: const Key('settings_power_saver_tile'),
          icon: Icons.energy_savings_leaf_rounded,
          title: 'Pause indexing in Power Saver mode',
          subtitle: 'Respect Android Battery Saver, Windows Battery Saver and Linux power-saver profile',
          trailing: ShadSwitch(
            key: const Key('settings_power_saver_switch'),
            semanticLabel: 'Pause indexing in Power Saver mode',
            value: powerPolicy.pauseIndexingInPowerSaveMode,
            onChanged: (value) => unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setPauseIndexingInPowerSaveMode(value)),
          ),
          showChevron: false,
          onTap: () => unawaited(
            ref.read(backgroundSyncSettingsProvider.notifier).setPauseIndexingInPowerSaveMode(!powerPolicy.pauseIndexingInPowerSaveMode),
          ),
        ),
        SettingsTile(
          key: const Key('settings_power_models_tile'),
          icon: Icons.memory_rounded,
          title: 'Confirm before running local AI on low power',
          subtitle: 'Ask before loading or running on-device GGUF models when battery is low or Power Saver is on',
          trailing: ShadSwitch(
            key: const Key('settings_power_models_switch'),
            semanticLabel: 'Confirm before running local AI on low power',
            value: powerPolicy.guardLocalModelsOnLowBattery || powerPolicy.guardLocalModelsInPowerSaveMode,
            onChanged: (value) => unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setGuardLocalModels(value)),
          ),
          showChevron: false,
          onTap: () => unawaited(
            ref
                .read(backgroundSyncSettingsProvider.notifier)
                .setGuardLocalModels(!(powerPolicy.guardLocalModelsOnLowBattery || powerPolicy.guardLocalModelsInPowerSaveMode)),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.battery_alert_rounded, size: AppIconSize.standard, color: colors.foreground),
                  const SizedBox(width: 12),
                  Expanded(child: Text('Low battery threshold', style: textTheme.bodyLarge)),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (final pct in const [15, 20, 25, 30]) ...[
                    if (pct != 15) const SizedBox(width: 8),
                    Expanded(
                      child: SettingsOptionButton(
                        key: Key('settings_power_threshold_$pct'),
                        label: '$pct%',
                        selected: powerPolicy.clampedThreshold == pct,
                        onTap: () => unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setLowBatteryThresholdPercent(pct)),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        if (isAndroid || syncSettings.rescanInterval.isEnabled) ...[
          SettingsTile(
            key: const Key('settings_require_charging_tile'),
            icon: Icons.battery_charging_full_rounded,
            title: 'Scheduled rescans only while charging',
            subtitle: 'Respect Android Doze and battery constraints during scheduled background rescans',
            trailing: ShadSwitch(
              key: const Key('settings_require_charging_switch'),
              value: syncSettings.requireCharging,
              onChanged: (value) => unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setRequireCharging(value)),
            ),
            showChevron: false,
            onTap: () => unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setRequireCharging(!syncSettings.requireCharging)),
          ),
          SettingsTile(
            key: const Key('settings_require_battery_tile'),
            icon: Icons.battery_std_rounded,
            title: 'Skip scheduled rescans on low battery',
            subtitle: 'Defer scheduled WorkManager rescans whenever the OS reports low battery',
            trailing: ShadSwitch(
              key: const Key('settings_require_battery_switch'),
              value: syncSettings.requireBatteryNotLow,
              onChanged: (value) => unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setRequireBatteryNotLow(value)),
            ),
            showChevron: false,
            onTap: () =>
                unawaited(ref.read(backgroundSyncSettingsProvider.notifier).setRequireBatteryNotLow(!syncSettings.requireBatteryNotLow)),
          ),
        ],
      ],
    ),
  ];
}

Future<void> _toggleMarkdownSidecar(WidgetRef ref, bool enable) async {
  try {
    final notifier = ref.read(markdownSidecarControllerProvider.notifier);
    if (enable && (ref.read(markdownSidecarControllerProvider).notesDirectoryPath?.isEmpty ?? true)) {
      final picked = await notifier.pickNotesDirectory();
      if (picked != null) {
        showAppToast('Markdown sidecar mirroring enabled in $picked', type: ToastificationType.success);
      }
      return;
    }
    await notifier.setEnabled(enable);
    showAppToast(enable ? 'Markdown sidecar mirroring enabled' : 'Markdown sidecar mirroring paused', type: ToastificationType.info);
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Could not update Markdown sidecar setting: $e', type: ToastificationType.error);
  }
}

Future<void> _pickSidecarFolder(WidgetRef ref) async {
  try {
    final picked = await ref.read(markdownSidecarControllerProvider.notifier).pickNotesDirectory();
    if (picked != null) {
      showAppToast('Selected Markdown Notes folder: $picked', type: ToastificationType.success);
    }
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Could not pick Markdown Notes folder: $e', type: ToastificationType.error);
  }
}

Future<void> _mirrorAllNotesNow(WidgetRef ref) async {
  try {
    final count = await ref.read(markdownSidecarControllerProvider.notifier).mirrorAllAnnotatedDocumentsNow();
    showAppToast(
      count == 0
          ? 'No annotated documents to mirror yet.'
          : 'Mirrored $count annotated ${count == 1 ? 'document' : 'documents'} to Markdown',
      type: ToastificationType.success,
    );
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Markdown sidecar mirror failed: $e', type: ToastificationType.error);
  }
}
