import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// The button that leads back to the newest message, when it is there.
final jumpButton = find.byKey(const ValueKey('jump-button'));

/// That button with [count] new messages on it.
Finder newMessages(int count) => find.descendant(
  of: jumpButton,
  matching: find.byWidgetPredicate(
    (widget) => widget is ChatBadgePill && widget.badge.text == '$count',
  ),
);
