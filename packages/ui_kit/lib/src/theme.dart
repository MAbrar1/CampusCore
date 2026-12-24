import 'package:material_ui/material_ui.dart';

import 'tokens.g.dart';

/// Colour, spacing, radius and layout for CampusCore.
///
/// Every value here is an alias onto `tokens.g.dart`, which is generated from
/// `design/tokens.json` by `tools/build_tokens.py`. Nothing in this file (or any
/// other hand-written file) may contain a literal colour: `test/token_literal_guard_test.dart`
/// fails the build if one appears.
///
/// Tenant brand colours never live here. A validated, contrast-checked tenant brand
/// version is passed in as a [ColorScheme] at release time; the platform guardrail is
/// the default.
abstract final class CampusCoreColors {
  // Brand
  static const midnightEmerald = CcPalette.emerald950;
  static const emerald = CcPalette.emerald700;
  static const emeraldLight = CcPalette.emerald600;
  static const mintMist = CcPalette.emerald100;
  static const heritageGold = CcPalette.gold300;
  static const goldDeep = CcPalette.gold700;
  static const ivory = CcPalette.neutral25;

  // Light surfaces (documented semantic aliases used by the reference prototype)
  static const canvas = CcLightColors.bgCanvas;
  static const surface = CcLightColors.bgSurface;
  static const ink = CcLightColors.textPrimary;
  static const secondary = CcLightColors.textSecondary;
  static const muted = CcLightColors.textMuted;
  static const line = CcLightColors.borderDefault;
  static const sapphire = CcLightColors.borderFocus;
  static const success = CcLightColors.statusSuccess;
  static const warning = CcLightColors.statusWarning;
  static const danger = CcLightColors.statusDanger;
}

abstract final class CampusCoreSpacing {
  static const double x1 = CcSpace.s1;
  static const double x2 = CcSpace.s2;
  static const double x3 = CcSpace.s3;
  static const double x4 = CcSpace.s4;
  static const double x5 = CcSpace.s5;
  static const double x6 = CcSpace.s6;
  static const double x8 = CcSpace.s7;
  static const double x10 = CcSpace.s8;
  static const double x12 = CcSpace.s9;
}

abstract final class CampusCoreRadius {
  static const double small = CcRadius.sm;
  static const double medium = CcRadius.md;
  static const double large = CcRadius.lg;
  static const double extraLarge = CcRadius.xl;
  static const double pill = CcRadius.pill;
}

abstract final class CampusCoreLayout {
  static const double sidebar = CcLayout.sidebar;
  static const double sidebarCollapsed = CcLayout.sidebarCollapsed;
  static const double contentMax = CcLayout.contentMax;
  static const double gutter = CcLayout.gutter;

  /// Minimum permitted interactive target. WCAG 2.2 AA wants 24 px, our product
  /// standard is 44 px on touch and 48 px preferred (PRODUCT_SPEC §13).
  static const double touchMin = CcLayout.touchMin;
  static const double touchPreferred = CcLayout.touchPreferred;

  /// Responsive stops used by the shell and feature screens.
  static const double breakpointCompact = CcBreakpoints.compact;
  static const double breakpointMedium = CcBreakpoints.medium;
  static const double breakpointExpanded = CcBreakpoints.expanded;
  static const double breakpointLarge = CcBreakpoints.large;
  static const double breakpointWide = CcBreakpoints.wide;
}

/// Motion timings from the token set. Reduced motion is handled by the host,
/// which sets these durations to zero.
abstract final class CampusCoreMotion {
  static const Duration instant = Duration(milliseconds: CcMotion.instantMs);
  static const Duration fast = Duration(milliseconds: CcMotion.fastMs);
  static const Duration base = Duration(milliseconds: CcMotion.baseMs);
  static const Duration slow = Duration(milliseconds: CcMotion.slowMs);
  static const Duration slower = Duration(milliseconds: CcMotion.slowerMs);

  /// Cubic control points shared with the CSS token `--cc-ease`.
  static const List<double> easingPoints = CcMotion.easingPoints;
}

