import 'dart:async';

import 'web_font_idle_scheduler.dart';

/// Cancellable timer fallback for browsers without `requestIdleCallback`.
class TimerWebFontIdleScheduler implements WebFontIdleScheduler {
  const TimerWebFontIdleScheduler({
    this.delay = const Duration(milliseconds: 50),
  });

  final Duration delay;

  @override
  WebFontIdleTask scheduleIdle(void Function() callback) =>
      _TimerWebFontIdleTask(callback, delay);
}

class _TimerWebFontIdleTask implements WebFontIdleTask {
  _TimerWebFontIdleTask(this._callback, Duration delay) {
    _timer = Timer(delay, () {
      if (_cancelled) return;
      _cancelled = true;
      _timer = null;
      _callback();
    });
  }

  final void Function() _callback;
  Timer? _timer;
  bool _cancelled = false;

  @override
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _timer?.cancel();
    _timer = null;
  }
}
