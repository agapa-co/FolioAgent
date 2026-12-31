import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/ai_assistant/widgets/markdown_message_view.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/updates/updates.dart';
import 'package:folio_agent/providers/system/update_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Builds the full list of Ink-styled sections for `Settings -> Updates`.
List<Widget> buildUpdatesSettingsSections(BuildContext context, WidgetRef ref) {
  return const [
    _UpdateStatusCardSection(),
    SizedBox(height: 24),
    _ReleaseDetailsSection(),
    _UpdateScheduleSection(),
    SizedBox(height: 24),
    _ReleaseChannelAndSourceSection(),
  ];
}

class _UpdateStatusCardSection extends ConsumerWidget {
  const _UpdateStatusCardSection();

  Future<void> _handleCheckNow(WidgetRef ref) async {
    final notifier = ref.read(appUpdateProvider.notifier);
    final release = await notifier.checkForUpdates(manual: true);
    final nextState = ref.read(appUpdateProvider);
    if (nextState.status == UpdateCheckStatus.error && nextState.errorMessage != null) {
      showAppToast(nextState.errorMessage!, type: ToastificationType.error);
      return;
    }
    if (release != null) {
      final label = release.parsedVersion?.displayLabel ?? release.tagName;
      showAppToast('Update available: $label', type: ToastificationType.info);
    } else if (nextState.status == UpdateCheckStatus.upToDate) {
      showAppToast('You are running the latest version.', type: ToastificationType.success);
    }
  }

  Future<void> _handleDownload(WidgetRef ref, ReleaseAsset asset) async {
    final file = await ref.read(appUpdateProvider.notifier).downloadAsset(asset);
    if (file != null) {
      final verifiedText = file.checksumVerified ? ' (SHA-256 verified)' : '';
      showAppToast('Downloaded ${asset.name}$verifiedText', type: ToastificationType.success);
    } else {
      final dl = ref.read(appUpdateProvider).download;
      if (dl.phase == UpdateDownloadPhase.failed && dl.errorMessage != null) {
        showAppToast(dl.errorMessage!, type: ToastificationType.error);
      }
    }
  }

