import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Shows a themed yes/no confirmation dialog and resolves to whether the user
/// confirmed (`false` if dismissed).
///
/// [extraContent] renders below the message (e.g. an optional confirmation
/// checkbox).
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  String cancelLabel = 'Cancel',
  bool destructive = false,
  Color? confirmColor,
  Widget? extraContent,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final colorScheme = ShadTheme.of(context).colorScheme;
      final textTheme = Theme.of(context).textTheme;
      final confirmButton = destructive && confirmColor == null
          ? ShadButton.destructive(onPressed: () => Navigator.of(context).pop(true), child: Text(confirmLabel))
          : ShadButton(backgroundColor: confirmColor, onPressed: () => Navigator.of(context).pop(true), child: Text(confirmLabel));

      return AppDialog(
        title: title,
        actions: [
          ShadButton.ghost(onPressed: () => Navigator.of(context).pop(false), child: Text(cancelLabel)),
          confirmButton,
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message, style: textTheme.bodyMedium!.copyWith(color: colorScheme.mutedForeground)),
            if (extraContent != null) ...[const SizedBox(height: 16), extraContent],
          ],
        ),
      );
    },
  );
  return confirmed ?? false;
}
