import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

class ShadColorScheme {
  const ShadColorScheme({
    required this.background,
    required this.foreground,
    required this.card,
    required this.cardForeground,
    required this.popover,
    required this.popoverForeground,
    required this.primary,
    required this.primaryForeground,
    required this.secondary,
    required this.secondaryForeground,
    required this.muted,
    required this.mutedForeground,
    required this.accent,
    required this.accentForeground,
    required this.destructive,
    required this.destructiveForeground,
    required this.border,
    required this.input,
    required this.ring,
    required this.selection,
    this.custom = const {},
  });

  final Color background;
  final Color foreground;
  final Color card;
  final Color cardForeground;
  final Color popover;
  final Color popoverForeground;
  final Color primary;
  final Color primaryForeground;
  final Color secondary;
  final Color secondaryForeground;
  final Color muted;
  final Color mutedForeground;
  final Color accent;
  final Color accentForeground;
  final Color destructive;
  final Color destructiveForeground;
  final Color border;
  final Color input;
  final Color ring;
  final Color selection;
  final Map<String, Color> custom;

  static ShadColorScheme lerp(ShadColorScheme a, ShadColorScheme b, double t) {
    final customKeys = {...a.custom.keys, ...b.custom.keys};
    final lerpedCustom = <String, Color>{};
    for (final k in customKeys) {
      final ca = a.custom[k];
      final cb = b.custom[k];
      if (ca != null && cb != null) {
        lerpedCustom[k] = Color.lerp(ca, cb, t)!;
      } else {
        lerpedCustom[k] = cb ?? ca!;
      }
    }
    return ShadColorScheme(
      background: Color.lerp(a.background, b.background, t)!,
      foreground: Color.lerp(a.foreground, b.foreground, t)!,
      card: Color.lerp(a.card, b.card, t)!,
      cardForeground: Color.lerp(a.cardForeground, b.cardForeground, t)!,
      popover: Color.lerp(a.popover, b.popover, t)!,
      popoverForeground: Color.lerp(a.popoverForeground, b.popoverForeground, t)!,
      primary: Color.lerp(a.primary, b.primary, t)!,
      primaryForeground: Color.lerp(a.primaryForeground, b.primaryForeground, t)!,
      secondary: Color.lerp(a.secondary, b.secondary, t)!,
      secondaryForeground: Color.lerp(a.secondaryForeground, b.secondaryForeground, t)!,
      muted: Color.lerp(a.muted, b.muted, t)!,
      mutedForeground: Color.lerp(a.mutedForeground, b.mutedForeground, t)!,
      accent: Color.lerp(a.accent, b.accent, t)!,
      accentForeground: Color.lerp(a.accentForeground, b.accentForeground, t)!,
      destructive: Color.lerp(a.destructive, b.destructive, t)!,
      destructiveForeground: Color.lerp(a.destructiveForeground, b.destructiveForeground, t)!,
      border: Color.lerp(a.border, b.border, t)!,
      input: Color.lerp(a.input, b.input, t)!,
      ring: Color.lerp(a.ring, b.ring, t)!,
      selection: Color.lerp(a.selection, b.selection, t)!,
      custom: lerpedCustom,
    );
  }
}

class ShadBorder {
  const ShadBorder.all({this.width, this.color, this.radius, this.offset, this.padding});

  final double? width;
  final Color? color;
  final BorderRadiusGeometry? radius;
  final double? offset;
  final EdgeInsetsGeometry? padding;

  static ShadBorder? lerp(ShadBorder? a, ShadBorder? b, double t) {
    if (a == null && b == null) return null;
    return ShadBorder.all(
      width: lerpDouble(a?.width, b?.width, t),
      color: Color.lerp(a?.color, b?.color, t),
      radius: BorderRadiusGeometry.lerp(a?.radius, b?.radius, t),
      offset: lerpDouble(a?.offset, b?.offset, t),
      padding: EdgeInsetsGeometry.lerp(a?.padding, b?.padding, t),
    );
  }
}

class ShadDecoration {
  const ShadDecoration({
    this.color,
    this.border,
    this.secondaryBorder,
    this.secondaryFocusedBorder,
    this.secondaryErrorBorder,
    this.focusedBorder,
    this.errorBorder,
  });

