import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/widgets/status/live_pulse_dot.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/platform/i_background_job_runner.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Compact live monitor banner displaying active background tasks
/// (indexing, embedding, AI generation, model downloads) with progress
/// indicators and cancel controls across Android, Windows, and Linux.
class ActiveBackgroundTasksBanner extends ConsumerWidget {
  const ActiveBackgroundTasksBanner({super.key, this.allowedKinds, this.excludedTaskIds = const {}, this.padding = EdgeInsets.zero});

  /// Optional allow-list of task kinds to display. When `null`, displays all kinds.
  final Set<BackgroundTaskKind>? allowedKinds;

  /// Optional task IDs omitted by this banner (e.g. when a dedicated screen card
  /// already displays that specific task).
  final Set<String> excludedTaskIds;

  /// Outer padding applied only when at least one task is active.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allTasks = ref.watch(activeBackgroundTasksProvider).asData?.value ?? const <BackgroundTaskDescriptor>[];
    final tasks = [
      for (final task in allTasks)
        if (!excludedTaskIds.contains(task.taskId) && (allowedKinds == null || allowedKinds!.contains(task.kind))) task,
    ];
    if (tasks.isEmpty) return const SizedBox.shrink();

    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: padding,
      child: Semantics(
        container: true,
        liveRegion: true,
        label: '${tasks.length} monitored background ${tasks.length == 1 ? 'task' : 'tasks'} running',
        child: DecoratedBox(
          key: const Key('active_background_tasks_banner'),
          decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.lg)),
          child: Padding(
            padding: const EdgeInsetsDirectional.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    LivePulseDot(active: true, color: colors.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tasks.length == 1 ? 'Running in background' : '${tasks.length} background tasks active',
                        style: textTheme.titleSmall!.copyWith(color: colors.foreground),
                      ),
                    ),
                    StatusPill(label: '${tasks.length} active', tone: StatusPillTone.primary),
                  ],
                ),
                for (var i = 0; i < tasks.length; i++) ...[
                  const SizedBox(height: 12),
                  _ActiveTaskRow(
                    task: tasks[i],
                    onCancel: tasks[i].cancellable
                        ? () => unawaited(ref.read(backgroundJobRunnerProvider).requestTaskCancellation(tasks[i].taskId))
                        : null,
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

class _ActiveTaskRow extends StatelessWidget {
  const _ActiveTaskRow({required this.task, this.onCancel});

  final BackgroundTaskDescriptor task;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final fraction = task.fraction;
    final percent = task.percent;

    return Column(
      key: Key('background_task_row_${task.taskId}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    style: textTheme.labelLarge!.copyWith(color: colors.foreground),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (task.detail.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      task.detail,
                      style: textTheme.bodySmall!.copyWith(
                        color: colors.mutedForeground,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            if (percent != null) ...[
              const SizedBox(width: 8),
              Text(
                '$percent%',
                style: textTheme.labelMedium!.copyWith(color: colors.foreground, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
            if (onCancel != null) ...[
              const SizedBox(width: 4),
              IconButton(
                key: Key('background_task_cancel_${task.taskId}'),
                tooltip: task.kind == BackgroundTaskKind.aiGeneration ? 'Stop ${task.title}' : 'Cancel ${task.title}',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                onPressed: onCancel,
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 6,
            semanticsLabel: '${task.title} progress',
            backgroundColor: colors.secondary,
            valueColor: AlwaysStoppedAnimation<Color>(colors.primary),
          ),
        ),
      ],
    );
  }
}