  Future<void> _handleInstallOrOpen(BuildContext context, WidgetRef ref) async {
    try {
      final outcome = await ref.read(appUpdateProvider.notifier).launchDownloadedUpdate();
      switch (outcome) {
        case UpdateInstallOutcome.launched:
          showAppToast('Launched update installer.', type: ToastificationType.success);
        case UpdateInstallOutcome.revealedInFolder:
          showAppToast('Opened update package in file manager.', type: ToastificationType.info);
        case UpdateInstallOutcome.permissionRequired:
          if (!context.mounted) return;
          final openSettings = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AppDialog(
              title: 'Allow app installs',
              actions: [
                ShadButton.ghost(
                  size: ShadButtonSize.sm,
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Cancel'),
                ),
                ShadButton(
                  size: ShadButtonSize.sm,
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('Open settings'),
                ),
              ],
              child: const Text(
                'Android requires permission to install APK updates downloaded from GitHub Releases. '
                'Enable "Allow from this source" for FolioAgent, then tap Install update again.',
              ),
            ),
          );
          if (openSettings == true) {
            await ref.read(appUpdateProvider.notifier).openUnknownSourcesSettings();
          }
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _handleOpenGitHub(WidgetRef ref, {String? url}) async {
    try {
      await ref.read(appUpdateProvider.notifier).openReleasePage(urlOverride: url);
    } on UserFacingException catch (e) {
      final fallbackUrl = url ?? ref.read(appUpdateProvider).latestRelease?.htmlUrl ?? ref.read(updateConfigProvider).releasesPageUrl;
      unawaited(Clipboard.setData(ClipboardData(text: fallbackUrl)));
      showAppToast('${e.message} Link copied to clipboard.', type: ToastificationType.warning);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final updateState = ref.watch(appUpdateProvider);
    final installer = ref.watch(updateInstallerProvider);
    final release = updateState.latestRelease;
    final recommended = updateState.recommendedAsset;
    final download = updateState.download;
    final isSkipped = updateState.isLatestSkipped;

    final (IconData statusIcon, Color iconColor, String headline, StatusPill pill) = switch (updateState.status) {
      UpdateCheckStatus.checking => (
        Icons.sync_rounded,
        colors.primary,
        'Checking GitHub Releases…',
        const StatusPill(key: Key('updates_status_pill'), label: 'Checking', tone: StatusPillTone.primary),
      ),
      UpdateCheckStatus.updateAvailable when !isSkipped => (
        Icons.system_update_rounded,
        colors.primary,
        'Update available',
        StatusPill(
          key: const Key('updates_status_pill'),
          label: release?.parsedVersion?.displayLabel ?? release?.tagName ?? 'New release',
          tone: StatusPillTone.primary,
          filled: true,
        ),
      ),
      UpdateCheckStatus.updateAvailable => (
        Icons.notifications_off_rounded,
        colors.mutedForeground,
        'Update skipped',
        StatusPill(key: const Key('updates_status_pill'), label: release?.tagName ?? 'Skipped', tone: StatusPillTone.neutral),
      ),
      UpdateCheckStatus.upToDate => (
        Icons.verified_rounded,
        colors.success,
        'You\'re up to date',
        const StatusPill(key: Key('updates_status_pill'), label: 'Up to date', tone: StatusPillTone.success),
      ),
      UpdateCheckStatus.error => (
        Icons.error_outline_rounded,
        colors.destructive,
        'Could not check for updates',
        const StatusPill(key: Key('updates_status_pill'), label: 'Error', tone: StatusPillTone.destructive),
      ),
      UpdateCheckStatus.idle => (
        Icons.cloud_download_rounded,
        colors.foreground,
        'Software updates',
        StatusPill(key: const Key('updates_status_pill'), label: updateState.settings.frequency.shortLabel, tone: StatusPillTone.neutral),
      ),
    };

    final installedLabel = updateState.currentVersion.hasVersion
        ? updateState.currentVersion.copyableSummary
        : updateState.currentVersion.displayAppName;
    final now = ref.read(updateClockProvider)();
    final lastCheckedLabel = formatTimestamp(updateState.settings.lastCheckedAt, now: now);
    final nextCheckLabel = _formatNextCheckLabel(updateState.settings, now: now);

    return SettingsSection(
      header: 'Status',
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (updateState.isChecking)
                    SizedBox(
                      width: AppIconSize.standard,
                      height: AppIconSize.standard,
                      child: CircularProgressIndicator(strokeWidth: 2, color: colors.primary),
                    )
                  else
                    Icon(statusIcon, size: AppIconSize.standard, color: iconColor),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      headline,
                      key: const Key('updates_status_headline'),
                      style: textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  pill,
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Installed: $installedLabel',
                key: const Key('updates_installed_version_text'),
                style: textTheme.bodyMedium!.copyWith(color: colors.foreground, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              const SizedBox(height: 4),
              Text(
                'Last checked: $lastCheckedLabel · $nextCheckLabel',
                key: const Key('updates_schedule_summary_text'),
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
              ),
              if (updateState.status == UpdateCheckStatus.error && updateState.errorMessage != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsetsDirectional.all(12),
                  decoration: BoxDecoration(
                    color: colors.secondary,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    border: Border.all(color: colors.destructive),
                  ),
                  child: Text(
                    updateState.errorMessage!,
                    key: const Key('updates_error_banner'),
                    style: textTheme.bodySmall!.copyWith(color: colors.destructive),
                  ),
                ),
              ],
              if (download.phase != UpdateDownloadPhase.idle && download.phase != UpdateDownloadPhase.cancelled) ...[
                const SizedBox(height: 16),
                _DownloadProgressCard(
                  download: download,
                  supportsReveal: installer.supportsRevealInFolder,
                  onCancel: () => ref.read(appUpdateProvider.notifier).cancelDownload(),
                  onInstall: () => unawaited(_handleInstallOrOpen(context, ref)),
                  onReveal: () async {
                    try {
                      await ref.read(appUpdateProvider.notifier).revealDownloadedUpdate();
                    } on UserFacingException catch (e) {
                      showAppToast(e.message, type: ToastificationType.error);
                    }
                  },
                ),
              ],
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (updateState.status == UpdateCheckStatus.updateAvailable && !download.isActive && !download.isCompleted) ...[
                    if (recommended != null)
                      ShadButton(
                        key: const Key('updates_download_primary_button'),
                        size: ShadButtonSize.sm,
                        leading: const Icon(Icons.download_rounded, size: AppIconSize.control),
                        onPressed: () => unawaited(_handleDownload(ref, recommended)),
                        child: Text('Download (${formatByteSize(recommended.sizeBytes)})'),
                      )
                    else
                      ShadButton(
                        key: const Key('updates_open_github_primary_button'),
                        size: ShadButtonSize.sm,
                        leading: const Icon(Icons.open_in_new_rounded, size: AppIconSize.control),
                        onPressed: () => unawaited(_handleOpenGitHub(ref)),
                        child: const Text('Download on GitHub'),
                      ),
                  ],
                  if (updateState.status != UpdateCheckStatus.updateAvailable)
                    ShadButton(
                      key: const Key('updates_check_now_button'),
                      size: ShadButtonSize.sm,
                      enabled: !updateState.isChecking && !download.isActive,
                      leading: const Icon(Icons.refresh_rounded, size: AppIconSize.control),
                      onPressed: () => unawaited(_handleCheckNow(ref)),
                      child: Text(updateState.isChecking ? 'Checking…' : 'Check for updates'),
                    )
                  else
                    ShadButton.outline(
                      key: const Key('updates_check_now_button'),
                      size: ShadButtonSize.sm,
                      enabled: !updateState.isChecking && !download.isActive,
                      leading: const Icon(Icons.refresh_rounded, size: AppIconSize.control),
                      onPressed: () => unawaited(_handleCheckNow(ref)),
                      child: const Text('Check again'),
                    ),
                  if (release != null)
                    ShadButton.outline(
                      key: const Key('updates_view_release_button'),
                      size: ShadButtonSize.sm,
                      leading: const Icon(Icons.open_in_new_rounded, size: AppIconSize.control),
                      onPressed: () => unawaited(_handleOpenGitHub(ref, url: release.htmlUrl)),
                      child: const Text('Open on GitHub'),
                    ),
                  if (updateState.status == UpdateCheckStatus.updateAvailable && release != null && !isSkipped && !download.isActive)
                    ShadButton.ghost(
                      key: const Key('updates_skip_version_button'),
                      size: ShadButtonSize.sm,
                      onPressed: () {
                        unawaited(ref.read(appUpdateProvider.notifier).skipVersion(release.tagName));
                        showAppToast('Skipped ${release.tagName}. You will be notified on the next release.');
                      },
                      child: const Text('Skip this version'),
                    ),
                  if (isSkipped)
                    ShadButton.outline(
                      key: const Key('updates_unskip_version_button'),
                      size: ShadButtonSize.sm,
                      onPressed: () {
                        unawaited(ref.read(appUpdateProvider.notifier).clearSkippedVersion());
                        showAppToast('Restored update notifications for ${release?.tagName ?? 'latest release'}.');
                      },
                      child: const Text('Restore version'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _formatNextCheckLabel(UpdateSettings settings, {required DateTime now}) {
    if (!settings.frequency.isAutomatic) return 'Manual checks only';
    final next = settings.nextCheckAt;
    if (next == null) return '${settings.frequency.shortLabel} on startup';
    final remaining = next.difference(now.toUtc());
    if (remaining.isNegative || remaining.inMinutes < 1) {
      return 'Next check due now';
    }
    if (remaining.inHours < 24) {
      final hours = remaining.inHours.clamp(1, 23);
      return 'Next check in ${hours}h';
    }
    final days = remaining.inDays;
    return 'Next check in $days ${days == 1 ? 'day' : 'days'}';
  }
}

class _DownloadProgressCard extends StatelessWidget {
  const _DownloadProgressCard({
    required this.download,
    required this.supportsReveal,
    required this.onCancel,
    required this.onInstall,
    required this.onReveal,
  });

  final UpdateDownloadState download;
  final bool supportsReveal;
  final VoidCallback onCancel;
  final VoidCallback onInstall;
  final VoidCallback onReveal;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final assetName = download.asset?.name ?? 'Update package';
    final progress = download.progress;

    return Container(
      key: const Key('updates_download_card'),
      width: double.infinity,
      padding: const EdgeInsetsDirectional.all(12),
      decoration: BoxDecoration(
        color: colors.secondary,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: download.phase == UpdateDownloadPhase.failed ? colors.destructive : colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                switch (download.phase) {
                  UpdateDownloadPhase.completed => Icons.check_circle_rounded,
                  UpdateDownloadPhase.failed => Icons.error_outline_rounded,
                  UpdateDownloadPhase.verifying => Icons.verified_user_rounded,
                  _ => Icons.downloading_rounded,
                },
                size: AppIconSize.control,
                color: switch (download.phase) {
                  UpdateDownloadPhase.completed => colors.success,
                  UpdateDownloadPhase.failed => colors.destructive,
                  _ => colors.primary,
                },
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(assetName, style: textTheme.labelLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              if (download.checksumVerified == true)
                const StatusPill(
                  key: Key('updates_checksum_verified_pill'),
                  label: 'SHA-256 verified',
                  icon: Icons.verified_user_rounded,
                  tone: StatusPillTone.success,
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (download.phase == UpdateDownloadPhase.downloading || download.phase == UpdateDownloadPhase.verifying) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: LinearProgressIndicator(
                value: download.phase == UpdateDownloadPhase.verifying ? null : progress,
                minHeight: 8,
                backgroundColor: colors.background,
                color: colors.primary,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    download.phase == UpdateDownloadPhase.verifying ? 'Verifying SHA-256 checksum…' : _formatDownloadMetrics(download),
                    style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
                ShadButton.ghost(
                  key: const Key('updates_cancel_download_button'),
                  size: ShadButtonSize.sm,
                  onPressed: onCancel,
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ] else if (download.phase == UpdateDownloadPhase.completed) ...[
            Text(
              'Ready to install (${formatByteSize(download.totalBytes)})',
              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ShadButton(
                  key: const Key('updates_install_button'),
                  size: ShadButtonSize.sm,
                  leading: const Icon(Icons.install_desktop_rounded, size: AppIconSize.control),
                  onPressed: onInstall,
                  child: const Text('Install / Open update'),
                ),
                if (supportsReveal)
                  ShadButton.outline(
                    key: const Key('updates_reveal_button'),
                    size: ShadButtonSize.sm,
                    leading: const Icon(Icons.folder_open_rounded, size: AppIconSize.control),
                    onPressed: onReveal,
                    child: const Text('Show in folder'),
                  ),
              ],
            ),
          ] else if (download.phase == UpdateDownloadPhase.failed && download.errorMessage != null) ...[
            Text(download.errorMessage!, style: textTheme.bodySmall!.copyWith(color: colors.destructive)),
          ],
        ],
      ),
    );
  }

  static String _formatDownloadMetrics(UpdateDownloadState dl) {
    final received = formatByteSize(dl.receivedBytes);
    final total = dl.totalBytes > 0 ? formatByteSize(dl.totalBytes) : null;
    final pct = dl.progress != null ? '${(dl.progress! * 100).round()}%' : null;
    final speed = dl.bytesPerSecond > 0 ? '${formatByteSize(dl.bytesPerSecond.round())}/s' : null;
    final parts = <String>[if (total != null) '$received / $total' else received, ?pct, ?speed];
    return parts.join(' · ');
  }
}

class _ReleaseDetailsSection extends ConsumerStatefulWidget {
  const _ReleaseDetailsSection();

  @override
  ConsumerState<_ReleaseDetailsSection> createState() => _ReleaseDetailsSectionState();
}

class _ReleaseDetailsSectionState extends ConsumerState<_ReleaseDetailsSection> {
  bool _showAllAssets = false;

  @override
  Widget build(BuildContext context) {
    final updateState = ref.watch(appUpdateProvider);
    final release = updateState.latestRelease;
    if (release == null) return const SizedBox.shrink();

    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final recommended = updateState.recommendedAsset;
    final downloadableAssets = release.downloadableAssets;
    final hasChecksums = release.checksumAsset != null || downloadableAssets.any((a) => a.sha256 != null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsSection(
          header: updateState.status == UpdateCheckStatus.updateAvailable ? 'Release notes & packages' : 'Latest GitHub release',
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(release.displayTitle, style: textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: 8),
                      if (release.isPrerelease) ...[
                        const StatusPill(label: 'Pre-release', tone: StatusPillTone.warning),
                        const SizedBox(width: 4),
                      ],
                      StatusPill(label: release.tagName),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (release.publishedAt != null) 'Published ${formatTimestamp(release.publishedAt)}',
                      if (hasChecksums) 'SHA-256 checksums available',
                    ].join(' · '),
                    style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                  ),
                  if (release.body.trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      key: const Key('updates_release_notes_card'),
                      width: double.infinity,
                      padding: const EdgeInsetsDirectional.all(12),
                      decoration: BoxDecoration(
                        color: colors.background,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(color: colors.border),
                      ),
                      child: MarkdownMessageView(markdown: release.body.trim()),
                    ),
                  ],
                ],
              ),
            ),
            if (recommended != null)
              SettingsTile(
                key: const Key('updates_recommended_asset_tile'),
                icon: Icons.verified_rounded,
                title: recommended.name,
                subtitle: 'Recommended for this device · ${formatByteSize(recommended.sizeBytes)}',
                trailing: ShadButton.outline(
                  size: ShadButtonSize.sm,
                  enabled: !updateState.download.isActive,
                  onPressed: () => unawaited(ref.read(appUpdateProvider.notifier).downloadAsset(recommended)),
                  child: const Text('Download'),
                ),
                showChevron: false,
              ),
            if (downloadableAssets.length > 1)
              SettingsTile(
                key: const Key('updates_toggle_all_assets_tile'),
                icon: _showAllAssets ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                title: _showAllAssets ? 'Hide all release packages' : 'All release packages (${downloadableAssets.length})',
                subtitle: 'Download another architecture, portable archive, or platform build',
                showChevron: false,
                onTap: () => setState(() => _showAllAssets = !_showAllAssets),
              ),
            if (_showAllAssets)
              for (final asset in downloadableAssets)
                SettingsTile(
                  key: Key('updates_asset_${asset.name}'),
                  icon: Icons.archive_rounded,
                  title: asset.name,
                  subtitle: formatByteSize(asset.sizeBytes),
                  trailing: ShadButton.ghost(
                    size: ShadButtonSize.sm,
                    enabled: !updateState.download.isActive,
                    onPressed: () => unawaited(ref.read(appUpdateProvider.notifier).downloadAsset(asset)),
                    child: const Text('Download'),
                  ),
                  showChevron: false,
                ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _UpdateScheduleSection extends ConsumerWidget {
  const _UpdateScheduleSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ShadTheme.of(context).colorScheme;
    final current = ref.watch(appUpdateProvider.select((s) => s.settings.frequency));

    return SettingsSection(
      header: 'Automatic check schedule',
      children: [
        for (final freq in UpdateCheckFrequency.values)
          SettingsTile(
            key: Key('updates_frequency_${freq.storageKey}'),
            icon: switch (freq) {
              UpdateCheckFrequency.daily => Icons.today_rounded,
              UpdateCheckFrequency.weekly => Icons.date_range_rounded,
              UpdateCheckFrequency.monthly => Icons.calendar_month_rounded,
              UpdateCheckFrequency.never => Icons.front_hand_rounded,
            },
            title: freq.label,
            subtitle: freq.description,
            trailing: Icon(
              freq == current ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
              size: AppIconSize.control,
              color: freq == current ? colors.primary : colors.mutedForeground,
            ),
            showChevron: false,
            onTap: () {
              unawaited(ref.read(appUpdateProvider.notifier).setFrequency(freq));
              showAppToast('Update check schedule set to ${freq.label}', type: ToastificationType.success);
            },
          ),
      ],
    );
  }
}

class _ReleaseChannelAndSourceSection extends ConsumerWidget {
  const _ReleaseChannelAndSourceSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updateState = ref.watch(appUpdateProvider);
    final config = ref.watch(updateConfigProvider);
    final includePre = updateState.settings.includePrereleases;
    final skippedTag = updateState.settings.skippedTag;

    return SettingsSection(
      header: 'Release channel & source',
      children: [
        SettingsTile(
          key: const Key('updates_prerelease_tile'),
          icon: Icons.science_rounded,
          title: 'Include pre-releases',
          subtitle: includePre ? 'Also check alpha, beta, and release-candidate tags on GitHub' : 'Stable releases only (recommended)',
          trailing: ShadSwitch(
            key: const Key('updates_prerelease_switch'),
            semanticLabel: 'Include pre-releases',
            value: includePre,
            onChanged: (value) => unawaited(ref.read(appUpdateProvider.notifier).setIncludePrereleases(value)),
          ),
          showChevron: false,
          onTap: () => unawaited(ref.read(appUpdateProvider.notifier).setIncludePrereleases(!includePre)),
        ),
        if (skippedTag != null)
          SettingsTile(
            key: const Key('updates_skipped_tag_tile'),
            icon: Icons.notifications_off_rounded,
            title: 'Skipped version: $skippedTag',
            subtitle: 'Notifications are muted for this tag until a newer release is published',
            trailing: ShadButton.outline(
              key: const Key('updates_clear_skipped_button'),
              size: ShadButtonSize.sm,
              onPressed: () {
                unawaited(ref.read(appUpdateProvider.notifier).clearSkippedVersion());
                showAppToast('Cleared skipped version $skippedTag.');
              },
              child: const Text('Clear'),
            ),
            showChevron: false,
          ),
        SettingsTile(
          key: const Key('updates_github_source_tile'),
          icon: Icons.open_in_new_rounded,
          title: 'GitHub Releases',
          subtitle: '${config.repositorySlug} · Uses ETag conditional checks to stay offline-friendly and respect rate limits',
          onTap: () async {
            try {
              await ref.read(appUpdateProvider.notifier).openReleasePage(urlOverride: config.releasesPageUrl);
            } on UserFacingException catch (e) {
              unawaited(Clipboard.setData(ClipboardData(text: config.releasesPageUrl)));
              showAppToast('${e.message} Releases URL copied.', type: ToastificationType.warning);
            }
          },
        ),
      ],
    );
  }
}
