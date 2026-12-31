import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Opens the Ink-themed cross-conversation AI Memory manager dialog where the
/// user can inspect, search, add, edit, toggle, or delete saved memories and
/// configure external cloud sharing privacy.
///
/// Set [showSettingsToggles] to `false` when opening from Settings where the
/// same memory toggles are already displayed immediately above the trigger.
Future<void> showMemoryManagerDialog(BuildContext context, {bool showSettingsToggles = true}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _MemoryManagerDialogBody(showSettingsToggles: showSettingsToggles),
  );
}

class _MemoryManagerDialogBody extends ConsumerStatefulWidget {
  const _MemoryManagerDialogBody({required this.showSettingsToggles});

  final bool showSettingsToggles;

  @override
  ConsumerState<_MemoryManagerDialogBody> createState() => _MemoryManagerDialogBodyState();
}

class _MemoryManagerDialogBodyState extends ConsumerState<_MemoryManagerDialogBody> {
  final TextEditingController _searchController = TextEditingController();
  AgentMemoryCategory? _categoryFilter;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openEditMemoryDialog({AgentMemoryEntry? existing}) async {
    final result = await showDialog<({String title, String content, AgentMemoryCategory category})>(
      context: context,
      builder: (_) => _MemoryEditDialog(existing: existing),
    );
    if (result == null || !mounted || result.content.isEmpty) return;

    final controller = ref.read(memoryControllerProvider.notifier);
    if (existing == null) {
      await controller.addMemory(content: result.content, category: result.category, title: result.title.isEmpty ? null : result.title);
      showAppToast('Memory saved');
    } else {
      await controller.updateMemory(
        existing.copyWith(
          content: result.content,
          category: result.category,
          title: result.title.isEmpty ? null : result.title,
          clearTitle: result.title.isEmpty,
        ),
      );
      showAppToast('Memory updated');
    }
  }

