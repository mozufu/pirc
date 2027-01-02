import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../platform/files.dart';
import 'jpeg.dart';

/// The most pixels a picture is edited with: a photo of 12 megapixels, about
/// 50 MB while it is open. A larger one is scaled down as it is read, and the
/// result is never larger.
const int pictureEditMaxPixels = 4096 * 3072;
const int pictureEditMaxSide = 4096;

/// A line drawn on a picture. Points and width are in pixels of the picture
/// as it was read, so a line keeps its place whatever is cropped or turned.
@immutable
class PictureLine {
  const PictureLine({
    required this.points,
    required this.color,
    required this.width,
  });

  final List<Offset> points;
  final Color color;
  final double width;

  void paint(Canvas canvas) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (points.length == 1) {
      canvas.drawCircle(points.single, width / 2, Paint()..color = color);
      return;
    }
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length - 1; i++) {
      final end = (points[i] + points[i + 1]) / 2;
      path.quadraticBezierTo(points[i].dx, points[i].dy, end.dx, end.dy);
    }
    path.lineTo(points.last.dx, points.last.dy);
    canvas.drawPath(path, paint);
  }
}

/// What was done to a picture. The picture itself is never changed, so every
/// step can be taken back, also after "Done".
@immutable
class PictureEdit {
  const PictureEdit({
    this.turns = 0,
    this.crop,
    this.shape,
    this.lines = const [],
  });

  /// Nothing was done.
  static const none = PictureEdit();

  /// Quarter turns to the right, 0 to 3.
  final int turns;

  /// The part that is kept, in pixels of the picture as it was read; null for
  /// all of it.
  final Rect? crop;

  /// Width over height that [crop] keeps while it is changed, before
  /// [turns]; null for free corners.
  final double? shape;
  final List<PictureLine> lines;

  /// Whether the picture is sent as it was.
  bool get isNone => turns == 0 && crop == null && lines.isEmpty;

  PictureEdit turned() => PictureEdit(
    turns: (turns + 1) % 4,
    crop: crop,
    shape: shape,
    lines: lines,
  );

  PictureEdit cropped(Rect? crop, {required double? shape}) =>
      PictureEdit(turns: turns, crop: crop, shape: shape, lines: lines);

  PictureEdit drawn(PictureLine line) => PictureEdit(
    turns: turns,
    crop: crop,
    shape: shape,
    lines: [...lines, line],
  );

  @override
  bool operator ==(Object other) =>
      other is PictureEdit &&
      other.turns == turns &&
      other.crop == crop &&
      other.shape == shape &&
      listEquals(other.lines, lines);

  @override
  int get hashCode => Object.hash(turns, crop, shape, Object.hashAll(lines));
}

/// The steps of an edit, for undo and redo across all tools.
class PictureHistory {
  PictureHistory(PictureEdit start) : _steps = [start];

  final List<PictureEdit> _steps;
  int _at = 0;

  PictureEdit get now => _steps[_at];
  bool get canUndo => _at > 0;
  bool get canRedo => _at < _steps.length - 1;

  void add(PictureEdit next) {
    if (next == now) return;
    _steps
      ..removeRange(_at + 1, _steps.length)
      ..add(next);
    _at++;
  }

  void undo() {
    if (canUndo) _at--;
  }

  void redo() {
    if (canRedo) _at++;
  }
}

/// Where the picture stands on a surface: it is turned, [part] of it (in its
/// own pixels) is scaled by [scale], and the part's middle is at [center].
@immutable
class PicturePlace {
  const PicturePlace({
    required this.turns,
    required this.part,
    required this.scale,
    required this.center,
  });

  /// [part] as large as [area] allows, then [zoom] times as large and moved by
  /// [pan].
  factory PicturePlace.fit({
    required int turns,
    required Rect part,
    required Rect area,
    double zoom = 1,
    Offset pan = Offset.zero,
  }) {
    final shown = turns.isOdd ? part.size.flipped : part.size;
    return PicturePlace(
      turns: turns,
      part: part,
      scale:
          math.min(area.width / shown.width, area.height / shown.height) * zoom,
      center: area.center + pan,
    );
  }

  final int turns;
  final Rect part;
  final double scale;
  final Offset center;

