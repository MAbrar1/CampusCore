import 'dart:io';

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _loadFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  for (final path in paths) {
    final bytes = await File(path).readAsBytes();
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

/// BRD-03: a fixed Urdu sample renders with the bundled Noto Nastaliq Urdu
/// font, not missing-glyph boxes. Run with `--update-goldens` only after a
/// deliberate font or theme change, then review the image.
void main() {
  setUpAll(() async {
    // Unit tests do not register pubspec fonts automatically. Load the real
    // bundled files so the golden proves the glyphs exist in the shipped font.
    await _loadFont('Inter', <String>[
      'lib/fonts/Inter/Inter-Regular.ttf',
      'lib/fonts/Inter/Inter-SemiBold.ttf',
      'lib/fonts/Inter/Inter-Bold.ttf',
    ]);
    await _loadFont('Noto Nastaliq Urdu', <String>[
      'lib/fonts/NotoNastaliqUrdu/NotoNastaliqUrdu-Regular.ttf',
      'lib/fonts/NotoNastaliqUrdu/NotoNastaliqUrdu-Bold.ttf',
    ]);
  });

  testWidgets('Urdu sample renders with bundled Nastaliq font', (tester) async {
    tester.view.physicalSize = const Size(480, 240);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final light = CampusCoreTheme.light();
    final theme = CampusCoreTheme.forLocale(light, const Locale('ur'));

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: const ValueKey('urdu-golden'),
                child: Container(
                  width: 400,
                  padding: const EdgeInsets.all(CampusCoreSpacing.x4),
                  color: theme.colorScheme.surface,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      const Text(
                        'حاضری اور فیس کی رپورٹ',
                        style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: CampusCoreSpacing.x2),
                      Text('ٹیسٹ 123', style: theme.textTheme.bodyMedium),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await expectLater(
      find.byKey(const ValueKey('urdu-golden')),
      matchesGoldenFile('goldens/urdu_sample.png'),
    );
  });

  test('bundled font files exist and the family names match the type tokens', () async {
    expect(CampusCoreTypography.urdu, 'Noto Nastaliq Urdu');
    expect(CampusCoreTypography.latin, 'Inter');
    for (final path in <String>[
      'lib/fonts/Inter/Inter-Regular.ttf',
      'lib/fonts/Inter/Inter-SemiBold.ttf',
      'lib/fonts/Inter/Inter-Bold.ttf',
      'lib/fonts/NotoNastaliqUrdu/NotoNastaliqUrdu-Regular.ttf',
      'lib/fonts/NotoNastaliqUrdu/NotoNastaliqUrdu-Bold.ttf',
      'lib/fonts/Inter/OFL.txt',
      'lib/fonts/NotoNastaliqUrdu/OFL.txt',
    ]) {
      expect(await File(path).exists(), isTrue, reason: path);
    }
  });
}
