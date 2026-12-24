import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/platform/notifications.dart';

import 'harness.dart';
import 'work_fixtures.dart';

/// A Gateway whose waiting items the tests change, for the notifications the
/// macOS app shows itself.
class WaitingGateway {
  /// [listsProposals]: whether it announces `features.pendingProposals`; an
  /// older Gateway does not, and lists no `proposals` hint kind.
  WaitingGateway({bool listsProposals = true})
    : gateway = FakeGateway(
        capabilities: capabilitiesJson(
          pendingProposals: listsProposals,
          hintKinds: listsProposals
              ? appHintKinds
              : appHintKinds.difference({'proposals'}),
        ),
      ) {
    gateway.json['GET /api/sessions'] = (_) => {'sessions': sessions};
    gateway.json['GET /api/pots'] = (_) => {'pots': pots};
    gateway.json['GET /api/model-approvals'] = (_) => {'approvals': approvals};
    gateway.json['GET /api/effect-approvals'] = (_) => {
      'effectApprovals': effects,
    };
    gateway.json['GET /api/budget-requests'] = (_) => {
      'budgetRequests': budgets,
    };
    gateway.json['GET /api/handovers'] = (_) => {'handovers': handovers};
    gateway.json['GET /api/pending-proposals'] = (_) => {
      'proposals': proposals,
    };
    gateway.json['GET /api/schedules'] = (_) => {'schedules': schedules};
    gateway.json['GET /api/push'] = (_) => {
      'publicKey': 'key',
      'subscriptions': targets,
    };
  }

  final FakeGateway gateway;
  FakeLocalNotifications notifications = FakeLocalNotifications(granted: true);

  final sessions = <Map<String, Object?>>[];
  final approvals = <Map<String, Object?>>[];
  final effects = <Map<String, Object?>>[];
  final budgets = <Map<String, Object?>>[];
  final handovers = <Map<String, Object?>>[];
  final proposals = <Map<String, Object?>>[];
  final schedules = <Map<String, Object?>>[];
  final targets = <Map<String, Object?>>[];
  final pots = <Map<String, Object?>>[
    {
      'id': 'p-tester',
      'state': 'active',
      'profile': {'name': 'Tester', 'avatarColor': 2},
      'contextTrust': 'clean',
    },
  ];

  /// Session [id] now waits for the answer to question [question].
  void ask(
    String id, {
    String name = 'Check the nightly test',
    String question = 'q1',
    String title = 'Run only the failed cases?',
    Object epoch = 1,
  }) {
    final session = sessionJson(id, name, runStatus: 'waiting_input');
    sessions
      ..removeWhere((s) => s['id'] == id)
      ..add(session);
    gateway.json['GET /api/sessions/$id/snapshot'] = (_) => {
      'session': session,
      'interactions': [
        {
          'id': question,
          'kind': 'input',
          'runnerEpoch': epoch,
          'status': 'pending',
          'request': {'title': title},
        },
      ],
    };
  }

  /// A confirmation the Gateway asks for in chat [session].
  static Map<String, Object?> proposal(
    String session, {
    String id = 'calendar:cp1:1',
    String title = 'Create this event?',
    int? expiresAt,
  }) => {
    'sessionId': session,
    'sessionName': 'Plan the week',
    'interactionId': id,
    'epoch': '0',
    'kind': 'calendar',
    'title': title,
    'createdAt': at(10),
    'expiresAt': expiresAt,
  };

  /// The question of session [id] was answered.
  void answer(String id) {
    final index = sessions.indexWhere((s) => s['id'] == id);
    sessions[index] = {...sessions[index], 'runStatus': 'running'};
  }

  static Map<String, Object?> approval(String id) => {
    'id': id,
    'potId': 'p-tester',
    'state': 'pending',
    'workTitle': 'Nightly check',
    'workspaceId': 'ci:pirc',
    'createdAt': at(10),
  };

  static Map<String, Object?> effect(String id) => {
    'id': id,
    'potId': 'p-tester',
    'state': 'pending',
    'op': 'bash',
    'target': 'git push',
    'createdAt': at(10),
  };

  static Map<String, Object?> budget(String id) => {
    'id': id,
    'potId': 'p-tester',
    'state': 'pending',
  };

  static Map<String, Object?> handover(String id, {String by = 'pot'}) => {
    'id': id,
    'fromPotId': 'p-tester',
    'to': {'kind': 'user'},
    'proposedBy': by,
    'state': 'proposed',
    'threadId': 't-tester',
  };

  static Map<String, Object?> schedule(
    String id, {
    String? status = 'missed',
    String run = 'run-1',
    String notify = 'always',
    String title = 'Every morning',
  }) => {
    'id': id,
    'title': title,
    'notify': notify,
    'lastRun': status == null ? null : {'id': run, 'status': status},
  };

  /// A change the Gateway announces.
  void hint(String type) => gateway.socket('/api/hints')!.push({'type': type});
}
