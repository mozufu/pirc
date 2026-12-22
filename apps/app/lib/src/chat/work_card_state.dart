import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/data.dart';
import '../connection/hints.dart';

/// The terminal run statuses of `crates/pirc-gateway/src/dispatch.rs`
/// (`TERMINAL_RUNS`). A run that ended successfully only proves that the run
/// finished; it is not proof that the task or its tests succeeded.
const terminalRunStatuses = {'succeeded', 'failed', 'cancelled', 'interrupted'};

/// The open run statuses the node reports as live activity.
const openRunStatuses = {'queued', 'running', 'waiting_input', 'stopping'};

/// Optional structured result details for a finished run, when explicit
/// proof or check counts are supplied. The current Gateway reports only run
/// status and `failureReason`, so [WorkRunFacts.fromSnapshot] leaves this
/// null and the card stays on the neutral "Run finished" state. Nothing is
/// parsed from an invented snapshot field and no count is fabricated.
@immutable
class WorkResultDetails {
  const WorkResultDetails({
    this.provenSuccess = false,
    this.passed,
    this.failed,
    this.skipped,
  }) : assert(passed == null || passed >= 0),
       assert(failed == null || failed >= 0),
       assert(skipped == null || skipped >= 0);

  /// True only with explicit evidence that the task succeeded. A `succeeded`
  /// run status alone never sets this.
  final bool provenSuccess;

  /// Actual check counts, or null when not reported.
  final int? passed;
  final int? failed;
  final int? skipped;

  bool get hasCounts => passed != null || failed != null || skipped != null;
  bool get hasFailures => (failed ?? 0) > 0;

  /// Explicit proof is not a success when a failure count contradicts it.
  bool get confirmedSuccess => provenSuccess && !hasFailures;
}

/// The result-facing outcome of a resolved card after optional structured
/// details are applied. A completed run without details stays [neutral].
enum WorkResultKind { neutral, confirmedSuccess, partial }

@immutable
class WorkCardResult {
  const WorkCardResult({required this.kind, this.details});

  final WorkResultKind kind;

  /// The supplied details, when any. Null for every current snapshot.
  final WorkResultDetails? details;

  bool get isConfirmedSuccess => kind == WorkResultKind.confirmedSuccess;
  bool get hasBreakdown => details?.hasCounts ?? false;
}

/// Resolves the optional result hook. Only a completed run can become a
/// confirmed success, and only when explicit details prove it. Current
/// `succeeded` run facts have no details and remain neutral.
WorkCardResult resolveWorkCardResult(WorkCardState state) {
  if (state.phase != WorkCardPhase.completed) {
    return const WorkCardResult(kind: WorkResultKind.neutral);
  }
  final verification = state.verification;
  if (verification != null) {
    return switch (verification.outcome) {
      CheckOutcome.verified => WorkCardResult(
        kind: WorkResultKind.confirmedSuccess,
        details: state.resultDetails,
      ),
      CheckOutcome.checksFailed => WorkCardResult(
        kind: WorkResultKind.partial,
        details: state.resultDetails,
      ),
      CheckOutcome.unverified ||
      CheckOutcome.checking ||
      CheckOutcome.unknown => WorkCardResult(
        kind: WorkResultKind.neutral,
        details: state.resultDetails,
      ),
    };
  }
  final details = state.resultDetails;
  if (details == null) {
    return const WorkCardResult(kind: WorkResultKind.neutral);
  }
  if (details.confirmedSuccess) {
    return WorkCardResult(
      kind: WorkResultKind.confirmedSuccess,
      details: details,
    );
  }
  if (details.hasCounts || details.hasFailures) {
    return WorkCardResult(kind: WorkResultKind.partial, details: details);
  }
  return const WorkCardResult(kind: WorkResultKind.neutral);
}

/// A cautious unknown round for a succeeded run whose verification cannot be
/// trusted for that run (for example a stale round from another run, or a
/// `verified` outcome without actual passed results). Never shows a pass.
CheckRound _unknownVerification(String runId) => CheckRound(
  id: '',
  runId: runId,
  seq: 0,
  outcome: CheckOutcome.unknown,
  reason: CheckReason.other,
);

/// A `verified` outcome is accepted only with at least one declared check and
/// one passed result (exit 0) per check, and no failed test counts.
bool _verifiedProof(CheckRound round) {
  if (round.checks.isEmpty) return false;
  if (round.results.length != round.checks.length) return false;
  if (!round.results.every((result) => result.passed)) return false;
  final counts = round.counts;
  return counts == null || counts.failed == 0;
}

