import 'package:meta/meta.dart';

import '../json.dart';

/// Verification checks (P79): the commands an owner declares for a project,
/// which the node runs after a run ended `succeeded`.
///
/// Only the node's own run of the declared commands says a run is verified;
/// nothing here is read from what a model wrote. Anything this client does
/// not know reads as the cautious value ([CheckOutcome.unknown],
/// [CheckState.error]), never as a pass.

/// What the checks say about a run.
enum CheckOutcome {
  /// At least one check ran and every one exited 0: the only value that may
  /// show a green check.
  verified,

  /// A check failed, timed out or could not be run.
  checksFailed,

  /// No checks are declared, or none has run: the ordinary state of a run.
  unverified,

  /// A round is running.
  checking,

  /// The result was lost (the link, the node or the Gateway went away), the
  /// host cannot run checks ([CheckReason.hostUnsupported]) or the round
  /// could not be run. Offer to check again; the app never does it by itself.
  unknown;

  static CheckOutcome parse(Object? value) => switch (value) {
    'verified' => verified,
    'checksFailed' => checksFailed,
    'unverified' => unverified,
    'checking' => checking,
    _ => unknown,
  };

  /// Only [verified] shows a green check.
  bool get isVerified => this == verified;

  /// The state offers to check again (when its run is the latest).
  bool get canCheckAgain => this == checksFailed || this == unknown;
}

/// Why a round is [CheckOutcome.unknown]. A code this client does not know is
/// [other].
enum CheckReason {
  /// The node was offline when the round was to start.
  nodeOffline,

  /// The host has no checks ("checks unavailable on this host").
  hostUnsupported,

  /// The node refused the round.
  refused,

  /// The node or its agent could not run the commands.
  notRun,

  /// The link to the node dropped while the round ran.
  nodeLost,

  /// The Gateway restarted while the round ran.
  gatewayRestarted,

  /// No report came before the round's deadline.
  noAnswer,

  /// The session started a new run, so the round was stopped: the agent would
  /// be changing the workspace under the commands. Never replaced by a late
  /// result; offer to check again.
  superseded,

  /// The session was stopped, and the round with it. As [superseded].
  stopped,

  /// Another conversation wrote in the workspace while the checks ran: the
  /// outcome is [CheckOutcome.unverified] although there are results.
  workspaceChanged,

  /// Checks are declared and none ran for this run: the outcome is
  /// [CheckOutcome.unverified] and there is no round.
  notChecked,

  /// A code from a newer Gateway.
  other;

  static CheckReason? parse(Object? value) => switch (value) {
    null => null,
    'node_offline' => nodeOffline,
    'host_unsupported' => hostUnsupported,
    'refused' => refused,
    'not_run' => notRun,
    'node_lost' => nodeLost,
    'gateway_restarted' => gatewayRestarted,
    'no_answer' => noAnswer,
    'superseded' => superseded,
    'stopped' => stopped,
    'workspace_changed' => workspaceChanged,
    'not_checked' => notChecked,
    _ => other,
  };
}

/// One declared check: a name for the owner and a shell command.
@immutable
class CheckSpec {
  const CheckSpec({required this.name, required this.command});

  factory CheckSpec.fromJson(Object? json) => CheckSpec(
    name: str(field(json, 'name')) ?? '',
    command: str(field(json, 'command')) ?? '',
  );

  final String name;
  final String command;

  Map<String, Object?> toJson() => {'name': name, 'command': command};

  @override
  bool operator ==(Object other) =>
      other is CheckSpec && other.name == name && other.command == command;

  @override
  int get hashCode => Object.hash(name, command);
}

/// How one check ended.
enum CheckState {
  /// Exit code 0.
  passed,

  /// A non-zero exit code.
  failed,

  /// It ran past the timeout and was stopped.
  timedOut,

  /// It could not be started, or a state this client does not know.
  error;

  static CheckState parse(Object? value) => switch (value) {
    'passed' => passed,
    'failed' => failed,
    'timedOut' => timedOut,
    _ => error,
  };
}

/// The test runners whose output the Gateway's node reads.
enum TestRunner {
  cargo,
  flutter,
  dart,
  pytest,
  go,
  jest;

