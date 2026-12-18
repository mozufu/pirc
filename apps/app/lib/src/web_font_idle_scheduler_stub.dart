import 'dart:async';

import 'web_font_idle_scheduler.dart';

WebFontIdleScheduler createWebFontIdleScheduler() =>
    const _TimerWebFontIdleScheduler();

class _TimerWebFontIdleScheduler implements WebFontIdleScheduler {
  const _TimerWebFontIdleScheduler();

  @override
  WebFontIdleTask scheduleIdle(void Function() callback) =>
      _TimerWebFontIdleTask(callback);
}

class _TimerWebFontIdleTask implements WebFontIdleTask {
  _TimerWebFontIdleTask(this._callback) {
    _timer = Timer(const Duration(milliseconds: 1), () {
      if (_cancelled) return;
      _cancelled = true;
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
