import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/custom_workflow_builder_dialog.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Opens the Custom Workflows manager dialog to create, edit, delete, or run
/// user-defined [CustomAgentWorkflow] presets.
Future<CustomAgentWorkflow?> showCustomWorkflowsManagerDialog(BuildContext context) {
  return showDialog<CustomAgentWorkflow>(context: context, builder: (_) => const _CustomWorkflowsManagerDialog());
}

/// Prompts for any `{{file}}`, `{{folder}}`, `{{topic}}`, or `{{selection}}`
/// placeholders referenced by [workflow] and returns the rendered prompt.
Future<String?> resolveCustomWorkflowPrompt(BuildContext context, CustomAgentWorkflow workflow) async {
  final placeholders = workflow.placeholders;
  if (placeholders.isEmpty) {
    return workflow.renderPrompt();
  }

  final controllers = <String, TextEditingController>{for (final key in placeholders) key: TextEditingController()};
  try {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = ShadTheme.of(dialogContext).colorScheme;
        return AppDialog(
          key: const Key('custom_workflow_placeholders_dialog'),
          title: workflow.title,
          maxWidth: 460,
          actions: [
            ShadButton.ghost(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
            ShadButton(
              key: const Key('custom_workflow_run_confirm_button'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Run workflow'),
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < placeholders.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                Text('Value for {{${placeholders[i]}}}', style: AppDialog.fieldLabelStyle(colors)),
                const SizedBox(height: 8),
                ShadInput(
                  key: Key('custom_workflow_placeholder_${placeholders[i]}'),
                  controller: controllers[placeholders[i]],
                  autofocus: i == 0,
                  placeholder: Text('Enter ${placeholders[i]}...'),
                ),
              ],
            ],
          ),
        );
      },
    );
    if (confirmed != true) return null;
    return workflow.renderPrompt(
      file: controllers['file']?.text,
      folder: controllers['folder']?.text,
      topic: controllers['topic']?.text,
      selection: controllers['selection']?.text,
    );
  } finally {
    for (final c in controllers.values) {
      c.dispose();
    }
  }
}

class _CustomWorkflowsManagerDialog extends ConsumerWidget {
  const _CustomWorkflowsManagerDialog();

  Future<void> _createOrEdit(BuildContext context, WidgetRef ref, {CustomAgentWorkflow? existing}) async {
    final saved = await showCustomWorkflowBuilderDialog(context, existing: existing);
    if (saved == null) return;
    await ref.read(customWorkflowRepositoryProvider).upsertWorkflow(saved);
    showAppToast(
      existing == null ? 'Created workflow "${saved.title}"' : 'Updated workflow "${saved.title}"',
      type: ToastificationType.success,
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, CustomAgentWorkflow workflow) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete workflow?',
      message: 'Remove "${workflow.title}" from your saved custom workflows?',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed) return;
    await ref.read(customWorkflowRepositoryProvider).deleteWorkflow(workflow.id);
    showAppToast('Deleted workflow "${workflow.title}"', type: ToastificationType.info);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final workflows = ref.watch(customWorkflowsProvider).asData?.value ?? const <CustomAgentWorkflow>[];

    return AppDialog(
      key: const Key('custom_workflows_manager_dialog'),
      title: 'Custom AI workflows',
      maxWidth: 520,
      actions: [
        ShadButton.secondary(
          key: const Key('custom_workflows_create_button'),
          size: ShadButtonSize.sm,
          leading: const Icon(Icons.add_rounded, size: AppIconSize.control),
          onPressed: () => unawaited(_createOrEdit(context, ref)),
          child: const Text('New workflow'),
        ),
        ShadButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
      ],
      child: workflows.isEmpty
          ? Padding(
              padding: const EdgeInsetsDirectional.symmetric(vertical: 16),
              child: Text(
                'Create reusable prompt templates with {{file}}, {{folder}}, {{topic}}, and {{selection}} placeholders, Markdown/CSV/JSON outputs, and JSON import/export.',
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
              ),
            )
          : ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: workflows.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (ctx, index) {
                  final wf = workflows[index];
                  return Container(
                    key: Key('custom_workflow_row_${wf.id}'),
                    padding: const EdgeInsetsDirectional.all(12),
                    decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(wf.title, style: textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                              if (wf.description.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  wf.description,
                                  style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  StatusPill(label: wf.agentMode.displayName),
                                  StatusPill(label: wf.outputFormat.displayName),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        ShadButton.secondary(
                          key: Key('custom_workflow_run_${wf.id}'),
                          size: ShadButtonSize.sm,
                          onPressed: () => Navigator.of(context).pop(wf),
                          child: const Text('Run'),
                        ),
                        IconButton(
                          key: Key('custom_workflow_edit_${wf.id}'),
                          tooltip: 'Edit workflow',
                          icon: Icon(Icons.edit_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                          onPressed: () => unawaited(_createOrEdit(context, ref, existing: wf)),
                        ),
                        IconButton(
                          key: Key('custom_workflow_delete_${wf.id}'),
                          tooltip: 'Delete workflow',
                          icon: Icon(Icons.delete_outline_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                          onPressed: () => unawaited(_delete(context, ref, wf)),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
    );
  }
}