  static TestRunner? parse(Object? value) => switch (value) {
    'cargo' => cargo,
    'flutter' => flutter,
    'dart' => dart,
    'pytest' => pytest,
    'go' => go,
    'jest' => jest,
    _ => null,
  };
}

/// Test counts read from a check's output. Only present when the runner's
/// summary was found whole and agrees with the exit code; never estimated.
@immutable
class TestCounts {
  const TestCounts({this.passed = 0, this.failed = 0, this.skipped = 0});

  /// Null unless all three are whole numbers.
  static TestCounts? fromJson(Object? json) {
    final passed = number(field(json, 'passed'));
    final failed = number(field(json, 'failed'));
    final skipped = number(field(json, 'skipped'));
    if (passed == null || failed == null || skipped == null) return null;
    return TestCounts(passed: passed, failed: failed, skipped: skipped);
  }

  final int passed;
  final int failed;
  final int skipped;

  int get total => passed + failed + skipped;

  @override
  bool operator ==(Object other) =>
      other is TestCounts &&
      other.passed == passed &&
      other.failed == failed &&
      other.skipped == skipped;

  @override
  int get hashCode => Object.hash(passed, failed, skipped);
}

/// What the node returned for one check.
@immutable
class CheckResult {
  const CheckResult({
    required this.name,
    required this.command,
    required this.state,
    this.exitCode,
    this.durationMs = 0,
    this.output,
    this.outputTruncated = false,
    this.runner,
    this.counts,
  });

  factory CheckResult.fromJson(Object? json) => CheckResult(
    name: str(field(json, 'name')) ?? '',
    command: str(field(json, 'command')) ?? '',
    state: CheckState.parse(field(json, 'state')),
    exitCode: number(field(json, 'exitCode')),
    durationMs: number(field(json, 'durationMs')) ?? 0,
    output: str(field(json, 'output')),
    outputTruncated: field(json, 'outputTruncated') == true,
    runner: TestRunner.parse(field(json, 'runner')),
    counts: TestCounts.fromJson(field(json, 'counts')),
  );

  final String name;
  final String command;
  final CheckState state;

  /// Absent when it timed out or never started.
  final int? exitCode;
  final int durationMs;

  /// The last 8 KiB of the check's output, redacted. Null in the snapshot's
  /// compact form; read the rounds ([RunChecksApi.rounds]) for it.
  final String? output;

  /// The output was longer than the tail kept.
  final bool outputTruncated;

  /// The test runner the command names, even when its output did not parse.
  final TestRunner? runner;

  /// Only when [runner] is known and its summary read reliably.
  final TestCounts? counts;

  /// The command ran and exited 0.
  bool get passed => state == CheckState.passed && exitCode == 0;
}

/// One round of checks for one run: the declared checks as they were when it
/// started, and what the node returned.
@immutable
class CheckRound {
  const CheckRound({
    required this.id,
    required this.runId,
    required this.seq,
    required this.outcome,
    this.reason,
    this.again = false,
    this.settingsRevision = 0,
    this.timeoutSeconds = 0,
    this.startedAt = 0,
    this.finishedAt,
    this.checks = const [],
    this.results = const [],
    this.counts,
  });

  factory CheckRound.fromJson(Object? json) => CheckRound(
    id: text(field(json, 'roundId')) ?? '',
    runId: text(field(json, 'runId')) ?? '',
    seq: number(field(json, 'seq')) ?? 0,
    outcome: CheckOutcome.parse(field(json, 'outcome')),
    reason: CheckReason.parse(field(json, 'reason')),
    again: field(json, 'trigger') == 'again',
    settingsRevision: number(field(json, 'settingsRevision')) ?? 0,
    timeoutSeconds: number(field(json, 'timeoutSeconds')) ?? 0,
    startedAt: number(field(json, 'startedAt')) ?? 0,
    finishedAt: number(field(json, 'finishedAt')),
    checks: [
      for (final check in array(field(json, 'checks')) ?? const [])
        CheckSpec.fromJson(check),
    ],
    results: [
      for (final result in array(field(json, 'results')) ?? const [])
        CheckResult.fromJson(result),
    ],
    counts: TestCounts.fromJson(field(json, 'counts')),
  );

  /// The round's own identity; a result belongs to it alone.
  final String id;
  final String runId;

