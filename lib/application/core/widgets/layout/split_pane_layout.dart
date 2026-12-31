import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Responsive, resizable master-detail split-pane container.
///
/// Renders [master] and [detail] side-by-side when [BuildContext.isExpanded]
/// (`>= AppBreakpoints.expanded`) and [detail] is provided; otherwise displays
/// [master] full-width. Separates panes by tone ladder (`background` vs
/// `ground`) with an accessible, RTL-aware drag handle and zero decorative
/// hairline dividers separating adjacent surface tiers.
class SplitPaneLayout extends StatefulWidget {
  const SplitPaneLayout({
    super.key,
    required this.master,
    this.detail,
    this.masterWidth = AppLayout.sidebarWidth,
    this.minMasterWidth = 220,
    this.maxMasterWidth = 640,
    this.minDetailWidth = 320,
    this.resizable = true,
    this.masterBackgroundColor,
    this.detailBackgroundColor,
    this.splitterKey,
    this.onWidthChanged,
  });

  final Widget master;
  final Widget? detail;
  final double masterWidth;
  final double minMasterWidth;
  final double maxMasterWidth;
  final double minDetailWidth;
  final bool resizable;
  final Color? masterBackgroundColor;
  final Color? detailBackgroundColor;
  final Key? splitterKey;
  final ValueChanged<double>? onWidthChanged;

  @override
  State<SplitPaneLayout> createState() => _SplitPaneLayoutState();
}

class _SplitPaneLayoutState extends State<SplitPaneLayout> {
  static const double _seamVisualWidth = 12;
  static const double _handleTouchWidth = 48;
  static const double _keyboardStep = 24;

  late double _currentMasterWidth;
  bool _isDragging = false;
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    _currentMasterWidth = widget.masterWidth;
  }

  @override
  void didUpdateWidget(covariant SplitPaneLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.masterWidth != widget.masterWidth && !_isDragging) {
      _currentMasterWidth = widget.masterWidth;
    }
  }

  double _clampedWidth(double requested, double totalWidth) {
    final handleReserve = widget.resizable ? _seamVisualWidth : 0.0;
    final availableForMaster = math.max(widget.minMasterWidth, totalWidth - handleReserve - widget.minDetailWidth);
    final effectiveMax = math.max(widget.minMasterWidth, math.min(widget.maxMasterWidth, availableForMaster));
    return requested.clamp(widget.minMasterWidth, effectiveMax).toDouble();
  }

  void _applyDelta(double rawDx, double totalWidth, TextDirection direction) {
    final directionalDelta = direction == TextDirection.rtl ? -rawDx : rawDx;
    final next = _clampedWidth(_currentMasterWidth + directionalDelta, totalWidth);
    if ((next - _currentMasterWidth).abs() > 0.25) {
      setState(() => _currentMasterWidth = next);
      widget.onWidthChanged?.call(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!context.isExpanded || widget.detail == null) {
      return widget.master;
    }

    final colors = ShadTheme.of(context).colorScheme;
    final direction = Directionality.of(context);
    final masterBg = widget.masterBackgroundColor ?? colors.background;
    final detailBg = widget.detailBackgroundColor ?? colors.ground;

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        if (!totalWidth.isFinite || totalWidth < widget.minMasterWidth + widget.minDetailWidth) {
          return widget.master;
        }

        final clampedMasterWidth = _clampedWidth(_currentMasterWidth, totalWidth);
        final activeThumbColor = (_isDragging || _isHovered) ? colors.primary : colors.outline;
        final handleStart = math.max(0.0, clampedMasterWidth + (_seamVisualWidth - _handleTouchWidth) / 2);

        return Stack(
          fit: StackFit.expand,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: clampedMasterWidth,
                  child: ColoredBox(color: masterBg, child: widget.master),
                ),
                if (widget.resizable)
                  SizedBox(
                    width: _seamVisualWidth,
                    child: ColoredBox(color: detailBg),
                  ),
                Expanded(
                  child: ColoredBox(color: detailBg, child: widget.detail!),
                ),
              ],
            ),
            if (widget.resizable)
              PositionedDirectional(
                start: handleStart,
                top: 0,
                bottom: 0,
                width: _handleTouchWidth,
                child: Semantics(
                  label: 'Resize split pane',
                  value: '${clampedMasterWidth.round()} dp',
                  hint: 'Drag horizontally or use arrow keys to adjust pane width',
                  increasedValue: '${_clampedWidth(clampedMasterWidth + _keyboardStep, totalWidth).round()} dp',
                  decreasedValue: '${_clampedWidth(clampedMasterWidth - _keyboardStep, totalWidth).round()} dp',
                  onIncrease: () => _applyDelta(_keyboardStep, totalWidth, TextDirection.ltr),
                  onDecrease: () => _applyDelta(-_keyboardStep, totalWidth, TextDirection.ltr),
                  child: Focus(
                    onFocusChange: (focused) => setState(() => _isFocused = focused),
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
                      if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                        _applyDelta(_keyboardStep, totalWidth, direction);
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                        _applyDelta(-_keyboardStep, totalWidth, direction);
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeColumn,
                      onEnter: (_) => setState(() => _isHovered = true),
                      onExit: (_) => setState(() => _isHovered = false),
                      child: GestureDetector(
                        key: widget.splitterKey ?? const Key('split_pane_drag_handle'),
                        behavior: HitTestBehavior.translucent,
                        onHorizontalDragStart: (_) => setState(() => _isDragging = true),
                        onHorizontalDragUpdate: (details) => _applyDelta(details.delta.dx, totalWidth, direction),
                        onHorizontalDragEnd: (_) => setState(() => _isDragging = false),
                        onHorizontalDragCancel: () => setState(() => _isDragging = false),
                        onDoubleTap: () {
                          final reset = _clampedWidth(widget.masterWidth, totalWidth);
                          setState(() => _currentMasterWidth = reset);
                          widget.onWidthChanged?.call(reset);
                        },
                        child: Center(
                          child: Container(
                            width: _isFocused ? 8 : 4,
                            height: _isDragging ? 48 : 32,
                            decoration: BoxDecoration(
                              color: _isFocused ? colors.background : activeThumbColor,
                              borderRadius: BorderRadius.circular(AppRadii.pill),
                              border: _isFocused ? Border.all(color: colors.ring, width: 2) : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
