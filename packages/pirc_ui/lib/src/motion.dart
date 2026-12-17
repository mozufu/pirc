import 'package:flutter/widgets.dart';

import 'tokens.g.dart';

/// What the user asked for in the app's motion setting.
///
/// The system setting is separate: [PircMotionPolicy] always combines the
/// two, and the system's reduced-motion limit wins over [full].
enum PircMotionPreference {
  /// Follow the system's reduced-motion setting.
  system,

  /// Use the full motion design unless the system asks for less.
  full,

  /// Keep only the 150 ms linear fades; no movement, scale or loops.
  reduced,

  /// Remove every visual transition, loop and character reveal.
  off,
}

/// The effective amount of motion after applying the system limit.
enum PircMotionLevel {
  /// Transitions, snap changes and loops run as designed.
  full,

  /// Transitions become a 150 ms linear fade without movement or scale.
  /// Snapping changes jump to their end state, and loops stay static.
  reduced,

  /// Every change shows its end state immediately and loops stay static.
  off,
}

extension PircMotionPreferenceResolution on PircMotionPreference {
  /// The lower of what the system allows and what the app selects.
  PircMotionLevel resolve({required bool systemReduced}) => switch (this) {
    PircMotionPreference.system =>
      systemReduced ? PircMotionLevel.reduced : PircMotionLevel.full,
    PircMotionPreference.full =>
      systemReduced ? PircMotionLevel.reduced : PircMotionLevel.full,
    PircMotionPreference.reduced => PircMotionLevel.reduced,
    PircMotionPreference.off => PircMotionLevel.off,
  };
}

/// Supplies the app's [PircMotionPreference] to the widget tree below it.
///
/// The system's `MediaQuery.disableAnimations` is read where a motion is
/// used, so both the app preference and the system setting update running
/// widgets through the normal build cycle. Without a scope, the app follows
/// the system.
class PircMotionScope extends InheritedWidget {
  const PircMotionScope({
    super.key,
    required this.preference,
    required super.child,
  });

  final PircMotionPreference preference;

  /// The preference in effect above [context]; follows the system when no
  /// [PircMotionScope] is present.
  static PircMotionPreference preferenceOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PircMotionScope>()
          ?.preference ??
      PircMotionPreference.system;

  @override
  bool updateShouldNotify(PircMotionScope oldWidget) =>
      preference != oldWidget.preference;
}

/// The unified motion policy (plan F §3).
///
/// One policy decides full motion, a 150 ms linear fade only, or an immediate
/// end state from the action category, the app preference and the system
/// reduced-motion setting. Widgets read it with [PircMotionPolicy.of] in
/// `build` or `didChangeDependencies` so a change midway reaches them.
///
/// The action categories are:
/// - **Transition** ([transition], [transitionCurve], [fadeDuration],
///   [fadeCurve]): push-in, float-up, bubble growth, expand/collapse and
///   other displacement, size or opacity changes. Under reduced motion they
///   fade linearly over [PircMotion.fast] with no movement or scale; when off
///   they jump to the end state. Check [moves] before applying an offset or
///   scale.
/// - **Snap** ([snap], [snapCurve], [allowsSnap]): avatar flight, eye morph,
///   handover label expansion and the completion icon. Under reduced motion
///   and when off they go straight to the end state.
/// - **Loop** ([allowsLoops]): breathing, blinking, spinners, the three dots
///   and special actions. Under reduced motion and when off they are static;
///   the static state and semantics still tell states apart.
///
/// Haptics are a separate preference and do not follow this policy.
@immutable
class PircMotionPolicy {
  const PircMotionPolicy(this.level);

  /// Resolves the effective policy from an app [preference] and the system's
  /// `disableAnimations` flag.
  factory PircMotionPolicy.resolve({
    PircMotionPreference preference = PircMotionPreference.system,
    required bool systemReduced,
  }) => PircMotionPolicy(preference.resolve(systemReduced: systemReduced));

  /// Reads the nearest [PircMotionScope] and the current [MediaQuery].
  ///
  /// Only the `disableAnimations` aspect is subscribed, so unrelated keyboard
  /// or window-size changes do not rebuild every caller. The caller rebuilds
  /// when either the app preference or the system's reduced-motion setting
  /// changes.
  factory PircMotionPolicy.of(BuildContext context) {
    final preference = PircMotionScope.preferenceOf(context);
    final systemReduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return PircMotionPolicy.resolve(
      preference: preference,
      systemReduced: systemReduced,
    );
  }

  final PircMotionLevel level;

  bool get isFull => level == PircMotionLevel.full;
  bool get isReduced => level == PircMotionLevel.reduced;
  bool get isOff => level == PircMotionLevel.off;

  /// Whether transitions may change position, size or scale. False under
  /// reduced motion and when off; only the fade (if any) remains.
  bool get moves => isFull;

  /// Whether loops (breathing, blinking, spinners, the three dots and
  /// special actions) run. They are static unless the level is [isFull].
  bool get allowsLoops => isFull;

  /// Whether snap changes (avatar flight, eye morph, handover expand and the
  /// completion icon) animate. They jump to the end under reduced motion and
  /// when off.
  bool get allowsSnap => isFull;

  /// Whether already-received replies may be revealed character by character.
  /// Under reduced motion and when off the whole received text appears
  /// directly; the app's own reveal setting is separate.
  bool get allowsCharacterReveal => isFull;

  /// A transition's duration: the full duration when motion is full, a
  /// 150 ms fade when reduced, and zero when off.
  Duration transition(Duration full) => switch (level) {
    PircMotionLevel.full => full,
    PircMotionLevel.reduced => PircMotion.fast,
    PircMotionLevel.off => Duration.zero,
  };

  /// A transition's curve: [full] when motion is full, otherwise linear so a
  /// reduced fade is a straight opacity change and an off change is instant.
  Curve transitionCurve(Curve full) => switch (level) {
    PircMotionLevel.full => full,
    PircMotionLevel.reduced => Curves.linear,
    PircMotionLevel.off => Curves.linear,
  };

  /// A pure fade's duration: 150 ms whenever motion is allowed (linear under
  /// reduced motion), zero when off.
  Duration get fadeDuration => isOff ? Duration.zero : PircMotion.fast;

  /// A pure fade's curve: the standard ease when full, linear under reduced
  /// motion, and linear when off (where [fadeDuration] is zero).
  Curve get fadeCurve => isFull ? PircMotion.ease : Curves.linear;

  /// A snap change's duration: [full] when motion is full, zero under
  /// reduced motion and when off.
  Duration snap(Duration full) => isFull ? full : Duration.zero;

  /// A snap change's curve: [full] when motion is full, otherwise linear
  /// (the duration is zero).
  Curve snapCurve(Curve full) => isFull ? full : Curves.linear;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PircMotionPolicy && other.level == level;

  @override
  int get hashCode => level.hashCode;

  @override
  String toString() => 'PircMotionPolicy($level)';
}
