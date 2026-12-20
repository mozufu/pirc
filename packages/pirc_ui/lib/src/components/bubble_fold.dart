part of 'bubble.dart';

/// Measurement of one bubble body at an actual content width and text style.
///
/// The preview always ends on a whole visual line. The fit is decided by the
/// actual laid-out line count, not by characters or a guessed line width.
class _BubbleFoldLayout {
  const _BubbleFoldLayout({
    required this.plainText,
    required this.limitLines,
    required this.overflows,
    required this.previewCut,
    required this.previewText,
    required this.previewHeight,
    required this.estimatedFullHeight,
    required this.lineHeight,
  });

  final String plainText;
  final int limitLines;
  final bool overflows;

  /// UTF-16 offset in [plainText] where the collapsed preview ends.
  final int previewCut;
  final String previewText;
  final double previewHeight;

  /// Cheap estimate used only to choose the fold motion; the full body is
  /// never laid out early just to estimate its height.
  final double estimatedFullHeight;
  final double lineHeight;
}

String _plainBubbleText(Object text) {
  if (text is String) return text;
  if (text is InlineSpan) {
    return text.toPlainText(includeSemanticsLabels: false);
  }
  return '$text';
}

bool _sameBubbleText(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is String && b is String) return a == b;
  if (a is InlineSpan && b is InlineSpan) return a == b;
  return false;
}

({int total, int preview}) _bubbleGraphemeCounts(String text, int previewCut) {
  var total = 0;
  var preview = 0;
  var offset = 0;
  for (final cluster in text.characters) {
    total++;
    offset += cluster.length;
    if (offset <= previewCut) preview++;
  }
  return (total: total, preview: preview);
}

int _graphemeCutOffset(String text, int graphemeCount) {
  if (graphemeCount <= 0) return 0;
  var count = 0;
  var offset = 0;
  for (final cluster in text.characters) {
    if (count >= graphemeCount) break;
    offset += cluster.length;
    count++;
  }
  return offset;
}

int _floorGraphemeOffset(String text, int offset) {
  if (offset <= 0) return 0;
  if (offset >= text.length) return text.length;
  var end = 0;
  for (final cluster in text.characters) {
    final next = end + cluster.length;
    if (next > offset) break;
    end = next;
  }
  return end;
}

/// Slice `[start, end)` out of a [String] or an [InlineSpan] by UTF-16
/// offsets. Styles, recognizers and whole placeholder blocks are preserved.
Object _sliceBubbleText(Object text, int start, int end, String plainText) {
  final from = start.clamp(0, plainText.length);
  final to = end.clamp(from, plainText.length);
  if (from == 0 && to == plainText.length) return text;
  if (text is String) return text.substring(from, to);
  if (text is InlineSpan) {
    final slicer = _InlineSpanSlicer(from, to);
    return slicer.slice(text) ?? const TextSpan(text: '');
  }
  return plainText.substring(from, to);
}

class _InlineSpanSlicer {
  _InlineSpanSlicer(this.start, this.end);

  final int start;
  final int end;
  int _offset = 0;

  InlineSpan? slice(InlineSpan span, {FontWeight? inheritedWeight}) {
    if (span is PlaceholderSpan) {
      final from = _offset;
      _offset += 1;
      if (from >= end || _offset <= start) return null;
      // A widget/block placeholder is always kept whole.
      return span;
    }
    if (span is TextSpan) {
      final weight = span.style?.fontWeight ?? inheritedWeight;
      final ownText = span.text;
      final hasChildren = span.children != null && span.children!.isNotEmpty;
      final atomic =
          span.recognizer != null ||
          (!hasChildren &&
              ownText != null &&
              ownText.isNotEmpty &&
              weight != null &&
              weight.value >= FontWeight.w600.value);
      if (atomic) {
        final length = span
            .toPlainText(
              includeSemanticsLabels: false,
              includePlaceholders: true,
            )
            .length;
        final from = _offset;
        final to = _offset + length;
        _offset = to;
        if (from >= end || to <= start) return null;
        // Never split a clickable link or a styled mention/at span at the
        // preview or reveal cutoff.
        if (from >= start && to <= end) return span;
        return null;
      }
      String? text;
      if (ownText != null && ownText.isNotEmpty) {
        final from = _offset;
        final to = _offset + ownText.length;
        _offset = to;
        final a = math.max(from, start);
        final b = math.min(to, end);
        if (a < b) text = ownText.substring(a - from, b - from);
      }
      final children = <InlineSpan>[];
      final sourceChildren = span.children;
      if (sourceChildren != null) {
        for (final child in sourceChildren) {
          final sliced = slice(child, inheritedWeight: weight);
          if (sliced != null) children.add(sliced);
        }
      }
      if (text == null && children.isEmpty) return null;
      return TextSpan(
        text: text,
        children: children.isEmpty ? null : children,
        style: span.style,
        recognizer: span.recognizer,
        mouseCursor: span.mouseCursor,
        onEnter: span.onEnter,
        onExit: span.onExit,
        semanticsLabel: span.semanticsLabel,
        semanticsIdentifier: span.semanticsIdentifier,
        locale: span.locale,
        spellOut: span.spellOut,
      );
    }
    // Unknown inline spans are treated as one atomic block.
    final plain = span.toPlainText(
      includeSemanticsLabels: false,
      includePlaceholders: true,
    );
    final from = _offset;
    final to = _offset + plain.length;
    _offset = to;
    if (from >= end || to <= start) return null;
    return span;
  }
}

