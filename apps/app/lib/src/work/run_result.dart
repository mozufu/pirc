import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../agent_words.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import 'check_proof.dart';
import 'session_controller.dart';

/// Live run states already represented by the Work conversation's controls
/// and question cards. A result row appears once a run ends.
const _liveRunStatuses = {'queued', 'running', 'waiting_input', 'stopping'};

/// Whether [status] is an ended run result shown in the Work conversation's
/// footer. Active runs keep the existing hierarchy.
bool showsWorkRunResultStatus(String? status) =>
    status != null && !_liveRunStatuses.contains(status);

/// Whether the latest run has an ended result to show in the Work
/// conversation's footer.
bool showsWorkRunResult(RunState? run) => showsWorkRunResultStatus(run?.status);

/// The kind of ended run result, resolved only from real snapshot facts.
enum WorkRunResultKind {
  verified,
  checksFailed,
  unverified,
  checking,
  checksUnknown,
  failed,
  cancelled,
  interrupted,
  unknown,
}

/// How one ended run result is presented. Verification exists only for a
/// succeeded run on a Gateway that supports `features.runChecks`; a run that
/// did not succeed is not applicable, and an unsupported Gateway keeps the
/// neutral "run finished" state.
@immutable
class WorkRunResultPlan {
  const WorkRunResultPlan({
    required this.kind,
    required this.indicator,
    this.outcome,
    this.round,
    this.canCheckAgain = false,
    this.showDetails = false,
  });

  final WorkRunResultKind kind;
  final ResultStatus indicator;
  final CheckOutcome? outcome;
  final CheckRound? round;
  final bool canCheckAgain;
  final bool showDetails;
}

WorkRunResultPlan resolveWorkRunResultPlan(
  RunState run, {
  required bool supportsRunChecks,
  CheckRound? verification,
}) {
  if (run.status == 'succeeded') {
    if (!supportsRunChecks) {
      return const WorkRunResultPlan(
        kind: WorkRunResultKind.unverified,
        indicator: ResultStatus.partial,
      );
    }
    final round = verification;
    final outcome = round?.outcome ?? CheckOutcome.unverified;
    final hasResults = round != null && round.results.isNotEmpty;
    return switch (outcome) {
      CheckOutcome.verified => WorkRunResultPlan(
        kind: WorkRunResultKind.verified,
        indicator: ResultStatus.completed,
        outcome: outcome,
        round: round,
        showDetails: hasResults,
      ),
      CheckOutcome.checksFailed => WorkRunResultPlan(
        kind: WorkRunResultKind.checksFailed,
        indicator: ResultStatus.partial,
        outcome: outcome,
        round: round,
        canCheckAgain: true,
        showDetails: hasResults,
      ),
      CheckOutcome.checking => WorkRunResultPlan(
        kind: WorkRunResultKind.checking,
        indicator: ResultStatus.running,
        outcome: outcome,
        round: round,
        showDetails: hasResults,
      ),
      // With a reason, checks ran and prove nothing: they can be run again.
      CheckOutcome.unverified => WorkRunResultPlan(
        kind: WorkRunResultKind.unverified,
        indicator: ResultStatus.partial,
        outcome: outcome,
        round: round,
        canCheckAgain: round?.reason != null,
        showDetails: hasResults,
      ),
      CheckOutcome.unknown => WorkRunResultPlan(
        kind: WorkRunResultKind.checksUnknown,
        indicator: ResultStatus.unknown,
        outcome: outcome,
        round: round,
        canCheckAgain: true,
        showDetails: hasResults,
      ),
    };
  }
  return switch (run.status) {
    'failed' => const WorkRunResultPlan(
      kind: WorkRunResultKind.failed,
      indicator: ResultStatus.failed,
    ),
    'cancelled' => const WorkRunResultPlan(
      kind: WorkRunResultKind.cancelled,
      indicator: ResultStatus.cancelled,
    ),
    'interrupted' => const WorkRunResultPlan(
      kind: WorkRunResultKind.interrupted,
      indicator: ResultStatus.cancelled,
    ),
    _ => const WorkRunResultPlan(
      kind: WorkRunResultKind.unknown,
      indicator: ResultStatus.unknown,
    ),
  };
}

/// The localized line for why a round's outcome is unknown. A code this
/// client does not know stays unknown instead of being guessed.
String? runCheckReasonLabel(AppLocalizations l10n, CheckReason? reason) =>
    switch (reason) {
      null => null,
      CheckReason.nodeOffline => l10n.runChecksReasonNodeOffline,
      CheckReason.hostUnsupported => l10n.runChecksUnavailableOnHost,
      CheckReason.refused => l10n.runChecksReasonRefused,
      CheckReason.notRun => l10n.runChecksReasonNotRun,
      CheckReason.nodeLost => l10n.runChecksReasonNodeLost,
      CheckReason.gatewayRestarted => l10n.runChecksReasonGatewayRestarted,
      CheckReason.noAnswer => l10n.runChecksReasonNoAnswer,
      CheckReason.superseded => l10n.runChecksReasonSuperseded,
      CheckReason.stopped => l10n.runChecksReasonStopped,
      CheckReason.workspaceChanged => l10n.runChecksReasonWorkspaceChanged,
      CheckReason.notChecked => l10n.runChecksReasonNotChecked,
      CheckReason.other => l10n.runChecksReasonOther,
    };

