import 'dart:math' as math;
import 'dart:ui';

import 'diagram_colors.dart';

enum MermaidFlowNodeShape {
  rectangle,
  rounded,
  diamond,
  circle,
  stadium,
  subroutine,
  cylinder,
  doubleCircle,
  hexagon,
  leanRight,
  leanLeft,
  trapezoid,
  inverseTrapezoid,
  flag;

  /// What opens a label and what may close it, the longest first. The closing
  /// mark decides between the slanted shapes.
  static const brackets = <(String, Map<String, MermaidFlowNodeShape>)>[
    ('(((', {')))': doubleCircle}),
    ('((', {'))': circle}),
    ('([', {'])': stadium}),
    ('[[', {']]': subroutine}),
    ('[(', {')]': cylinder}),
    ('{{', {'}}': hexagon}),
    ('[/', {'/]': leanRight, r'\]': trapezoid}),
    (r'[\', {r'\]': leanLeft, '/]': inverseTrapezoid}),
    ('[', {']': rectangle}),
    ('(', {')': rounded}),
    ('{', {'}': diamond}),
    ('>', {']': flag}),
  ];

  /// The shape called [name] in `A@{ shape: name }`. One that is not known is
  /// a rectangle: its words matter more than its outline.
  static MermaidFlowNodeShape named(String name) => switch (name
      .toLowerCase()) {
    'rounded' || 'event' => rounded,
    'stadium' || 'terminal' || 'pill' => stadium,
    'fr-rect' ||
    'subprocess' ||
    'subproc' ||
    'framed-rectangle' ||
    'subroutine' => subroutine,
    'cyl' ||
    'db' ||
    'database' ||
    'cylinder' ||
    'h-cyl' ||
    'das' ||
    'lin-cyl' ||
    'disk' => cylinder,
    'circle' || 'circ' || 'sm-circ' || 'start' => circle,
    'dbl-circ' || 'double-circle' || 'fr-circ' || 'stop' => doubleCircle,
    'diam' || 'diamond' || 'decision' || 'question' => diamond,
    'hex' || 'hexagon' || 'prepare' => hexagon,
    'lean-r' || 'lean-right' || 'in-out' => leanRight,
    'lean-l' || 'lean-left' || 'out-in' => leanLeft,
    'trap-b' || 'trapezoid' || 'trapezoid-bottom' || 'priority' => trapezoid,
    'trap-t' ||
    'inv-trapezoid' ||
    'trapezoid-top' ||
    'manual' => inverseTrapezoid,
    'odd' || 'flag' => flag,
    _ => rectangle,
  };

  /// The space a label needs around it.
  Size around(Size text) => switch (this) {
    circle => Size.square(math.max(text.width, text.height) + 30),
    doubleCircle => Size.square(math.max(text.width, text.height) + 40),
    diamond => Size.square(text.width + text.height + 30),
    cylinder => Size(text.width + 40, text.height + 44),
    hexagon ||
    leanRight ||
    leanLeft ||
    trapezoid ||
    inverseTrapezoid ||
    flag => Size(text.width + 72, text.height + 30),
    _ => Size(text.width + 60, text.height + 30),
  };

  /// The corners of a shape with straight sides that is not a rectangle.
  List<Offset>? corners(Rect r) {
    final cut = math.min(r.height / 2, r.width / 4);
    return switch (this) {
      diamond => [r.topCenter, r.centerRight, r.bottomCenter, r.centerLeft],
      hexagon => [
        r.topLeft.translate(cut, 0),
        r.topRight.translate(-cut, 0),
        r.centerRight,
        r.bottomRight.translate(-cut, 0),
        r.bottomLeft.translate(cut, 0),
        r.centerLeft,
      ],
      leanRight => [
        r.topLeft.translate(cut, 0),
        r.topRight,
        r.bottomRight.translate(-cut, 0),
        r.bottomLeft,
      ],
      leanLeft => [
        r.topLeft,
        r.topRight.translate(-cut, 0),
        r.bottomRight,
        r.bottomLeft.translate(cut, 0),
      ],
      trapezoid => [
        r.topLeft.translate(cut, 0),
        r.topRight.translate(-cut, 0),
        r.bottomRight,
        r.bottomLeft,
      ],
      inverseTrapezoid => [
        r.topLeft,
        r.topRight,
        r.bottomRight.translate(-cut, 0),
        r.bottomLeft.translate(cut, 0),
      ],
      flag => [
        r.topLeft,
        r.topRight,
        r.bottomRight,
        r.bottomLeft,
        r.centerLeft.translate(cut, 0),
      ],
      _ => null,
    };
  }

  Path outline(Rect r) {
    final corners = this.corners(r);
    if (corners != null) {
      return roundedPolygon(corners, this == diamond ? 10 : 6);
    }
    final path = Path();
    switch (this) {
      case circle || doubleCircle:
        path.addOval(r);
      case cylinder:
        final lid = Radius.elliptical(r.width / 2, _lid);
        path
          ..moveTo(r.left, r.top + _lid)
          ..arcToPoint(r.topRight.translate(0, _lid), radius: lid)
          ..lineTo(r.right, r.bottom - _lid)
          ..arcToPoint(r.bottomLeft.translate(0, -_lid), radius: lid)
          ..close();
      default:
        path.addRRect(
          RRect.fromRectAndRadius(
            r,
            Radius.circular(switch (this) {
              stadium => r.height / 2,
              rounded => 16,
              _ => 8,
            }),
          ),
        );
    }
    return path;
  }

  static const _lid = 8.0;

  /// Lines inside the outline, if the shape has any.
  Path? inner(Rect r) => switch (this) {
    doubleCircle => Path()..addOval(r.deflate(5)),
    subroutine =>
      Path()
        ..moveTo(r.left + 10, r.top)
        ..lineTo(r.left + 10, r.bottom)
        ..moveTo(r.right - 10, r.top)
        ..lineTo(r.right - 10, r.bottom),
    cylinder =>
      Path()
        ..moveTo(r.left, r.top + _lid)
        ..arcToPoint(
          r.topRight.translate(0, _lid),
          radius: Radius.elliptical(r.width / 2, _lid),
          clockwise: false,
        ),
    _ => null,
  };

  /// Where a line from the middle towards [direction] leaves the shape.
  Offset edge(Rect r, Offset direction) {
    final v = direction == Offset.zero ? const Offset(1, 0) : direction;
    if (this == circle || this == doubleCircle) {
      return r.center + v / v.distance * (r.width / 2);
    }
    final corners = this.corners(r);
    if (corners == null) {
      final scale = math.min(
        v.dx == 0 ? double.infinity : r.width / 2 / v.dx.abs(),
        v.dy == 0 ? double.infinity : r.height / 2 / v.dy.abs(),
      );
      return r.center + v * scale;
    }
    var reach = 0.0;
    for (var i = 0; i < corners.length; i++) {
      final a = corners[i] - r.center;
      final side = corners[(i + 1) % corners.length] - corners[i];
      final cross = v.dx * side.dy - v.dy * side.dx;
      if (cross.abs() < 1e-9) continue;
      final t = (a.dx * side.dy - a.dy * side.dx) / cross;
      final along = (a.dx * v.dy - a.dy * v.dx) / cross;
      if (t > 0 && along >= -1e-9 && along <= 1 + 1e-9) {
        reach = math.max(reach, t);
      }
    }
    return r.center + v * reach;
  }
}
