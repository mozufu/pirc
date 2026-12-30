import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'connection/reconnect.dart';
import 'platform/shell_worker.dart';
import 'web_browser_language.dart';
import 'web_font_idle_scheduler.dart';

const _fontManifestPath = 'SHA256SUMS';
const _traditionalChineseRoot = 'notosanstc/';

/// The self-hosted Noto Sans TC slices carrying 繁, 體, 中 and 文 in the
/// native language name. The SHA256SUMS paths are read at runtime so the
/// engine's content hashes stay in one place.
const _labelSliceSuffixes = ['.114.woff2', '.118.woff2', '.119.woff2'];

/// Slice suffixes covering the CJK characters in the `zh-TW` UI copy: the
/// app catalog, Chinese literals in app/package UI code and Flutter's
/// Traditional Chinese Material localizations. They load first when the UI
/// switches to Chinese so it is usable before the remaining font slices
/// finish arriving for dynamic content.
const _uiSliceSuffixes = [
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

/// The same-origin URL of a self-hosted font asset, without inheriting a
/// page query or fragment (for example `?sample=g1#/settings/general`).
@visibleForTesting
Uri webFontUri(String path, {Uri? base}) =>
    (base ?? Uri.base).resolve('/fonts/$path');

@visibleForTesting
List<String> parseWebFontManifest(String manifest) {
  final paths = <String>[];
  for (final line in const LineSplitter().convert(manifest)) {
    final split = line.indexOf('  ');
    if (split < 0) continue;
    final path = line.substring(split + 2).trim();
    if (path.startsWith(_traditionalChineseRoot) && path.endsWith('.woff2')) {
      paths.add(path);
    }
  }
  return paths;
}

/// Where the Web font fallback gets its manifest and slices. Tests replace
/// this with a delayed or failing source.
abstract interface class WebFontSource {
  Future<String> manifest();
  Future<ByteData> slice(String path);
  Future<void> registerFamily(String family, ByteData bytes);
}

class HttpWebFontSource implements WebFontSource {
  const HttpWebFontSource();

  @override
  Future<String> manifest() async {
    final response = await http.get(webFontUri(_fontManifestPath));
    if (response.statusCode != 200) {
      throw StateError('Font manifest returned ${response.statusCode}');
    }
    return utf8.decode(response.bodyBytes);
  }

  @override
  Future<ByteData> slice(String path) async {
    final response = await http.get(webFontUri(path));
    if (response.statusCode != 200) {
      throw StateError('Font slice $path returned ${response.statusCode}');
    }
    return ByteData.sublistView(response.bodyBytes);
  }

  @override
  Future<void> registerFamily(String family, ByteData bytes) async {
    final loader = FontLoader(family)..addFont(Future.value(bytes));
    await loader.load();
  }
}

final webFontFallbackEnabledProvider = Provider<bool>((ref) => kIsWeb);

final webFontSourceProvider = Provider<WebFontSource>(
  (ref) => const HttpWebFontSource(),
);

final webFontLoadTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 12),
);

/// Pacing and retry settings for the optional background slices.
@immutable
class WebFontBackgroundConfig {
  const WebFontBackgroundConfig({
    this.initialDelay = const Duration(seconds: 1),
    this.interval = const Duration(milliseconds: 200),
    this.quiet = const Duration(milliseconds: 400),
    this.retryDelay = const Duration(seconds: 2),
    this.maxAttempts = 3,
    this.retryFailed = const Duration(minutes: 1),
    this.batch = const Duration(seconds: 1),
  }) : assert(maxAttempts > 0);

  /// Interaction grace after the Chinese UI cover is gone before the first
  /// background slice may start.
  final Duration initialDelay;

  /// Minimum gap between background slice attempts.
  final Duration interval;

  /// Time without input, scrolling or transitions before a slice may load,
  /// including the gap before fetching and immediately before registering.
  final Duration quiet;

  /// Wait before retrying slices that failed in the previous pass.
  final Duration retryDelay;

  /// Attempts per slice within one background run.
  final int maxAttempts;

  /// Slices a run gave up on are tried again after this long.
  final Duration retryFailed;

  /// Each registration lays all text out again, so the slices that arrive
  /// within this long are registered together.
  final Duration batch;
}