/// Formats only the counts the node supplied for a whole runner summary or a
/// whole round. Zero failure/skip counts are left out; a missing count is
/// never inferred.
String formatRunChecksCounts(AppLocalizations l10n, TestCounts counts) {
  final parts = <String>[];
  if (counts.passed > 0 || (counts.failed == 0 && counts.skipped == 0)) {
    parts.add(l10n.runChecksPassed(counts.passed));
  }
  if (counts.failed > 0) {
    parts.add(l10n.runChecksCountFailed(counts.failed));
  }
  if (counts.skipped > 0) {
    parts.add(l10n.runChecksSkipped(counts.skipped));
  }
  return parts.join(l10n.potListSeparator);
}

/// Formats a check's duration without inventing time for a missing value.
String formatRunChecksDuration(AppLocalizations l10n, int milliseconds) {
  final ms = milliseconds < 0 ? 0 : milliseconds;
  if (ms < 60 * 1000) {
    final seconds = ms / 1000;
    final text = seconds < 10
        ? seconds.toStringAsFixed(1)
        : seconds.round().toString();
    return l10n.runChecksDurationSeconds(text);
  }
  final totalMinutes = ms ~/ (60 * 1000);
  if (totalMinutes < 60) {
    final seconds = (ms % (60 * 1000)) ~/ 1000;
    return l10n.runChecksDurationMinutes(totalMinutes, seconds);
  }
  return l10n.runChecksDurationHours(totalMinutes ~/ 60, totalMinutes % 60);
}

String _resultLabel(AppLocalizations l10n, CheckResult result) {
  if (result.passed) return l10n.runChecksCheckPassed;
  return switch (result.state) {
    CheckState.failed => l10n.runChecksCheckFailed,
    CheckState.timedOut => l10n.runChecksCheckTimedOut,
    _ => l10n.runChecksCheckError,
  };
}

@immutable
class WorkRunResultIdentity {
  const WorkRunResultIdentity({required this.sessionId, required this.runId});

  final String sessionId;
  final String runId;

  @override
  bool operator ==(Object other) =>
      other is WorkRunResultIdentity &&
      other.sessionId == sessionId &&
      other.runId == runId;

  @override
  int get hashCode => Object.hash(sessionId, runId);
}

/// Why an explicit check again did not leave the result in a normal round
/// state. [unknown] is a lost write reply: only a read can resolve it.
enum WorkRunResultFailureKind {
  noChecks,
  runChanged,
  unavailable,
  running,
  failed,
  unknown,
}

@immutable
class WorkRunResultFailure {
  const WorkRunResultFailure({
    required this.kind,
    required this.resultIdentity,
    this.message,
    this.requestId,
  });

  final WorkRunResultFailureKind kind;
  final String? requestId;

  /// The session/run/round identity that was displayed when this failure
  /// happened. A different round does not inherit the old failure.
  final String resultIdentity;
  final String? message;
}

@immutable
class WorkRunResultState {
  const WorkRunResultState({
    this.checkAgainBusy = false,
    this.checkStatusBusy = false,
    this.failure,
    this.optimisticRound,
  });

  final bool checkAgainBusy;
  final bool checkStatusBusy;
  final WorkRunResultFailure? failure;
  final CheckRound? optimisticRound;

  WorkRunResultState copyWith({
    bool? checkAgainBusy,
    bool? checkStatusBusy,
    WorkRunResultFailure? failure,
    bool clearFailure = false,
    CheckRound? optimisticRound,
    bool clearOptimistic = false,
  }) => WorkRunResultState(
    checkAgainBusy: checkAgainBusy ?? this.checkAgainBusy,
    checkStatusBusy: checkStatusBusy ?? this.checkStatusBusy,
    failure: clearFailure ? null : failure ?? this.failure,
    optimisticRound: clearOptimistic
        ? null
        : optimisticRound ?? this.optimisticRound,
  );
}

CheckRound? _detailsRoundFor(CheckRounds rounds, String runId, String roundId) {
  if (runId.isEmpty || roundId.isEmpty) return null;
  final header = rounds.runId;
  if (header != null && header != runId) return null;
  for (final round in rounds.rounds) {
    if (round.id == roundId && round.runId == runId) return round;
  }
  return null;
}

CheckRound? _newestRoundForRun(CheckRounds rounds, String runId) {
  if (runId.isEmpty) return null;
  final header = rounds.runId;
  if (header != null && header != runId) return null;
  final newest = rounds.newest;
  if (newest == null || newest.runId != runId) return null;
  return newest;
}

/// The Work result's check actions, kept above the lazy timeline footer so
/// scrolling the footer away and back cannot forget an in-flight check again
/// or a lost write reply. The provider is keyed by session and run identity.
final workRunResultControllerProvider = NotifierProvider.autoDispose
    .family<WorkRunResultController, WorkRunResultState, WorkRunResultIdentity>(
      WorkRunResultController.new,
    );

