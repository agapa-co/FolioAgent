import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/widgets/status/live_pulse_dot.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Collapsible Ink inspector displaying which tools, folders, and documents the
/// AI agent inspected during a turn.
class ToolActivityInspector extends StatefulWidget {
  const ToolActivityInspector({super.key, required this.inspectorId, required this.activities, this.initiallyExpanded = false});

  final String inspectorId;
  final List<AgentToolActivityRecord> activities;
  final bool initiallyExpanded;

  @override
  State<ToolActivityInspector> createState() => _ToolActivityInspectorState();
}

class _ToolActivityInspectorState extends State<ToolActivityInspector> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.activities.isEmpty) return const SizedBox.shrink();

    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final animated = context.animationsEnabled;

    final allSources = {for (final a in widget.activities) ...a.referencedSources};
    final hasActive = widget.activities.any((a) => a.status == 'running' || a.status == 'awaiting_approval');
    final headerText = allSources.isEmpty
        ? 'Tool activity · ${widget.activities.length} ${widget.activities.length == 1 ? 'step' : 'steps'}'
        : 'Tool activity · ${widget.activities.length} ${widget.activities.length == 1 ? 'step' : 'steps'} · ${allSources.length} ${allSources.length == 1 ? 'source' : 'sources'}';

    return Container(
      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _expanded,
            child: InkWell(
              key: Key('tool_activity_toggle_${widget.inspectorId}'),
              onTap: () => setState(() => _expanded = !_expanded),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      if (hasActive)
                        const LivePulseDot(active: true)
                      else
                        Icon(Icons.manage_search_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          headerText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelMedium!.copyWith(
                            color: colors.foreground,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      Icon(
                        _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                        size: AppIconSize.control,
                        color: colors.mutedForeground,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: animated ? AppMotion.fast : Duration.zero,
            curve: AppMotion.standard,
            child: _expanded
                ? Padding(
                    key: Key('tool_activity_details_${widget.inspectorId}'),
                    padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < widget.activities.length; i++) ...[
                          if (i > 0) const SizedBox(height: 8),
                          _ToolStepRow(record: widget.activities[i]),
                        ],
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _ToolStepRow extends StatelessWidget {
  const _ToolStepRow({required this.record});

  final AgentToolActivityRecord record;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final (StatusPillTone tone, String statusLabel, IconData icon) = switch (record.status) {
      'running' => (StatusPillTone.neutral, 'Running', Icons.sync_rounded),
      'awaiting_approval' => (StatusPillTone.warning, 'Approval', Icons.shield_rounded),
      'denied' => (StatusPillTone.warning, 'Denied', Icons.block_rounded),
      'failed' => (StatusPillTone.destructive, 'Failed', Icons.error_outline_rounded),
      _ => (StatusPillTone.success, 'Done', Icons.check_circle_rounded),
    };

    return Container(
      padding: const EdgeInsetsDirectional.all(8),
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.sm)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  record.toolName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium!.copyWith(color: colors.foreground, fontFamily: 'monospace', fontWeight: FontWeight.w600),
                ),
              ),
              if (record.durationMs > 0) ...[
                Text(
                  '${record.durationMs} ms',
                  style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
                const SizedBox(width: 8),
              ],
              StatusPill(
                label: statusLabel,
                icon: icon,
                tone: tone,
                liveRegion: record.status == 'running' || record.status == 'awaiting_approval',
              ),
            ],
          ),
          if (record.summary.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(record.summary, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
          ],
          if (record.referencedSources.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final src in record.referencedSources.take(6))
                  Container(
                    padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.pill)),
                    child: Text(
                      src,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall!.copyWith(color: colors.foreground),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
