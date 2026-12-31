import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Count or status pill badge.
///
/// 20dp tall (minimum), 20dp minimum width, tabular `labelSmall`, text scale
/// clamped at 1.3×. Uses ink (`primary` / `primaryForeground`) by default and
/// `secondary` / `mutedForeground` when [muted].
class AppBadge extends StatelessWidget {
  const AppBadge({super.key, required this.label, this.muted = false});

  final String label;
  final bool muted;

  static String formatCount(int count) => count > 99 ? '99+' : '$count';

  @override
  Widget build(BuildContext context) {
    final colorScheme = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: muted ? colorScheme.secondary : colorScheme.primary,
            borderRadius: BorderRadius.circular(AppRadii.pill),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 6), // ink:allow spec badge padding
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: textTheme.labelSmall!.copyWith(
                  color: muted ? colorScheme.mutedForeground : colorScheme.primaryForeground,
                  leadingDistribution: TextLeadingDistribution.even,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
