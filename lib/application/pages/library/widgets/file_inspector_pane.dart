import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/guided_workflow_dialog.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/platform.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/documents_providers.dart';
import 'package:folio_agent/providers/library/folders_notifier.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// File Inspector pane displayed in the desktop split pane, detail popup,
/// or compact bottom sheet when inspecting a Library document.
class FileInspectorPane extends ConsumerWidget {
  const FileInspectorPane({super.key, required this.document, required this.folderName, this.onClose});

  final IndexedDocument document;
  final String folderName;
  final VoidCallback? onClose;

  void _closeInspectorOrDialog(BuildContext context) {
    if (onClose != null) {
      onClose!();
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final availabilityAsync = ref.watch(documentAvailabilityProvider(document.locator));
    final surfaceColor = onClose != null ? colors.background : colors.popover;

    return Scaffold(
      key: Key('document_detail_panel_${document.id}'),
      backgroundColor: surfaceColor,
      appBar: AppBar(
        backgroundColor: surfaceColor,
        automaticallyImplyLeading: false,
        title: Text(document.fileName, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [IconButton(tooltip: 'Close', icon: const Icon(Icons.close_rounded), onPressed: () => _closeInspectorOrDialog(context))],
      ),
      body: ListView(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 24),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              StatusPill(label: formatFileTypeBadge(document.fileName, document.mimeType), tone: StatusPillTone.primary),
              availabilityAsync.when(
                loading: () => const StatusPill(label: 'Checking source...'),
                error: (_, _) => const StatusPill(label: 'Check failed', tone: StatusPillTone.warning),
                data: (status) => switch (status) {
                  FileAvailabilityStatus.accessible => const StatusPill(
                    label: 'Original accessible',
                    icon: Icons.check_circle_rounded,
                    tone: StatusPillTone.success,
                    filled: true,
                  ),
                  FileAvailabilityStatus.missing => const StatusPill(
                    label: 'Original missing',
                    icon: Icons.error_outline_rounded,
                    tone: StatusPillTone.destructive,
                    filled: true,
                  ),
                  FileAvailabilityStatus.permissionRevoked => const StatusPill(
                    label: 'Permission revoked',
                    icon: Icons.lock_rounded,
                    tone: StatusPillTone.destructive,
                    filled: true,
                  ),
                  FileAvailabilityStatus.error => const StatusPill(
                    label: 'Access error',
                    icon: Icons.warning_amber_rounded,
                    tone: StatusPillTone.warning,
                    filled: true,
                  ),
                },
              ),
            ],
          ),
          const SizedBox(height: 20),
          _DetailRow(label: 'Folder', value: folderName),
          _DetailRow(label: 'Relative path', value: document.relativePath),
          _DetailRow(label: 'MIME type', value: document.mimeType),
          _DetailRow(label: 'File size', value: formatByteSize(document.fileSize), tabular: true),
          _DetailRow(label: 'Last modified', value: formatTimestamp(document.lastModified), tabular: true),
          _DetailRow(label: 'Extraction status', value: document.extractionStatus.name),
          if (document.errorMessage != null && document.errorMessage!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsetsDirectional.all(12),
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
              child: Text(document.errorMessage!, style: textTheme.bodySmall!.copyWith(color: colors.destructive)),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Original locator (${document.locator.kind.name})',
                  style: textTheme.labelLarge!.copyWith(color: colors.mutedForeground),
                ),
              ),
              IconButton(
                key: Key('document_copy_locator_${document.id}'),
                tooltip: 'Copy path',
                icon: Icon(Icons.content_copy_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                onPressed: () {
                  unawaited(Clipboard.setData(ClipboardData(text: document.locator.displayPath)));
                  showAppToast('Copied file path');
                },
              ),
            ],
          ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsetsDirectional.all(12),
            decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.sm)),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SelectableText(
                document.locator.displayPath,
                style: textTheme.bodySmall!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ShadButton(
                key: Key('document_open_viewer_${document.id}'),
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.visibility_rounded, size: AppIconSize.control),
                onPressed: () {
                  final router = GoRouter.of(context);
                  if (onClose == null) Navigator.of(context).pop();
                  unawaited(router.push('/viewer/${Uri.encodeComponent(document.id)}'));
                },
                child: const Text('Open viewer'),
              ),
              ShadButton.secondary(
                key: Key('document_open_external_${document.id}'),
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.open_in_new_rounded, size: AppIconSize.control),
                onPressed: () async {
                  try {
                    await ref.read(documentOpenerProvider).openExternally(document.locator, mimeType: document.mimeType);
                  } on UserFacingException catch (e) {
                    showAppToast(e.message, type: ToastificationType.error);
                  }
                },
                child: const Text('Open externally'),
              ),
              ShadButton.outline(
                key: Key('document_reindex_${document.id}'),
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.sync_rounded, size: AppIconSize.control),
                onPressed: () async {
                  try {
                    final updated = await ref.read(indexingControllerProvider.notifier).reindexDocument(document.id);
                    showAppToast(
                      updated.extractionStatus == ExtractionStatus.indexed
                          ? 'Re-indexed "${document.fileName}"'
                          : (updated.errorMessage ?? 'Status: ${updated.extractionStatus.name}'),
                      type: updated.extractionStatus == ExtractionStatus.failed ? ToastificationType.error : ToastificationType.success,
                    );
                  } on UserFacingException catch (e) {
                    showAppToast(e.message, type: ToastificationType.error);
                  }
                },
                child: const Text('Re-index'),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text('AI actions', style: textTheme.labelLarge!.copyWith(color: colors.mutedForeground)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ShadButton.secondary(
                key: Key('document_ai_summarize_${document.id}'),
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.summarize_rounded, size: AppIconSize.control),
                onPressed: () {
                  final workflow = AgentWorkflowBuilder.summarizeDocument(
                    documentId: document.id,
                    fileName: document.fileName,
                    folderId: document.folderId,
                  );
                  ref.read(pendingAgentWorkflowProvider.notifier).queue(workflow);
                  final router = GoRouter.of(context);
                  if (onClose == null) Navigator.of(context).pop();
                  router.go('/assistant');
                },
                child: const Text('Summarize'),
              ),
              ShadButton.secondary(
                key: Key('document_ai_explain_${document.id}'),
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.school_rounded, size: AppIconSize.control),
                onPressed: () {
                  final workflow = AgentWorkflowBuilder.explainTechnicalDocument(
                    documentId: document.id,
                    fileName: document.fileName,
                    folderId: document.folderId,
                  );
                  ref.read(pendingAgentWorkflowProvider.notifier).queue(workflow);
                  final router = GoRouter.of(context);
                  if (onClose == null) Navigator.of(context).pop();
                  router.go('/assistant');
                },
                child: const Text('Explain'),
              ),
              ShadButton.secondary(
                key: Key('document_ai_extract_${document.id}'),
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.table_chart_rounded, size: AppIconSize.control),
                onPressed: () {
                  final workflow = AgentWorkflowBuilder.extractStructuredData(
                    documentId: document.id,
                    fileName: document.fileName,
                    folderId: document.folderId,
                  );
                  ref.read(pendingAgentWorkflowProvider.notifier).queue(workflow);
                  final router = GoRouter.of(context);
                  if (onClose == null) Navigator.of(context).pop();
                  router.go('/assistant');
                },
                child: const Text('Extract data'),
              ),
              ShadButton.secondary(
                key: Key('document_ai_compare_${document.id}'),
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.compare_arrows_rounded, size: AppIconSize.control),
                onPressed: () async {
                  final folders = ref.read(enrichedFoldersProvider).asData?.value ?? await ref.read(folderRepositoryProvider).getFolders();
                  final docs = await ref.read(documentRepositoryProvider).getDocumentsByFolder(document.folderId);
                  if (!context.mounted) return;
                  final workflow = await showGuidedWorkflowDialog(
                    context,
                    kind: AgentWorkflowKind.compareDocuments,
                    folders: folders,
                    documents: docs,
                    preselectedDocument: document,
                  );
                  if (workflow != null && context.mounted) {
                    ref.read(pendingAgentWorkflowProvider.notifier).queue(workflow);
                    final router = GoRouter.of(context);
                    if (onClose == null) Navigator.of(context).pop();
                    router.go('/assistant');
                  }
                },
                child: const Text('Compare'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value, this.tabular = false});

  final String label;
  final String value;
  final bool tabular;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              style: textTheme.bodyMedium!.copyWith(
                color: colors.foreground,
                fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
