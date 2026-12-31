import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:folio_agent/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// One top-level destination inside [Dock].
class DockDestination {
  const DockDestination({required this.icon, required this.selectedIcon, required this.label, this.showDot = false});

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool showDot;
}

/// Optional circular primary action floating beside [Dock] (e.g. compose).
class DockAction {
  const DockAction({required this.icon, required this.tooltip, required this.onPressed});

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
}

/// Opaque floating bottom navigation pill with a spring-driven ink capsule and
/// an optional companion FAB.
class Dock extends StatefulWidget {
  const Dock({super.key, required this.destinations, required this.selectedIndex, required this.onSelected, this.action});

  /// Pill height.
  static const double height = 56;

  /// Vertical gap between the Dock and the bottom system inset.
  static const double bottomMargin = 12;

  /// Bottom list padding so scrolling content clears the Dock plus 16dp.
  static double listBottomPadding(BuildContext context) => height + bottomMargin + 16 + MediaQuery.paddingOf(context).bottom;

  final List<DockDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final DockAction? action;

  @override
  State<Dock> createState() => _DockState();
}

class _DockState extends State<Dock> with TickerProviderStateMixin {
  static const double _itemSize = 48;
  static const double _pillPadding = 4;
  static const double _capsuleHorizontalPadding = 16;
  static const double _labelGap = 8;
  static const double _actionGap = 8;
  static const double _screenMarginTotal = 32;

  late final AnimationController _selectController = AnimationController.unbounded(vsync: this, value: 1);
  late final AnimationController _actionController = AnimationController.unbounded(vsync: this, value: widget.action != null ? 1 : 0);
  late final Animation<double> _clampedActionOpacity = _ClampedDoubleAnimation(_actionController);

  DockAction? _displayedAction;
  List<double>? _fromWidths;
  double _fromCapsuleStart = 0;
  double _fromCapsuleWidth = _itemSize;

  List<double>? _lastRenderedWidths;
  double _lastRenderedCapsuleStart = 0;
  double _lastRenderedCapsuleWidth = _itemSize;
  bool? _lastShowLabel;

  String? _cachedLabel;
  TextStyle? _cachedLabelStyle;
  TextScaler? _cachedScaler;
  TextDirection? _cachedDirection;
  double _cachedLabelWidth = 0;

  @override
  void initState() {
    super.initState();
    _displayedAction = widget.action;
  }

  @override
  void didUpdateWidget(covariant Dock oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.action != null) {
      _displayedAction = widget.action;
    }

    final animationsEnabled = context.animationsEnabled;

    if (widget.destinations.length != oldWidget.destinations.length) {
      _fromWidths = null;
      _selectController.value = 1;
    } else if (widget.selectedIndex != oldWidget.selectedIndex) {
      if (animationsEnabled && _lastRenderedWidths != null) {
        _fromWidths = List<double>.of(_lastRenderedWidths!);
        _fromCapsuleStart = _lastRenderedCapsuleStart;
        _fromCapsuleWidth = _lastRenderedCapsuleWidth;
        _selectController.animateWith(SpringSimulation(AppMotion.spring, 0, 1, 0));
      } else {
        _fromWidths = null;
        _selectController.value = 1;
      }
    }

