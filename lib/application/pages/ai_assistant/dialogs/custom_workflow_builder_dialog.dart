import 'dart:convert';

import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

/// Opens the Custom Workflow Builder dialog to create, edit, duplicate, or
/// import/export a [CustomAgentWorkflow] preset.
Future<CustomAgentWorkflow?> showCustomWorkflowBuilderDialog(BuildContext context, {CustomAgentWorkflow? existing}) {
  return showDialog<CustomAgentWorkflow>(
    context: context,
    builder: (_) => _CustomWorkflowBuilderDialog(existing: existing),
  );
}

class _CustomWorkflowBuilderDialog extends StatefulWidget {
  const _CustomWorkflowBuilderDialog({this.existing});

  final CustomAgentWorkflow? existing;

  @override
  State<_CustomWorkflowBuilderDialog> createState() => _CustomWorkflowBuilderDialogState();
}

class _CustomWorkflowBuilderDialogState extends State<_CustomWorkflowBuilderDialog> {
  static const Uuid _uuid = Uuid();
  late final TextEditingController _titleCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _promptCtrl;
  late AgentMode _agentMode;
  late WorkflowOutputFormat _outputFormat;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _titleCtrl = TextEditingController(text: e?.title ?? '');
    _descCtrl = TextEditingController(text: e?.description ?? '');
    _promptCtrl = TextEditingController(
      text: e?.promptTemplate ?? 'Analyze {{file}} on topic "{{topic}}" and extract structured findings with [N] citations.',
    );
    _agentMode = e?.agentMode ?? AgentMode.documentOnly;
    _outputFormat = e?.outputFormat ?? WorkflowOutputFormat.markdown;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _promptCtrl.dispose();
    super.dispose();
  }

  void _insertPlaceholder(String placeholder) {
    final text = _promptCtrl.text;
    final sel = _promptCtrl.selection;
    final pos = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final updated = '${text.substring(0, pos)}$placeholder${text.substring(pos)}';
    _promptCtrl.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: pos + placeholder.length),
    );
  }

  Future<void> _importFromJson() async {
    final ctrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AppDialog(
        title: 'Import workflow JSON',
        maxWidth: 460,
        actions: [
          ShadButton.ghost(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          ShadButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text), child: const Text('Import')),
        ],
        child: ShadInput(controller: ctrl, placeholder: const Text('Paste exported workflow JSON...')),
      ),
    );
    ctrl.dispose();
    if (raw == null || raw.trim().isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        final imported = CustomAgentWorkflow.fromJson(decoded);
        if (imported != null && mounted) {
          setState(() {
            _titleCtrl.text = imported.title;
            _descCtrl.text = imported.description;
            _promptCtrl.text = imported.promptTemplate;
            _agentMode = imported.agentMode;
            _outputFormat = imported.outputFormat;
          });
          showAppToast('Loaded workflow "${imported.title}"', type: ToastificationType.success);
        }
      }
    } catch (_) {
      showAppToast('Invalid workflow JSON payload', type: ToastificationType.error);
    }
  }

  void _save() {
    final title = _titleCtrl.text.trim();
    final prompt = _promptCtrl.text.trim();
    if (title.isEmpty || prompt.isEmpty) {
      showAppToast('Title and prompt template are required', type: ToastificationType.warning);
      return;
    }
    final now = DateTime.now().toUtc();
    final result = CustomAgentWorkflow(
      id: widget.existing?.id ?? _uuid.v4(),
      title: title,
      description: _descCtrl.text.trim(),
      promptTemplate: prompt,
      agentMode: _agentMode,
      outputFormat: _outputFormat,
      retrievalSettings: widget.existing?.retrievalSettings ?? const ConversationRetrievalSettings(),
      createdAt: widget.existing?.createdAt ?? now,
      updatedAt: now,
    );
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      key: const Key('custom_workflow_builder_dialog'),
      title: widget.existing == null ? 'Create Custom Workflow' : 'Edit Custom Workflow',
      maxWidth: 540,
      actions: [
        ShadButton.ghost(onPressed: _importFromJson, child: const Text('Import JSON')),
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(key: const Key('custom_workflow_save_button'), onPressed: _save, child: const Text('Save workflow')),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Workflow title', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 4),
            ShadInput(
              key: const Key('custom_workflow_title_input'),
              controller: _titleCtrl,
              placeholder: const Text('e.g. Contract Risk Matrix'),
            ),
            const SizedBox(height: 12),
            Text('Description (optional)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 4),
            ShadInput(controller: _descCtrl, placeholder: const Text('Short summary shown in Workflows & Command Palette')),
            const SizedBox(height: 12),
            Text('Prompt template', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final ph in const ['{{file}}', '{{folder}}', '{{topic}}', '{{selection}}'])
                  InkWell(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    onTap: () => _insertPlaceholder(ph),
                    child: StatusPill(label: '+ $ph', tone: StatusPillTone.neutral),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            ShadInput(key: const Key('custom_workflow_prompt_input'), controller: _promptCtrl),
            const SizedBox(height: 12),
            Text('Agent mode', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final m in AgentMode.values)
                  InkWell(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    onTap: () => setState(() => _agentMode = m),
                    child: StatusPill(
                      label: m.displayName,
                      tone: _agentMode == m ? StatusPillTone.primary : StatusPillTone.neutral,
                      filled: _agentMode == m,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text('Output format', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final fmt in WorkflowOutputFormat.values)
                  InkWell(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    onTap: () => setState(() => _outputFormat = fmt),
                    child: StatusPill(
                      label: fmt.displayName,
                      tone: _outputFormat == fmt ? StatusPillTone.primary : StatusPillTone.neutral,
                      filled: _outputFormat == fmt,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'CSV and JSON workflows can be exported via the approval-gated export_structured_data tool.',
              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
            ),
          ],
        ),
      ),
    );
  }
}
