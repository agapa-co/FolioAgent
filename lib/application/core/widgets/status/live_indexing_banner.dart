import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/status/live_pulse_dot.dart';
import 'package:folio_agent/application/core/widgets/status/power_guard.dart';
import 'package:folio_agent/domain/documents/entities/library_stats.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/providers/library/folders_notifier.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/services/indexing/indexing_pipeline.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Compact live indexing status banner shown only when indexing is active,
/// paused, queued, or has failed documents.
class LiveIndexingBanner extends ConsumerStatefulWidget {
  const LiveIndexingBanner({super.key, this.padding = EdgeInsetsDirectional.zero, this.onOpenLibrary, this.showCancel = false});

  final EdgeInsetsGeometry padding;
  final VoidCallback? onOpenLibrary;
  final bool showCancel;

  static bool shouldShow(IndexingPipelineSnapshot snapshot, LibraryStats stats) {
    return snapshot.hasActiveWork || stats.pendingDocuments > 0 || stats.failedDocuments > 0;
  }

  @override
  ConsumerState<LiveIndexingBanner> createState() => _LiveIndexingBannerState();
}

class _LiveIndexingBannerState extends ConsumerState<LiveIndexingBanner> {
  DateTime? _lastNotifiedHeavyPhaseAt;

  Future<void> _runIndexing(BuildContext context, {required bool resume, bool bypassPowerGuard = false}) async {
    try {
      final controller = ref.read(indexingControllerProvider.notifier);
      if (resume) {
        await controller.resumeAll(bypassPowerGuard: bypassPowerGuard);
      } else {
        await controller.indexAllEnabledFolders(bypassPowerGuard: bypassPowerGuard);
      }
    } on PowerConstraintException catch (e) {
      if (!context.mounted) return;
      if (await showPowerOverrideDialog(context, e, confirmLabel: resume ? 'Resume anyway' : 'Index anyway') && context.mounted) {
        await _runIndexing(context, resume: resume, bypassPowerGuard: true);
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e, st) {
      Log.e('Failed to run indexing from banner', error: e, stackTrace: st);
      showAppToast('Indexing failed: $e', type: ToastificationType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<IndexingPipelineSnapshot>>(indexingSnapshotProvider, (_, next) {
      final snap = next.asData?.value;
      if (snap != null && snap.isIndexingHeavyFiles && snap.heavyPhaseEnteredAt != null) {
        if (_lastNotifiedHeavyPhaseAt != snap.heavyPhaseEnteredAt) {
          _lastNotifiedHeavyPhaseAt = snap.heavyPhaseEnteredAt;
          final msg = snap.heavyFilesNotice ?? 'Indexing heavy files — this may take some time.';
          showAppToast(msg, type: ToastificationType.info);
        }
      }
    });

    final statsAsync = ref.watch(libraryStatsProvider);
    if (statsAsync.isLoading && !statsAsync.hasValue) return const SizedBox.shrink();
    final stats = statsAsync.asData?.value ?? const LibraryStats();
    final snapshot = ref.watch(indexingSnapshotProvider).asData?.value ?? IndexingPipelineSnapshot(updatedAt: DateTime.now().toUtc());

    if (!LiveIndexingBanner.shouldShow(snapshot, stats)) return const SizedBox.shrink();

    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isRunning = snapshot.isAnyRunning;
    final isPaused = snapshot.isAnyPaused;
    final heavyNotice = snapshot.heavyFilesNotice;
    final etaLabel = isRunning ? formatEtaDuration(snapshot.estimatedTimeRemaining) : null;

    final String title;
    final String detail;
    final Color dotColor;

    if (isRunning) {
      final baseTitle = snapshot.isIndexingHeavyFiles
          ? 'Indexing heavy files (${snapshot.processedFiles}/${snapshot.totalFiles})'
          : 'Indexing library (${snapshot.processedFiles}/${snapshot.totalFiles})';
      title = etaLabel != null ? '$baseTitle · $etaLabel' : baseTitle;
      detail = snapshot.activeFileNames.isNotEmpty
          ? 'Extracting ${snapshot.activeFileNames.first}'
          : 'Building offline search index in background';
      dotColor = snapshot.isIndexingHeavyFiles ? colors.warning : colors.primary;
    } else if (isPaused) {
      title = 'Indexing paused (${snapshot.processedFiles}/${snapshot.totalFiles})';
      detail = 'Resume when ready to finish indexing remaining documents.';
      dotColor = colors.warning;
    } else if (stats.pendingDocuments > 0) {
      title = '${stats.pendingDocuments} ${stats.pendingDocuments == 1 ? 'file' : 'files'} queued for indexing';
      detail = 'Extract text so these files appear in offline search.';
      dotColor = colors.primary;
    } else {
      title = '${stats.failedDocuments} ${stats.failedDocuments == 1 ? 'file' : 'files'} failed to index';
      detail = 'Inspect failed files in Library to view errors or retry.';
      dotColor = colors.destructive;
    }

    return Padding(
      padding: widget.padding,
      child: Semantics(
        container: true,
        liveRegion: true,
        label: '$title. $detail${heavyNotice != null ? ' $heavyNotice' : ''}',
        child: DecoratedBox(
          key: const Key('live_indexing_banner'),
          decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.lg)),
          child: Padding(
            padding: const EdgeInsetsDirectional.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    LivePulseDot(active: isRunning, color: dotColor),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        style: textTheme.titleSmall!.copyWith(color: colors.foreground, fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                    ),
                    if (widget.onOpenLibrary != null)
                      ShadButton.ghost(size: ShadButtonSize.sm, onPressed: widget.onOpenLibrary, child: const Text('Library')),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  detail,
                  style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (heavyNotice != null && (isRunning || isPaused)) ...[
                  const SizedBox(height: 8),
                  Container(
                    key: const Key('live_indexing_heavy_notice'),
                    padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
                    child: Row(
                      children: [
                        Icon(
                          snapshot.isIndexingHeavyFiles ? Icons.hourglass_bottom_rounded : Icons.info_outline_rounded,
                          size: AppIconSize.inline,
                          color: snapshot.isIndexingHeavyFiles ? colors.warning : colors.mutedForeground,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            heavyNotice,
                            style: textTheme.bodySmall!.copyWith(
                              color: snapshot.isIndexingHeavyFiles ? colors.foreground : colors.mutedForeground,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (isRunning || isPaused) ...[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    child: LinearProgressIndicator(
                      value: snapshot.overallProgress,
                      minHeight: 8,
                      semanticsLabel: 'Library indexing progress',
                      backgroundColor: colors.secondary,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        isPaused || snapshot.isIndexingHeavyFiles ? colors.warning : colors.primary,
                      ),
                    ),
                  ),
                ],
                if (isRunning || isPaused || stats.pendingDocuments > 0) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (isRunning)
                        ShadButton.secondary(
                          key: const Key('indexing_pause_all_button'),
                          size: ShadButtonSize.sm,
                          leading: const Icon(Icons.pause_rounded, size: AppIconSize.control),
                          onPressed: () => ref.read(indexingControllerProvider.notifier).pauseAll(),
                          child: const Text('Pause'),
                        )
                      else if (isPaused)
                        ShadButton(
                          key: const Key('indexing_resume_all_button'),
                          size: ShadButtonSize.sm,
                          leading: const Icon(Icons.play_arrow_rounded, size: AppIconSize.control),
                          onPressed: () => unawaited(_runIndexing(context, resume: true)),
                          child: const Text('Resume'),
                        )
                      else if (stats.pendingDocuments > 0)
                        ShadButton.secondary(
                          key: const Key('indexing_index_queued_button'),
                          size: ShadButtonSize.sm,
                          leading: const Icon(Icons.sync_rounded, size: AppIconSize.control),
                          onPressed: () => unawaited(_runIndexing(context, resume: false)),
                          child: const Text('Index now'),
                        ),
                      if (widget.showCancel && snapshot.hasActiveWork)
                        ShadButton.ghost(
                          key: const Key('indexing_cancel_all_button'),
                          size: ShadButtonSize.sm,
                          foregroundColor: colors.destructive,
                          leading: Icon(Icons.stop_rounded, size: AppIconSize.control, color: colors.destructive),
                          onPressed: () => ref.read(indexingControllerProvider.notifier).cancelAll(),
                          child: const Text('Cancel'),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
