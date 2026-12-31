import 'package:folio_agent/ui/ink_theme.dart';
import 'package:material_ui/material_ui.dart';

enum _ShadButtonVariant { primary, secondary, destructive, outline, ghost, link }

class ShadButton extends StatefulWidget {
  const ShadButton({
    super.key,
    this.child,
    this.leading,
    this.onPressed,
    this.enabled = true,
    this.size,
    this.width,
    this.padding,
    this.backgroundColor,
    this.foregroundColor,
  }) : _variant = _ShadButtonVariant.primary;

  const ShadButton.secondary({
    super.key,
    this.child,
    this.leading,
    this.onPressed,
    this.enabled = true,
    this.size,
    this.width,
    this.padding,
    this.backgroundColor,
    this.foregroundColor,
  }) : _variant = _ShadButtonVariant.secondary;

  const ShadButton.destructive({
    super.key,
    this.child,
    this.leading,
    this.onPressed,
    this.enabled = true,
    this.size,
    this.width,
    this.padding,
    this.backgroundColor,
    this.foregroundColor,
  }) : _variant = _ShadButtonVariant.destructive;

  const ShadButton.outline({
    super.key,
    this.child,
    this.leading,
    this.onPressed,
    this.enabled = true,
    this.size,
    this.width,
    this.padding,
    this.backgroundColor,
    this.foregroundColor,
  }) : _variant = _ShadButtonVariant.outline;

  const ShadButton.ghost({
    super.key,
    this.child,
    this.leading,
    this.onPressed,
    this.enabled = true,
    this.size,
    this.width,
    this.padding,
    this.backgroundColor,
    this.foregroundColor,
  }) : _variant = _ShadButtonVariant.ghost;

  const ShadButton.link({
    super.key,
    this.child,
    this.leading,
    this.onPressed,
    this.enabled = true,
    this.size,
    this.width,
    this.padding,
    this.backgroundColor,
    this.foregroundColor,
  }) : _variant = _ShadButtonVariant.link;

  final Widget? child;
  final Widget? leading;
  final VoidCallback? onPressed;
  final bool enabled;
  final ShadButtonSize? size;
  final double? width;
  final EdgeInsetsGeometry? padding;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final _ShadButtonVariant _variant;

  @override
  State<ShadButton> createState() => _ShadButtonState();
}

class _ShadButtonState extends State<ShadButton> {
  bool _focused = false;
  bool _hovered = false;
  bool _pressed = false;

  ShadButtonTheme _resolveTheme(ShadThemeData theme) => switch (widget._variant) {
    _ShadButtonVariant.primary => theme.primaryButtonTheme,
    _ShadButtonVariant.secondary => theme.secondaryButtonTheme,
    _ShadButtonVariant.destructive => theme.destructiveButtonTheme,
    _ShadButtonVariant.outline => theme.outlineButtonTheme,
    _ShadButtonVariant.ghost => theme.ghostButtonTheme,
    _ShadButtonVariant.link => theme.linkButtonTheme,
  };