final webFontBackgroundConfigProvider = Provider<WebFontBackgroundConfig>(
  (ref) => const WebFontBackgroundConfig(),
);

/// Queues one background slice per browser idle period.
final webFontIdleSchedulerProvider = Provider<WebFontIdleScheduler>(
  (ref) => createWebFontIdleScheduler(),
);

/// Whether the controller should preload the remaining background slices
/// after the required UI slices are ready.
///
/// On Web, exact browser languages `zh-TW` and `zh-Hant` already make
/// CanvasKit choose Noto Sans TC from the same-origin fallback slices on
/// demand, so those browsers leave dynamic glyphs to that lazy path instead
/// of registering the remaining 80 slices in the background. Every other
/// browser language, including `en-US` with the app switched to Chinese,
/// keeps the paced background path. Tests override this predicate.
final webFontPreloadsFullCoverageProvider = Provider<bool>(
  (ref) => !browserLanguagePrefersTraditionalChineseFallback(
    readWebBrowserLanguage(),
  ),
);

/// Tracks main-thread demand so font registration waits for a quiet window.
final webFontBackgroundGateProvider = Provider<WebFontBackgroundGate>((ref) {
  final config = ref.watch(webFontBackgroundConfigProvider);
  final gate = WebFontBackgroundGate(quiet: config.quiet);
  ref.onDispose(gate.dispose);
  return gate;
});

/// Tracks main-thread demand so font registration waits for a quiet window.
///
/// The gate is only active while a background font run is pending. Inactive
/// gates never create quiet timers for pointer, key, scroll or route events.
class WebFontBackgroundGate extends ChangeNotifier {
  WebFontBackgroundGate({this._quiet = const Duration(milliseconds: 400)});

  final Duration _quiet;
  Timer? _settleTimer;
  final Set<int> _pointers = {};
  bool _settling = false;
  bool _scrolling = false;
  int _transitions = 0;
  bool _foreground = true;
  bool _active = false;
  bool _disposed = false;

  bool get isQuiet =>
      !_disposed &&
      (!_active ||
          (_foreground &&
              _pointers.isEmpty &&
              !_scrolling &&
              _transitions == 0 &&
              !_settling));

  bool get isActive => _active;

  @visibleForTesting
  bool get hasPendingTimer => _settleTimer != null;

  @visibleForTesting
  int get transitionCount => _transitions;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _settle() {
    if (_disposed || !_active) return;
    _settleTimer?.cancel();
    if (_quiet <= Duration.zero) {
      _settling = false;
      _scrolling = false;
      _notify();
      return;
    }
    _settling = true;
    _settleTimer = Timer(_quiet, () {
      _settleTimer = null;
      if (_disposed) return;
      _settling = false;
      // A lost ScrollEnd (for example from a disposed scrollable) must not
      // leave the gate blocked forever.
      _scrolling = false;
      _notify();
    });
    _notify();
  }

  /// Arms or disarms interaction tracking for an active background run.
  void setActive(bool active) {
    if (_disposed || _active == active) return;
    _active = active;
    if (!active) {
      _settleTimer?.cancel();
      _settleTimer = null;
      _settling = false;
      _scrolling = false;
    }
    _notify();
  }

  void noteInteraction() {
    if (_disposed || !_active) return;
    _settle();
  }

  void pointerDown(int pointer) {
    if (_disposed) return;
    if (_pointers.add(pointer) && _active) {
      // A held finger blocks registration without timer churn.
      _settleTimer?.cancel();
      _settleTimer = null;
      _settling = false;
      _notify();
    }
  }

  void pointerUp(int pointer) {
    if (_disposed) return;
    final removed = _pointers.remove(pointer);
    if (!removed || !_active) return;
    if (_pointers.isEmpty) {
      _settle();
    } else {
      _notify();
    }
  }

  void scrollActive() {
    if (_disposed || !_active) return;
    _scrolling = true;
    _settle();
  }

  void scrollEnded() {
    if (_disposed || !_active) return;
    _scrolling = false;
    _settle();
  }

  void transitionStarted() {
    if (_disposed) return;
    _transitions++;
    if (_active) _settle();
  }

  void transitionEnded() {
    if (_disposed) return;
    if (_transitions > 0) _transitions--;
    if (_active) _settle();
  }

