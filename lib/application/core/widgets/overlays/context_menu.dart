import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Descriptor for a single Ink-styled right-click context menu action.
class InkContextMenuAction<T> {
  const InkContextMenuAction({required this.value, required this.label, required this.icon, this.destructive = false, this.enabled = true});

  final T value;
  final String label;
  final IconData icon;
  final bool destructive;
  final bool enabled;
}

/// Opens a positioned Ink context menu at [globalPosition] using the app's
/// `PopupMenuTheme` (`colors.popover`, `AppRadii.xl`, opaque surface, zero glassmorphism).
Future<T?> showInkContextMenu<T>(BuildContext context, {required Offset globalPosition, required List<InkContextMenuAction<T>> actions}) {
  final overlay = Navigator.of(context, rootNavigator: true).overlay!.context.findRenderObject() as RenderBox;
  final colors = ShadTheme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;

  final position = RelativeRect.fromRect(Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 0, 0), Offset.zero & overlay.size);

  return showMenu<T>(
    context: context,
    useRootNavigator: true,
    position: position,
    color: colors.popover,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.all(Radius.circular(AppRadii.xl)),
      side: ShadTheme.of(context).brightness == Brightness.dark ? BorderSide(color: colors.border) : BorderSide.none,
    ),
    items: [
      for (final action in actions)
        PopupMenuItem<T>(
          key: Key('context_menu_action_${action.value}'),
          value: action.value,
          enabled: action.enabled,
          height: 48,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                action.icon,
                size: AppIconSize.control,
                color: !action.enabled ? colors.mutedForeground : (action.destructive ? colors.destructive : colors.foreground),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium!.copyWith(
                    color: !action.enabled ? colors.mutedForeground : (action.destructive ? colors.destructive : colors.foreground),
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}