  ShadButtonSizeTheme _resolveSizeTheme(ShadThemeData theme) {
    final s = widget.size ?? ShadButtonSize.regular;
    return switch (s) {
      ShadButtonSize.sm =>
        theme.buttonSizesTheme.sm ?? const ShadButtonSizeTheme(height: 40, padding: EdgeInsets.symmetric(horizontal: 16)),
      ShadButtonSize.lg =>
        theme.buttonSizesTheme.lg ?? const ShadButtonSizeTheme(height: 56, padding: EdgeInsets.symmetric(horizontal: 24)),
      ShadButtonSize.regular =>
        theme.buttonSizesTheme.regular ?? const ShadButtonSizeTheme(height: 48, padding: EdgeInsets.symmetric(horizontal: 24)),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final btnTheme = _resolveTheme(theme);
    final sizeTheme = _resolveSizeTheme(theme);
    final interactive = widget.enabled && widget.onPressed != null;

    final baseBg = widget.backgroundColor ?? btnTheme.backgroundColor;
    final fg = widget.foregroundColor ?? btnTheme.foregroundColor ?? theme.colorScheme.foreground;
    final height = sizeTheme.height ?? 48;
    final padding = widget.padding ?? sizeTheme.padding ?? const EdgeInsets.symmetric(horizontal: 24);

    Color? effectiveBg = baseBg;
    if (interactive && (_pressed || _hovered)) {
      final overlay = fg.withValues(alpha: _pressed ? 0.14 : 0.08);
      effectiveBg = baseBg != null ? Color.alphaBlend(overlay, baseBg) : overlay;
    }

    final radius = btnTheme.decoration?.border?.radius ?? BorderRadius.circular(999);
    final borderRadius = radius.resolve(Directionality.of(context));

    final decoration = ShadDecoration(
      color: effectiveBg,
      border: btnTheme.decoration?.border,
      secondaryBorder: btnTheme.decoration?.secondaryBorder,
      secondaryFocusedBorder: ShadBorder.all(width: 2, color: theme.colorScheme.ring, radius: borderRadius),
    );

    final baseStyle = (btnTheme.textStyle ?? Theme.of(context).textTheme.labelLarge ?? const TextStyle()).copyWith(
      color: fg,
      decoration: widget._variant == _ShadButtonVariant.link && _hovered ? TextDecoration.underline : null,
      decorationColor: fg,
    );

    Widget buildRow(bool boundedWidth) {
      final childWidget = widget.child;
      return DefaultTextStyle(
        style: baseStyle,
        child: IconTheme(
          data: IconThemeData(color: fg, size: 20),
          child: Row(
            mainAxisSize: widget.width != null ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (widget.leading != null) ...[widget.leading!, if (childWidget != null) const SizedBox(width: 8)],
              if (childWidget != null)
                (childWidget is Flexible ? childWidget : (boundedWidth ? Flexible(child: childWidget) : childWidget)),
            ],
          ),
        ),
      );
    }

    final explicitWidth = widget.width ?? sizeTheme.width;
    final Widget content = ConstrainedBox(
      constraints: BoxConstraints(minWidth: explicitWidth ?? 48, maxWidth: explicitWidth ?? double.infinity, minHeight: height),
      child: Padding(
        padding: padding,
        child: LayoutBuilder(
          builder: (context, constraints) => Center(
            widthFactor: explicitWidth == null ? 1.0 : null,
            heightFactor: 1.0,
            child: buildRow(explicitWidth != null || constraints.hasBoundedWidth),
          ),
        ),
      ),
    );

    Widget result = InkDecoratedBox(
      decoration: decoration,
      focused: _focused,
      defaultRadius: borderRadius,
      child: ClipRRect(
        borderRadius: borderRadius,
        child: FocusableActionDetector(
          enabled: interactive,
          actions: interactive
              ? <Type, Action<Intent>>{
                  ActivateIntent: CallbackAction<ActivateIntent>(
                    onInvoke: (_) {
                      widget.onPressed?.call();
                      return null;
                    },
                  ),
                  ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
                    onInvoke: (_) {
                      widget.onPressed?.call();
                      return null;
                    },
                  ),
                }
              : const <Type, Action<Intent>>{},
          onShowFocusHighlight: (v) => setState(() => _focused = v),
          onShowHoverHighlight: (v) => setState(() => _hovered = v),
          mouseCursor: interactive ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: interactive ? widget.onPressed : null,
            onTapDown: interactive ? (_) => setState(() => _pressed = true) : null,
            onTapUp: interactive ? (_) => setState(() => _pressed = false) : null,
            onTapCancel: interactive ? () => setState(() => _pressed = false) : null,
            child: content,
          ),
        ),
      ),
    );

    if (!widget.enabled) {
      result = Opacity(opacity: theme.disabledOpacity, child: result);
    }

    return Semantics(button: true, enabled: interactive, child: result);
  }
}
