import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Whether [event] is the input method's and no shortcut of the app may take it.
///
/// While a field composes, Enter chooses a candidate and Escape closes the list
/// of candidates. The one rule for every text field: composers, the larger
/// editor, searches and whatever page or overlay is around them.
bool imeClaimsKey(KeyEvent event) {
  if (event is KeyUpEvent) return false;
  final key = event.logicalKey;
  if (key != LogicalKeyboardKey.enter &&
      key != LogicalKeyboardKey.numpadEnter &&
      key != LogicalKeyboardKey.escape) {
    return false;
  }
  final editable = FocusManager.instance.primaryFocus?.context
      ?.findAncestorStateOfType<EditableTextState>();
  if (editable == null) return false;
  final composing = editable.textEditingValue.composing;
  return composing.isValid && !composing.isCollapsed;
}

/// Keeps the keys of [imeClaimsKey] away from the shortcuts around [child], and
/// tells the platform they were not handled, so that the input method gets
/// them.
///
/// It goes between a field and the nearest shortcuts that use these keys. The
/// one around the whole app covers every field from the app's default shortcuts.
class ImeKeyGuard extends StatelessWidget {
  const ImeKeyGuard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    onKeyEvent: (_, event) => imeClaimsKey(event)
        ? KeyEventResult.skipRemainingHandlers
        : KeyEventResult.ignored,
    child: child,
  );
}
