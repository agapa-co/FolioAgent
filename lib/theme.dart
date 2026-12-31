// Required on Flutter >=3.44, where CupertinoPageTransitionsBuilder moved from
// material.dart to cupertino.dart.
// ignore: unnecessary_import
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Curated WCAG-AA-verified accent presets.
///
/// Switching accents updates only `primary`, `primaryForeground`, `ring`, and
/// `selection` (`primary` at 20%), keeping the neutral surface ladder untouched.
enum AppAccentColor {
  ink(
    id: 'ink',
    label: 'Ink',
    lightPrimary: Color(0xFF18181B),
    lightForeground: Color(0xFFFFFFFF),
    darkPrimary: Color(0xFFEDEDF0),
    darkForeground: Color(0xFF121214),
  ),
  cobalt(
    id: 'cobalt',
    label: 'Cobalt',
    lightPrimary: Color(0xFF1D4ED8),
    lightForeground: Color(0xFFFFFFFF),
    darkPrimary: Color(0xFF7CB3FF),
    darkForeground: Color(0xFF0E172A),
  ),
  lagoon(
    id: 'lagoon',
    label: 'Lagoon',
    lightPrimary: Color(0xFF0E6B74),
    lightForeground: Color(0xFFFFFFFF),
    darkPrimary: Color(0xFF5CD6DF),
    darkForeground: Color(0xFF0A1B1D),
  ),
  pine(
    id: 'pine',
    label: 'Pine',
    lightPrimary: Color(0xFF116B4E),
    lightForeground: Color(0xFFFFFFFF),
    darkPrimary: Color(0xFF55D6AD),
    darkForeground: Color(0xFF071F17),
  ),
  iris(
    id: 'iris',
    label: 'Iris',
    lightPrimary: Color(0xFF5B46C6),
    lightForeground: Color(0xFFFFFFFF),
    darkPrimary: Color(0xFFB8A9FF),
    darkForeground: Color(0xFF16112B),
  ),
  plum(
    id: 'plum',
    label: 'Plum',
    lightPrimary: Color(0xFFA1286A),
    lightForeground: Color(0xFFFFFFFF),
    darkPrimary: Color(0xFFF396C7),
    darkForeground: Color(0xFF260B1A),
  ),
  clay(
    id: 'clay',
    label: 'Clay',
    lightPrimary: Color(0xFFB44323),
    lightForeground: Color(0xFFFFFFFF),
    darkPrimary: Color(0xFFF59C80),
    darkForeground: Color(0xFF260E07),
  ),
  ochre(
    id: 'ochre',
    label: 'Ochre',
    lightPrimary: Color(0xFF92560A),
    lightForeground: Color(0xFFFFFFFF),
    darkPrimary: Color(0xFFF2B857),
    darkForeground: Color(0xFF1F1304),
  );

  const AppAccentColor({
    required this.id,
    required this.label,
    required this.lightPrimary,
    required this.lightForeground,
    required this.darkPrimary,
    required this.darkForeground,
  });

  final String id;
  final String label;
  final Color lightPrimary;
  final Color lightForeground;
  final Color darkPrimary;
  final Color darkForeground;

  Color primaryFor(Brightness brightness) => brightness == Brightness.dark ? darkPrimary : lightPrimary;
  Color foregroundFor(Brightness brightness) => brightness == Brightness.dark ? darkForeground : lightForeground;

  static AppAccentColor fromId(String? raw) {
    for (final value in values) {
      if (value.id == raw) return value;
    }
    return AppAccentColor.ink;
  }
}

class AppColors {
  AppColors._();

