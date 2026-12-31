import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

class _DesktopHorizontalScrollBehavior extends MaterialScrollBehavior {
  const _DesktopHorizontalScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.unknown,
  };
}

/// Horizontal scrollable pill strip that works seamlessly on both touch and
/// desktop mouse/trackpad environments:
/// - Supports mouse click-and-drag scrolling (scoped only to this strip).
/// - Translates vertical mouse-wheel scrolling into horizontal movement.
/// - Automatically shows subtle start/end scroll chevron buttons when overflowing.
class HorizontalPillStrip extends StatefulWidget {
  const HorizontalPillStrip({
    super.key,
    required this.children,
    this.padding = const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 4),
    this.spacing = 8,
    this.showScrollButtons = true,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;
  final double spacing;
  final bool showScrollButtons;

  @override
  State<HorizontalPillStrip> createState() => _HorizontalPillStripState();
}

class _HorizontalPillStripState extends State<HorizontalPillStrip> {
  final ScrollController _controller = ScrollController();
  bool _canScrollStart = false;
  bool _canScrollEnd = false;
  bool _updateScheduled = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_scheduleIndicatorUpdate);
    _scheduleIndicatorUpdate();
  }

  @override
  void didUpdateWidget(covariant HorizontalPillStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleIndicatorUpdate();
  }

  @override
  void dispose() {
    _controller.removeListener(_scheduleIndicatorUpdate);
    _controller.dispose();
    super.dispose();
  }

  void _scheduleIndicatorUpdate() {
    if (_updateScheduled || !mounted) return;
    _updateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateScheduled = false;
      _updateScrollIndicators();
    });
  }

  void _updateScrollIndicators() {
    if (!mounted || !_controller.hasClients) return;
    final pos = _controller.position;
    final nextStart = pos.pixels > 1.0;
    final nextEnd = pos.maxScrollExtent - pos.pixels > 1.0;
    if (nextStart != _canScrollStart || nextEnd != _canScrollEnd) {
      setState(() {
        _canScrollStart = nextStart;
        _canScrollEnd = nextEnd;
      });
    }
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!_controller.hasClients) return;
    final pos = _controller.position;
    if (pos.maxScrollExtent <= 0) return;

    // Translate vertical wheel scroll into horizontal scroll when hovering the strip.
    final delta = event.scrollDelta.dx.abs() > 0.01 ? event.scrollDelta.dx : event.scrollDelta.dy;
    if (delta == 0) return;

    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final directionalDelta = (event.scrollDelta.dx.abs() > 0.01 && isRtl) ? -delta : delta;
    final target = (pos.pixels + directionalDelta).clamp(0.0, pos.maxScrollExtent);

    GestureBinding.instance.pointerSignalResolver.register(event, (resolved) {
      if (_controller.hasClients) {
        _controller.jumpTo(target);
      }
    });
  }

  void _scrollBy(double delta) {
    if (!_controller.hasClients) return;
    final pos = _controller.position;
    final target = (pos.pixels + delta).clamp(0.0, pos.maxScrollExtent);
    unawaited(_controller.animateTo(target, duration: AppMotion.fast, curve: AppMotion.standard));
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final isRtl = Directionality.of(context) == TextDirection.rtl;

    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _scheduleIndicatorUpdate();
        return false;
      },
      child: Listener(
        onPointerSignal: _handlePointerSignal,
        child: Row(
          children: [
            if (widget.showScrollButtons && _canScrollStart)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8, end: 4),
                child: _ScrollChevronButton(
                  key: const Key('horizontal_strip_scroll_start'),
                  tooltip: 'Scroll left',
                  icon: isRtl ? Icons.chevron_right_rounded : Icons.chevron_left_rounded,
                  colors: colors,
                  onTap: () => _scrollBy(-220),
                ),
              ),
            Expanded(
              child: ScrollConfiguration(
                behavior: const _DesktopHorizontalScrollBehavior(),
                child: SingleChildScrollView(
                  controller: _controller,
                  scrollDirection: Axis.horizontal,
                  padding: widget.padding,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < widget.children.length; i++) ...[if (i > 0) SizedBox(width: widget.spacing), widget.children[i]],
                    ],
                  ),
                ),
              ),
            ),
            if (widget.showScrollButtons && _canScrollEnd)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 4, end: 8),
                child: _ScrollChevronButton(
                  key: const Key('horizontal_strip_scroll_end'),
                  tooltip: 'Scroll right',
                  icon: isRtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                  colors: colors,
                  onTap: () => _scrollBy(220),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ScrollChevronButton extends StatelessWidget {
  const _ScrollChevronButton({super.key, required this.tooltip, required this.icon, required this.colors, required this.onTap});

  final String tooltip;
  final IconData icon;
  final ShadColorScheme colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          border: Border.all(color: colors.border),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: Padding(
              padding: const EdgeInsetsDirectional.all(4),
              child: Icon(icon, size: AppIconSize.control, color: colors.foreground),
            ),
          ),
        ),
      ),
    );
  }
}
