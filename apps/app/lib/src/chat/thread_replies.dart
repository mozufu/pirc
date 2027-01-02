import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../connection/connection.dart';
import '../connection/hints.dart';

/// One thread's open and recently settled replies, oldest first.
///
/// Reads `GET /api/threads/{id}/replies` when the Gateway announces
/// `features.threadReplies` version 1 or later and the connection is online.
/// The hint `thread_replies_changed` refreshes only the thread it names; a
/// reconnect and a return to the foreground read the snapshot again. A reply
/// is kept by its version: a newer version wins, an older response is ignored,
/// and a same-version reading may extend an open reply's expiry (a renewal
/// does not raise the version).
///
/// The list is empty while offline, reconnecting, disabled, revoked or
/// before the fresh snapshot after a foreground return or reconnect arrives.
/// Expiry is measured on the Gateway's clock from each read's `now`: once a
/// live reply's `expiresAt` passes, it leaves the list, the timer is cleared
/// and the state is read again. Hint errors and stops do not move or drop a
/// running expiry timer.
///
/// [ThreadRepliesController.stop] stops one direct thread's reply. It locks
/// that reply as `stopping` locally while the stop is in flight, never sends
/// it twice, and after a lost response reads the state again instead of
/// replaying the request.
final threadRepliesProvider = NotifierProvider.autoDispose
    .family<ThreadRepliesController, List<ThreadReply>, String>(
      ThreadRepliesController.new,
    );

class ThreadRepliesController extends Notifier<List<ThreadReply>> {
  ThreadRepliesController(this.threadId);

  final String threadId;

  Connection? _connection;
  bool _fresh = false;
  int _epoch = 0;
  int _readGeneration = 0;

  int _readSeq = 0;
  int _gatewayNow = 0;

  bool _reading = false;
  bool _again = false;

  final _held = <String, ThreadReply>{};
  final _pendingStops = <String, _PendingStop>{};
  Timer? _timer;

  @override
  List<ThreadReply> build() {
    // Treat each online connection as a new scope, even when a reconnect
    // reuses a thread ID. Only the new snapshot can make controls visible.
    final connection = ref.watch(
      connectionProvider.select(
        (s) => s.phase == ConnectionPhase.online ? s.connection : null,
      ),
    );
    if (connection == null) return const [];
    final feature = connection.capabilities.threadReplies;
    if (!feature.usable || (feature.version ?? 0) < 1) return const [];
    _connection = connection;

    // Hints refresh without rebuilding: a rebuild would cancel the expiry
    // timer and, after an error, leave it dropped.
    ref.listen(
      hintRevisionsProvider.select(
        (revisions) => (
          revisions['thread_replies_changed'] ?? 0,
          revisions['thread_replies_changed:$threadId'] ?? 0,
        ),
      ),
      (_, _) => unawaited(_refresh()),
    );

    final lifecycle = AppLifecycleListener(onResume: _resume);
    ref.onDispose(() {
      lifecycle.dispose();
      _connection = null;
      _clearHeld();
      _stopReadLoop();
    });
    final epoch = _epoch;
    scheduleMicrotask(() {
      if (epoch == _epoch) unawaited(_refresh());
    });
    return const [];
  }

  void _clearHeld() {
    _epoch++;
    _timer?.cancel();
    _timer = null;
    _held.clear();
    _pendingStops.clear();
    _gatewayNow = 0;
    _fresh = false;
  }

  /// Resume without waiting for a read from before suspension.
  void _stopReadLoop() {
    _readGeneration++;
    _reading = false;
    _again = false;
  }

  void _resume() {
    if (_connection == null) return;
    _stopReadLoop();
    _fresh = false;
    _timer?.cancel();
    _timer = null;
    if (ref.mounted) state = const [];
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (_connection == null) return;
    if (_reading) {
      _again = true;
      return;
    }
    _reading = true;
    final generation = _readGeneration;
    try {
      do {
        _again = false;
        await _readOnce();
      } while (_again && generation == _readGeneration);
    } finally {
      if (generation == _readGeneration) _reading = false;
    }
  }

