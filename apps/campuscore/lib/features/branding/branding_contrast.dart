import 'dart:ui' show Color;

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';

import 'branding_models.dart';

/// Text threshold mirrors design/tokens.json and the server brand gate.
const double kBrandTextThreshold = kTenantBrandTextThreshold;

String normalizeHexColor(String raw) => normalizeTenantHex(raw);

String colorToHex(Color color) => tenantColorHex(color);

Color colorFromHex(String raw) => tenantColorFromHex(raw);

double relativeLuminance(String hex) => tenantRelativeLuminance(hex);

double contrastRatio(String foreground, String background) =>
    tenantContrastRatio(foreground, background);

double _round2(double value) => (value * 100).round() / 100;

/// Checks the same two text pairs as tools/build_tokens.py and the server:
/// text.brand on bg.surface and text.inverse on bg.brand, both at 4.5:1.
BrandContrastReport evaluateBrandContrast(
  String primary, {
  String? surfaceHex,
  String? inverseHex,
}) {
  final normalized = normalizeHexColor(primary);
  final scheme = CampusCoreTheme.light().colorScheme;
  final surface = surfaceHex ?? tenantColorHex(scheme.surface);
  final inverse = inverseHex ?? tenantColorHex(scheme.onPrimary);
  final pairs = <({String name, String fg, String bg})>[
    (name: 'text.brand on bg.surface', fg: normalized, bg: surface),
    (name: 'text.inverse on bg.brand', fg: inverse, bg: normalized),
  ];
  final checks = <BrandContrastCheck>[];
  var passed = true;
  for (final pair in pairs) {
    final rawRatio = contrastRatio(pair.fg, pair.bg);
    final checkPassed = rawRatio >= kBrandTextThreshold;
    if (!checkPassed) passed = false;
    checks.add(BrandContrastCheck(
      name: pair.name,
      foreground: pair.fg,
      background: pair.bg,
      ratio: _round2(rawRatio),
      required: kBrandTextThreshold,
      passed: checkPassed,
    ));
  }
  return BrandContrastReport(
    checks: List<BrandContrastCheck>.unmodifiable(checks),
    passed: passed,
  );
}
