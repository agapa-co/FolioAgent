import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Multi-select batch action bar rendered above the Library Files list.
class BatchActionsBar extends StatelessWidget {
  const BatchActionsBar({
    super.key,
    required this.allDocs,
    required this.selectedDocs,
    required this.batchBusy,
    required this.onToggleSelectAll,
    required this.onReindex,
    required this.onCompareWithAi,
    this.onTagAndCollect,
    required this.onExclude,
  });

  final List<IndexedDocument> allDocs;
  final List<IndexedDocument> selectedDocs;
  final bool batchBusy;
  final VoidCallback onToggleSelectAll;
  final VoidCallback onReindex;
  final VoidCallback onCompareWithAi;
  final VoidCallback? onTagAndCollect;
  final VoidCallback onExclude;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final allSelected = allDocs.isNotEmpty && selectedDocs.length == allDocs.length;

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
      child: DecoratedBox(
        key: const Key('documents_batch_bar'),
        decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusPill(
                key: const Key('documents_batch_count_pill'),
                label: '${selectedDocs.length} selected',
                tone: selectedDocs.isNotEmpty ? StatusPillTone.primary : StatusPillTone.neutral,
              ),
              ShadButton.ghost(
                key: const Key('documents_batch_select_all'),
                size: ShadButtonSize.sm,
                onPressed: onToggleSelectAll,
                child: Text(allSelected ? 'Clear all' : 'Select all', style: textTheme.labelLarge),
              ),
              ShadButton.secondary(
                key: const Key('documents_batch_reindex'),
                size: ShadButtonSize.sm,
                enabled: !batchBusy && selectedDocs.isNotEmpty,
                leading: const Icon(Icons.sync_rounded, size: AppIconSize.control),
                onPressed: onReindex,
                child: const Text('Re-index'),
              ),
              ShadButton.secondary(
                key: const Key('documents_batch_compare'),
                size: ShadButtonSize.sm,
                enabled: !batchBusy && selectedDocs.length >= 2,
                leading: const Icon(Icons.compare_arrows_rounded, size: AppIconSize.control),
                onPressed: onCompareWithAi,
                child: const Text('Compare with AI'),
              ),
              if (onTagAndCollect != null)
                ShadButton.secondary(
                  key: const Key('documents_batch_tag_collect'),
                  size: ShadButtonSize.sm,
                  enabled: !batchBusy && selectedDocs.isNotEmpty,
                  leading: const Icon(Icons.label_outline_rounded, size: AppIconSize.control),
                  onPressed: onTagAndCollect,
                  child: const Text('Tag / Collect'),
                ),
              ShadButton.ghost(
                key: const Key('documents_batch_exclude'),
                size: ShadButtonSize.sm,
                enabled: !batchBusy && selectedDocs.isNotEmpty,
                foregroundColor: colors.destructive,
                leading: Icon(Icons.filter_alt_off_rounded, size: AppIconSize.control, color: colors.destructive),
                onPressed: onExclude,
                child: const Text('Exclude'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
