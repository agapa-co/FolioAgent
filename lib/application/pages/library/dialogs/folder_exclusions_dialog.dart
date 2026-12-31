import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/providers/library/folders_notifier.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Dialog for managing per-folder subpath and glob exclusion rules.
class FolderExclusionsDialog extends ConsumerStatefulWidget {
  const FolderExclusionsDialog({super.key, required this.folderId, required this.folderName});

  final String folderId;
  final String folderName;

  @override
  ConsumerState<FolderExclusionsDialog> createState() => _FolderExclusionsDialogState();
}

class _FolderExclusionsDialogState extends ConsumerState<FolderExclusionsDialog> {
  final _controller = TextEditingController();
  bool _isDirectory = false;
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _addRule() async {
    final pattern = _controller.text.trim();
    if (pattern.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(foldersControllerProvider.notifier)
          .addExclusion(folderId: widget.folderId, pattern: pattern, isDirectory: _isDirectory);
      _controller.clear();
      if (mounted) {
        setState(() => _isDirectory = false);
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final folders = ref.watch(enrichedFoldersProvider).asData?.value ?? const <IndexedFolder>[];
    IndexedFolder? currentFolder;
    for (final f in folders) {
      if (f.id == widget.folderId) {
        currentFolder = f;
        break;
      }
    }
    final exclusions = currentFolder?.exclusions ?? const <FolderExclusion>[];

    return AppDialog(
      title: 'Exclusions — ${widget.folderName}',
      maxWidth: 460,
      actions: [ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Done'))],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Exclude subdirectories or files using relative paths or glob patterns (for example: node_modules, .git, *.tmp, drafts/**).',
            style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: ShadInput(
                  key: const Key('exclusion_pattern_input'),
                  controller: _controller,
                  placeholder: const Text('e.g. *.tmp or build/cache'),
                  onSubmitted: (_) => _addRule(),
                ),
              ),
              const SizedBox(width: 8),
              ShadButton(
                key: const Key('exclusion_add_button'),
                size: ShadButtonSize.sm,
                enabled: !_saving,
                onPressed: _addRule,
                child: const Text('Add'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          MergeSemantics(
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadii.sm),
              onTap: () => setState(() => _isDirectory = !_isDirectory),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    ShadCheckbox(
                      semanticLabel: 'Match as directory prefix',
                      value: _isDirectory,
                      onChanged: (v) => setState(() => _isDirectory = v),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('Match as directory prefix', style: textTheme.bodyMedium!.copyWith(color: colors.foreground)),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (exclusions.isEmpty)
            Container(
              padding: const EdgeInsetsDirectional.all(16),
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
              child: Text(
                'No exclusion rules configured for this folder.',
                style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
              ),
            )
          else
            Column(
              spacing: 8,
              children: [
                for (final rule in exclusions)
                  Container(
                    padding: const EdgeInsetsDirectional.only(start: 12, end: 4, top: 4, bottom: 4),
                    decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
                    child: Row(
                      children: [
                        Icon(
                          rule.isDirectory ? Icons.folder_off_rounded : Icons.block_rounded,
                          size: AppIconSize.control,
                          color: colors.mutedForeground,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              rule.pattern,
                              style: textTheme.bodyMedium!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        IconButton(
                          key: Key('remove_exclusion_${rule.id}'),
                          tooltip: 'Remove exclusion',
                          icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                          onPressed: () =>
                              ref.read(foldersControllerProvider.notifier).removeExclusion(folderId: widget.folderId, exclusionId: rule.id),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
