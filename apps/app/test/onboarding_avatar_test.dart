import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/first_run/onboarding_avatar.dart';
import 'package:pirc_ui/pirc_ui.dart';
// ignore: implementation_imports
import 'package:pirc_ui/src/components/pot_painter.dart';
// ignore: implementation_imports
import 'package:pirc_ui/src/components/pot_pose.dart';

const _accent = Color(0xFF4B6BA6);

class _AvatarConfig {
  const _AvatarConfig({
    this.mood = OnboardingMood.idle,
    this.diameter = 96,
    this.preference = PircMotionPreference.full,
    this.systemReduced = false,
    this.tickerEnabled = true,
    this.offstage = false,
    this.useVisibility = false,
    this.visible = true,
    this.brightness = Brightness.light,
  });

  final OnboardingMood mood;
  final double diameter;
  final PircMotionPreference preference;
  final bool systemReduced;
  final bool tickerEnabled;
  final bool offstage;
  final bool useVisibility;
  final bool visible;
  final Brightness brightness;

  _AvatarConfig copyWith({
    OnboardingMood? mood,
    double? diameter,
    PircMotionPreference? preference,
    bool? systemReduced,
    bool? tickerEnabled,
    bool? offstage,
    bool? useVisibility,
    bool? visible,
    Brightness? brightness,
  }) => _AvatarConfig(
    mood: mood ?? this.mood,
    diameter: diameter ?? this.diameter,
    preference: preference ?? this.preference,
    systemReduced: systemReduced ?? this.systemReduced,
    tickerEnabled: tickerEnabled ?? this.tickerEnabled,
    offstage: offstage ?? this.offstage,
    useVisibility: useVisibility ?? this.useVisibility,
    visible: visible ?? this.visible,
    brightness: brightness ?? this.brightness,
  );
}

class _AvatarHost extends StatelessWidget {
  const _AvatarHost({required this.config});

  final ValueNotifier<_AvatarConfig> config;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<_AvatarConfig>(
    valueListenable: config,
    builder: (context, cfg, _) {
      Widget child = OnboardingAvatar(mood: cfg.mood, diameter: cfg.diameter);
      if (cfg.useVisibility) {
        child = Visibility(
          visible: cfg.visible,
          maintainState: true,
          child: child,
        );
      }
      child = Offstage(offstage: cfg.offstage, child: child);
      child = TickerMode(enabled: cfg.tickerEnabled, child: child);
      return MediaQuery(
        data: MediaQueryData(
          size: const Size(375, 812),
          disableAnimations: cfg.systemReduced,
        ),
        child: PircMotionScope(
          preference: cfg.preference,
          child: Center(child: child),
        ),
      );
    },
  );
}

Future<ValueNotifier<_AvatarConfig>> _pumpAvatar(
  WidgetTester tester, [
  _AvatarConfig config = const _AvatarConfig(),
]) async {
  final notifier = ValueNotifier<_AvatarConfig>(config);
  addTearDown(notifier.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(config.brightness),
      home: Scaffold(body: _AvatarHost(config: notifier)),
    ),
  );
  await tester.pump();
  return notifier;
}

PircPotAvatar _avatar(WidgetTester tester) =>
    tester.widget<PircPotAvatar>(find.byType(PircPotAvatar));

PotFrameDriver _driver(WidgetTester tester) {
  final paints = tester.widgetList<CustomPaint>(
    find.descendant(
      of: find.byType(OnboardingAvatar),
      matching: find.byType(CustomPaint),
    ),
  );
  final paint = paints.firstWhere((paint) => paint.painter is PotPainter);
  return (paint.painter! as PotPainter).driver;
}

int _scheduledTickers(WidgetTester tester) =>
    tester.binding.transientCallbackCount;

Future<void> _expectStopped(WidgetTester tester) async {
  expect(_scheduledTickers(tester), 0);
  await tester.pump();
  expect(tester.binding.hasScheduledFrame, isFalse);
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
}