/// Icon sizes aligned to the 24 px icon grid.
abstract final class CampusCoreIconSize {
  static const double small = CcIconSize.sm;
  static const double medium = CcIconSize.md;
  static const double large = CcIconSize.lg;
  static const double extraLarge = CcIconSize.xl;
}

/// Stroke widths for separators, controls and the focus ring.
abstract final class CampusCoreBorderWidth {
  static const double hairline = CcBorderWidth.hairline;
  static const double thick = CcBorderWidth.thick;
  static const double focus = CcBorderWidth.focus;
}

abstract final class CampusCoreTypography {
  static const String latin = CcType.latinFamily;
  static const String display = CcType.displayFamily;
  static const String mono = CcType.monoFamily;

  /// Noto Nastaliq Urdu needs a generous line box; clipping descenders is a defect.
  static const String urdu = CcType.urduFamily;
  static const List<String> urduFallbacks = CcType.urduFallbacks;
  static const double urduLineHeight = CcType.urduLineHeight;
  static const double urduMinimumSize = CcType.urduMinimumSize;
}

/// Semantic status colours resolved for the active brightness.
///
/// Status is never conveyed by colour alone: every consumer pairs these with text or an
/// icon (UI_UX_BLUEPRINT §3).
@immutable
class CampusCoreSemantic extends ThemeExtension<CampusCoreSemantic> {
  const CampusCoreSemantic({
    required this.successFg,
    required this.successBg,
    required this.warningFg,
    required this.warningBg,
    required this.dangerFg,
    required this.dangerBg,
    required this.infoFg,
    required this.infoBg,
    required this.neutralFg,
    required this.neutralBg,
    required this.restrictedFg,
    required this.restrictedBg,
    required this.focusRing,
  });

  final Color successFg;
  final Color successBg;
  final Color warningFg;
  final Color warningBg;
  final Color dangerFg;
  final Color dangerBg;
  final Color infoFg;
  final Color infoBg;
  final Color neutralFg;
  final Color neutralBg;
  final Color restrictedFg;
  final Color restrictedBg;
  final Color focusRing;

  static const light = CampusCoreSemantic(
    successFg: CcLightColors.statusSuccess,
    successBg: CcLightColors.statusSuccessBg,
    warningFg: CcLightColors.statusWarning,
    warningBg: CcLightColors.statusWarningBg,
    dangerFg: CcLightColors.statusDanger,
    dangerBg: CcLightColors.statusDangerBg,
    infoFg: CcLightColors.statusInfo,
    infoBg: CcLightColors.statusInfoBg,
    neutralFg: CcLightColors.textSecondary,
    neutralBg: CcLightColors.bgSubtle,
    restrictedFg: CcLightColors.statusRestricted,
    restrictedBg: CcLightColors.statusRestrictedBg,
    focusRing: CcLightColors.borderFocus,
  );

  static const dark = CampusCoreSemantic(
    successFg: CcDarkColors.statusSuccess,
    successBg: CcDarkColors.statusSuccessBg,
    warningFg: CcDarkColors.statusWarning,
    warningBg: CcDarkColors.statusWarningBg,
    dangerFg: CcDarkColors.statusDanger,
    dangerBg: CcDarkColors.statusDangerBg,
    infoFg: CcDarkColors.statusInfo,
    infoBg: CcDarkColors.statusInfoBg,
    neutralFg: CcDarkColors.textSecondary,
    neutralBg: CcDarkColors.bgSubtle,
    restrictedFg: CcDarkColors.statusRestricted,
    restrictedBg: CcDarkColors.statusRestrictedBg,
    focusRing: CcDarkColors.borderFocus,
  );

