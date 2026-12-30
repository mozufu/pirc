import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/shell_worker.dart';
import 'package:pirc_app/src/connection/connection_screens.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/settings/basic_pages.dart';
import 'package:pirc_app/src/web_browser_language.dart';
import 'package:pirc_app/src/web_cjk_fonts.dart';
import 'package:pirc_app/src/web_font_idle_scheduler.dart';
import 'package:pirc_app/src/web_font_idle_scheduler_timer.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';

const _uiSuffixes = [
  '.28.woff2',
  '.50.woff2',
  '.54.woff2',
  '.61.woff2',
  '.65.woff2',
  '.100.woff2',
  '.101.woff2',
  '.102.woff2',
  '.103.woff2',
  '.104.woff2',
  '.105.woff2',
  '.106.woff2',
  '.107.woff2',
  '.108.woff2',
  '.109.woff2',
  '.110.woff2',
  '.111.woff2',
  '.112.woff2',
  '.113.woff2',
  '.114.woff2',
  '.115.woff2',
  '.116.woff2',
  '.117.woff2',
  '.118.woff2',
  '.119.woff2',
];

String _manifest({List<String> extra = const []}) => [
  for (final suffix in [..._uiSuffixes, ...extra])
    'digest  notosanstc/v36/slice$suffix',
].join('\n');

class _FakeFontSource implements WebFontSource {
  _FakeFontSource(
    this.manifestText, {
    this.manifestGate,
    this.sliceGates = const {},
    Set<String> failOnce = const {},
    Set<String> failAlways = const {},
    this.manifestFailures = 0,
    this.refusedFamilies = const {},
  }) : failOnce = {...failOnce},
       failAlways = {...failAlways};

  final String manifestText;
  final Completer<void>? manifestGate;
  final Map<String, Completer<void>> sliceGates;
  final Set<String> failOnce;
  final Set<String> failAlways;

  /// Families the engine cannot read.
  final Set<String> refusedFamilies;
  int manifestFailures;
  int manifestCalls = 0;
  int activeSlices = 0;
  int maxActiveSlices = 0;
  int activeRegisters = 0;
  int maxActiveRegisters = 0;
  final List<String> slices = [];
  final List<String> registered = [];

  String _suffix(String path) =>
      RegExp(r'\.\d+\.woff2$').firstMatch(path)!.group(0)!;

  @override
  Future<String> manifest() async {
    manifestCalls++;
    if (manifestFailures > 0) {
      manifestFailures--;
      throw StateError('transient manifest failure');
    }
    if (manifestGate case final gate?) await gate.future;
    return manifestText;
  }

  @override
  Future<ByteData> slice(String path) async {
    final suffix = _suffix(path);
    slices.add(suffix);
    activeSlices++;
    if (activeSlices > maxActiveSlices) maxActiveSlices = activeSlices;
    try {
      if (failAlways.contains(suffix)) {
        throw StateError('persistent $suffix');
      }
      if (failOnce.remove(suffix)) throw StateError('transient $suffix');
      if (sliceGates[suffix] case final gate?) await gate.future;
      return ByteData.sublistView(Uint8List.fromList(const [1, 2, 3]));
    } finally {
      activeSlices--;
    }
  }

  @override
  Future<void> registerFamily(String family, ByteData bytes) async {
    activeRegisters++;
    if (activeRegisters > maxActiveRegisters) {
      maxActiveRegisters = activeRegisters;
    }
    try {
      registered.add(family);
      if (refusedFamilies.contains(family)) throw StateError('bad $family');
    } finally {
      activeRegisters--;
    }
  }
}

class _FakeIdleTask implements WebFontIdleTask {
  _FakeIdleTask(this._scheduler, this.callback);

  final _FakeIdleScheduler _scheduler;
  final void Function() callback;
  bool cancelled = false;
  bool fired = false;

  @override
  void cancel() {
    if (cancelled || fired) return;
    cancelled = true;
    _scheduler.cancelled++;
    _scheduler.pending.remove(this);
  }
}

class _FakeIdleScheduler implements WebFontIdleScheduler {
  _FakeIdleScheduler({this.auto = false});

  bool auto;
  final List<_FakeIdleTask> pending = [];
  int scheduled = 0;
  int cancelled = 0;
  int maxPending = 0;

  @override
  WebFontIdleTask scheduleIdle(void Function() callback) {
    scheduled++;
    final task = _FakeIdleTask(this, callback);
    pending.add(task);
    if (pending.length > maxPending) maxPending = pending.length;
    if (auto) {
      scheduleMicrotask(() {
        if (task.cancelled || task.fired) return;
        pending.remove(task);
        task.fired = true;
        task.callback();
      });
    }
    return task;
  }

  void fireNext() {
    final task = pending.removeAt(0);
    if (task.cancelled || task.fired) return;
    task.fired = true;
    task.callback();
  }
}

List<Override> _webOverrides(
  _FakeFontSource source, {
  Duration timeout = const Duration(seconds: 5),
}) => [
  webFontFallbackEnabledProvider.overrideWithValue(true),
  webFontSourceProvider.overrideWithValue(source),
  webFontLoadTimeoutProvider.overrideWithValue(timeout),
];

String _fullManifest() =>
    _manifest(extra: [for (var i = 0; i < 80; i++) '.${200 + i}.woff2']);

List<Override> _backgroundOverrides(
  _FakeFontSource source,
  _FakeIdleScheduler scheduler, {
  WebFontBackgroundConfig config = const WebFontBackgroundConfig(
    initialDelay: Duration.zero,
    interval: Duration.zero,
    quiet: Duration.zero,
    retryDelay: Duration.zero,
    maxAttempts: 2,
  ),
  Duration timeout = const Duration(seconds: 5),
  bool preloadFullCoverage = true,
}) => [
  ..._webOverrides(source, timeout: timeout),
  webFontIdleSchedulerProvider.overrideWithValue(scheduler),
  webFontBackgroundConfigProvider.overrideWithValue(config),
  webFontPreloadsFullCoverageProvider.overrideWithValue(preloadFullCoverage),
];

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
  String reason = 'condition not met',
}) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > timeout) fail(reason);
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