  void setForeground(bool foreground) {
    if (_disposed || _foreground == foreground) return;
    _foreground = foreground;
    if (!foreground) {
      _pointers.clear();
      _settleTimer?.cancel();
      _settleTimer = null;
      _settling = false;
      _scrolling = false;
    }
    if (_active) _notify();
  }

  /// Clears transient interaction state when the scope is disposed mid-gesture
  /// or mid-scroll without disarming an active run.
  void resetInteractions() {
    if (_disposed) return;
    _settleTimer?.cancel();
    _settleTimer = null;
    _settling = false;
    _scrolling = false;
    _pointers.clear();
    if (_active) _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _settleTimer?.cancel();
    _settleTimer = null;
    _pointers.clear();
    super.dispose();
  }
}

/// Counts running page and sheet transitions for the background font gate.
/// Completed and dismissed routes are never retained.
class WebFontTransitionObserver extends NavigatorObserver {
  WebFontTransitionObserver(this.gate);

  final WebFontBackgroundGate gate;
  final Map<Route<dynamic>, VoidCallback> _active = {};

  @visibleForTesting
  int get trackedRouteCount => _active.length;

  void _track(Route<dynamic> route) {
    if (_active.containsKey(route)) return;
    if (route is! TransitionRoute<dynamic>) return;
    if (route.transitionDuration <= Duration.zero &&
        route.reverseTransitionDuration <= Duration.zero) {
      return;
    }
    final animation = route.animation;
    if (animation == null) return;
    final status = animation.status;
    if (status != AnimationStatus.forward &&
        status != AnimationStatus.reverse) {
      return;
    }
    gate.transitionStarted();
    void listener(AnimationStatus next) {
      if (next == AnimationStatus.completed ||
          next == AnimationStatus.dismissed) {
        _finish(route);
      }
    }

    _active[route] = () => animation.removeStatusListener(listener);
    animation.addStatusListener(listener);
  }