  /// Numbers the rounds of a run from 1; the newest decides the run's state.
  final int seq;
  final CheckOutcome outcome;

  /// Why the round is [CheckOutcome.unknown].
  final CheckReason? reason;

  /// The owner asked for this round; otherwise it started when the run ended.
  final bool again;
  final int settingsRevision;
  final int timeoutSeconds;
  final int startedAt;
  final int? finishedAt;

  /// The checks as declared when the round started.
  final List<CheckSpec> checks;
  final List<CheckResult> results;

  /// The tests of the round added up, only when every test check was read.
  final TestCounts? counts;
}

/// `run.verification` of a snapshot: the newest round of a run that
/// succeeded, without output tails. Absent for a run that did not succeed
/// (not applicable) and, for one that did, when nothing was declared or has run
/// ([CheckOutcome.unverified]).
typedef RunVerification = CheckRound;

/// The limits the Gateway applies to a declaration.
@immutable
class CheckLimits {
  const CheckLimits({
    this.maxChecks = 10,
    this.nameMaxChars = 60,
    this.commandMaxChars = 2000,
    this.defaultTimeoutSeconds = 600,
    this.minTimeoutSeconds = 10,
    this.maxTimeoutSeconds = 3600,
    this.outputTailBytes = 8192,
  });

  factory CheckLimits.fromJson(Object? json) => CheckLimits(
    maxChecks: number(field(json, 'maxChecks')) ?? 10,
    nameMaxChars: number(field(json, 'nameMaxChars')) ?? 60,
    commandMaxChars: number(field(json, 'commandMaxChars')) ?? 2000,
    defaultTimeoutSeconds: number(field(json, 'defaultTimeoutSeconds')) ?? 600,
    minTimeoutSeconds: number(field(json, 'minTimeoutSeconds')) ?? 10,
    maxTimeoutSeconds: number(field(json, 'maxTimeoutSeconds')) ?? 3600,
    outputTailBytes: number(field(json, 'outputTailBytes')) ?? 8192,
  );

  final int maxChecks;
  final int nameMaxChars;
  final int commandMaxChars;
  final int defaultTimeoutSeconds;
  final int minTimeoutSeconds;
  final int maxTimeoutSeconds;
  final int outputTailBytes;
}

/// The checks the account declares for a project (`/api/workspaces/{id}/checks`).
@immutable
class ChecksSettings {
  const ChecksSettings({
    this.revision = 0,
    this.timeoutSeconds = 600,
    this.checks = const [],
    this.limits = const CheckLimits(),
    this.updatedAt,
  });

  factory ChecksSettings.fromJson(Object? json) => ChecksSettings(
    revision: number(field(json, 'revision')) ?? 0,
    timeoutSeconds: number(field(json, 'timeoutSeconds')) ?? 600,
    checks: [
      for (final check in array(field(json, 'checks')) ?? const [])
        CheckSpec.fromJson(check),
    ],
    limits: CheckLimits.fromJson(field(json, 'limits')),
    updatedAt: number(field(json, 'updatedAt')),
  );

  /// 0 until something is declared. Send it back when saving, so an edit made
  /// from an older read is refused instead of overwriting a newer one.
  final int revision;

  /// How long each check may run.
  final int timeoutSeconds;
  final List<CheckSpec> checks;
  final CheckLimits limits;
  final int? updatedAt;

  bool get declared => checks.isNotEmpty;
}

/// The rounds of one run, newest first (`GET /api/sessions/{id}/checks`).
@immutable
class CheckRounds {
  const CheckRounds({
    this.runId,
    this.rounds = const [],
    required this.settings,
  });

  factory CheckRounds.fromJson(Object? json) => CheckRounds(
    runId: text(field(json, 'runId')),
    rounds: [
      for (final round in array(field(json, 'rounds')) ?? const [])
        CheckRound.fromJson(round),
    ],
    settings: ChecksSettings.fromJson(field(json, 'settings')),
  );

  /// The run the rounds belong to; null when the session has no round.
  final String? runId;
  final List<CheckRound> rounds;
  final ChecksSettings settings;

  /// The round that decides the run's state.
  CheckRound? get newest => rounds.isEmpty ? null : rounds.first;
}
