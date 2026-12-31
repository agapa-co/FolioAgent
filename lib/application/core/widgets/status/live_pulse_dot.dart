import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Compact 8dp live activity dot pulsing on [AppMotion.pulseCycle] +
/// [AppMotion.symmetric] when [active] and [context.animationsEnabled] are true.
class LivePulseDot extends StatefulWidget {
  const LivePulseDot({super.key, required this.active, this.color});

  final bool active;
  final Color? color;

  @override
  State<LivePulseDot> createState() => _LivePulseDotState();
}

class _LivePulseDotState extends State<LivePulseDot> with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(LivePulseDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final shouldPulse = widget.active && context.animationsEnabled && TickerMode.valuesOf(context).enabled;
    if (shouldPulse) {
      _controller ??= AnimationController(vsync: this, duration: AppMotion.pulseCycle);
      if (!_controller!.isAnimating) {
        _controller!.repeat(reverse: true);
      }
    } else {
      _controller?.stop();
      _controller?.value = 1.0;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final fill = widget.color ?? colors.primary;

    final dot = DecoratedBox(
      decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
      child: const SizedBox(width: 8, height: 8),
    );

    final controller = _controller;
    if (controller == null || !widget.active || !context.animationsEnabled) {
      return dot;
    }

    final opacity = Tween<double>(begin: 0.35, end: 1.0).animate(CurvedAnimation(parent: controller, curve: AppMotion.symmetric));
    return RepaintBoundary(
      child: FadeTransition(opacity: opacity, child: dot),
    );
  }
}