  /// Flat avatar tones, clay … plum: a pale ground
  /// with a deep glyph in light, the inverse in dark.
  static const List<({Color lightBg, Color lightFg, Color darkBg, Color darkFg})> avatarTones = [
    (lightBg: Color(0xFFFBD9D0), lightFg: Color(0xFF663124), darkBg: Color(0xFF4A2D25), darkFg: Color(0xFFFCCABD)), // clay
    (lightBg: Color(0xFFF1DEC5), lightFg: Color(0xFF5B3B00), darkBg: Color(0xFF43321A), darkFg: Color(0xFFEFD3AC)), // sand
    (lightBg: Color(0xFFDBE6CA), lightFg: Color(0xFF394914), darkBg: Color(0xFF30391F), darkFg: Color(0xFFCEDFB4)), // moss
    (lightBg: Color(0xFFCAEADB), lightFg: Color(0xFF004F38), darkBg: Color(0xFF1D3D30), darkFg: Color(0xFFB3E5CE)), // pine
    (lightBg: Color(0xFFC4EAEE), lightFg: Color(0xFF004C53), darkBg: Color(0xFF143C40), darkFg: Color(0xFFA9E4EA)), // lagoon
    (lightBg: Color(0xFFCEE4FC), lightFg: Color(0xFF1D456B), darkBg: Color(0xFF23374C), darkFg: Color(0xFFBADBFE)), // steel
    (lightBg: Color(0xFFE0DDFB), lightFg: Color(0xFF423A6A), darkBg: Color(0xFF35314B), darkFg: Color(0xFFD6D2FD)), // iris
    (lightBg: Color(0xFFF5D8EA), lightFg: Color(0xFF5E3050), darkBg: Color(0xFF452C3D), darkFg: Color(0xFFF4C9E4)), // plum
  ];
}

/// Corner-radius tokens for the Ink Design System.
class AppRadii {
  AppRadii._();

  /// Inner corners of a segmented group or compact control.
  static const double xs = 6;

  /// Small insets: compact thumbnails, code blocks, tooltips.
  static const double sm = 8;

  /// Nested containers, media thumbnails, highlighted menu rows.
  static const double md = 12;

  /// Inputs, toasts, banners, selected list rows.
  static const double lg = 16;

  /// Cards, settings groups (outer), menus, panels.
  static const double xl = 20;

  /// Dialogs, sheets (top corners), route corners during predictive back.
  static const double xxl = 28;

  /// Buttons, chips, badges, Dock, FAB, search fields.
  static const double pill = 999;

  /// Squircle avatar radius: 36% of the avatar's size.
  static double avatar(double size) => size * 0.36;
}

/// Elevation shadows for the Ink Design System. Only floating and overlay layers cast a
/// shadow, and only in light; dark draws a 1dp `border` outline instead.
class AppShadows {
  AppShadows._();

  /// Dock, FAB, toast, floating action controls.
  static const List<BoxShadow> floating = [
    BoxShadow(color: Color.fromRGBO(0, 0, 0, 0.08), blurRadius: 16, offset: Offset(0, 4)),
    BoxShadow(color: Color.fromRGBO(0, 0, 0, 0.04), blurRadius: 2, offset: Offset(0, 1)),
  ];

  /// Menus, dialogs, sheets, dragged items.
  static const List<BoxShadow> overlay = [
    BoxShadow(color: Color.fromRGBO(0, 0, 0, 0.12), blurRadius: 32, offset: Offset(0, 12)),
    BoxShadow(color: Color.fromRGBO(0, 0, 0, 0.06), blurRadius: 4, offset: Offset(0, 2)),
  ];

  static BoxDecoration floatingDecoration(BuildContext context, {required BorderRadiusGeometry borderRadius, Color? color}) =>
      _decoration(context, floating, borderRadius, color);

  static BoxDecoration overlayDecoration(BuildContext context, {required BorderRadiusGeometry borderRadius, Color? color}) =>
      _decoration(context, overlay, borderRadius, color);

  static BoxDecoration _decoration(BuildContext context, List<BoxShadow> shadows, BorderRadiusGeometry borderRadius, Color? color) {
    final theme = ShadTheme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return BoxDecoration(
      color: color ?? theme.colorScheme.popover,
      borderRadius: borderRadius,
      border: dark ? Border.all(color: theme.colorScheme.border) : null,
      boxShadow: dark ? null : shadows,
    );
  }
}

/// Standardized icon sizes (16 and 18 are intentionally omitted for visual consistency).
class AppIconSize {
  AppIconSize._();

  /// Inline with text: status indicators, metadata glyphs.
  static const double inline = 14;

  /// Inside controls: buttons, menu rows, fields, chips.
  static const double control = 20;

  /// Standalone: app bar, Dock, list leading. The icon-theme default.
  static const double standard = 24;

  /// Empty-state emblem.
  static const double emblem = 40;
}

class AppMotion {
  AppMotion._();

  /// Taps, badges, icon/title swaps.
  static const Duration fast = Duration(milliseconds: 200);

  /// Entrance fades, resize, crossfades.
  static const Duration normal = Duration(milliseconds: 300);

  /// Page/tab-level transitions.
  static const Duration slow = Duration(milliseconds: 350);

