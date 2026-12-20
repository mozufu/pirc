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

/// A read-only snapshot for one work card's session. It watches
/// `sessions_changed` (a run ends, asks for input, or the app reconnects) and
/// is auto-disposed when the card is no longer built.
///
/// Running cards do not watch this: their live status from `GET /api/sessions`
/// is already authoritative and avoids fetching the session's history while
/// it grows. Only a visible card whose run is no longer live reads this.
final workRunFactsProvider = FutureProvider.autoDispose
    .family<WorkRunFacts, String>((ref, sessionId) {
      watchHint(ref, 'sessions_changed');
      final api = requireApi(ref);
      return _readWorkRunFacts(api, sessionId);
    });

Future<WorkRunFacts> _readWorkRunFacts(ApiClient api, String sessionId) async {
  final raw = await api.get(
    '/api/sessions/${Uri.encodeComponent(sessionId)}/snapshot',
  );
  return WorkRunFacts.fromSnapshot(raw);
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