class WorkRunResultController extends Notifier<WorkRunResultState> {
  WorkRunResultController(this.identity);

  final WorkRunResultIdentity identity;

  @override
  WorkRunResultState build() => const WorkRunResultState();

  RunState? _currentRun() {
    if (!ref.mounted) return null;
    return ref.read(sessionControllerProvider(identity.sessionId)).state?.run;
  }

  void _reloadSession() {
    if (!ref.mounted) return;
    unawaited(
      ref.read(sessionControllerProvider(identity.sessionId).notifier).reload(),
    );
  }

  Future<void> checkAgain({
    required String runId,
    required String resultIdentity,
  }) async {
    if (!ref.mounted ||
        identity.runId != runId ||
        runId.isEmpty ||
        state.checkAgainBusy ||
        state.checkStatusBusy) {
      return;
    }
    final supports =
        ref
            .read(connectionProvider)
            .connection
            ?.capabilities
            .supportsRunChecks ??
        false;
    final online =
        ref.read(appConnectionStateProvider) == AppConnectionState.online;
    final current = _currentRun();
    if (!supports ||
        !online ||
        current?.id != runId ||
        current?.status != 'succeeded') {
      return;
    }
    final api = ref.read(apiProvider);
    if (api == null) return;
    state = state.copyWith(checkAgainBusy: true, clearFailure: true);
    try {
      final round = await RunChecksApi(
        api,
      ).checkAgain(identity.sessionId, runId: runId);
      if (!ref.mounted) return;
      final after = _currentRun();
      if (after?.id != runId || after?.status != 'succeeded') {
        state = state.copyWith(checkAgainBusy: false);
        return;
      }
      if (round.runId != runId) {
        state = state.copyWith(
          checkAgainBusy: false,
          failure: WorkRunResultFailure(
            kind: WorkRunResultFailureKind.runChanged,
            resultIdentity: resultIdentity,
          ),
        );
        _reloadSession();
        return;
      }
      state = state.copyWith(
        checkAgainBusy: false,
        optimisticRound: round,
        clearFailure: true,
      );
      _reloadSession();
    } on ApiError catch (error) {
      if (!ref.mounted) return;
      ref.read(connectionProvider.notifier).report(error);
      if (!ref.mounted) return;
      final kind = switch (error.code) {
        'no_checks_configured' => WorkRunResultFailureKind.noChecks,
        'run_not_succeeded' => WorkRunResultFailureKind.runChanged,
        'checks_unavailable' => WorkRunResultFailureKind.unavailable,
        'checks_running' => WorkRunResultFailureKind.running,
        _ => WorkRunResultFailureKind.failed,
      };
      state = state.copyWith(
        checkAgainBusy: false,
        failure: WorkRunResultFailure(
          kind: kind,
          resultIdentity: resultIdentity,
          message: error.message.isNotEmpty ? error.message : error.code,
          requestId: shownRequestId(error),
        ),
      );
      if (kind == WorkRunResultFailureKind.runChanged ||
          kind == WorkRunResultFailureKind.running) {
        // Only read the current state again; never resend the request.
        _reloadSession();
      }
    } on PircException catch (error) {
      if (!ref.mounted) return;
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!ref.mounted) return;
      if (routed) {
        state = state.copyWith(checkAgainBusy: false, clearFailure: true);
      } else if (error is TransportException) {
        state = state.copyWith(
          checkAgainBusy: false,
          failure: WorkRunResultFailure(
            kind: WorkRunResultFailureKind.unknown,
            resultIdentity: resultIdentity,
            requestId: shownRequestId(error),
          ),
        );
      } else {
        state = state.copyWith(
          checkAgainBusy: false,
          failure: WorkRunResultFailure(
            kind: WorkRunResultFailureKind.failed,
            resultIdentity: resultIdentity,
            message: error.message,
            requestId: shownRequestId(error),
          ),
        );
      }
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        checkAgainBusy: false,
        failure: WorkRunResultFailure(
          kind: WorkRunResultFailureKind.failed,
          resultIdentity: resultIdentity,
          message: '$error',
        ),
      );
    }
  }

  /// After a check-again request whose outcome is unknown, read only the
  /// current state: the rounds of the same run. It never sends the check-again
  /// request again. An empty or mismatched read leaves the unknown state and
  /// its read-only notice untouched; a matching round resolves it.
  Future<void> checkStatus({
    required String runId,
    required String resultIdentity,
  }) async {
    if (!ref.mounted ||
        identity.runId != runId ||
        runId.isEmpty ||
        state.checkStatusBusy ||
        state.checkAgainBusy) {
      return;
    }
    final failure = state.failure;
    if (failure == null ||
        failure.kind != WorkRunResultFailureKind.unknown ||
        failure.resultIdentity != resultIdentity) {
      return;
    }
    final online =
        ref.read(appConnectionStateProvider) == AppConnectionState.online;
    final api = ref.read(apiProvider);
    if (!online || api == null) return;
    state = state.copyWith(checkStatusBusy: true);
    CheckRounds? rounds;
    try {
      rounds = await RunChecksApi(api).rounds(identity.sessionId, runId: runId);
    } on PircException catch (error) {
      if (ref.mounted) ref.read(connectionProvider.notifier).report(error);
    } on Object {
      // Leave the unknown notice in place until a matching read succeeds.
    }
    if (!ref.mounted) return;
    final current = _currentRun();
    final stillSame = current?.id == runId && current?.status == 'succeeded';
    final newest = rounds == null ? null : _newestRoundForRun(rounds, runId);
    final matched = newest == null
        ? null
        : authoritativeCheckVerification(
            runId: runId,
            runStatus: 'succeeded',
            verification: newest,
          );
    if (matched != null && stillSame) {
      state = state.copyWith(
        checkStatusBusy: false,
        clearFailure: true,
        optimisticRound: newest,
      );
    } else {
      state = state.copyWith(checkStatusBusy: false);
    }
    _reloadSession();
  }
}

