import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/status/app_skeleton.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/library/documents_providers.dart';
import 'package:folio_agent/providers/library/folders_notifier.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/services/indexing/indexing_pipeline.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Folders tab inside [LibraryScreen]: watched folder cards, live indexing
/// progress bars, inotify warning banners, and per-folder actions.
class FoldersTabView extends ConsumerWidget {
  const FoldersTabView({
    super.key,
    required this.foldersAsync,
    required this.bottomPadding,
    required this.onAddFolders,
    required this.onScanAndIndex,
    required this.onForceReindex,
    required this.onResume,
    required this.onRegrantAccess,
    required this.onManageExclusions,
    required this.onRemove,
  });

  final AsyncValue<List<IndexedFolder>> foldersAsync;
  final double bottomPadding;
  final VoidCallback onAddFolders;
  final ValueChanged<IndexedFolder> onScanAndIndex;
  final ValueChanged<IndexedFolder> onForceReindex;
  final ValueChanged<IndexedFolder> onResume;
  final ValueChanged<IndexedFolder> onRegrantAccess;
  final ValueChanged<IndexedFolder> onManageExclusions;
  final ValueChanged<IndexedFolder> onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ShadTheme.of(context).colorScheme;
    final controllerState = ref.watch(foldersControllerProvider);
    final snapshot = ref.watch(indexingSnapshotProvider).asData?.value ?? IndexingPipelineSnapshot(updatedAt: DateTime.now().toUtc());
    final recentJobs = ref.watch(recentIndexingJobsProvider).asData?.value ?? const <IndexingJob>[];
    final watchSnapshot = ref.watch(fileWatchSnapshotProvider).asData?.value;

    final latestJobByFolder = <String, IndexingJob>{};
    for (final job in recentJobs) {
      latestJobByFolder.putIfAbsent(job.folderId, () => job);
    }
    final watchWarnings = watchSnapshot?.activeWarnings ?? const <FileWatchWarning>[];
    final inotifyWarnings = watchWarnings.where((w) => w.kind == FileWatchWarningKind.inotifyWatchLimitReached).toList();

