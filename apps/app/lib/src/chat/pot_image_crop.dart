import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// The largest original picture the Gateway keeps for a pot:
/// `POST /api/images?role=original` accepts at most 8 MiB and 4096 px on
/// either side (`plans/app-ui-f.md` 4.3).
const int potImageMaxBytes = 8 * 1024 * 1024;
const int potImageMaxSide = 4096;

/// The square PNG thumbnail rendered from the original and its composition.
const int potImageThumbnailSize = 512;

/// The initial zoom and its allowed range, relative to the cover scale of the
/// crop mask (1 to 3 times cover).
const double potCropDefaultScale = 1.35;
const double potCropMinScale = 1;
const double potCropMaxScale = 3;
const double potCropWheelStep = 1.06;

/// Brightness is an integer percentage from -50 to +50; the image is scaled
/// by `1 + brightness / 100`, the CSS `brightness()` filter.
const int potCropMinBrightness = -50;
const int potCropMaxBrightness = 50;

/// Crop area and mask geometry from `docs/design/flutter-F.md` section 6.
const double potCropAreaHeight = 360;
const double potCropMaskTop = 40;
const double potCropMaskSize = PircSize.avatarCrop;

/// The fixed dark ground of the crop area, in light and dark themes.
const Color potCropAreaColor = Color(0xFF18191C);

/// The dark veil outside the mask: `rgba(10, 11, 13, 0.62)`.
const Color potCropOverlayColor = Color.fromRGBO(10, 11, 13, 0.62);

/// The six mask shapes offered while adjusting a picture, in design order.
const List<String> potCropShapes = <String>[
  'circle',
  'round',
  'blob',
  'drop',
  'hexagon',
  'cloud',
];

/// The original's content type from its file signature: PNG, JPEG or WebP,
/// the three formats the Gateway accepts. Null for anything else.
String? potImageContentType(Uint8List bytes) {
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4e &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0d &&
      bytes[5] == 0x0a &&
      bytes[6] == 0x1a &&
      bytes[7] == 0x0a) {
    return 'image/png';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xff &&
      bytes[1] == 0xd8 &&
      bytes[2] == 0xff) {
    return 'image/jpeg';
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'image/webp';
  }
  return null;
}

