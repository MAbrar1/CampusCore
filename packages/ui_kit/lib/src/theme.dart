import 'package:flutter/material.dart';
import 'tokens.g.dart';

/// CampusCore platform shell tokens. Tenant colours are loaded from a validated,
/// versioned tenant identity after authentication; no school brand is hardcoded.
/// Aliases onto the generated tokens (tokens.g.dart). Do not add literal colours here.
abstract final class CampusCoreColors {
  static const midnightEmerald = CcPalette.emerald950;
  static const emerald = CcPalette.emerald700;
  static const emeraldLight = CcPalette.emerald600;
  static const mintMist = CcPalette.emerald100;
  static const heritageGold = CcPalette.gold300;
  static const goldDeep = CcPalette.gold700;
  static const ivory = CcPalette.neutral25;
  static const canvas = CcLightColors.bgCanvas;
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
  static const double x1 = 4;
  static const double x2 = 8;
  static const double x3 = 12;
  static const double x4 = 16;
  static const double x5 = 20;
  static const double x6 = 24;
  static const double x8 = 32;
  static const double x10 = 40;
  static const double x12 = 48;
}

abstract final class CampusCoreRadius {
  static const double small = 8;
  static const double medium = 12;
  static const double large = 16;
  static const double extraLarge = 20;
}

class CampusCoreTheme {
  CampusCoreTheme._();

  static ThemeData light({ColorScheme? tenantScheme}) {
    final scheme = tenantScheme ?? ColorScheme.fromSeed(
      seedColor: CampusCoreColors.emerald,
      brightness: Brightness.light,
      surface: Colors.white,
    );
    final textTheme = Typography.material2021().black.apply(
      fontFamily: 'Inter',
      bodyColor: CampusCoreColors.ink,
      displayColor: CampusCoreColors.ink,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme.copyWith(
        primary: CampusCoreColors.emerald,
        onPrimary: Colors.white,
        secondary: CampusCoreColors.heritageGold,
        surface: Colors.white,
        error: CampusCoreColors.danger,
      ),
      scaffoldBackgroundColor: CampusCoreColors.canvas,
      textTheme: textTheme.copyWith(
        headlineLarge: textTheme.headlineLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.8),
        headlineMedium: textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.5),
        titleLarge: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        titleMedium: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        bodyMedium: textTheme.bodyMedium?.copyWith(height: 1.5),
        bodySmall: textTheme.bodySmall?.copyWith(height: 1.45),
      ),
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      splashFactory: InkRipple.splashFactory,
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CampusCoreRadius.large),
          side: const BorderSide(color: CampusCoreColors.line),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        isDense: false,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
          borderSide: const BorderSide(color: CampusCoreColors.line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
          borderSide: const BorderSide(color: CampusCoreColors.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
          borderSide: const BorderSide(color: CampusCoreColors.sapphire, width: 2),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      dividerColor: CampusCoreColors.line,
      focusColor: CampusCoreColors.sapphire.withValues(alpha: 0.12),
    );
  }

  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: CcPalette.emerald600,
      brightness: Brightness.dark,
      surface: CcDarkColors.bgSurface,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme.copyWith(
        primary: CcDarkColors.bgBrand,
        onPrimary: CcDarkColors.textInverse,
        secondary: CcPalette.gold300,
        error: const Color(0xFFFF8794),
      ),
      scaffoldBackgroundColor: CcDarkColors.bgCanvas,
      textTheme: Typography.material2021().white.apply(fontFamily: 'Inter'),
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
    );
  }
}
