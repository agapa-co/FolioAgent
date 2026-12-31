import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/layout/app_shell.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/shared_capture.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/library/share_capture_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Displays FolioAgent's two-action Ink Quick Capture sheet:
/// 1. **Quick Ask AI** — ephemeral single-file chat without indexing any parent directory.
/// 2. **Save to Folio Inbox** — saves into app-managed automatically indexed `Inbox/`.
Future<void> showQuickCaptureSheet(BuildContext context, {required SharedCapturePayload payload, ValueChanged<int>? onSelectBranch}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _QuickCaptureSheetBody(payload: payload, onSelectBranch: onSelectBranch),
  );
}

class _QuickCaptureSheetBody extends ConsumerStatefulWidget {
  const _QuickCaptureSheetBody({required this.payload, this.onSelectBranch});

  final SharedCapturePayload payload;
  final ValueChanged<int>? onSelectBranch;

  @override
  ConsumerState<_QuickCaptureSheetBody> createState() => _QuickCaptureSheetBodyState();
}

class _QuickCaptureSheetBodyState extends ConsumerState<_QuickCaptureSheetBody> {
  bool _busy = false;

  Future<void> _quickAskAi() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final workflow = await ref.read(shareCaptureServiceProvider).buildQuickAskWorkflow(widget.payload);
      if (!mounted) return;
      ref.read(pendingAgentWorkflowProvider.notifier).queue(workflow);
      ref.read(pendingSharedCaptureProvider.notifier).dismiss();
      Navigator.of(context).pop();
      if (widget.onSelectBranch != null) {
        widget.onSelectBranch!(AppBranchIndex.assistant);
      } else {
        context.go('/assistant');
      }
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not prepare Quick Ask: $e', type: ToastificationType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveToInbox() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await ref.read(shareCaptureServiceProvider).saveToFolioInbox(widget.payload);
      if (!mounted) return;
      ref.read(pendingSharedCaptureProvider.notifier).dismiss();
      Navigator.of(context).pop();
      unawaited(ref.read(indexingControllerProvider.notifier).indexFolder(result.inboxFolder.id));
      final count = result.savedFilePaths.length;
      showAppToast('Saved $count ${count == 1 ? 'item' : 'items'} to Folio Inbox & indexing locally', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not save to Folio Inbox: $e', type: ToastificationType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final payload = widget.payload;

    return SafeArea(
      child: Padding(
        key: const Key('quick_capture_sheet'),
        padding: const EdgeInsetsDirectional.fromSTEB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.move_to_inbox_rounded, size: AppIconSize.standard, color: colors.foreground),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Quick Capture', style: textTheme.titleLarge),
                      if (payload.sourceApp != null && payload.sourceApp!.trim().isNotEmpty)
                        Text('Shared from ${payload.sourceApp}', style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
                    ],
                  ),
                ),
                StatusPill(label: '${payload.items.length} ${payload.items.length == 1 ? 'item' : 'items'}'),
              ],
            ),
            const SizedBox(height: 16),
            DecoratedBox(
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.lg)),
              child: Padding(
                padding: const EdgeInsetsDirectional.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < payload.items.length && i < 3; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            payload.items[i].hasFile
                                ? Icons.insert_drive_file_rounded
                                : (payload.items[i].hasUrl ? Icons.link_rounded : Icons.notes_rounded),
                            size: AppIconSize.control,
                            color: colors.foreground,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              payload.items[i].fileName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleSmall!.copyWith(color: colors.foreground),
                            ),
                          ),
                        ],
                      ),
                      if (payload.items[i].hasText)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(top: 4),
                          child: Text(
                            payload.items[i].textContent!.trim(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                          ),
                        ),
                    ],
                    if (payload.items.length > 3)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(top: 8),
                        child: Text(
                          '+${payload.items.length - 3} more items',
                          style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            ShadButton(
              key: const Key('quick_capture_ask_ai_button'),
              enabled: !_busy,
              leading: const Icon(Icons.auto_awesome_rounded, size: AppIconSize.control),
              onPressed: () => unawaited(_quickAskAi()),
              child: const Text('Quick Ask AI'),
            ),
            const SizedBox(height: 8),
            ShadButton.secondary(
              key: const Key('quick_capture_save_inbox_button'),
              enabled: !_busy,
              leading: const Icon(Icons.move_to_inbox_rounded, size: AppIconSize.control),
              onPressed: () => unawaited(_saveToInbox()),
              child: const Text('Save to Folio Inbox'),
            ),
          ],
        ),
      ),
    );
  }
}
