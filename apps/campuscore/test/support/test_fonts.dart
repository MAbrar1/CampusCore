import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the bundled Inter and Noto Nastaliq Urdu files into the test engine.
///
/// Widget tests do not register pubspec fonts by default, so without this the
/// golden renders Ahem test boxes. Call from `setUpAll` in golden tests.
Future<void> loadBundledTestFonts() async {
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final path in paths) {
      final bytes = await File(path).readAsBytes();
      loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  await load('Inter', <String>[
    '../../packages/ui_kit/lib/fonts/Inter/Inter-Regular.ttf',
    '../../packages/ui_kit/lib/fonts/Inter/Inter-SemiBold.ttf',
    '../../packages/ui_kit/lib/fonts/Inter/Inter-Bold.ttf',
  ]);
  await load('Noto Nastaliq Urdu', <String>[
    '../../packages/ui_kit/lib/fonts/NotoNastaliqUrdu/NotoNastaliqUrdu-Regular.ttf',
    '../../packages/ui_kit/lib/fonts/NotoNastaliqUrdu/NotoNastaliqUrdu-Bold.ttf',
  ]);
}

/// Makes sure the golden test runs from the app package root.
void expectAppRootHasBundledFonts() {
  expect(
    File('../../packages/ui_kit/lib/fonts/Inter/Inter-Regular.ttf').existsSync(),
    isTrue,
    reason: 'run flutter test from apps/campuscore',
  );
}