  final Color? color;
  final ShadBorder? border;
  final ShadBorder? secondaryBorder;
  final ShadBorder? secondaryFocusedBorder;
  final ShadBorder? secondaryErrorBorder;
  final ShadBorder? focusedBorder;
  final ShadBorder? errorBorder;

  ShadDecoration mergeWith(ShadDecoration? other) {
    if (other == null) return this;
    return ShadDecoration(
      color: other.color ?? color,
      border: other.border ?? border,
      secondaryBorder: other.secondaryBorder ?? secondaryBorder,
      secondaryFocusedBorder: other.secondaryFocusedBorder ?? secondaryFocusedBorder,
      secondaryErrorBorder: other.secondaryErrorBorder ?? secondaryErrorBorder,
      focusedBorder: other.focusedBorder ?? focusedBorder,
      errorBorder: other.errorBorder ?? errorBorder,
    );
  }

  static ShadDecoration? lerp(ShadDecoration? a, ShadDecoration? b, double t) {
    if (a == null && b == null) return null;
    return ShadDecoration(
      color: Color.lerp(a?.color, b?.color, t),
      border: ShadBorder.lerp(a?.border, b?.border, t),
      secondaryBorder: ShadBorder.lerp(a?.secondaryBorder, b?.secondaryBorder, t),
      secondaryFocusedBorder: ShadBorder.lerp(a?.secondaryFocusedBorder, b?.secondaryFocusedBorder, t),
      secondaryErrorBorder: ShadBorder.lerp(a?.secondaryErrorBorder, b?.secondaryErrorBorder, t),
      focusedBorder: ShadBorder.lerp(a?.focusedBorder, b?.focusedBorder, t),
      errorBorder: ShadBorder.lerp(a?.errorBorder, b?.errorBorder, t),
    );
  }
}

class InkDecoratedBox extends StatelessWidget {
  const InkDecoratedBox({
    super.key,
    required this.decoration,
    this.focused = false,
    this.hasError = false,
    this.defaultRadius = BorderRadius.zero,
    required this.child,
  });

  final ShadDecoration? decoration;
  final bool focused;
  final bool hasError;
  final BorderRadiusGeometry defaultRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = decoration;
    if (d == null) return child;

    final primaryBorder = hasError
        ? (d.errorBorder ?? d.border)
        : focused
        ? (d.focusedBorder ?? d.border)
        : d.border;
    final secondary = hasError
        ? (d.secondaryErrorBorder ?? d.secondaryBorder)
        : focused
        ? (d.secondaryFocusedBorder ?? d.secondaryBorder)
        : d.secondaryBorder;

    final radius = primaryBorder?.radius ?? secondary?.radius ?? defaultRadius;
    final hasPrimaryStroke = (primaryBorder?.width ?? 0) > 0 && primaryBorder?.color != null;
    final hasSecondaryStroke = (secondary?.width ?? 0) > 0 && secondary?.color != null;

    return Container(
      decoration: BoxDecoration(
        color: d.color,
        borderRadius: radius,
        border: hasPrimaryStroke ? Border.all(color: primaryBorder!.color!, width: primaryBorder.width!) : null,
      ),
      foregroundDecoration: hasSecondaryStroke
          ? BoxDecoration(
              borderRadius: secondary!.radius ?? radius,
              border: Border.all(color: secondary.color!, width: secondary.width!),
            )
          : const BoxDecoration(),
      child: child,
    );
  }
}

class ShadTextTheme {
  const ShadTextTheme({this.family, this.fontFamilyFallback});

  final String? family;
  final List<String>? fontFamilyFallback;

  ShadTextTheme apply({List<String>? fontFamilyFallback}) =>
      ShadTextTheme(family: family, fontFamilyFallback: fontFamilyFallback ?? this.fontFamilyFallback);
}

enum ShadButtonSize { regular, sm, lg }

class ShadButtonSizeTheme {
  const ShadButtonSizeTheme({this.height, this.padding, this.width});

  final double? height;
  final EdgeInsetsGeometry? padding;
  final double? width;