/// The color matrix for [brightness]: RGB multiplied by
/// `1 + brightness / 100`, alpha unchanged.
ColorFilter potCropBrightnessFilter(int brightness) {
  final clamped = brightness.clamp(potCropMinBrightness, potCropMaxBrightness);
  final k = 1 + clamped / 100;
  return ColorFilter.matrix(<double>[
    k,
    0,
    0,
    0,
    0,
    0,
    k,
    0,
    0,
    0,
    0,
    0,
    k,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);
}

/// The captured crop area's 280 px mask, horizontally centred under a 40 px
/// top edge. Narrower areas shrink the mask to fit.
Rect potCropMaskRect(double areaWidth) {
  final side = math.min(potCropMaskSize, math.max(0.0, areaWidth));
  return Rect.fromLTWH((areaWidth - side) / 2, potCropMaskTop, side, side);
}

/// Where the original picture sits under the crop mask for one composition.
///
/// `centerX` and `centerY` are the original picture's point, as a fraction
/// of its width and height, placed at the mask's centre. [scale] is the zoom
/// relative to the cover scale. The picture is always clamped to cover the
/// mask, so no background shows through, and the returned [centerX] and
/// [centerY] are the clamped values to store.
@immutable
class PotCropMetrics {
  const PotCropMetrics({
    required this.maskRect,
    required this.imageWidth,
    required this.imageHeight,
    required this.scale,
    required this.centerX,
    required this.centerY,
    required this.displayWidth,
    required this.displayHeight,
    required this.left,
    required this.top,
  });

  final Rect maskRect;
  final double imageWidth;
  final double imageHeight;

  /// The effective zoom, clamped to 1 to 3 times cover.
  final double scale;

  /// The clamped original point shown at the mask's centre, 0 to 1.
  final double centerX;
  final double centerY;

  final double displayWidth;
  final double displayHeight;

  /// The picture's displayed top-left corner in the crop area.
  final double left;
  final double top;

  Rect get imageRect => Rect.fromLTWH(left, top, displayWidth, displayHeight);
}

double _clampDouble(double value, double lower, double upper) =>
    value < lower ? lower : (value > upper ? upper : value);

/// Resolves the displayed picture rectangle for [centerX], [centerY] and
/// [scale] and clamps it to cover [maskRect].
PotCropMetrics potCropMetrics({
  required double imageWidth,
  required double imageHeight,
  required double centerX,
  required double centerY,
  required double scale,
  required Rect maskRect,
}) {
  if (!(imageWidth > 0) ||
      !(imageHeight > 0) ||
      maskRect.width <= 0 ||
      maskRect.height <= 0) {
    return PotCropMetrics(
      maskRect: maskRect,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      scale: scale.clamp(potCropMinScale, potCropMaxScale).toDouble(),
      centerX: centerX.clamp(0.0, 1.0).toDouble(),
      centerY: centerY.clamp(0.0, 1.0).toDouble(),
      displayWidth: 0,
      displayHeight: 0,
      left: maskRect.left,
      top: maskRect.top,
    );
  }
  final effectiveScale = scale.isFinite
      ? _clampDouble(scale, potCropMinScale, potCropMaxScale)
      : potCropMinScale;
  final cover = math.max(
    maskRect.width / imageWidth,
    maskRect.height / imageHeight,
  );
  final displayWidth = imageWidth * cover * effectiveScale;
  final displayHeight = imageHeight * cover * effectiveScale;

  final minLeft = maskRect.right - displayWidth;
  final maxLeft = maskRect.left;
  final minTop = maskRect.bottom - displayHeight;
  final maxTop = maskRect.top;

  final rawCenterX = centerX.isFinite ? _clampDouble(centerX, 0.0, 1.0) : 0.5;
  final rawCenterY = centerY.isFinite ? _clampDouble(centerY, 0.0, 1.0) : 0.5;
  final left = _clampDouble(
    maskRect.center.dx - rawCenterX * displayWidth,
    minLeft,
    maxLeft,
  );
  final top = _clampDouble(
    maskRect.center.dy - rawCenterY * displayHeight,
    minTop,
    maxTop,
  );
  final clampedCenterX = _clampDouble(
    (maskRect.center.dx - left) / displayWidth,
    0.0,
    1.0,
  );
  final clampedCenterY = _clampDouble(
    (maskRect.center.dy - top) / displayHeight,
    0.0,
    1.0,
  );
  return PotCropMetrics(
    maskRect: maskRect,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
    scale: effectiveScale,
    centerX: clampedCenterX,
    centerY: clampedCenterY,
    displayWidth: displayWidth,
    displayHeight: displayHeight,
    left: left,
    top: top,
  );
}

/// Applies a drag and/or pinch to a starting composition.
///
/// The picture point under [focalStart] moves with [focalNow], and the zoom
/// changes about that focal point by `newScale / startScale`: the design's
/// formula `new position = centre - (centre - old position) * newScale /
/// oldScale`, with the focal point as the centre. The result is clamped to
/// cover the mask.
PotCropMetrics potCropTransformed({
  required double imageWidth,
  required double imageHeight,
  required double startCenterX,
  required double startCenterY,
  required double startScale,
  required double newScale,
  required Offset focalStart,
  required Offset focalNow,
  required Rect maskRect,
}) {
  final start = potCropMetrics(
    imageWidth: imageWidth,
    imageHeight: imageHeight,
    centerX: startCenterX,
    centerY: startCenterY,
    scale: startScale,
    maskRect: maskRect,
  );
  final scale = newScale.isFinite
      ? _clampDouble(newScale, potCropMinScale, potCropMaxScale)
      : start.scale;
  final ratio = scale / start.scale;
  final left = focalNow.dx - (focalStart.dx - start.left) * ratio;
  final top = focalNow.dy - (focalStart.dy - start.top) * ratio;
  final centerX = start.displayWidth > 0
      ? (maskRect.center.dx - left) / (start.displayWidth * ratio)
      : 0.5;
  final centerY = start.displayHeight > 0
      ? (maskRect.center.dy - top) / (start.displayHeight * ratio)
      : 0.5;
  return potCropMetrics(
    imageWidth: imageWidth,
    imageHeight: imageHeight,
    centerX: centerX,
    centerY: centerY,
    scale: scale,
    maskRect: maskRect,
  );
}

/// Draws the finished square composition (without the shape mask) into a
/// picture and encodes it as PNG. [size] is 512 for the stored thumbnail and
/// 256 for live previews.
Future<ui.Image> renderPotCropImage(
  ui.Image source, {
  required double centerX,
  required double centerY,
  required double scale,
  required int brightness,
  int size = potImageThumbnailSize,
  ui.FilterQuality quality = ui.FilterQuality.high,
}) async {
  final width = source.width.toDouble();
  final height = source.height.toDouble();
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
  );
  if (width > 0 && height > 0) {
    final metrics = potCropMetrics(
      imageWidth: width,
      imageHeight: height,
      centerX: centerX,
      centerY: centerY,
      scale: scale,
      maskRect: Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    );
    final paint = ui.Paint()
      ..filterQuality = quality
      ..isAntiAlias = true
      ..colorFilter = potCropBrightnessFilter(brightness);
    canvas.drawImageRect(
      source,
      Rect.fromLTWH(0, 0, width, height),
      metrics.imageRect,
      paint,
    );
  }
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(size, size);
  } finally {
    picture.dispose();
  }
}

/// The 512 x 512 PNG thumbnail of [source] with the stored composition,
/// without baking in the mask shape.
Future<Uint8List> renderPotImageThumbnail(
  ui.Image source, {
  required double centerX,
  required double centerY,
  required double scale,
  required int brightness,
}) async {
  final image = await renderPotCropImage(
    source,
    centerX: centerX,
    centerY: centerY,
    scale: scale,
    brightness: brightness,
    size: potImageThumbnailSize,
    quality: ui.FilterQuality.high,
  );
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      throw StateError('The thumbnail could not be encoded as PNG.');
    }
    return Uint8List.fromList(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } finally {
    image.dispose();
  }
}