  Offset _turn(Offset o, int turns) => switch (turns % 4) {
    1 => Offset(-o.dy, o.dx),
    2 => -o,
    3 => Offset(o.dy, -o.dx),
    _ => o,
  };

  Offset toSurface(Offset picture) =>
      center + _turn(picture - part.center, turns) * scale;

  Offset toPicture(Offset surface) =>
      part.center + _turn((surface - center) / scale, 4 - turns);

  Rect rectToSurface(Rect picture) => Rect.fromPoints(
    toSurface(picture.topLeft),
    toSurface(picture.bottomRight),
  );

  Rect rectToPicture(Rect surface) => Rect.fromPoints(
    toPicture(surface.topLeft),
    toPicture(surface.bottomRight),
  );

  /// Draws [image] and [lines], in the picture's own pixels.
  void paint(
    Canvas canvas,
    ui.Image image,
    List<PictureLine> lines, {
    FilterQuality quality = FilterQuality.medium,
  }) {
    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..rotate(turns * math.pi / 2)
      ..scale(scale)
      ..translate(-part.center.dx, -part.center.dy)
      ..clipRect(
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      )
      ..drawImage(
        image,
        Offset.zero,
        Paint()
          ..filterQuality = quality
          ..isAntiAlias = false,
      );
    for (final line in lines) {
      line.paint(canvas);
    }
    canvas.restore();
  }
}

