/// Local ID photo geometry, quality checks and print gating (IC-08).
///
/// Pure Dart so geometry and photo checks can run offline and in tests.
/// The pixel crop/compress step is in `photo_processor.dart`.
import 'dart:math' as math;
import 'dart:typed_data';

const double idCardPhotoMinDpi = 300;
const double idCardPhotoMmPerInch = 25.4;
const double idCardPhotoDefaultFocusY = 0.42;
const double idCardPhotoMinBrightness = 0.25;
const double idCardPhotoMaxBrightness = 0.9;
const double idCardPhotoMinBlurVariance = 25;

class PhotoPipelineException implements Exception {
  const PhotoPipelineException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'PhotoPipelineException($code): $message';
}

/// The physical photo window on the card, in millimetres.
class PhotoWindow {
  const PhotoWindow({required this.widthMm, required this.heightMm})
      : assert(widthMm > 0),
        assert(heightMm > 0);

  final double widthMm;
  final double heightMm;

  double get aspectRatio => widthMm / heightMm;

  /// Smallest pixel width that reaches [dpi] across the window.
  int pixelWidthAt(int dpi) =>
      (widthMm / idCardPhotoMmPerInch * dpi).ceil();

  /// Smallest pixel height that reaches [dpi] across the window.
  int pixelHeightAt(int dpi) =>
      (heightMm / idCardPhotoMmPerInch * dpi).ceil();
}