  static ShadButtonSizeTheme lerp(ShadButtonSizeTheme a, ShadButtonSizeTheme b, double t) => ShadButtonSizeTheme(
    height: lerpDouble(a.height, b.height, t),
    padding: EdgeInsetsGeometry.lerp(a.padding, b.padding, t),
    width: lerpDouble(a.width, b.width, t),
  );
}

class ShadButtonSizesTheme {
  const ShadButtonSizesTheme({this.regular, this.sm, this.lg});

  final ShadButtonSizeTheme? regular;
  final ShadButtonSizeTheme? sm;
  final ShadButtonSizeTheme? lg;

  static ShadButtonSizesTheme lerp(ShadButtonSizesTheme a, ShadButtonSizesTheme b, double t) => ShadButtonSizesTheme(
    regular: a.regular != null && b.regular != null ? ShadButtonSizeTheme.lerp(a.regular!, b.regular!, t) : (b.regular ?? a.regular),
    sm: a.sm != null && b.sm != null ? ShadButtonSizeTheme.lerp(a.sm!, b.sm!, t) : (b.sm ?? a.sm),
    lg: a.lg != null && b.lg != null ? ShadButtonSizeTheme.lerp(a.lg!, b.lg!, t) : (b.lg ?? a.lg),
  );
}

class ShadButtonTheme {
  const ShadButtonTheme({
    this.backgroundColor,
    this.foregroundColor,
    this.hoverBackgroundColor,
    this.hoverForegroundColor,
    this.textStyle,
    this.decoration,
  });

  final Color? backgroundColor;
  final Color? foregroundColor;
  final Color? hoverBackgroundColor;
  final Color? hoverForegroundColor;
  final TextStyle? textStyle;
  final ShadDecoration? decoration;

  static ShadButtonTheme lerp(ShadButtonTheme a, ShadButtonTheme b, double t) => ShadButtonTheme(
    backgroundColor: Color.lerp(a.backgroundColor, b.backgroundColor, t),
    foregroundColor: Color.lerp(a.foregroundColor, b.foregroundColor, t),
    hoverBackgroundColor: Color.lerp(a.hoverBackgroundColor, b.hoverBackgroundColor, t),
    hoverForegroundColor: Color.lerp(a.hoverForegroundColor, b.hoverForegroundColor, t),
    textStyle: TextStyle.lerp(a.textStyle, b.textStyle, t),
    decoration: ShadDecoration.lerp(a.decoration, b.decoration, t),
  );
}

class ShadInputTheme {
  const ShadInputTheme({this.style, this.placeholderStyle, this.padding, this.constraints, this.decoration});

  final TextStyle? style;
  final TextStyle? placeholderStyle;
  final EdgeInsetsGeometry? padding;
  final BoxConstraints? constraints;
  final ShadDecoration? decoration;

  static ShadInputTheme lerp(ShadInputTheme a, ShadInputTheme b, double t) => ShadInputTheme(
    style: TextStyle.lerp(a.style, b.style, t),
    placeholderStyle: TextStyle.lerp(a.placeholderStyle, b.placeholderStyle, t),
    padding: EdgeInsetsGeometry.lerp(a.padding, b.padding, t),
    constraints: BoxConstraints.lerp(a.constraints, b.constraints, t),
    decoration: ShadDecoration.lerp(a.decoration, b.decoration, t),
  );
}

class ShadSwitchTheme {
  const ShadSwitchTheme({this.thumbColor, this.uncheckedTrackColor, this.checkedTrackColor});

  final Color? thumbColor;
  final Color? uncheckedTrackColor;
  final Color? checkedTrackColor;

  static ShadSwitchTheme lerp(ShadSwitchTheme a, ShadSwitchTheme b, double t) => ShadSwitchTheme(
    thumbColor: Color.lerp(a.thumbColor, b.thumbColor, t),
    uncheckedTrackColor: Color.lerp(a.uncheckedTrackColor, b.uncheckedTrackColor, t),
    checkedTrackColor: Color.lerp(a.checkedTrackColor, b.checkedTrackColor, t),
  );
}