  Future<void> _readOnce() async {
    final connection = _connection;
    if (connection == null) return;
    final generation = _readGeneration;
    final seq = ++_readSeq;
    try {
      final snapshot = await ThreadsApi(connection.api).replies(threadId);
      if (generation != _readGeneration) return;
      _applySnapshot(snapshot);
      _fresh = true;
      _resolvePendingOnRead(seq);
      _emit(reschedule: true);
    } on ApiError catch (error) {
      if (generation != _readGeneration) return;
      if (error.status == 404 || error.status == 403) {
        _clearHeld();
        _emit();
      }
    } on PircException {
      // Offline, timed out or a server error: keep any fresh state and its
      // timer untouched. No failure is invented; the next hint, reconnect
      // or foreground return reads again.
    }
  }

  void _applySnapshot(ThreadReplies snapshot) {
    final next = <String, ThreadReply>{};
    for (final incoming in snapshot.replies) {
      if (incoming.threadId != threadId) continue;
      final old = _held[incoming.id];
      next[incoming.id] = old == null ? incoming : _mergeReply(old, incoming);
    }
    _held
      ..clear()
      ..addAll(next);
    if (snapshot.now > _gatewayNow) _gatewayNow = snapshot.now;
  }

  /// The same version can be read again after a renewal (`expiresAt` moves
  /// later, `messageIds` can grow): keep the later expiry and the longer
  /// message list. A phase change raises the version, so a lower version is
  /// always stale.
  ThreadReply _mergeReply(ThreadReply old, ThreadReply incoming) {
    if (incoming.version < old.version) return old;
    if (incoming.version > old.version) return incoming;
    if (old.phase != incoming.phase) {
      if (!old.phase.isOpen && incoming.phase.isOpen) return old;
      if (old.phase.isOpen && !incoming.phase.isOpen) return incoming;
    }
    final oldExpiry = old.expiresAt;
    final newExpiry = incoming.expiresAt;
    final expiresAt = oldExpiry == null
        ? newExpiry
        : newExpiry == null
        ? oldExpiry
        : newExpiry > oldExpiry
        ? newExpiry
        : oldExpiry;
    final messageIds = incoming.messageIds.length >= old.messageIds.length
        ? incoming.messageIds
        : old.messageIds;
    return ThreadReply(
      id: incoming.id,
      threadId: incoming.threadId,
      potId: incoming.potId,
      triggerMessageId: incoming.triggerMessageId ?? old.triggerMessageId,
      phase: incoming.phase,
      version: incoming.version,
      createdAt: incoming.createdAt,
      startedAt: incoming.startedAt ?? old.startedAt,
      expiresAt: expiresAt,
      settledAt: incoming.settledAt ?? old.settledAt,
      messageIds: messageIds,
      reason: incoming.reason ?? old.reason,
      // Each read says whether it still waits.
      waiting: incoming.waiting,
      checking: incoming.checking,
      joined: incoming.joined,
      busyElsewhere: incoming.busyElsewhere,
      asking: incoming.asking,
      notSent: incoming.notSent,
    );
  }

  void _applyServerReply(ThreadReply incoming, int? now) {
    if (incoming.threadId.isNotEmpty && incoming.threadId != threadId) return;
    final old = _held[incoming.id];
    _held[incoming.id] = old == null ? incoming : _mergeReply(old, incoming);
    if (now != null && now > _gatewayNow) _gatewayNow = now;
  }

  void _resolvePendingOnRead(int seq) {
    _pendingStops.removeWhere((id, pending) {
      final held = _held[id];
      if (held == null) return true;
      if (held.version > pending.baseVersion ||
          held.phase != pending.basePhase) {
        return true;
      }
      final after = pending.resolveAfterSeq;
      return after != null && seq > after;
    });
  }

  /// Visible replies: hidden until a fresh snapshot, lapsed open replies
  /// omitted while their record is kept (a same-version renewal can bring
  /// one back), and a stop waiting for its answer shows `stopping` for the
  /// round it named.
  List<ThreadReply> _visible() {
    if (!_fresh) return const [];
    final out = <ThreadReply>[];
    for (final reply in _held.values) {
      if (reply.phase.isOpen &&
          reply.expiresAt != null &&
          reply.expiresAt! <= _gatewayNow) {
        continue;
      }
      final pending = _pendingStops[reply.id];
      if (pending != null &&
          reply.phase.isOpen &&
          reply.version == pending.baseVersion &&
          reply.phase == pending.basePhase) {
        out.add(_asStopping(reply));
      } else {
        out.add(reply);
      }
    }
    return out;
  }

