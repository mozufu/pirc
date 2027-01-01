import 'dart:math' as math;
import 'dart:ui';

/// The quiet colours the diagrams share: the nodes are soft surfaces and only
/// the words are strong. They are the app's tokens, mixed on its page.
abstract final class DiagramColors {
  /// A node: `surface.subtle`.
  static Color fill(bool dark) =>
      dark ? const Color(0xff2c2c2e) : const Color(0xfff1f3f5);

  /// The edge of a node: a little more than `line.strong`.
  static Color border(bool dark) =>
      dark ? const Color(0xff4c4c50) : const Color(0xffcfd4da);

  /// A connection.
  static Color line(bool dark) =>
      dark ? const Color(0xff8a8e94) : const Color(0xff8b9097);

  /// Words: `text.primary`.
  static Color ink(bool dark) =>
      dark ? const Color(0xfff9fafb) : const Color(0xff0f1115);

  /// The strong colour of category [index]: a bar, a line, a branch. Neighbours
  /// stay apart for colour-blind readers, so the order is fixed.
  static Color mark(int index, bool dark) =>
      (dark ? _darkMarks : _lightMarks)[index % 8];

  /// The ground of category [index] behind words in [ink].
  static Color soft(int index, bool dark) => soften(mark(index, dark), dark);

  static Color soften(Color mark, bool dark) =>
      Color.alphaBlend(mark.withValues(alpha: dark ? .4 : .24), label(dark));

  static const _lightMarks = [
    Color(0xff257de0),
    Color(0xfff47230),
    Color(0xff00b894),
    Color(0xfff2a600),
    Color(0xffee7fac),
    Color(0xff008a17),
    Color(0xff6a4ce2),
    Color(0xffec4647),
  ];
  static const _darkMarks = [
    Color(0xff338ced),
    Color(0xffe76624),
    Color(0xff00a888),
    Color(0xffd28e05),
    Color(0xffe24d8b),
    Color(0xff0aac23),
    Color(0xff9887ef),
    Color(0xffeb6263),
  ];

  /// Behind the words on a connection: `surface.layer`.
  static Color label(bool dark) =>
      dark ? const Color(0xff232324) : const Color(0xffffffff);
}

/// The closed shape through [corners], each rounded by [radius] at most.
Path roundedPolygon(List<Offset> corners, double radius) {
  final path = Path();
  for (var i = 0; i < corners.length; i++) {
    final corner = corners[i];
    final before = corners[(i - 1 + corners.length) % corners.length] - corner;
    final after = corners[(i + 1) % corners.length] - corner;
    final cut = math.min(radius, math.min(before.distance, after.distance) / 2);
    final from = corner + before / before.distance * cut;
    final to = corner + after / after.distance * cut;
    i == 0 ? path.moveTo(from.dx, from.dy) : path.lineTo(from.dx, from.dy);
    path.quadraticBezierTo(corner.dx, corner.dy, to.dx, to.dy);
  }
  return path..close();
}