List<PlaceholderDimensions> _bubblePlaceholderDimensions(
  InlineSpan span,
  double fallbackSize,
) {
  final result = <PlaceholderDimensions>[];
  void visit(InlineSpan node) {
    if (node is WidgetSpan) {
      var width = fallbackSize;
      var height = fallbackSize;
      final child = node.child;
      if (child is SizedBox) {
        width = child.width ?? width;
        height = child.height ?? height;
      }
      result.add(
        PlaceholderDimensions(
          size: Size(width, height),
          alignment: node.alignment,
          baseline: node.baseline,
        ),
      );
      return;
    }
    if (node is PlaceholderSpan) {
      result.add(
        PlaceholderDimensions(
          size: Size(fallbackSize, fallbackSize),
          alignment: node.alignment,
          baseline: node.baseline,
        ),
      );
      return;
    }
    if (node is TextSpan) {
      for (final child in node.children ?? const <InlineSpan>[]) {
        visit(child);
      }
    }
  }

  visit(span);
  return result;
}

TextSpan _applyBubbleSpacingOverrides(TextSpan span, TextStyle override) {
  return TextSpan(
    text: span.text,
    children: span.children?.map((child) {
      if (child is TextSpan) {
        return _applyBubbleSpacingOverrides(child, override);
      }
      return child;
    }).toList(),
    style: span.style?.merge(override) ?? override,
    recognizer: span.recognizer,
    mouseCursor: span.mouseCursor,
    onEnter: span.onEnter,
    onExit: span.onExit,
    semanticsLabel: span.semanticsLabel,
    semanticsIdentifier: span.semanticsIdentifier,
    locale: span.locale,
    spellOut: span.spellOut,
  );
}

int _bubbleMaxLines(double viewportHeight, double lineHeight) {
  const minLines = PircThresholds.collapseMinLines;
  const maxLines = PircThresholds.collapseMaxLines;
  if (!lineHeight.isFinite || lineHeight <= 0) return maxLines;
  final available = viewportHeight.isFinite && viewportHeight > 0
      ? viewportHeight * PircThresholds.collapseHeight
      : 0.0;
  final byHeight = (available / lineHeight).floor();
  return byHeight.clamp(minLines, maxLines);
}

TextStyle _resolveBubbleStyle(
  BuildContext context,
  TextStyle style, {
  required TextStyle spacingOverride,
}) {
  final defaultTextStyle = DefaultTextStyle.of(context);
  var effective = style.inherit ? defaultTextStyle.style.merge(style) : style;
  if (MediaQuery.boldTextOf(context)) {
    effective = effective.merge(const TextStyle(fontWeight: FontWeight.bold));
  }
  if (spacingOverride.height != null ||
      spacingOverride.letterSpacing != null ||
      spacingOverride.wordSpacing != null) {
    effective = effective.merge(spacingOverride);
  }
  return effective;
}

