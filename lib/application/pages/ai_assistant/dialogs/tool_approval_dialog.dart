import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Explicit Ink user-approval dialog presented before any non-read-only agent
/// tool (`export_summary`, index mutations, or destructive tools) can execute
///.
Future<bool> showToolApprovalDialog(
  BuildContext context, {
  required AgentToolDefinition definition,
  required AgentToolInvocation invocation,
}) async {
  final approved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => _ToolApprovalDialog(definition: definition, invocation: invocation),
  );
  return approved ?? false;
}

class _ToolApprovalDialog extends StatelessWidget {
  const _ToolApprovalDialog({required this.definition, required this.invocation});

  final AgentToolDefinition definition;
  final AgentToolInvocation invocation;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final isDestructive = definition.permissionLevel == ToolPermissionLevel.destructive;
    final isExport = definition.name == 'export_summary';

    final tierLabel = switch (definition.permissionLevel) {
      ToolPermissionLevel.readOnly => 'Read-only',
      ToolPermissionLevel.writeExport => 'Write / Export',
      ToolPermissionLevel.mutateIndex => 'Index change',
      ToolPermissionLevel.destructive => 'Destructive action',
    };

    final suggestedFilename = invocation.arguments['suggested_filename']?.toString().trim();
    final exportTitle = invocation.arguments['title']?.toString().trim();
    final exportContent = invocation.arguments['content']?.toString() ?? '';
    final payloadPreview = isExport ? exportContent : const JsonEncoder.withIndent('  ').convert(invocation.arguments);

    return AppDialog(
      key: const Key('tool_approval_dialog'),
      title: isExport ? 'Approve Markdown export?' : 'Approve tool execution?',
      maxWidth: 520,
      actions: [
        ShadButton.ghost(
          key: const Key('tool_approval_deny_button'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Deny'),
        ),
        if (isDestructive)
          ShadButton.destructive(
            key: const Key('tool_approval_approve_button'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Approve'),
          )
        else
          ShadButton(
            key: const Key('tool_approval_approve_button'),
            leading: Icon(isExport ? Icons.save_alt_rounded : Icons.check_rounded, size: AppIconSize.control),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(isExport ? 'Approve & export' : 'Approve'),
          ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusPill(
                label: tierLabel,
                icon: isDestructive ? Icons.warning_amber_rounded : Icons.shield_rounded,
                tone: isDestructive ? StatusPillTone.destructive : StatusPillTone.warning,
                filled: true,
              ),
              StatusPill(label: definition.name, icon: Icons.build_rounded, tone: StatusPillTone.neutral),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            isExport
                ? 'The AI agent wants to save a Markdown summary to a file you choose. Review the destination name and exact content below before approving.'
                : 'The AI agent requested permission to execute "${definition.name}": ${definition.description}',
            style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
          ),
          if (isExport && (exportTitle != null && exportTitle.isNotEmpty)) ...[
            const SizedBox(height: 12),
            Text('Report title', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 4),
            Text(exportTitle, style: textTheme.titleSmall!.copyWith(color: colors.foreground)),
          ],
          if (suggestedFilename != null && suggestedFilename.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Suggested destination filename', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 4),
            Container(
              key: const Key('tool_approval_destination_text'),
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.sm)),
              child: Text(
                suggestedFilename,
                style: textTheme.bodySmall!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(isExport ? 'Markdown payload preview' : 'Arguments', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: Container(
              key: const Key('tool_approval_payload_preview'),
              padding: const EdgeInsetsDirectional.all(12),
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.sm)),
              child: SingleChildScrollView(
                child: SelectableText(
                  payloadPreview.isEmpty ? '(empty)' : payloadPreview,
                  style: textTheme.bodySmall!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