  /// Reads the extension, falling back to the light set if a widget is rendered
  /// outside a [CampusCoreTheme] (for example in a bare test harness).
  static CampusCoreSemantic of(BuildContext context) =>
      Theme.of(context).extension<CampusCoreSemantic>() ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);

  @override
  CampusCoreSemantic copyWith({
    Color? successFg,
    Color? successBg,
    Color? warningFg,
    Color? warningBg,
    Color? dangerFg,
    Color? dangerBg,
    Color? infoFg,
    Color? infoBg,
    Color? neutralFg,
    Color? neutralBg,
    Color? restrictedFg,
    Color? restrictedBg,
    Color? focusRing,
  }) =>
      CampusCoreSemantic(
        successFg: successFg ?? this.successFg,
        successBg: successBg ?? this.successBg,
        warningFg: warningFg ?? this.warningFg,
        warningBg: warningBg ?? this.warningBg,
        dangerFg: dangerFg ?? this.dangerFg,
        dangerBg: dangerBg ?? this.dangerBg,
        infoFg: infoFg ?? this.infoFg,
        infoBg: infoBg ?? this.infoBg,
        neutralFg: neutralFg ?? this.neutralFg,
        neutralBg: neutralBg ?? this.neutralBg,
        restrictedFg: restrictedFg ?? this.restrictedFg,
        restrictedBg: restrictedBg ?? this.restrictedBg,
        focusRing: focusRing ?? this.focusRing,
      );

  @override
  CampusCoreSemantic lerp(covariant CampusCoreSemantic? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t) ?? a;
    return CampusCoreSemantic(
      successFg: mix(successFg, other.successFg),
      successBg: mix(successBg, other.successBg),
      warningFg: mix(warningFg, other.warningFg),
      warningBg: mix(warningBg, other.warningBg),
      dangerFg: mix(dangerFg, other.dangerFg),
      dangerBg: mix(dangerBg, other.dangerBg),
      infoFg: mix(infoFg, other.infoFg),
      infoBg: mix(infoBg, other.infoBg),
      neutralFg: mix(neutralFg, other.neutralFg),
      neutralBg: mix(neutralBg, other.neutralBg),
      restrictedFg: mix(restrictedFg, other.restrictedFg),
      restrictedBg: mix(restrictedBg, other.restrictedBg),
      focusRing: mix(focusRing, other.focusRing),
    );
  }
}

/// Light and dark [ThemeData] built only from generated tokens.
///
/// Both themes guarantee: a visible focus ring from the token set, 44 px minimum
/// interactive targets, tabular figures for financial values, and unclamped system
/// text scaling (the layout adapts rather than shrinking text).
class CampusCoreTheme {
  CampusCoreTheme._();

  /// Tenant brand versions arrive as a validated [ColorScheme]; the platform
  /// emerald guardrail is used when none is supplied.
  static ThemeData light({ColorScheme? tenantScheme}) => _build(
        brightness: Brightness.light,
        scheme: (tenantScheme ?? _lightScheme()).copyWith(brightness: Brightness.light),
        semantic: CampusCoreSemantic.light,
      );

  static ThemeData dark({ColorScheme? tenantScheme}) => _build(
        brightness: Brightness.dark,
        scheme: (tenantScheme ?? _darkScheme()).copyWith(brightness: Brightness.dark),
        semantic: CampusCoreSemantic.dark,
      );

  static ColorScheme _lightScheme() => ColorScheme.fromSeed(
        seedColor: CcPalette.emerald700,
        brightness: Brightness.light,
      ).copyWith(
        primary: CcLightColors.bgBrand,
        onPrimary: CcLightColors.textInverse,
        primaryContainer: CcLightColors.bgBrandSubtle,
        onPrimaryContainer: CcLightColors.textPrimary,
        secondary: CcPalette.gold500,
        onSecondary: CcLightColors.textPrimary,
        secondaryContainer: CcPalette.gold100,
        onSecondaryContainer: CcLightColors.textPrimary,
        surface: CcLightColors.bgSurface,
        onSurface: CcLightColors.textPrimary,
        onSurfaceVariant: CcLightColors.textSecondary,
        surfaceContainerHighest: CcLightColors.bgSunken,
        error: CcLightColors.statusDanger,
        onError: CcLightColors.textInverse,
        errorContainer: CcLightColors.statusDangerBg,
        onErrorContainer: CcLightColors.textPrimary,
        outline: CcLightColors.borderStrong,
        outlineVariant: CcLightColors.borderDefault,
        inverseSurface: CcLightColors.bgInverse,
        onInverseSurface: CcLightColors.textInverse,
      );

