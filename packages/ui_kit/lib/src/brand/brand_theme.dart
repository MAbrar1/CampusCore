import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'tenant_brand.dart';

/// Text contrast threshold shared with the server brand gate and tokens.
const double kTenantBrandTextThreshold = 4.5;

/// Normalizes #RRGGBB to uppercase. Throws [FormatException] for bad input.
String normalizeTenantHex(String raw) {
  final value = raw.trim();
  if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
    throw const FormatException('Use a #RRGGBB colour, for example #0B6B58.');
  }
  return value.toUpperCase();
}

/// Converts a platform token colour to #RRGGBB for contrast checking.
String tenantColorHex(Color color) {
  final rgb = color.toARGB32() & 0xFFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

/// Parses #RRGGBB to an opaque colour.
Color tenantColorFromHex(String raw) {
  final normalized = normalizeTenantHex(raw);
  final rgb = int.parse(normalized.substring(1), radix: 16);
  return Color(0xFF000000 | rgb);
}

double _linearChannel(int value) {
  final c = value / 255.0;
  if (c <= 0.04045) return c / 12.92;
  return math.pow((c + 0.055) / 1.055, 2.4).toDouble();
}

/// WCAG relative luminance, matching tools/build_tokens.py.
double tenantRelativeLuminance(String hex) {
  final normalized = normalizeTenantHex(hex);
  final rgb = int.parse(normalized.substring(1), radix: 16);
  final r = _linearChannel((rgb >> 16) & 0xFF);
  final g = _linearChannel((rgb >> 8) & 0xFF);
  final b = _linearChannel(rgb & 0xFF);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

double tenantContrastRatio(String foreground, String background) {
  final a = tenantRelativeLuminance(foreground);
  final b = tenantRelativeLuminance(background);
  final hi = math.max(a, b);
  final lo = math.min(a, b);
  return (hi + 0.05) / (lo + 0.05);
}

/// Whether a tenant colour passes the same two text checks as the server:
/// text.brand on bg.surface and text.inverse on bg.brand, at 4.5:1.
bool tenantBrandPasses(String primary, Color surface, Color onPrimary) {
  try {
    final normalized = normalizeTenantHex(primary);
    final onSurface = tenantContrastRatio(normalized, tenantColorHex(surface));
    final inverse = tenantContrastRatio(tenantColorHex(onPrimary), normalized);
    return onSurface >= kTenantBrandTextThreshold &&
        inverse >= kTenantBrandTextThreshold;
  } on FormatException {
    return false;
  }
}

/// Applies a validated tenant primary colour to a platform scheme.
///
/// Only `primary` and `onPrimary` change; surfaces, borders, error and other
/// platform chrome stay CampusCore tokens. A bad or low-contrast colour returns
/// the platform scheme unchanged, so UI never shows an unreadable brand.
ColorScheme tenantBrandColorScheme(
  ColorScheme platformScheme,
  TenantBrandVersion? brand,
) {
  if (brand == null || brand.primaryColor.trim().isEmpty) return platformScheme;
  if (!tenantBrandPasses(brand.primaryColor, platformScheme.surface, platformScheme.onPrimary)) {
    return platformScheme;
  }
  return platformScheme.copyWith(
    primary: tenantColorFromHex(brand.primaryColor),
    onPrimary: platformScheme.onPrimary,
  );
}

/// Resolves the platform accent token as #RRGGBB for ID template bindings.
String get platformAccentHex => tenantColorHex(CampusCoreColors.goldDeep);

/// Reads the active brand version inside tenant-facing widgets.
class TenantBrandScope extends InheritedWidget {
  const TenantBrandScope({super.key, required this.brand, required super.child});

  final TenantBrandVersion? brand;

  static TenantBrandVersion? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TenantBrandScope>()?.brand;

  @override
  bool updateShouldNotify(TenantBrandScope oldWidget) =>
      oldWidget.brand?.version != brand?.version ||
      oldWidget.brand?.nameLatin != brand?.nameLatin ||
      oldWidget.brand?.nameUrdu != brand?.nameUrdu ||
      oldWidget.brand?.primaryColor != brand?.primaryColor ||
      oldWidget.brand?.logoUrl != brand?.logoUrl ||
      oldWidget.brand?.receiptFooter != brand?.receiptFooter ||
      oldWidget.brand?.idFooter != brand?.idFooter;
}
