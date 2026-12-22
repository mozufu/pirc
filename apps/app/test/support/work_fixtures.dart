import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';

/// 2026-11-25 11:00 local time: "today" in the fixtures.
final fixedNow = DateTime(2026, 11, 25, 11);

int at(int hour, [int minute = 0, int daysAgo = 0]) =>
    DateTime(2026, 11, 25 - daysAgo, hour, minute).millisecondsSinceEpoch;

Map<String, Object?> sessionJson(
  String id,
  String name, {
  String workspace = 'laptop:pirc',
  String? node = 'Laptop',
  String? runStatus,
  int? updatedAt,
  bool unread = false,
  bool pinned = false,
  bool settled = false,
  Map<String, Object?>? origin,
}) => {
  'id': id,
  'workspaceId': workspace,
  'nodeId': node,
  'name': name,
  'runStatus': ?runStatus,
  'updatedAt': updatedAt ?? at(10),
  'createdAt': at(9),
  'unread': unread,
  'pinnedAt': pinned ? 1 : null,
  'settledAt': settled ? 1 : null,
  'origin': ?origin,
};

/// One declared check in a verification round (`checks`, P79).
Map<String, Object?> checkSpecJson({
  String name = 'Tests',
  String command = 'flutter test',
}) => {'name': name, 'command': command};

/// One check result in a verification round (`results`, P79).
Map<String, Object?> checkResultJson({
  String name = 'Tests',
  String command = 'flutter test',
  String state = 'passed',
  int? exitCode = 0,
  int durationMs = 1200,
  String? output,
  bool outputTruncated = false,
  String? runner = 'flutter',
  Map<String, Object?>? counts,
}) => {
  'name': name,
  'command': command,
  'state': state,
  'exitCode': ?exitCode,
  'durationMs': durationMs,
  'output': ?output,
  'outputTruncated': outputTruncated,
  'runner': ?runner,
  'counts': ?counts,
};

/// One verification round as `run.verification` of a snapshot carries it.
Map<String, Object?> verificationRoundJson({
  String id = 'round-1',
  String runId = 'r1',
  int seq = 1,
  String outcome = 'verified',
  String? reason,
  String trigger = 'runEnded',
  int settingsRevision = 1,
  int timeoutSeconds = 600,
  int startedAt = 0,
  int? finishedAt,
  List<Map<String, Object?>> checks = const [],
  List<Map<String, Object?>> results = const [],
  Map<String, Object?>? counts,
}) => {
  'roundId': id,
  'runId': runId,
  'seq': seq,
  'trigger': trigger,
  'outcome': outcome,
  'reason': ?reason,
  'settingsRevision': settingsRevision,
  'timeoutSeconds': timeoutSeconds,
  'startedAt': startedAt,
  'finishedAt': ?finishedAt,
  'checks': checks,
  'results': results,
  'counts': ?counts,
};

/// A verified round with one passed check and real counts, for a succeeded
/// run of [runId].
Map<String, Object?> verifiedRoundJson({
  String id = 'round-1',
  String runId = 'r1',
  int seq = 1,
  String name = 'Tests',
  String command = 'flutter test',
  int passed = 32,
  int skipped = 0,
}) => verificationRoundJson(
  id: id,
  runId: runId,
  seq: seq,
  checks: [checkSpecJson(name: name, command: command)],
  results: [
    checkResultJson(
      name: name,
      command: command,
      counts: {'passed': passed, 'failed': 0, 'skipped': skipped},
    ),
  ],
  counts: {'passed': passed, 'failed': 0, 'skipped': skipped},
);

/// Sets, disables or removes `features.runChecks` on [gateway].
void setRunChecksCapability(
  FakeGateway gateway, {
  bool supported = true,
  bool enabled = true,
  int? version = 1,
}) {
  final features = Map<String, Object?>.from(
    gateway.capabilities['features']! as Map,
  );
  if (!supported) {
    features.remove('runChecks');
  } else {
    features['runChecks'] = {
      'supported': true,
      'enabled': enabled,
      'version': ?version,
    };
  }
  gateway.capabilities = {...gateway.capabilities, 'features': features};
}

