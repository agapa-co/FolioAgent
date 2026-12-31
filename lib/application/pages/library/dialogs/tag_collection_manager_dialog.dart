import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/viewer/panels/knowledge_annotation_panel.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/knowledge_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Opens a dialog to manage hierarchical tags & virtual collections, or batch-assign
/// them to [targetDocumentIds] from `LibraryScreen`.
Future<void> showTagCollectionManagerDialog(BuildContext context, {List<String> targetDocumentIds = const []}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _TagCollectionManagerDialog(targetDocumentIds: targetDocumentIds),
  );
}

class _TagCollectionManagerDialog extends ConsumerStatefulWidget {
  const _TagCollectionManagerDialog({required this.targetDocumentIds});

  final List<String> targetDocumentIds;

  @override
  ConsumerState<_TagCollectionManagerDialog> createState() => _TagCollectionManagerDialogState();
}

class _TagCollectionManagerDialogState extends ConsumerState<_TagCollectionManagerDialog> {
  final TextEditingController _tagCtrl = TextEditingController();
  final TextEditingController _colNameCtrl = TextEditingController();
  final TextEditingController _colDescCtrl = TextEditingController();
  TagColorToken _tagColor = TagColorToken.cobalt;

  @override
  void dispose() {
    _tagCtrl.dispose();
    _colNameCtrl.dispose();
    _colDescCtrl.dispose();
    super.dispose();
  }

  Future<void> _createTag() async {
    final name = _tagCtrl.text.trim();
    if (name.isEmpty) return;
    final repo = ref.read(knowledgeRepositoryProvider);
    final tag = await repo.createOrGetTag(name: name, colorToken: _tagColor);
    if (widget.targetDocumentIds.isNotEmpty) {
      await repo.addTagToDocuments(tag.id, widget.targetDocumentIds);
      showAppToast('Tagged ${widget.targetDocumentIds.length} file(s) with #${tag.name}', type: ToastificationType.success);
    } else {
      showAppToast('Created tag #${tag.name}', type: ToastificationType.success);
    }
    _tagCtrl.clear();
  }

  Future<void> _createCollection() async {
    final name = _colNameCtrl.text.trim();
    if (name.isEmpty) return;
    final repo = ref.read(knowledgeRepositoryProvider);
    final col = await repo.createCollection(name: name, description: _colDescCtrl.text.trim());
    if (widget.targetDocumentIds.isNotEmpty) {
      await repo.addDocumentsToCollection(col.id, widget.targetDocumentIds);
      showAppToast('Added ${widget.targetDocumentIds.length} file(s) to "${col.name}"', type: ToastificationType.success);
    } else {
      showAppToast('Created collection "${col.name}"', type: ToastificationType.success);
    }
    _colNameCtrl.clear();
    _colDescCtrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final tags = ref.watch(knowledgeTagsProvider).asData?.value ?? const [];
    final cols = ref.watch(knowledgeCollectionsProvider).asData?.value ?? const [];
    final isBatch = widget.targetDocumentIds.isNotEmpty;

    return AppDialog(
      key: const Key('tag_collection_manager_dialog'),
      title: isBatch ? 'Tag & Collect (${widget.targetDocumentIds.length} files)' : 'Tags & Collections',
      maxWidth: 520,
      actions: [ShadButton.secondary(onPressed: () => Navigator.of(context).pop(), child: const Text('Done'))],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Hierarchical Tags', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ShadInput(
                    key: const Key('manager_new_tag_input'),
                    controller: _tagCtrl,
                    placeholder: const Text('e.g. research/llm/rag'),
                  ),
                ),
                const SizedBox(width: 8),
                ShadButton(
                  key: const Key('manager_create_tag_button'),
                  size: ShadButtonSize.sm,
                  onPressed: () => unawaited(_createTag()),
                  child: Text(isBatch ? 'Create & Apply' : 'Create'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in TagColorToken.values)
                  InkWell(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    onTap: () => setState(() => _tagColor = t),
                    child: StatusPill(
                      label: t.displayName,
                      tone: _tagColor == t ? StatusPillTone.primary : StatusPillTone.neutral,
                      filled: _tagColor == t,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tag in tags)
                  InkWell(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    onTap: isBatch
                        ? () async {
                            await ref.read(knowledgeRepositoryProvider).addTagToDocuments(tag.id, widget.targetDocumentIds);
                            showAppToast(
                              'Applied #${tag.name} to ${widget.targetDocumentIds.length} file(s)',
                              type: ToastificationType.success,
                            );
                          }
                        : null,
                    child: Container(
                      padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 4, 4),
                      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.pill)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(color: tagTokenColor(tag.colorToken, colors), shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 4),
                          Text('#${tag.name} (${tag.documentCount})', style: textTheme.labelSmall),
                          IconButton(
                            padding: EdgeInsetsDirectional.zero,
                            constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                            icon: Icon(Icons.delete_outline_rounded, size: AppIconSize.inline, color: colors.mutedForeground),
                            onPressed: () => unawaited(ref.read(knowledgeRepositoryProvider).deleteTag(tag.id)),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Divider(color: colors.border),
            const SizedBox(height: 12),
            Text('Virtual Collections', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('manager_new_collection_input'),
              controller: _colNameCtrl,
              placeholder: const Text('Collection name (e.g. Thesis Sources)'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ShadInput(controller: _colDescCtrl, placeholder: const Text('Optional description...')),
                ),
                const SizedBox(width: 8),
                ShadButton(
                  key: const Key('manager_create_collection_button'),
                  size: ShadButtonSize.sm,
                  onPressed: () => unawaited(_createCollection()),
                  child: Text(isBatch ? 'Create & Add' : 'Create'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (final col in cols)
              Padding(
                padding: const EdgeInsetsDirectional.only(bottom: 8),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      children: [
                        Icon(Icons.collections_bookmark_rounded, size: AppIconSize.control, color: colors.foreground),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${col.name} (${col.documentCount})', style: textTheme.bodyMedium),
                              if (col.description.isNotEmpty)
                                Text(col.description, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
                            ],
                          ),
                        ),
                        if (isBatch)
                          ShadButton.ghost(
                            size: ShadButtonSize.sm,
                            onPressed: () async {
                              await ref.read(knowledgeRepositoryProvider).addDocumentsToCollection(col.id, widget.targetDocumentIds);
                              showAppToast(
                                'Added ${widget.targetDocumentIds.length} file(s) to "${col.name}"',
                                type: ToastificationType.success,
                              );
                            },
                            child: const Text('Add'),
                          ),
                        IconButton(
                          tooltip: 'Delete collection',
                          icon: Icon(Icons.delete_outline_rounded, size: AppIconSize.inline, color: colors.destructive),
                          onPressed: () => unawaited(ref.read(knowledgeRepositoryProvider).deleteCollection(col.id)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
