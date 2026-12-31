import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Squircle avatar used across the app.
///
/// Renders a flat tone (picked from [AppColors.avatarTones] by hashing [id])
/// behind 1–2 initials derived from [name]. When [imageUrl] points to a valid
/// http(s) resource the photo is shown instead, falling back to the initials
/// while loading and on any load failure. [icon] replaces the initials for
/// special entities. When [online] is true and [size] is at least 40, a
/// presence dot sits at the bottom-end corner.
class AppAvatar extends StatelessWidget {
  const AppAvatar({super.key, required this.id, required this.name, this.imageUrl, this.size = 48, this.icon, this.online = false});

  /// Stable identity that picks the avatar tone.
  final String id;
  final String name;
  final String? imageUrl;
  final double size;
  final IconData? icon;
  final bool online;

  static ({Color bg, Color fg}) toneFor(String id, Brightness brightness) {
    // FNV-1a: stable across runs and platforms, unlike String.hashCode.
    var hash = 0x811c9dc5;
    for (final unit in id.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
    }
    final tone = AppColors.avatarTones[hash % AppColors.avatarTones.length];
    return brightness == Brightness.dark ? (bg: tone.darkBg, fg: tone.darkFg) : (bg: tone.lightBg, fg: tone.lightFg);
  }

  static String initialsFor(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).toList();
    if (words.isEmpty) return '?';
    return words.map((w) => w[0].toUpperCase()).join();
  }

  @override
  Widget build(BuildContext context) {
    final shad = ShadTheme.of(context);
    final colorScheme = shad.colorScheme;
    final tone = toneFor(id, shad.brightness);
    final textStyle = Theme.of(
      context,
    ).textTheme.titleMedium!.copyWith(color: tone.fg, fontSize: size * 0.38, fontWeight: FontWeight.w600, height: 1);

    final fallback = ColoredBox(
      color: tone.bg,
      child: SizedBox(
        width: size,
        height: size,
        child: Center(
          child: icon != null
              ? Icon(icon, size: size * 0.5, color: tone.fg)
              : Padding(
                  padding: EdgeInsetsDirectional.all(size * 0.1),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(initialsFor(name), maxLines: 1, softWrap: false, style: textStyle),
                  ),
                ),
        ),
      ),
    );

    final url = imageUrl;
    final uri = (url == null || url.isEmpty) ? null : Uri.tryParse(url);
    final hasImage = uri != null && (uri.isScheme('http') || uri.isScheme('https'));

    final Widget clipped = SizedBox(
      width: size,
      height: size,
      child: ClipRSuperellipse(
        borderRadius: BorderRadius.circular(AppRadii.avatar(size)),
        child: hasImage
            ? Image.network(
                url!,
                width: size,
                height: size,
                fit: BoxFit.cover,
                loadingBuilder: (_, child, progress) => progress == null ? child : fallback,
                errorBuilder: (_, _, _) => fallback,
              )
            : fallback,
      ),
    );

    if (size < 40) return clipped;

    final surfaceColor = Material.maybeOf(context)?.color;
    final ringColor = (surfaceColor != null && surfaceColor.a > 0) ? surfaceColor : colorScheme.background;
    final dotInset = (size * 0.05).clamp(0.0, 5.0);

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          clipped,
          PositionedDirectional(
            end: dotInset,
            bottom: dotInset,
            child: IgnorePointer(
              child: _OnlineDot(online: online, dotColor: colorScheme.custom['success'] ?? colorScheme.primary, ringColor: ringColor),
            ),
          ),
        ],
      ),
    );
  }
}

class _OnlineDot extends StatefulWidget {
  const _OnlineDot({required this.online, required this.dotColor, required this.ringColor});

  final bool online;
  final Color dotColor;
  final Color ringColor;

  @override
  State<_OnlineDot> createState() => _OnlineDotState();
}

class _OnlineDotState extends State<_OnlineDot> with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  CurvedAnimation? _curve;

  void _ensureController({required double initialValue}) {
    if (_controller != null) return;
    _controller = AnimationController(vsync: this, duration: AppMotion.fast, value: initialValue);
    _curve = CurvedAnimation(parent: _controller!, curve: AppMotion.pop, reverseCurve: AppMotion.accelerate);
    _controller!.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && mounted) {
        setState(() {});
      }
    });
  }

  @override
  void didUpdateWidget(covariant _OnlineDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.online == oldWidget.online) return;
    if (!context.animationsEnabled) {
      _controller?.value = widget.online ? 1.0 : 0.0;
      setState(() {});
      return;
    }
    _ensureController(initialValue: oldWidget.online ? 1.0 : 0.0);
    if (widget.online) {
      _controller!.forward();
    } else {
      _controller!.reverse();
    }
  }

  @override
  void dispose() {
    _curve?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final visible = widget.online || (controller != null && controller.status != AnimationStatus.dismissed);
    if (!visible) return const SizedBox.shrink();

    final dot = Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        color: widget.dotColor,
        shape: BoxShape.circle,
        border: Border.all(color: widget.ringColor, width: 2),
      ),
    );

    if (controller == null || !context.animationsEnabled) {
      return dot;
    }
    return ScaleTransition(scale: _curve!, child: dot);
  }
}
