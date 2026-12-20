import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../connection/data.dart';
import '../connection/hints.dart';

/// The terminal run statuses of `crates/pirc-gateway/src/dispatch.rs`
/// (`TERMINAL_RUNS`). A run that ended successfully only proves that the run
/// finished; it is not proof that the task or its tests succeeded.
const terminalRunStatuses = {'succeeded', 'failed', 'cancelled', 'interrupted'};

/// The open run statuses the node reports as live activity.
const openRunStatuses = {'queued', 'running', 'waiting_input', 'stopping'};

/// Authoritative facts of one work session's latest run, read from
/// `GET /api/sessions/{id}/snapshot`.
///
/// Only `run.id`, `run.status`, `run.failureReason` and pending interactions
/// are read. History is neither decoded into messages nor kept. The session is
/// never marked read and no live session stream or control lease is opened.
@immutable
class WorkRunFacts {
  const WorkRunFacts({
    this.runId,
    this.status,
    this.failureReason,
    this.hasPendingInteraction = false,
  });

  factory WorkRunFacts.fromSnapshot(Object? raw) {
    final root = raw is Map ? raw : const {};
    final run = root['run'] is Map ? root['run'] as Map : null;
    String? nonEmpty(Object? value) =>
        value is String && value.isNotEmpty ? value : null;
    final reason = nonEmpty(run?['failureReason'])?.trim();
    final interactions = root['interactions'];
    final pending =
        interactions is List &&
        interactions.any(
          (item) =>
              item is Map &&
              (item['status'] == null || item['status'] == 'pending'),
        );
    return WorkRunFacts(
      runId: nonEmpty(run?['id']),
      status: nonEmpty(run?['status']),
      failureReason: reason != null && reason.isNotEmpty ? reason : null,
      hasPendingInteraction: pending,
    );
  }

  /// The run's own ID; a different run of the same work is a new round.
  final String? runId;

  /// `queued`, `running`, `waiting_input`, `stopping`, or a terminal status
  /// from [terminalRunStatuses]. An unknown value is kept as sent and shown
  /// as unknown.
  final String? status;

  /// The real failure reason, when the backend supplied one.
  final String? failureReason;

  /// A question, approval or other interaction is waiting for the user.
  final bool hasPendingInteraction;

  bool get hasRun => status != null;
  bool get isTerminal => terminalRunStatuses.contains(status);
  bool get hasFailureReason =>
      failureReason != null && failureReason!.isNotEmpty;
}

/// The fields of one session that can change its run facts. A global
/// `sessions_changed` hint re-reads the session list, but only a change to
/// this session's stamp makes its work card re-read the snapshot.
typedef SessionRunStamp = (int updatedAt, String runStatus, String runnerState);

SessionRunStamp _sessionRunStamp(Session? session) => session == null
    ? (-1, '', '')
    : (session.updatedAt, session.runStatus ?? '', session.runnerState);

/// Counts hint-socket reconnects after the first connection. A reconnect
/// bumps every hint kind, so a plain hint revision cannot tell it apart from
/// an unrelated `sessions_changed`; this listener tracks the hint socket
/// state instead. A full connection reconnect also changes the API client
/// watched by [requireApi].
final _hintReconnectProvider = NotifierProvider<_HintReconnect, int>(
  _HintReconnect.new,
);

class _HintReconnect extends Notifier<int> {
  var _seenConnected = false;
  var _count = 0;

  @override
  int build() {
    // A provider first built while a previous connection's socket is
    // reconnecting still counts that next open as a reconnect. Only the very
    // first connection of the app (no hint revision yet) is not one.
    _seenConnected =
        ref.read(hintsProvider) == EventConnectionState.connected ||
        ref.read(hintRevisionsProvider).isNotEmpty;
    ref.listen(hintsProvider, (_, next) {
      if (next != EventConnectionState.connected) return;
      if (_seenConnected) {
        _count++;
        state = _count;
      } else {
        _seenConnected = true;
      }
    });
    return _count;
  }
}

