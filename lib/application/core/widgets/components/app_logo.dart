import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Official FolioAgent "Folio Monogram" brand mark (`assets/logos/folio_agent_logo.svg`).
///
/// Renders the stencil **F** (book spine, tiered folio leaves, and grounded
/// citation spark) using the active Ink Design System `primary` /
/// `primaryForeground` tokens inside a 36% squircle container by default.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 32, this.showTile = true, this.tileColor, this.markColor});

  /// Outer width and height in logical pixels.
  final double size;

  /// When true, renders the logo inside an Ink squircle tile.
  /// When false, renders the bare monogram glyph scaled to fill [size].
  final bool showTile;

  /// Overrides the squircle background fill (defaults to `colorScheme.primary`).
  final Color? tileColor;

  /// Overrides the monogram glyph fill (defaults to `colorScheme.primaryForeground`
  /// when [showTile] is true, or `colorScheme.foreground` when false).
  final Color? markColor;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final resolvedTileColor = tileColor ?? colors.primary;
    final resolvedMarkColor = markColor ?? (showTile ? colors.primaryForeground : colors.foreground);

    final painter = CustomPaint(
      size: Size.square(size),
      painter: _FolioMonogramPainter(markColor: resolvedMarkColor, showTile: showTile),
    );

    if (!showTile) {
      return Semantics(label: 'FolioAgent logo', image: true, child: painter);
    }

    return Semantics(
      label: 'FolioAgent logo',
      image: true,
      child: ClipRSuperellipse(
        borderRadius: BorderRadius.circular(AppRadii.avatar(size)),
        child: ColoredBox(color: resolvedTileColor, child: painter),
      ),
    );
  }
}

class _FolioMonogramPainter extends CustomPainter {
  const _FolioMonogramPainter({required this.markColor, required this.showTile});

  final Color markColor;
  final bool showTile;

  static const double _viewBox = 512.0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();

    if (showTile) {
      canvas.scale(size.width / _viewBox, size.height / _viewBox);
    } else {
      // Bare glyph mode: crop tightly around the monogram bounds [112..400].
      const double glyphSpan = 288.0;
      const double glyphOffset = 112.0;
      final scale = size.width / glyphSpan;
      canvas.scale(scale, scale);
      canvas.translate(-glyphOffset, -glyphOffset);
    }

    final solidPaint = Paint()
      ..color = markColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final secondaryPaint = Paint()
      ..color = markColor.withValues(alpha: 0.68)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    const spineRadius = Radius.elliptical(26, 26);
    const barRadius = Radius.elliptical(24, 24);

    // 1. Vertical book spine: x=132..190, y=124..388, r=26
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(132, 124, 58, 264), spineRadius), solidPaint);

    // 2. Top folio bar: x=214..380, y=124..182, r=24
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(214, 124, 166, 58), barRadius), solidPaint);

    // 3. Middle folio bar (secondary Ink tone): x=214..326, y=214..272, r=24
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(214, 214, 112, 58), barRadius), secondaryPaint);

    // 4. Grounded 4-point citation spark centered at (256, 342), r=46
    final sparkPath = Path()
      ..moveTo(256, 296)
      ..cubicTo(256, 328.2, 269.8, 342, 302, 342)
      ..cubicTo(269.8, 342, 256, 355.8, 256, 388)
      ..cubicTo(256, 355.8, 242.2, 342, 210, 342)
      ..cubicTo(242.2, 342, 256, 328.2, 256, 296)
      ..close();
    canvas.drawPath(sparkPath, solidPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FolioMonogramPainter oldDelegate) {
    return oldDelegate.markColor != markColor || oldDelegate.showTile != showTile;
  }
}
