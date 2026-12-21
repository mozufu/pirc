import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

class _MotionHost extends StatefulWidget {
  const _MotionHost({
    required this.preference,
    required this.systemReduced,
    required this.child,
  });

  final PircMotionPreference preference;
  final bool systemReduced;
  final Widget child;

  @override
  State<_MotionHost> createState() => _MotionHostState();
}

class _MotionHostState extends State<_MotionHost> {
  @override
  Widget build(BuildContext context) => MediaQuery(
    data: MediaQueryData(
      size: const Size(375, 900),
      disableAnimations: widget.systemReduced,
    ),
    child: PircMotionScope(preference: widget.preference, child: widget.child),
  );
}

class _PolicySample extends StatefulWidget {
  const _PolicySample({required this.visible});

  final bool visible;

  @override
  State<_PolicySample> createState() => _PolicySampleState();
}

class _PolicySampleState extends State<_PolicySample>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.visible ? 1 : 0,
  );
  PircMotionPolicy? _policy;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    if (policy != _policy) {
      _policy = policy;
      _run();
    }
  }

  @override
  void didUpdateWidget(covariant _PolicySample oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) _run();
  }

  void _run() {
    final policy = _policy;
    if (policy == null) return;
    final target = widget.visible ? 1.0 : 0.0;
    final duration = policy.transition(const Duration(milliseconds: 300));
    if (duration == Duration.zero) {
      _controller.value = target;
    } else {
      _controller.animateTo(
        target,
        duration: duration,
        curve: policy.transitionCurve(Curves.easeInOut),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    return MaterialApp(
      home: Scaffold(
        body: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final progress = _controller.value;
            final offset = policy.moves ? 0.25 * (1 - progress) : 0.0;
            return Stack(
              children: [
                Opacity(
                  key: const Key('fade'),
                  opacity: progress,
                  child: const SizedBox(width: 20, height: 20),
                ),
                FractionalTranslation(
                  key: const Key('slide'),
                  translation: Offset(0, offset),
                  child: const SizedBox(width: 20, height: 20),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

double _renderedOpacity(WidgetTester tester) =>
    tester.widget<Opacity>(find.byKey(const Key('fade'))).opacity;

double _slideY(WidgetTester tester) => tester
    .widget<FractionalTranslation>(find.byKey(const Key('slide')))
    .translation
    .dy;

class _PolicyProbe extends StatefulWidget {
  const _PolicyProbe({required this.onBuild});

  final ValueChanged<PircMotionPolicy> onBuild;

  @override
  State<_PolicyProbe> createState() => _PolicyProbeState();
}

class _PolicyProbeState extends State<_PolicyProbe> {
  @override
  Widget build(BuildContext context) {
    widget.onBuild(PircMotionPolicy.of(context));
    return const SizedBox.shrink();
  }
}

class _SwitchDemo extends StatefulWidget {
  const _SwitchDemo();

  @override
  State<_SwitchDemo> createState() => _SwitchDemoState();
}

class _SwitchDemoState extends State<_SwitchDemo> {
  bool value = false;

  @override
  Widget build(BuildContext context) => Center(
    child: PircSwitch(
      key: const Key('switch'),
      value: value,
      semanticLabel: 'Test switch',
      onChanged: (next) => setState(() => value = next),
    ),
  );
}

void main() {
  group('PircMotionPolicy resolves the effective level', () {
    for (final (preference, systemReduced, expected) in [
      (PircMotionPreference.system, false, PircMotionLevel.full),
      (PircMotionPreference.system, true, PircMotionLevel.reduced),
      (PircMotionPreference.full, false, PircMotionLevel.full),
      (PircMotionPreference.full, true, PircMotionLevel.reduced),
      (PircMotionPreference.reduced, false, PircMotionLevel.reduced),
      (PircMotionPreference.reduced, true, PircMotionLevel.reduced),
      (PircMotionPreference.off, false, PircMotionLevel.off),
      (PircMotionPreference.off, true, PircMotionLevel.off),
    ]) {
      test('$preference with systemReduced=$systemReduced is $expected', () {
        final policy = PircMotionPolicy.resolve(
          preference: preference,
          systemReduced: systemReduced,
        );
        expect(policy.level, expected);
      });
    }
  });

  group('PircMotionPolicy action categories', () {
    test('full: transitions, snap and loops use the full design', () {
      const policy = PircMotionPolicy(PircMotionLevel.full);
      expect(policy.isFull, isTrue);
      expect(policy.isReduced, isFalse);
      expect(policy.isOff, isFalse);
      expect(policy.moves, isTrue);
      expect(policy.allowsLoops, isTrue);
      expect(policy.allowsSnap, isTrue);
      expect(policy.allowsCharacterReveal, isTrue);
      const enter = Duration(milliseconds: 300);
      const curve = Cubic(0.05, 0.7, 0.1, 1);
      expect(policy.transition(enter), enter);
      expect(policy.transitionCurve(curve), curve);
      expect(policy.fadeDuration, PircMotion.fast);
      expect(policy.fadeCurve, PircMotion.ease);
      const snap = Duration(milliseconds: 320);
      expect(policy.snap(snap), snap);
      expect(policy.snapCurve(curve), curve);
    });

    test('reduced: transitions fade 150 ms linear, snap jumps, loops stop', () {
      const policy = PircMotionPolicy(PircMotionLevel.reduced);
      expect(policy.isReduced, isTrue);
      expect(policy.moves, isFalse);
      expect(policy.allowsLoops, isFalse);
      expect(policy.allowsSnap, isFalse);
      expect(policy.allowsCharacterReveal, isFalse);
      expect(
        policy.transition(const Duration(milliseconds: 300)),
        PircMotion.fast,
      );
      expect(
        policy.transition(PircMotion.sheet),
        const Duration(milliseconds: 150),
      );
      expect(policy.transitionCurve(Curves.easeInOut), Curves.linear);
      expect(policy.fadeDuration, const Duration(milliseconds: 150));
      expect(policy.fadeCurve, Curves.linear);
      expect(policy.snap(const Duration(milliseconds: 320)), Duration.zero);
      expect(policy.snapCurve(Curves.easeInOut), Curves.linear);
    });

    test('off: everything reaches its end state with no transition', () {
      const policy = PircMotionPolicy(PircMotionLevel.off);
      expect(policy.isOff, isTrue);
      expect(policy.isFull, isFalse);
      expect(policy.moves, isFalse);
      expect(policy.allowsLoops, isFalse);
      expect(policy.allowsSnap, isFalse);
      expect(policy.allowsCharacterReveal, isFalse);
      expect(
        policy.transition(const Duration(milliseconds: 300)),
        Duration.zero,
      );
      expect(policy.transitionCurve(Curves.easeInOut), Curves.linear);
      expect(policy.fadeDuration, Duration.zero);
      expect(policy.fadeCurve, Curves.linear);
      expect(policy.snap(const Duration(milliseconds: 320)), Duration.zero);
    });
  });

  group('PircMotionScope', () {
    testWidgets('follows the system when no scope is present', (tester) async {
      final policy = ValueNotifier<PircMotionPolicy>(
        const PircMotionPolicy(PircMotionLevel.full),
      );
      Widget probe(bool systemReduced) => MediaQuery(
        data: MediaQueryData(disableAnimations: systemReduced),
        child: Builder(
          builder: (context) {
            policy.value = PircMotionPolicy.of(context);
            return const SizedBox.shrink();
          },
        ),
      );
      await tester.pumpWidget(probe(false));
      expect(policy.value.level, PircMotionLevel.full);
      await tester.pumpWidget(probe(true));
      expect(policy.value.level, PircMotionLevel.reduced);
      policy.dispose();
    });

    testWidgets('system reduced motion takes priority over full', (
      tester,
    ) async {
      final policy = ValueNotifier<PircMotionPolicy>(
        const PircMotionPolicy(PircMotionLevel.full),
      );
      await tester.pumpWidget(
        _MotionHost(
          preference: PircMotionPreference.full,
          systemReduced: true,
          child: Builder(
            builder: (context) {
              policy.value = PircMotionPolicy.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(policy.value.level, PircMotionLevel.reduced);

      await tester.pumpWidget(
        _MotionHost(
          preference: PircMotionPreference.off,
          systemReduced: false,
          child: Builder(
            builder: (context) {
              policy.value = PircMotionPolicy.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(policy.value.level, PircMotionLevel.off);
      policy.dispose();
    });

    testWidgets('changes to the scope or system setting update widgets', (
      tester,
    ) async {
      final policy = ValueNotifier<PircMotionPolicy>(
        const PircMotionPolicy(PircMotionLevel.full),
      );
      Widget build(PircMotionPreference preference, bool systemReduced) =>
          _MotionHost(
            preference: preference,
            systemReduced: systemReduced,
            child: Builder(
              builder: (context) {
                policy.value = PircMotionPolicy.of(context);
                return const SizedBox.shrink();
              },
            ),
          );

      await tester.pumpWidget(build(PircMotionPreference.system, false));
      expect(policy.value.level, PircMotionLevel.full);
      await tester.pumpWidget(build(PircMotionPreference.full, true));
      expect(policy.value.level, PircMotionLevel.reduced);
      await tester.pumpWidget(build(PircMotionPreference.off, true));
      expect(policy.value.level, PircMotionLevel.off);
      await tester.pumpWidget(build(PircMotionPreference.reduced, false));
      expect(policy.value.level, PircMotionLevel.reduced);
      policy.dispose();
    });

    testWidgets(
      'only the disableAnimations MediaQuery aspect rebuilds callers',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(375, 900);
        addTearDown(tester.view.reset);
        var builds = 0;
        PircMotionLevel? level;
        await tester.pumpWidget(
          MediaQuery.fromView(
            view: tester.view,
            child: PircMotionScope(
              preference: PircMotionPreference.system,
              child: _PolicyProbe(
                onBuild: (policy) {
                  builds++;
                  level = policy.level;
                },
              ),
            ),
          ),
        );
        expect(builds, 1);
        expect(level, PircMotionLevel.full);

        // Keyboard, size and padding changes do not affect the motion policy.
        tester.view.physicalSize = const Size(400, 900);
        await tester.pump();
        expect(builds, 1);
        expect(level, PircMotionLevel.full);

        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await tester.pump();
        expect(builds, 2);
        expect(level, PircMotionLevel.reduced);
      },
    );
  });

  group('policy-driven transitions', () {
    Future<void> pumpSample(
      WidgetTester tester, {
      required bool visible,
      required PircMotionPreference preference,
      bool systemReduced = false,
    }) => tester.pumpWidget(
      _MotionHost(
        preference: preference,
        systemReduced: systemReduced,
        child: _PolicySample(visible: visible),
      ),
    );

    testWidgets('full: a transition moves and fades over its full duration', (
      tester,
    ) async {
      await pumpSample(
        tester,
        visible: false,
        preference: PircMotionPreference.full,
      );
      await pumpSample(
        tester,
        visible: true,
        preference: PircMotionPreference.full,
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(_renderedOpacity(tester), greaterThan(0));
      expect(_renderedOpacity(tester), lessThan(1));
      expect(_slideY(tester), greaterThan(0));
      expect(_slideY(tester), lessThan(0.25));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_renderedOpacity(tester), 1);
      expect(_slideY(tester), 0);
    });

    testWidgets('reduced: a transition fades linearly without moving', (
      tester,
    ) async {
      await pumpSample(
        tester,
        visible: false,
        preference: PircMotionPreference.reduced,
      );
      await pumpSample(
        tester,
        visible: true,
        preference: PircMotionPreference.reduced,
      );
      expect(_slideY(tester), 0);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_renderedOpacity(tester), closeTo(0.5, 0.02));
      expect(_slideY(tester), 0);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_renderedOpacity(tester), 1);
      expect(_slideY(tester), 0);
    });

    testWidgets('reduced: system motion overrides the app full setting', (
      tester,
    ) async {
      await pumpSample(
        tester,
        visible: false,
        preference: PircMotionPreference.full,
        systemReduced: true,
      );
      await pumpSample(
        tester,
        visible: true,
        preference: PircMotionPreference.full,
        systemReduced: true,
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(_renderedOpacity(tester), closeTo(0.5, 0.02));
      expect(_slideY(tester), 0);
    });

    testWidgets('off: a transition reaches its end state immediately', (
      tester,
    ) async {
      await pumpSample(
        tester,
        visible: false,
        preference: PircMotionPreference.off,
      );
      await pumpSample(
        tester,
        visible: true,
        preference: PircMotionPreference.off,
      );
      expect(_renderedOpacity(tester), 1);
      expect(_slideY(tester), 0);
    });

    testWidgets('switching to off midway finishes the change', (tester) async {
      await pumpSample(
        tester,
        visible: false,
        preference: PircMotionPreference.full,
      );
      await pumpSample(
        tester,
        visible: true,
        preference: PircMotionPreference.full,
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(_renderedOpacity(tester), lessThan(1));
      await pumpSample(
        tester,
        visible: true,
        preference: PircMotionPreference.off,
      );
      await tester.pump();
      expect(_renderedOpacity(tester), 1);
      expect(_slideY(tester), 0);
    });
  });

  group('PircSwitch follows the motion policy', () {
    Widget host(
      PircMotionPreference preference, {
      bool systemReduced = false,
    }) => _MotionHost(
      preference: preference,
      systemReduced: systemReduced,
      child: MaterialApp(
        theme: PircTheme.of(Brightness.light),
        home: const Scaffold(body: _SwitchDemo()),
      ),
    );

    double knobLeft(WidgetTester tester) {
      final switchRect = tester.getRect(find.byKey(const Key('switch')));
      final knob = find.descendant(
        of: find.byKey(const Key('switch')),
        matching: find.byKey(const ValueKey('pirc-switch-knob')),
      );
      return tester.getTopLeft(knob).dx - switchRect.left;
    }

    testWidgets('full animates the knob; reduced and off jump to the end', (
      tester,
    ) async {
      await tester.pumpWidget(host(PircMotionPreference.full));
      expect(knobLeft(tester), 4);

      await tester.tap(find.byKey(const Key('switch')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(knobLeft(tester), greaterThan(4));
      expect(knobLeft(tester), lessThan(24));
      await tester.pump(const Duration(milliseconds: 200));
      expect(knobLeft(tester), 24);

      await tester.pumpWidget(host(PircMotionPreference.reduced));
      await tester.tap(find.byKey(const Key('switch')));
      await tester.pump();
      expect(knobLeft(tester), 4);

      await tester.pumpWidget(host(PircMotionPreference.off));
      await tester.tap(find.byKey(const Key('switch')));
      await tester.pump();
      expect(knobLeft(tester), 24);
    });

    testWidgets('system reduced motion stops the knob animation', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(PircMotionPreference.full, systemReduced: true),
      );
      expect(knobLeft(tester), 4);
      await tester.tap(find.byKey(const Key('switch')));
      await tester.pump();
      expect(knobLeft(tester), 24);
    });

    testWidgets('reduced or off mid-motion finishes the knob immediately', (
      tester,
    ) async {
      await tester.pumpWidget(host(PircMotionPreference.full));
      await tester.tap(find.byKey(const Key('switch')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(knobLeft(tester), greaterThan(4));
      expect(knobLeft(tester), lessThan(24));

      await tester.pumpWidget(host(PircMotionPreference.reduced));
      await tester.pump();
      expect(knobLeft(tester), 24);

      await tester.pumpWidget(host(PircMotionPreference.full));
      await tester.tap(find.byKey(const Key('switch')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(knobLeft(tester), greaterThan(4));
      expect(knobLeft(tester), lessThan(24));

      await tester.pumpWidget(host(PircMotionPreference.off));
      await tester.pump();
      expect(knobLeft(tester), 4);
    });
  });

  group('avatar working pulse uses the motion policy', () {
    Widget host(
      PircMotionPreference preference, {
      bool systemReduced = false,
    }) => _MotionHost(
      preference: preference,
      systemReduced: systemReduced,
      child: MaterialApp(
        theme: PircTheme.of(Brightness.light),
        home: const Scaffold(
          body: Avatar(name: 'T', status: AvatarStatus.working),
        ),
      ),
    );

    List<double> opacities(WidgetTester tester) => [
      for (final o in tester.widgetList<Opacity>(find.byType(Opacity)))
        o.opacity,
    ];

    testWidgets('pulses in full motion and stops when reduced or off', (
      tester,
    ) async {
      await tester.pumpWidget(host(PircMotionPreference.full));
      final first = opacities(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(opacities(tester), isNot(first));

      await tester.pumpWidget(host(PircMotionPreference.reduced));
      expect(opacities(tester), [1, 1, 1]);
      await tester.pump(const Duration(milliseconds: 300));
      expect(opacities(tester), [1, 1, 1]);

      await tester.pumpWidget(host(PircMotionPreference.off));
      expect(opacities(tester), [1, 1, 1]);
      await tester.pump(const Duration(milliseconds: 300));
      expect(opacities(tester), [1, 1, 1]);
    });

    testWidgets('stops when the system asks for less motion', (tester) async {
      await tester.pumpWidget(
        host(PircMotionPreference.full, systemReduced: true),
      );
      expect(opacities(tester), [1, 1, 1]);
      await tester.pump(const Duration(milliseconds: 300));
      expect(opacities(tester), [1, 1, 1]);
    });

    testWidgets('resumes when full motion is selected again', (tester) async {
      await tester.pumpWidget(host(PircMotionPreference.off));
      expect(opacities(tester), [1, 1, 1]);
      await tester.pumpWidget(host(PircMotionPreference.full));
      final first = opacities(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(opacities(tester), isNot(first));
    });

    testWidgets('duration and stagger follow the motion tokens', (
      tester,
    ) async {
      await tester.pumpWidget(host(PircMotionPreference.full));
      expect(opacities(tester), [0.45, 0.45, 0.45]);

      await tester.pump(PircMotion.typingDotStagger);
      final staggered = opacities(tester);
      expect(staggered[0], greaterThan(staggered[1]));
      expect(staggered[1], closeTo(staggered[2], 1e-9));

      await tester.pump(PircMotion.avatarPulse - PircMotion.typingDotStagger);
      for (final opacity in opacities(tester)) {
        expect(opacity, closeTo(0.45, 1e-6));
      }
    });
  });
}
