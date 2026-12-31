import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';

/// Drives the in-app predictive back transition for interactive drag gestures
/// (from empty background space or message rows) and back-button presses.
class PredictiveBackHandler {
  final VoidCallback onDismiss;
  final void Function(Object? source) onCancelGesture;
  final void Function(double deltaDx, Object? source) onUpdateGesture;
  final void Function(double velocity, Object? source) onEndGesture;
  final bool Function() getInProgress;
  final bool Function() getIsDismissing;

  const PredictiveBackHandler({
    required this.onDismiss,
    required this.onCancelGesture,
    required this.onUpdateGesture,
    required this.onEndGesture,
    required this.getInProgress,
    required this.getIsDismissing,
  });

  bool get inProgress => getInProgress();
  bool get isDismissing => getIsDismissing();

  void dismiss() => onDismiss();
  void onUpdate(double deltaDx, {Object? source}) => onUpdateGesture(deltaDx, source);
  void onEnd([double velocity = 0, Object? source]) => onEndGesture(velocity, source);
  void onCancel({Object? source}) => onCancelGesture(source);
}

/// Provides a [PredictiveBackHandler] to its descendants and listens for
/// horizontal drag gestures that start on background/empty space or message rows.
///
/// Wraps its [child] in the Android-style predictive back card transition:
/// - Scales down to 0.90
/// - Rounds corners up to 28dp
/// - Translates horizontally revealing the route underneath
/// - Casts an elevation drop shadow
class PredictiveBackScope extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final VoidCallback? onBack;
  final VoidCallback? onFallbackPop;

  const PredictiveBackScope({super.key, required this.child, this.enabled = true, this.onBack, this.onFallbackPop});

  static final Expando<bool> _dismissedRoutes = Expando<bool>();

  static bool wasDismissedByScope(ModalRoute<dynamic>? route) => route != null && (_dismissedRoutes[route] ?? false);

  static PredictiveBackHandler? of(BuildContext context) {
    final inherited = context.dependOnInheritedWidgetOfExactType<_PredictiveBackInherited>();
    return inherited?.enabled == true ? inherited?.handler : null;
  }

  @override
  State<PredictiveBackScope> createState() => _PredictiveBackScopeState();
}

class _PredictiveBackScopeState extends State<PredictiveBackScope> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this, duration: AppMotion.fast);

  final Object _scopeToken = Object();
  Object? _activeSource;
  bool _inProgress = false;
  bool _isDismissing = false;
  double _accumulatedDx = 0.0;

  late final PredictiveBackHandler _handler = PredictiveBackHandler(
    onDismiss: _dismiss,
    onCancelGesture: _handleCancel,
    onUpdateGesture: _handleUpdate,
    onEndGesture: _handleEnd,
    getInProgress: () => _inProgress,
    getIsDismissing: () => _isDismissing,
  );

  VoidCallback? get _onBackCallback => widget.onBack ?? widget.onFallbackPop;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _dismiss() {
    if (_isDismissing) return;
    _isDismissing = true;
    _inProgress = false;
    _activeSource = null;

    void executePop() {
      final route = ModalRoute.of(context);
      if (route != null) {
        PredictiveBackScope._dismissedRoutes[route] = true;
      }
      if (_onBackCallback != null) {
        _onBackCallback!();
      } else if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }

    if (!context.animationsEnabled) {
      _controller.value = 1.0;
      executePop();
      return;
    }

    _controller.animateTo(1.0, duration: AppMotion.fast, curve: AppMotion.decelerate).whenComplete(() {
      if (mounted) {
        executePop();
      }
    });
  }

  void _springToRest() {
    if (!context.animationsEnabled) {
      _controller.value = 0.0;
      return;
    }
    _controller.animateWith(SpringSimulation(AppMotion.spring, _controller.value, 0.0, 0.0));
  }

  void _handleUpdate(double deltaDx, Object? source) {
    if (_isDismissing) return;
    if (!_inProgress) {
      if (deltaDx <= 0) return;
      _inProgress = true;
      _activeSource = source;
      _accumulatedDx = 0.0;
    }

    final screenWidth = MediaQuery.sizeOf(context).width;
    _accumulatedDx = (_accumulatedDx + deltaDx).clamp(0.0, screenWidth);
    final progress = (_accumulatedDx / screenWidth).clamp(0.0, 1.0);
    _controller.value = progress;
  }

  void _handleEnd(double velocity, Object? source) {
    if (_isDismissing) return;
    if (!_inProgress) return;

    final screenWidth = MediaQuery.sizeOf(context).width;
    final progress = (_accumulatedDx / screenWidth).clamp(0.0, 1.0);
    _inProgress = false;
    _activeSource = null;
    _accumulatedDx = 0.0;

    final shouldCommit = progress >= 0.25 || velocity >= 300;
    if (shouldCommit) {
      _dismiss();
    } else {
      _springToRest();
    }
  }

  void _handleCancel(Object? source) {
    if (_isDismissing) return;
    if (!_inProgress) return;
    if (_activeSource != null && source != null && _activeSource != source) return;

    _inProgress = false;
    _activeSource = null;
    _accumulatedDx = 0.0;
    _springToRest();
  }

  @override
  Widget build(BuildContext context) {
    return _PredictiveBackInherited(
      handler: _handler,
      enabled: widget.enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragUpdate: widget.enabled ? (details) => _handleUpdate(details.delta.dx, _scopeToken) : null,
        onHorizontalDragEnd: widget.enabled ? (details) => _handleEnd(details.primaryVelocity ?? 0, _scopeToken) : null,
        onHorizontalDragCancel: widget.enabled ? () => _handleCancel(_scopeToken) : null,
        child: AnimatedBuilder(
          animation: _controller,
          child: RepaintBoundary(child: widget.child),
          builder: (context, child) {
            final progress = _controller.value.clamp(0.0, 1.0);
            final screenWidth = MediaQuery.sizeOf(context).width;
            final scale = 1.0 - (0.10 * progress);
            final radius = AppRadii.xxl * progress;
            final dx = screenWidth * progress;
            final matrix = progress == 0.0
                ? Matrix4.identity()
                : (Matrix4.translationValues(dx, 0.0, 0.0)..multiply(Matrix4.diagonal3Values(scale, scale, 1.0)));

            return Transform(
              alignment: Alignment.center,
              transform: matrix,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  boxShadow: progress > 0.0
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.16 * (1.0 - progress * 0.3)), // ink:allow transition effect
                            blurRadius: 12,
                            offset: const Offset(-2, 0),
                          ),
                        ]
                      : const [],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(radius),
                  clipBehavior: progress > 0.0 ? Clip.antiAlias : Clip.none,
                  child: child,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PredictiveBackInherited extends InheritedWidget {
  final PredictiveBackHandler handler;
  final bool enabled;

  const _PredictiveBackInherited({required this.handler, required this.enabled, required super.child});

  @override
  bool updateShouldNotify(_PredictiveBackInherited oldWidget) {
    return enabled != oldWidget.enabled || handler != oldWidget.handler;
  }
}
