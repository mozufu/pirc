import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// The semantic states the onboarding avatar can show.
///
/// The visual vocabulary comes from the shared F pot painter: idle uses the
/// natural blink, thinking looks around, awaiting looks up, failed uses the
/// mandatory `failedNeedsYou` exclamation, and success holds the done crescent.
enum OnboardingMood { idle, thinking, awaiting, failed, success }

/// The fixed internal pirc accent used for the onboarding creature.
///
/// This stays the light-theme accent mid-tone on purpose: it keeps at least a
/// 3:1 silhouette contrast against the welcome grouped ground and the toast
/// surface in both themes, where the dark-theme accent would wash out on the
/// light inverse toast.
final Color _onboardingAccent = pircLightColors['accent.default']!;

/// The default expression bound to `failedNeedsYou` in the shared geometry.
final String _failedNeedsYouExpression = PircPotGeometry.expressions.entries
    .firstWhere(
      (entry) =>
          entry.value.defaultTrigger ==
          PotExpressionTrigger.failedNeedsYou.wireId,
    )
    .key;

PotPresentation _presentationFor(OnboardingMood mood) => switch (mood) {
  OnboardingMood.idle => const PotPresentation(mood: PotMood.idle),
  OnboardingMood.thinking => const PotPresentation(mood: PotMood.thinking),
  OnboardingMood.awaiting => const PotPresentation(mood: PotMood.waiting),
  OnboardingMood.failed => PotPresentation(
    mood: PotMood.idle,
    expression: _failedNeedsYouExpression,
    animate: false,
  ),
  OnboardingMood.success => const PotPresentation(
    mood: PotMood.done,
    animate: false,
  ),
};

/// The fixed pirc creature used by welcome and first-run feedback.
///
/// It is a private appearance: a fixed pirc accent blob on
/// [PotSurface.profile] with no Gateway pot record or user editor. Only the
/// idle pose blinks naturally with the shared nonzero seed; failure and
/// success are held static, and thinking/awaiting follow the shared motion
/// policy. The avatar is decorative because every state is already described
/// by visible text.
class OnboardingAvatar extends StatelessWidget {
  const OnboardingAvatar({
    super.key,
    required this.mood,
    required this.diameter,
  });

  final OnboardingMood mood;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    return TickerMode(
      enabled: ModalRoute.isCurrentOf(context) ?? true,
      child: PircPotAvatar(
        name: 'pirc',
        statusLabel: '',
        color: _onboardingAccent,
        diameter: diameter,
        surface: PotSurface.profile,
        shapeId: 'blob',
        presentation: _presentationFor(mood),
        naturalIdle: mood == OnboardingMood.idle,
        showInitial: false,
        excludeSemantics: true,
      ),
    );
  }
}
