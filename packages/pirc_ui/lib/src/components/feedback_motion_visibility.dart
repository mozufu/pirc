import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Whether [context]'s render box has layout, is not hidden by an ancestor
/// [Offstage] or [Visibility] and intersects the nearest viewport.
///
/// Used by one-shot feedback animations so a cached scroll child or a hidden
/// branch stops its ticker instead of playing off-screen.
bool feedbackMotionIsVisible(BuildContext context) {
  if (!context.mounted) return false;
  final render = context.findRenderObject();
  if (render is! RenderBox || !render.attached || !render.hasSize) {
    return false;
  }
  if (render.size.isEmpty) return false;
  var hidden = false;
  context.visitAncestorElements((element) {
    final widget = element.widget;
    if (widget is Offstage && widget.offstage) {
      hidden = true;
      return false;
    }
    if (widget is Visibility && !widget.visible) {
      hidden = true;
      return false;
    }
    return true;
  });
  if (hidden) return false;
  final rect = render.localToGlobal(Offset.zero) & render.size;
  for (RenderObject? node = render; node != null; node = node.parent) {
    if (node is RenderOffstage && node.offstage) return false;
    if (node is RenderAbstractViewport) {
      final RenderObject viewportObject = node;
      if (viewportObject is RenderBox &&
          viewportObject.attached &&
          viewportObject.hasSize) {
        final viewport =
            viewportObject.localToGlobal(Offset.zero) & viewportObject.size;
        final intersection = rect.intersect(viewport);
        if (intersection.width <= 0 || intersection.height <= 0) {
          return false;
        }
      }
    }
  }
  return true;
}
