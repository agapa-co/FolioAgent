import 'package:folio_agent/application/core/widgets/motion/entrance_fade.dart';
import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// The one dialog shell used across the app (sheets and
/// popups): `popover` surface, radius [AppRadii.xxl], overlay elevation, 24dp
/// padding, `titleLarge` title, `bodyMedium` body and end-aligned actions 8dp
/// apart.
class AppDialog extends StatelessWidget {
  const AppDialog({super.key, required this.title, required this.child, this.actions = const [], this.maxWidth = 420});

  final String title;
  final Widget child;
  final List<Widget> actions;
  final double maxWidth;

  /// Label style for form fields inside dialogs (`labelLarge`).
  static TextStyle fieldLabelStyle(ShadColorScheme colorScheme) => AppTheme.textTheme.labelLarge!.copyWith(color: colorScheme.foreground);

  @override
  Widget build(BuildContext context) {
    final colorScheme = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final radius = BorderRadius.circular(AppRadii.xxl);
    final isNarrow = MediaQuery.sizeOf(context).width < 420;
    final innerPadding = isNarrow ? 20.0 : 24.0;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      insetPadding: isNarrow
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
          : const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: EntranceFade(
        offsetY: 12,
        withScale: true,
        duration: AppMotion.fast,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: DecoratedBox(
            decoration: AppShadows.overlayDecoration(context, borderRadius: radius),
            child: ClipRRect(
              borderRadius: radius,
              child: Material(
                type: MaterialType.transparency,
                child: Padding(
                  padding: EdgeInsetsDirectional.all(innerPadding),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(header: true, child: Text(title, style: textTheme.titleLarge)),
                      const SizedBox(height: 20),
                      Flexible(
                        child: SingleChildScrollView(
                          child: DefaultTextStyle.merge(
                            style: textTheme.bodyMedium!.copyWith(color: colorScheme.mutedForeground),
                            child: child,
                          ),
                        ),
                      ),
                      if (actions.isNotEmpty) ...[
                        const SizedBox(height: 24),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 8,
                            children: actions,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
