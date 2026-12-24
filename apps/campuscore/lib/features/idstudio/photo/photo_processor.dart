/// Local ID photo crop, face-centre and compress step (IC-08).
///
/// Decodes an uploaded or captured photo with Flutter's image codec, crops it
/// with `computePhotoCrop`, downscales to the 300 dpi photo window when the
/// source has enough pixels, and re-encodes as PNG so metadata is not kept.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'photo_pipeline.dart';

class ProcessedIdPhoto {
  const ProcessedIdPhoto({
    required this.bytes,
    required this.contentType,
    required this.pixelWidth,
    required this.pixelHeight,
    required this.check,
  });

  final Uint8List bytes;
  final String contentType;
  final int pixelWidth;
  final int pixelHeight;
  final PhotoCheckResult check;

  PhotoCropPlan get crop => check.crop;
  PhotoQuality? get quality => check.quality;

  /// False when resolution, consent or quality checks block printing.
  bool get canPrint => check.canPrint;
}

/// Crops, face-centres, locally compresses and validates one ID photo.
///
/// Throws [PhotoPipelineException] when the bytes are empty or cannot be
/// decoded. Validation failures are returned in [ProcessedIdPhoto.check]
/// instead of thrown, so the caller can show the reason and block printing.
Future<ProcessedIdPhoto> processIdPhoto({
  required Uint8List bytes,
  required PhotoWindow window,
  PhotoFaceBox? face,
  bool consentWithdrawn = false,
  bool includeQualityChecks = true,
}) async {
  if (bytes.isEmpty) {
    throw const PhotoPipelineException('empty_photo', 'Photo bytes are empty');
  }

  ui.Codec codec;
  try {
    codec = await ui.instantiateImageCodec(bytes);
  } catch (_) {
    throw const PhotoPipelineException(
      'decode_failed',
      'Photo is not a readable image',
    );
  }

  try {
    final frame = await codec.getNextFrame();
    final source = frame.image;
    try {
      PhotoPixels? pixels;
      if (includeQualityChecks) {
        final raw = await source.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (raw == null) {
          throw const PhotoPipelineException(
            'decode_failed',
            'Photo has no readable pixels',
          );
        }
        pixels = PhotoPixels(
          width: source.width,
          height: source.height,
          rgba: raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
        );
      }

      final check = validateIdPhoto(
        sourceWidthPx: source.width,
        sourceHeightPx: source.height,
        window: window,
        face: face,
        pixels: pixels,
        consentWithdrawn: consentWithdrawn,
      );
      final crop = check.crop;

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final sourceRect = ui.Rect.fromLTWH(
        crop.cropLeftPx.toDouble(),
        crop.cropTopPx.toDouble(),
        crop.cropWidthPx.toDouble(),
        crop.cropHeightPx.toDouble(),
      );
      final targetRect = ui.Rect.fromLTWH(
        0,
        0,
        crop.outputWidthPx.toDouble(),
        crop.outputHeightPx.toDouble(),
      );
      canvas.drawImageRect(
        source,
        sourceRect,
        targetRect,
        ui.Paint()
          ..filterQuality = ui.FilterQuality.high
          ..isAntiAlias = true,
      );
      final picture = recorder.endRecording();
      ui.Image output;
      try {
        output = await picture.toImage(crop.outputWidthPx, crop.outputHeightPx);
      } finally {
        picture.dispose();
      }
      try {
        final png = await output.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) {
          throw const PhotoPipelineException(
            'encode_failed',
            'Photo could not be encoded',
          );
        }
        final encoded = Uint8List.fromList(
          png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        );
        return ProcessedIdPhoto(
          bytes: encoded,
          contentType: 'image/png',
          pixelWidth: output.width,
          pixelHeight: output.height,
          check: check,
        );
      } finally {
        output.dispose();
      }
    } finally {
      source.dispose();
    }
  } finally {
    codec.dispose();
  }
}