  void _finish(Route<dynamic> route) {
    final remove = _active.remove(route);
    if (remove == null) return;
    remove();
    gate.transitionEnded();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _track(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _track(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _finish(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute != null) _finish(oldRoute);
    if (newRoute != null) _track(newRoute);
  }

  /// Balances any still-running transition when the router is disposed.
  void dispose() {
    for (final route in [..._active.keys]) {
      _finish(route);
    }
  }
}

@immutable
class WebCjkFontsState {
  const WebCjkFontsState({
    this.families = const [],
    this.labelReady = false,
    this.uiReady = false,
    this.fullReady = false,
    this.labelFailed = false,
    this.uiFailed = false,
  });

  /// Loaded private font families, passed to app text as `fontFamilyFallback`.
  final List<String> families;
  final bool labelReady;
  final bool uiReady;
  final bool fullReady;
  final bool labelFailed;
  final bool uiFailed;
}

final webCjkFontsProvider =
    NotifierProvider<WebCjkFontsController, WebCjkFontsState>(
      WebCjkFontsController.new,
    );

/// Loads the existing self-hosted Noto Sans TC slices on the Web without
/// asking CanvasKit to choose a CJK fallback from `navigator.language`.
///
/// The [SHA256SUMS] manifest supplies the paths. The English UI loads only
/// the three slices the native language name needs; switching the app to
/// Traditional Chinese loads the UI slices first, then the remaining slices
/// one at a time during quiet browser idle periods for dynamic content.
class WebCjkFontsController extends Notifier<WebCjkFontsState> {
  Future<List<String>>? _pathsFuture;

  /// How many loaded slices the worker was last told of.
  int _kept = 0;
  final Map<int, Future<void>> _loads = {};
  final Map<int, String> _families = {};
  bool _labelInFlight = false;
  bool _labelReady = false;
  bool _labelFailed = false;
  bool _uiReady = false;
  bool _uiFailed = false;
  bool _fullReady = false;
  bool _fullDemand = false;
  _BackgroundRun? _backgroundRun;
  WebFontBackgroundGate? _backgroundGate;
  Future<void>? _uiAttempt;
  Timer? _retry;

  /// Background slices that arrived and wait for the next registration.
  final Map<int, ByteData> _fetched = {};
  final Stopwatch _sinceBatch = Stopwatch();

  @override
  WebCjkFontsState build() {
    ref.onDispose(() {
      _retry?.cancel();
      _cancelBackground();
    });
    // What did not arrive is asked for again when the network is back.
    if (ref.watch(webFontFallbackEnabledProvider)) {
      ref.listen(reconnectSignalProvider, (_, _) => _tryAgain());
    }
    return const WebCjkFontsState();
  }

  /// Loads what the Chinese UI asked for and did not get.
  void _tryAgain() {
    _retry?.cancel();
    if (_uiFailed) {
      unawaited(ensureUi());
    } else if (_fullDemand && !_fullReady) {
      unawaited(ensureFull());
    }
  }

  void _tryLater() {
    _retry?.cancel();
    _retry = Timer(
      ref.read(webFontBackgroundConfigProvider).retryFailed,
      _tryAgain,
    );
  }

  /// Has the app shell worker store what loaded: on a first visit it took
  /// over only after these were fetched.
  Future<void> _keep(ShellWorker worker) async {
    if (_families.length == _kept) return;
    _kept = _families.length;
    final indices = _families.keys.toList();
    try {
      final paths = await _paths();
      await worker.keep([for (final index in indices) 'fonts/${paths[index]}']);
    } on Object {
      // No worker to tell: the slices stay in the browser's own cache.
    }
  }

  void _publish() {
    if (ref.read(shellWorkerProvider) case final worker?) {
      unawaited(_keep(worker));
    }
    if (!ref.mounted) return;
    final ordered = _families.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final labelReady = _labelReady || _uiReady || _fullReady;
    state = WebCjkFontsState(
      families: [for (final entry in ordered) entry.value],
      labelReady: labelReady,
      uiReady: _uiReady,
      fullReady: _fullReady,
      labelFailed: _labelFailed && !labelReady,
      uiFailed: _uiFailed && !_uiReady,
    );
  }

  Future<List<String>> _paths() {
    final cached = _pathsFuture;
    if (cached != null) return cached;
    final source = ref.read(webFontSourceProvider);
    final timeout = ref.read(webFontLoadTimeoutProvider);
    final future = () async {
      try {
        final manifest = await source.manifest().timeout(timeout);
        final paths = parseWebFontManifest(manifest);
        if (paths.isEmpty) throw StateError('Font manifest has no TC slices');
        return paths;
      } catch (_) {
        _pathsFuture = null;
        rethrow;
      }
    }();
    _pathsFuture = future;
    return future;
  }

  /// With [together], the slice is registered once the others asked for with it
  /// arrived, or a second after it did.
  Future<void> _load(
    int index, {
    VoidCallback? arrived,
    Future<void>? together,
  }) {
    if (!ref.mounted) return Future.value();
    final existing = _loads[index];
    if (existing != null) return existing;
    final source = ref.read(webFontSourceProvider);
    final timeout = ref.read(webFontLoadTimeoutProvider);
    final future = () async {
      try {
        await _fetchAndRegister(index, source, timeout, arrived, together);
      } catch (_) {
        // A failed slice must stay retryable on a later attempt.
        _loads.remove(index);
        rethrow;
      }
    }();
    _loads[index] = future;
    return future;
  }

  /// Loads [indices] so that they are registered at once.
  Future<void> _loadTogether(Set<int> indices) {
    var outstanding = indices.where((i) => !_loads.containsKey(i)).length;
    final all = Completer<void>();
    void arrived() {
      if (--outstanding == 0) all.complete();
    }

    return Future.wait([
      for (final index in indices)
        _load(index, arrived: arrived, together: all.future),
    ]);
  }

  Future<void> _fetchAndRegister(
    int index,
    WebFontSource source,
    Duration timeout,
    VoidCallback? arrived,
    Future<void>? together,
  ) async {
    final family = 'PircWebCjk_$index';
    final ByteData bytes;
    try {
      final paths = await _paths().timeout(timeout);
      bytes = await source.slice(paths[index]).timeout(timeout);
    } finally {
      arrived?.call();
    }
    await together?.timeout(
      ref.read(webFontBackgroundConfigProvider).batch,
      onTimeout: () {},
    );
    await source.registerFamily(family, bytes).timeout(timeout);
    if (!ref.mounted) return;
    _families[index] = family;
  }

  Set<int> _suffixIndices(List<String> paths, List<String> suffixes) {
    final indices = <int>{};
    for (final suffix in suffixes) {
      final index = paths.indexWhere((path) => path.endsWith(suffix));
      if (index >= 0) indices.add(index);
    }
    return indices;
  }

  /// Loads only the three slices needed by the `繁體中文` language row.
  Future<void> ensureLabel() async {
    if (!ref.mounted || !ref.read(webFontFallbackEnabledProvider)) return;
    if (_labelInFlight || _labelReady || _uiReady || _fullReady) return;
    _labelInFlight = true;
    _labelFailed = false;
    _publish();
    try {
      final timeout = ref.read(webFontLoadTimeoutProvider);
      final paths = await _paths().timeout(timeout);
      final indices = _suffixIndices(paths, _labelSliceSuffixes);
      if (indices.length != _labelSliceSuffixes.length) {
        _labelInFlight = false;
        await ensureUi();
        return;
      }
      await _loadTogether(indices);
      if (!ref.mounted) return;
      _labelInFlight = false;
      _labelReady = indices.every(_families.containsKey);
      _labelFailed = !_labelReady;
      _publish();
    } catch (_) {
      if (!ref.mounted) return;
      _labelInFlight = false;
      _labelFailed = true;
      _publish();
    }
  }

  void _completeUi(Completer<void> completer) {
    if (!completer.isCompleted) completer.complete();
  }

  /// Loads the UI slices first and completes once the Chinese UI can paint.
  /// The remaining slices stay pending until full coverage is demanded and
  /// the app is quiet. A failed or timed-out UI attempt clears its future so
  /// a later call can retry.
  Future<void> ensureUi() {
    if (!ref.mounted || !ref.read(webFontFallbackEnabledProvider)) {
      return Future.value();
    }
    if (_uiReady) {
      if (_fullDemand && !_fullReady && _preloadsFullCoverage()) {
        unawaited(_startBackground());
      }
      return Future.value();
    }
    final existing = _uiAttempt;
    if (existing != null) return existing;
    _uiFailed = false;
    _publish();
    final completer = Completer<void>();
    _uiAttempt = completer.future;
    unawaited(_loadUi(completer));
    return completer.future;
  }

  /// Marks Traditional Chinese as the active locale, loads the UI slices if
  /// needed and eventually fills the remaining background coverage while the
  /// app stays quiet. Calling it again starts a fresh retry pass for misses.
  Future<void> ensureFull() {
    if (!ref.mounted || !ref.read(webFontFallbackEnabledProvider)) {
      return Future.value();
    }
    _fullDemand = true;
    if (_uiReady) {
      if (!_fullReady && _preloadsFullCoverage()) {
        unawaited(_startBackground());
      }
      return Future.value();
    }
    return ensureUi();
  }

  /// Stops or resumes background loading when the UI switches away from or
  /// back to Traditional Chinese. Loaded slices stay cached.
  void setFullDemand(bool demanded) {
    if (!ref.mounted) return;
    if (demanded) {
      _fullDemand = true;
      if (_uiReady && !_fullReady && _preloadsFullCoverage()) {
        unawaited(_startBackground());
      }
      return;
    }
    _fullDemand = false;
    _cancelBackground();
  }

  bool _preloadsFullCoverage() => ref.read(webFontPreloadsFullCoverageProvider);

  Future<void> _loadUi(Completer<void> completer) async {
    try {
      final timeout = ref.read(webFontLoadTimeoutProvider);
      final paths = await _paths().timeout(timeout);
      final uiIndices = _suffixIndices(paths, _uiSliceSuffixes);
      final complete = uiIndices.length == _uiSliceSuffixes.length;
      final indices = complete
          ? uiIndices
          : {for (var index = 0; index < paths.length; index++) index};
      await _loadTogether(indices);
      if (!ref.mounted) {
        _completeUi(completer);
        return;
      }
      _uiReady = true;
      _uiFailed = false;
      _uiAttempt = null;
      if (!complete) _fullReady = true;
      _publish();
      _completeUi(completer);
      if (complete && _fullDemand && !_fullReady && _preloadsFullCoverage()) {
        unawaited(_startBackground());
      }
    } catch (_) {
      if (!ref.mounted) {
        _completeUi(completer);
        return;
      }
      _uiFailed = true;
      _uiReady = false;
      _uiAttempt = null;
      _publish();
      _completeUi(completer);
      _tryLater();
    }
  }

  void _cancelBackground() {
    final run = _backgroundRun;
    _backgroundRun = null;
    run?.cancel();
    final gate = _backgroundGate;
    _backgroundGate = null;
    gate?.setActive(false);
  }

  bool _canRun(_BackgroundRun run) =>
      !run.cancelled && ref.mounted && _fullDemand;

  Future<bool> _waitForDelay(_BackgroundRun run, Duration delay) async {
    if (!_canRun(run)) return false;
    if (delay <= Duration.zero) return true;
    final completer = Completer<void>();
    run.delayCompleter = completer;
    final timer = Timer(delay, () {
      if (identical(run.delayCompleter, completer)) {
        run.delayCompleter = null;
      }
      if (!completer.isCompleted) completer.complete();
    });
    run.delayTimer = timer;
    try {
      await completer.future;
      return _canRun(run);
    } finally {
      timer.cancel();
      if (identical(run.delayTimer, timer)) run.delayTimer = null;
      if (identical(run.delayCompleter, completer)) run.delayCompleter = null;
    }
  }

  Future<bool> _waitForQuiet(_BackgroundRun run) async {
    final gate = ref.read(webFontBackgroundGateProvider);
    if (!_canRun(run)) return false;
    if (gate.isQuiet) return true;
    final done = Completer<bool>();
    void check() {
      if (done.isCompleted) return;
      if (!_canRun(run)) {
        done.complete(false);
      } else if (gate.isQuiet) {
        done.complete(true);
      }
    }

    void cancel() {
      if (!done.isCompleted) done.complete(false);
    }

    gate.addListener(check);
    run.onCancel(cancel);
    try {
      check();
      final quiet = await done.future;
      return quiet && _canRun(run) && gate.isQuiet;
    } finally {
      gate.removeListener(check);
      run.removeCancel(cancel);
    }
  }

  Future<bool> _waitForIdle(_BackgroundRun run) async {
    final gate = ref.read(webFontBackgroundGateProvider);
    final scheduler = ref.read(webFontIdleSchedulerProvider);
    if (!_canRun(run) || !gate.isQuiet) return false;
    final done = Completer<bool>();
    WebFontIdleTask? task;
    var fired = false;
    void finish(bool value) {
      if (!done.isCompleted) done.complete(value);
    }

    void onIdle() {
      fired = true;
      finish(_canRun(run) && gate.isQuiet);
    }

    void onGate() {
      if (!gate.isQuiet) {
        task?.cancel();
        finish(false);
      }
    }

    void cancel() {
      task?.cancel();
      finish(false);
    }

    gate.addListener(onGate);
    run.onCancel(cancel);
    try {
      task = scheduler.scheduleIdle(onIdle);
      run.idleTask = task;
      if (run.cancelled) task.cancel();
      if (!gate.isQuiet) {
        task.cancel();
        finish(false);
      }
      final idle = await done.future;
      return idle && _canRun(run) && gate.isQuiet;
    } finally {
      if (!fired) task?.cancel();
      if (identical(run.idleTask, task)) run.idleTask = null;
      gate.removeListener(onGate);
      run.removeCancel(cancel);
    }
  }

  Future<bool> _acquireIdleWindow(_BackgroundRun run) async {
    while (_canRun(run)) {
      if (!await _waitForQuiet(run)) return false;
      if (!_canRun(run)) return false;
      final idle = await _waitForIdle(run);
      if (idle && _canRun(run)) {
        if (ref.read(webFontBackgroundGateProvider).isQuiet) return true;
      }
    }
    return false;
  }

  Future<void> _loadBackgroundSlice(
    _BackgroundRun run,
    int index,
    List<String> paths,
  ) async {
    if (_families.containsKey(index)) return;
    final source = ref.read(webFontSourceProvider);
    final timeout = ref.read(webFontLoadTimeoutProvider);
    while (true) {
      if (!_canRun(run)) throw const _BackgroundCancelled();
      final existing = _loads[index];
      if (existing != null) {
        try {
          await existing;
          if (_families.containsKey(index)) return;
        } on _BackgroundCancelled {
          if (!_canRun(run)) throw const _BackgroundCancelled();
          continue;
        }
        if (_families.containsKey(index)) return;
      }
      if (!await _acquireIdleWindow(run)) {
        throw const _BackgroundCancelled();
      }
      final future = () async {
        final bytes = await source.slice(paths[index]).timeout(timeout);
        if (!_canRun(run)) throw const _BackgroundCancelled();
        // The user may have started interacting while the slice downloaded;
        // never parse/register the font outside a fresh idle, quiet window.
        if (!await _acquireIdleWindow(run)) {
          throw const _BackgroundCancelled();
        }
        if (!_canRun(run)) throw const _BackgroundCancelled();
        final gate = ref.read(webFontBackgroundGateProvider);
        if (!gate.isQuiet) throw const _BackgroundCancelled();
        _fetched[index] = bytes;
        if (!_sinceBatch.isRunning ||
            _sinceBatch.elapsed >=
                ref.read(webFontBackgroundConfigProvider).batch) {
          await _registerFetched(run);
        }
      }();
      _loads[index] = future;
      try {
        await future;
        return;
      } catch (_) {
        if (identical(_loads[index], future)) _loads.remove(index);
        rethrow;
      }
    }
  }

  /// Registers the background slices that arrived. One that fails is left to
  /// be fetched again, and counts as a failed attempt of [run].
  Future<void> _registerFetched(_BackgroundRun run) async {
    final source = ref.read(webFontSourceProvider);
    final timeout = ref.read(webFontLoadTimeoutProvider);
    _sinceBatch
      ..reset()
      ..start();
    for (final index in _fetched.keys.toList()) {
      final bytes = _fetched.remove(index);
      if (bytes == null) continue;
      final family = 'PircWebCjk_$index';
      try {
        await source.registerFamily(family, bytes).timeout(timeout);
      } catch (_) {
        _loads.remove(index);
        run.failed(index);
        continue;
      }
      if (!ref.mounted) return;
      _families[index] = family;
    }
  }

  Future<void> _startBackground() async {
    if (!ref.mounted || !_uiReady || !_fullDemand || _fullReady) return;
    if (!_preloadsFullCoverage()) return;
    if (_backgroundRun != null) return;
    final run = _BackgroundRun();
    _backgroundRun = run;
    final gate = ref.read(webFontBackgroundGateProvider);
    _backgroundGate = gate;
    gate.setActive(true);
    try {
      final config = ref.read(webFontBackgroundConfigProvider);
      if (!await _waitForDelay(run, config.initialDelay)) return;
      if (!_canRun(run)) return;
      final timeout = ref.read(webFontLoadTimeoutProvider);
      final List<String> paths;
      try {
        paths = await _paths().timeout(timeout);
      } catch (_) {
        return;
      }
      if (!_canRun(run)) return;
      final uiIndices = _suffixIndices(paths, _uiSliceSuffixes);
      final remaining = [
        for (var index = 0; index < paths.length; index++)
          if (!uiIndices.contains(index)) index,
      ];
      if (remaining.isEmpty) {
        _fullReady = true;
        _publish();
        return;
      }
      var pending = remaining;
      var firstSlice = true;
      while (_canRun(run) && pending.isNotEmpty) {
        for (final index in pending) {
          if (!_canRun(run)) return;
          if (_families.containsKey(index) || _fetched.containsKey(index)) {
            continue;
          }
          if (!firstSlice) {
            if (!await _waitForDelay(run, config.interval)) return;
          }
          firstSlice = false;
          if (!_canRun(run)) return;
          try {
            await _loadBackgroundSlice(run, index, paths);
          } on _BackgroundCancelled {
            return;
          } catch (_) {
            run.failed(index);
          }
        }
        if (_fetched.isNotEmpty) {
          if (!await _waitForDelay(run, config.batch - _sinceBatch.elapsed)) {
            return;
          }
          if (!await _acquireIdleWindow(run)) return;
          await _registerFetched(run);
          if (!ref.mounted) return;
        }
        final missing = [
          for (final index in remaining)
            if (!_families.containsKey(index)) index,
        ];
        if (missing.isEmpty) {
          _fullReady = true;
          _publish();
          return;
        }
        if (missing.any(
          (index) => (run.attempts[index] ?? 0) >= config.maxAttempts,
        )) {
          // What did load is used; the misses are tried again later.
          _publish();
          _tryLater();
          return;
        }
        pending = missing;
        if (!await _waitForDelay(run, config.retryDelay)) return;
      }
    } finally {
      if (identical(_backgroundRun, run)) {
        _backgroundRun = null;
        _backgroundGate = null;
        gate.setActive(false);
      }
    }
  }
}

class _BackgroundCancelled implements Exception {
  const _BackgroundCancelled();
}

class _BackgroundRun {
  bool cancelled = false;

  /// How often each slice failed to arrive or to register.
  final Map<int, int> attempts = {};
  void failed(int index) => attempts[index] = (attempts[index] ?? 0) + 1;
  WebFontIdleTask? idleTask;
  Timer? delayTimer;
  Completer<void>? delayCompleter;
  final Set<VoidCallback> _cancelListeners = {};

  void onCancel(VoidCallback listener) {
    if (cancelled) {
      listener();
      return;
    }
    _cancelListeners.add(listener);
  }

  void removeCancel(VoidCallback listener) => _cancelListeners.remove(listener);

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    idleTask?.cancel();
    idleTask = null;
    delayTimer?.cancel();
    delayTimer = null;
    final completer = delayCompleter;
    delayCompleter = null;
    if (completer != null && !completer.isCompleted) completer.complete();
    final listeners = [..._cancelListeners];
    _cancelListeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }
}

/// Applies the loaded Web CJK families and shows a non-destructive loading
/// cover while a runtime Chinese locale waits for its first UI slices. The
/// router and connection frame always stay mounted under the cover.
class WebCjkFontsScope extends ConsumerStatefulWidget {
  const WebCjkFontsScope({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<WebCjkFontsScope> createState() => _WebCjkFontsScopeState();
}

class _WebCjkFontsScopeState extends ConsumerState<WebCjkFontsScope>
    with WidgetsBindingObserver {
  bool _enabled = false;
  bool? _chineseDemand;
  WebFontBackgroundGate? _gate;

  /// The cover over text without its font yet gives way after a second: what
  /// is saved on the device is not held back by a slow connection.
  Timer? _coverTimer;
  bool _coverOver = false;

  @override
  void initState() {
    super.initState();
    _enabled = ref.read(webFontFallbackEnabledProvider);
    if (!_enabled) return;
    _gate = ref.read(webFontBackgroundGateProvider);
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    if (_enabled) {
      HardwareKeyboard.instance.removeHandler(_onKey);
      WidgetsBinding.instance.removeObserver(this);
      _gate?.resetInteractions();
      _coverTimer?.cancel();
    }
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    _gate?.noteInteraction();
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _gate?.setForeground(state == AppLifecycleState.resumed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_enabled) return;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    if (chinese == _chineseDemand) return;
    _chineseDemand = chinese;
    final fonts = ref.read(webCjkFontsProvider.notifier);
    if (chinese) {
      _coverOver = false;
      _coverTimer?.cancel();
      _coverTimer = Timer(const Duration(seconds: 1), () {
        setState(() => _coverOver = true);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(fonts.ensureFull());
      });
    } else {
      fonts.setFullDemand(false);
    }
  }

  bool _onScroll(ScrollNotification notification) {
    final gate = _gate;
    if (gate == null) return false;
    if (notification is ScrollStartNotification ||
        notification is ScrollUpdateNotification ||
        notification is OverscrollNotification) {
      gate.scrollActive();
    } else if (notification is ScrollEndNotification) {
      gate.scrollEnded();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(webFontFallbackEnabledProvider)) return widget.child;
    final fonts = ref.watch(webCjkFontsProvider);
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final blocked = chinese && !fonts.uiReady && !fonts.uiFailed && !_coverOver;
    final gate = _gate;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) => gate?.pointerDown(event.pointer),
        onPointerUp: (event) => gate?.pointerUp(event.pointer),
        onPointerCancel: (event) => gate?.pointerUp(event.pointer),
        onPointerSignal: (_) => gate?.noteInteraction(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              ignoring: blocked,
              child: ExcludeSemantics(
                excluding: blocked,
                child: TickerMode(enabled: !blocked, child: widget.child),
              ),
            ),
            if (blocked)
              Positioned.fill(
                child: AbsorbPointer(
                  child: ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: Center(
                      child: PircProgress(
                        size: PircProgressSize.block,
                        semanticLabel: AppLocalizations.of(
                          context,
                        ).languageLoading,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
