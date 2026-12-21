import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

Future<
  ({ValueNotifier<PircMotionPreference> preference, ValueNotifier<bool> ticker})
>
_pumpFeedbackSurface(
  WidgetTester tester,
  Widget Function() child, {
  Brightness brightness = Brightness.light,
  PircMotionPreference preference = PircMotionPreference.full,
  bool systemReduced = false,
  bool tickerMode = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(375, 800);
  addTearDown(tester.view.reset);
  final pref = ValueNotifier<PircMotionPreference>(preference);
  final ticker = ValueNotifier<bool>(tickerMode);
  addTearDown(pref.dispose);
  addTearDown(ticker.dispose);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: PircTheme.of(brightness),
      builder: (context, appChild) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: systemReduced),
        child: appChild!,
      ),
      home: ValueListenableBuilder<bool>(
        valueListenable: ticker,
        builder: (context, enabled, _) => TickerMode(
          enabled: enabled,
          child: ValueListenableBuilder<PircMotionPreference>(
            valueListenable: pref,
            builder: (context, value, _) => PircMotionScope(
              preference: value,
              child: Scaffold(body: Center(child: child())),
            ),
          ),
        ),
      ),
    ),
  );
  return (preference: pref, ticker: ticker);
}

double _shakeX(WidgetTester tester, {Key? key, bool skipOffstage = true}) {
  final transform = tester.widget<Transform>(
    find.byKey(
      key ?? PircInvalidShake.defaultTransformKey,
      skipOffstage: skipOffstage,
    ),
  );
  return transform.transform.storage[12];
}

Color _flashColor(
  WidgetTester tester, {
  Finder? within,
  bool skipOffstage = true,
}) {
  final key = find.byKey(
    PircAttentionFlash.defaultBackgroundKey,
    skipOffstage: skipOffstage,
  );
  final finder = within == null
      ? key
      : find.descendant(of: within, matching: key, skipOffstage: skipOffstage);
  return tester.widget<ColoredBox>(finder).color;
}

List<MethodCall> _recordHaptics(WidgetTester tester) {
  final calls = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') calls.add(call);
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

Future<void> _expectNoTicker(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 1));
  expect(tester.binding.transientCallbackCount, 0);
  await tester.pump();
  expect(tester.binding.hasScheduledFrame, isFalse);
}

