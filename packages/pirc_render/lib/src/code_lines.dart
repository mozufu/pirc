import 'package:flutter/painting.dart';

final _otherBreaks = RegExp('[\\r\\v\\f\\u0085\\u2028\\u2029]');

/// CSS pre does not allocate a line after a terminal LF. Keep the entire span
/// available to selection and semantics while excluding only that empty line.
int? nativeCodeVisibleLines(
  TextSpan source, {
  required TextScaler textScaler,
  required TextDirection textDirection,
  Locale? locale,
}) {
  final text = source.toPlainText();
  if (!text.endsWith('\n')) return null;
  // Where LF is the only break, its count is the answer without a layout.
  if (!_otherBreaks.hasMatch(text)) {
    final lines = '\n'.allMatches(text).length;
    return lines < 1 ? 1 : lines;
  }
  final painter = TextPainter(
    text: source,
    textDirection: textDirection,
    textScaler: textScaler,
    locale: locale,
  )..layout();
  // Measure actual hard breaks, including Unicode separators. Counting LF
  // alone could truncate visible text containing other native line breaks.
  final count = painter.computeLineMetrics().length - 1;
  painter.dispose();
  return count < 1 ? 1 : count;
}