class _FakeTransitionRoute extends TransitionRoute<void> {
  _FakeTransitionRoute(this.animation);

  @override
  final Animation<double>? animation;

  @override
  bool get opaque => true;

  @override
  bool get popGestureEnabled => false;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 1);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 1);

  @override
  Iterable<OverlayEntry> createOverlayEntries() => const [];
}

class _Probe extends StatefulWidget {
  const _Probe();

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  Widget build(BuildContext context) => const Text('probe');
}

void main() {
  test('font URLs drop an inherited query and fragment', () {
    final deepLink = Uri.parse(
      'https://gateway.test/?sample=g1#/settings/general',
    );
    final manifest = webFontUri('SHA256SUMS', base: deepLink);
    expect(manifest.toString(), 'https://gateway.test/fonts/SHA256SUMS');
    expect(manifest.query, isEmpty);
    expect(manifest.fragment, isEmpty);
    final slice = webFontUri('notosanstc/v36/face.114.woff2', base: deepLink);
    expect(
      slice.toString(),
      'https://gateway.test/fonts/notosanstc/v36/face.114.woff2',
    );
    expect(slice.query, isEmpty);
    expect(slice.fragment, isEmpty);
  });

  test('only notosanstc woff2 paths come from the manifest', () {
    expect(
      parseWebFontManifest(
        'a  roboto/v32/x.woff2\n'
        'b  notosanstc/v36/a.114.woff2\n'
        'c  notosanstc/v36/readme.txt\n'
        'no separator\n',
      ),
      ['notosanstc/v36/a.114.woff2'],
    );
  });

  test(
    'browser TC fallback fast path matches exact zh-TW and zh-Hant only',
    () {
      for (final language in ['zh-TW', 'zh-Hant']) {
        expect(
          browserLanguagePrefersTraditionalChineseFallback(language),
          isTrue,
        );
      }
      for (final language in [
        'en-US',
        'zh',
        'zh-CN',
        'zh-Hans',
        'zh-HK',
        'zh-MO',
        'zh-Hant-TW',
        'zh-tw',
        null,
      ]) {
        expect(
          browserLanguagePrefersTraditionalChineseFallback(language),
          isFalse,
        );
      }
    },
  );

  test('cancellable timer idle fallback fires once unless cancelled', () async {
    const scheduler = TimerWebFontIdleScheduler(
      delay: Duration(milliseconds: 1),
    );
    var fired = 0;
    scheduler.scheduleIdle(() => fired++);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(fired, 1);

    final cancelled = scheduler.scheduleIdle(() => fired++);
    cancelled.cancel();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(fired, 1);
  });

  test(
    'lost ScrollEnd releases an active gate after the quiet window',
    () async {
      final gate =
          WebFontBackgroundGate(quiet: const Duration(milliseconds: 20))
            ..setActive(true)
            ..scrollActive();
      addTearDown(gate.dispose);
      expect(gate.isQuiet, isFalse);
      expect(gate.hasPendingTimer, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(gate.isQuiet, isTrue);
      expect(gate.hasPendingTimer, isFalse);
    },
  );

  test('inactive gate creates no quiet timers and tracks held pointers', () {
    final gate = WebFontBackgroundGate(quiet: const Duration(milliseconds: 20));
    addTearDown(gate.dispose);
    expect(gate.isActive, isFalse);
    gate
      ..pointerDown(1)
      ..pointerUp(1)
      ..noteInteraction()
      ..scrollActive()
      ..transitionStarted()
      ..transitionEnded();
    expect(gate.hasPendingTimer, isFalse);
    expect(gate.isQuiet, isTrue);
    expect(gate.transitionCount, 0);

    gate
      ..setActive(true)
      ..pointerDown(2);
    expect(gate.isQuiet, isFalse);
    // Holding a finger keeps blocking without a settle timer running.
    expect(gate.hasPendingTimer, isFalse);
    gate.pointerUp(2);
    expect(gate.hasPendingTimer, isTrue);
    gate.resetInteractions();
    expect(gate.isQuiet, isTrue);
    expect(gate.hasPendingTimer, isFalse);
  });

  test(
    'failed manifest and slices stay retryable without reloaded hits',
    () async {
      final source = _FakeFontSource(
        _manifest(),
        manifestFailures: 1,
        failOnce: {'.102.woff2'},
      );
      final container = ProviderContainer(overrides: _webOverrides(source));
      addTearDown(container.dispose);
      final fonts = container.read(webCjkFontsProvider.notifier);

      await fonts.ensureUi();
      expect(container.read(webCjkFontsProvider).uiFailed, isTrue);
      expect(source.manifestCalls, 1);

      await fonts.ensureUi();
      expect(container.read(webCjkFontsProvider).uiFailed, isTrue);
      expect(source.manifestCalls, 2);
      expect(source.slices.where((s) => s == '.102.woff2'), hasLength(1));

      await fonts.ensureUi();
      final state = container.read(webCjkFontsProvider);
      expect(state.uiReady, isTrue);
      expect(state.uiFailed, isFalse);
      expect(state.families, hasLength(_uiSuffixes.length));
      expect(source.manifestCalls, 2);
      expect(source.slices.where((s) => s == '.102.woff2'), hasLength(2));
      expect(source.slices.where((s) => s == '.28.woff2'), hasLength(1));
      expect(source.registered, hasLength(_uiSuffixes.length));
    },
  );

  test('a hung slice times out and retries later', () async {
    final gate = Completer<void>();
    final source = _FakeFontSource(
      _manifest(),
      sliceGates: {'.102.woff2': gate},
    );
    final container = ProviderContainer(
      overrides: _webOverrides(
        source,
        timeout: const Duration(milliseconds: 40),
      ),
    );
    addTearDown(container.dispose);
    final fonts = container.read(webCjkFontsProvider.notifier);

    await fonts.ensureUi();
    expect(container.read(webCjkFontsProvider).uiFailed, isTrue);
    expect(container.read(webCjkFontsProvider).uiReady, isFalse);

    source.sliceGates.remove('.102.woff2');
    await fonts.ensureUi();
    expect(container.read(webCjkFontsProvider).uiReady, isTrue);
    expect(source.slices.where((s) => s == '.102.woff2'), hasLength(2));
    gate.complete();
  });

  test('background loading stops after the provider is disposed', () async {
    final source = _FakeFontSource(_manifest(extra: ['.0.woff2']));
    final scheduler = _FakeIdleScheduler();
    final container = ProviderContainer(
      overrides: _backgroundOverrides(source, scheduler),
    );
    final fonts = container.read(webCjkFontsProvider.notifier);
    await fonts.ensureFull();
    expect(container.read(webCjkFontsProvider).uiReady, isTrue);
    expect(source.slices, hasLength(_uiSuffixes.length));
    await _waitFor(() => scheduler.pending.isNotEmpty);

    container.dispose();
    expect(scheduler.pending, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(source.slices, hasLength(_uiSuffixes.length));
  });

  test(
    'browser TC fallback keeps 25 UI slices and leaves the rest lazy',
    () async {
      final source = _FakeFontSource(_fullManifest());
      final scheduler = _FakeIdleScheduler(auto: true);
      final container = ProviderContainer(
        overrides: _backgroundOverrides(
          source,
          scheduler,
          preloadFullCoverage: false,
        ),
      );
      addTearDown(container.dispose);
      final fonts = container.read(webCjkFontsProvider.notifier);

      await fonts.ensureFull();
      final state = container.read(webCjkFontsProvider);
      expect(state.uiReady, isTrue);
      expect(state.labelReady, isTrue);
      expect(state.fullReady, isFalse);
      expect(state.families, hasLength(25));
      expect(source.slices, hasLength(25));
      expect(source.registered, hasLength(25));
      expect(scheduler.scheduled, 0);

      await fonts.ensureUi();
      await fonts.ensureFull();
      fonts.setFullDemand(false);
      fonts.setFullDemand(true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(scheduler.scheduled, 0);
      expect(container.read(webCjkFontsProvider).fullReady, isFalse);
      expect(container.read(webCjkFontsProvider).families, hasLength(25));
      expect(source.registered, hasLength(25));
    },
  );

  test(
    'browser TC fallback keeps UI retry working without background',
    () async {
      final source = _FakeFontSource(_fullManifest(), failOnce: {'.102.woff2'});
      final scheduler = _FakeIdleScheduler(auto: true);
      final container = ProviderContainer(
        overrides: _backgroundOverrides(
          source,
          scheduler,
          preloadFullCoverage: false,
        ),
      );
      addTearDown(container.dispose);
      final fonts = container.read(webCjkFontsProvider.notifier);

      await fonts.ensureFull();
      var state = container.read(webCjkFontsProvider);
      expect(state.uiReady, isFalse);
      expect(state.uiFailed, isTrue);
      expect(scheduler.scheduled, 0);

      await fonts.ensureFull();
      state = container.read(webCjkFontsProvider);
      expect(state.uiReady, isTrue);
      expect(state.uiFailed, isFalse);
      expect(state.fullReady, isFalse);
      expect(state.families, hasLength(25));
      expect(
        source.slices.where((suffix) => suffix == '.102.woff2'),
        hasLength(2),
      );
      expect(scheduler.scheduled, 0);
      expect(source.registered, hasLength(25));
    },
  );

  test(
    'English label and UI demand stay lazy without full background',
    () async {
      final source = _FakeFontSource(_fullManifest());
      final scheduler = _FakeIdleScheduler(auto: true);
      final container = ProviderContainer(
        overrides: _backgroundOverrides(source, scheduler),
      );
      addTearDown(container.dispose);
      final fonts = container.read(webCjkFontsProvider.notifier);

      await fonts.ensureLabel();
      expect(source.slices, hasLength(3));
      expect(source.registered, hasLength(3));
      expect(container.read(webCjkFontsProvider).labelReady, isTrue);
      expect(container.read(webCjkFontsProvider).uiReady, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(scheduler.scheduled, 0);
      expect(source.slices, hasLength(3));

      await fonts.ensureUi();
      final state = container.read(webCjkFontsProvider);
      expect(state.uiReady, isTrue);
      expect(state.fullReady, isFalse);
      expect(state.families, hasLength(_uiSuffixes.length));
      expect(source.slices, hasLength(_uiSuffixes.length));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(scheduler.scheduled, 0);
      expect(source.slices, hasLength(_uiSuffixes.length));
    },
  );

  test(
    'full demand loads the UI first and then all 105 slices on demand',
    () async {
      final uiGate = Completer<void>();
      final source = _FakeFontSource(
        _fullManifest(),
        sliceGates: {'.102.woff2': uiGate},
      );
      final scheduler = _FakeIdleScheduler(auto: true);
      final container = ProviderContainer(
        overrides: _backgroundOverrides(source, scheduler),
      );
      addTearDown(container.dispose);
      final fonts = container.read(webCjkFontsProvider.notifier);

      final full = fonts.ensureFull();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(webCjkFontsProvider).uiReady, isFalse);
      expect(scheduler.scheduled, 0);
      // Those that arrived wait for the others, to be laid out once.
      expect(source.registered, isEmpty);

      uiGate.complete();
      await full;
      expect(container.read(webCjkFontsProvider).uiReady, isTrue);
      expect(container.read(webCjkFontsProvider).families, hasLength(25));
      expect(source.registered, hasLength(25));
      source.maxActiveSlices = 0;
      source.maxActiveRegisters = 0;
      source.maxActiveRegisters = 0;

      await _waitFor(
        () =>
            container.read(webCjkFontsProvider).fullReady &&
            container.read(webCjkFontsProvider).families.length == 105,
        reason: 'full background coverage did not finish',
      );
      expect(source.registered, hasLength(105));
      expect(source.slices, hasLength(105));
      expect(source.maxActiveSlices, 1);
      expect(source.maxActiveRegisters, 1);
      expect(scheduler.maxPending, 1);
      expect(scheduler.scheduled, greaterThanOrEqualTo(160));
      expect(container.read(webCjkFontsProvider).uiReady, isTrue);
      expect(container.read(webCjkFontsProvider).fullReady, isTrue);
    },
  );

  test(
    'background pauses before download and again before registration',
    () async {
      const config = WebFontBackgroundConfig(
        initialDelay: Duration.zero,
        interval: Duration.zero,
        quiet: Duration(milliseconds: 60),
        retryDelay: Duration.zero,
        maxAttempts: 2,
      );
      expect(
        const WebFontBackgroundConfig().initialDelay,
        greaterThanOrEqualTo(const Duration(seconds: 1)),
      );
      expect(
        const WebFontBackgroundConfig().quiet,
        greaterThanOrEqualTo(const Duration(milliseconds: 400)),
      );
      final source = _FakeFontSource(_fullManifest());
      final scheduler = _FakeIdleScheduler();
      final container = ProviderContainer(
        overrides: _backgroundOverrides(source, scheduler, config: config),
      );
      addTearDown(container.dispose);
      final fonts = container.read(webCjkFontsProvider.notifier);
      final gate = container.read(webFontBackgroundGateProvider);

      await fonts.ensureUi();
      await fonts.ensureFull();
      await _waitFor(() => scheduler.pending.isNotEmpty);
      expect(source.slices, hasLength(25));
      expect(source.slices, isNot(contains('.200.woff2')));
      expect(scheduler.cancelled, 0);

      gate.noteInteraction();
      expect(scheduler.pending, isEmpty);
      expect(scheduler.cancelled, 1);
      await _waitFor(() => gate.isQuiet);
      await _waitFor(() => scheduler.pending.isNotEmpty);
      expect(source.slices, isNot(contains('.200.woff2')));

      scheduler.fireNext();
      await _waitFor(() => scheduler.pending.isNotEmpty);
      expect(
        source.slices.where((suffix) => suffix == '.200.woff2'),
        hasLength(1),
      );
      expect(source.registered, hasLength(25));

      gate.scrollActive();
      expect(scheduler.pending, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(source.registered, hasLength(25));
      expect(scheduler.pending, isEmpty);
      expect(source.registered, hasLength(25));

      gate.scrollEnded();
      await _waitFor(() => gate.isQuiet);
      await _waitFor(() => scheduler.pending.isNotEmpty);
      expect(source.registered, hasLength(25));
      scheduler.fireNext();
      await _waitFor(() => source.registered.length == 26);
      final state = container.read(webCjkFontsProvider);
      expect(state.families, hasLength(25));
      expect(state.fullReady, isFalse);
    },
  );

  test('a slice that keeps failing holds back none of the others', () async {
    final source = _FakeFontSource(_fullManifest(), failAlways: {'.200.woff2'});
    final scheduler = _FakeIdleScheduler(auto: true);
    final container = ProviderContainer(
      overrides: _backgroundOverrides(source, scheduler),
    );
    addTearDown(container.dispose);
    final fonts = container.read(webCjkFontsProvider.notifier);

    await fonts.ensureFull();
    await _waitFor(
      () => container.read(webCjkFontsProvider).families.length == 104,
      reason: 'the loaded slices were not applied',
    );
    expect(container.read(webCjkFontsProvider).fullReady, isFalse);
  });

  test('a slice the engine refuses is given up like one that fails', () async {
    final refused = 'PircWebCjk_${_uiSuffixes.length}';
    final source = _FakeFontSource(_fullManifest(), refusedFamilies: {refused});
    final scheduler = _FakeIdleScheduler(auto: true);
    final container = ProviderContainer(
      overrides: _backgroundOverrides(source, scheduler),
    );
    addTearDown(container.dispose);
    final fonts = container.read(webCjkFontsProvider.notifier);

    await fonts.ensureFull();
    await _waitFor(
      () => container.read(webCjkFontsProvider).families.length == 104,
      reason: 'the loaded slices were not applied',
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(source.registered.where((family) => family == refused).length, 2);
    expect(container.read(webCjkFontsProvider).fullReady, isFalse);
  });

  test('the worker is told of the slices that loaded', () async {
    final source = _FakeFontSource(_fullManifest());
    final worker = FakeShellWorker();
    final container = ProviderContainer(
      overrides: [
        ..._webOverrides(source),
        shellWorkerProvider.overrideWithValue(worker),
      ],
    );
    addTearDown(container.dispose);

    await container.read(webCjkFontsProvider.notifier).ensureUi();
    await _waitFor(() => worker.kept.length == _uiSuffixes.length);
    expect(worker.kept.first, startsWith('fonts/notosanstc/'));
  });

  testWidgets('slices that arrived wait a second to be registered together', (
    tester,
  ) async {
    final gate = Completer<void>();
    final source = _FakeFontSource(
      _fullManifest(),
      sliceGates: {'.102.woff2': gate},
    );
    final container = ProviderContainer(overrides: _webOverrides(source));
    addTearDown(container.dispose);

    final ui = container.read(webCjkFontsProvider.notifier).ensureUi();
    await tester.pump(const Duration(milliseconds: 900));
    expect(source.registered, isEmpty);
    await tester.pump(const Duration(milliseconds: 100));
    expect(source.registered, hasLength(_uiSuffixes.length - 1));

    gate.complete();
    await tester.pump();
    await ui;
    expect(source.registered, hasLength(_uiSuffixes.length));
  });

  test('background does not register while a finger stays held down', () async {
    const config = WebFontBackgroundConfig(
      initialDelay: Duration.zero,
      interval: Duration.zero,
      quiet: Duration(milliseconds: 20),
      retryDelay: Duration.zero,
      maxAttempts: 2,
    );
    final source = _FakeFontSource(_fullManifest());
    final scheduler = _FakeIdleScheduler();
    final container = ProviderContainer(
      overrides: _backgroundOverrides(source, scheduler, config: config),
    );
    addTearDown(container.dispose);
    final fonts = container.read(webCjkFontsProvider.notifier);
    final gate = container.read(webFontBackgroundGateProvider);

    await fonts.ensureUi();
    await fonts.ensureFull();
    await _waitFor(() => scheduler.pending.isNotEmpty);
    expect(gate.isActive, isTrue);

    gate.pointerDown(1);
    expect(scheduler.pending, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(gate.isQuiet, isFalse);
    expect(gate.hasPendingTimer, isFalse);
    expect(scheduler.pending, isEmpty);
    expect(source.registered, hasLength(25));

    gate.pointerUp(1);
    await _waitFor(() => gate.isQuiet);
    await _waitFor(() => scheduler.pending.isNotEmpty);
    scheduler.fireNext();
    await _waitFor(() => scheduler.pending.isNotEmpty);
    expect(
      source.slices.where((suffix) => suffix == '.200.woff2'),
      hasLength(1),
    );
    expect(source.registered, hasLength(25));

    gate.pointerDown(2);
    expect(scheduler.pending, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(source.registered, hasLength(25));
    expect(scheduler.pending, isEmpty);

    gate.pointerUp(2);
    await _waitFor(() => gate.isQuiet);
    await _waitFor(() => scheduler.pending.isNotEmpty);
    scheduler.fireNext();
    await _waitFor(() => source.registered.length == 26);
  });

  test(
    'background waits for idle after input, scroll and transitions',
    () async {
      final source = _FakeFontSource(_fullManifest());
      final scheduler = _FakeIdleScheduler();
      const config = WebFontBackgroundConfig(
        initialDelay: Duration.zero,
        interval: Duration.zero,
        quiet: Duration(milliseconds: 60),
        retryDelay: Duration.zero,
        maxAttempts: 2,
      );
      final container = ProviderContainer(
        overrides: _backgroundOverrides(source, scheduler, config: config),
      );
      addTearDown(container.dispose);
      final fonts = container.read(webCjkFontsProvider.notifier);
      final gate = container.read(webFontBackgroundGateProvider);

      await fonts.ensureUi();
      expect(source.slices, hasLength(25));
      await fonts.ensureFull();
      // The background is now waiting for its first idle window.
      await _waitFor(() => scheduler.pending.isNotEmpty);

      gate.noteInteraction();
      expect(gate.isQuiet, isFalse);
      expect(scheduler.pending, isEmpty);
      expect(scheduler.cancelled, greaterThan(0));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(gate.isQuiet, isTrue);
      await _waitFor(() => scheduler.pending.isNotEmpty);
      expect(source.registered, hasLength(25));

      gate.scrollActive();
      expect(gate.isQuiet, isFalse);
      expect(scheduler.pending, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(gate.isQuiet, isFalse);
      await _waitFor(() => scheduler.pending.isEmpty);
      expect(source.registered, hasLength(25));

      gate.scrollEnded();
      await _waitFor(() => gate.isQuiet);
      await _waitFor(() => scheduler.pending.isNotEmpty);
      gate.transitionStarted();
      expect(scheduler.pending, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(gate.isQuiet, isFalse);
      expect(source.registered, hasLength(25));

      gate.transitionEnded();
      await _waitFor(() => gate.isQuiet);
      await _waitFor(() => scheduler.pending.isNotEmpty);
      scheduler.auto = true;
      scheduler.fireNext();
      await _waitFor(() => container.read(webCjkFontsProvider).fullReady);
      expect(source.registered, hasLength(105));
    },
  );

  test(
    'background stops when Chinese demand is removed and resumes later',
    () async {
      final source = _FakeFontSource(_fullManifest());
      final scheduler = _FakeIdleScheduler();
      final container = ProviderContainer(
        overrides: _backgroundOverrides(source, scheduler),
      );
      addTearDown(container.dispose);
      final fonts = container.read(webCjkFontsProvider.notifier);

      await fonts.ensureUi();
      await fonts.ensureFull();
      await _waitFor(() => scheduler.pending.isNotEmpty);
      fonts.setFullDemand(false);
      expect(scheduler.pending, isEmpty);
      expect(scheduler.cancelled, greaterThan(0));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(source.registered, hasLength(25));
      expect(scheduler.pending, isEmpty);

      await fonts.ensureFull();
      await _waitFor(() => scheduler.pending.isNotEmpty);
      scheduler.auto = true;
      scheduler.fireNext();
      await _waitFor(() => container.read(webCjkFontsProvider).fullReady);
      expect(container.read(webCjkFontsProvider).families, hasLength(105));
      expect(source.registered, hasLength(105));
    },
  );

  test(
    'background retries transient slice errors and stays bounded on permanent ones',
    () async {
      final source = _FakeFontSource(
        _fullManifest(),
        failOnce: {'.201.woff2'},
        failAlways: {'.202.woff2'},
      );
      final scheduler = _FakeIdleScheduler(auto: true);
      const config = WebFontBackgroundConfig(
        initialDelay: Duration.zero,
        interval: Duration.zero,
        quiet: Duration.zero,
        retryDelay: Duration.zero,
        maxAttempts: 2,
      );
      final container = ProviderContainer(
        overrides: _backgroundOverrides(source, scheduler, config: config),
      );
      addTearDown(container.dispose);
      final fonts = container.read(webCjkFontsProvider.notifier);

      await fonts.ensureFull();
      await _waitFor(
        () =>
            source.slices.where((suffix) => suffix == '.202.woff2').length ==
                2 &&
            scheduler.pending.isEmpty &&
            container.read(webCjkFontsProvider).families.length == 104,
        reason: 'permanent failure did not exhaust',
      );
      final state = container.read(webCjkFontsProvider);
      expect(state.uiReady, isTrue);
      expect(state.fullReady, isFalse);
      // What loaded is applied; only the one that failed is missing.
      expect(state.families, hasLength(104));
      expect(
        source.slices.where((suffix) => suffix == '.201.woff2'),
        hasLength(2),
      );
      expect(source.registered, hasLength(104));

      source.failAlways.clear();
      await fonts.ensureFull();
      await _waitFor(() => container.read(webCjkFontsProvider).fullReady);
      expect(container.read(webCjkFontsProvider).families, hasLength(105));
      expect(source.registered, hasLength(105));
      expect(
        source.slices.where((suffix) => suffix == '.202.woff2'),
        hasLength(3),
      );
    },
  );

  test(
    'disposing while a background fetch is in flight cancels registration',
    () async {
      final gate = Completer<void>();
      final source = _FakeFontSource(
        _fullManifest(),
        sliceGates: {'.200.woff2': gate},
      );
      final scheduler = _FakeIdleScheduler();
      final container = ProviderContainer(
        overrides: _backgroundOverrides(source, scheduler),
      );
      final fonts = container.read(webCjkFontsProvider.notifier);
      await fonts.ensureUi();
      expect(source.registered, hasLength(25));
      await fonts.ensureFull();
      await _waitFor(() => scheduler.pending.isNotEmpty);
      scheduler.fireNext();
      await _waitFor(() => source.slices.contains('.200.woff2'));

      container.dispose();
      expect(scheduler.pending, isEmpty);
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(source.registered, hasLength(25));
    },
  );

  testWidgets(
    'inactive interactions create no timers; active holds and scroll gate',
    (tester) async {
      final source = _FakeFontSource(_fullManifest());
      final scheduler = _FakeIdleScheduler();
      final container = ProviderContainer(
        overrides: _backgroundOverrides(
          source,
          scheduler,
          config: const WebFontBackgroundConfig(
            initialDelay: Duration.zero,
            interval: Duration.zero,
            quiet: Duration(milliseconds: 50),
            retryDelay: Duration.zero,
            maxAttempts: 2,
          ),
        ),
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: WebCjkFontsScope(
              child: Scaffold(
                body: Column(
                  children: [
                    const SizedBox(height: 100, child: Text('Header')),
                    Expanded(
                      child: ListView.builder(
                        itemCount: 60,
                        itemBuilder: (_, index) =>
                            SizedBox(height: 48, child: Text('Row $index')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final gate = container.read(webFontBackgroundGateProvider);
      expect(gate.isActive, isFalse);
      expect(gate.isQuiet, isTrue);
      expect(gate.hasPendingTimer, isFalse);

      final inactive = await tester.startGesture(const Offset(40, 40));
      await tester.pump();
      expect(gate.hasPendingTimer, isFalse);
      expect(gate.isQuiet, isTrue);
      await inactive.up();
      await tester.pump();
      expect(gate.hasPendingTimer, isFalse);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      expect(gate.hasPendingTimer, isFalse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      expect(gate.hasPendingTimer, isFalse);
      expect(gate.isQuiet, isTrue);

      gate.setActive(true);
      await tester.pump();
      expect(gate.isQuiet, isTrue);

      final pointer = await tester.startGesture(const Offset(40, 40));
      await tester.pump();
      expect(gate.isQuiet, isFalse);
      expect(gate.hasPendingTimer, isFalse);
      await tester.pump(const Duration(milliseconds: 90));
      expect(gate.isQuiet, isFalse);
      await pointer.up();
      await tester.pump();
      expect(gate.isQuiet, isFalse);
      expect(gate.hasPendingTimer, isTrue);
      await tester.pump(const Duration(milliseconds: 70));
      expect(gate.isQuiet, isTrue);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      expect(gate.isQuiet, isFalse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      expect(gate.isQuiet, isTrue);

      final scroll = await tester.startGesture(const Offset(200, 500));
      await scroll.moveBy(const Offset(0, -100));
      await tester.pump();
      expect(gate.isQuiet, isFalse);
      await tester.pump(const Duration(milliseconds: 90));
      expect(gate.isQuiet, isFalse);
      await scroll.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      expect(gate.isQuiet, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(gate.isQuiet, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(gate.isQuiet, isTrue);
      // The resume also counts as a moment to try the network again.
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('scope disposal clears a held pointer and lost ScrollEnd', (
    tester,
  ) async {
    final source = _FakeFontSource(_fullManifest());
    final scheduler = _FakeIdleScheduler();
    final container = ProviderContainer(
      overrides: _backgroundOverrides(
        source,
        scheduler,
        config: const WebFontBackgroundConfig(
          initialDelay: Duration.zero,
          interval: Duration.zero,
          quiet: Duration(milliseconds: 50),
          retryDelay: Duration.zero,
          maxAttempts: 2,
        ),
      ),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: WebCjkFontsScope(
            child: Scaffold(
              body: ListView.builder(
                itemCount: 60,
                itemBuilder: (_, index) =>
                    SizedBox(height: 48, child: Text('Row $index')),
              ),
            ),
          ),
        ),
      ),
    );
    final gate = container.read(webFontBackgroundGateProvider)..setActive(true);
    final scroll = await tester.startGesture(const Offset(200, 500));
    await scroll.moveBy(const Offset(0, -100));
    await tester.pump();
    expect(gate.isQuiet, isFalse);
    expect(gate.hasPendingTimer, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(gate.isQuiet, isTrue);
    expect(gate.hasPendingTimer, isFalse);
    await scroll.up();
    await tester.pump();
  });

  testWidgets('toggling background activity keeps the subtree mounted', (
    tester,
  ) async {
    final source = _FakeFontSource(_fullManifest());
    final scheduler = _FakeIdleScheduler();
    final container = ProviderContainer(
      overrides: _backgroundOverrides(
        source,
        scheduler,
        config: const WebFontBackgroundConfig(
          initialDelay: Duration.zero,
          interval: Duration.zero,
          quiet: Duration.zero,
          retryDelay: Duration.zero,
          maxAttempts: 2,
        ),
      ),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WebCjkFontsScope(child: _Probe())),
      ),
    );
    final gate = container.read(webFontBackgroundGateProvider);
    final state = tester.state<_ProbeState>(find.byType(_Probe));
    gate.setActive(true);
    await tester.pump();
    expect(tester.state<_ProbeState>(find.byType(_Probe)), same(state));
    gate.setActive(false);
    await tester.pump();
    expect(tester.state<_ProbeState>(find.byType(_Probe)), same(state));
  });

  test('route observer balances transitions and forgets inactive routes', () {
    final gate = WebFontBackgroundGate(quiet: Duration.zero);
    addTearDown(gate.dispose);
    final observer = WebFontTransitionObserver(gate);
    final running = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(seconds: 1),
    );
    addTearDown(running.dispose);
    final completed = AnimationController(
      vsync: const TestVSync(),
      value: 1,
      duration: const Duration(seconds: 1),
    );
    addTearDown(completed.dispose);
    final runningRoute = _FakeTransitionRoute(running);
    final completedRoute = _FakeTransitionRoute(completed);
    final secondRunning = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(seconds: 1),
    );
    addTearDown(secondRunning.dispose);
    final secondRoute = _FakeTransitionRoute(secondRunning);

    // Completed routes are never retained or counted.
    expect(observer.trackedRouteCount, 0);
    observer
      ..didPush(completedRoute, null)
      ..didReplace(
        newRoute: _FakeTransitionRoute(completed),
        oldRoute: completedRoute,
      );
    expect(observer.trackedRouteCount, 0);
    expect(gate.transitionCount, 0);
    expect(gate.isQuiet, isTrue);
    expect(gate.hasPendingTimer, isFalse);

    // An inactive gate still balances running transitions without a timer.
    running.forward();
    observer.didPush(runningRoute, null);
    expect(observer.trackedRouteCount, 1);
    expect(gate.transitionCount, 1);
    expect(gate.isQuiet, isTrue);
    expect(gate.hasPendingTimer, isFalse);
    running.value = 1;
    expect(observer.trackedRouteCount, 0);
    expect(gate.transitionCount, 0);
    expect(gate.hasPendingTimer, isFalse);

    // A running transition is counted once and removed on completion.
    gate.setActive(true);
    running
      ..value = 0
      ..forward();
    observer.didPush(runningRoute, null);
    expect(observer.trackedRouteCount, 1);
    expect(gate.transitionCount, 1);
    expect(gate.isQuiet, isFalse);
    running.value = 1;
    expect(observer.trackedRouteCount, 0);
    expect(gate.transitionCount, 0);
    expect(gate.isQuiet, isTrue);

    // Replacing mid-transition balances old and new active transitions.
    running
      ..value = 0
      ..forward();
    secondRunning.forward();
    observer
      ..didPush(runningRoute, null)
      ..didReplace(newRoute: secondRoute, oldRoute: runningRoute);
    expect(observer.trackedRouteCount, 1);
    expect(gate.transitionCount, 1);
    secondRunning.value = 1;
    expect(observer.trackedRouteCount, 0);
    expect(gate.transitionCount, 0);
    expect(gate.isQuiet, isTrue);

    // Removing or disposing an active transition balances the count.
    running
      ..value = 0
      ..forward();
    observer.didPush(runningRoute, null);
    expect(observer.trackedRouteCount, 1);
    expect(gate.transitionCount, 1);
    observer.didRemove(runningRoute, null);
    expect(observer.trackedRouteCount, 0);
    expect(gate.transitionCount, 0);

    running
      ..value = 0
      ..forward();
    observer.didPush(runningRoute, null);
    expect(observer.trackedRouteCount, 1);
    expect(gate.transitionCount, 1);
    observer.dispose();
    expect(observer.trackedRouteCount, 0);
    expect(gate.transitionCount, 0);
    expect(gate.isQuiet, isTrue);
  });

  appTest('route transitions keep the background gate closed', (tester) async {
    final source = _FakeFontSource(_fullManifest());
    final scheduler = _FakeIdleScheduler();
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      width: 700,
      location: '/work',
      reduceMotion: true,
      overrides: _backgroundOverrides(
        source,
        scheduler,
        config: const WebFontBackgroundConfig(
          initialDelay: Duration.zero,
          interval: Duration.zero,
          quiet: Duration(milliseconds: 20),
          retryDelay: Duration.zero,
          maxAttempts: 2,
        ),
      ),
    );
    final gate = container.read(webFontBackgroundGateProvider);
    expect(gate.isActive, isFalse);
    expect(gate.isQuiet, isTrue);
    gate.setActive(true);

    container.read(routerProvider).push('/settings');
    await tester.pump();
    expect(gate.isQuiet, isFalse);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 30));
    expect(gate.isQuiet, isTrue);

    container.read(routerProvider).pop();
    await tester.pump();
    expect(gate.isQuiet, isFalse);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 30));
    expect(gate.isQuiet, isTrue);
  });

  appTest('startup Chinese keeps the route mounted under the loading cover', (
    tester,
  ) async {
    final gate = Completer<void>();
    final source = _FakeFontSource(_manifest(), manifestGate: gate);
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
      location: '/settings/general',
      reduceMotion: true,
      overrides: _webOverrides(source),
    );
    expect(find.byType(GeneralPage), findsOneWidget);
    expect(find.byType(ConnectionFrame), findsOneWidget);
    final routeState = tester.state(find.byType(GeneralPage));
    expect(
      find.ancestor(
        of: find.byType(ConnectionFrame),
        matching: find.byWidgetPredicate(
          (widget) => widget is IgnorePointer && widget.ignoring,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.byType(ConnectionFrame),
        matching: find.byWidgetPredicate(
          (widget) => widget is ExcludeSemantics && widget.excluding,
        ),
      ),
      findsOneWidget,
    );
    final progress = tester.widget<PircProgress>(find.byType(PircProgress));
    expect(progress.size, PircProgressSize.block);
    expect(progress.semanticLabel, '正在載入中文文字…');
    expect(find.text('一般'), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(PircProgress), findsNothing);
    expect(tester.state(find.byType(GeneralPage)), same(routeState));
    expect(container.read(webCjkFontsProvider).uiReady, isTrue);
    expect(find.text('一般'), findsOneWidget);
  });

  appTest('the loading cover gives way after a second', (tester) async {
    final gate = Completer<void>();
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
      location: '/settings/general',
      reduceMotion: true,
      overrides: _webOverrides(
        _FakeFontSource(_manifest(), manifestGate: gate),
        timeout: const Duration(minutes: 1),
      ),
    );
    expect(find.byType(PircProgress), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.byType(PircProgress), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
  });

  appTest('English to Chinese system locale keeps the General route', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = [const Locale('en', 'US')];
    tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    final gate = Completer<void>();
    final source = _FakeFontSource(
      _manifest(),
      sliceGates: {'.102.woff2': gate},
    );
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
      reduceMotion: true,
      overrides: _webOverrides(source),
    );
    await tester.pumpAndSettle();
    final routeState = tester.state(find.byType(GeneralPage));
    expect(container.read(webCjkFontsProvider).labelReady, isTrue);
    expect(container.read(webCjkFontsProvider).uiReady, isFalse);

    tester.platformDispatcher.localesTestValue = [const Locale('zh', 'TW')];
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'TW');
    await tester.pump();
    await tester.pump();

    expect(find.byType(GeneralPage), findsOneWidget);
    expect(tester.state(find.byType(GeneralPage)), same(routeState));
    expect(
      find.ancestor(
        of: find.byType(ConnectionFrame),
        matching: find.byWidgetPredicate(
          (widget) => widget is IgnorePointer && widget.ignoring,
        ),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<PircProgress>(find.byType(PircProgress)).size,
      PircProgressSize.block,
    );

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(PircProgress), findsNothing);
    expect(tester.state(find.byType(GeneralPage)), same(routeState));
    expect(find.text('一般'), findsOneWidget);
    expect(container.read(webCjkFontsProvider).uiReady, isTrue);
  });

  appTest('a later English tap wins over pending Chinese font loading', (
    tester,
  ) async {
    final gate = Completer<void>();
    final source = _FakeFontSource(
      _manifest(),
      sliceGates: {'.102.woff2': gate},
    );
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
      reduceMotion: true,
      overrides: _webOverrides(source),
    );
    await tester.pumpAndSettle();
    expect(find.text('繁體中文'), findsOneWidget);
    expect(find.byType(PircProgress), findsNothing);
    final routeState = tester.state(find.byType(GeneralPage));

    await tester.tap(find.text('繁體中文'));
    await tester.pump();
    final rowProgress = tester.widget<PircProgress>(find.byType(PircProgress));
    expect(rowProgress.size, PircProgressSize.inline);
    expect(container.read(languageProvider), isNull);

    await tester.tap(find.text('English'));
    await tester.pump();
    expect(container.read(languageProvider), 'en');
    expect(find.byType(PircProgress), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.language), 'en');

    gate.complete();
    await tester.pumpAndSettle();
    expect(container.read(languageProvider), 'en');
    expect(find.text('General'), findsOneWidget);
    expect(tester.state(find.byType(GeneralPage)), same(routeState));
    expect(prefs.getString(PrefKeys.language), 'en');
  });

  appTest('leaving General while Chinese loads does not apply it', (
    tester,
  ) async {
    final gate = Completer<void>();
    final source = _FakeFontSource(
      _manifest(),
      sliceGates: {'.102.woff2': gate},
    );
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
      reduceMotion: true,
      overrides: _webOverrides(source),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('繁體中文'));
    await tester.pump();
    expect(find.byType(PircProgress), findsOneWidget);

    container.read(routerProvider).go('/work');
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();

    expect(container.read(languageProvider), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.language), isNull);
    expect(find.byType(GeneralPage), findsNothing);
    expect(find.text('Work'), findsWidgets);
  });
}