/// The E2 list: pots, a schedule, the user's own work, a pending approval.
class WorkFixture {
  WorkFixture() {
    sessions = [
      sessionJson(
        's-fix',
        'Fix the login keyboard',
        runStatus: 'running',
        updatedAt: at(10, 28),
      ),
      sessionJson(
        's-nightly',
        'Check the nightly test',
        node: 'CI-runner',
        workspace: 'ci:pirc',
        runStatus: 'waiting_input',
        updatedAt: at(10, 42),
        unread: true,
      ),
      sessionJson(
        's-ipad',
        'Add iPad keyboard tests',
        node: 'CI-runner',
        workspace: 'ci:pirc',
        runStatus: 'running',
        updatedAt: at(10, 34),
      ),
      sessionJson(
        's-flutter',
        'Flutter tablet layouts',
        updatedAt: at(9, 0, 2),
        pinned: true,
      ),
      sessionJson(
        's-trip',
        'Weekend trip budget',
        workspace: 'laptop:travel',
        updatedAt: at(18, 0, 1),
        settled: true,
      ),
      sessionJson(
        's-daily',
        'Morning test run',
        workspace: 'gone:x',
        node: null,
        updatedAt: at(8),
        origin: {
          'kind': 'schedule',
          'scheduleId': 'sch1',
          'title': 'Every morning',
          'dueAt': at(8),
        },
      ),
    ];
  }

  late List<Map<String, Object?>> sessions;

  List<Map<String, Object?>> workspaces = [
    {'id': 'laptop:pirc', 'hostId': 'h', 'displayName': 'pirc mobile'},
    {'id': 'ci:pirc', 'hostId': 'h2', 'displayName': 'pirc mobile'},
    {'id': 'laptop:travel', 'hostId': 'h', 'displayName': 'Travel'},
  ];

  List<Map<String, Object?>> pots = [
    {
      'id': 'p-tester',
      'state': 'active',
      'profile': {'name': 'Tester', 'avatarColor': 2},
      'contextTrust': 'clean',
    },
    {
      'id': 'p-butler',
      'state': 'active',
      'profile': {'name': 'Butler', 'avatarColor': 1},
      'contextTrust': 'clean',
    },
  ];

  List<Map<String, Object?>> works = [
    {
      'id': 'w-nightly',
      'potId': 'p-tester',
      'sessionId': 's-nightly',
      'workspaceId': 'ci:pirc',
      'title': 'Check the nightly test',
      'state': 'open',
    },
    {
      'id': 'w-ipad',
      'potId': 'p-tester',
      'sessionId': 's-ipad',
      'workspaceId': 'ci:pirc',
      'title': 'Add iPad keyboard tests',
      'state': 'open',
    },
  ];

  List<Map<String, Object?>> approvals = [
    {
      'id': 'a-api',
      'potId': 'p-butler',
      'workTitle': 'Compare three API specs',
      'workspaceId': 'laptop:pirc',
      'model': 'Claude Opus',
      'state': 'pending',
      'createdAt': at(10, 45),
    },
  ];

  /// `GET /api/effect-approvals` (none by default).
  List<Map<String, Object?>> effectApprovals = [];

  List<Map<String, Object?>> nodes = [
    {'id': 'Laptop', 'workspaces': <Object?>[]},
    {'id': 'CI-runner', 'workspaces': <Object?>[]},
  ];

  /// Installs the routes on [gateway].
  FakeGateway install([FakeGateway? gateway]) {
    final target = gateway ?? FakeGateway();
    target.json['GET /api/sessions'] = (_) => {'sessions': sessions};
    target.json['GET /api/workspaces'] = (_) => {'workspaces': workspaces};
    target.json['GET /api/pots'] = (_) => {'pots': pots};
    target.json['GET /api/pot-works'] = (_) => {'works': works};
    target.json['GET /api/model-approvals'] = (_) => {'approvals': approvals};
    target.json['GET /api/effect-approvals'] = (request) {
      final state = request.query['state'];
      return {
        'effectApprovals': [
          for (final item in effectApprovals)
            if (state == null || item['state'] == state) item,
        ],
      };
    };
    target.json['GET /api/nodes'] = (_) => {'nodes': nodes};
    return target;
  }

  List<Session> get parsedSessions => [
    for (final json in sessions) Session.fromJson(json),
  ];
  List<WorkspaceInfo> get parsedWorkspaces => [
    for (final json in workspaces) WorkspaceInfo.fromJson(json),
  ];
  List<PotWork> get parsedWorks => [
    for (final json in works) PotWork.fromJson(json),
  ];
  List<PotSummary> get parsedPots => [
    for (final json in pots) PotSummary.fromJson(json),
  ];
  List<ModelApproval> get parsedApprovals => [
    for (final json in approvals) ModelApproval.fromJson(json),
  ];
}
