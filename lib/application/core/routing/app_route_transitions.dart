import 'package:folio_agent/application/core/widgets/layout/predictive_back_scope.dart';
import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:folio_agent/ui/ink_kit.dart';

enum AppRouteTransition { drillIn, modal, fade, none }

Page<T> buildTransitionPage<T>({
  required GoRouterState state,
  required Widget child,
  AppRouteTransition transition = AppRouteTransition.drillIn,
  Duration? reverseTransitionDuration,
}) {
  if (transition == AppRouteTransition.none) {
    return NoTransitionPage<T>(key: state.pageKey, child: child);
  }

  final forwardDuration = switch (transition) {
    AppRouteTransition.drillIn => AppMotion.normal,
    AppRouteTransition.modal => AppMotion.slow,
    AppRouteTransition.fade => AppMotion.fast,
    AppRouteTransition.none => Duration.zero,
  };

  final reverseDuration =
      reverseTransitionDuration ??
      switch (transition) {
        AppRouteTransition.drillIn => AppMotion.fast,
        AppRouteTransition.modal => AppMotion.slow,
        AppRouteTransition.fade => AppMotion.fast,
        AppRouteTransition.none => Duration.zero,
      };

  return CustomTransitionPage<T>(
    key: state.pageKey,
    child: child,
    opaque: true,
    transitionDuration: forwardDuration,
    reverseTransitionDuration: reverseDuration,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (!context.animationsEnabled) return child;

      final fillColor = ShadTheme.of(context).colorScheme.background;
      return switch (transition) {
        AppRouteTransition.drillIn => AndroidPredictiveBackTransition(
          animation: animation,
          secondaryAnimation: secondaryAnimation,
          child: child,
        ),
        AppRouteTransition.modal => _FadeThroughTransition(
          animation: animation,
          secondaryAnimation: secondaryAnimation,
          fillColor: fillColor,
          child: child,
        ),
        AppRouteTransition.fade => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: AppMotion.decelerate, reverseCurve: AppMotion.accelerate),
          child: child,
        ),
        AppRouteTransition.none => child,
      };
    },
  );
}

/// An Android-style predictive back transition:
/// - Isolates the route subtree in a [RepaintBoundary] so transitions animate on GPU layers
/// - Uses a fast zero-blur slide + edge gradient for normal push/pop
/// - Uses scale-down to 0.90 + 28dp rounded corners during interactive predictive back
class AndroidPredictiveBackTransition extends StatefulWidget {
  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  const AndroidPredictiveBackTransition({super.key, required this.animation, required this.secondaryAnimation, required this.child});

  @override
  State<AndroidPredictiveBackTransition> createState() => _AndroidPredictiveBackTransitionState();
}

class _AndroidPredictiveBackTransitionState extends State<AndroidPredictiveBackTransition> {
  final GlobalKey _childKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.animation, widget.secondaryAnimation]),
      child: RepaintBoundary(key: _childKey, child: widget.child),
      builder: (context, isolatedChild) {
        final route = ModalRoute.of(context);
        final interactiveBack = route?.popGestureInProgress ?? false;
        final screenWidth = MediaQuery.sizeOf(context).width;

        // If PredictiveBackScope already slid this screen off-screen, don't double-animate on pop.
        if (!interactiveBack && widget.animation.status == AnimationStatus.reverse && PredictiveBackScope.wasDismissedByScope(route)) {
          return const SizedBox.shrink();
        }

        // When another screen is being pushed on top of this one (this screen is underneath / preview):
        if (widget.secondaryAnimation.value > 0.0) {
          final secProgress = AppMotion.standard.transform(widget.secondaryAnimation.value);
          final secScale = 1.0 - (0.04 * secProgress);
          final secDx = -36.0 * secProgress;
          final scrimOpacity = (0.10 * secProgress).clamp(0.0, 1.0);
          final matrix = Matrix4.translationValues(secDx, 0.0, 0.0)..multiply(Matrix4.diagonal3Values(secScale, secScale, 1.0));

          return Transform(
            alignment: Alignment.center,
            transform: matrix,
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                isolatedChild!,
                if (scrimOpacity > 0.0)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(color: Colors.black.withValues(alpha: scrimOpacity)), // ink:allow transition effect
                    ),
                  ),
              ],
            ),
          );
        }

        // When this screen is the primary (on top):
        final rawProgress = (1.0 - widget.animation.value).clamp(0.0, 1.0);
        if (rawProgress == 0.0) {
          return isolatedChild!;
        }

        if (!interactiveBack) {
          // Normal push/pop: GPU slide + cheap zero-blur gradient leading edge shadow.
          final curvedValue = widget.animation.status == AnimationStatus.reverse
              ? AppMotion.accelerate.transform(widget.animation.value)
              : AppMotion.decelerate.transform(widget.animation.value);
          final dx = screenWidth * (1.0 - curvedValue).clamp(0.0, 1.0);

          return Transform.translate(
            offset: Offset(dx, 0.0),
            child: Stack(
              clipBehavior: Clip.none,
              fit: StackFit.passthrough,
              children: [
                PositionedDirectional(
                  start: -12,
                  top: 0,
                  bottom: 0,
                  width: 12,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: AlignmentDirectional.centerEnd,
                          end: AlignmentDirectional.centerStart,
                          colors: [
                            Colors.black.withValues(alpha: 0.12), // ink:allow transition effect
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                isolatedChild!,
              ],
            ),
          );
        }

        // Interactive predictive back gesture: scale + rounded card.
        final scale = 1.0 - (0.10 * rawProgress);
        final radius = AppRadii.xxl * rawProgress;
        final dx = screenWidth * rawProgress;
        final matrix = Matrix4.translationValues(dx, 0.0, 0.0)..multiply(Matrix4.diagonal3Values(scale, scale, 1.0));

        return Transform(
          alignment: Alignment.center,
          transform: matrix,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.16 * rawProgress), // ink:allow transition effect
                  blurRadius: 12,
                  offset: const Offset(-2, 0),
                ),
              ],
            ),
            child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: isolatedChild),
          ),
        );
      },
    );
  }
}

class _FadeThroughTransition extends StatelessWidget {
  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Color fillColor;
  final Widget child;

  const _FadeThroughTransition({required this.animation, required this.secondaryAnimation, required this.fillColor, required this.child});

  static final _inFade = CurveTween(curve: const Interval(0.35, 1.0, curve: AppMotion.decelerate));
  static final _inScale = Tween<double>(
    begin: 0.92,
    end: 1.0,
  ).chain(CurveTween(curve: const Interval(0.35, 1.0, curve: AppMotion.decelerate)));
  static final _outFade = Tween<double>(
    begin: 1.0,
    end: 0.0,
  ).chain(CurveTween(curve: const Interval(0.0, 0.35, curve: AppMotion.accelerate)));

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: fillColor,
      child: FadeTransition(
        opacity: _outFade.animate(secondaryAnimation),
        child: FadeTransition(
          opacity: _inFade.animate(animation),
          child: ScaleTransition(scale: _inScale.animate(animation), child: child),
        ),
      ),
    );
  }
}