_BubbleFoldLayout _measureBubbleFold({
  required Object text,
  required TextStyle effectiveStyle,
  required TextStyle spacingOverride,
  required double width,
  required double viewportHeight,
  required TextScaler textScaler,
  required TextDirection textDirection,
  required Locale? locale,
  required TextAlign textAlign,
  required TextWidthBasis textWidthBasis,
  required TextHeightBehavior? textHeightBehavior,
}) {
  final probe = TextPainter(
    text: TextSpan(text: 'A', style: effectiveStyle),
    textDirection: textDirection,
    locale: locale,
    textScaler: textScaler,
    maxLines: 1,
  );
  probe.layout(maxWidth: double.infinity);
  final measuredLineHeight = probe.height;
  probe.dispose();
  final lineHeight = measuredLineHeight.isFinite && measuredLineHeight > 0
      ? measuredLineHeight
      : 22.0;
  final limitLines = _bubbleMaxLines(viewportHeight, lineHeight);

  final TextSpan root;
  if (text is InlineSpan) {
    root = TextSpan(
      style: effectiveStyle,
      locale: locale,
      children: <InlineSpan>[text],
    );
  } else {
    root = TextSpan(text: '$text', style: effectiveStyle, locale: locale);
  }
  final measuredSpan =
      spacingOverride.height != null ||
          spacingOverride.letterSpacing != null ||
          spacingOverride.wordSpacing != null
      ? _applyBubbleSpacingOverrides(root, spacingOverride)
      : root;

  final painter = TextPainter(
    text: measuredSpan,
    textAlign: textAlign,
    textDirection: textDirection,
    locale: locale,
    textScaler: textScaler,
    maxLines: limitLines,
    textWidthBasis: textWidthBasis,
    textHeightBehavior: textHeightBehavior,
  );
  final placeholders = _bubblePlaceholderDimensions(measuredSpan, lineHeight);
  if (placeholders.isNotEmpty) {
    painter.setPlaceholderDimensions(placeholders);
  }
  final layoutWidth = width.isFinite ? math.max(0.0, width) : width;
  painter.layout(maxWidth: layoutWidth);

  final plain = _plainBubbleText(text);
  final overflows = painter.didExceedMaxLines;
  var previewCut = plain.length;
  final previewHeight = painter.height;
  if (overflows) {
    final metrics = painter.computeLineMetrics();
    if (metrics.isNotEmpty) {
      final last = metrics[math.min(limitLines, metrics.length) - 1];
      final y = last.baseline + (last.descent - last.ascent) / 2;
      final x = last.left + last.width / 2;
      final position = painter.getPositionForOffset(Offset(x, y));
      final boundary = painter.getLineBoundary(position);
      if (boundary.isValid && boundary.end >= 0) {
        previewCut = boundary.end.clamp(0, plain.length);
      }
      previewCut = _floorGraphemeOffset(plain, previewCut);
      if (previewCut >= plain.length && plain.isNotEmpty) {
        // The line boundary was unavailable; never put the hidden tail into
        // the collapsed tree.
        previewCut = _floorGraphemeOffset(plain, plain.length - 1);
      }
      // The line break after the last visible line separates it from the
      // hidden text; keeping it would add an empty line to the preview.
      if (previewCut > 0 &&
          previewCut < plain.length &&
          last.width > 0 &&
          (plain.codeUnitAt(previewCut - 1) == 0x0A ||
              plain.codeUnitAt(previewCut - 1) == 0x0D)) {
        if (plain.codeUnitAt(previewCut - 1) == 0x0A &&
            previewCut > 1 &&
            plain.codeUnitAt(previewCut - 2) == 0x0D) {
          previewCut -= 2;
        } else {
          previewCut -= 1;
        }
      }
    }
  }

  final previewText = plain.substring(0, previewCut);
  double estimatedFullHeight = previewHeight;
  if (overflows) {
    final newlineCount = '\n'.allMatches(plain).length;
    final averageChars = previewText.isEmpty
        ? 1.0
        : previewText.length / math.max(1, limitLines);
    final wrappedLines = averageChars <= 0
        ? newlineCount + 1
        : (plain.length / averageChars).ceil();
    final estimatedLines = math.max(newlineCount + 1, wrappedLines);
    estimatedFullHeight = math.max(previewHeight, estimatedLines * lineHeight);
  }
  painter.dispose();

  return _BubbleFoldLayout(
    plainText: plain,
    limitLines: limitLines,
    overflows: overflows,
    previewCut: previewCut,
    previewText: previewText,
    previewHeight: previewHeight,
    estimatedFullHeight: estimatedFullHeight,
    lineHeight: lineHeight,
  );
}