class ShadCheckboxTheme {
  const ShadCheckboxTheme({this.color, this.uncheckedColor, this.decoration});

  final Color? color;
  final Color? uncheckedColor;
  final ShadDecoration? decoration;

  static ShadCheckboxTheme lerp(ShadCheckboxTheme a, ShadCheckboxTheme b, double t) => ShadCheckboxTheme(
    color: Color.lerp(a.color, b.color, t),
    uncheckedColor: Color.lerp(a.uncheckedColor, b.uncheckedColor, t),
    decoration: ShadDecoration.lerp(a.decoration, b.decoration, t),
  );
}

class ShadRadioTheme {
  const ShadRadioTheme({this.color, this.decoration});

  final Color? color;
  final ShadDecoration? decoration;

  static ShadRadioTheme lerp(ShadRadioTheme a, ShadRadioTheme b, double t) =>
      ShadRadioTheme(color: Color.lerp(a.color, b.color, t), decoration: ShadDecoration.lerp(a.decoration, b.decoration, t));
}

class ShadTabsTheme {
  const ShadTabsTheme({this.tabSelectedBackgroundColor, this.tabSelectedForegroundColor, this.tabForegroundColor});

  final Color? tabSelectedBackgroundColor;
  final Color? tabSelectedForegroundColor;
  final Color? tabForegroundColor;

  static ShadTabsTheme lerp(ShadTabsTheme a, ShadTabsTheme b, double t) => ShadTabsTheme(
    tabSelectedBackgroundColor: Color.lerp(a.tabSelectedBackgroundColor, b.tabSelectedBackgroundColor, t),
    tabSelectedForegroundColor: Color.lerp(a.tabSelectedForegroundColor, b.tabSelectedForegroundColor, t),
    tabForegroundColor: Color.lerp(a.tabForegroundColor, b.tabForegroundColor, t),
  );
}

class ShadOptionTheme {
  const ShadOptionTheme({this.textStyle, this.selectedTextStyle, this.hoveredBackgroundColor});

  final TextStyle? textStyle;
  final TextStyle? selectedTextStyle;
  final Color? hoveredBackgroundColor;

  static ShadOptionTheme lerp(ShadOptionTheme a, ShadOptionTheme b, double t) => ShadOptionTheme(
    textStyle: TextStyle.lerp(a.textStyle, b.textStyle, t),
    selectedTextStyle: TextStyle.lerp(a.selectedTextStyle, b.selectedTextStyle, t),
    hoveredBackgroundColor: Color.lerp(a.hoveredBackgroundColor, b.hoveredBackgroundColor, t),
  );
}

class ShadThemeData {
  const ShadThemeData({
    required this.brightness,
    required this.colorScheme,
    required this.radius,
    this.disabledOpacity = 0.4,
    this.textTheme = const ShadTextTheme(),
    this.primaryButtonTheme = const ShadButtonTheme(),
    this.secondaryButtonTheme = const ShadButtonTheme(),
    this.destructiveButtonTheme = const ShadButtonTheme(),
    this.outlineButtonTheme = const ShadButtonTheme(),
    this.ghostButtonTheme = const ShadButtonTheme(),
    this.linkButtonTheme = const ShadButtonTheme(),
    this.buttonSizesTheme = const ShadButtonSizesTheme(),
    this.inputTheme = const ShadInputTheme(),
    this.switchTheme = const ShadSwitchTheme(),
    this.checkboxTheme = const ShadCheckboxTheme(),
    this.radioTheme = const ShadRadioTheme(),
    this.tabsTheme = const ShadTabsTheme(),
    this.optionTheme = const ShadOptionTheme(),
  });

  final Brightness brightness;
  final ShadColorScheme colorScheme;
  final BorderRadius radius;
  final double disabledOpacity;
  final ShadTextTheme textTheme;
  final ShadButtonTheme primaryButtonTheme;
  final ShadButtonTheme secondaryButtonTheme;
  final ShadButtonTheme destructiveButtonTheme;
  final ShadButtonTheme outlineButtonTheme;
  final ShadButtonTheme ghostButtonTheme;
  final ShadButtonTheme linkButtonTheme;
  final ShadButtonSizesTheme buttonSizesTheme;
  final ShadInputTheme inputTheme;
  final ShadSwitchTheme switchTheme;
  final ShadCheckboxTheme checkboxTheme;
  final ShadRadioTheme radioTheme;
  final ShadTabsTheme tabsTheme;
  final ShadOptionTheme optionTheme;

