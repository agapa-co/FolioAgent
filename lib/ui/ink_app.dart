import 'package:folio_agent/ui/ink_theme.dart';
import 'package:material_ui/material_ui.dart';

typedef ShadMaterialThemeBuilder = ThemeData Function(BuildContext context, ThemeData base);

/// Lightweight Ink app wrapper providing a Shad-compatible theme and router API.
class ShadApp extends StatelessWidget {
  const ShadApp({
    super.key,
    this.theme,
    this.darkTheme,
    this.materialThemeBuilder,
    this.themeMode = ThemeMode.system,
    this.title = '',
    this.debugShowCheckedModeBanner = true,
    this.scrollBehavior,
    this.builder,
    this.home,
  }) : routerConfig = null;

  const ShadApp.router({
    super.key,
    this.theme,
    this.darkTheme,
    this.materialThemeBuilder,
    this.themeMode = ThemeMode.system,
    this.title = '',
    this.debugShowCheckedModeBanner = true,
    required RouterConfig<Object> this.routerConfig,
    this.scrollBehavior,
    this.builder,
  }) : home = null;

  final ShadThemeData? theme;
  final ShadThemeData? darkTheme;
  final ShadMaterialThemeBuilder? materialThemeBuilder;
  final ThemeMode themeMode;
  final String title;
  final bool debugShowCheckedModeBanner;
  final RouterConfig<Object>? routerConfig;
  final ScrollBehavior? scrollBehavior;
  final TransitionBuilder? builder;
  final Widget? home;

  static const _fallbackLight = ShadThemeData(
    brightness: Brightness.light,
    radius: BorderRadius.all(Radius.circular(8)),
    colorScheme: ShadColorScheme(
      background: Color(0xFFFFFFFF),
      foreground: Color(0xFF18181B),
      card: Color(0xFFFFFFFF),
      cardForeground: Color(0xFF18181B),
      popover: Color(0xFFFFFFFF),
      popoverForeground: Color(0xFF18181B),
      primary: Color(0xFF18181B),
      primaryForeground: Color(0xFFFFFFFF),
      secondary: Color(0xFFF4F4F5),
      secondaryForeground: Color(0xFF18181B),
      muted: Color(0xFFF4F4F5),
      mutedForeground: Color(0xFF71717A),
      accent: Color(0xFFF4F4F5),
      accentForeground: Color(0xFF18181B),
      destructive: Color(0xFFDC2626),
      destructiveForeground: Color(0xFFFFFFFF),
      border: Color(0xFFE4E4E7),
      input: Color(0xFFE4E4E7),
      ring: Color(0xFF18181B),
      selection: Color(0x3318181B),
    ),
  );

  ShadThemeData _resolveShadTheme(BuildContext context) {
    final platformBrightness = MediaQuery.maybePlatformBrightnessOf(context) ?? Brightness.light;
    final useDark = switch (themeMode) {
      ThemeMode.dark => true,
      ThemeMode.light => false,
      ThemeMode.system => platformBrightness == Brightness.dark,
    };
    final fallback = theme ?? _fallbackLight;
    return useDark ? (darkTheme ?? fallback) : fallback;
  }

  @override
  Widget build(BuildContext context) {
    final effective = _resolveShadTheme(context);

    return ShadAnimatedTheme(
      data: effective,
      child: Builder(
        builder: (shadContext) {
          final liveShad = ShadTheme.of(shadContext);
          final baseMaterial = liveShad.brightness == Brightness.dark
              ? ThemeData.dark(useMaterial3: true)
              : ThemeData.light(useMaterial3: true);
          final materialTheme = materialThemeBuilder?.call(shadContext, baseMaterial) ?? baseMaterial;

          final effectiveScroll = scrollBehavior ?? const MaterialScrollBehavior();

          if (routerConfig != null) {
            return MaterialApp.router(
              title: title,
              debugShowCheckedModeBanner: debugShowCheckedModeBanner,
              theme: materialTheme,
              darkTheme: materialTheme,
              themeMode: themeMode,
              scrollBehavior: effectiveScroll,
              routerConfig: routerConfig,
              builder: builder,
            );
          }

          return MaterialApp(
            title: title,
            debugShowCheckedModeBanner: debugShowCheckedModeBanner,
            theme: materialTheme,
            darkTheme: materialTheme,
            themeMode: themeMode,
            scrollBehavior: effectiveScroll,
            builder: builder,
            home: home,
          );
        },
      ),
    );
  }
}