  /// Period of one repeating pulse cycle (e.g. skeleton shimmer, live indicator).
  static const Duration pulseCycle = Duration(milliseconds: 700);

  /// Movement that starts and ends on screen.
  static const Curve standard = Easing.standard;

  /// Entering.
  static const Curve decelerate = Easing.emphasizedDecelerate;

  /// Leaving.
  static const Curve accelerate = Easing.emphasizedAccelerate;

  /// Loops.
  static const Curve symmetric = Curves.easeInOut;

  /// Small things appearing: badge, status dot, action button. Overshoots past
  /// 1.0 — never feed it into Opacity without clamping.
  static const Curve pop = Curves.easeOutBack;

  /// Spatial spring: anything the finger moved or that travels (Dock capsule,
  /// sheet settle, drag release).
  static final SpringDescription spring = SpringDescription.withDampingRatio(mass: 1, stiffness: 700, ratio: 0.9);
}

/// Font families registered in pubspec.yaml.
class AppFonts {
  AppFonts._();

  /// Vazirmatn (variable `wght`): Latin and Persian/Arabic in one file.
  static const String text = 'Vazirmatn';
}

/// Window size classes.
enum WindowSizeClass { compact, medium, expanded, large }

class AppBreakpoints {
  AppBreakpoints._();

  /// Compact phone/narrow split threshold (`width < 600`).
  static const double compactMax = 600;

  /// Medium foldable/tablet portrait threshold (`600 <= width < 840`).
  static const double mediumMax = 840;

  /// Large desktop threshold (`width >= 1200`).
  static const double expandedMax = 1200;

  /// Short landscape / rotated phone height threshold (`height < 520`).
  static const double shortHeight = 520;

  /// Legacy two-tier expanded breakpoint (`context.isExpanded`).
  static const double expanded = 720;
}

/// Fixed dimensions used by responsive shells and width-capped content.
class AppLayout {
  AppLayout._();

  /// Master pane width in a wide split shell.
  static const double sidebarWidth = 340;

  /// Compact inline sidebar width.
  static const double compactSidebarWidth = 264;

  /// Docked outline / secondary drawer width.
  static const double dockedOutlineWidth = 248;

  /// Navigation rail width.
  static const double navigationRailWidth = 224;

  /// Collapsed icon-only navigation rail width (`12 + 48 + 12`).
  static const double collapsedNavigationRailWidth = 72;

  /// Settings/forms/reading page content max width.
  static const double pageContentMaxWidth = 720;

  /// Dashboards and hub max width.
  static const double hubContentMaxWidth = 1040;

  /// Multi-column studio max width.
  static const double studioContentMaxWidth = 1040;

  /// Modal bottom sheet max width (sheet auto-centers when constrained).
  static const double sheetMaxWidth = 640;

  /// Centered detail popup width on wide windows.
  static const double popupWidth = 460;
}

extension BreakpointContext on BuildContext {
  WindowSizeClass get windowSizeClass {
    final width = MediaQuery.sizeOf(this).width;
    if (width < AppBreakpoints.compactMax) return WindowSizeClass.compact;
    if (width < AppBreakpoints.mediumMax) return WindowSizeClass.medium;
    if (width < AppBreakpoints.expandedMax) return WindowSizeClass.expanded;
    return WindowSizeClass.large;
  }

  bool get isCompact => windowSizeClass == WindowSizeClass.compact;
  bool get isMedium => windowSizeClass == WindowSizeClass.medium;
  bool get isExpanded => MediaQuery.sizeOf(this).width >= AppBreakpoints.expanded;
  bool get isDesktop => MediaQuery.sizeOf(this).width >= AppBreakpoints.mediumMax;
  bool get isLargeDesktop => MediaQuery.sizeOf(this).width >= AppBreakpoints.expandedMax;
  bool get isShortViewport => MediaQuery.sizeOf(this).height < AppBreakpoints.shortHeight;

  double get adaptiveSidebarWidth => switch (windowSizeClass) {
    WindowSizeClass.compact => AppLayout.navigationRailWidth,
    WindowSizeClass.medium => AppLayout.navigationRailWidth,
    WindowSizeClass.expanded => 236,
    WindowSizeClass.large => 236,
  };

  double get adaptiveScreenMargin => isDesktop ? 24 : 16;
}

