import 'web_font_idle_scheduler_stub.dart'
    if (dart.library.js_interop) 'web_font_idle_scheduler_web.dart'
    as platform;

/// One pending idle callback.
abstract interface class WebFontIdleTask {
  void cancel();
}

/// Queues background work for a browser idle period.
abstract interface class WebFontIdleScheduler {
  WebFontIdleTask scheduleIdle(void Function() callback);
}

WebFontIdleScheduler createWebFontIdleScheduler() =>
    platform.createWebFontIdleScheduler();
