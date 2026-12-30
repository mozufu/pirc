import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../pot_geometry.g.dart';

/// The 12-point eye geometry of docs/design/flutter-F.md §3, matching the F
/// prototype in 100x100 grid units.
///
/// Every form returns the same number of points in clockwise order starting at
/// the topmost point, so any two forms can be interpolated point by point and
/// converted with [path] without twisting.
abstract final class PotEyes {
  /// Raw, normalized 12-point outline for [form] on the left or right eye.
  ///
  /// The long capsule (`long`) size and the normal eye centers are used, with
  /// the form scale at 1. Unknown forms fall back to `base`, as in the
  /// prototype.
  static List<Offset> points(String form, {required bool left}) {
    final type = PircPotGeometry.eyeTypes['long']!;
    final center = left
        ? PircPotGeometry.eyeLeftCenter
        : PircPotGeometry.eyeRightCenter;
    final raw = _formPoints(
      form,
      center.dx,
      center.dy,
      type.width,
      type.height,
      1,
      left ? 1.0 : -1.0,
    );
    return _normalize(raw);
  }

  /// The 12-point hole of [form]: a circle for `ring`, and for every other
  /// form the centroid of the outline twelve times, which shows nothing. The
  /// hole morphs with the outline, so it opens from the middle of the eye.
  static List<Offset> hole(String form, {required bool left}) {
    if (form == 'ring') {
      final center = left
          ? PircPotGeometry.eyeLeftCenter
          : PircPotGeometry.eyeRightCenter;
      return List<Offset>.unmodifiable(
        _stadium(center.dx, center.dy - 1, _ringHole, _ringHole),
      );
    }
    final outline = points(form, left: left);
    final centroid =
        outline.reduce((a, b) => a + b) / outline.length.toDouble();
    return List<Offset>.unmodifiable(
      List<Offset>.filled(outline.length, centroid),
    );
  }

  static const double _ringHole = 8.4;

  /// Closed smooth path through [points] using the prototype's cyclic
  /// Catmull-Rom cubic conversion, with [hole] left open.
  ///
  /// [points] are not reordered here so an intermediate morph frame keeps its
  /// matching indices.
  static Path path(List<Offset> points, {List<Offset> hole = const []}) {
    final result = Path()..fillType = PathFillType.evenOdd;
    _addSmooth(result, points);
    if (hole.any((point) => point != hole.first)) _addSmooth(result, hole);
    return result;
  }

  static void _addSmooth(Path result, List<Offset> points) {
    final count = points.length;
    if (count == 0) return;
    result.moveTo(points[0].dx, points[0].dy);
    for (var i = 0; i < count; i++) {
      final p0 = points[(i - 1 + count) % count];
      final p1 = points[i];
      final p2 = points[(i + 1) % count];
      final p3 = points[(i + 2) % count];
      final c1x = p1.dx + (p2.dx - p0.dx) / 6;
      final c1y = p1.dy + (p2.dy - p0.dy) / 6;
      final c2x = p2.dx - (p3.dx - p1.dx) / 6;
      final c2y = p2.dy - (p3.dy - p1.dy) / 6;
      result.cubicTo(c1x, c1y, c2x, c2y, p2.dx, p2.dy);
    }
    result.close();
  }

  static List<Offset> _formPoints(
    String form,
    double cx,
    double cy,
    double w,
    double h,
    double s,
    double dir,
  ) {
    switch (form) {
      case 'wide':
      case 'ring':
        return _stadium(cx, cy - 1, 15 * s, 15 * s);
      case 'bean':
        return _stadium(cx, cy + 1, 6.8 * s, 6.8 * s);
      case 'tiny':
        return _stadium(cx, cy, 3, 3);
      case 'line':
        return _stadium(cx, cy + 1, 13 * s, 4.6 * s);
      case 'flat':
        return _stadium(cx, cy + 3, 12 * s, 6 * s);
      case 'small':
        return _stadium(cx, cy + 2, w * 0.58, h * 0.58);
      case 'big':
        return _stadium(cx, cy - 2, w * 1.1, h * 1.1);
      case 'thin':
        return _outline([
          for (final u in const <double>[-1, -0.5, 0, 0.5, 1])
            Offset(cx + 6.8 * u * s, cy - 1.5 * s + 3.2 * s * (1 - u * u)),
        ], 2.8 * s);
      case 'happy':
        return _outline([
          for (final u in const <double>[-1, -0.5, 0, 0.5, 1])
            Offset(cx + 6.6 * u * s, cy + 3.5 * s - 6.4 * s * (1 - u * u)),
        ], 5.4 * s);
      case 'chev':
        return _outline([
          Offset(cx - 4.5 * dir * s, cy - 6 * s),
          Offset(cx - 0.2 * dir * s, cy - 3 * s),
          Offset(cx + 4.5 * dir * s, cy),
          Offset(cx - 0.2 * dir * s, cy + 3 * s),
          Offset(cx - 4.5 * dir * s, cy + 6 * s),
        ], 4.4 * s);
      case 'heart':
        return [
          for (var i = 0; i < 12; i++)
            () {
              final u = math.pi * 2 * i / 12;
              final x = cx + 0.5 * s * 16 * math.pow(math.sin(u), 3).toDouble();
              final y =
                  cy +
                  1.5 * s -
                  0.5 *
                      s *
                      (13 * math.cos(u) -
                          5 * math.cos(2 * u) -
                          2 * math.cos(3 * u) -
                          math.cos(4 * u));
              return Offset(x, y);
            }(),
        ];
      case 'star':
        return [
          for (var i = 0; i < 12; i++)
            () {
              final theta = math.pi * i / 6;
              final r =
                  9.5 *
                  s *
                  (0.3 +
                      0.7 * math.pow(math.cos(2 * theta).abs(), 4).toDouble());
              return Offset(cx + r * math.sin(theta), cy - r * math.cos(theta));
            }(),
        ];
      default:
        return _stadium(cx, cy, w, h);
    }
  }