extension AnimationAwareContext on BuildContext {
  bool get animationsEnabled => !MediaQuery.of(this).disableAnimations;
}

/// The Ink roles carried in `custom` so `ShadColorScheme.lerp` animates them
/// alongside the base palette.
extension InkColors on ShadColorScheme {
  Color get ground => custom['ground']!;
  Color get outline => custom['outline']!;
  Color get success => custom['success']!;
  Color get warning => custom['warning']!;
  Color get onSemantic => custom['on-semantic']!;
  Color get scrim => custom['scrim']!;
}

class AppTheme {
  AppTheme._();

  // Ink palette tokens. Aliases: the *Foreground of card/popover/secondary/
  // accent = foreground, muted = input = secondary, ring = primary,
  // selection = primary at 20% (0x33). theme_contrast_test pins all of it.
  static const _light = ShadColorScheme(
    background: Color(0xFFFFFFFF),
    foreground: Color(0xFF121214),
    card: Color(0xFFFFFFFF),
    cardForeground: Color(0xFF121214),
    popover: Color(0xFFFFFFFF),
    popoverForeground: Color(0xFF121214),
    primary: Color(0xFF18181B),
    primaryForeground: Color(0xFFFFFFFF),
    secondary: Color(0xFFECECF0),
    secondaryForeground: Color(0xFF121214),
    muted: Color(0xFFECECF0),
    mutedForeground: Color(0xFF62626B),
    accent: Color(0xFFE2E2E8),
    accentForeground: Color(0xFF121214),
    destructive: Color(0xFFC8261C),
    destructiveForeground: Color(0xFFFFFFFF),
    border: Color(0xFFE4E4E9),
    input: Color(0xFFECECF0),
    ring: Color(0xFF18181B),
    selection: Color(0x3318181B),
    custom: {
      'ground': Color(0xFFF3F3F6),
      'outline': Color(0xFF8A8A93),
      'success': Color(0xFF157A45),
      'warning': Color(0xFF96590A),
      'on-semantic': Color(0xFFFFFFFF),
      'scrim': Color(0x66000000),
    },
  );

  static const _dark = ShadColorScheme(
    background: Color(0xFF111113),
    foreground: Color(0xFFF2F2F4),
    card: Color(0xFF1A1A1D),
    cardForeground: Color(0xFFF2F2F4),
    popover: Color(0xFF242428),
    popoverForeground: Color(0xFFF2F2F4),
    primary: Color(0xFFEDEDF0),
    primaryForeground: Color(0xFF121214),
    secondary: Color(0xFF28282D),
    secondaryForeground: Color(0xFFF2F2F4),
    muted: Color(0xFF28282D),
    mutedForeground: Color(0xFFA3A3AC),
    accent: Color(0xFF323238),
    accentForeground: Color(0xFFF2F2F4),
    destructive: Color(0xFFFF7A6B),
    destructiveForeground: Color(0xFF2A0704),
    border: Color(0xFF2B2B30),
    input: Color(0xFF28282D),
    ring: Color(0xFFEDEDF0),
    selection: Color(0x33EDEDF0),
    custom: {
      'ground': Color(0xFF09090B),
      'outline': Color(0xFF74747D),
      'success': Color(0xFF4CC38A),
      'warning': Color(0xFFF0B24A),
      'on-semantic': Color(0xFF0B0B0D),
      'scrim': Color(0x66000000),
    },
  );