/// Face bounds reported by the capture guide or a face detector.
/// Values are normalized to 0..1 of the source image.
class PhotoFaceBox {
  const PhotoFaceBox({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final double left;
  final double top;
  final double width;
  final double height;

  double get centerX => left + width / 2;
  double get centerY => top + height / 2;

  bool get isValid =>
      left.isFinite &&
      top.isFinite &&
      width.isFinite &&
      height.isFinite &&
      width > 0 &&
      height > 0;
}

/// Raw RGBA pixels of an image (4 bytes per pixel, row-major).
class PhotoPixels {
  PhotoPixels({required this.width, required this.height, required this.rgba}) {
    if (width <= 0 || height <= 0) {
      throw RangeError('Photo dimensions must be positive');
    }
    if (rgba.length != width * height * 4) {
      throw ArgumentError('RGBA buffer length does not match width and height');
    }
  }

  final int width;
  final int height;
  final Uint8List rgba;
}

/// Crop geometry and effective print resolution.
class PhotoCropPlan {
  const PhotoCropPlan({
    required this.sourceWidthPx,
    required this.sourceHeightPx,
    required this.cropLeftPx,
    required this.cropTopPx,
    required this.cropWidthPx,
    required this.cropHeightPx,
    required this.outputWidthPx,
    required this.outputHeightPx,
    required this.effectiveDpiX,
    required this.effectiveDpiY,
    required this.meetsMinDpi,
  });

  final int sourceWidthPx;
  final int sourceHeightPx;
  final int cropLeftPx;
  final int cropTopPx;
  final int cropWidthPx;
  final int cropHeightPx;

  /// Output size after local downscale; never larger than the source crop.
  final int outputWidthPx;
  final int outputHeightPx;
  final double effectiveDpiX;
  final double effectiveDpiY;
  final bool meetsMinDpi;

  double get effectiveDpi =>
      effectiveDpiX < effectiveDpiY ? effectiveDpiX : effectiveDpiY;
}

class PhotoQuality {
  const PhotoQuality({
    required this.brightness,
    required this.blurVariance,
  });

  /// Mean luma divided by 255 (0..1).
  final double brightness;

  /// Variance of the Laplacian over sampled luma.
  final double blurVariance;

  bool get tooDark => brightness < idCardPhotoMinBrightness;
  bool get tooBright => brightness > idCardPhotoMaxBrightness;
  bool get blurry => blurVariance < idCardPhotoMinBlurVariance;
}

class PhotoCheckResult {
  const PhotoCheckResult({
    required this.ok,
    required this.issues,
    required this.messages,
    required this.crop,
    required this.quality,
  });

  final bool ok;
  final List<String> issues;
  final List<String> messages;
  final PhotoCropPlan crop;
  final PhotoQuality? quality;

  bool get canPrint => ok;
}

/// Computes an aspect-correct crop centred on the face (or the upper-centre
/// default), clamped so the crop stays inside the source image.
PhotoCropPlan computePhotoCrop({
  required int sourceWidthPx,
  required int sourceHeightPx,
  required PhotoWindow window,
  PhotoFaceBox? face,
  double defaultFocusY = idCardPhotoDefaultFocusY,
}) {
  if (sourceWidthPx <= 0 || sourceHeightPx <= 0) {
    throw RangeError('Source dimensions must be positive');
  }
  if (!window.widthMm.isFinite ||
      !window.heightMm.isFinite ||
      window.widthMm <= 0 ||
      window.heightMm <= 0) {
    throw RangeError('Photo window must have finite positive dimensions');
  }
  if (!defaultFocusY.isFinite || defaultFocusY < 0 || defaultFocusY > 1) {
    throw RangeError('defaultFocusY must be between 0 and 1');
  }

  final aspect = window.aspectRatio;
  final sourceAspect = sourceWidthPx / sourceHeightPx;
  double cropWidth;
  double cropHeight;
  if (sourceAspect > aspect) {
    cropHeight = sourceHeightPx.toDouble();
    cropWidth = cropHeight * aspect;
  } else {
    cropWidth = sourceWidthPx.toDouble();
    cropHeight = cropWidth / aspect;
  }

  final useFace = face != null && face.isValid;
  final focusX = (useFace ? face.centerX : 0.5).clamp(0.0, 1.0) * sourceWidthPx;
  final focusY = (useFace ? face.centerY : defaultFocusY).clamp(0.0, 1.0) *
      sourceHeightPx;

  final rawWidth = cropWidth.round().clamp(1, sourceWidthPx);
  final rawHeight = cropHeight.round().clamp(1, sourceHeightPx);
  final maxLeft = sourceWidthPx - rawWidth;
  final maxTop = sourceHeightPx - rawHeight;
  final left = (focusX - rawWidth / 2).round().clamp(0, maxLeft);
  final top = (focusY - rawHeight / 2).round().clamp(0, maxTop);

  final requiredWidth = window.pixelWidthAt(idCardPhotoMinDpi.round());
  final requiredHeight = window.pixelHeightAt(idCardPhotoMinDpi.round());
  final canDownscale = rawWidth >= requiredWidth && rawHeight >= requiredHeight;
  final outputWidth = canDownscale ? requiredWidth : rawWidth;
  final outputHeight = canDownscale ? requiredHeight : rawHeight;

  final dpiX = rawWidth / (window.widthMm / idCardPhotoMmPerInch);
  final dpiY = rawHeight / (window.heightMm / idCardPhotoMmPerInch);
  final meetsMinDpi = dpiX + 0.5 >= idCardPhotoMinDpi &&
      dpiY + 0.5 >= idCardPhotoMinDpi;

  return PhotoCropPlan(
    sourceWidthPx: sourceWidthPx,
    sourceHeightPx: sourceHeightPx,
    cropLeftPx: left,
    cropTopPx: top,
    cropWidthPx: rawWidth,
    cropHeightPx: rawHeight,
    outputWidthPx: outputWidth,
    outputHeightPx: outputHeight,
    effectiveDpiX: dpiX,
    effectiveDpiY: dpiY,
    meetsMinDpi: meetsMinDpi,
  );
}

/// Measures brightness and sharpness over the cropped photo region.
/// Sampling is capped so the check stays fast on large phone photos.
PhotoQuality measurePhotoQuality(
  PhotoPixels pixels,
  PhotoCropPlan crop, {
  int maxSamplesPerSide = 512,
}) {
  if (maxSamplesPerSide <= 0) {
    throw RangeError('maxSamplesPerSide must be positive');
  }
  final maxSide = math.max(crop.cropWidthPx, crop.cropHeightPx);
  final step = math.max(1, (maxSide / maxSamplesPerSide).ceil());
  final gridWidth = math.max(1, (crop.cropWidthPx / step).ceil());
  final gridHeight = math.max(1, (crop.cropHeightPx / step).ceil());
  final luma = Float64List(gridWidth * gridHeight);

  var index = 0;
  var lumaSum = 0.0;
  for (var gy = 0; gy < gridHeight; gy++) {
    final sy = math.min(
      pixels.height - 1,
      crop.cropTopPx + gy * step,
    );
    for (var gx = 0; gx < gridWidth; gx++) {
      final sx = math.min(
        pixels.width - 1,
        crop.cropLeftPx + gx * step,
      );
      final offset = (sy * pixels.width + sx) * 4;
      final value = 0.2126 * pixels.rgba[offset] +
          0.7152 * pixels.rgba[offset + 1] +
          0.0722 * pixels.rgba[offset + 2];
      luma[index++] = value;
      lumaSum += value;
    }
  }
  final count = gridWidth * gridHeight;
  final brightness = count == 0 ? 0.0 : lumaSum / count / 255.0;

  var blurVariance = 0.0;
  if (gridWidth >= 3 && gridHeight >= 3) {
    var lapSum = 0.0;
    var lapSquareSum = 0.0;
    var lapCount = 0;
    for (var gy = 1; gy < gridHeight - 1; gy++) {
      for (var gx = 1; gx < gridWidth - 1; gx++) {
        final center = gy * gridWidth + gx;
        final lap = 4 * luma[center] -
            luma[center - 1] -
            luma[center + 1] -
            luma[center - gridWidth] -
            luma[center + gridWidth];
        lapSum += lap;
        lapSquareSum += lap * lap;
        lapCount++;
      }
    }
    if (lapCount > 0) {
      final meanLap = lapSum / lapCount;
      blurVariance = lapSquareSum / lapCount - meanLap * meanLap;
      if (blurVariance < 0) blurVariance = 0;
    }
  }

  return PhotoQuality(brightness: brightness, blurVariance: blurVariance);
}

/// Runs resolution, consent and optional quality checks for a photo window.
/// Withdrawn guardian consent and resolution below 300 dpi block printing.
PhotoCheckResult validateIdPhoto({
  required int sourceWidthPx,
  required int sourceHeightPx,
  required PhotoWindow window,
  PhotoFaceBox? face,
  PhotoPixels? pixels,
  bool consentWithdrawn = false,
}) {
  if (pixels != null &&
      (pixels.width != sourceWidthPx || pixels.height != sourceHeightPx)) {
    throw ArgumentError('Pixel dimensions do not match the source dimensions');
  }
  final crop = computePhotoCrop(
    sourceWidthPx: sourceWidthPx,
    sourceHeightPx: sourceHeightPx,
    window: window,
    face: face,
  );
  final issues = <String>[];
  final messages = <String>[];

  if (!crop.meetsMinDpi) {
    issues.add('photo_low_resolution');
    messages.add(
      'Photo resolution is ${crop.effectiveDpi.toStringAsFixed(0)} dpi; the minimum is ${idCardPhotoMinDpi.round()} dpi',
    );
  }
  if (consentWithdrawn) {
    issues.add('photo_consent_withdrawn');
    messages.add('Guardian consent is withdrawn; printing is blocked');
  }

  PhotoQuality? quality;
  if (pixels != null) {
    quality = measurePhotoQuality(pixels, crop);
    if (quality.tooDark) {
      issues.add('photo_too_dark');
      messages.add('Photo is too dark; retake with better light');
    }
    if (quality.tooBright) {
      issues.add('photo_too_bright');
      messages.add('Photo is too bright; reduce glare or light');
    }
    if (quality.blurry) {
      issues.add('photo_blurry');
      messages.add('Photo looks blurry; hold steady and retake');
    }
  }

  return PhotoCheckResult(
    ok: issues.isEmpty,
    issues: List<String>.unmodifiable(issues),
    messages: List<String>.unmodifiable(messages),
    crop: crop,
    quality: quality,
  );
}