/// A succeeded run's verification result on the Work page, with the shared
/// [ResultIndicator], reliable totals only, explicit check again guarded by
/// the displayed run ID and check details with error output tails read from
/// the rounds route.
///
/// The widget reads the open session's controller state: the snapshot's run,
/// status and verification, refreshed by the session's events. It never
/// opens another stream or starts an agent run. Each session, run and round
/// gets its own indicator identity. Check actions live in
/// [workRunResultControllerProvider], which the Work conversation keeps alive
/// above the lazy timeline row.
class WorkRunResult extends ConsumerStatefulWidget {
  const WorkRunResult({super.key, required this.sessionId});

  final String sessionId;

  @override
  ConsumerState<WorkRunResult> createState() => _WorkRunResultState();
}

class _WorkRunResultState extends ConsumerState<WorkRunResult> {
  String? _identity;
  String? _detailsKey;
  bool _detailsOpen = false;
  CheckOutcome? _lastOutcome;

  CheckRounds? _details;
  String? _detailsLoadedFor;
  String? _detailsLoadingFor;
  String? _detailsFailedFor;
  String? _detailsRequestId;
  String? _detailsStaleFor;
  int _detailsToken = 0;

  @override
  void didUpdateWidget(covariant WorkRunResult oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionId != widget.sessionId) {
      _clearState();
    }
  }

  void _clearState() {
    _identity = null;
    _detailsKey = null;
    _detailsOpen = false;
    _lastOutcome = null;
    _details = null;
    _detailsLoadedFor = null;
    _detailsLoadingFor = null;
    _detailsFailedFor = null;
    _detailsStaleFor = null;
    _detailsToken++;
  }

  void _resetForIdentity(String identity, CheckOutcome? outcome) {
    _identity = identity;
    _lastOutcome = outcome;
    _detailsOpen = outcome == CheckOutcome.checksFailed;
    _detailsKey = null;
    _details = null;
    _detailsLoadedFor = null;
    _detailsLoadingFor = null;
    _detailsFailedFor = null;
    _detailsStaleFor = null;
    _detailsToken++;
  }

  void _syncIdentity(String identity, CheckOutcome? outcome) {
    if (_identity != identity) {
      _resetForIdentity(identity, outcome);
      return;
    }
    if (_lastOutcome != outcome) {
      _lastOutcome = outcome;
      if (outcome == CheckOutcome.checksFailed) _detailsOpen = true;
    }
  }

  void _syncDetailsKey(String? key) {
    if (_detailsKey == key) return;
    _detailsKey = key;
    _details = null;
    _detailsLoadedFor = null;
    _detailsLoadingFor = null;
    _detailsFailedFor = null;
    _detailsStaleFor = null;
    _detailsToken++;
  }

  void _scheduleDetailsLoad(String key, String runId, String roundId) {
    if (_detailsLoadedFor == key ||
        _detailsFailedFor == key ||
        _detailsStaleFor == key ||
        _detailsLoadingFor == key) {
      return;
    }
    final online =
        ref.read(appConnectionStateProvider) == AppConnectionState.online;
    if (!online) return;
    _detailsLoadingFor = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_detailsLoadingFor != key) return;
      unawaited(_loadDetails(key, runId, roundId));
    });
  }

  Future<void> _loadDetails(String key, String runId, String roundId) async {
    if (!mounted || _detailsLoadingFor != key) return;
    final online =
        ref.read(appConnectionStateProvider) == AppConnectionState.online;
    final api = ref.read(apiProvider);
    if (!online || api == null) {
      if (mounted && _detailsLoadingFor == key) {
        setState(() => _detailsLoadingFor = null);
      }
      return;
    }
    final token = _detailsToken;
    try {
      final rounds = await RunChecksApi(
        api,
      ).rounds(widget.sessionId, runId: runId);
      if (!mounted || token != _detailsToken || _detailsLoadingFor != key) {
        return;
      }
      final matched = _detailsRoundFor(rounds, runId, roundId);
      setState(() {
        _detailsLoadingFor = null;
        if (matched == null) {
          _details = null;
          _detailsLoadedFor = null;
          _detailsStaleFor = key;
          _detailsFailedFor = null;
        } else {
          _details = rounds;
          _detailsLoadedFor = key;
          _detailsStaleFor = null;
          _detailsFailedFor = null;
        }
      });
    } on PircException catch (error) {
      if (!mounted || token != _detailsToken || _detailsLoadingFor != key) {
        return;
      }
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted || token != _detailsToken) return;
      final offlineNow =
          ref.read(appConnectionStateProvider) != AppConnectionState.online;
      setState(() {
        _detailsLoadingFor = null;
        if (routed || offlineNow) {
          // A fatal route replaces the screen; an offline read leaves no
          // stale failure and is tried again once connected.
          _detailsFailedFor = null;
          _detailsStaleFor = null;
        } else if (error is ApiError && error.status == 404) {
          _detailsStaleFor = key;
          _detailsFailedFor = null;
        } else {
          _detailsFailedFor = key;
          _detailsRequestId = shownRequestId(error);
          _detailsStaleFor = null;
        }
      });
    } on Object {
      if (!mounted || token != _detailsToken || _detailsLoadingFor != key) {
        return;
      }
      final offlineNow =
          ref.read(appConnectionStateProvider) != AppConnectionState.online;
      setState(() {
        _detailsLoadingFor = null;
        if (!offlineNow) {
          _detailsFailedFor = key;
          _detailsRequestId = null;
        }
      });
    }
  }

  void _retryDetails() {
    setState(() {
      _details = null;
      _detailsLoadedFor = null;
      _detailsLoadingFor = null;
      _detailsFailedFor = null;
      _detailsStaleFor = null;
      _detailsToken++;
    });
  }

  String _label(AppLocalizations l10n, WorkRunResultPlan plan) =>
      switch (plan.kind) {
        WorkRunResultKind.verified => l10n.runChecksVerified,
        WorkRunResultKind.checksFailed => l10n.runChecksFailed,
        WorkRunResultKind.unverified => l10n.runChecksUnverified,
        WorkRunResultKind.checking => l10n.runChecksChecking,
        WorkRunResultKind.checksUnknown =>
          plan.round?.reason == CheckReason.hostUnsupported
              ? l10n.runChecksUnavailableOnHost
              : l10n.runChecksUnknown,
        WorkRunResultKind.failed => l10n.cardWorkRunFailed,
        WorkRunResultKind.cancelled => l10n.statusStopped,
        WorkRunResultKind.interrupted => l10n.jobInterrupted,
        WorkRunResultKind.unknown => l10n.cardWorkResultUnknown,
      };

  String? _detail(AppLocalizations l10n, WorkRunResultPlan plan, RunState run) {
    switch (plan.kind) {
      case WorkRunResultKind.failed:
        final reason = run.failureReason?.trim();
        return reason == null || reason.isEmpty
            ? null
            : agentNotice(l10n, reason);
      case WorkRunResultKind.checksUnknown:
        final reason = plan.round?.reason;
        if (reason == null || reason == CheckReason.hostUnsupported) {
          return null;
        }
        return runCheckReasonLabel(l10n, reason);
      case WorkRunResultKind.unverified:
        return runCheckReasonLabel(l10n, plan.round?.reason);
      case WorkRunResultKind.verified:
      case WorkRunResultKind.checksFailed:
      case WorkRunResultKind.checking:
      case WorkRunResultKind.cancelled:
      case WorkRunResultKind.interrupted:
      case WorkRunResultKind.unknown:
        return null;
    }
  }

  String? _breakdown(WorkRunResultPlan plan, AppLocalizations l10n) {
    if (plan.kind != WorkRunResultKind.verified &&
        plan.kind != WorkRunResultKind.checksFailed) {
      return null;
    }
    final counts = plan.round?.counts;
    return counts == null ? null : formatRunChecksCounts(l10n, counts);
  }

  String _failureText(AppLocalizations l10n, WorkRunResultFailure failure) =>
      switch (failure.kind) {
        WorkRunResultFailureKind.noChecks => l10n.runChecksRefusedNoChecks,
        WorkRunResultFailureKind.runChanged => l10n.runChecksRefusedRunChanged,
        WorkRunResultFailureKind.unavailable =>
          l10n.runChecksRefusedUnavailable,
        WorkRunResultFailureKind.running => l10n.runChecksRefusedRunning,
        WorkRunResultFailureKind.unknown => l10n.runChecksActionUnknown,
        WorkRunResultFailureKind.failed => l10n.runChecksCheckAgainFailed(
          failure.message == null || failure.message!.isEmpty
              ? ''
              : failure.message!,
        ),
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final run = ref.watch(
      sessionControllerProvider(
        widget.sessionId,
      ).select((view) => view.state?.run),
    );
    if (run == null || !showsWorkRunResult(run)) {
      if (_identity != null) _clearState();
      return const SizedBox.shrink();
    }

    final supports = ref.watch(
      connectionProvider.select(
        (status) => status.connection?.capabilities.supportsRunChecks ?? false,
      ),
    );
    final online =
        ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    final runId = run.id ?? '';
    final scope = WorkRunResultIdentity(
      sessionId: widget.sessionId,
      runId: runId,
    );
    final checkState = ref.watch(workRunResultControllerProvider(scope));

    CheckRound? verification;
    if (supports) {
      final rawSnapshot = run.verification;
      final snapshot = authoritativeCheckVerification(
        runId: run.id,
        runStatus: run.status,
        verification: rawSnapshot,
      );
      final rawOptimistic = checkState.optimisticRound;
      final optimistic = rawOptimistic == null
          ? null
          : authoritativeCheckVerification(
              runId: run.id,
              runStatus: run.status,
              verification: rawOptimistic,
            );
      final snapshotMatchesRun =
          rawSnapshot != null &&
          run.id != null &&
          run.id!.isNotEmpty &&
          rawSnapshot.runId == run.id;
      final optimisticMatchesRun =
          rawOptimistic != null &&
          run.id != null &&
          run.id!.isNotEmpty &&
          rawOptimistic.runId == run.id;
      if (optimistic != null &&
          optimisticMatchesRun &&
          (!snapshotMatchesRun || rawOptimistic.seq > rawSnapshot.seq)) {
        verification = optimistic;
      } else {
        verification = snapshot ?? (optimisticMatchesRun ? optimistic : null);
      }
    }
    final plan = resolveWorkRunResultPlan(
      run,
      supportsRunChecks: supports,
      verification: verification,
    );
    final round = plan.round;
    final roundIdentity = round == null
        ? 'none'
        : round.id.isNotEmpty
        ? round.id
        : 'seq-${round.seq}-${round.outcome.name}-${round.reason?.name ?? ''}';
    final identity = '${widget.sessionId}|$runId|$roundIdentity';
    _syncIdentity(identity, plan.outcome);

    final detailsUsable =
        plan.showDetails &&
        round != null &&
        round.id.isNotEmpty &&
        runId.isNotEmpty;
    final detailsKey = detailsUsable
        ? '${widget.sessionId}|$runId|${round.id}|${round.seq}|'
              '${round.outcome.name}|${round.finishedAt ?? ''}|'
              '${round.results.length}'
        : null;
    _syncDetailsKey(detailsKey);
    if (detailsUsable &&
        detailsKey != null &&
        _detailsOpen &&
        _detailsLoadedFor != detailsKey &&
        _detailsFailedFor != detailsKey &&
        _detailsStaleFor != detailsKey) {
      _scheduleDetailsLoad(detailsKey, runId, round.id);
    }

    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final elevation = Theme.of(context).extension<PircElevationTokens>();
    final label = _label(l10n, plan);
    final breakdown = _breakdown(plan, l10n);
    final detail = _detail(l10n, plan, run);
    final labelColor = switch (plan.kind) {
      WorkRunResultKind.verified => colors['text.success'],
      WorkRunResultKind.failed => colors['status.danger'],
      WorkRunResultKind.cancelled ||
      WorkRunResultKind.interrupted => colors['text.muted'],
      WorkRunResultKind.unverified ||
      WorkRunResultKind.checksUnknown => colors['text.secondary'],
      _ => colors['text.primary'],
    };
    final indicatorKey = ValueKey(
      'work-run-result-indicator-${widget.sessionId}-$runId-$roundIdentity',
    );
    final detailsOpen = detailsUsable && _detailsOpen;
    final actionVisible =
        supports &&
        plan.canCheckAgain &&
        run.status == 'succeeded' &&
        runId.isNotEmpty;
    final actionBusy = checkState.checkAgainBusy || checkState.checkStatusBusy;
    final failure = checkState.failure?.resultIdentity == identity
        ? checkState.failure
        : null;
    final failureUnknown = failure?.kind == WorkRunResultFailureKind.unknown;
    final actionEnabled =
        actionVisible && online && !actionBusy && !failureUnknown;
    final failureText = failure == null ? null : _failureText(l10n, failure);
    final failureRequestId = failure?.requestId;

    Widget? detailsBody;
    if (detailsOpen) {
      final currentRound = round;
      final key = detailsKey!;
      final loaded = _detailsLoadedFor == key ? _details : null;
      final detailsRound = loaded == null
          ? null
          : _detailsRoundFor(loaded, runId, currentRound.id);
      final results = detailsRound?.results ?? currentRound.results;
      final loading = _detailsLoadingFor == key && detailsRound == null;
      final failed = _detailsFailedFor == key;
      final stale = _detailsStaleFor == key;
      detailsBody = _RunChecksDetails(
        sessionId: widget.sessionId,
        results: results,
        loading: loading,
        online: online,
        failed: failed,
        requestId: _detailsRequestId,
        stale: stale,
        onRetry: _retryDetails,
      );
    }

    return Container(
      key: ValueKey('work-run-result-${widget.sessionId}'),
      padding: const EdgeInsets.all(PircSpacing.stackLg),
      decoration: BoxDecoration(
        color: colors['surface.layer'],
        borderRadius: BorderRadius.circular(PircRadius.lg),
        boxShadow: elevation?.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: PircSize.iconRow + 4,
                height: PircSize.iconRow + 4,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: ResultIndicator(
                      key: indicatorKey,
                      status: plan.indicator,
                      size: ProgressRingSize.standard,
                      semanticLabel: label,
                      liveRegion: true,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: PircSpacing.stackMd),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: PircSpacing.stackXs,
                  children: [
                    ExcludeSemantics(
                      child: Text(
                        label,
                        key: ValueKey(
                          'work-run-result-label-${widget.sessionId}',
                        ),
                        style: text.titleMedium?.copyWith(color: labelColor),
                      ),
                    ),
                    if (breakdown != null)
                      Text(
                        breakdown,
                        key: ValueKey(
                          'work-run-result-counts-${widget.sessionId}',
                        ),
                        style: PircType.titleList.style(
                          color: colors['text.primary'],
                        ),
                      ),
                    if (detail != null)
                      Text(
                        detail,
                        key: ValueKey(
                          'work-run-result-detail-${widget.sessionId}',
                        ),
                        style: text.bodySmall?.copyWith(
                          color: plan.kind == WorkRunResultKind.failed
                              ? colors['status.danger']
                              : colors['text.secondary'],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (detailsUsable || actionVisible) ...[
            const SizedBox(height: PircSpacing.stackSm),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: PircSpacing.stackSm,
              runSpacing: PircSpacing.stackXs,
              children: [
                if (detailsUsable)
                  TextButton.icon(
                    key: ValueKey(
                      'work-run-result-details-toggle-${widget.sessionId}',
                    ),
                    onPressed: () =>
                        setState(() => _detailsOpen = !_detailsOpen),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, PircSize.touchTargetMin),
                      padding: const EdgeInsets.symmetric(
                        horizontal: PircSpacing.stackSm,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: Icon(
                      detailsOpen
                          ? LucideIcons.chevronUp
                          : LucideIcons.chevronDown,
                      size: 16,
                    ),
                    label: Text(
                      detailsOpen
                          ? l10n.runChecksHideDetails
                          : l10n.runChecksDetails,
                    ),
                  ),
                if (actionVisible)
                  TextButton.icon(
                    key: ValueKey(
                      'work-run-result-check-again-${widget.sessionId}',
                    ),
                    onPressed: actionEnabled
                        ? () => ref
                              .read(
                                workRunResultControllerProvider(scope).notifier,
                              )
                              .checkAgain(
                                runId: runId,
                                resultIdentity: identity,
                              )
                        : null,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, PircSize.touchTargetMin),
                      padding: const EdgeInsets.symmetric(
                        horizontal: PircSpacing.stackSm,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: actionBusy
                        ? const SizedBox.square(
                            dimension: PircSize.progressInline,
                            child: PircProgress(size: PircProgressSize.inline),
                          )
                        : const Icon(LucideIcons.refreshCw, size: 16),
                    label: Text(l10n.runChecksCheckAgain),
                  ),
              ],
            ),
          ],
          if (actionVisible && !online)
            Padding(
              padding: const EdgeInsets.only(top: PircSpacing.stackXs),
              child: Text(
                l10n.runChecksOffline,
                key: ValueKey('work-run-result-offline-${widget.sessionId}'),
                style: text.bodySmall?.copyWith(color: colors['text.muted']),
              ),
            ),
          if (failureText != null)
            Padding(
              padding: const EdgeInsets.only(top: PircSpacing.stackSm),
              child: PircInlineNotice(
                key: ValueKey('work-run-result-error-${widget.sessionId}'),
                tone: failureUnknown
                    ? PircInlineNoticeTone.warning
                    : PircInlineNoticeTone.danger,
                text: failureText,
                reference: requestReference(context, failureRequestId),
                actionLabel: failureUnknown ? l10n.runChecksCheckStatus : null,
                actionKey: ValueKey(
                  'work-run-result-check-status-${widget.sessionId}',
                ),
                onAction: failureUnknown && online && !actionBusy
                    ? () => ref
                          .read(workRunResultControllerProvider(scope).notifier)
                          .checkStatus(runId: runId, resultIdentity: identity)
                    : null,
              ),
            ),
          if (detailsBody != null)
            Padding(
              padding: const EdgeInsets.only(top: PircSpacing.stackMd),
              child: detailsBody,
            ),
        ],
      ),
    );
  }
}

