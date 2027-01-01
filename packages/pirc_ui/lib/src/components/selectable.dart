import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;

import 'selection_toolbar.dart';

/// The menu of a text field or a [PircSelectableText], for `contextMenuBuilder`.
Widget pircTextMenu(BuildContext context, EditableTextState editable) =>
    PircTextSelectionToolbar(
      anchors: editable.contextMenuAnchors,
      buttonItems: editable.contextMenuButtonItems,
      onDismiss: () {
        editable.hideToolbar();
        editable.widget.focusNode.requestFocus();
      },
    );

/// The menu of a selected part of what is under a [SelectionArea], for
/// `contextMenuBuilder`.
Widget pircSelectionMenu(BuildContext context, SelectableRegionState region) =>
    PircTextSelectionToolbar(
      anchors: region.contextMenuAnchors,
      buttonItems: region.contextMenuButtonItems,
      onDismiss: region.hideToolbar,
    );

/// A [SelectableText] with the menu of the app.
class PircSelectableText extends StatelessWidget {
  const PircSelectableText(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
  });

  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;

  @override
  Widget build(BuildContext context) => SelectableText(
    data,
    style: style,
    textAlign: textAlign,
    maxLines: maxLines,
    contextMenuBuilder: pircTextMenu,
  );
}

/// A [SelectionArea] with the menu of the app.
class PircSelectionArea extends StatelessWidget {
  const PircSelectionArea({
    super.key,
    this.onSelectionChanged,
    required this.child,
  });

  final ValueChanged<SelectedContent?>? onSelectionChanged;
  final Widget child;

  @override
  Widget build(BuildContext context) => SelectionArea(
    onSelectionChanged: onSelectionChanged,
    contextMenuBuilder: pircSelectionMenu,
    child: child,
  );
}
