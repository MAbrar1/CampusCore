import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// WCAG 2.2 contrast ratio between two opaque colours.
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  final themes = <String, ThemeData>{
    'light': CampusCoreTheme.light(),
    'dark': CampusCoreTheme.dark(),
  };

  group('CampusCoreTheme', () {
    themes.forEach((name, theme) {
      test('$name theme builds with material 3 and a semantic extension', () {
        expect(theme.useMaterial3, isTrue);
        expect(theme.extension<CampusCoreSemantic>(), isNotNull);
        expect(theme.textTheme.bodyMedium?.fontFamily, CampusCoreTypography.latin);
      });

      test('$name: primary text on surface is at least 4.5:1', () {
        expect(
          _contrast(theme.colorScheme.primary, theme.colorScheme.surface),
          greaterThanOrEqualTo(4.5),
          reason: 'primary-on-surface contrast regressed in $name',
        );
        expect(
          _contrast(theme.colorScheme.onPrimary, theme.colorScheme.primary),
          greaterThanOrEqualTo(4.5),
          reason: 'onPrimary label contrast regressed in $name',
        );
      });

      test('$name: body text on surface is at least 4.5:1', () {
        expect(
          _contrast(theme.colorScheme.onSurface, theme.colorScheme.surface),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(theme.colorScheme.onSurfaceVariant, theme.colorScheme.surface),
          greaterThanOrEqualTo(4.5),
        );
      });

      test('$name: focus ring is at least 3:1 against the surface', () {
        final semantic = theme.extension<CampusCoreSemantic>()!;
        expect(
          _contrast(semantic.focusRing, theme.colorScheme.surface),
          greaterThanOrEqualTo(3.0),
          reason: 'focus indicator would be invisible in $name',
        );
      });

      test('$name: status foregrounds are readable on their backgrounds', () {
        final s = theme.extension<CampusCoreSemantic>()!;
        final pairs = <String, (Color, Color)>{
          'success': (s.successFg, s.successBg),
          'warning': (s.warningFg, s.warningBg),
          'danger': (s.dangerFg, s.dangerBg),
          'info': (s.infoFg, s.infoBg),
          'restricted': (s.restrictedFg, s.restrictedBg),
        };
        pairs.forEach((label, pair) {
          expect(_contrast(pair.$1, pair.$2), greaterThanOrEqualTo(4.5),
              reason: '$label status pill text is unreadable in $name');
        });
      });

      test('$name: interactive controls are at least 44 px tall', () {
        final filled = theme.filledButtonTheme.style?.minimumSize?.resolve({});
        final outlined = theme.outlinedButtonTheme.style?.minimumSize?.resolve({});
        final text = theme.textButtonTheme.style?.minimumSize?.resolve({});
        for (final size in [filled, outlined, text]) {
          expect(size?.height, greaterThanOrEqualTo(CampusCoreLayout.touchMin));
        }
        expect(theme.materialTapTargetSize, MaterialTapTargetSize.padded);
      });

      test('$name: scaffold background comes from the canvas token', () {
        expect(theme.scaffoldBackgroundColor, isNot(theme.colorScheme.surface));
      });
    });

    test('light and dark use different semantic palettes', () {
      final light = CampusCoreTheme.light().extension<CampusCoreSemantic>()!;
      final dark = CampusCoreTheme.dark().extension<CampusCoreSemantic>()!;
      expect(light.dangerBg, isNot(dark.dangerBg));
      expect(light.focusRing, isNot(dark.focusRing));
    });

    test('Urdu swaps the text and button label fonts', () {
      final urdu = CampusCoreTheme.forLocale(CampusCoreTheme.light(), const Locale('ur'));
      expect(urdu.textTheme.bodyMedium?.fontFamily, CampusCoreTypography.urdu);
      final filled = urdu.filledButtonTheme.style?.textStyle?.resolve(<WidgetState>{});
      final outlined = urdu.outlinedButtonTheme.style?.textStyle?.resolve(<WidgetState>{});
      final text = urdu.textButtonTheme.style?.textStyle?.resolve(<WidgetState>{});
      expect(filled?.fontFamily, CampusCoreTypography.urdu);
      expect(outlined?.fontFamily, CampusCoreTypography.urdu);
      expect(text?.fontFamily, CampusCoreTypography.urdu);
      final input = urdu.inputDecorationTheme;
      expect(input.labelStyle?.fontFamily, CampusCoreTypography.urdu);
      expect(input.hintStyle?.fontFamily, CampusCoreTypography.urdu);
      expect(input.helperStyle?.fontFamily, CampusCoreTypography.urdu);
      expect(input.errorStyle?.fontFamily, CampusCoreTypography.urdu);
      expect(urdu.appBarTheme.titleTextStyle?.fontFamily, CampusCoreTypography.urdu);
      expect(urdu.chipTheme.labelStyle?.fontFamily, CampusCoreTypography.urdu);
      expect(urdu.dialogTheme.titleTextStyle?.fontFamily, CampusCoreTypography.urdu);
      expect(urdu.snackBarTheme.contentTextStyle?.fontFamily, CampusCoreTypography.urdu);
      expect(urdu.tooltipTheme.textStyle?.fontFamily, CampusCoreTypography.urdu);
    });

    test('a tenant scheme is respected without losing token guardrails', () {
      const tenant = Color(0xFF000000);
      final theme = CampusCoreTheme.light(
        tenantScheme: ColorScheme.fromSeed(seedColor: tenant, brightness: Brightness.light),
      );
      expect(theme.colorScheme.brightness, Brightness.light);
      expect(theme.extension<CampusCoreSemantic>(), isNotNull);
    });
  });
}