/// Authoritative facts of one work session's latest run, read from
/// `GET /api/sessions/{id}/snapshot`.
///
/// Only `run.id`, `run.status`, `run.failureReason`, `run.verification`, and
/// pending interactions are read. History is neither decoded into messages nor
/// kept. The session is never marked read and no live session stream or
/// control lease is opened.
@immutable
class WorkRunFacts {
  const WorkRunFacts({
    this.runId,
    this.status,
    this.failureReason,
    this.hasPendingInteraction = false,
    this.resultDetails,
    this.verification,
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
    final runId = nonEmpty(run?['id']);
    final status = nonEmpty(run?['status']);
    CheckRound? verification;
    if (status == 'succeeded' && run?['verification'] is Map) {
      final parsed = CheckRound.fromJson(run!['verification']);
      final matchesRun = runId != null && parsed.runId == runId;
      if (!matchesRun ||
          (parsed.outcome == CheckOutcome.verified &&
              !_verifiedProof(parsed))) {
        verification = _unknownVerification(runId ?? '');
      } else {
        verification = parsed;
      }
    }
    return WorkRunFacts(
      runId: runId,
      status: status,
      failureReason: reason != null && reason.isNotEmpty ? reason : null,
      hasPendingInteraction: pending,
      verification: verification,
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

  /// Explicit structured result details from a future source; null for every
  /// current snapshot.
  final WorkResultDetails? resultDetails;

  /// The newest authoritative check round of this succeeded run
  /// (`run.verification`, P79), with no results or counts from any other run.
  /// Null for a run that did not succeed and for a succeeded run with no
  /// verification (the ordinary [CheckOutcome.unverified] state).
  final CheckRound? verification;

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
      ref.watch(
        hintRevisionsProvider.select(
          (revisions) => (
            revisions[HintRevisions.key(
                  'run_checks_changed',
                  sessionId: sessionId,
                )] ??
                0,
            revisions['run_checks_changed'] ?? 0,
          ),
        ),
      );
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
    // A refresh keeps the previous value in Riverpod, but an earlier round's
    // proof or counts must not stay on screen while the new snapshot loads.
    if (value.isLoading) return const WorkRunLookup._(null, true);
    if (value.hasValue) return WorkRunLookup._(value.value, false);
    return const WorkRunLookup._(null, false);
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
    this.resultDetails,
    this.verification,
  });

  final WorkCardPhase phase;
  final String? runId;
  final String? runStatus;
  final String? failureReason;

  /// Optional structured result details from explicit view data, or derived
  /// from the authoritative check round's real counts.
  final WorkResultDetails? resultDetails;

  /// The authoritative check round of a completed run, when the Gateway
  /// announces `features.runChecks`; null otherwise or when not applicable.
  final CheckRound? verification;

  bool get canQuery => phase == WorkCardPhase.unknown;

  /// Whether the run's newest check round can be checked again. Wiring the
  /// action is the work screen's responsibility; the card shows no action on
  /// its own.
  bool get canCheckAgain =>
      phase == WorkCardPhase.completed &&
      (verification?.outcome.canCheckAgain ?? false);

  bool get isOpen =>
      phase == WorkCardPhase.queued ||
      phase == WorkCardPhase.running ||
      phase == WorkCardPhase.waiting ||
      phase == WorkCardPhase.stopping;
}

WorkResultDetails? _resultDetailsForVerification(CheckRound round) {
  switch (round.outcome) {
    case CheckOutcome.verified:
      final counts = round.counts;
      if (counts == null) {
        return const WorkResultDetails(provenSuccess: true);
      }
      return WorkResultDetails(
        provenSuccess: true,
        passed: counts.passed,
        failed: counts.failed,
        skipped: counts.skipped > 0 ? counts.skipped : null,
      );
    case CheckOutcome.checksFailed:
      final counts = round.counts;
      if (counts == null) return null;
      return WorkResultDetails(
        passed: counts.passed,
        failed: counts.failed,
        skipped: counts.skipped > 0 ? counts.skipped : null,
      );
    case CheckOutcome.unverified:
    case CheckOutcome.checking:
    case CheckOutcome.unknown:
      return null;
  }
}

/// Resolves one card's state. [liveStatus] is the session list's live
/// `runStatus` (open runs only). When it is absent and the run facts have
/// loaded, the snapshot's `run.status` decides; `settledAt` is never used.
WorkCardState resolveWorkCardState({
  required String? liveStatus,
  required WorkRunFacts? run,
  required bool waitingForRun,
  required bool loading,
  bool runChecksSupported = true,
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
        verification: null,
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
    final verification = phase == WorkCardPhase.completed && runChecksSupported
        ? run.verification
        : null;
    return WorkCardState(
      phase: phase,
      runId: run.runId,
      runStatus: status,
      failureReason: phase == WorkCardPhase.failed ? run.failureReason : null,
      resultDetails: verification != null
          ? _resultDetailsForVerification(verification)
          : run.resultDetails,
      verification: verification,
    );
  }
  if (waitingForRun || loading) {
    return const WorkCardState(phase: WorkCardPhase.loading);
  }
  return const WorkCardState(phase: WorkCardPhase.unknown);
}

/// How the card renders its result line. [detailTone] is a token name so the
/// mapping stays pure and testable.
enum WorkCardDetailTone { secondary, primary, danger }

@immutable
class WorkCardDisplay {
  const WorkCardDisplay({
    required this.resultStatus,
    this.statusLabel,
    this.statusColor,
    this.detail,
    this.detailTone = WorkCardDetailTone.secondary,
    this.roundIdentity,
  });