class _RunChecksDetails extends StatelessWidget {
  const _RunChecksDetails({
    required this.sessionId,
    required this.results,
    required this.loading,
    required this.online,
    required this.failed,
    this.requestId,
    required this.stale,
    required this.onRetry,
  });

  final String sessionId;
  final List<CheckResult> results;
  final bool loading;
  final bool online;
  final bool failed;
  final String? requestId;
  final bool stale;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    return Container(
      key: ValueKey('work-run-checks-details-$sessionId'),
      padding: const EdgeInsets.all(PircSpacing.stackMd),
      decoration: BoxDecoration(
        color: colors['surface.subtle'],
        borderRadius: BorderRadius.circular(PircRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackMd,
        children: [
          if (results.isEmpty)
            Text(
              l10n.runChecksNoResults,
              style: text.bodySmall?.copyWith(color: colors['text.secondary']),
            ),
          for (final (index, result) in results.indexed)
            _CheckResultRow(
              key: ValueKey('work-run-check-$sessionId-${result.name}-$index'),
              sessionId: sessionId,
              index: index,
              result: result,
            ),
          if (loading)
            Row(
              key: ValueKey('work-run-checks-loading-$sessionId'),
              spacing: PircSpacing.stackSm,
              children: [
                const PircProgress(size: PircProgressSize.inline),
                Expanded(
                  child: Text(
                    l10n.runChecksLoadingDetails,
                    style: text.bodySmall?.copyWith(
                      color: colors['text.secondary'],
                    ),
                  ),
                ),
              ],
            ),
          if (!online && !loading)
            Text(
              l10n.runChecksDetailsOffline,
              key: ValueKey('work-run-checks-offline-$sessionId'),
              style: text.bodySmall?.copyWith(color: colors['text.muted']),
            ),
          if (stale)
            PircInlineNotice(
              key: ValueKey('work-run-checks-stale-$sessionId'),
              text: l10n.runChecksDetailsUnavailable,
              actionLabel: l10n.retry,
              actionKey: ValueKey('work-run-checks-retry-$sessionId'),
              onAction: onRetry,
            ),
          if (failed)
            PircInlineNotice(
              key: ValueKey('work-run-checks-failed-$sessionId'),
              text: l10n.runChecksDetailsFailed,
              reference: requestReference(context, requestId),
              actionLabel: l10n.retry,
              actionKey: ValueKey('work-run-checks-retry-$sessionId'),
              onAction: onRetry,
            ),
        ],
      ),
    );
  }
}