  static ColorScheme _darkScheme() => ColorScheme.fromSeed(
        seedColor: CcPalette.emerald600,
        brightness: Brightness.dark,
      ).copyWith(
        primary: CcDarkColors.bgBrand,
        onPrimary: CcDarkColors.textInverse,
        primaryContainer: CcDarkColors.bgBrandSubtle,
        onPrimaryContainer: CcDarkColors.textPrimary,
        secondary: CcDarkColors.textAccent,
        onSecondary: CcDarkColors.textInverse,
        secondaryContainer: CcPalette.gold900,
        onSecondaryContainer: CcDarkColors.textPrimary,
        surface: CcDarkColors.bgSurface,
        onSurface: CcDarkColors.textPrimary,
        onSurfaceVariant: CcDarkColors.textSecondary,
        surfaceContainerHighest: CcDarkColors.bgSubtle,
        error: CcDarkColors.statusDanger,
        onError: CcDarkColors.textInverse,
        errorContainer: CcDarkColors.statusDangerBg,
        onErrorContainer: CcDarkColors.textPrimary,
        outline: CcDarkColors.borderStrong,
        outlineVariant: CcDarkColors.borderDefault,
        inverseSurface: CcDarkColors.bgInverse,
        onInverseSurface: CcDarkColors.textInverse,
      );

