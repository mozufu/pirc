import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';
import 'hints.dart';

/// How long a connection that is not there stays untold: after the app starts
/// or comes back to the front, and while it is in use.
typedef ConnectionPatience = ({Duration opening, Duration open});

/// Opening the app usually connects within a second. Five leave room for a
/// network that is still waking up: two more tries.
final connectionPatienceProvider = Provider<ConnectionPatience>(
  (ref) =>
      (opening: const Duration(seconds: 5), open: const Duration(seconds: 3)),
);

/// The connection state in words the user reads: the banner, the lines under
/// titles and the hints of the composers. It follows
/// [appConnectionStateProvider], but a connection that is not there is told
/// only once that has lasted. Null while the app opens and nothing is known to
/// be wrong. What a button may do follows the real state, not this one.
final toldConnectionProvider = Provider<AppConnectionState?>((ref) {
  ref.watch(_toldProvider);
  return ref
      .read(_toldProvider.notifier)
      .tell(ref.watch(appConnectionStateProvider));
});

/// Whether the user is being told that there is no connection.
bool connectionMissingTold(WidgetRef ref) =>
    _missing(ref.watch(toldConnectionProvider));

bool _missing(AppConnectionState? state) => switch (state) {
  AppConnectionState.connecting ||
  AppConnectionState.reconnecting ||
  AppConnectionState.offline => true,
  _ => false,
};

/// Keeps the wait. Its state only counts the times what is told may change
/// without a change of the connection.
final _toldProvider = NotifierProvider<_Told, int>(_Told.new);

class _Told extends Notifier<int> {
  Timer? _wait;
  bool _opening = true;
  bool _waited = false;
  AppConnectionState? _last;

  @override
  int build() {
    final lifecycle = AppLifecycleListener(onShow: _shown);
    ref.onDispose(() {
      lifecycle.dispose();
      _wait?.cancel();
    });
    return 0;
  }

  /// What to tell while the connection is [now].
  AppConnectionState? tell(AppConnectionState now) {
    if (_missing(now)) {
      // Once told, it stays told until it is over.
      if (!_waited && !_missing(_last) && _hold()) return _last;
    } else {
      _opening = false;
    }
    _end();
    return _last = now;
  }

  /// Starts the wait, if there is one. In use only a lost socket has one: a
  /// new connection blocks the screens meanwhile, and that is told at once.
  bool _hold() {
    if (!_opening &&
        ref.read(connectionProvider).phase != ConnectionPhase.online) {
      return false;
    }
    final patience = ref.read(connectionPatienceProvider);
    final wait = _opening ? patience.opening : patience.open;
    if (wait <= Duration.zero) return false;
    _wait ??= Timer(wait, _over);
    return true;
  }

  void _over() {
    _wait = null;
    _opening = false;
    _waited = true;
    state++;
  }

  void _end() {
    _wait?.cancel();
    _wait = null;
    _waited = false;
  }

  /// The app is in front again: its connection was let go meanwhile.
  void _shown() {
    _end();
    _opening = true;
    if (_missing(ref.read(appConnectionStateProvider))) {
      _last = null;
      state++;
    } else {
      // Not known to be gone yet. The longer wait applies if it turns out so.
      _wait = Timer(ref.read(connectionPatienceProvider).opening, _over);
    }
  }
}
