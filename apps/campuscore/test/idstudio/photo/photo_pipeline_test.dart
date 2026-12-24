import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:campuscore_app/features/idstudio/photo/photo_pipeline.dart';
import 'package:campuscore_app/features/idstudio/photo/photo_processor.dart';
import 'package:flutter_test/flutter_test.dart';

PhotoPixels solidPixels(int width, int height, int r, int g, int b) {
  final rgba = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    rgba[i * 4] = r;
    rgba[i * 4 + 1] = g;
    rgba[i * 4 + 2] = b;
    rgba[i * 4 + 3] = 255;
  }
  return PhotoPixels(width: width, height: height, rgba: rgba);
}

PhotoPixels checkerPixels(int width, int height, {int cell = 4}) {
  final rgba = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final white = ((x ~/ cell) + (y ~/ cell)).isEven;
      final value = white ? 230 : 25;
      final offset = (y * width + x) * 4;
      rgba[offset] = value;
      rgba[offset + 1] = value;
      rgba[offset + 2] = value;
      rgba[offset + 3] = 255;
    }
  }
  return PhotoPixels(width: width, height: height, rgba: rgba);
}

Future<Uint8List> encodePng(PhotoPixels pixels) async {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels.rgba,
    pixels.width,
    pixels.height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  final image = await completer.future;
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return Uint8List.fromList(
      data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } finally {
    image.dispose();
  }
}