    final hadAction = oldWidget.action != null;
    final hasAction = widget.action != null;
    if (hasAction != hadAction) {
      final target = hasAction ? 1.0 : 0.0;
      if (animationsEnabled) {
        _actionController.animateWith(SpringSimulation(AppMotion.spring, _actionController.value, target, 0));
      } else {
        _actionController.value = target;
      }
    }
  }

  @override
  void dispose() {
    _selectController.dispose();
    _actionController.dispose();
    super.dispose();
  }

  double _measureLabelWidth(String label, TextStyle style, TextScaler scaler, TextDirection direction) {
    if (_cachedLabel == label && _cachedLabelStyle == style && _cachedScaler == scaler && _cachedDirection == direction) {
      return _cachedLabelWidth;
    }
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      maxLines: 1,
      textDirection: direction,
      textScaler: scaler,
    )..layout();
    _cachedLabel = label;
    _cachedLabelStyle = style;
    _cachedScaler = scaler;
    _cachedDirection = direction;
    return _cachedLabelWidth = painter.width.ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final direction = Directionality.of(context);
    final animationsEnabled = context.animationsEnabled;
    final clampedScaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final labelStyle = textTheme.labelLarge!.copyWith(leadingDistribution: TextLeadingDistribution.even);

    return LayoutBuilder(
      builder: (context, constraints) {
        final selectedIndex = widget.selectedIndex.clamp(0, widget.destinations.length - 1);
        final selectedLabel = widget.destinations[selectedIndex].label;
        final labelWidth = _measureLabelWidth(selectedLabel, labelStyle, clampedScaler, direction);
        final selectedWidthWithLabel = math.max(_itemSize, _capsuleHorizontalPadding * 2 + AppIconSize.standard + _labelGap + labelWidth);

        final widthsWithLabel = [
          for (var i = 0; i < widget.destinations.length; i++) i == selectedIndex ? selectedWidthWithLabel : _itemSize,
        ];
        final pillWidthWithLabel = _pillPadding * 2 + widthsWithLabel.fold<double>(0, (sum, w) => sum + w);
        return AnimatedBuilder(
          animation: Listenable.merge([_selectController, _actionController]),
          builder: (context, _) {
            final actionT = animationsEnabled ? _actionController.value.clamp(0.0, 1.0) : (widget.action != null ? 1.0 : 0.0);
            final actionWidth = (actionT > 0.001 && _displayedAction != null) ? (_actionGap + Dock.height) * actionT : 0.0;
            final effectiveActionReserve = math.max(widget.action != null ? _actionGap + Dock.height : 0.0, actionWidth);
            final clusterWidthWithLabel = pillWidthWithLabel + effectiveActionReserve;
            final showLabel = clusterWidthWithLabel <= constraints.maxWidth - _screenMarginTotal;

            if (_lastShowLabel != null && _lastShowLabel != showLabel) {
              _fromWidths = null;
            }
            _lastShowLabel = showLabel;

            final targetWidths = showLabel ? widthsWithLabel : List<double>.filled(widget.destinations.length, _itemSize);
            var targetCapsuleStart = 0.0;
            for (var i = 0; i < selectedIndex; i++) {
              targetCapsuleStart += targetWidths[i];
            }
            final targetCapsuleWidth = targetWidths[selectedIndex];

            final useSpring = animationsEnabled && _fromWidths != null && _fromWidths!.length == targetWidths.length;
            final rawT = useSpring ? _selectController.value : 1.0;
            final clampedT = rawT.clamp(0.0, 1.0);

            final currentWidths = useSpring
                ? [for (var i = 0; i < targetWidths.length; i++) lerpDouble(_fromWidths![i], targetWidths[i], clampedT)!]
                : targetWidths;
            final totalItemsWidth = currentWidths.fold<double>(0, (sum, w) => sum + w);

            final rawCapsuleWidth = useSpring ? lerpDouble(_fromCapsuleWidth, targetCapsuleWidth, clampedT)! : targetCapsuleWidth;
            final capsuleWidth = rawCapsuleWidth.clamp(_itemSize, math.max(_itemSize, totalItemsWidth)).toDouble();
            final maxStart = math.max(0.0, totalItemsWidth - capsuleWidth);
            final rawCapsuleStart = useSpring ? lerpDouble(_fromCapsuleStart, targetCapsuleStart, rawT)! : targetCapsuleStart;
            final capsuleStart = rawCapsuleStart.clamp(0.0, maxStart).toDouble();

            _lastRenderedWidths = currentWidths;
            _lastRenderedCapsuleStart = capsuleStart;
            _lastRenderedCapsuleWidth = capsuleWidth;

            final pillRadius = BorderRadius.circular(AppRadii.pill);

            final pill = RepaintBoundary(
              child: DecoratedBox(
                decoration: AppShadows.floatingDecoration(context, borderRadius: pillRadius),
                child: Padding(
                  padding: const EdgeInsetsDirectional.all(_pillPadding),
                  child: SizedBox(
                    height: _itemSize,
                    width: totalItemsWidth,
                    child: Stack(
                      children: [
                        PositionedDirectional(
                          start: capsuleStart,
                          top: 0,
                          bottom: 0,
                          width: capsuleWidth,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: colorScheme.primary, borderRadius: pillRadius),
                            ),
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < widget.destinations.length; i++)
                              _DockItem(
                                destination: widget.destinations[i],
                                selected: i == selectedIndex,
                                showLabel: showLabel && i == selectedIndex,
                                width: currentWidths[i],
                                targetWidth: targetWidths[i],
                                labelStyle: labelStyle,
                                onTap: () => widget.onSelected(i),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );

            return MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: Center(
                heightFactor: 1,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    pill,
                    if (actionT > 0.001 && _displayedAction != null)
                      SizedBox(
                        width: (_actionGap + Dock.height) * actionT,
                        height: Dock.height,
                        child: Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Transform.scale(
                            scale: actionT,
                            child: FadeTransition(
                              opacity: animationsEnabled
                                  ? _clampedActionOpacity
                                  : (widget.action != null ? kAlwaysCompleteAnimation : kAlwaysDismissedAnimation),
                              child: _DockActionButton(action: _displayedAction!),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _DockItem extends StatefulWidget {
  const _DockItem({
    required this.destination,
    required this.selected,
    required this.showLabel,
    required this.width,
    required this.targetWidth,
    required this.labelStyle,
    required this.onTap,
  });

  final DockDestination destination;
  final bool selected;
  final bool showLabel;
  final double width;
  final double targetWidth;
  final TextStyle labelStyle;
  final VoidCallback onTap;

  @override
  State<_DockItem> createState() => _DockItemState();
}

class _DockItemState extends State<_DockItem> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ShadTheme.of(context).colorScheme;
    final foreground = widget.selected ? colorScheme.primaryForeground : colorScheme.mutedForeground;

    Widget icon = Icon(
      widget.selected ? widget.destination.selectedIcon : widget.destination.icon,
      size: AppIconSize.standard,
      color: foreground,
    );
    if (widget.destination.showDot) {
      icon = Stack(
        clipBehavior: Clip.none,
        children: [
          icon,
          PositionedDirectional(
            top: -2,
            end: -2,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: widget.selected ? colorScheme.primaryForeground : colorScheme.primary,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ],
      );
    }

    final semanticLabel = widget.destination.showDot ? '${widget.destination.label}, has updates' : widget.destination.label;

    return Semantics(
      button: true,
      selected: widget.selected,
      excludeSemantics: true,
      label: semanticLabel,
      child: Tooltip(
        message: widget.destination.label,
        excludeFromSemantics: true,
        child: SizedBox(
          width: widget.width,
          height: 48,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: _focused
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    border: Border.all(color: widget.selected ? colorScheme.primaryForeground : colorScheme.ring, width: 2),
                  )
                : const BoxDecoration(),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                onTap: widget.onTap,
                onFocusChange: (f) {
                  if (mounted) setState(() => _focused = f);
                },
                child: ClipRect(
                  child: OverflowBox(
                    minWidth: 0,
                    maxWidth: widget.targetWidth,
                    child: widget.showLabel
                        ? Padding(
                            padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                icon,
                                const SizedBox(width: 8),
                                Text(
                                  widget.destination.label,
                                  maxLines: 1,
                                  softWrap: false,
                                  style: widget.labelStyle.copyWith(color: foreground),
                                ),
                              ],
                            ),
                          )
                        : Center(child: icon),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ClampedDoubleAnimation extends Animation<double> with AnimationWithParentMixin<double> {
  _ClampedDoubleAnimation(this.parent);

  @override
  final Animation<double> parent;

  @override
  double get value => parent.value.clamp(0.0, 1.0);
}

class _DockActionButton extends StatefulWidget {
  const _DockActionButton({required this.action});

  final DockAction action;

  @override
  State<_DockActionButton> createState() => _DockActionButtonState();
}

class _DockActionButtonState extends State<_DockActionButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ShadTheme.of(context).colorScheme;
    final pillRadius = BorderRadius.circular(AppRadii.pill);

    return Semantics(
      button: true,
      excludeSemantics: true,
      label: widget.action.tooltip,
      child: Tooltip(
        message: widget.action.tooltip,
        excludeFromSemantics: true,
        child: SizedBox(
          width: Dock.height,
          height: Dock.height,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: _focused
                ? BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: colorScheme.primaryForeground, width: 2),
                  )
                : const BoxDecoration(),
            child: DecoratedBox(
              decoration: AppShadows.floatingDecoration(context, borderRadius: pillRadius, color: colorScheme.primary),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: widget.action.onPressed,
                  onFocusChange: (f) {
                    if (mounted) setState(() => _focused = f);
                  },
                  child: Center(
                    child: Icon(widget.action.icon, size: AppIconSize.standard, color: colorScheme.primaryForeground),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
