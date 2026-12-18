import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'web_font_idle_scheduler.dart';
import 'web_font_idle_scheduler_timer.dart';

WebFontIdleScheduler createWebFontIdleScheduler() {
  if (web.window.has('requestIdleCallback') &&
      web.window.has('cancelIdleCallback')) {
    return const _WebFontIdleScheduler();
  }
  return const TimerWebFontIdleScheduler();
}

class _WebFontIdleScheduler implements WebFontIdleScheduler {
  const _WebFontIdleScheduler();

  @override
  WebFontIdleTask scheduleIdle(void Function() callback) {
    final task = _WebFontIdleTask(callback);
    task.start();
    return task;
  }
}

class _WebFontIdleTask implements WebFontIdleTask {
  _WebFontIdleTask(this._callback);

  final void Function() _callback;
  int? _handle;
  bool _done = false;

  void start() {
    _handle = web.window.requestIdleCallback(
      ((web.IdleDeadline _) {
        if (_done) return;
        _done = true;
        _handle = null;
        _callback();
      }).toJS,
      web.IdleRequestOptions(timeout: 1000),
    );
  }

  @override
  void cancel() {
    if (_done) return;
    _done = true;
    final handle = _handle;
    _handle = null;
    if (handle != null) web.window.cancelIdleCallback(handle);
  }
}
