import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Crossfades between [child] values (keyed by [child]'s `Key`). Set
/// [animateSize] to `true` only when the slot genuinely expands/collapses its
/// layout height so fixed-size swaps pay zero `RenderAnimatedSize` cost.
/// Collapses to an instant swap when animations are disabled.
class AppAnimatedSwitcher extends StatelessWidget {
  const AppAnimatedSwitcher({
    super.key,
    required this.child,
    this.duration = AppMotion.normal,
    this.animateSize = false,
    this.transitionBuilder,
  });

  /// Snappy fade + pop scale (`0.82 → 1.0`) for icons, badges, and status swaps.
  const AppAnimatedSwitcher.scale({super.key, required this.child, this.duration = AppMotion.fast, this.animateSize = false})
    : transitionBuilder = _scaleTransition;

  final Widget child;
  final Duration duration;
  final bool animateSize;
  final AnimatedSwitcherTransitionBuilder? transitionBuilder;

  static Widget _scaleTransition(Widget child, Animation<double> animation) {
    final scale = CurvedAnimation(parent: animation, curve: AppMotion.pop, reverseCurve: AppMotion.accelerate);
    return FadeTransition(
      opacity: animation,
      child: ScaleTransition(scale: Tween<double>(begin: 0.82, end: 1.0).animate(scale), child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    // AnimatedSize asserts/misbehaves at Duration.zero (ticker completes
    // mid-layout, mutating RenderAnimatedSize in its own performLayout) —
    // skip animated wrappers entirely when disabled.
    if (!context.animationsEnabled) return child;

    final switcher = AnimatedSwitcher(
      duration: duration,
      reverseDuration: AppMotion.fast,
      switchInCurve: AppMotion.decelerate,
      switchOutCurve: AppMotion.accelerate,
      transitionBuilder: transitionBuilder ?? AnimatedSwitcher.defaultTransitionBuilder,
      child: child,
    );

    if (!animateSize) return switcher;

    return AnimatedSize(duration: duration, curve: AppMotion.standard, alignment: AlignmentDirectional.topCenter, child: switcher);
  }
}
