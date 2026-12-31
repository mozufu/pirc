import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme.dart';
import '../tokens.g.dart';
import 'buttons.dart';

/// The end of a message that is longer than its limit, the same in Work and
/// in Chat: folded, the text fades out above a clear button in the middle;
/// open, the button that folds it again stands at the end of the text.
///
/// The caller decides what [child] is (a preview or the whole message) and
/// whether it [overflows]; without that only [child] shows.
class PircMessageFold extends StatelessWidget {
  const PircMessageFold({
    super.key,
    required this.overflows,
    required this.expanded,
    required this.expandLabel,
    required this.collapseLabel,
    required this.onToggle,
    required this.child,
    this.fade = true,
    this.buttonKey,
    this.actions = const [],
    this.alignment = CrossAxisAlignment.start,
  });

  final bool overflows;
  final bool expanded;
  final String expandLabel;
  final String collapseLabel;
  final VoidCallback onToggle;
  final Widget child;

  /// False while the reader selects text: the handles at the end stay clear.
  final bool fade;
  final Key? buttonKey;

  /// Small buttons beside the main one (copy and share in Work).
  final List<Widget> actions;

  /// Where [child] stands when the button is wider.
  final CrossAxisAlignment alignment;

  /// How far above its end a folded message begins to fade.
  static const double fadeHeight = 64;

  @override
  Widget build(BuildContext context) {
    final label = expanded ? collapseLabel : expandLabel;
    final colors = PircColorTokens.of(context);
    final button = Semantics(
      container: true,
      button: true,
      expanded: expanded,
      label: label,
      onTap: onToggle,
      excludeSemantics: true,
      child: OutlinedButton(
        key: buttonKey,
        onPressed: onToggle,
        style: pircOutlinedButtonStyle(colors, Theme.of(context).textTheme)
            .copyWith(
              backgroundColor: WidgetStatePropertyAll(colors['surface.page']),
              minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              ),
              shape: const WidgetStatePropertyAll(StadiumBorder()),
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Flexible(child: Text(label, textAlign: TextAlign.center)),
            Icon(
              expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown,
              size: PircSize.iconInline,
            ),
          ],
        ),
      ),
    );
    return _FoldLayout(
      alignment: alignment,
      children: [
        _FoldFade(
          height: overflows && !expanded && fade ? fadeHeight : 0,
          child: child,
        ),
        if (overflows)
          actions.isEmpty
              ? button
              : Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: PircSpacing.stackXs,
                  children: [button, ...actions],
                ),
      ],
    );
  }
}

/// Lets its child fade out over the last [height] pixels, whatever is behind.
class _FoldFade extends SingleChildRenderObjectWidget {
  const _FoldFade({required this.height, required super.child});
  final double height;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFoldFade(height);

  @override
  void updateRenderObject(BuildContext context, _RenderFoldFade renderObject) {
    renderObject.fadeHeight = height;
  }
}

class _RenderFoldFade extends RenderProxyBox {
  _RenderFoldFade(this._fadeHeight);
  double _fadeHeight;

  set fadeHeight(double value) {
    if (_fadeHeight == value) return;
    _fadeHeight = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _fadeHeight > 0 && child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!alwaysNeedsCompositing || size.isEmpty) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    // A short preview keeps its first lines readable.
    final faded = math.min(_fadeHeight, size.height * .6);
    final mask = (layer as ShaderMaskLayer?) ?? ShaderMaskLayer();
    layer = mask
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: const [Color(0xff000000), Color(0x14000000)],
        stops: [1 - faded / size.height, 1],
      ).createShader(Offset.zero & size)
      ..maskRect = offset & size
      ..blendMode = BlendMode.dstIn;
    context.pushLayer(mask, super.paint, offset);
  }
}

/// The message over its button. Both keep their own width; the button stands
/// in the middle of the wider one, so a narrow bubble stays narrow. A
/// `Column` would either centre the text or stretch the bubble.
class _FoldLayout extends MultiChildRenderObjectWidget {
  const _FoldLayout({required this.alignment, required super.children});
  final CrossAxisAlignment alignment;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFoldLayout(alignment, Directionality.of(context));

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFoldLayout renderObject,
  ) {
    renderObject
      ..alignment = alignment
      ..textDirection = Directionality.of(context);
  }
}

class _FoldParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderFoldLayout extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FoldParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FoldParentData> {
  _RenderFoldLayout(this._alignment, this._textDirection);
  CrossAxisAlignment _alignment;
  TextDirection _textDirection;

  set alignment(CrossAxisAlignment value) {
    if (_alignment == value) return;
    _alignment = value;
    markNeedsLayout();
  }

  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FoldParentData) {
      child.parentData = _FoldParentData();
    }
  }

  double _widest(double Function(RenderBox child) width) {
    var widest = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      widest = math.max(widest, width(child));
    }
    return widest;
  }

  double _total(double Function(RenderBox child) height) {
    var total = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      total += height(child);
    }
    return total;
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _widest((child) => child.getMinIntrinsicWidth(double.infinity));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _widest((child) => child.getMaxIntrinsicWidth(double.infinity));

  @override
  double computeMinIntrinsicHeight(double width) =>
      _total((child) => child.getMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _total((child) => child.getMaxIntrinsicHeight(width));

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      defaultComputeDistanceToFirstActualBaseline(baseline);

  BoxConstraints _inner(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: constraints.maxWidth);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final inner = _inner(constraints);
    var width = 0.0, height = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final size = child.getDryLayout(inner);
      width = math.max(width, size.width);
      height += size.height;
    }
    return constraints.constrain(Size(width, height));
  }

  @override
  void performLayout() {
    final inner = _inner(constraints);
    var width = 0.0, height = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      child.layout(inner, parentUsesSize: true);
      width = math.max(width, child.size.width);
      height += child.size.height;
    }
    size = constraints.constrain(Size(width, height));
    var top = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final spare = size.width - child.size.width;
      final atRight =
          (_alignment == CrossAxisAlignment.end) ==
          (_textDirection == TextDirection.ltr);
      final left =
          child != firstChild || _alignment == CrossAxisAlignment.center
          ? spare / 2
          : atRight
          ? spare
          : 0.0;
      (child.parentData! as _FoldParentData).offset = Offset(left, top);
      top += child.size.height;
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