  ThreadReply _asStopping(ThreadReply reply) => ThreadReply(
    id: reply.id,
    threadId: reply.threadId,
    potId: reply.potId,
    triggerMessageId: reply.triggerMessageId,
    phase: ReplyPhase.stopping,
    version: reply.version,
    createdAt: reply.createdAt,
    startedAt: reply.startedAt,
    expiresAt: reply.expiresAt,
    settledAt: reply.settledAt,
    messageIds: reply.messageIds,
    reason: reply.reason,
  );

  void _emit({bool reschedule = false}) {
    if (!ref.mounted) return;
    state = _visible();
    if (reschedule) _rescheduleTimer();
  }

  void _rescheduleTimer() {
    _timer?.cancel();
    _timer = null;
    if (!_fresh) return;
    int? earliest;
    for (final reply in _held.values) {
      if (!reply.phase.isOpen) continue;
      final at = reply.expiresAt;
      if (at == null || at <= _gatewayNow) continue;
      if (earliest == null || at < earliest) earliest = at;
    }
    if (earliest == null) return;
    final deadline = earliest;
    final wait = deadline - _gatewayNow;
    _timer = Timer(Duration(milliseconds: wait), () {
      _timer = null;
      // The timer is the Gateway-clock expiry boundary of the earliest live
      // reply; clear it first, read the state, never show a failure.
      if (deadline > _gatewayNow) _gatewayNow = deadline;
      if (ref.mounted) state = _visible();
      _rescheduleTimer();
      unawaited(_refresh());
    });
  }

  /// Stops [reply] in this direct thread. A reply already settled, expired or
  /// `stopping`, or a stale version, sends nothing and only reads the state
  /// again. A request whose answer is lost is never replayed: the round stays
  /// locked as `stopping` until a read after the failure settles it.
  Future<void> stop(ThreadReply reply) async {
    final connection = _connection;
    if (connection == null || !_fresh || reply.threadId != threadId) return;
    if (_pendingStops.containsKey(reply.id)) return;
    final held = _held[reply.id];
    if (held == null) {
      unawaited(_refresh());
      return;
    }
    if (held.version != reply.version || held.phase != reply.phase) {
      unawaited(_refresh());
      return;
    }
    if (!held.phase.isOpen || held.phase == ReplyPhase.stopping) return;
    if (held.expiresAt != null && held.expiresAt! <= _gatewayNow) {
      _emit();
      unawaited(_refresh());
      return;
    }

    final pending = _PendingStop(held.version, held.phase);
    _pendingStops[reply.id] = pending;
    // Show stopping without moving the expiry timer.
    _emit();

    final epoch = _epoch;
    ReplyStop? answer;
    PircException? failure;
    try {
      answer = await ThreadsApi(
        connection.api,
      ).stopReply(threadId, reply.id, version: reply.version);
    } on PircException catch (error) {
      failure = error;
    }

    if (epoch != _epoch) return;

    if (answer != null) {
      _applyServerReply(answer.reply, answer.now);
      _removePending(reply.id, pending);
      _emit(reschedule: true);
      if (answer.result == ReplyStopResult.unknown) unawaited(_refresh());
      return;
    }

    final error = failure!;
    if (error is StaleReply) {
      final current = error.reply;
      if (current != null) _applyServerReply(current, null);
      _removePending(reply.id, pending);
      // No fresh Gateway time: leave the running expiry timer as it is.
      _emit();
      unawaited(_refresh());
      return;
    }
    if (error is ApiError && error.code == 'stop_unsupported') {
      _removePending(reply.id, pending);
      _emit();
      return;
    }
    if (error is ApiError && error.status == 404) {
      _removePending(reply.id, pending);
      _emit();
      unawaited(_refresh());
      return;
    }
    if (error is PairingRequired ||
        error is ClientUpgradeRequired ||
        error is AccountChanged) {
      _removePending(reply.id, pending);
      _emit();
      return;
    }
    // The response was lost (timeout, transport, server error) or the reply
    // changed meanwhile. Keep the round locked as stopping and only read the
    // state; never send the stop again automatically.
    pending.resolveAfterSeq = _readSeq;
    unawaited(_refresh());
  }

  void _removePending(String id, _PendingStop pending) {
    if (identical(_pendingStops[id], pending)) _pendingStops.remove(id);
  }
}

class _PendingStop {
  _PendingStop(this.baseVersion, this.basePhase);

  final int baseVersion;
  final ReplyPhase basePhase;
  int? resolveAfterSeq;
}
