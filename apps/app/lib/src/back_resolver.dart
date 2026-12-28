import 'package:flutter/material.dart';

import 'activity/activity_data.dart';
import 'chat/chat_data.dart';
import 'chat/handover_data.dart';
import 'connection/connection.dart';
import 'router.dart';
import 'work/work_side.dart';

/// Where Back goes from [tab]'s current [location], or null when this tab has
/// nothing open to close.
///
/// This is the single destination decision shared by system Back and the
/// predictive back gesture. [location] supplies `open`, `side`, `from` and
/// Activity's `pot`/`kind`/`thread`/`work` parameters. [handoverFromPot]
/// supplies the source pot of `open=handover:<id>`; null keeps the existing
/// `/chat` fallback.
String? resolveBackLocation({
  required AppTab tab,
  required Uri location,
  String? Function(String handoverId)? handoverFromPot,
}) {
  final params = location.queryParameters;
  final open = params['open'];
  if (open == null) return null;
  final side = params['side'];
  return switch (tab) {
    // A panel or result closes first, back to its conversation. Keep `from`
    // so the conversation still returns to where it came from.
    AppTab.work when side != null => workLocation(open, from: params['from']),
    AppTab.work => () {
      final from = params['from'];
      return from == null || from.isEmpty ? '/work' : workLocation(from);
    }(),
    // The profile closes first, back to its conversation.
    AppTab.chat when side != null => chatLocation(open),
    // A pot's settings go back to its profile.
    AppTab.chat when open.startsWith('settings:') => potProfileLocation(
      open.substring('settings:'.length),
    ),
    // Starting a handover goes back to the pot's profile, archive or delete
    // to its settings.
    AppTab.chat when open.startsWith('handover-new:') => potProfileLocation(
      open.substring('handover-new:'.length),
    ),
    // A handover shown from its card goes back to the pot's profile, like
    // one started there.
    AppTab.chat when open.startsWith('handover:') => handoverBackLocation(
      handoverFromPot?.call(open.substring('handover:'.length)),
    ),
    AppTab.chat when open.startsWith('retire:') => potSettingsLocation(
      open.substring('retire:'.length),
    ),
    // A point of view's thread or work goes back to the point of view, the
    // point of view to the list filtered to its pot.
    AppTab.activity => activityBackLocation(location),
    AppTab.calendar => tab.path,
    _ => tab.path,
  };
}

/// Whether the connection frame is restoring an existing session and blocks
/// all input, including system Back and a predictive gesture commit.
bool isBackInputBlocked(ConnectionStatus status) =>
    status.restoringSession && status.phase == ConnectionPhase.connecting;

/// Whether the nearest route for [context] is the topmost visible route:
/// its branch is active, its own navigator route is current and no route was
/// pushed above the shell on the root navigator.
bool isBackRouteTopmost(BuildContext context) {
  if (!TickerMode.valuesOf(context).enabled) return false;
  final route = ModalRoute.of(context);
  if (route != null && !route.isCurrent) return false;
  final local = Navigator.maybeOf(context);
  final root = Navigator.maybeOf(context, rootNavigator: true);
  if (root != null && root != local && root.canPop()) return false;
  return true;
}

/// Whether the primary focus is in an editable text field.
bool hasEditableFocus() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context != null &&
      context.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// Whether the soft keyboard is up, also below a scaffold that took its inset.
bool softKeyboardShown(BuildContext context) =>
    MediaQuery.viewInsetsOf(context).bottom > 0 ||
    View.of(context).viewInsets.bottom > 0;

/// Clears an editable field's focus, and returns whether that used up Back: it
/// does while the soft keyboard is up. A field that only kept its focus after
/// the keyboard was closed must not cost a press that seems to do nothing.
/// Back calls this before closing any page or overlay.
bool dismissEditableFocus({required bool keyboardOpen}) {
  final focus = FocusManager.instance.primaryFocus;
  final context = focus?.context;
  if (focus == null ||
      context == null ||
      context.findAncestorWidgetOfExactType<EditableText>() == null) {
    return false;
  }
  focus.unfocus();
  return keyboardOpen;
}