/// A read-only snapshot for one work session, kept auto-disposed with the
/// visible card that watches it.
///
/// It re-reads only for this session: a change to its own `updatedAt`,
/// `runStatus` or `runnerState`, a connection change (the API client used by
/// [requireApi]), or a real hint-socket reconnect. An unrelated
/// `sessions_changed` hint re-reads the session list but leaves this
/// provider untouched. The explicit card action (`Check again`) invalidates
/// it directly.
///
/// Running cards do not watch this: their live status from `GET /api/sessions`
/// is already authoritative and avoids fetching the session's history while
/// it grows. Only a visible card whose run is no longer live reads this.
final workRunFactsProvider = FutureProvider.autoDispose
    .family<WorkRunFacts, String>((ref, sessionId) {
      ref.watch(
        sessionsProvider.select((sessions) {
          Session? target;
          for (final session in sessions.value ?? const <Session>[]) {
            if (session.id == sessionId) {
              target = session;
              break;
            }
          }
          return _sessionRunStamp(target);
        }),
      );
      ref.watch(_hintReconnectProvider);
      final api = requireApi(ref);
      return _readWorkRunFacts(api, sessionId);
    });

Future<WorkRunFacts> _readWorkRunFacts(ApiClient api, String sessionId) async {
  final raw = await api.get(
    '/api/sessions/${Uri.encodeComponent(sessionId)}/snapshot',
  );
  return WorkRunFacts.fromSnapshot(raw);
}

/// The run facts that are current for one card. Riverpod keeps the previous
/// value on an `AsyncError`; a failed refresh must become unknown with a
/// query entry, never keep presenting an earlier terminal outcome as current.
@immutable
class WorkRunLookup {
  const WorkRunLookup._(this.facts, this.loading);

  factory WorkRunLookup.of(
    AsyncValue<WorkRunFacts>? value, {
    required bool needed,
  }) {
    if (!needed) return const WorkRunLookup._(null, false);
    if (value == null) return const WorkRunLookup._(null, true);
    if (value.hasError) return const WorkRunLookup._(null, false);
    if (value.hasValue) return WorkRunLookup._(value.value, false);
    return WorkRunLookup._(null, value.isLoading);
  }

  final WorkRunFacts? facts;
  final bool loading;
}

/// The UX-07 states of a work card, derived only from real fields.
enum WorkCardPhase {
  /// Work or session facts are still loading, or a snapshot read is running.
  loading,
  queued,
  running,
  waiting,
  stopping,

  /// The run ended normally. Task success is not proven by a run status
  /// alone, so this is a neutral completion, never a success check.
  completed,
  failed,
  cancelled,
  unknown,
}

@immutable
class WorkCardState {
  const WorkCardState({
    required this.phase,
    this.runId,
    this.runStatus,
    this.failureReason,
  });

  final WorkCardPhase phase;
  final String? runId;
  final String? runStatus;
  final String? failureReason;

  bool get canQuery => phase == WorkCardPhase.unknown;
  bool get isOpen =>
      phase == WorkCardPhase.queued ||
      phase == WorkCardPhase.running ||
      phase == WorkCardPhase.waiting ||
      phase == WorkCardPhase.stopping;
}

/// Resolves one card's state. [liveStatus] is the session list's live
/// `runStatus` (open runs only). When it is absent and the run facts have
/// loaded, the snapshot's `run.status` decides; `settledAt` is never used.
WorkCardState resolveWorkCardState({
  required String? liveStatus,
  required WorkRunFacts? run,
  required bool waitingForRun,
  required bool loading,
}) {
  if (liveStatus != null && liveStatus.isNotEmpty) {
    final phase = switch (liveStatus) {
      'queued' => WorkCardPhase.queued,
      'running' => WorkCardPhase.running,
      'waiting_input' => WorkCardPhase.waiting,
      'stopping' => WorkCardPhase.stopping,
      _ => WorkCardPhase.unknown,
    };
    return WorkCardState(phase: phase, runStatus: liveStatus);
  }
  if (run != null) {
    if (run.hasPendingInteraction) {
      return WorkCardState(
        phase: WorkCardPhase.waiting,
        runId: run.runId,
        runStatus: run.status,
      );
    }
    final status = run.status;
    final phase = switch (status) {
      'queued' => WorkCardPhase.queued,
      'running' => WorkCardPhase.running,
      'waiting_input' => WorkCardPhase.waiting,
      'stopping' => WorkCardPhase.stopping,
      'succeeded' => WorkCardPhase.completed,
      'failed' => WorkCardPhase.failed,
      'cancelled' || 'interrupted' => WorkCardPhase.cancelled,
      _ => WorkCardPhase.unknown,
    };
    return WorkCardState(
      phase: phase,
      runId: run.runId,
      runStatus: status,
      failureReason: phase == WorkCardPhase.failed ? run.failureReason : null,
    );
  }
  if (waitingForRun || loading) {
    return const WorkCardState(phase: WorkCardPhase.loading);
  }
  return const WorkCardState(phase: WorkCardPhase.unknown);
}