/// [bytes] as pixels, turned upright as the camera meant it and no larger
/// than [pictureEditMaxPixels]. Throws when it is not a picture.
Future<ui.Image> readPicture(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: pictureEditSize,
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

/// The size a picture of [width] by [height] is edited at.
ui.TargetImageSize pictureEditSize(int width, int height) {
  final scale = math.min(
    math.min(1.0, math.sqrt(pictureEditMaxPixels / (width * height))),
    pictureEditMaxSide / math.max(width, height),
  );
  return ui.TargetImageSize(
    width: math.max(1, (width * scale).floor()),
    height: math.max(1, (height * scale).floor()),
  );
}

/// A picture to send: its bytes and what they are.
typedef PictureFile = ({Uint8List bytes, String mimeType});

/// What an edit gives: the steps, and the picture they make. Without any step
/// there is no [file]: the picture is the one that was opened.
typedef EditedPicture = ({PictureEdit edit, PictureFile? file});

/// [name] with the extension of [mimeType], where it has another one.
String pictureFileName(String name, String mimeType) {
  final extensions = mimeType == 'image/jpeg' ? ['jpg', 'jpeg'] : ['png'];
  final dot = name.lastIndexOf('.');
  final extension = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  if (extensions.contains(extension)) return name;
  final known = const {
    'png', 'jpg', 'jpeg', 'webp', 'gif', //
  }.contains(extension);
  return '${known ? name.substring(0, dot) : name}.${extensions.first}';
}

/// The finished picture: [edit] applied to [source], within [maxBytes].
///
/// A photo stays a JPEG; a drawing or a screenshot stays a PNG unless it is
/// too large. Neither holds anything of the original file but its picture.
Future<PictureFile> renderPicture(
  ui.Image source,
  PictureEdit edit, {
  required String mimeType,
  int maxBytes = FilesPlatform.maxFileBytes,
}) async {
  final whole = Rect.fromLTWH(
    0,
    0,
    source.width.toDouble(),
    source.height.toDouble(),
  );
  final part = (edit.crop ?? whole).intersect(whole);
  final size = edit.turns.isOdd ? part.size.flipped : part.size;
  for (var scale = 1.0; ; scale *= 0.7) {
    final width = math.max(1, (size.width * scale).round());
    final height = math.max(1, (size.height * scale).round());
    final recorder = ui.PictureRecorder();
    final area = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    final canvas = Canvas(recorder, area);
    PicturePlace.fit(
      turns: edit.turns,
      part: part,
      area: area,
    ).paint(canvas, source, edit.lines, quality: FilterQuality.high);
    final recorded = recorder.endRecording();
    final ui.Image image;
    try {
      image = await recorded.toImage(width, height);
    } finally {
      recorded.dispose();
    }
    try {
      final file = await _encode(image, mimeType, maxBytes);
      if (file != null) return file;
    } finally {
      image.dispose();
    }
    if (width == 1 && height == 1) {
      throw StateError('A picture of one pixel is larger than $maxBytes.');
    }
  }
}

/// [image] in the best type that fits [maxBytes], or null.
Future<PictureFile?> _encode(
  ui.Image image,
  String mimeType,
  int maxBytes,
) async {
  Future<Uint8List> read(ui.ImageByteFormat format) async {
    final data = await image.toByteData(format: format);
    if (data == null) throw StateError('The picture could not be written.');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  Uint8List? pixels;
  Future<bool> opaque() async {
    final all = pixels ??= await read(ui.ImageByteFormat.rawStraightRgba);
    for (var i = 3; i < all.length; i += 4) {
      if (all[i] != 255) return false;
    }
    return true;
  }

  // A WebP is a photo or a drawing; one without transparency is taken for a
  // photo, which a PNG would make many times as large.
  final photo =
      mimeType == 'image/jpeg' || mimeType == 'image/webp' && await opaque();
  if (!photo) {
    final png = await read(ui.ImageByteFormat.png);
    if (png.length <= maxBytes) return (bytes: png, mimeType: 'image/png');
    if (!await opaque()) return null;
  }
  final rgba = pixels ?? await read(ui.ImageByteFormat.rawStraightRgba);
  for (final quality in [90, 75]) {
    final jpeg = await _jpeg((
      rgba: rgba,
      width: image.width,
      height: image.height,
      quality: quality,
    ));
    if (jpeg.length <= maxBytes) return (bytes: jpeg, mimeType: 'image/jpeg');
  }
  return null;
}

typedef _JpegJob = ({Uint8List rgba, int width, int height, int quality});

Uint8List _jpegNow(_JpegJob job) =>
    encodeJpeg(job.rgba, job.width, job.height, quality: job.quality);

Future<Uint8List> _jpeg(_JpegJob job) async {
  if (!kIsWeb) return compute(_jpegNow, job);
  // The Web has one thread: the page gets a turn between the rows.
  final writer = JpegWriter(
    job.rgba,
    job.width,
    job.height,
    quality: job.quality,
  );
  final watch = Stopwatch()..start();
  while (!writer.done) {
    writer.writeRows();
    if (watch.elapsedMilliseconds > 12) {
      await Future<void>.delayed(Duration.zero);
      watch.reset();
    }
  }
  return writer.finish();
}

/// Whether [bytes] are a picture that moves: a GIF, PNG or WebP of several
/// frames. Editing would keep only the first.
bool isMovingPicture(Uint8List bytes) {
  bool at(int index, String text) {
    if (bytes.length < index + text.length) return false;
    for (var i = 0; i < text.length; i++) {
      if (bytes[index + i] != text.codeUnitAt(i)) return false;
    }
    return true;
  }

  if (at(0, 'GIF8')) return _gifFrames(bytes) > 1;
  if (at(0, 'RIFF') && at(8, 'WEBP')) {
    return at(12, 'VP8X') && bytes.length > 20 && bytes[20] & 0x02 != 0;
  }
  if (at(1, 'PNG')) {
    final data = ByteData.sublistView(bytes);
    // `acTL` comes before the first picture data.
    for (var i = 8; i + 8 <= bytes.length; i += 12 + data.getUint32(i)) {
      if (at(i + 4, 'acTL')) return true;
      if (at(i + 4, 'IDAT')) return false;
    }
  }
  return false;
}

/// How many frames a GIF has, counted up to two.
int _gifFrames(Uint8List bytes) {
  if (bytes.length < 13) return 0;
  int colors(int flags) => flags & 0x80 == 0 ? 0 : 3 << ((flags & 7) + 1);
  var i = 13 + colors(bytes[10]);
  var frames = 0;
  void skipBlocks() {
    while (i < bytes.length && bytes[i] != 0) {
      i += bytes[i] + 1;
    }
    i++;
  }

  while (i < bytes.length && frames < 2) {
    switch (bytes[i]) {
      case 0x21: // An extension.
        i += 2;
        skipBlocks();
      case 0x2C: // A frame.
        frames++;
        if (i + 9 >= bytes.length) return frames;
        i += 10 + colors(bytes[i + 9]) + 1;
        skipBlocks();
      default: // The end, or damaged.
        return frames;
    }
  }
  return frames;
}
