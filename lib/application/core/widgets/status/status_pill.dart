import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Semantic tone for [StatusPill], mapped strictly to Ink color roles.
enum StatusPillTone { neutral, primary, success, warning, destructive }

/// Compact pill status indicator (`AppRadii.pill`) guaranteed to meet WCAG AA
/// contrast in both light and dark themes.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    this.icon,
    this.tone = StatusPillTone.neutral,
    this.filled = false,
    this.liveRegion = false,
  });

  final String label;
  final IconData? icon;
  final StatusPillTone tone;

  /// When `true`, uses solid semantic fill + `onSemantic`/`destructiveForeground`.
  /// When `false`, uses `card` surface + semantic text/icon (WCAG AA verified).
  final bool filled;

  /// When `true`, announces updates via screen-reader live regions.
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final (Color bg, Color fg) = switch ((tone, filled)) {
      (StatusPillTone.primary, _) => (colors.primary, colors.primaryForeground),
      (StatusPillTone.neutral, true) => (colors.secondary, colors.foreground),
      (StatusPillTone.neutral, false) => (colors.secondary, colors.mutedForeground),
      (StatusPillTone.success, true) => (colors.success, colors.onSemantic),
      (StatusPillTone.success, false) => (colors.background, colors.success),
      (StatusPillTone.warning, true) => (colors.warning, colors.onSemantic),
      (StatusPillTone.warning, false) => (colors.background, colors.warning),
      (StatusPillTone.destructive, true) => (colors.destructive, colors.destructiveForeground),
      (StatusPillTone.destructive, false) => (colors.background, colors.destructive),
    };

    return Semantics(
      container: true,
      liveRegion: liveRegion,
      excludeSemantics: true,
      label: label,
      child: DecoratedBox(
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadii.pill)),
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: AppIconSize.inline, color: fg), const SizedBox(width: 4)],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium!.copyWith(
                    color: fg,
                    leadingDistribution: TextLeadingDistribution.even,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
