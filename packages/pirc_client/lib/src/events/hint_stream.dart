import 'dart:async';
import 'dart:math';

import '../errors.dart';
import '../models/event_message.dart';
import '../observer.dart';
import '../transport/transport.dart';
import 'event_stream.dart';

/// What a [HintStream] reports.
sealed class HintSignal {
  const HintSignal();
}

/// A `<kind>_changed` frame: lists of that kind read again.
class HintArrived extends HintSignal {
  const HintArrived(this.type, {this.threadId, this.sessionId});
  final String type;

  /// The thread a `thread_replies_changed` hint names; null for the others.
  final String? threadId;

  /// The session a `run_checks_changed` hint names; null for the others.
  final String? sessionId;
}

/// The socket (re)opened. The Gateway replays nothing, so every list reads
/// again: a change may have been missed while the socket was down.
class HintsReadAgain extends HintSignal {
  const HintsReadAgain();
}

class HintConnectionChanged extends HintSignal {
  const HintConnectionChanged(this.state);
  final EventConnectionState state;
}

/// The stream gave up for good ([error] says why); it does not retry.
class HintsStopped extends HintSignal {
  const HintsStopped(this.error);
  final PircException error;
}

/// The hint kinds every Gateway since 0.11 takes: all but the ones added
/// later (`updates`, `devices`, `threadReplies`, `runChecks`, `proposals`). A
/// Gateway that does not list its kinds in `GET /api/capabilities`
/// (`hintKinds`) is asked for these only, because an older Gateway closes the
/// socket (4400) on a kind it does not know.
const baseHintKinds = {
  'directory',
  'memory',
  'schedules',
  'sessions',
  'pots',
  'threads',
  'approvals',
  'activity',
  'budgetRequests',
  'notifications',
  'causalRoots',
};

/// The hint names `/api/hints` accepts as query flags.
const hintKinds = {
  'directory',
  'memory',
  'schedules',
  'sessions',
  'pots',
  'threads',
  'approvals',
  'activity',
  'budgetRequests',
  'notifications',
  'causalRoots',
  'updates',
  'devices',
  'threadReplies',
  'runChecks',
  'proposals',
};

/// The `/api/hints` socket: change hints without a session. It reconnects
/// with the backoff of [SessionEventStream] after any close, whatever the
/// code (including 4400, 4403 and 4404: a hint socket has nothing to resume,
/// so the Gateway answering badly must not leave the app without hints). Only
/// 4401 (token revoked) and a refused 401/426 upgrade stop it. After close
/// code 1013 (the client was too slow) it connects again at once.
///
/// The backoff restarts only once a socket has stayed open for [stableAfter]:
/// one the Gateway closes right after the open keeps backing off.
class HintStream {
  HintStream({
    required this.transport,
    required this.kinds,
    this.connectTimeout = const Duration(seconds: 15),
    this.stableAfter = const Duration(seconds: 10),
    this.silenceTimeout,
    DateTime Function()? now,
    Random? random,
  }) : _now = now ?? DateTime.now,
       assert(kinds.isNotEmpty && kinds.every(hintKinds.contains)),
       _random = random ?? Random();

  final Transport transport;

  /// Subset of [hintKinds].
  final Set<String> kinds;
  final Duration connectTimeout;

  /// Set for a Gateway that sends keepalives ([Capabilities.sendsKeepalives],
  /// which the socket then asks for): after this long without any frame the
  /// connection is dead and is replaced.
  final Duration? silenceTimeout;
  Timer? _silence;

  /// How long a socket must stay open before the backoff starts over.
  final Duration stableAfter;
  final DateTime Function() _now;
  final Random _random;

  final _signals = StreamController<HintSignal>.broadcast();
  EventSocket? _socket;
  StreamSubscription<Object?>? _subscription;
  Timer? _timer;
  DateTime? _openedAt;
  int _attempts = 0;
  int _generation = 0;
  EventConnectionState _state = EventConnectionState.idle;

  /// Running while the socket is lost, for the report of its return.
  Stopwatch? _away;

  Stream<HintSignal> get signals => _signals.stream;
  EventConnectionState get state => _state;

  /// Failed attempts since the last successful open.
  int get attempts => _attempts;

  Uri get target => Uri(
    path: '/api/hints',
    queryParameters: {
      for (final kind in kinds) kind: '1',
      if (silenceTimeout != null) 'keepalive': '1',
    },
  );

  void start() {
    if (_state == EventConnectionState.idle) unawaited(_open());
  }

  /// Connectivity regained or the app came back: reconnect now instead of
  /// waiting out the backoff. Does nothing while connected.
  void retryNow() {
    if (_state != EventConnectionState.waiting &&
        _state != EventConnectionState.connecting) {
      return;
    }
    _timer?.cancel();
    _attempts = 0;
    unawaited(_open());
  }

  Future<void> close() async {
    _setState(EventConnectionState.stopped);
    _drop();
    await _signals.close();
  }

  void _drop() {
    _generation++;
    _timer?.cancel();
    _silence?.cancel();
    unawaited(_subscription?.cancel());
    unawaited(_socket?.close(1000, 'Closed'));
    _subscription = null;
    _socket = null;
  }

