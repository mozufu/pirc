import 'package:flutter/widgets.dart';

/// Whether the window changed for the folding of long messages: a new width,
/// or a new height while no text is being typed. The height alone changing
/// under a text field is the on-screen keyboard, which a browser reports as a
/// smaller window.
bool windowResized(Size? before, Size now) {
  if (before == null || before == now) return false;
  if (before.width != now.width) return true;
  return FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<EditableTextState>() ==
      null;
}