class _CheckResultRow extends StatelessWidget {
  const _CheckResultRow({
    super.key,
    required this.sessionId,
    required this.index,
    required this.result,
  });

  final String sessionId;
  final int index;
  final CheckResult result;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final passed = result.passed;
    final (IconData icon, Color iconColor) = passed
        ? (LucideIcons.check, colors['text.secondary'])
        : switch (result.state) {
            CheckState.failed => (LucideIcons.x, colors['status.danger']),
            CheckState.timedOut => (LucideIcons.clock, colors['text.warning']),
            _ => (LucideIcons.circleAlert, colors['status.danger']),
          };
    final meta = <String>[
      if (result.exitCode != null) l10n.runChecksExitCode(result.exitCode!),
      if (result.durationMs > 0)
        formatRunChecksDuration(l10n, result.durationMs),
    ].join(' · ');
    final name = result.name.trim().isNotEmpty
        ? result.name.trim()
        : result.command.trim().isNotEmpty
        ? result.command.trim()
        : l10n.runChecksCheckFallback;
    final command = result.command.trim();
    final showCommand = command.isNotEmpty && command != name;
    final output = result.output;
    final hasOutput = !passed && output != null && output.isNotEmpty;
    final counts = result.counts;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 16, color: iconColor),
        ),
        const SizedBox(width: PircSpacing.stackSm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: PircSpacing.stackXs,
            children: [
              Wrap(
                spacing: PircSpacing.stackSm,
                runSpacing: 0,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    name,
                    style: PircType.titleTile.style(
                      color: colors['text.primary'],
                    ),
                  ),
                  Text(
                    _resultLabel(l10n, result),
                    style: text.bodySmall?.copyWith(color: iconColor),
                  ),
                  if (meta.isNotEmpty)
                    Text(
                      meta,
                      style: text.bodySmall?.copyWith(
                        color: colors['text.secondary'],
                      ),
                    ),
                ],
              ),
              if (showCommand)
                Text(
                  command,
                  style: PircType.monoTerminal.style(
                    color: colors['text.secondary'],
                  ),
                ),
              if (counts != null)
                Text(
                  formatRunChecksCounts(l10n, counts),
                  style: text.bodySmall?.copyWith(
                    color: colors['text.secondary'],
                  ),
                ),
              if (hasOutput)
                Container(
                  margin: const EdgeInsets.only(top: PircSpacing.stackXs),
                  constraints: const BoxConstraints(maxHeight: 160),
                  decoration: BoxDecoration(
                    color: colors['surface.page'],
                    borderRadius: BorderRadius.circular(PircRadius.sm),
                    border: Border.all(
                      color: colors['line.hairline'],
                      width: PircSize.strokeBorder,
                    ),
                  ),
                  child: SingleChildScrollView(
                    key: ValueKey('work-run-check-output-$sessionId-$index'),
                    padding: const EdgeInsets.all(PircSpacing.stackSm),
                    child: Text(
                      output,
                      style: PircType.monoTerminal.style(
                        color: colors['code.text'],
                      ),
                    ),
                  ),
                ),
              if (hasOutput && result.outputTruncated)
                Text(
                  l10n.runChecksOutputTruncated,
                  style: text.labelSmall?.copyWith(color: colors['text.muted']),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