  static List<Offset> _stadium(double x, double y, double ww, double hh) {
    final r = math.min(ww, hh) / 2;
    final a = ww / 2 - r;
    final b = hh / 2 - r;
    final quarter = math.pi * r / 2;
    final segments = <_EyeSegment>[
      _EyeSegment.line(a, x, y - b - r, 1, 0),
      _EyeSegment.arc(quarter, x + a, y - b, 0),
      _EyeSegment.line(2 * b, x + a + r, y - b, 0, 1),
      _EyeSegment.arc(quarter, x + a, y + b, 1),
      _EyeSegment.line(2 * a, x + a, y + b + r, -1, 0),
      _EyeSegment.arc(quarter, x - a, y + b, 2),
      _EyeSegment.line(2 * b, x - a - r, y + b, 0, -1),
      _EyeSegment.arc(quarter, x - a, y - b, 3),
      _EyeSegment.line(a, x - a, y - b - r, 1, 0),
    ];
    var total = 0.0;
    for (final segment in segments) {
      total += segment.length;
    }
    final result = <Offset>[];
    for (var i = 0; i < 12; i++) {
      var d = total * i / 12;
      for (final segment in segments) {
        if (d <= segment.length + 1e-9) {
          if (segment.arc < 0) {
            result.add(
              Offset(segment.x + segment.dx * d, segment.y + segment.dy * d),
            );
          } else {
            final theta =
                -math.pi / 2 +
                segment.arc * math.pi / 2 +
                (segment.length != 0 ? d / segment.length : 0) * math.pi / 2;
            result.add(
              Offset(
                segment.x + r * math.cos(theta),
                segment.y + r * math.sin(theta),
              ),
            );
          }
          break;
        }
        d -= segment.length;
      }
    }
    return result;
  }

  static List<Offset> _outline(List<Offset> centerline, double thickness) {
    final n = centerline.length;
    final left = <Offset>[];
    final right = <Offset>[];
    final tangents = <Offset>[];
    final half = thickness / 2;
    for (var i = 0; i < n; i++) {
      final p = centerline[math.max(0, i - 1)];
      final q = centerline[math.min(n - 1, i + 1)];
      var tx = q.dx - p.dx;
      var ty = q.dy - p.dy;
      final length = math.sqrt(tx * tx + ty * ty);
      final l = length == 0 ? 1.0 : length;
      tx /= l;
      ty /= l;
      tangents.add(Offset(tx, ty));
      left.add(
        Offset(centerline[i].dx + ty * half, centerline[i].dy - tx * half),
      );
      right.add(
        Offset(centerline[i].dx - ty * half, centerline[i].dy + tx * half),
      );
    }
    final end = centerline[n - 1];
    final start = centerline[0];
    final endTangent = tangents[n - 1];
    final startTangent = tangents[0];
    return [
      ...left,
      Offset(end.dx + endTangent.dx * half, end.dy + endTangent.dy * half),
      ...right.reversed,
      Offset(
        start.dx - startTangent.dx * half,
        start.dy - startTangent.dy * half,
      ),
    ];
  }

  static List<Offset> _normalize(List<Offset> points) {
    var result = points;
    var area = 0.0;
    for (var i = 0; i < result.length; i++) {
      final p = result[i];
      final q = result[(i + 1) % result.length];
      area += p.dx * q.dy - q.dx * p.dy;
    }
    if (area < 0) result = result.reversed.toList();
    var first = 0;
    for (var i = 1; i < result.length; i++) {
      if (result[i].dy < result[first].dy - 1e-6) first = i;
    }
    if (first != 0) {
      result = [...result.skip(first), ...result.take(first)];
    }
    return List<Offset>.unmodifiable(result);
  }
}

class _EyeSegment {
  const _EyeSegment.line(this.length, this.x, this.y, this.dx, this.dy)
    : arc = -1;

  const _EyeSegment.arc(this.length, this.x, this.y, this.arc) : dx = 0, dy = 0;

  final double length;
  final double x;
  final double y;
  final double dx;
  final double dy;
  final int arc;
}
