import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Supplies the app's haptic feedback preference to the widget tree below it.
///
/// Without a scope haptics follow the app default (on); the app wraps its
/// navigator with the saved preference from Settings. The scope is read with
/// [PircHapticsScope.enabledOf] at the moment of the action, so changing the
/// setting takes effect immediately without rebuilding the page.
class PircHapticsScope extends InheritedWidget {
  const PircHapticsScope({
    super.key,
    required this.enabled,
    required super.child,
  });

  final bool enabled;

  /// Whether haptic feedback is enabled above [context]; on when no scope is
  /// present.
  static bool enabledOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PircHapticsScope>()?.enabled ??
      true;

  @override
  bool updateShouldNotify(PircHapticsScope oldWidget) =>
      enabled != oldWidget.enabled;
}

/// The shared light haptic entry.
///
/// Feedback is given only on devices where the system supports haptics and
/// the app's Haptic feedback setting is on. The operating system still
/// applies its own system haptic settings. Visual motion has a separate
/// preference and does not affect this.
abstract final class PircHaptics {
  /// Whether this platform has the haptic feedback Flutter exposes to the
  /// app: Android and iOS. Web and desktop builds are unsupported.
  static bool get isSupported {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  /// A light impact for the explicit actions listed by the plan: a segmented
  /// value changes, a switch is toggled, a long press opens a menu, a drag
  /// threshold is crossed once, a confirmation succeeds, or an explicit
  /// invalid / refusal is shown.
  ///
  /// Does nothing when haptics are disabled by the app or unsupported by the
  /// platform. Never call this for ordinary typing, arriving messages,
  /// background completion, character-by-character display or a cancel.
  static void light(BuildContext context) {
    if (!isSupported || !PircHapticsScope.enabledOf(context)) return;
    unawaited(HapticFeedback.lightImpact());
  }
}
