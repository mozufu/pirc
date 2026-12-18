import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:pirc_ui/src/components/pot_badge.dart';
import 'package:pirc_ui/src/components/pot_painter.dart';

const _unset = Object();

class _Cfg {
  const _Cfg({
    this.name = 'Researcher',
    this.statusLabel = 'working',
    this.diameter = 48,
    this.mood = PotMood.working,
    this.surface = PotSurface.dm,
    this.mode = PotMode.creature,
    this.badge,
    this.seed = 1,
    this.phaseSeed,
    this.preference = PircMotionPreference.full,
    this.systemReduced = false,
    this.tickerMode = true,
    this.offstage = false,
    this.useVisibility = false,
    this.visible = true,
    this.naturalIdle = true,
    this.animate = true,
    this.image,
    this.excludeSemantics = false,
  });

  final String name;
  final String statusLabel;
  final double diameter;
  final PotMood mood;
  final PotSurface surface;
  final PotMode mode;
  final PotBadge? badge;
  final int seed;
  final int? phaseSeed;
  final PircMotionPreference preference;
  final bool systemReduced;
  final bool tickerMode;
  final bool offstage;
  final bool useVisibility;
  final bool visible;
  final bool naturalIdle;
  final bool animate;
  final ImageProvider? image;
  final bool excludeSemantics;

  _Cfg copyWith({
    String? name,
    String? statusLabel,
    double? diameter,
    PotMood? mood,
    PotSurface? surface,
    PotMode? mode,
    Object? badge = _unset,
    int? seed,
    Object? phaseSeed = _unset,
    PircMotionPreference? preference,
    bool? systemReduced,
    bool? tickerMode,
    bool? offstage,
    bool? useVisibility,
    bool? visible,
    bool? naturalIdle,
    bool? animate,
    Object? image = _unset,
    bool? excludeSemantics,
  }) => _Cfg(
    name: name ?? this.name,
    statusLabel: statusLabel ?? this.statusLabel,
    diameter: diameter ?? this.diameter,
    mood: mood ?? this.mood,
    surface: surface ?? this.surface,
    mode: mode ?? this.mode,
    badge: identical(badge, _unset) ? this.badge : badge as PotBadge?,
    seed: seed ?? this.seed,
    phaseSeed: identical(phaseSeed, _unset)
        ? this.phaseSeed
        : phaseSeed as int?,
    preference: preference ?? this.preference,
    systemReduced: systemReduced ?? this.systemReduced,
    tickerMode: tickerMode ?? this.tickerMode,
    offstage: offstage ?? this.offstage,
    useVisibility: useVisibility ?? this.useVisibility,
    visible: visible ?? this.visible,
    naturalIdle: naturalIdle ?? this.naturalIdle,
    animate: animate ?? this.animate,
    image: identical(image, _unset) ? this.image : image as ImageProvider?,
    excludeSemantics: excludeSemantics ?? this.excludeSemantics,
  );
}

class _Host extends StatelessWidget {
  const _Host({required this.cfg});

  final ValueNotifier<_Cfg> cfg;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: PircTheme.of(Brightness.light),
    home: Scaffold(
      body: ValueListenableBuilder<_Cfg>(
        valueListenable: cfg,
        builder: (context, c, _) {
          Widget child = PircPotAvatar(
            name: c.name,
            statusLabel: c.statusLabel,
            color: PircPot.paletteDefault.first,
            diameter: c.diameter,
            surface: c.surface,
            mode: c.mode,
            seed: c.seed,
            phaseSeed: c.phaseSeed,
            presentation: PotPresentation(
              mood: c.mood,
              badge: c.badge,
              animate: c.animate,
            ),
            naturalIdle: c.naturalIdle,
            image: c.image,
            excludeSemantics: c.excludeSemantics,
          );
          if (c.useVisibility) {
            child = Visibility(
              visible: c.visible,
              maintainState: true,
              child: child,
            );
          }
          child = Offstage(offstage: c.offstage, child: child);
          child = TickerMode(enabled: c.tickerMode, child: child);
          return MediaQuery(
            data: MediaQueryData(
              size: const Size(375, 800),
              disableAnimations: c.systemReduced,
            ),
            child: PircMotionScope(
              preference: c.preference,
              child: Center(child: child),
            ),
          );
        },
      ),
    ),
  );
}

