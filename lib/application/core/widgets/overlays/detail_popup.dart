import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Centered popup hosting a full screen widget (`Scaffold` + `AppBar`) on wide
/// windows. Mirrors [AppDialog]'s
/// `popover` surface, `AppRadii.xxl` corners and overlay elevation.
Future<T?> showDetailPopup<T>(BuildContext context, {required Widget child}) {
  final colorScheme = ShadTheme.of(context).colorScheme;
  final animated = context.animationsEnabled;

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: colorScheme.scrim,
    transitionDuration: animated ? AppMotion.fast : Duration.zero,
    pageBuilder: (dialogContext, _, _) {
      final radius = BorderRadius.circular(AppRadii.xxl);
      final decoration = AppShadows.overlayDecoration(dialogContext, borderRadius: radius);
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: AppLayout.popupWidth, maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.85),
          child: DecoratedBox(
            decoration: decoration,
            child: ClipRRect(
              borderRadius: radius,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(borderRadius: radius, border: decoration.border),
                child: child,
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, animation, _, child) {
      if (!animated) return child;
      final curved = CurvedAnimation(parent: animation, curve: AppMotion.decelerate, reverseCurve: AppMotion.accelerate);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved), child: child),
      );
    },
  );
}

/// Closes every open dialog (handles stacked detail popups)
/// before a page-stack navigation. RawDialogRoute covers DialogRoute too.
void popAllDialogs(BuildContext context) => Navigator.of(context).popUntil((route) => route is! RawDialogRoute);
