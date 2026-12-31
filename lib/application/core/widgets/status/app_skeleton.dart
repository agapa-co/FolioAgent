import 'dart:math' as math;

import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Shared ref-counted pulse clock so every mounted [AppSkeleton] pulses in
/// lockstep off a single [Ticker] instead of spawning N separate controllers.
class _SkeletonPulseClock {
  _SkeletonPulseClock._();

  static final ValueNotifier<double> _opacity = ValueNotifier<double>(1.0);
  static final Animation<double> animation = Animation.fromValueListenable(_opacity);
  static Ticker? _ticker;
  static int _refs = 0;

  static void acquire() {
    _refs++;
    if (_refs == 1 && _ticker == null) {
      final periodMs = AppMotion.pulseCycle.inMilliseconds;
      _ticker = Ticker((elapsed) {
        final phase = (elapsed.inMilliseconds / periodMs) * math.pi;
        final t = 0.5 - 0.5 * math.cos(phase);
        _opacity.value = 1.0 - 0.5 * t;
      })..start();
    }
  }

  static void release() {
    if (_refs <= 0) return;
    _refs--;
    if (_refs == 0) {
      _ticker?.stop();
      _ticker?.dispose();
      _ticker = null;
      _opacity.value = 1.0;
    }
  }
}

/// Pulsing `secondary` skeleton placeholder for loading states. Pulses between 100% and 50% opacity on [AppMotion.pulseCycle] +
/// [AppMotion.symmetric]; renders statically at 100% when
/// `!context.animationsEnabled`.
class AppSkeleton extends StatefulWidget {
  const AppSkeleton({super.key, this.width, this.height, this.borderRadius}) : _isRow = false;

  /// List-row skeleton: 52dp squircle plus two text bars, 72dp high.
  const AppSkeleton.row({super.key}) : width = null, height = null, borderRadius = null, _isRow = true;

  final double? width;
  final double? height;
  final BorderRadiusGeometry? borderRadius;
  final bool _isRow;

  @override
  State<AppSkeleton> createState() => _AppSkeletonState();
}

class _AppSkeletonState extends State<AppSkeleton> {
  bool _acquired = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shouldPulse = context.animationsEnabled && TickerMode.valuesOf(context).enabled;
    if (shouldPulse && !_acquired) {
      _acquired = true;
      _SkeletonPulseClock.acquire();
    } else if (!shouldPulse && _acquired) {
      _acquired = false;
      _SkeletonPulseClock.release();
    }
  }

  @override
  void dispose() {
    if (_acquired) {
      _acquired = false;
      _SkeletonPulseClock.release();
    }
    super.dispose();
  }

  Widget _buildContent(Color fill) {
    if (!widget._isRow) {
      return Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(color: fill, borderRadius: widget.borderRadius ?? BorderRadius.circular(AppRadii.sm)),
      );
    }

    return SizedBox(
      height: 72,
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            ClipRSuperellipse(
              borderRadius: BorderRadius.circular(AppRadii.avatar(52)),
              child: ColoredBox(color: fill, child: const SizedBox(width: 52, height: 52)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FractionallySizedBox(
                    widthFactor: 0.45,
                    child: Container(
                      height: 16,
                      decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(AppRadii.sm)),
                    ),
                  ),
                  const SizedBox(height: 8),
                  FractionallySizedBox(
                    widthFactor: 0.75,
                    child: Container(
                      height: 12,
                      decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(AppRadii.sm)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fill = ShadTheme.of(context).colorScheme.secondary;
    final content = _buildContent(fill);
    if (!_acquired) return content;
    return RepaintBoundary(
      child: FadeTransition(opacity: _SkeletonPulseClock.animation, child: content),
    );
  }
}