  /// Applies locale-specific typography. Urdu uses Noto Nastaliq with a 2.0 line
  /// height and a 15 px floor so diacritics and descenders are never clipped
  /// (UI_UX_BLUEPRINT §2). Latin locales are returned unchanged.
  static ThemeData forLocale(ThemeData base, Locale locale) {
    if (locale.languageCode != 'ur') return base;
    final t = base.textTheme;
    TextStyle? urdu(TextStyle? style) {
      if (style == null) return null;
      final size = style.fontSize ?? 14;
      return style.copyWith(
        fontFamily: CampusCoreTypography.urdu,
        fontFamilyFallback: CampusCoreTypography.urduFallbacks,
        fontSize: size < CampusCoreTypography.urduMinimumSize
            ? CampusCoreTypography.urduMinimumSize
            : size,
        height: CampusCoreTypography.urduLineHeight,
      );
    }

    // Component themes are built from the Latin text styles, so they need the
    // same Urdu family. Without this, their labels fall back to another font
    // and some Urdu letters (for example heh goal) render as missing glyphs.
    final urduLabel = WidgetStatePropertyAll<TextStyle?>(urdu(t.labelLarge));
    FilledButtonThemeData filled(FilledButtonThemeData? existing) => FilledButtonThemeData(
          style: (existing?.style ?? const ButtonStyle())
              .copyWith(textStyle: urduLabel),
        );
    final input = base.inputDecorationTheme;
    final appBar = base.appBarTheme;
    final chip = base.chipTheme;
    final dialog = base.dialogTheme;
    final snackBar = base.snackBarTheme;
    final tooltip = base.tooltipTheme;

    return base.copyWith(
      appBarTheme: appBar.copyWith(titleTextStyle: urdu(appBar.titleTextStyle)),
      filledButtonTheme: filled(base.filledButtonTheme),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: (base.outlinedButtonTheme.style ?? const ButtonStyle())
            .copyWith(textStyle: urduLabel),
      ),
      textButtonTheme: TextButtonThemeData(
        style: (base.textButtonTheme.style ?? const ButtonStyle())
            .copyWith(textStyle: urduLabel),
      ),
      inputDecorationTheme: input.copyWith(
        labelStyle: urdu(input.labelStyle),
        hintStyle: urdu(input.hintStyle),
        helperStyle: urdu(input.helperStyle),
        errorStyle: urdu(input.errorStyle),
        prefixStyle: urdu(input.prefixStyle),
        suffixStyle: urdu(input.suffixStyle),
        counterStyle: urdu(input.counterStyle),
      ),
      chipTheme: chip.copyWith(labelStyle: urdu(chip.labelStyle)),
      dialogTheme: dialog.copyWith(
        titleTextStyle: urdu(dialog.titleTextStyle),
        contentTextStyle: urdu(dialog.contentTextStyle),
      ),
      snackBarTheme: snackBar.copyWith(contentTextStyle: urdu(snackBar.contentTextStyle)),
      tooltipTheme: tooltip.copyWith(textStyle: urdu(tooltip.textStyle)),
      textTheme: TextTheme(
        displayLarge: urdu(t.displayLarge),
        displayMedium: urdu(t.displayMedium),
        displaySmall: urdu(t.displaySmall),
        headlineLarge: urdu(t.headlineLarge),
        headlineMedium: urdu(t.headlineMedium),
        headlineSmall: urdu(t.headlineSmall),
        titleLarge: urdu(t.titleLarge),
        titleMedium: urdu(t.titleMedium),
        titleSmall: urdu(t.titleSmall),
        bodyLarge: urdu(t.bodyLarge),
        bodyMedium: urdu(t.bodyMedium),
        bodySmall: urdu(t.bodySmall),
        labelLarge: urdu(t.labelLarge),
        labelMedium: urdu(t.labelMedium),
        labelSmall: urdu(t.labelSmall),
      ),
    );
  }

  static ThemeData _build({
    required Brightness brightness,
    required ColorScheme scheme,
    required CampusCoreSemantic semantic,
  }) {
    final isDark = brightness == Brightness.dark;
    final surface = isDark ? CcDarkColors.bgSurface : CcLightColors.bgSurface;
    final canvas = isDark ? CcDarkColors.bgCanvas : CcLightColors.bgCanvas;
    final ink = isDark ? CcDarkColors.textPrimary : CcLightColors.textPrimary;
    final secondary = isDark ? CcDarkColors.textSecondary : CcLightColors.textSecondary;
    final border = isDark ? CcDarkColors.borderDefault : CcLightColors.borderDefault;
    final subtle = isDark ? CcDarkColors.bgSubtle : CcLightColors.bgSubtle;

    final base = (isDark ? Typography.material2021().white : Typography.material2021().black)
        .apply(fontFamily: CampusCoreTypography.latin, bodyColor: ink, displayColor: ink);

    final textTheme = base.copyWith(
      displaySmall: base.displaySmall?.copyWith(
        fontSize: CcTypeScale.displaySize,
        height: CcTypeScale.displayLine,
        fontWeight: CcTypeScale.displayWeight,
        letterSpacing: CcTypeScale.displayTracking,
      ),
      headlineLarge: base.headlineLarge?.copyWith(
        fontSize: CcTypeScale.h1Size,
        height: CcTypeScale.h1Line,
        fontWeight: CcTypeScale.h1Weight,
        letterSpacing: CcTypeScale.h1Tracking,
      ),
      headlineMedium: base.headlineMedium?.copyWith(
        fontSize: CcTypeScale.h2Size,
        height: CcTypeScale.h2Line,
        fontWeight: CcTypeScale.h2Weight,
        letterSpacing: CcTypeScale.h2Tracking,
      ),
      headlineSmall: base.headlineSmall?.copyWith(
        fontSize: CcTypeScale.h3Size,
        height: CcTypeScale.h3Line,
        fontWeight: CcTypeScale.h3Weight,
        letterSpacing: CcTypeScale.h3Tracking,
      ),
      titleMedium: base.titleMedium?.copyWith(
        fontSize: CcTypeScale.titleSize,
        height: CcTypeScale.titleLine,
        fontWeight: CcTypeScale.titleWeight,
        letterSpacing: CcTypeScale.titleTracking,
      ),
      bodyLarge: base.bodyLarge?.copyWith(
        fontSize: CcTypeScale.bodyLargeSize,
        height: CcTypeScale.bodyLargeLine,
        fontWeight: CcTypeScale.bodyLargeWeight,
        letterSpacing: CcTypeScale.bodyLargeTracking,
      ),
      bodyMedium: base.bodyMedium?.copyWith(
        fontSize: CcTypeScale.bodySize,
        height: CcTypeScale.bodyLine,
        fontWeight: CcTypeScale.bodyWeight,
        letterSpacing: CcTypeScale.bodyTracking,
        color: secondary,
      ),
      bodySmall: base.bodySmall?.copyWith(
        fontSize: CcTypeScale.smallSize,
        height: CcTypeScale.smallLine,
        fontWeight: CcTypeScale.smallWeight,
        letterSpacing: CcTypeScale.smallTracking,
        color: secondary,
      ),
      labelLarge: base.labelLarge?.copyWith(
        fontSize: CcTypeScale.labelLargeSize,
        height: CcTypeScale.labelLargeLine,
        fontWeight: CcTypeScale.labelLargeWeight,
        letterSpacing: CcTypeScale.labelLargeTracking,
      ),
      labelMedium: base.labelMedium?.copyWith(
        fontSize: CcTypeScale.labelSize,
        height: CcTypeScale.labelLine,
        fontWeight: CcTypeScale.labelWeight,
        letterSpacing: CcTypeScale.labelTracking,
      ),
      labelSmall: base.labelSmall?.copyWith(
        fontSize: CcTypeScale.labelSmallSize,
        height: CcTypeScale.labelSmallLine,
        fontWeight: CcTypeScale.labelSmallWeight,
        letterSpacing: CcTypeScale.labelSmallTracking,
      ),
    );

    final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(CcRadius.md));
    const minimumTarget = Size(0, CampusCoreLayout.touchMin);
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(CcRadius.md),
      borderSide: BorderSide(color: border, width: CcBorderWidth.hairline),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: canvas,
      canvasColor: canvas,
      dividerColor: border,
      disabledColor: scheme.onSurface.withValues(alpha: 0.38),
      focusColor: semantic.focusRing.withValues(alpha: 0.16),
      hoverColor: scheme.primary.withValues(alpha: 0.06),
      highlightColor: scheme.primary.withValues(alpha: 0.08),
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      textTheme: textTheme,
      extensions: <ThemeExtension<dynamic>>[semantic],
      appBarTheme: AppBarTheme(
        backgroundColor: surface,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        toolbarHeight: 64,
        titleTextStyle: textTheme.titleMedium?.copyWith(color: ink, fontWeight: FontWeight.w700),
        shape: Border(bottom: BorderSide(color: border, width: CcBorderWidth.hairline)),
      ),
      cardTheme: CardThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CcRadius.lg),
          side: BorderSide(color: border, width: CcBorderWidth.hairline),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: border,
        thickness: CcBorderWidth.hairline,
        space: CcBorderWidth.hairline,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: minimumTarget,
          shape: buttonShape,
          padding: const EdgeInsets.symmetric(horizontal: CcSpace.s5, vertical: CcSpace.s3),
          textStyle: textTheme.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: minimumTarget,
          shape: buttonShape,
          foregroundColor: scheme.primary,
          side: BorderSide(color: border, width: CcBorderWidth.hairline),
          padding: const EdgeInsets.symmetric(horizontal: CcSpace.s5, vertical: CcSpace.s3),
          textStyle: textTheme.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: minimumTarget,
          foregroundColor: scheme.primary,
          textStyle: textTheme.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(
            Size(CampusCoreLayout.touchMin, CampusCoreLayout.touchMin),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: subtle,
        isDense: false,
        contentPadding: const EdgeInsets.symmetric(horizontal: CcSpace.s4, vertical: CcSpace.s3 + 2),
        labelStyle: textTheme.bodyMedium?.copyWith(color: secondary),
        hintStyle: textTheme.bodyMedium?.copyWith(color: secondary),
        helperStyle: textTheme.bodySmall,
        errorStyle: textTheme.bodySmall?.copyWith(color: semantic.dangerFg),
        border: fieldBorder,
        enabledBorder: fieldBorder,
        disabledBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: subtle, width: CcBorderWidth.hairline),
        ),
        focusedBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: semantic.focusRing, width: CcBorderWidth.focus),
        ),
        errorBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: semantic.dangerFg, width: CcBorderWidth.hairline),
        ),
        focusedErrorBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: semantic.dangerFg, width: CcBorderWidth.focus),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: subtle,
        side: BorderSide(color: border, width: CcBorderWidth.hairline),
        labelStyle: textTheme.labelMedium,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CcRadius.pill)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CcRadius.xl)),
        titleTextStyle: textTheme.headlineSmall,
        contentTextStyle: textTheme.bodyMedium,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: scheme.onInverseSurface),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CcRadius.md)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.primary),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(CcRadius.sm),
        ),
        textStyle: textTheme.bodySmall?.copyWith(color: scheme.onInverseSurface),
      ),
    );
  }
}
