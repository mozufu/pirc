import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../platform/network_hint.dart';
import 'connection.dart';
import 'reconnect.dart';

/// The hints the app subscribes to (default B: lists read again on hints).
const appHintKinds = {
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

/// A counter per hint type (`sessions_changed`, …). A list provider watches
/// its counters and reads again when one moves. Every (re)connect moves all
/// of them: the Gateway replays nothing.
final hintRevisionsProvider = NotifierProvider<HintRevisions, Map<String, int>>(
  HintRevisions.new,
);

class HintRevisions extends Notifier<Map<String, int>> {
  @override
  Map<String, int> build() => const {};

  /// The key a hint revision is kept under: [type], or [type] for one
  /// [threadId] or [sessionId] when the hint names that record.
  static String key(String type, {String? threadId, String? sessionId}) {
    assert(threadId == null || sessionId == null);
    final named = threadId ?? sessionId;
    return named == null ? type : '$type:$named';
  }

  void bump(String type, {String? threadId, String? sessionId}) {
    final name = key(type, threadId: threadId, sessionId: sessionId);
    state = {...state, name: (state[name] ?? 0) + 1};
  }

  void bumpAll() => state = {
    for (final kind in appHintKinds) '${_snake(kind)}_changed': 0,
    ...state,
  }.map((key, value) => MapEntry(key, value + 1));

  static String _snake(String kind) => kind.replaceAllMapped(
    RegExp('[A-Z]'),
    (match) => '_${match[0]!.toLowerCase()}',
  );
}

/// Watches the revision of [type] (for one [threadId] or [sessionId] when the
/// hint names it); use inside a provider that reads a list.
int watchHint(Ref ref, String type, {String? threadId, String? sessionId}) {
  final name = HintRevisions.key(
    type,
    threadId: threadId,
    sessionId: sessionId,
  );
  return ref.watch(
    hintRevisionsProvider.select((revisions) => revisions[name] ?? 0),
  );
}

/// How long an event socket may be without any frame before it counts as
/// dead; null for a Gateway that sends no keepalives, whose quiet sockets
/// say nothing.
Duration? silenceTimeoutFor(Capabilities capabilities) =>
    capabilities.sendsKeepalives ? const Duration(seconds: 45) : null;

/// Runs the `/api/hints` socket while the connection is online and reports
/// its state.
final hintsProvider = NotifierProvider<HintsController, EventConnectionState>(
  HintsController.new,
);

class HintsController extends Notifier<EventConnectionState> {
  HintStream? _stream;
  bool _lost = false;

  @override
  EventConnectionState build() {
    ref.listen(reconnectSignalProvider, (_, _) => retryNow());
    final connection = ref.watch(
      connectionProvider.select(
        (status) =>
            status.phase == ConnectionPhase.online ? status.connection : null,
      ),
    );
    if (connection == null) return EventConnectionState.idle;
    final stream = HintStream(
      transport: connection.transport,
      // Only the kinds this Gateway takes: an older one closes the socket on
      // a kind it does not know.
      kinds: connection.capabilities.hintKindsFor(appHintKinds),
      silenceTimeout: silenceTimeoutFor(connection.capabilities),
    );
    _stream = stream;
    _lost = false;
    final subscription = stream.signals.listen(_onSignal);
    ref.onDispose(() {
      unawaited(subscription.cancel());
      unawaited(stream.close());
      if (identical(_stream, stream)) _stream = null;
    });
    stream.start();
    return stream.state;
  }

  void _onSignal(HintSignal signal) {
    final revisions = ref.read(hintRevisionsProvider.notifier);
    switch (signal) {
      case HintArrived(:final type, :final threadId, :final sessionId):
        revisions.bump(type, threadId: threadId, sessionId: sessionId);
      case HintsReadAgain():
        revisions.bumpAll();
      case HintConnectionChanged(state: final next):
        state = next;
        // A socket that failed or came back: what the Gateway takes may have
        // changed, or it may refuse this app now.
        final connected = next == EventConnectionState.connected;
        if (next == EventConnectionState.waiting || (connected && _lost)) {
          _lost = !connected;
          unawaited(
            ref.read(connectionProvider.notifier).refreshCapabilities(),
          );
        }
      case HintsStopped(:final error):
        ref.read(connectionProvider.notifier).report(error);
    }
  }

  void retryNow() => _stream?.retryNow();
}

/// The connection state the screens show.
final appConnectionStateProvider = Provider<AppConnectionState>((ref) {
  final phase = ref.watch(connectionProvider.select((status) => status.phase));
  final hints = ref.watch(hintsProvider);
  return switch (phase) {
    ConnectionPhase.starting ||
    ConnectionPhase.connecting => AppConnectionState.connecting,
    ConnectionPhase.unpaired => AppConnectionState.unpaired,
    ConnectionPhase.offline => AppConnectionState.offline,
    ConnectionPhase.upgradeRequired => AppConnectionState.upgradeRequired,
    ConnectionPhase.tokenUnreadable => AppConnectionState.tokenUnreadable,
    ConnectionPhase.signedOut => AppConnectionState.signedOut,
    // Connected only while the hint socket is open: connecting, waiting for
    // the next try, or stopped all mean the Gateway is not being heard.
    ConnectionPhase.online => switch (hints) {
      EventConnectionState.connected => AppConnectionState.online,
      // With no network there is nothing to reconnect to yet: the status
      // says that, not that it is trying.
      _ when !ref.watch(deviceOnlineProvider) => AppConnectionState.offline,
      _ => AppConnectionState.reconnecting,
    },
  };
});
