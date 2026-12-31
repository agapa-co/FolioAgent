import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';

/// GPU-composited one-shot fade + slight upward slide (and optional subtle scale),
/// played once when [child] first mounts. Isolates [child] in a [RepaintBoundary]
/// and uses [FadeTransition] (no offscreen `Opacity` saveLayer). No-op when
/// animations are disabled (see `AnimationAwareContext` in `theme.dart`).
class EntranceFade extends StatefulWidget {
  const EntranceFade({
    super.key,
    required this.child,
    this.onComplete,
    this.offsetY = 8.0,
    this.withScale = false,
    this.duration = AppMotion.normal,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback? onComplete;
  final double offsetY;
  final bool withScale;
  final Duration duration;

  /// When false, renders [child] statically inside the same tree depth so
  /// toggling entrance off never remounts [child].
  final bool enabled;

  @override
  State<EntranceFade> createState() => _EntranceFadeState();
}

class _EntranceFadeState extends State<EntranceFade> with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  CurvedAnimation? _curved;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    if (!widget.enabled || !context.animationsEnabled) return;

    _controller = AnimationController(vsync: this, duration: widget.duration);
    _curved = CurvedAnimation(parent: _controller!, curve: AppMotion.decelerate);
    _controller!.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        widget.onComplete?.call();
      }
    });
    _controller!.forward();
  }

  @override
  void dispose() {
    _curved?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curved = _curved;
    if (curved == null || !context.animationsEnabled) {
      return widget.child;
    }

    return FadeTransition(
      opacity: curved,
      child: AnimatedBuilder(
        animation: curved,
        child: RepaintBoundary(child: widget.child),
        builder: (_, child) {
          final t = curved.value;
          final dy = (1.0 - t) * widget.offsetY;
          final s = widget.withScale ? 0.96 + 0.04 * t : 1.0;
          if (dy == 0.0 && s == 1.0) return child!;
          final matrix = Matrix4.translationValues(0.0, dy, 0.0);
          if (s != 1.0) {
            matrix.multiply(Matrix4.diagonal3Values(s, s, 1.0));
          }
          return Transform(alignment: Alignment.center, transform: matrix, child: child);
        },
      ),
    );
  }
}