  /// Ink typography scale: 11 text slots, three weights, zero letter spacing,
  /// explicit line height, even leading for text centred in pills.
  static const textTheme = TextTheme(
    headlineLarge: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 32,
      height: 40 / 32,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      leadingDistribution: TextLeadingDistribution.even,
    ),
    headlineSmall: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 24,
      height: 32 / 24,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      leadingDistribution: TextLeadingDistribution.even,
    ),
    titleLarge: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 20,
      height: 28 / 20,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      leadingDistribution: TextLeadingDistribution.even,
    ),
    titleMedium: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 16,
      height: 24 / 16,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      leadingDistribution: TextLeadingDistribution.even,
    ),
    titleSmall: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 14,
      height: 20 / 14,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      leadingDistribution: TextLeadingDistribution.even,
    ),
    bodyLarge: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 16,
      height: 24 / 16,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      leadingDistribution: TextLeadingDistribution.even,
    ),
    bodyMedium: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 14,
      height: 20 / 14,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      leadingDistribution: TextLeadingDistribution.even,
    ),
    bodySmall: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 12,
      height: 16 / 12,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      leadingDistribution: TextLeadingDistribution.even,
    ),
    labelLarge: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 14,
      height: 20 / 14,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
      leadingDistribution: TextLeadingDistribution.even,
    ),
    labelMedium: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 12,
      height: 16 / 12,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
      leadingDistribution: TextLeadingDistribution.even,
    ),
    labelSmall: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 11,
      height: 16 / 11,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      leadingDistribution: TextLeadingDistribution.even,
    ),
  );

  static ShadColorScheme _applyAccent(ShadColorScheme base, AppAccentColor accent, Brightness brightness) {
    if (accent == AppAccentColor.ink) return base;
    final primary = accent.primaryFor(brightness);
    final primaryForeground = accent.foregroundFor(brightness);
    return ShadColorScheme(
      background: base.background,
      foreground: base.foreground,
      card: base.card,
      cardForeground: base.cardForeground,
      popover: base.popover,
      popoverForeground: base.popoverForeground,
      primary: primary,
      primaryForeground: primaryForeground,
      secondary: base.secondary,
      secondaryForeground: base.secondaryForeground,
      muted: base.muted,
      mutedForeground: base.mutedForeground,
      accent: base.accent,
      accentForeground: base.accentForeground,
      destructive: base.destructive,
      destructiveForeground: base.destructiveForeground,
      border: base.border,
      input: base.input,
      ring: primary,
      selection: primary.withValues(alpha: 0.2),
      custom: base.custom,
    );
  }

  static final Map<AppAccentColor, ShadThemeData> _lightThemes = {
    for (final accent in AppAccentColor.values) accent: _build(_applyAccent(_light, accent, Brightness.light), Brightness.light),
  };

  static final Map<AppAccentColor, ShadThemeData> _darkThemes = {
    for (final accent in AppAccentColor.values) accent: _build(_applyAccent(_dark, accent, Brightness.dark), Brightness.dark),
  };

  static ShadThemeData lightThemeFor(AppAccentColor accent) => _lightThemes[accent]!;
  static ShadThemeData darkThemeFor(AppAccentColor accent) => _darkThemes[accent]!;

  static final ShadThemeData lightTheme = _lightThemes[AppAccentColor.ink]!;
  static final ShadThemeData darkTheme = _darkThemes[AppAccentColor.ink]!;

  /// `ShadApp.materialThemeBuilder`: what Material widgets read. Runs under
  /// `ShadAnimatedTheme`, so the scheme here is the live (lerped) one.
  static ThemeData material(BuildContext context, ThemeData base) {
    final shad = ShadTheme.of(context);
    final c = shad.colorScheme;
    final dark = shad.brightness == Brightness.dark;
    final text = textTheme.apply(bodyColor: c.foreground, displayColor: c.foreground);
    // Elevation policy: drop shadows in light mode only; dark mode uses border rings.
    final fabElevation = dark ? 0.0 : 2.0;
    return base.copyWith(
      scaffoldBackgroundColor: c.ground,
      canvasColor: c.background,
      textTheme: text,
      iconTheme: IconThemeData(size: AppIconSize.standard, color: c.foreground),
      appBarTheme: AppBarThemeData(
        backgroundColor: c.background,
        foregroundColor: c.foreground,
        toolbarHeight: 64,
        elevation: 0,
        scrolledUnderElevation: 1,
        shadowColor: c.border,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: text.titleMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.popover,
        modalBackgroundColor: c.popover,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xxl))),
        showDragHandle: true,
        dragHandleColor: c.outline,
        dragHandleSize: const Size(32, 4),
        constraints: const BoxConstraints(maxWidth: AppLayout.sheetMaxWidth),
        modalBarrierColor: c.scrim,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.popover,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(AppRadii.xxl))),
        barrierColor: c.scrim,
        // No `constraints`: a theme value replaces Material's 280 minimum and
        // clips DetailPopup (460) and the SDK pickers. AppDialog caps itself at 420.
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: c.popover,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(AppRadii.xl))),
        // Material 3 items read labelTextStyle; textStyle is the M2 field.
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => text.bodyLarge!.copyWith(color: states.contains(WidgetState.disabled) ? c.mutedForeground : c.foreground),
        ),
      ),
      // Stadium, not circle: identical on the 56 square, and the theme shape
      // also reaches FloatingActionButton.extended, which a circle would clip.
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: c.primary,
        foregroundColor: c.primaryForeground,
        shape: dark ? StadiumBorder(side: BorderSide(color: c.border)) : const StadiumBorder(),
        elevation: fabElevation,
        focusElevation: fabElevation,
        hoverElevation: fabElevation,
        highlightElevation: fabElevation,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: c.primary, strokeWidth: 2),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: c.primary, borderRadius: const BorderRadius.all(Radius.circular(AppRadii.sm))),
        textStyle: text.labelMedium!.copyWith(color: c.primaryForeground),
      ),
      dividerTheme: DividerThemeData(color: c.border, thickness: 1),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.linux: PredictiveBackPageTransitionsBuilder(),
          TargetPlatform.windows: PredictiveBackPageTransitionsBuilder(),
        },
      ),
    );
  }

  static ShadThemeData _build(ShadColorScheme c, Brightness brightness) {
    final text = textTheme;
    final pill = BorderRadius.circular(AppRadii.pill);
    final lg = BorderRadius.circular(AppRadii.lg);

    ShadButtonTheme button(Color content, {Color? fill, Color? stroke}) => ShadButtonTheme(
      backgroundColor: fill,
      foregroundColor: content,
      hoverForegroundColor: content,
      textStyle: text.labelLarge,
      decoration: ShadDecoration(
        border: ShadBorder.all(radius: pill, width: 0),
        secondaryBorder: stroke == null ? null : ShadBorder.all(width: 1, color: stroke, radius: pill, offset: 0),
      ),
    );

    return ShadThemeData(
      brightness: brightness,
      colorScheme: c,
      radius: lg,
      disabledOpacity: 0.4,
      textTheme: const ShadTextTheme(family: AppFonts.text),
      primaryButtonTheme: button(c.primaryForeground, fill: c.primary),
      secondaryButtonTheme: button(c.foreground, fill: c.secondary),
      destructiveButtonTheme: button(c.destructiveForeground, fill: c.destructive),
      outlineButtonTheme: button(c.foreground, stroke: c.outline),
      ghostButtonTheme: button(c.foreground),
      linkButtonTheme: button(c.foreground),
      buttonSizesTheme: const ShadButtonSizesTheme(
        regular: ShadButtonSizeTheme(height: 48, padding: EdgeInsets.symmetric(horizontal: 24)),
        sm: ShadButtonSizeTheme(height: 40, padding: EdgeInsets.symmetric(horizontal: 16)),
        lg: ShadButtonSizeTheme(height: 56, padding: EdgeInsets.symmetric(horizontal: 24)),
      ),
      inputTheme: ShadInputTheme(
        style: text.bodyLarge!.copyWith(color: c.foreground),
        placeholderStyle: text.bodyLarge!.copyWith(color: c.mutedForeground),
        padding: const EdgeInsets.all(16),
        constraints: const BoxConstraints(minHeight: 56),
        decoration: ShadDecoration(
          color: c.secondary,
          border: ShadBorder.all(width: 0, radius: lg),
          secondaryFocusedBorder: ShadBorder.all(width: 2, color: c.ring, radius: lg, offset: 0),
          secondaryErrorBorder: ShadBorder.all(width: 2, color: c.destructive, radius: lg, offset: 0),
        ),
      ),
      switchTheme: ShadSwitchTheme(thumbColor: c.primaryForeground, uncheckedTrackColor: c.outline, checkedTrackColor: c.primary),
      checkboxTheme: ShadCheckboxTheme(
        color: c.primary,
        uncheckedColor: Colors.transparent,
        decoration: ShadDecoration(
          border: ShadBorder.all(width: 2, color: c.outline, radius: BorderRadius.circular(AppRadii.xs)),
        ),
      ),
      radioTheme: ShadRadioTheme(
        color: c.primary,
        decoration: ShadDecoration(border: ShadBorder.all(width: 2, color: c.outline)),
      ),
      tabsTheme: ShadTabsTheme(
        tabSelectedBackgroundColor: c.primary,
        tabSelectedForegroundColor: c.primaryForeground,
        tabForegroundColor: c.foreground,
      ),
      optionTheme: ShadOptionTheme(
        textStyle: TextStyle(color: c.foreground),
        selectedTextStyle: TextStyle(color: c.foreground),
        hoveredBackgroundColor: c.accent,
      ),
    );
  }
}
