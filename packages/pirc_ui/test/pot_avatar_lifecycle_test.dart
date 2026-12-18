import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _unset = Object();

class _Cfg {
  const _Cfg({
    this.name = 'Researcher',
    this.statusLabel = 'working',
    this.diameter = 48,
    this.mood = PotMood.working,
    this.surface = PotSurface.dm,
    this.mode = PotMode.creature,
    this.preference = PircMotionPreference.full,
    this.systemReduced = false,
    this.tickerMode = true,
    this.offstage = false,
    this.useVisibility = false,
    this.visible = true,
    this.naturalIdle = true,
    this.image,
    this.excludeSemantics = false,
  });

  final String name;
  final String statusLabel;
  final double diameter;
  final PotMood mood;
  final PotSurface surface;
  final PotMode mode;
  final PircMotionPreference preference;
  final bool systemReduced;
  final bool tickerMode;
  final bool offstage;
  final bool useVisibility;
  final bool visible;
  final bool naturalIdle;
  final ImageProvider? image;
  final bool excludeSemantics;

  _Cfg copyWith({
    String? name,
    String? statusLabel,
    double? diameter,
    PotMood? mood,
    PotSurface? surface,
    PotMode? mode,
    PircMotionPreference? preference,
    bool? systemReduced,
    bool? tickerMode,
    bool? offstage,
    bool? useVisibility,
    bool? visible,
    bool? naturalIdle,
    Object? image = _unset,
    bool? excludeSemantics,
  }) => _Cfg(
    name: name ?? this.name,
    statusLabel: statusLabel ?? this.statusLabel,
    diameter: diameter ?? this.diameter,
    mood: mood ?? this.mood,
    surface: surface ?? this.surface,
    mode: mode ?? this.mode,
    preference: preference ?? this.preference,
    systemReduced: systemReduced ?? this.systemReduced,
    tickerMode: tickerMode ?? this.tickerMode,
    offstage: offstage ?? this.offstage,
    useVisibility: useVisibility ?? this.useVisibility,
    visible: visible ?? this.visible,
    naturalIdle: naturalIdle ?? this.naturalIdle,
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
            presentation: PotPresentation(mood: c.mood),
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
  });

  group('image stream', () {
    testWidgets('resolves once, swaps streams and handles errors safely', (
      tester,
    ) async {
      final first = _TestImageProvider();
      final cfg = await _pumpHost(
        tester,
        _Cfg(mood: PotMood.paused, surface: PotSurface.dm, image: first),
      );
      await tester.pump();
      expect(first.loadCount, 1);
      final firstInitialListeners = first.completer.listenerCount;
      expect(firstInitialListeners, greaterThanOrEqualTo(1));

      cfg.value = cfg.value.copyWith(mood: PotMood.idle);
      await tester.pump();
      expect(first.loadCount, 1);
      expect(first.completer.listenerCount, firstInitialListeners);

      final image = await tester.runAsync(createTestImage);
      addTearDown(image!.dispose);
      first.completer.emit(ImageInfo(image: image.clone()));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(first.completer.listenerCount, 1);

      final second = _TestImageProvider();
      cfg.value = cfg.value.copyWith(image: second);
      await tester.pump();
      expect(second.loadCount, 1);
      expect(first.completer.listenerCount, 0);
      expect(second.completer.listenerCount, 2);

      second.completer.fail(StateError('broken image'));
      await tester.pump();
      expect(tester.takeException(), isNull);

      cfg.value = cfg.value.copyWith(image: null);
      await tester.pump();
      expect(tester.takeException(), isNull);
      PaintingBinding.instance.imageCache.clear();
    });

    testWidgets('late image callbacks after dispose are ignored', (
      tester,
    ) async {
      final provider = _TestImageProvider();
      final cfg = await _pumpHost(
        tester,
        _Cfg(mood: PotMood.paused, surface: PotSurface.dm, image: provider),
      );
      await tester.pump();
      final before = provider.completer.listenerCount;
      expect(before, greaterThanOrEqualTo(1));
      await tester.pumpWidget(const SizedBox());
      expect(provider.completer.listenerCount, before - 1);
      final image = await tester.runAsync(createTestImage);
      addTearDown(image!.dispose);
      // Without the widget's listener, emitting does not reach the disposed
      // widget.
      provider.completer.emit(ImageInfo(image: image.clone()));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(cfg.value.image, same(provider));
      PaintingBinding.instance.imageCache.clear();
    });
  });
}

class _TestImageProvider extends ImageProvider<_TestImageProvider> {
  final _TestCompleter completer = _TestCompleter();
  int loadCount = 0;

  @override
  Future<_TestImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_TestImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _TestImageProvider key,
    ImageDecoderCallback decode,
  ) {
    loadCount++;
    return completer;
  }
}

class _TestCompleter extends ImageStreamCompleter {
  int _listeners = 0;
  bool _disposed = false;

  int get listenerCount => _listeners;

  @override
  void addListener(ImageStreamListener listener) {
    _listeners++;
    super.addListener(listener);
  }

  @override
  void removeListener(ImageStreamListener listener) {
    super.removeListener(listener);
    _listeners--;
  }

  @override
  void onDisposed() {
    _disposed = true;
    super.onDisposed();
  }

  void emit(ImageInfo info) {
    if (_disposed) {
      info.dispose();
      return;
    }
    setImage(info);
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