  final ResultStatus resultStatus;
  final String? statusLabel;

  /// A semantic color token name, or null for the default text color.
  final String? statusColor;
  final String? detail;
  final WorkCardDetailTone detailTone;

  /// The check round this display belongs to, so a new round gets a fresh
  /// indicator identity while the same round keeps it for its close-to-check.
  final String? roundIdentity;
}

/// Stable identity of one check round within one run. The same round keeps
/// its identity when `checking` turns into `verified`; a new round (a new
/// `seq` or round ID) gets a new one. A host without checks has no round ID,
/// so it keeps its `host_unsupported` identity per run.
String? workVerificationRoundKey(CheckRound? round) {
  if (round == null) return null;
  final run = round.runId;
  if (round.id.isNotEmpty) return '$run:${round.id}';
  if (round.seq > 0) return '$run:${round.seq}';
  return '$run:${round.outcome.name}:${round.reason?.name ?? ''}';
}

String? _failingCheckNames(CheckRound round, AppLocalizations l10n) {
  final names = <String>[];
  for (final result in round.results) {
    if (result.passed) continue;
    final label = result.name.trim().isNotEmpty
        ? result.name.trim()
        : result.command.trim();
    if (label.isNotEmpty) names.add(label);
  }
  return names.isEmpty ? null : names.join(l10n.potListSeparator);
}

String? _checkReasonText(CheckReason? reason, AppLocalizations l10n) =>
    switch (reason) {
      CheckReason.hostUnsupported => l10n.chatChecksUnavailable,
      CheckReason.nodeOffline => l10n.chatChecksReasonNodeOffline,
      CheckReason.refused => l10n.chatChecksReasonRefused,
      CheckReason.notRun => l10n.chatChecksReasonNotRun,
      CheckReason.nodeLost => l10n.chatChecksReasonNodeLost,
      CheckReason.gatewayRestarted => l10n.chatChecksReasonGatewayRestarted,
      CheckReason.noAnswer => l10n.chatChecksReasonNoAnswer,
      CheckReason.superseded => l10n.chatChecksReasonSuperseded,
      CheckReason.stopped => l10n.chatChecksReasonStopped,
      CheckReason.other => l10n.chatChecksReasonOther,
      null => null,
    };

/// Formats supplied structured check counts in the current language, or
/// returns null when none are present. Never guesses missing counts.
String? formatWorkResultBreakdown(
  WorkResultDetails? details,
  AppLocalizations l10n,
) {
  if (details == null) return null;
  final parts = [
    if (details.passed != null) l10n.workResultPassed(details.passed!),
    if (details.failed != null) l10n.workResultFailed(details.failed!),
    if (details.skipped != null) l10n.workResultSkipped(details.skipped!),
  ];
  return parts.isEmpty ? null : parts.join(l10n.potListSeparator);
}

/// The full presentational mapping of a card's result. Current data stays on
/// [ResultStatus.partial] ("Run finished") with no detail; a confirmed
/// success uses [ResultStatus.completed] only when explicit details supply
/// proof and the supplied breakdown is shown beside it.
WorkCardDisplay resolveWorkCardDisplay(
  WorkCardState state,
  AppLocalizations l10n,
) {
  final result = resolveWorkCardResult(state);
  if (state.phase == WorkCardPhase.completed && state.verification != null) {
    final verification = state.verification!;
    final identity = workVerificationRoundKey(verification);
    final breakdown = formatWorkResultBreakdown(state.resultDetails, l10n);
    switch (verification.outcome) {
      case CheckOutcome.verified:
        return WorkCardDisplay(
          resultStatus: ResultStatus.completed,
          statusLabel: l10n.chatChecksVerified,
          statusColor: 'text.success',
          detail: breakdown,
          detailTone: WorkCardDetailTone.secondary,
          roundIdentity: identity,
        );
      case CheckOutcome.checksFailed:
        final failing = _failingCheckNames(verification, l10n);
        final failedCount = verification.counts?.failed ?? 0;
        final detail = breakdown != null && (failing == null || failedCount > 0)
            ? breakdown
            : failing ?? breakdown;
        return WorkCardDisplay(
          resultStatus: ResultStatus.partial,
          statusLabel: l10n.chatChecksFailed,
          statusColor: 'text.secondary',
          detail: detail,
          detailTone: WorkCardDetailTone.primary,
          roundIdentity: identity,
        );
      case CheckOutcome.checking:
        return WorkCardDisplay(
          resultStatus: ResultStatus.running,
          statusLabel: l10n.chatChecksChecking,
          roundIdentity: identity,
        );
      case CheckOutcome.unknown:
        return WorkCardDisplay(
          resultStatus: ResultStatus.unknown,
          statusLabel: l10n.chatChecksUnknown,
          statusColor: 'text.muted',
          detail: _checkReasonText(verification.reason, l10n),
          detailTone: WorkCardDetailTone.secondary,
          roundIdentity: identity,
        );
      case CheckOutcome.unverified:
        return WorkCardDisplay(
          resultStatus: ResultStatus.partial,
          statusLabel: l10n.cardWorkRunFinished,
          statusColor: 'text.secondary',
          detail: breakdown,
          detailTone: WorkCardDetailTone.primary,
          roundIdentity: identity,
        );
    }
  }
  final breakdown = state.phase == WorkCardPhase.completed
      ? formatWorkResultBreakdown(result.details, l10n)
      : null;
  final detail = state.phase == WorkCardPhase.failed
      ? state.failureReason
      : breakdown;
  final detailTone = state.phase == WorkCardPhase.failed
      ? WorkCardDetailTone.danger
      : result.isConfirmedSuccess
      ? WorkCardDetailTone.secondary
      : WorkCardDetailTone.primary;
  return switch (state.phase) {
    WorkCardPhase.loading => const WorkCardDisplay(
      resultStatus: ResultStatus.unknown,
    ),
    WorkCardPhase.queued => WorkCardDisplay(
      resultStatus: ResultStatus.unknown,
      statusLabel: l10n.stateQueued,
    ),
    WorkCardPhase.running => WorkCardDisplay(
      resultStatus: ResultStatus.running,
      statusLabel: l10n.stateRunning,
    ),
    WorkCardPhase.waiting => WorkCardDisplay(
      resultStatus: ResultStatus.needsInput,
      statusLabel: l10n.stateWaiting,
      statusColor: 'text.warning',
    ),
    WorkCardPhase.stopping => WorkCardDisplay(
      resultStatus: ResultStatus.stopping,
      statusLabel: l10n.stateStopping,
      statusColor: 'text.warning',
    ),
    WorkCardPhase.completed when result.isConfirmedSuccess => WorkCardDisplay(
      resultStatus: ResultStatus.completed,
      statusLabel: l10n.statusCompleted,
      statusColor: 'text.success',
      detail: detail,
      detailTone: detailTone,
    ),
    WorkCardPhase.completed => WorkCardDisplay(
      resultStatus: ResultStatus.partial,
      statusLabel: l10n.cardWorkRunFinished,
      statusColor: 'text.secondary',
      detail: detail,
      detailTone: detailTone,
    ),
    WorkCardPhase.failed => WorkCardDisplay(
      resultStatus: ResultStatus.failed,
      statusLabel: l10n.cardWorkRunFailed,
      statusColor: 'status.danger',
      detail: detail,
      detailTone: detailTone,
    ),
    WorkCardPhase.cancelled => WorkCardDisplay(
      resultStatus: ResultStatus.cancelled,
      statusLabel: state.runStatus == 'interrupted'
          ? l10n.jobInterrupted
          : l10n.statusStopped,
      statusColor: 'text.muted',
    ),
    WorkCardPhase.unknown => WorkCardDisplay(
      resultStatus: ResultStatus.unknown,
      statusLabel: l10n.cardWorkResultUnknown,
      statusColor: 'text.muted',
    ),
  };
}
