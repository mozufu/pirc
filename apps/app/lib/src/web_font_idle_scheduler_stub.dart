import 'web_font_idle_scheduler.dart';
import 'web_font_idle_scheduler_timer.dart';

WebFontIdleScheduler createWebFontIdleScheduler() =>
    const TimerWebFontIdleScheduler(delay: Duration(milliseconds: 1));