  Future<void> _open() async {
    final generation = ++_generation;
    _setState(EventConnectionState.connecting);
    final EventSocket socket;
    try {
      final pending = transport.connectEvents(target);
      socket = await pending.timeout(
        connectTimeout,
        onTimeout: () {
          unawaited(
            pending.then(
              (abandoned) => abandoned.close(1000, 'Timed out'),
              onError: (Object _) {},
            ),
          );
          throw const TransportException('Hint socket connect timed out');
        },
      );
    } on EventSocketRefused catch (error) {
      if (generation != _generation) return;
      _lost(status: error.status, requestId: error.requestId);
      final fatal = _refusal(error.status);
      return fatal != null ? _stop(fatal) : _schedule();
    } on TransportException catch (error) {
      if (generation != _generation) return;
      _lost(requestId: error.requestId);
      return _schedule();
    } catch (_) {
      if (generation != _generation) return;
      _lost();
      return _schedule();
    }
    if (generation != _generation || _state == EventConnectionState.stopped) {
      unawaited(socket.close(1000, 'Replaced'));
      return;
    }
    _socket = socket;
    _restored();
    _openedAt = _now();
    _setState(EventConnectionState.connected);
    _listenForSilence();
    _emit(const HintsReadAgain());
    _subscription = socket.messages.listen(
      _onFrame,
      onError: (Object _) {},
      onDone: () {
        if (generation == _generation) _onClosed(socket.closeCode);
      },
    );
  }

  /// (Re)starts the wait for the next frame.
  void _listenForSilence() {
    final limit = silenceTimeout;
    if (limit == null) return;
    _silence?.cancel();
    _silence = Timer(limit, _onSilent);
  }

  /// The connection died without either side being told: a new one at once.
  /// Closing the old socket is not waited for, as nothing may answer.
  void _onSilent() {
    _lost();
    _drop();
    _openedAt = null;
    _attempts = 0;
    unawaited(_open());
  }

  void _onFrame(Object? frame) {
    _listenForSilence();
    if (EventMessage.fromJson(frame) case HintMessage hint) {
      _emit(
        HintArrived(
          hint.type,
          threadId: hint.threadId,
          sessionId: hint.sessionId,
        ),
      );
    }
  }

  void _onClosed(int? code) {
    _silence?.cancel();
    _subscription = null;
    _socket = null;
    final openedAt = _openedAt;
    _openedAt = null;
    if (openedAt != null && _now().difference(openedAt) >= stableAfter) {
      _attempts = 0;
    }
    if (_state == EventConnectionState.stopped) return;
    _lost(closeCode: code);
    if (code == 4401) {
      return _stop(const PairingRequired('Device token revoked or expired'));
    }
    if (code == backpressureCloseCode) {
      // Too slow: connect again at once; the open reads everything again.
      _attempts = 0;
      unawaited(_open());
      return;
    }
    _schedule();
  }

  PircException? _refusal(int? status) => switch (status) {
    401 => const PairingRequired('Hint socket refused (401)'),
    426 => const ClientUpgradeRequired('Hint socket refused (426)'),
    409 => const AccountChanged('Hint socket refused (409)'),
    // Any other refusal (400, 403, 404, 5xx, …) is retried: the Gateway may
    // be restarting or behind a proxy that is down.
    _ => null,
  };

  void _schedule() {
    if (_state == EventConnectionState.stopped) return;
    _setState(EventConnectionState.waiting);
    final delay = reconnectDelay(_attempts++, _random.nextDouble());
    _timer = Timer(delay, () => unawaited(_open()));
  }

  /// Reports the first failure of an outage, not every retry of it.
  void _lost({int? closeCode, int? status, String? requestId}) {
    if (_away != null) return;
    _away = Stopwatch()..start();
    _report(
      StreamChange.lost,
      closeCode: closeCode,
      status: status,
      requestId: requestId,
    );
  }

  void _restored() {
    final away = _away;
    if (away == null) return;
    _away = null;
    _report(StreamChange.restored, away: away.elapsed, attempts: _attempts);
  }

  void _report(
    StreamChange change, {
    int? closeCode,
    int? status,
    String? requestId,
    Duration? away,
    int? attempts,
  }) {
    try {
      transport.config.observer?.stream(
        StreamReport(
          StreamKind.hints,
          change,
          closeCode: closeCode,
          status: status,
          requestId: requestId,
          away: away,
          attempts: attempts,
        ),
      );
    } on Object {
      // A record that cannot be written never changes the stream.
    }
  }

  void _stop(PircException error) {
    _report(
      StreamChange.stopped,
      status: error is ApiError ? error.status : null,
      requestId: error.requestId,
    );
    _drop();
    _setState(EventConnectionState.stopped);
    _emit(HintsStopped(error));
  }

  void _setState(EventConnectionState state) {
    if (_state == state) return;
    _state = state;
    _emit(HintConnectionChanged(state));
  }

  void _emit(HintSignal signal) {
    if (!_signals.isClosed) _signals.add(signal);
  }
}