  static ShadThemeData lerp(ShadThemeData a, ShadThemeData b, double t) {
    return ShadThemeData(
      brightness: t < 0.5 ? a.brightness : b.brightness,
      colorScheme: ShadColorScheme.lerp(a.colorScheme, b.colorScheme, t),
      radius: BorderRadius.lerp(a.radius, b.radius, t)!,
      disabledOpacity: lerpDouble(a.disabledOpacity, b.disabledOpacity, t) ?? b.disabledOpacity,
      textTheme: t < 0.5 ? a.textTheme : b.textTheme,
      primaryButtonTheme: ShadButtonTheme.lerp(a.primaryButtonTheme, b.primaryButtonTheme, t),
      secondaryButtonTheme: ShadButtonTheme.lerp(a.secondaryButtonTheme, b.secondaryButtonTheme, t),
      destructiveButtonTheme: ShadButtonTheme.lerp(a.destructiveButtonTheme, b.destructiveButtonTheme, t),
      outlineButtonTheme: ShadButtonTheme.lerp(a.outlineButtonTheme, b.outlineButtonTheme, t),
      ghostButtonTheme: ShadButtonTheme.lerp(a.ghostButtonTheme, b.ghostButtonTheme, t),
      linkButtonTheme: ShadButtonTheme.lerp(a.linkButtonTheme, b.linkButtonTheme, t),
      buttonSizesTheme: ShadButtonSizesTheme.lerp(a.buttonSizesTheme, b.buttonSizesTheme, t),
      inputTheme: ShadInputTheme.lerp(a.inputTheme, b.inputTheme, t),
      switchTheme: ShadSwitchTheme.lerp(a.switchTheme, b.switchTheme, t),
      checkboxTheme: ShadCheckboxTheme.lerp(a.checkboxTheme, b.checkboxTheme, t),
      radioTheme: ShadRadioTheme.lerp(a.radioTheme, b.radioTheme, t),
      tabsTheme: ShadTabsTheme.lerp(a.tabsTheme, b.tabsTheme, t),
      optionTheme: ShadOptionTheme.lerp(a.optionTheme, b.optionTheme, t),
    );
  }
}

class ShadTheme extends InheritedWidget {
  const ShadTheme({super.key, required this.data, required super.child});

  final ShadThemeData data;

  static ShadThemeData of(BuildContext context) {
    final inherited = context.dependOnInheritedWidgetOfExactType<ShadTheme>();
    assert(inherited != null, 'No ShadTheme found in context');
    return inherited!.data;
  }

  @override
  bool updateShouldNotify(ShadTheme oldWidget) => data != oldWidget.data;
}

class _ShadThemeDataTween extends Tween<ShadThemeData> {
  _ShadThemeDataTween({super.begin});

  @override
  ShadThemeData lerp(double t) => ShadThemeData.lerp(begin!, end!, t);
}

class ShadAnimatedTheme extends ImplicitlyAnimatedWidget {
  const ShadAnimatedTheme({
    super.key,
    required this.data,
    super.duration = const Duration(milliseconds: 200),
    super.curve = Curves.linear,
    required this.child,
  });

  final ShadThemeData data;
  final Widget child;

  @override
  AnimatedWidgetBaseState<ShadAnimatedTheme> createState() => _ShadAnimatedThemeState();
}

class _ShadAnimatedThemeState extends AnimatedWidgetBaseState<ShadAnimatedTheme> {
  _ShadThemeDataTween? _data;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    _data = visitor(_data, widget.data, (dynamic value) => _ShadThemeDataTween(begin: value as ShadThemeData)) as _ShadThemeDataTween?;
  }

  @override
  Widget build(BuildContext context) {
    return ShadTheme(data: _data!.evaluate(animation), child: widget.child);
  }
}