void main() {
  group('photo geometry', () {
    const window = PhotoWindow(widthMm: 22, heightMm: 28);

    test('pixel targets match 300 dpi for the window', () {
      expect(window.pixelWidthAt(300), 260);
      expect(window.pixelHeightAt(300), 331);
    });

    test('face-centred crop keeps the face centred and inside the source', () {
      final wide = computePhotoCrop(
        sourceWidthPx: 2000,
        sourceHeightPx: 2000,
        window: window,
        face: const PhotoFaceBox(
          left: 0.4,
          top: 0.4,
          width: 0.2,
          height: 0.2,
        ),
      );
      expect(wide.cropHeightPx, 2000);
      expect(wide.cropWidthPx, 1571);
      expect(wide.cropLeftPx, 215);
      expect(wide.cropTopPx, 0);
      expect(wide.cropLeftPx >= 0, isTrue);
      expect(wide.cropLeftPx + wide.cropWidthPx <= 2000, isTrue);
      expect(wide.cropTopPx + wide.cropHeightPx <= 2000, isTrue);
      expect(wide.outputWidthPx, 260);
      expect(wide.outputHeightPx, 331);
      expect(wide.meetsMinDpi, isTrue);

      final tall = computePhotoCrop(
        sourceWidthPx: 2000,
        sourceHeightPx: 3000,
        window: window,
        face: const PhotoFaceBox(
          left: 0.4,
          top: 0.45,
          width: 0.2,
          height: 0.2,
        ),
      );
      expect(tall.cropWidthPx, 2000);
      expect(tall.cropHeightPx, 2545);
      expect(tall.cropLeftPx, 0);
      expect(tall.cropTopPx, 378);
      expect(tall.cropTopPx + tall.cropHeightPx <= 3000, isTrue);
    });

    test('crop clamps at the edge when a face is near the border', () {
      final plan = computePhotoCrop(
        sourceWidthPx: 2000,
        sourceHeightPx: 2000,
        window: window,
        face: const PhotoFaceBox(
          left: 0.85,
          top: 0.02,
          width: 0.1,
          height: 0.1,
        ),
      );
      expect(plan.cropLeftPx, 2000 - plan.cropWidthPx);
      expect(plan.cropTopPx, 0);
    });

    test('default crop focuses on the upper centre and never upscales', () {
      final plan = computePhotoCrop(
        sourceWidthPx: 600,
        sourceHeightPx: 600,
        window: window,
      );
      expect(plan.cropWidthPx, 471);
      expect(plan.cropHeightPx, 600);
      expect(plan.cropTopPx, 0);
      expect(plan.outputWidthPx, 260);
      expect(plan.outputHeightPx, 331);
    });
  });

  group('photo checks', () {
    const window = PhotoWindow(widthMm: 22, heightMm: 28);

    test('a small source fails minimum dpi and is not upscaled', () {
      final result = validateIdPhoto(
        sourceWidthPx: 120,
        sourceHeightPx: 150,
        window: window,
      );
      expect(result.ok, isFalse);
      expect(result.canPrint, isFalse);
      expect(result.issues, contains('photo_low_resolution'));
      expect(result.crop.meetsMinDpi, isFalse);
      expect(result.crop.outputWidthPx, result.crop.cropWidthPx);
      expect(result.crop.outputHeightPx, result.crop.cropHeightPx);
      expect(result.messages.any((m) => m.contains('300 dpi')), isTrue);
    });

    test('a high-resolution source meets minimum dpi', () {
      final result = validateIdPhoto(
        sourceWidthPx: 1000,
        sourceHeightPx: 1200,
        window: window,
      );
      expect(result.ok, isTrue);
      expect(result.issues, isEmpty);
      expect(result.crop.meetsMinDpi, isTrue);
      expect(result.crop.effectiveDpi, greaterThanOrEqualTo(300));
    });

    test('withdrawn guardian consent blocks printing', () {
      final result = validateIdPhoto(
        sourceWidthPx: 1000,
        sourceHeightPx: 1200,
        window: window,
        consentWithdrawn: true,
      );
      expect(result.ok, isFalse);
      expect(result.issues, contains('photo_consent_withdrawn'));
      expect(result.canPrint, isFalse);
    });

    test('dark, flat, bright and noisy images produce the expected checks', () {
      const tiny = PhotoWindow(widthMm: 2, heightMm: 2);
      final dark = validateIdPhoto(
        sourceWidthPx: 40,
        sourceHeightPx: 40,
        window: tiny,
        pixels: solidPixels(40, 40, 20, 20, 20),
      );
      expect(dark.issues, contains('photo_too_dark'));
      expect(dark.issues, contains('photo_blurry'));

      final bright = validateIdPhoto(
        sourceWidthPx: 40,
        sourceHeightPx: 40,
        window: tiny,
        pixels: solidPixels(40, 40, 255, 255, 255),
      );
      expect(bright.issues, contains('photo_too_bright'));
      expect(bright.issues, contains('photo_blurry'));

      final sharp = validateIdPhoto(
        sourceWidthPx: 40,
        sourceHeightPx: 40,
        window: tiny,
        pixels: checkerPixels(40, 40),
      );
      expect(sharp.issues, isNot(contains('photo_blurry')));
      expect(sharp.issues, isNot(contains('photo_too_dark')));
      expect(sharp.quality!.blurVariance,
          greaterThan(idCardPhotoMinBlurVariance));
    });
  });

  group('local photo processor', () {
    testWidgets('crops, face-centres and compresses to the 300 dpi window',
        (tester) async {
      await tester.runAsync(() async {
        const window = PhotoWindow(widthMm: 22, heightMm: 28);
        final source = checkerPixels(900, 800, cell: 8);
        final input = await encodePng(source);
        final processed = await processIdPhoto(
          bytes: input,
          window: window,
          face: const PhotoFaceBox(
            left: 0.4,
            top: 0.3,
            width: 0.2,
            height: 0.2,
          ),
        );
        expect(processed.canPrint, isTrue, reason: processed.check.messages.join('; '));
        expect(processed.contentType, 'image/png');
        expect(processed.pixelWidth, 260);
        expect(processed.pixelHeight, 331);
        expect(processed.crop.cropLeftPx, 136);
        expect(processed.crop.cropTopPx, 0);
        expect(processed.bytes, isNotEmpty);
        expect(processed.pixelWidth * processed.pixelHeight, lessThan(900 * 800));

        final codec = await ui.instantiateImageCodec(processed.bytes);
        final frame = await codec.getNextFrame();
        expect(frame.image.width, 260);
        expect(frame.image.height, 331);
        frame.image.dispose();
        codec.dispose();
      });
    });

    testWidgets('blocks low-resolution and withdrawn-consent photos',
        (tester) async {
      await tester.runAsync(() async {
        const window = PhotoWindow(widthMm: 22, heightMm: 28);
        final small = await encodePng(checkerPixels(80, 80, cell: 4));
        final low = await processIdPhoto(bytes: small, window: window);
        expect(low.canPrint, isFalse);
        expect(low.check.issues, contains('photo_low_resolution'));
        expect(low.crop.outputWidthPx, low.crop.cropWidthPx);

        final big = await encodePng(checkerPixels(900, 800, cell: 8));
        final withdrawn = await processIdPhoto(
          bytes: big,
          window: window,
          consentWithdrawn: true,
        );
        expect(withdrawn.canPrint, isFalse);
        expect(withdrawn.check.issues, contains('photo_consent_withdrawn'));
      });
    });

    testWidgets('rejects empty and unreadable bytes', (tester) async {
      await tester.runAsync(() async {
        const window = PhotoWindow(widthMm: 22, heightMm: 28);
        await expectLater(
          processIdPhoto(bytes: Uint8List(0), window: window),
          throwsA(isA<PhotoPipelineException>()
              .having((e) => e.code, 'code', 'empty_photo')),
        );
        await expectLater(
          processIdPhoto(
            bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
            window: window,
          ),
          throwsA(isA<PhotoPipelineException>()
              .having((e) => e.code, 'code', 'decode_failed')),
        );
      });
    });
  });
}