void main() {
  group('PircInvalidShake', () {
    testWidgets('shakes 6 -> -6 -> -4 -> 3 -> 0 over 300 ms and rests', (
      tester,
    ) async {
      final controller = PircInvalidShakeController();
      addTearDown(controller.dispose);
      await _pumpFeedbackSurface(
        tester,
        () => PircInvalidShake(
          controller: controller,
          child: const SizedBox(key: Key('field'), width: 120, height: 40),
        ),
      );
      await tester.pump();
      expect(_shakeX(tester), 0);
      await _expectNoTicker(tester);

      controller.shake();
      await tester.pump();
      expect(_shakeX(tester), 0);
      expect(tester.binding.transientCallbackCount, 1);

      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), closeTo(6, 1e-6));
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), closeTo(-6, 1e-6));
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), closeTo(-4, 1e-6));
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), closeTo(3, 1e-6));
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), closeTo(0, 1e-6));
      await _expectNoTicker(tester);
    });

    testWidgets('a new trigger replaces a running shake without stacking', (
      tester,
    ) async {
      final controller = PircInvalidShakeController();
      addTearDown(controller.dispose);
      await _pumpFeedbackSurface(
        tester,
        () => PircInvalidShake(
          controller: controller,
          child: const SizedBox(width: 120, height: 40),
        ),
      );
      await tester.pump();
      controller.shake();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(_shakeX(tester), closeTo(-6, 1e-6));

      controller.shake();
      await tester.pump();
      expect(_shakeX(tester), 0);
      expect(tester.binding.transientCallbackCount, 1);
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), closeTo(6, 1e-6));
      await tester.pump(const Duration(milliseconds: 240));
      expect(_shakeX(tester), closeTo(0, 1e-6));
      await _expectNoTicker(tester);
    });

    testWidgets('reduced, off and system reduced motion only keep the field '
        'without moving', (tester) async {
      final cases = <(PircMotionPreference, bool)>[
        (PircMotionPreference.reduced, false),
        (PircMotionPreference.off, false),
        (PircMotionPreference.full, true),
      ];
      for (final (preference, systemReduced) in cases) {
        final controller = PircInvalidShakeController();
        addTearDown(controller.dispose);
        await _pumpFeedbackSurface(
          tester,
          () => PircInvalidShake(
            controller: controller,
            child: const Text('A name must be 1 to 60 characters.'),
          ),
          preference: preference,
          systemReduced: systemReduced,
        );
        await tester.pump();
        controller.shake();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(_shakeX(tester), 0, reason: '$preference $systemReduced');
        expect(find.text('A name must be 1 to 60 characters.'), findsOneWidget);
        await _expectNoTicker(tester);
      }
    });

    testWidgets('changing motion midway settles at rest with no replay', (
      tester,
    ) async {
      final controller = PircInvalidShakeController();
      addTearDown(controller.dispose);
      final host = await _pumpFeedbackSurface(
        tester,
        () => PircInvalidShake(
          controller: controller,
          child: const SizedBox(width: 120, height: 40),
        ),
      );
      await tester.pump();
      controller.shake();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), closeTo(6, 1e-6));

      host.preference.value = PircMotionPreference.off;
      await tester.pump();
      expect(_shakeX(tester), 0);
      await _expectNoTicker(tester);
      host.preference.value = PircMotionPreference.full;
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), 0, reason: 'no catch-up replay');
      await _expectNoTicker(tester);
    });

    testWidgets('hidden ticker branch ignores a trigger and stops a running '
        'shake without replay', (tester) async {
      final controller = PircInvalidShakeController();
      addTearDown(controller.dispose);
      final host = await _pumpFeedbackSurface(
        tester,
        () => PircInvalidShake(
          controller: controller,
          child: const SizedBox(width: 120, height: 40),
        ),
        tickerMode: false,
      );
      await tester.pump();
      controller.shake();
      await tester.pump();
      expect(_shakeX(tester), 0);
      await _expectNoTicker(tester);

      host.ticker.value = true;
      await tester.pump();
      expect(_shakeX(tester), 0, reason: 'hidden trigger does not replay');
      await _expectNoTicker(tester);

      controller.shake();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), closeTo(6, 1e-6));
      host.ticker.value = false;
      await tester.pump();
      expect(_shakeX(tester), 0);
      await _expectNoTicker(tester);
      host.ticker.value = true;
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), 0, reason: 'no catch-up replay');
      await _expectNoTicker(tester);
    });

    testWidgets('backgrounding stops a running shake and resume does not '
        'replay', (tester) async {
      addTearDown(() {
        if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
      });
      final controller = PircInvalidShakeController();
      addTearDown(controller.dispose);
      await _pumpFeedbackSurface(
        tester,
        () => PircInvalidShake(
          controller: controller,
          child: const SizedBox(width: 120, height: 40),
        ),
      );
      await tester.pump();
      controller.shake();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), closeTo(6, 1e-6));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(_shakeX(tester), 0);
      await _expectNoTicker(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), 0, reason: 'no catch-up replay');
      await _expectNoTicker(tester);
    });

    testWidgets('a cached child scrolled off-screen stops shaking and does not '
        'replay when scrolled back', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final shake = PircInvalidShakeController();
      addTearDown(shake.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: PircTheme.of(Brightness.light),
          home: Scaffold(
            body: SizedBox(
              height: 200,
              child: ListView.builder(
                controller: controller,
                scrollCacheExtent: const ScrollCacheExtent.pixels(800),
                itemExtent: 100,
                itemCount: 20,
                itemBuilder: (context, index) => index == 0
                    ? Center(
                        child: PircInvalidShake(
                          controller: shake,
                          child: const SizedBox(width: 100, height: 40),
                        ),
                      )
                    : SizedBox(key: ValueKey(index), height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      shake.shake();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), closeTo(6, 1e-6));

      controller.jumpTo(600);
      await tester.pump();
      expect(
        find.byKey(PircInvalidShake.defaultTransformKey, skipOffstage: false),
        findsOneWidget,
      );
      await _expectNoTicker(tester);
      expect(_shakeX(tester, skipOffstage: false), 0);

      controller.jumpTo(0);
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeX(tester), 0, reason: 'return shows rest without replay');
      await _expectNoTicker(tester);
    });
  });

  group('PircAttentionFlash', () {
    const base = Color(0xFF112233);

    testWidgets(
      'starts at rest when already active without replaying history',
      (tester) async {
        await _pumpFeedbackSurface(
          tester,
          () => const PircAttentionFlash(
            active: true,
            color: base,
            child: SizedBox(key: Key('row'), width: 200, height: 48),
          ),
        );
        await tester.pump();
        expect(_flashColor(tester), base);
        await _expectNoTicker(tester);
        await tester.pump(const Duration(milliseconds: 250));
        expect(_flashColor(tester), base);
        await _expectNoTicker(tester);
      },
    );

    testWidgets('flashes up in 250 ms and down in 600 ms, once', (
      tester,
    ) async {
      final active = ValueNotifier<bool>(false);
      addTearDown(active.dispose);
      await _pumpFeedbackSurface(
        tester,
        () => ValueListenableBuilder<bool>(
          valueListenable: active,
          builder: (context, value, _) => PircAttentionFlash(
            active: value,
            child: const SizedBox(key: Key('row'), width: 200, height: 48),
          ),
        ),
      );
      await tester.pump();
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);

      active.value = true;
      await tester.pump();
      expect(_flashColor(tester).a, 0);
      expect(tester.binding.transientCallbackCount, 1);

      await tester.pump(const Duration(milliseconds: 125));
      final midUp = _flashColor(tester);
      expect(midUp.a, greaterThan(0));
      expect(midUp.a, lessThan(1));

      await tester.pump(const Duration(milliseconds: 125));
      final peak = _flashColor(tester);
      expect(peak, PircTheme.colors(Brightness.light)['accent.soft']);

      await tester.pump(const Duration(milliseconds: 350));
      final midDown = _flashColor(tester);
      expect(midDown.a, greaterThan(0));
      expect(midDown.a, lessThan(peak.a));

      await tester.pump(const Duration(milliseconds: 250));
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);

      await tester.pump(const Duration(seconds: 1));
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);
    });

    testWidgets('keeps the rest color and blends accent.soft over it', (
      tester,
    ) async {
      final active = ValueNotifier<bool>(false);
      addTearDown(active.dispose);
      await _pumpFeedbackSurface(
        tester,
        () => ValueListenableBuilder<bool>(
          valueListenable: active,
          builder: (context, value, _) => PircAttentionFlash(
            active: value,
            color: base,
            child: const SizedBox(width: 200, height: 48),
          ),
        ),
      );
      await tester.pump();
      expect(_flashColor(tester), base);
      active.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final accent = PircTheme.colors(Brightness.light)['accent.soft']!;
      expect(_flashColor(tester), Color.alphaBlend(accent, base));
      await tester.pump(const Duration(milliseconds: 600));
      expect(_flashColor(tester), base);
      await _expectNoTicker(tester);
    });

    testWidgets('no repeat while still active; resolving stops a running '
        'flash; a later change flashes once', (tester) async {
      final active = ValueNotifier<bool>(false);
      addTearDown(active.dispose);
      final rebuild = ValueNotifier<int>(0);
      addTearDown(rebuild.dispose);
      await _pumpFeedbackSurface(
        tester,
        () => ValueListenableBuilder<int>(
          valueListenable: rebuild,
          builder: (context, _, _) => ValueListenableBuilder<bool>(
            valueListenable: active,
            builder: (context, value, _) => PircAttentionFlash(
              active: value,
              child: const SizedBox(width: 200, height: 48),
            ),
          ),
        ),
      );
      await tester.pump();
      active.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // A rebuild with active still true must not restart the flash.
      rebuild.value++;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        _flashColor(tester),
        PircTheme.colors(Brightness.light)['accent.soft'],
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);

      // Resolving attention mid-flash returns to rest at once.
      active.value = false;
      await tester.pump();
      active.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        _flashColor(tester),
        PircTheme.colors(Brightness.light)['accent.soft'],
      );
      active.value = false;
      await tester.pump();
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);

      // A later false -> true change plays one more flash.
      active.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_flashColor(tester).a, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 750));
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);
    });

    testWidgets('reduced motion pulses linearly for 150 ms; off skips it', (
      tester,
    ) async {
      for (final (preference, systemReduced) in [
        (PircMotionPreference.reduced, false),
        (PircMotionPreference.full, true),
      ]) {
        final active = ValueNotifier<bool>(false);
        addTearDown(active.dispose);
        await _pumpFeedbackSurface(
          tester,
          () => ValueListenableBuilder<bool>(
            valueListenable: active,
            builder: (context, value, _) => PircAttentionFlash(
              active: value,
              color: base,
              child: const SizedBox(width: 200, height: 48),
            ),
          ),
          preference: preference,
          systemReduced: systemReduced,
        );
        await tester.pump();
        active.value = true;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        final accent = PircTheme.colors(Brightness.light)['accent.soft']!;
        expect(_flashColor(tester), Color.alphaBlend(accent, base));
        await tester.pump(const Duration(milliseconds: 75));
        expect(_flashColor(tester), base);
        await _expectNoTicker(tester);
      }

      final active = ValueNotifier<bool>(false);
      addTearDown(active.dispose);
      await _pumpFeedbackSurface(
        tester,
        () => ValueListenableBuilder<bool>(
          valueListenable: active,
          builder: (context, value, _) => PircAttentionFlash(
            active: value,
            color: base,
            child: const SizedBox(width: 200, height: 48),
          ),
        ),
        preference: PircMotionPreference.off,
      );
      await tester.pump();
      active.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(_flashColor(tester), base);
      await _expectNoTicker(tester);
    });

    testWidgets('changing motion midway settles at rest with no replay', (
      tester,
    ) async {
      final active = ValueNotifier<bool>(false);
      addTearDown(active.dispose);
      final host = await _pumpFeedbackSurface(
        tester,
        () => ValueListenableBuilder<bool>(
          valueListenable: active,
          builder: (context, value, _) => PircAttentionFlash(
            active: value,
            child: const SizedBox(width: 200, height: 48),
          ),
        ),
      );
      await tester.pump();
      active.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      expect(_flashColor(tester).a, greaterThan(0));

      host.preference.value = PircMotionPreference.reduced;
      await tester.pump();
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);
      host.preference.value = PircMotionPreference.full;
      await tester.pump(const Duration(milliseconds: 125));
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);
    });

    testWidgets('hidden branch, background and off-screen cached child never '
        'tick or replay', (tester) async {
      addTearDown(() {
        if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
      });
      final active = ValueNotifier<bool>(false);
      addTearDown(active.dispose);
      final host = await _pumpFeedbackSurface(
        tester,
        () => ValueListenableBuilder<bool>(
          valueListenable: active,
          builder: (context, value, _) => PircAttentionFlash(
            active: value,
            child: const SizedBox(width: 200, height: 48),
          ),
        ),
        tickerMode: false,
      );
      await tester.pump();
      active.value = true;
      await tester.pump();
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);
      host.ticker.value = true;
      await tester.pump(const Duration(milliseconds: 250));
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);

      // Visible trigger, then backgrounding stops at rest and resume does not
      // replay.
      active.value = false;
      await tester.pump();
      active.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      expect(_flashColor(tester).a, greaterThan(0));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 250));
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);

      // Cached scroll child off-screen skips the flash and settles at rest.
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final offscreen = ValueNotifier<bool>(false);
      addTearDown(offscreen.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: PircTheme.of(Brightness.light),
          home: Scaffold(
            body: SizedBox(
              height: 200,
              child: ListView.builder(
                controller: scroll,
                scrollCacheExtent: const ScrollCacheExtent.pixels(800),
                itemExtent: 100,
                itemCount: 20,
                itemBuilder: (context, index) => index == 6
                    ? ValueListenableBuilder<bool>(
                        valueListenable: offscreen,
                        builder: (context, value, _) => PircAttentionFlash(
                          key: const ValueKey('offscreen-flash'),
                          active: value,
                          child: const SizedBox(height: 100),
                        ),
                      )
                    : SizedBox(height: 100, key: ValueKey(index)),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final offscreenFlash = find.byKey(
        const ValueKey('offscreen-flash'),
        skipOffstage: false,
      );
      expect(offscreenFlash, findsOneWidget);
      offscreen.value = true;
      await tester.pump();
      expect(
        _flashColor(tester, within: offscreenFlash, skipOffstage: false),
        const Color(0x00000000),
      );
      await _expectNoTicker(tester);

      scroll.jumpTo(600);
      await tester.pump();
      expect(
        _flashColor(tester, within: offscreenFlash, skipOffstage: false),
        const Color(0x00000000),
        reason: 'revealing the row does not replay the missed flash',
      );
      await _expectNoTicker(tester);
    });

    testWidgets('a running flash stops when cached off-screen and does not '
        'replay on return', (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final active = ValueNotifier<bool>(false);
      addTearDown(active.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: PircTheme.of(Brightness.light),
          home: Scaffold(
            body: SizedBox(
              height: 200,
              child: ListView.builder(
                controller: scroll,
                scrollCacheExtent: const ScrollCacheExtent.pixels(800),
                itemExtent: 100,
                itemCount: 20,
                itemBuilder: (context, index) => index == 0
                    ? ValueListenableBuilder<bool>(
                        valueListenable: active,
                        builder: (context, value, _) => PircAttentionFlash(
                          active: value,
                          child: const SizedBox(height: 100),
                        ),
                      )
                    : SizedBox(height: 100, key: ValueKey(index)),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      active.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      expect(_flashColor(tester).a, greaterThan(0));

      scroll.jumpTo(600);
      await tester.pump();
      await _expectNoTicker(tester);
      expect(_flashColor(tester, skipOffstage: false), const Color(0x00000000));

      scroll.jumpTo(0);
      await tester.pump(const Duration(milliseconds: 125));
      expect(_flashColor(tester), const Color(0x00000000));
      await _expectNoTicker(tester);
    });

    testWidgets('never calls haptics', (tester) async {
      final calls = _recordHaptics(tester);
      final active = ValueNotifier<bool>(false);
      addTearDown(active.dispose);
      await _pumpFeedbackSurface(
        tester,
        () => ValueListenableBuilder<bool>(
          valueListenable: active,
          builder: (context, value, _) => PircAttentionFlash(
            active: value,
            child: const SizedBox(width: 200, height: 48),
          ),
        ),
      );
      await tester.pump();
      active.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 850));
      expect(calls, isEmpty);
      await _expectNoTicker(tester);
    });
  });
}
