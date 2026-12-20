import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The three first-content moments the app measures (plans/client.md,
/// "Startup and switching speed").
enum StartupMetric {
  /// The Chat tab's list (pots and groups) has rows to show.
  chatList,

  /// A conversation (the first one opened) has its messages.
  thread,

  /// The Work tab's list has its rows.
  workList,
}

/// Where the content a moment was measured on came from.
enum StartupSource {
  /// The snapshot kept on this device from an earlier run.
  cached,

  /// An answer of the Gateway.
  fresh,
}

/// Whether a measurement started with the process or with the app coming
/// back to the foreground.
enum StartupPhase { cold, warm }

/// The process start: the first use of this stopwatch is in `main`, before
/// anything else runs.
final Stopwatch launchClock = Stopwatch()..start();

/// Time to first content, split into cold start (from `main`) and warm start
/// (from the app returning to the foreground) and into cached and fresh
/// content. It only keeps a few numbers in memory: no request, no storage.
class StartupTimings extends ChangeNotifier {
  StartupTimings({Stopwatch? clock, this.log = _debugLog})
    : _clock = clock ?? launchClock;

  final Stopwatch _clock;

  /// Receives one line per new measurement; the default prints it, so a
  /// build run from a terminal shows the numbers too.
  final void Function(String line) log;

  final _values = <(StartupPhase, StartupMetric, StartupSource), Duration>{};

  /// The launch-clock reading at which the current warm phase began.
  Duration? _warmFrom;
  bool _backgrounded = false;

  static void _debugLog(String line) => debugPrint(line);

  /// The phase a mark made now belongs to.
  StartupPhase get phase =>
      _warmFrom == null ? StartupPhase.cold : StartupPhase.warm;

  /// The measured time, or null when the moment has not happened yet.
  Duration? of(
    StartupPhase phase,
    StartupMetric metric,
    StartupSource source,
  ) => _values[(phase, metric, source)];

  bool get isEmpty => _values.isEmpty;

  /// Notes the app leaving the foreground; the next [resumed] starts a warm
  /// phase.
  void backgrounded() => _backgrounded = true;

  /// The app came back after being in the background: measurements from here
  /// are warm and replace the earlier warm ones.
  void resumed() {
    if (!_backgrounded) return;
    _backgrounded = false;
    _values.removeWhere((key, _) => key.$1 == StartupPhase.warm);
    _warmFrom = _clock.elapsed;
    notifyListeners();
  }

  /// Notes that [metric] has content from [source] now. Only the first one
  /// of each phase and source counts. The time is taken after the frame that
  /// shows it, so it includes building and painting, not only the data.
  void mark(StartupMetric metric, StartupSource source) {
    final phase = this.phase;
    final slot = (phase, metric, source);
    if (_pending.contains(slot) || _values.containsKey(slot)) return;
    _pending.add(slot);
    final from = _warmFrom ?? Duration.zero;
    void record() {
      _pending.remove(slot);
      final elapsed = _clock.elapsed - from;
      _values[slot] = elapsed;
      log(
        'pirc.startup ${metric.name} ${phase.name} ${source.name} '
        '${elapsed.inMilliseconds} ms',
      );
      if (!_disposed) notifyListeners();
    }

    final binding = _bindingOrNull();
    if (binding == null) {
      record();
    } else {
      binding.addPostFrameCallback((_) => record());
      binding.scheduleFrame();
    }
  }

  final _pending = <(StartupPhase, StartupMetric, StartupSource)>{};
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  static SchedulerBinding? _bindingOrNull() {
    try {
      return SchedulerBinding.instance;
    } on Object {
      return null;
    }
  }
}

/// The app's [StartupTimings]; tests read it to check what was marked.
final startupTimingsProvider = Provider<StartupTimings>((ref) {
  final timings = StartupTimings();
  final observer = _LifecycleObserver(timings);
  final binding = WidgetsFlutterBinding.ensureInitialized();
  binding.addObserver(observer);
  ref.onDispose(() {
    binding.removeObserver(observer);
    timings.dispose();
  });
  return timings;
});

class _LifecycleObserver with WidgetsBindingObserver {
  _LifecycleObserver(this.timings);

  final StartupTimings timings;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        timings.resumed();
      case AppLifecycleState.hidden ||
          AppLifecycleState.paused ||
          AppLifecycleState.detached:
        timings.backgrounded();
      case AppLifecycleState.inactive:
        break;
    }
  }
}
