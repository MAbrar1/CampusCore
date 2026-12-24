import 'package:campuscore_app/features/branding/branding_contrast.dart';
import 'package:campuscore_app/features/branding/branding_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('WCAG math matches the token builder and threshold stays 4.5', () {
    expect(contrastRatio('#000000', '#FFFFFF'), closeTo(21.0, 0.001));
    expect(kBrandTextThreshold, 4.5);

    final report = evaluateBrandContrast('#0B6B58');
    expect(report.passed, isTrue);
    expect(report.checks, hasLength(2));
    for (final check in report.checks) {
      expect(check.passed, isTrue);
      expect(check.required, 4.5);
      expect(check.ratio, greaterThanOrEqualTo(4.5));
    }
    expect(report.noteFor('#0B6B58'), contains('Contrast checked:'));
    expect(report.noteFor('#0B6B58'), contains('passes AA.'));
  });

  test('low-contrast colour is refused with the ratio shown', () {
    final report = evaluateBrandContrast('#F0CF7A');
    expect(report.passed, isFalse);
    final note = report.noteFor('#F0CF7A');
    expect(note, contains('#F0CF7A'));
    expect(note, contains('1.'));
    expect(note, contains(':1'));
    expect(note, contains('below 4.5:1'));
    expect(report.firstFailing, isNotNull);
    expect(report.firstFailing!.passed, isFalse);
  });

  test('hex parsing is strict and normalizes to uppercase', () {
    expect(normalizeHexColor(' #0b6b58 '), '#0B6B58');
    expect(() => normalizeHexColor('#FFF'), throwsFormatException);
    expect(() => normalizeHexColor('green'), throwsFormatException);
    expect(colorToHex(colorFromHex('#0b6b58')), '#0B6B58');
  });

  test('server contrast report JSON parses for repository errors', () {
    final report = BrandContrastReport.fromJson(<String, Object?>{
      'passed': false,
      'checks': <Object?>[
        <String, Object?>{
          'name': 'Brand text on surface',
          'foreground': '#F0CF7A',
          'background': '#FFFFFF',
          'ratio': 1.64,
          'required': 4.5,
          'passed': false,
        },
      ],
    });
    expect(report.passed, isFalse);
    expect(report.firstFailing!.ratioText, '1.64:1');
    expect(report.noteFor('#F0CF7A'), contains('below 4.5:1'));
  });
}
