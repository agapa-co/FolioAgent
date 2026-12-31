import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/theme.dart';

/// Wraps [child] with a light press-down scale on tap. No-op when
/// animations are disabled (see `AnimationAwareContext` in `theme.dart`).
class TapScale extends StatefulWidget {
  const TapScale({super.key, required this.child, this.onTap, this.onLongPress, this.scale = 0.96});

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;

  @override
  State<TapScale> createState() => _TapScaleState();
}

class _TapScaleState extends State<TapScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = context.animationsEnabled;
    return GestureDetector(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onTapDown: enabled ? (_) => _setPressed(true) : null,
      onTapUp: enabled ? (_) => _setPressed(false) : null,
      onTapCancel: enabled ? () => _setPressed(false) : null,
      child: AnimatedScale(
        scale: enabled && _pressed ? widget.scale : 1.0,
        duration: enabled ? AppMotion.fast : Duration.zero,
        curve: AppMotion.standard,
        child: widget.child,
      ),
    );
  }
}