void main() {
  group('fixed appearance and semantics', () {
    testWidgets('uses the shared profile blob with the fixed pirc accent', (
      tester,
    ) async {
      await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.thinking, diameter: 24),
      );
      final avatar = _avatar(tester);
      expect(avatar.surface, PotSurface.profile);
      expect(avatar.shapeId, 'blob');
      expect(avatar.mode, PotMode.creature);
      expect(avatar.color, _accent);
      expect(avatar.diameter, 24);
      expect(avatar.seed, 1);
      expect(avatar.phaseSeed, 0);
      expect(avatar.showInitial, isFalse);
      expect(avatar.excludeSemantics, isTrue);
      expect(avatar.background, isNull);
      expect(avatar.image, isNull);
      expect(avatar.ring, isFalse);
      expect(tester.getSize(find.byType(OnboardingAvatar)), const Size(24, 24));

      await _dispose(tester);
    });

    testWidgets('keeps accent contrast on grouped and inverse toast grounds', (
      tester,
    ) async {
      double contrast(Color a, Color b) {
        double linear(double channel) => channel <= 0.03928
            ? channel / 12.92
            : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
        final la =
            linear(a.r) * 0.2126 + linear(a.g) * 0.7152 + linear(a.b) * 0.0722;
        final lb =
            linear(b.r) * 0.2126 + linear(b.g) * 0.7152 + linear(b.b) * 0.0722;
        final hi = la > lb ? la : lb;
        final lo = la > lb ? lb : la;
        return (hi + 0.05) / (lo + 0.05);
      }

      for (final brightness in Brightness.values) {
        final colors = PircTheme.colors(brightness);
        await _pumpAvatar(
          tester,
          _AvatarConfig(mood: OnboardingMood.idle, brightness: brightness),
        );
        final color = _avatar(tester).color;
        expect(color, _accent);
        expect(contrast(color, colors['surface.grouped']!), greaterThan(3));
        expect(contrast(color, colors['surface.page']!), greaterThan(3));
        // The toast uses text.primary as its ground in every theme.
        expect(contrast(color, colors['text.primary']!), greaterThan(3));
      }
    });

    testWidgets('is decorative because surrounding text carries the state', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        await _pumpAvatar(
          tester,
          const _AvatarConfig(mood: OnboardingMood.failed),
        );
        expect(find.bySemanticsLabel('pirc'), findsNothing);
        expect(find.bySemanticsLabel('pirc, '), findsNothing);
        expect(
          find.descendant(
            of: find.byType(OnboardingAvatar),
            matching: find.byType(Semantics),
          ),
          findsNothing,
        );
      } finally {
        semantics.dispose();
      }
    });
  });

  group('mood vocabulary', () {
    testWidgets('maps every mood to its avatar presentation and pose', (
      tester,
    ) async {
      await _pumpAvatar(tester, const _AvatarConfig(mood: OnboardingMood.idle));
      var avatar = _avatar(tester);
      expect(avatar.presentation.mood, PotMood.idle);
      expect(avatar.presentation.expression, isNull);
      expect(avatar.presentation.animate, isTrue);
      expect(avatar.naturalIdle, isTrue);
      expect(_driver(tester).pose.leftForm, 'base');

      await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.thinking),
      );
      avatar = _avatar(tester);
      expect(avatar.presentation.mood, PotMood.thinking);
      expect(avatar.presentation.expression, isNull);
      expect(avatar.presentation.animate, isTrue);
      expect(avatar.naturalIdle, isFalse);
      expect(_driver(tester).pose.leftForm, 'base');

      await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.awaiting),
      );
      avatar = _avatar(tester);
      expect(avatar.presentation.mood, PotMood.waiting);
      expect(avatar.presentation.expression, isNull);
      expect(avatar.presentation.animate, isTrue);
      expect(avatar.naturalIdle, isFalse);
      expect(_driver(tester).pose.leftForm, 'base');

      await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.failed),
      );
      avatar = _avatar(tester);
      expect(avatar.presentation.mood, PotMood.idle);
      expect(avatar.presentation.expression, 'exclaim');
      expect(
        PircPotGeometry.expressions['exclaim']?.defaultTrigger,
        PotExpressionTrigger.failedNeedsYou.wireId,
      );
      expect(avatar.presentation.animate, isFalse);
      expect(avatar.naturalIdle, isFalse);
      expect(_driver(tester).pose.expression, 'exclaim');
      expect(_driver(tester).pose.leftForm, 'wide');
      expect(_driver(tester).pose.rightForm, 'wide');

      await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.success),
      );
      avatar = _avatar(tester);
      expect(avatar.presentation.mood, PotMood.done);
      expect(avatar.presentation.expression, isNull);
      expect(avatar.presentation.animate, isFalse);
      expect(avatar.naturalIdle, isFalse);
      expect(_driver(tester).pose.leftForm, 'happy');
      expect(_driver(tester).pose.rightForm, 'happy');

      await _dispose(tester);
    });

    testWidgets('only idle blinks naturally; failure and success hold still', (
      tester,
    ) async {
      await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.failed),
      );
      await _expectStopped(tester);
      final failed = _driver(tester).pose;
      expect(failed.expression, 'exclaim');
      await tester.pump(const Duration(seconds: 6));
      await _expectStopped(tester);
      expect(_driver(tester).pose.expression, 'exclaim');
      expect(_driver(tester).pose.leftForm, 'wide');

      await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.success),
      );
      await _expectStopped(tester);
      final success = _driver(tester).pose;
      expect(success.leftForm, 'happy');
      expect(success.rightForm, 'happy');
      await tester.pump(const Duration(seconds: 6));
      await _expectStopped(tester);
      expect(_driver(tester).pose.leftForm, 'happy');
      expect(_driver(tester).pose.rightForm, 'happy');

      await _dispose(tester);
    });
  });

  group('actual frames', () {
    testWidgets('idle runs only the sparse blink window without breathing', (
      tester,
    ) async {
      await _pumpAvatar(tester, const _AvatarConfig(mood: OnboardingMood.idle));
      await _expectStopped(tester);
      final initial = _driver(tester).pose;
      expect(initial.leftEye.scaleY, 1);
      expect(initial.rightEye.scaleY, 1);
      expect(initial.bodyOffset, Offset.zero);
      expect(initial.bodyScaleX, 1);
      expect(initial.bodyScaleY, 1);

      await tester.pump(const Duration(milliseconds: 5200));
      expect(_scheduledTickers(tester), 0);
      await tester.pump(const Duration(milliseconds: 20));
      expect(_scheduledTickers(tester), 1);
      await tester.pump(const Duration(milliseconds: 156));
      final blinking = _driver(tester).pose;
      expect(blinking.leftEye.scaleY, lessThan(0.2));
      expect(blinking.rightEye.scaleY, lessThan(0.2));
      expect(blinking.bodyOffset, Offset.zero);
      expect(blinking.bodyScaleX, closeTo(1, 1e-9));
      expect(blinking.bodyScaleY, closeTo(1, 1e-9));

      await tester.pump(const Duration(milliseconds: 224));
      expect(_scheduledTickers(tester), 0);
      final after = _driver(tester).pose;
      expect(after.leftEye.scaleY, closeTo(1, 1e-9));
      expect(after.rightEye.scaleY, closeTo(1, 1e-9));
      expect(after.bodyOffset, Offset.zero);
      await _dispose(tester);
    });

    testWidgets('thinking looks around across frames', (tester) async {
      await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.thinking),
      );
      expect(_scheduledTickers(tester), 1);
      expect(_driver(tester).pose.eyeGroupOffset, const Offset(-5, -3));
      await tester.pump(const Duration(milliseconds: 1600));
      expect(_driver(tester).pose.eyeGroupOffset, const Offset(5, -4));
      await tester.pump(const Duration(milliseconds: 800));
      expect(_driver(tester).pose.eyeGroupOffset, const Offset(4, 3));
      expect(_driver(tester).pose.leftForm, 'base');
      await _dispose(tester);
    });

    testWidgets('awaiting looks up and nudges across frames', (tester) async {
      await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.awaiting),
      );
      expect(_scheduledTickers(tester), 1);
      expect(_driver(tester).pose.eyeGroupOffset, const Offset(0, -7));
      expect(_driver(tester).pose.bodyOffset, Offset.zero);
      await tester.pump(const Duration(milliseconds: 2752));
      expect(_driver(tester).pose.bodyOffset.dy, closeTo(-3, 0.01));
      expect(_driver(tester).pose.eyeGroupOffset, const Offset(0, -7));
      await _dispose(tester);
    });
  });

  group('reduced, system and off motion', () {
    testWidgets('reduced, off and system reduced freeze moving poses', (
      tester,
    ) async {
      for (final mood in const [
        OnboardingMood.idle,
        OnboardingMood.thinking,
        OnboardingMood.awaiting,
      ]) {
        for (final config in [
          _AvatarConfig(mood: mood, preference: PircMotionPreference.reduced),
          _AvatarConfig(mood: mood, preference: PircMotionPreference.off),
          _AvatarConfig(
            mood: mood,
            preference: PircMotionPreference.full,
            systemReduced: true,
          ),
        ]) {
          await _pumpAvatar(tester, config);
          await _expectStopped(tester);
          final before = _driver(tester).pose;
          await tester.pump(const Duration(seconds: 6));
          await _expectStopped(tester);
          final after = _driver(tester).pose;
          expect(after.leftEye.scaleY, before.leftEye.scaleY);
          expect(after.eyeGroupOffset, before.eyeGroupOffset);
          expect(after.bodyOffset, before.bodyOffset);
        }
      }
      await _dispose(tester);
    });

    testWidgets('system reduced wins over full and recovers when cleared', (
      tester,
    ) async {
      final cfg = await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.thinking, systemReduced: true),
      );
      await _expectStopped(tester);
      expect(_driver(tester).pose.eyeGroupOffset, const Offset(-5, -3));

      cfg.value = cfg.value.copyWith(
        preference: PircMotionPreference.full,
        systemReduced: false,
      );
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
      await tester.pump(const Duration(milliseconds: 1600));
      expect(_driver(tester).pose.eyeGroupOffset, const Offset(5, -4));

      cfg.value = cfg.value.copyWith(systemReduced: true);
      await tester.pump();
      await _expectStopped(tester);
      expect(_driver(tester).pose.eyeGroupOffset, const Offset(-5, -3));
      await _dispose(tester);
    });
  });

  group('lifecycle', () {
    testWidgets('parent TickerMode stops and restores the ticker', (
      tester,
    ) async {
      final cfg = await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.thinking),
      );
      expect(_scheduledTickers(tester), 1);
      cfg.value = cfg.value.copyWith(tickerEnabled: false);
      await tester.pump();
      await _expectStopped(tester);
      cfg.value = cfg.value.copyWith(tickerEnabled: true);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
      await _dispose(tester);
    });

    testWidgets('Visibility and Offstage stop and restore the ticker', (
      tester,
    ) async {
      final cfg = await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.thinking, useVisibility: true),
      );
      expect(_scheduledTickers(tester), 1);
      cfg.value = cfg.value.copyWith(visible: false);
      await tester.pump();
      await _expectStopped(tester);

      cfg.value = cfg.value.copyWith(visible: true, offstage: true);
      await tester.pump();
      await tester.pump();
      await _expectStopped(tester);

      cfg.value = cfg.value.copyWith(offstage: false);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
      await _dispose(tester);
    });

    testWidgets('background pauses the ticker and idle skips missed blinks', (
      tester,
    ) async {
      addTearDown(() {
        if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
      });
      final cfg = await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.idle),
      );
      await tester.pump(const Duration(milliseconds: 5200));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 156));
      expect(_scheduledTickers(tester), 1);
      expect(_driver(tester).pose.leftEye.scaleY, lessThan(0.2));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await _expectStopped(tester);
      await tester.pump(const Duration(seconds: 2));
      await _expectStopped(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(_scheduledTickers(tester), 0);
      expect(_driver(tester).pose.leftEye.scaleY, closeTo(1, 1e-9));
      expect(_driver(tester).pose.rightEye.scaleY, closeTo(1, 1e-9));

      cfg.value = cfg.value.copyWith(mood: OnboardingMood.thinking);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await _expectStopped(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
      await _dispose(tester);
    });

    testWidgets('midway changes while hidden show the latest state once', (
      tester,
    ) async {
      final cfg = await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.thinking),
      );
      await tester.pump(const Duration(milliseconds: 1600));
      expect(_driver(tester).pose.eyeGroupOffset, const Offset(5, -4));

      cfg.value = cfg.value.copyWith(tickerEnabled: false);
      await tester.pump();
      await _expectStopped(tester);
      cfg.value = cfg.value.copyWith(mood: OnboardingMood.success);
      await tester.pump();
      await _expectStopped(tester);
      expect(_driver(tester).pose.leftForm, 'happy');

      cfg.value = cfg.value.copyWith(
        tickerEnabled: true,
        mood: OnboardingMood.awaiting,
      );
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
      await tester.pump(const Duration(milliseconds: 400));
      expect(_driver(tester).pose.eyeGroupOffset, const Offset(0, -7));
      expect(_driver(tester).pose.bodyOffset, Offset.zero);
      await _dispose(tester);
    });

    testWidgets('modal route stops the idle blink without replay on return', (
      tester,
    ) async {
      await _pumpAvatar(tester, const _AvatarConfig(mood: OnboardingMood.idle));
      await _expectStopped(tester);

      final context = tester.element(find.byType(OnboardingAvatar));
      final sheet = showModalBottomSheet<void>(
        context: context,
        builder: (_) => const SizedBox(height: 120),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await _expectStopped(tester);

      // Cross the blink window while the non-opaque sheet covers the page.
      await tester.pump(const Duration(seconds: 6));
      await _expectStopped(tester);
      expect(_driver(tester).pose.leftEye.scaleY, closeTo(1, 1e-9));

      Navigator.of(context).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await sheet;
      expect(_scheduledTickers(tester), 0);
      expect(_driver(tester).pose.leftEye.scaleY, closeTo(1, 1e-9));
      expect(_driver(tester).pose.rightEye.scaleY, closeTo(1, 1e-9));
      await _dispose(tester);
    });

    testWidgets('modal route stops a continuous state ticker and resumes', (
      tester,
    ) async {
      await _pumpAvatar(
        tester,
        const _AvatarConfig(mood: OnboardingMood.thinking),
      );
      expect(_scheduledTickers(tester), 1);

      final context = tester.element(find.byType(OnboardingAvatar));
      final sheet = showModalBottomSheet<void>(
        context: context,
        builder: (_) => const SizedBox(height: 120),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await _expectStopped(tester);

      Navigator.of(context).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await sheet;
      expect(_scheduledTickers(tester), 1);
      await _dispose(tester);
    });
  });
}