  Future<void> _confirmClearAll(int count) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Clear all memories?',
      message: 'This permanently deletes all $count saved cross-conversation ${count == 1 ? 'memory' : 'memories'}.',
      confirmLabel: 'Clear all',
      destructive: true,
    );
    if (confirmed && mounted) {
      await ref.read(memoryControllerProvider.notifier).clearAllMemories();
      showAppToast('Cleared all saved memories');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final settings = ref.watch(memorySettingsProvider);
    final memories = ref.watch(memoriesProvider).asData?.value ?? const <AgentMemoryEntry>[];
    final query = _searchController.text.trim().toLowerCase();

    final filtered = [
      for (final m in memories)
        if ((_categoryFilter == null || m.category == _categoryFilter) &&
            (query.isEmpty || m.content.toLowerCase().contains(query) || (m.title?.toLowerCase().contains(query) ?? false)))
          m,
    ];

    final enabledCount = memories.where((m) => m.enabled).length;

    return AppDialog(
      key: const Key('memory_manager_dialog'),
      title: 'AI Memory',
      maxWidth: 640,
      actions: [
        if (memories.isNotEmpty)
          ShadButton.ghost(
            key: const Key('memory_clear_all_button'),
            size: ShadButtonSize.sm,
            foregroundColor: colors.destructive,
            onPressed: () => unawaited(_confirmClearAll(memories.length)),
            child: const Text('Clear all'),
          ),
        ShadButton.secondary(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StatusPill(
                label: '$enabledCount active',
                tone: settings.enabled && enabledCount > 0 ? StatusPillTone.primary : StatusPillTone.neutral,
              ),
              const Spacer(),
              ShadButton(
                key: const Key('memory_add_button'),
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.add_rounded, size: AppIconSize.inline),
                onPressed: () => unawaited(_openEditMemoryDialog()),
                child: const Text('Add'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Remembered preferences, facts, projects, and instructions shared across conversations. '
            'In Document-only mode, only formatting/style Instructions are injected so factual grounding stays pure.',
            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
          ),
          if (widget.showSettingsToggles) ...[
            const SizedBox(height: 12),
            DecoratedBox(
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.lg)),
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Enable cross-conversation memory', style: textTheme.titleSmall),
                              Text(
                                'Inject enabled memories into future chats and allow the assistant to save memories.',
                                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                              ),
                            ],
                          ),
                        ),
                        ShadSwitch(
                          key: const Key('memory_dialog_enabled_switch'),
                          value: settings.enabled,
                          onChanged: (v) => unawaited(ref.read(memorySettingsProvider.notifier).setEnabled(v)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Share with external cloud providers', style: textTheme.titleSmall),
                              Text(
                                'Off by default — keep saved memories strictly on-device unless opted in.',
                                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                              ),
                            ],
                          ),
                        ),
                        ShadSwitch(
                          key: const Key('memory_dialog_external_switch'),
                          value: settings.shareWithExternalProviders,
                          enabled: settings.enabled,
                          onChanged: (v) => unawaited(ref.read(memorySettingsProvider.notifier).setShareWithExternalProviders(v)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ShadInput(
                  key: const Key('memory_search_input'),
                  controller: _searchController,
                  placeholder: const Text('Filter saved memories...'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  key: const Key('memory_filter_all'),
                  label: Text('All (${memories.length})'),
                  selected: _categoryFilter == null,
                  onSelected: (_) => setState(() => _categoryFilter = null),
                ),
                for (final cat in AgentMemoryCategory.values) ...[
                  const SizedBox(width: 8),
                  ChoiceChip(
                    key: Key('memory_filter_${cat.storageKey}'),
                    label: Text(cat.displayLabel),
                    selected: _categoryFilter == cat,
                    onSelected: (_) => setState(() => _categoryFilter = cat),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  memories.isEmpty
                      ? 'No memories saved yet. Add one manually or ask the assistant to remember something.'
                      : 'No memories match the current filter.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
                ),
              ),
            )
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var idx = 0; idx < filtered.length; idx++) ...[
                  if (idx > 0) const SizedBox(height: 8),
                  _buildMemoryTile(filtered[idx], colors, textTheme),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildMemoryTile(AgentMemoryEntry entry, ShadColorScheme colors, TextTheme textTheme) {
    return DecoratedBox(
      key: Key('memory_item_${entry.id}'),
      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      StatusPill(label: entry.category.displayLabel, tone: entry.enabled ? StatusPillTone.primary : StatusPillTone.neutral),
                      if (entry.title != null && entry.title!.trim().isNotEmpty)
                        Text(
                          entry.title!,
                          style: textTheme.titleSmall!.copyWith(color: entry.enabled ? colors.foreground : colors.mutedForeground),
                        ),
                      Text(formatTimestamp(entry.updatedAt), style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    entry.content,
                    style: textTheme.bodyMedium!.copyWith(color: entry.enabled ? colors.foreground : colors.mutedForeground),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ShadSwitch(
                  key: Key('memory_toggle_${entry.id}'),
                  value: entry.enabled,
                  onChanged: (v) => unawaited(ref.read(memoryControllerProvider.notifier).setEnabled(entry.id, enabled: v)),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: Key('memory_edit_${entry.id}'),
                      tooltip: 'Edit memory',
                      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                      icon: Icon(Icons.edit_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                      onPressed: () => unawaited(_openEditMemoryDialog(existing: entry)),
                    ),
                    IconButton(
                      key: Key('memory_delete_${entry.id}'),
                      tooltip: 'Delete memory',
                      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                      icon: Icon(Icons.delete_outline_rounded, size: AppIconSize.inline, color: colors.destructive),
                      onPressed: () async {
                        await ref.read(memoryControllerProvider.notifier).deleteMemory(entry.id);
                        showAppToast('Memory deleted');
                      },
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

class _MemoryEditDialog extends StatefulWidget {
  const _MemoryEditDialog({this.existing});

  final AgentMemoryEntry? existing;

  @override
  State<_MemoryEditDialog> createState() => _MemoryEditDialogState();
}

class _MemoryEditDialogState extends State<_MemoryEditDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _contentCtrl;
  late AgentMemoryCategory _selectedCategory;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.existing?.title ?? '');
    _contentCtrl = TextEditingController(text: widget.existing?.content ?? '');
    _selectedCategory = widget.existing?.category ?? AgentMemoryCategory.fact;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isNew = widget.existing == null;

    return AppDialog(
      title: isNew ? 'Add memory' : 'Edit memory',
      maxWidth: 500,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(
          key: const Key('memory_edit_save_button'),
          onPressed: () {
            final content = _contentCtrl.text.trim();
            if (content.isEmpty) {
              showAppToast('Enter memory content before saving.', type: ToastificationType.warning);
              return;
            }
            Navigator.of(context).pop((title: _titleCtrl.text.trim(), content: content, category: _selectedCategory));
          },
          child: Text(isNew ? 'Save memory' : 'Update'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Saved locally in SQLite and applied across future AI conversations.',
            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
          ),
          const SizedBox(height: 16),
          Text('Category', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final cat in AgentMemoryCategory.values)
                ChoiceChip(
                  key: Key('memory_edit_category_${cat.storageKey}'),
                  label: Text(cat.displayLabel),
                  selected: _selectedCategory == cat,
                  onSelected: (_) => setState(() => _selectedCategory = cat),
                ),
            ],
          ),
          const SizedBox(height: 12),
          ShadInput(key: const Key('memory_edit_title_field'), controller: _titleCtrl, placeholder: const Text('Short label (optional)')),
          const SizedBox(height: 12),
          TextField(
            key: const Key('memory_edit_content_field'),
            controller: _contentCtrl,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(
              hintText: 'What should FolioAgent remember? (e.g. "Prefer concise bullet points")',
              filled: true,
              fillColor: colors.secondary,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
                borderSide: BorderSide(color: colors.border),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