Future<ValueNotifier<_Cfg>> _pumpHost(
  WidgetTester tester, [
  _Cfg cfg = const _Cfg(),
]) async {
  final notifier = ValueNotifier<_Cfg>(cfg);
  addTearDown(notifier.dispose);
  await tester.pumpWidget(_Host(cfg: notifier));
  return notifier;
}

int _scheduledTickers(WidgetTester tester) =>
    tester.binding.transientCallbackCount;

Future<void> _expectStopped(WidgetTester tester) async {
  expect(_scheduledTickers(tester), 0);
  await tester.pump();
  expect(tester.binding.hasScheduledFrame, isFalse);
}

void main() {
  group('semantics and structure', () {
    testWidgets('reads name and state once and can hide its semantics', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        final cfg = await _pumpHost(
          tester,
          const _Cfg(mood: PotMood.paused, surface: PotSurface.list),
        );
        await tester.pump();
        expect(find.bySemanticsLabel('Researcher, working'), findsOneWidget);

        cfg.value = cfg.value.copyWith(name: 'Butler', statusLabel: '');
        await tester.pump();
        expect(find.bySemanticsLabel('Butler'), findsOneWidget);

        cfg.value = cfg.value.copyWith(excludeSemantics: true);
        await tester.pump();
        expect(find.bySemanticsLabel('Butler'), findsNothing);
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('passes resolved theme font, fallback and locale to painter', (
      tester,
    ) async {
      final base = PircTheme.of(Brightness.light);
      final textTheme = base.textTheme.apply(
        fontFamily: 'PircTestFont',
        fontFamilyFallback: const ['PircFallback'],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: base.copyWith(textTheme: textTheme),
          home: Builder(
            builder: (context) => Localizations.override(
              context: context,
              locale: const Locale('zh', 'TW'),
              child: const Scaffold(
                body: PircPotAvatar(
                  name: 'Researcher',
                  statusLabel: 'paused',
                  color: Color(0xFFA9BCDD),
                  diameter: 48,
                  surface: PotSurface.dm,
                  mode: PotMode.solid,
                  presentation: PotPresentation(mood: PotMood.paused),
                  naturalIdle: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final customPaint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(PircPotAvatar),
          matching: find.byType(CustomPaint),
        ),
      );
      final painter = customPaint.painter! as PotPainter;
      expect(painter.fontFamily, 'PircTestFont');
      expect(painter.fontFamilyFallback, const ['PircFallback']);
      expect(painter.locale, const Locale('zh', 'TW'));
    });

    testWidgets('paints inside a local RepaintBoundary without clipping', (
      tester,
    ) async {
      await _pumpHost(
        tester,
        const _Cfg(mood: PotMood.paused, surface: PotSurface.dm),
      );
      await tester.pump();
      final avatar = find.byType(PircPotAvatar);
      expect(tester.getSize(avatar), const Size(48, 48));
      expect(
        find.descendant(of: avatar, matching: find.byType(RepaintBoundary)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: avatar, matching: find.byType(CustomPaint)),
        findsOneWidget,
      );
      final paint = tester.widget<CustomPaint>(
        find.descendant(of: avatar, matching: find.byType(CustomPaint)),
      );
      expect(paint.painter, isNotNull);
      for (final clip in const [ClipRect, ClipOval, ClipRRect, ClipPath]) {
        expect(
          find.descendant(of: avatar, matching: find.byType(clip)),
          findsNothing,
        );
      }
    });

    testWidgets('handles mode and diameter changes without clipping', (
      tester,
    ) async {
      final cfg = await _pumpHost(
        tester,
        const _Cfg(
          mode: PotMode.solid,
          mood: PotMood.paused,
          surface: PotSurface.history,
        ),
      );
      await tester.pump();
      cfg.value = cfg.value.copyWith(mode: PotMode.image, diameter: 88);
      await tester.pump();
      expect(tester.getSize(find.byType(PircPotAvatar)), const Size(88, 88));
      expect(tester.takeException(), isNull);
    });
  });

  group('ticker lifecycle', () {
    testWidgets('runs one ticker while visible and stops when motion ends', (
      tester,
    ) async {
      final cfg = await _pumpHost(tester);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_scheduledTickers(tester), 1);

      cfg.value = cfg.value.copyWith(mood: PotMood.paused);
      await tester.pump();
      await _expectStopped(tester);

      cfg.value = cfg.value.copyWith(mood: PotMood.working);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
    });

    testWidgets('stops for reduced and off motion and follows the system', (
      tester,
    ) async {
      final cfg = await _pumpHost(tester);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);

      cfg.value = cfg.value.copyWith(preference: PircMotionPreference.reduced);
      await tester.pump();
      await _expectStopped(tester);

      cfg.value = cfg.value.copyWith(preference: PircMotionPreference.off);
      await tester.pump();
      await _expectStopped(tester);

      cfg.value = cfg.value.copyWith(
        preference: PircMotionPreference.full,
        systemReduced: true,
      );
      await tester.pump();
      await _expectStopped(tester);

      cfg.value = cfg.value.copyWith(systemReduced: false);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
    });

    testWidgets('history avatars never tick or wake', (tester) async {
      final cfg = await _pumpHost(
        tester,
        const _Cfg(surface: PotSurface.history),
      );
      await tester.pump();
      await _expectStopped(tester);
      await tester.pump(const Duration(seconds: 20));
      await _expectStopped(tester);

      cfg.value = cfg.value.copyWith(surface: PotSurface.dm);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
    });

    testWidgets('natural idle off leaves idle without a wake timer', (
      tester,
    ) async {
      final cfg = await _pumpHost(
        tester,
        const _Cfg(
          mood: PotMood.idle,
          naturalIdle: false,
          surface: PotSurface.list,
        ),
      );
      await tester.pump();
      await _expectStopped(tester);
      await tester.pump(const Duration(seconds: 20));
      await _expectStopped(tester);

      cfg.value = cfg.value.copyWith(mood: PotMood.working);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
    });

    testWidgets('hidden ticker mode stops and restores the ticker', (
      tester,
    ) async {
      final cfg = await _pumpHost(tester);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);

      cfg.value = cfg.value.copyWith(tickerMode: false);
      await tester.pump();
      await _expectStopped(tester);

      cfg.value = cfg.value.copyWith(tickerMode: true);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
    });

    testWidgets('hidden Visibility and Offstage stop the ticker', (
      tester,
    ) async {
      final cfg = await _pumpHost(tester, const _Cfg(useVisibility: true));
      await tester.pump();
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
    });

    testWidgets('background stops and resume restarts without catch-up', (
      tester,
    ) async {
      addTearDown(() {
        if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
      });
      await _pumpHost(tester);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await _expectStopped(tester);
      await tester.pump(const Duration(seconds: 5));
      await _expectStopped(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
    });

    testWidgets(
      'scrolling a cached child offscreen stops it and back resumes',
      (tester) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);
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
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return const Center(
                        child: PircPotAvatar(
                          key: ValueKey('visible-idle'),
                          name: 'Idle',
                          statusLabel: 'idle',
                          color: Color(0xFFA8C9B4),
                          diameter: 48,
                          surface: PotSurface.list,
                          naturalIdle: false,
                        ),
                      );
                    }
                    if (index == 6) {
                      return const Center(
                        child: PircPotAvatar(
                          key: ValueKey('offscreen-worker'),
                          name: 'Worker',
                          statusLabel: 'working',
                          color: Color(0xFFA9BCDD),
                          diameter: 48,
                          surface: PotSurface.dm,
                          presentation: PotPresentation(mood: PotMood.working),
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('offscreen-worker'), skipOffstage: false),
          findsOneWidget,
        );
        expect(_scheduledTickers(tester), 0);

        controller.jumpTo(600);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('offscreen-worker'), skipOffstage: false),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('visible-idle'), skipOffstage: false),
          findsOneWidget,
        );
        expect(_scheduledTickers(tester), 1);

        controller.jumpTo(0);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('offscreen-worker'), skipOffstage: false),
          findsOneWidget,
        );
        expect(_scheduledTickers(tester), 0);
      },
    );

    testWidgets('disposing removes the ticker and pending wake timer', (
      tester,
    ) async {
      final idle = await _pumpHost(
        tester,
        const _Cfg(mood: PotMood.idle, surface: PotSurface.list),
      );
      await tester.pump();
      expect(_scheduledTickers(tester), 0);
      expect(idle.value.mood, PotMood.idle);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
      expect(tester.takeException(), isNull);

      await _pumpHost(tester);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
      await tester.pumpWidget(const SizedBox());
      expect(_scheduledTickers(tester), 0);
      await tester.pump(const Duration(seconds: 10));
      expect(tester.takeException(), isNull);
    });

    testWidgets('animate false hard-blocks the ticker and wake timer', (
      tester,
    ) async {
      final cfg = await _pumpHost(
        tester,
        const _Cfg(animate: false, surface: PotSurface.dm),
      );
      await tester.pump();
      await _expectStopped(tester);
      await tester.pump(const Duration(seconds: 20));
      await _expectStopped(tester);

      cfg.value = cfg.value.copyWith(animate: true);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);

      cfg.value = cfg.value.copyWith(
        animate: false,
        mood: PotMood.idle,
        naturalIdle: true,
      );
      await tester.pump();
      await _expectStopped(tester);
      await tester.pump(const Duration(seconds: 20));
      await _expectStopped(tester);
    });

    testWidgets('retarget after a long idle starts at the current time', (
      tester,
    ) async {
      final cfg = await _pumpHost(
        tester,
        const _Cfg(
          mood: PotMood.idle,
          naturalIdle: false,
          surface: PotSurface.dm,
        ),
      );
      await tester.pump();
      await _expectStopped(tester);
      await tester.pump(const Duration(seconds: 8));
      expect(_scheduledTickers(tester), 0);

      cfg.value = cfg.value.copyWith(mood: PotMood.received);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
      await tester.pump(const Duration(milliseconds: 200));
      expect(_scheduledTickers(tester), 1);
      await tester.pump(const Duration(milliseconds: 300));
      expect(_scheduledTickers(tester), 0);
    });

    testWidgets('onstage return with an identical child resumes the ticker', (
      tester,
    ) async {
      final hidden = ValueNotifier<bool>(false);
      addTearDown(hidden.dispose);
      const avatar = PircPotAvatar(
        key: ValueKey('same-offstage-worker'),
        name: 'Worker',
        statusLabel: 'working',
        color: Color(0xFFA9BCDD),
        diameter: 48,
        surface: PotSurface.dm,
        presentation: PotPresentation(mood: PotMood.working),
      );
      await tester.pumpWidget(_OffstageHost(offstage: hidden, avatar: avatar));
      await tester.pump();
      expect(_scheduledTickers(tester), 1);

      hidden.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await _expectStopped(tester);

      hidden.value = false;
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
    });

    testWidgets('ticker mode re-enable checks visibility after the frame', (
      tester,
    ) async {
      final enabled = ValueNotifier<bool>(false);
      addTearDown(enabled.dispose);
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _TickerModeListHost(enabled: enabled, controller: controller),
      );
      await tester.pump();
      expect(_scheduledTickers(tester), 0);

      controller.jumpTo(600);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('mode-worker'), skipOffstage: false),
        findsOneWidget,
      );

      enabled.value = true;
      await tester.pump();
      expect(_scheduledTickers(tester), 0);
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);

      controller.jumpTo(0);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
    });
  });

  group('badge foreground', () {
    testWidgets('paints a solid badge over the avatar and overhangs the box', (
      tester,
    ) async {
      final boundaryKey = GlobalKey();
      const background = Color(0xFFFFFFFF);
      await tester.pumpWidget(
        MaterialApp(
          theme: PircTheme.of(Brightness.light),
          home: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: boundaryKey,
                child: ColoredBox(
                  color: background,
                  child: SizedBox(
                    width: 80,
                    height: 80,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: PircPotAvatar(
                        name: 'Worker',
                        statusLabel: 'working',
                        color: PircPot.paletteDefault.first,
                        diameter: 48,
                        surface: PotSurface.list,
                        mode: PotMode.solid,
                        presentation: const PotPresentation(
                          mood: PotMood.idle,
                          badge: PotBadge.working,
                        ),
                        background: background,
                        showInitial: false,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final customPaint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(PircPotAvatar),
          matching: find.byType(CustomPaint),
        ),
      );
      final painter = customPaint.painter! as PotPainter;
      final badgePainter = customPaint.foregroundPainter! as PotBadgePainter;
      expect(badgePainter, isA<PotBadgePainter>());
      expect(badgePainter.driver, same(painter.driver));
      expect(badgePainter.diameter, 48);
      expect(badgePainter.background, background);
      expect(badgePainter.shapeId, painter.shapeId);
      expect(badgePainter.seed, painter.seed);

      final boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final rendered = await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return data!.buffer.asUint8List();
      });
      Color pixel(int x, int y) {
        final i = (y * 80 + x) * 4;
        return Color.fromARGB(
          rendered![i + 3],
          rendered[i],
          rendered[i + 1],
          rendered[i + 2],
        );
      }

      final expected = PircTheme.colors(Brightness.light)['status.success']!;
      final actual = pixel(50, 40);
      expect((actual.r - expected.r).abs() * 255, lessThanOrEqualTo(3));
      expect((actual.g - expected.g).abs() * 255, lessThanOrEqualTo(3));
      expect((actual.b - expected.b).abs() * 255, lessThanOrEqualTo(3));
      expect((actual.a - expected.a).abs() * 255, lessThanOrEqualTo(3));
    });

    testWidgets('a static solid badge has no ticker and no wake timer', (
      tester,
    ) async {
      await _pumpHost(
        tester,
        const _Cfg(
          mode: PotMode.solid,
          surface: PotSurface.list,
          mood: PotMood.idle,
          badge: PotBadge.waiting,
          naturalIdle: true,
        ),
      );
      await tester.pump();
      expect(_scheduledTickers(tester), 0);
      await _expectStopped(tester);

      final customPaint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(PircPotAvatar),
          matching: find.byType(CustomPaint),
        ),
      );
      final badgePainter = customPaint.foregroundPainter! as PotBadgePainter;
      expect(badgePainter.driver.needsTicker, isFalse);
      expect(badgePainter.driver.nextWake, isNull);
      await tester.pump(const Duration(seconds: 20));
      await _expectStopped(tester);
    });

    testWidgets('typing badge shares the driver ticker and stops when static', (
      tester,
    ) async {
      final cfg = await _pumpHost(
        tester,
        const _Cfg(
          mode: PotMode.solid,
          surface: PotSurface.list,
          mood: PotMood.idle,
          badge: PotBadge.typing,
        ),
      );
      await tester.pump();
      expect(_scheduledTickers(tester), 1);
      final customPaint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(PircPotAvatar),
          matching: find.byType(CustomPaint),
        ),
      );
      final badgePainter = customPaint.foregroundPainter! as PotBadgePainter;
      expect(badgePainter.driver.needsTicker, isTrue);

      cfg.value = cfg.value.copyWith(badge: PotBadge.paused);
      await tester.pump();
      await _expectStopped(tester);

      cfg.value = cfg.value.copyWith(badge: PotBadge.typing);
      await tester.pump();
      expect(_scheduledTickers(tester), 1);

      cfg.value = cfg.value.copyWith(preference: PircMotionPreference.reduced);
      await tester.pump();
      await _expectStopped(tester);
    });

    testWidgets(
      'idle wake starts the blink ticker and stops after the window',
      (tester) async {
        await _pumpHost(
          tester,
          const _Cfg(
            mood: PotMood.idle,
            surface: PotSurface.profile,
            seed: 0,
            phaseSeed: 0,
            naturalIdle: true,
          ),
        );
        await tester.pump();
        expect(_scheduledTickers(tester), 0);
        await _expectStopped(tester);

        await tester.pump(const Duration(milliseconds: 5200));
        expect(_scheduledTickers(tester), 0);
        await tester.pump(const Duration(milliseconds: 20));
        expect(_scheduledTickers(tester), 1);
        await tester.pump(const Duration(milliseconds: 500));
        expect(_scheduledTickers(tester), 0);

        await tester.pumpWidget(const SizedBox());
      },
    );
  });

  group('image stream', () {
    int handles(ui.Image image) =>
        image.debugGetOpenHandleStackTraces()!.length;

    testWidgets(
      'owns listener handles, defers painted replacement and disposes stale ones',
      (tester) async {
        final image1 = (await tester.runAsync(
          () => createTestImage(cache: false),
        ))!;
        final image2 = (await tester.runAsync(
          () => createTestImage(cache: false),
        ))!;
        addTearDown(image1.dispose);
        addTearDown(image2.dispose);

        final first = _TestImageProvider();
        final cfg = await _pumpHost(
          tester,
          _Cfg(mood: PotMood.paused, surface: PotSurface.dm, image: first),
        );
        await tester.pump();
        expect(first.loadCount, 1);
        expect(first.completer.listenerCount, 1);
        expect(handles(image1), 1);

        // The listener owns the ImageInfo it receives. The original handle,
        // the completer's current handle and the widget's painted handle are
        // all that remain.
        first.completer.emitImage(image1);
        expect(handles(image1), 3);
        await tester.pump();
        expect(handles(image1), 3);

        // A duplicate frame is a new owned handle and must be disposed at
        // once instead of leaking.
        first.completer.emitImage(image1);
        expect(handles(image1), 3);
        await tester.pump();
        expect(handles(image1), 3);

        cfg.value = cfg.value.copyWith(mood: PotMood.idle);
        await tester.pump();
        expect(first.loadCount, 1);
        expect(handles(image1), 3);

        // Replacing a painted image keeps the old handle alive during the
        // replacement frame and disposes it in the post-frame callback.
        first.completer.emitImage(image2);
        expect(handles(image1), 2);
        expect(handles(image2), 3);
        await tester.pump();
        expect(handles(image1), 1);
        expect(handles(image2), 3);

        // A stale callback from the previous stream still owns a handle; the
        // ignored callback releases it immediately.
        final oldListener = first.completer.activeListener!;
        final second = _TestImageProvider();
        cfg.value = cfg.value.copyWith(image: second);
        await tester.pump();
        expect(first.completer.listenerCount, 0);
        expect(second.loadCount, 1);
        expect(handles(image2), 1);
        oldListener.onImage(ImageInfo(image: image2.clone()), false);
        expect(handles(image2), 1);

        // An error clears the painted image after the current frame.
        second.completer.emitImage(image1);
        await tester.pump();
        expect(handles(image1), 3);
        second.completer.fail(StateError('broken image'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(handles(image1), 2);

        // Unmounting releases the stream handle; a late callback after
        // dispose must still dispose its owned handle.
        final secondListener = second.completer.activeListener!;
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(handles(image1), 1);
        secondListener.onImage(ImageInfo(image: image1.clone()), false);
        expect(handles(image1), 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('takes ownership of a synchronously delivered image', (
      tester,
    ) async {
      final image = (await tester.runAsync(
        () => createTestImage(cache: false),
      ))!;
      addTearDown(image.dispose);
      final provider = _TestImageProvider();
      provider.completer.emitImage(image);
      await _pumpHost(
        tester,
        _Cfg(mood: PotMood.paused, surface: PotSurface.dm, image: provider),
      );
      await tester.pump();
      expect(provider.completer.listenerCount, 1);
      expect(handles(image), 3);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(handles(image), 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('does not re-resolve on unrelated rebuilds', (tester) async {
      final provider = _TestImageProvider();
      final cfg = await _pumpHost(
        tester,
        _Cfg(mood: PotMood.paused, surface: PotSurface.dm, image: provider),
      );
      await tester.pump();
      expect(provider.loadCount, 1);
      expect(provider.completer.listenerCount, 1);

      cfg.value = cfg.value.copyWith(mood: PotMood.idle);
      await tester.pump();
      cfg.value = cfg.value.copyWith(diameter: 88);
      await tester.pump();
      expect(provider.loadCount, 1);
      expect(provider.completer.listenerCount, 1);

      await tester.pumpWidget(const SizedBox());
      expect(provider.completer.listenerCount, 0);
      expect(tester.takeException(), isNull);
    });
  });
}

class _OffstageHost extends StatelessWidget {
  const _OffstageHost({required this.offstage, required this.avatar});

  final ValueNotifier<bool> offstage;
  final Widget avatar;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: PircTheme.of(Brightness.light),
    home: Scaffold(
      body: ValueListenableBuilder<bool>(
        valueListenable: offstage,
        builder: (context, hidden, _) => MediaQuery(
          data: const MediaQueryData(size: Size(375, 800)),
          child: PircMotionScope(
            preference: PircMotionPreference.full,
            child: Offstage(
              offstage: hidden,
              child: Center(child: avatar),
            ),
          ),
        ),
      ),
    ),
  );
}

class _TickerModeListHost extends StatelessWidget {
  const _TickerModeListHost({required this.enabled, required this.controller});

  final ValueNotifier<bool> enabled;
  final ScrollController controller;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: PircTheme.of(Brightness.light),
    home: Scaffold(
      body: ValueListenableBuilder<bool>(
        valueListenable: enabled,
        builder: (context, on, _) => MediaQuery(
          data: const MediaQueryData(size: Size(375, 800)),
          child: PircMotionScope(
            preference: PircMotionPreference.full,
            child: TickerMode(
              enabled: on,
              child: SizedBox(
                height: 200,
                child: ListView.builder(
                  controller: controller,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(800),
                  itemExtent: 100,
                  itemCount: 20,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return const Center(
                        child: PircPotAvatar(
                          key: ValueKey('mode-worker'),
                          name: 'Worker',
                          statusLabel: 'working',
                          color: Color(0xFFA9BCDD),
                          diameter: 48,
                          surface: PotSurface.dm,
                          presentation: PotPresentation(mood: PotMood.working),
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _TestImageProvider extends ImageProvider<_TestImageProvider> {
  final _TestCompleter completer = _TestCompleter();
  int loadCount = 0;

  @override
  Future<_TestImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_TestImageProvider>(this);

  @override
  void resolveStreamForKey(
    ImageConfiguration configuration,
    ImageStream stream,
    _TestImageProvider key,
    ImageErrorListener handleError,
  ) {
    loadCount++;
    stream.setCompleter(completer);
  }

  @override
  ImageStreamCompleter loadImage(
    _TestImageProvider key,
    ImageDecoderCallback decode,
  ) => completer;
}

class _TestCompleter extends ImageStreamCompleter {
  final List<ImageStreamListener> _registered = <ImageStreamListener>[];
  bool _disposed = false;

  int get listenerCount => _registered.length;

  ImageStreamListener? get activeListener =>
      _registered.isEmpty ? null : _registered.last;

  @override
  void addListener(ImageStreamListener listener) {
    _registered.add(listener);
    super.addListener(listener);
  }

  @override
  void removeListener(ImageStreamListener listener) {
    _registered.remove(listener);
    super.removeListener(listener);
  }

  @override
  void onDisposed() {
    _disposed = true;
    super.onDisposed();
  }

  /// Emits a new frame through the real stream contract: the completer keeps
  /// one handle and every listener receives its own owned ImageInfo handle.
  void emitImage(ui.Image source, {String? debugLabel}) {
    if (_disposed) return;
    setImage(
      ImageInfo(image: source.clone(), scale: 1.0, debugLabel: debugLabel),
    );
  }

  void fail(Object error) {
    if (_disposed) return;
    reportError(
      context: ErrorDescription('test image'),
      exception: error,
      stack: StackTrace.empty,
    );
  }
}