    return foldersAsync.when(
      loading: () => ListView(
        key: const Key('folders_loading_skeleton'),
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 32),
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            DecoratedBox(
              decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
              child: const Padding(
                padding: EdgeInsetsDirectional.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [AppSkeleton(width: 160, height: 20), SizedBox(height: 8), AppSkeleton(width: 240, height: 12)],
                ),
              ),
            ),
          ],
        ],
      ),
      error: (error, _) => EmptyState(icon: Icons.error_outline_rounded, title: 'Could not load folders', subtitle: error.toString()),
      data: (folders) {
        if (folders.isEmpty) {
          return EmptyState(
            key: const Key('folders_empty_state'),
            icon: Icons.folder_open_rounded,
            title: 'No folders selected yet',
            subtitle:
                'Choose one or more local folders — or drag and drop folders here on desktop. FolioAgent remembers access permissions across restarts.',
            action: ShadButton(
              enabled: !controllerState.isPickingFolder,
              leading: const Icon(Icons.add_rounded, size: AppIconSize.control),
              onPressed: onAddFolders,
              child: const Text('Add folder'),
            ),
          );
        }

        return ListView(
          padding: EdgeInsetsDirectional.fromSTEB(16, 12, 16, bottomPadding),
          children: [
            if (inotifyWarnings.isNotEmpty) ...[_WatcherLimitWarningBanner(warning: inotifyWarnings.first), const SizedBox(height: 12)],
            for (var i = 0; i < folders.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              _StreamlinedFolderCard(
                folder: folders[i],
                isScanning: controllerState.scanningFolderIds.contains(folders[i].id),
                watchState: watchSnapshot?.folders[folders[i].id],
                runtimeState: snapshot.folderStates[folders[i].id],
                latestPersistedJob: latestJobByFolder[folders[i].id],
                onOpenFiles: () {
                  ref.read(documentFilterProvider.notifier).selectFolder(folders[i].id);
                  ref.read(libraryTabProvider.notifier).select(LibraryTab.files);
                },
                onToggleEnabled: (enabled) =>
                    ref.read(foldersControllerProvider.notifier).setFolderEnabled(folders[i].id, enabled: enabled),
                onScanAndIndex: () => onScanAndIndex(folders[i]),
                onForceReindex: () => onForceReindex(folders[i]),
                onPause: () => ref.read(indexingControllerProvider.notifier).pauseFolder(folders[i].id),
                onResume: () => onResume(folders[i]),
                onCancel: () => ref.read(indexingControllerProvider.notifier).cancelFolder(folders[i].id),
                onRegrantAccess: () => onRegrantAccess(folders[i]),
                onManageExclusions: () => onManageExclusions(folders[i]),
                onCheckAccess: () => ref.read(foldersControllerProvider.notifier).refreshAccessStatuses(),
                onCopyPath: () {
                  unawaited(Clipboard.setData(ClipboardData(text: folders[i].locator.displayPath)));
                  showAppToast('Copied folder path');
                },
                onRemove: () => onRemove(folders[i]),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _WatcherLimitWarningBanner extends StatelessWidget {
  const _WatcherLimitWarningBanner({required this.warning});

  final FileWatchWarning warning;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return DecoratedBox(
      key: const Key('folders_inotify_warning_banner'),
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.warning_amber_rounded, size: AppIconSize.standard, color: colors.warning),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Live watch limit reached (manual/scheduled rescan active)', style: textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(warning.message, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
                  if (warning.remediationHint != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      warning.remediationHint!,
                      style: textTheme.bodySmall!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StreamlinedFolderCard extends StatelessWidget {
  const _StreamlinedFolderCard({
    required this.folder,
    required this.isScanning,
    required this.watchState,
    required this.runtimeState,
    required this.latestPersistedJob,
    required this.onOpenFiles,
    required this.onToggleEnabled,
    required this.onScanAndIndex,
    required this.onForceReindex,
    required this.onPause,
    required this.onResume,
    required this.onCancel,
    required this.onRegrantAccess,
    required this.onManageExclusions,
    required this.onCheckAccess,
    required this.onCopyPath,
    required this.onRemove,
  });

  final IndexedFolder folder;
  final bool isScanning;
  final WatchedFolderState? watchState;
  final FolderIndexingState? runtimeState;
  final IndexingJob? latestPersistedJob;
  final VoidCallback onOpenFiles;
  final ValueChanged<bool> onToggleEnabled;
  final VoidCallback onScanAndIndex;
  final VoidCallback onForceReindex;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onCancel;
  final VoidCallback onRegrantAccess;
  final VoidCallback onManageExclusions;
  final VoidCallback onCheckAccess;
  final VoidCallback onCopyPath;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final job = runtimeState?.job ?? latestPersistedJob;
    final isRunning = runtimeState?.isRunning ?? false;
    final isPaused = job?.status == IndexingJobStatus.paused;
    final needsAccessFix = folder.accessStatus == FolderAccessStatus.permissionRevoked || folder.accessStatus == FolderAccessStatus.missing;

    final (StatusPillTone statusTone, String statusLabel, IconData statusIcon) = !folder.enabled
        ? (StatusPillTone.neutral, 'Paused', Icons.pause_circle_outline_rounded)
        : isRunning
        ? (StatusPillTone.primary, 'Indexing', Icons.sync_rounded)
        : isPaused
        ? (StatusPillTone.warning, 'Paused', Icons.pause_rounded)
        : switch (folder.accessStatus) {
            FolderAccessStatus.accessible => (
              StatusPillTone.success,
              watchState?.status == FileWatchFolderStatus.watching ? 'Live watch' : 'Healthy',
              watchState?.status == FileWatchFolderStatus.watching ? Icons.visibility_rounded : Icons.check_circle_rounded,
            ),
            FolderAccessStatus.permissionRevoked => (StatusPillTone.destructive, 'Permission revoked', Icons.lock_rounded),
            FolderAccessStatus.missing => (StatusPillTone.destructive, 'Path missing', Icons.folder_off_rounded),
            FolderAccessStatus.error => (StatusPillTone.warning, 'Access error', Icons.warning_amber_rounded),
            FolderAccessStatus.unknown => (StatusPillTone.neutral, 'Ready', Icons.folder_rounded),
          };

    final metaParts = <String>[
      '${folder.documentCount} ${folder.documentCount == 1 ? 'file' : 'files'}',
      formatByteSize(folder.totalSizeBytes),
      'Scanned ${formatTimestamp(folder.lastScannedAt)}',
      if (folder.exclusions.isNotEmpty) '${folder.exclusions.length} ${folder.exclusions.length == 1 ? 'exclusion' : 'exclusions'}',
    ];

    return DecoratedBox(
      key: Key('folder_card_${folder.id}'),
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    onTap: onOpenFiles,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsetsDirectional.only(top: 2),
                          child: Icon(
                            folder.enabled ? Icons.folder_rounded : Icons.folder_off_rounded,
                            size: AppIconSize.standard,
                            color: folder.enabled ? colors.foreground : colors.mutedForeground,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(folder.displayName, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 2),
                              Directionality(
                                textDirection: TextDirection.ltr,
                                child: Text(
                                  folder.locator.displayPath,
                                  style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFamily: 'monospace'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ShadSwitch(
                  key: Key('folder_switch_${folder.id}'),
                  semanticLabel: 'Enable indexing for ${folder.displayName}',
                  value: folder.enabled,
                  onChanged: onToggleEnabled,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusPill(label: statusLabel, icon: statusIcon, tone: statusTone),
                if (folder.enabled && watchState?.status == FileWatchFolderStatus.degradedManualRescan)
                  const StatusPill(label: 'Watch limit fallback', icon: Icons.warning_amber_rounded, tone: StatusPillTone.warning),
                Text(
                  metaParts.join(' · '),
                  style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ],
            ),
            if (job != null && (isRunning || isPaused)) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                child: LinearProgressIndicator(
                  value: job.progress,
                  minHeight: 8,
                  semanticsLabel: '${folder.displayName} indexing progress',
                  backgroundColor: colors.secondary,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    isPaused || (runtimeState?.isIndexingHeavyFiles ?? false) ? colors.warning : colors.primary,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${job.processedFiles} / ${job.totalFiles} files'
                '${isRunning ? ' · ${formatEtaDuration(runtimeState?.estimatedTimeRemaining)}' : ''}'
                '${job.failedFiles > 0 ? ' · ${job.failedFiles} failed' : ''}',
                style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              if (runtimeState?.heavyFilesNotice != null) ...[
                const SizedBox(height: 4),
                Text(
                  runtimeState!.heavyFilesNotice!,
                  style: textTheme.bodySmall!.copyWith(color: runtimeState!.isIndexingHeavyFiles ? colors.warning : colors.mutedForeground),
                ),
              ],
            ],
            if (job?.errorMessage != null && job!.errorMessage!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsetsDirectional.all(12),
                decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
                child: Row(
                  children: [
                    Icon(
                      job.status == IndexingJobStatus.failed ? Icons.error_outline_rounded : Icons.info_outline_rounded,
                      size: AppIconSize.control,
                      color: job.status == IndexingJobStatus.failed ? colors.destructive : colors.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(job.errorMessage!, style: textTheme.bodySmall!.copyWith(color: colors.foreground)),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (needsAccessFix)
                        ShadButton(
                          key: Key('folder_regrant_${folder.id}'),
                          size: ShadButtonSize.sm,
                          leading: const Icon(Icons.lock_open_rounded, size: AppIconSize.control),
                          onPressed: onRegrantAccess,
                          child: Text(folder.accessStatus == FolderAccessStatus.permissionRevoked ? 'Re-grant access' : 'Relocate folder'),
                        )
                      else if (isRunning) ...[
                        ShadButton.secondary(
                          key: Key('indexing_pause_folder_${folder.id}'),
                          size: ShadButtonSize.sm,
                          leading: const Icon(Icons.pause_rounded, size: AppIconSize.control),
                          onPressed: onPause,
                          child: const Text('Pause'),
                        ),
                        ShadButton.ghost(
                          key: Key('indexing_cancel_folder_${folder.id}'),
                          size: ShadButtonSize.sm,
                          foregroundColor: colors.destructive,
                          onPressed: onCancel,
                          child: const Text('Cancel'),
                        ),
                      ] else if (isPaused) ...[
                        ShadButton(
                          key: Key('indexing_resume_folder_${folder.id}'),
                          size: ShadButtonSize.sm,
                          enabled: folder.enabled,
                          leading: const Icon(Icons.play_arrow_rounded, size: AppIconSize.control),
                          onPressed: onResume,
                          child: const Text('Resume'),
                        ),
                        ShadButton.ghost(
                          key: Key('indexing_cancel_folder_${folder.id}'),
                          size: ShadButtonSize.sm,
                          foregroundColor: colors.destructive,
                          onPressed: onCancel,
                          child: const Text('Cancel'),
                        ),
                      ] else
                        ShadButton.secondary(
                          key: Key('folder_rescan_${folder.id}'),
                          size: ShadButtonSize.sm,
                          enabled: !isScanning && folder.enabled,
                          leading: const Icon(Icons.sync_rounded, size: AppIconSize.control),
                          onPressed: onScanAndIndex,
                          child: Text(isScanning ? 'Scanning...' : 'Scan & index'),
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  key: Key('folder_more_${folder.id}'),
                  useRootNavigator: true,
                  tooltip: 'Folder actions',
                  icon: Icon(Icons.more_vert_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                  onSelected: (action) {
                    switch (action) {
                      case 'open_files':
                        onOpenFiles();
                      case 'full_reindex':
                        onForceReindex();
                      case 'exclusions':
                        onManageExclusions();
                      case 'check_access':
                        onCheckAccess();
                      case 'copy_path':
                        onCopyPath();
                      case 'remove':
                        onRemove();
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'open_files',
                      child: Row(
                        children: [
                          Icon(Icons.description_rounded, size: AppIconSize.control, color: colors.foreground),
                          const SizedBox(width: 8),
                          const Expanded(child: Text('Browse files')),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      key: Key('indexing_force_folder_${folder.id}'),
                      value: 'full_reindex',
                      enabled: folder.enabled && !isRunning,
                      child: Row(
                        children: [
                          Icon(Icons.restart_alt_rounded, size: AppIconSize.control, color: colors.foreground),
                          const SizedBox(width: 8),
                          const Expanded(child: Text('Full re-index')),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      key: Key('folder_exclusions_${folder.id}'),
                      value: 'exclusions',
                      child: Row(
                        children: [
                          Icon(Icons.rule_folder_rounded, size: AppIconSize.control, color: colors.foreground),
                          const SizedBox(width: 8),
                          const Expanded(child: Text('Exclusions')),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'check_access',
                      child: Row(
                        children: [
                          Icon(Icons.refresh_rounded, size: AppIconSize.control, color: colors.foreground),
                          const SizedBox(width: 8),
                          const Expanded(child: Text('Check folder access')),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'copy_path',
                      child: Row(
                        children: [
                          Icon(Icons.content_copy_rounded, size: AppIconSize.control, color: colors.foreground),
                          const SizedBox(width: 8),
                          const Expanded(child: Text('Copy folder path')),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      key: Key('folder_remove_${folder.id}'),
                      value: 'remove',
                      child: Row(
                        children: [
                          Icon(Icons.delete_outline_rounded, size: AppIconSize.control, color: colors.destructive),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('Remove from index', style: textTheme.bodyMedium!.copyWith(color: colors.destructive)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
