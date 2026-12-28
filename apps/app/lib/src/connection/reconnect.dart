import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/network_hint.dart';

/// Counts the moments at which waiting out a backoff is pointless: the device
/// has a network again, or the app came back to the front. Sockets and the
/// connection listen and try at once. It moves at most once a second; a moment
/// within that second is told at its end, not dropped.
final reconnectSignalProvider = NotifierProvider<ReconnectSignal, int>(
  ReconnectSignal.new,
);

class ReconnectSignal extends Notifier<int> with WidgetsBindingObserver {
  Timer? _cooldown;
  bool _owed = false;

  @override
  int build() {
    ref.listen(deviceOnlineProvider, (before, online) {
      if (online && before == false) _signal();
    });
    // An observer, not an AppLifecycleListener: only the return matters here,
    // whatever state it comes from.
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() {
      WidgetsBinding.instance.removeObserver(this);
      _cooldown?.cancel();
    });
    return 0;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _signal();
  }

  void _signal() {
    if (_cooldown != null) {
      _owed = true;
      return;
    }
    _cooldown = Timer(const Duration(seconds: 1), () {
      _cooldown = null;
      if (!_owed) return;
      _owed = false;
      _signal();
    });
    state++;
  }
}
