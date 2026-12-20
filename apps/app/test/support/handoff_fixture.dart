import 'dart:async';

import 'chat_fixtures.dart';
import 'harness.dart';
import 'work_fixtures.dart';

/// A confirmed handover between [HandoffFixture] messages.
Map<String, Object?> handoverJson({
  String id = 'h1',
  String? fromPotId = 'p-research',
  String toPotId = 'p-tester',
  String state = 'applied',
  String? threadId = 't-mobile',
  String? messageId = 'm2',
  int revision = 2,
  int? createdAt,
  int? appliedAt,
  List<Map<String, Object?>>? items,
}) => {
  'id': id,
  'fromPotId': fromPotId,
  'to': {'kind': 'pot', 'potId': toPotId},
  'proposedBy': 'pot',
  'reason': 'Tester already watches the nightly runs',
  'state': state,
  'revision': revision,
  'createdAt': createdAt ?? at(10, 21),
  'appliedAt': appliedAt ?? at(10, 22),
  'threadId': threadId,
  'messageId': messageId,
  'items':
      items ??
      [
        {
          'kind': 'work',
          'ref': 'w-rerun',
          'label': 'Rerun #412 tests',
          'fit': 'ok',
        },
      ],
};

Map<String, Object?> workJson({
  String id = 'w-rerun',
  String potId = 'p-tester',
  String sessionId = 's-rerun',
  String title = 'Rerun #412 tests',
  String state = 'open',
}) => {
  'id': id,
  'potId': potId,
  'sessionId': sessionId,
  'workspaceId': 'ci:pirc',
  'title': title,
  'state': state,
};

Map<String, Object?> snapshotJson({
  String? runId = 'r1',
  String? status,
  String? failureReason,
  List<Map<String, Object?>> interactions = const [],
}) => {
  'run': status == null
      ? null
      : {'id': ?runId, 'status': status, 'failureReason': ?failureReason},
  'interactions': interactions,
};

/// A group conversation with a confirmed handoff from Researcher to Tester.
///
/// The message `m2` is the source of the handover; no card message is required
/// for the label. The fixture's [handovers] list is live, so a test can change
/// it and push `pots_changed` (or `threads_changed`) as the Gateway does.
class HandoffFixture extends GroupFixture {
  HandoffFixture({String? sessionStatus = 'running'}) {
    messages = [
      messageJson(
        1,
        'Who can fix #412 and update the changelog?',
        authorKind: 'user',
        createdAt: at(10, 20),
        threadId: 't-mobile',
      ),
      messageJson(
        2,
        'I looked; it is the test timeout. I asked Tester to rerun.',
        authorId: 'p-research',
        createdAt: at(10, 21),
        threadId: 't-mobile',
      ),
    ];
    // Tester's F creature: the purple cat in the handoff reference.
    for (final pot in pots) {
      if (pot['id'] != 'p-tester') continue;
      pot['profile'] = {
        ...Map<String, Object?>.from(pot['profile']! as Map),
        'appearance': {
          'kind': 'creature',
          'swatch': 4,
          'shape': 'cat',
          'seed': 1,
        },
      };
    }
    handovers = [handoverJson()];
    works = [workJson()];
    workTab.works = works;
    workTab.sessions = [
      sessionJson(
        's-ipad',
        'Add the iPad floating keyboard test',
        runStatus: 'running',
        updatedAt: at(10, 34),
      ),
      sessionJson(
        's-rerun',
        'Rerun #412 tests',
        runStatus: sessionStatus,
        updatedAt: at(10, 22),
      ),
    ];
  }

  /// Confirmed (or proposed/rejected) handovers returned by single-ID reads
  /// and by the list when [handoverList] is not set.
  late List<Map<String, Object?>> handovers;

  /// The `GET /api/handovers` list response when set, to model the Gateway's
  /// latest-200 owner-wide limit while older IDs remain readable one by one.
  List<Map<String, Object?>>? handoverList;

  /// Gates on single-ID handover reads, so a test can hold one supplemental
  /// response while the known list renders.
  final handoverGates = <String, Completer<void>>{};

  /// Works returned by `GET /api/pot-works/{id}`.
  late List<Map<String, Object?>> works;

  /// Older pages by `before` cursor.
  final older = <int, List<Map<String, Object?>>>{};

  /// Snapshot responses by session ID; a session without one has no run yet.
  final snapshots = <String, Map<String, Object?>>{};

  /// Moves a session's stamp so `sessions_changed` re-reads its run facts.
  void touchSession(String sessionId) {
    for (final session in workTab.sessions) {
      if (session['id'] != sessionId) continue;
      final updated = session['updatedAt'];
      session['updatedAt'] = (updated is int ? updated : 0) + 1;
    }
  }

  /// Replaces the session status of [sessionId] (`running`, `waiting_input`
  /// or null for no open run).
  void setSessionStatus(String sessionId, String? status) {
    for (final session in workTab.sessions) {
      if (session['id'] == sessionId) {
        session['runStatus'] = status;
      }
    }
  }

  @override
  FakeGateway install([FakeGateway? gateway]) {
    final g = super.install(gateway);
    g.json['GET /api/threads/t-mobile/messages'] = (request) {
      final before = int.tryParse(request.query['before'] ?? '');
      return {
        'messages': before == null ? messages : older[before] ?? const [],
      };
    };
    g.json['GET /api/handovers'] = (request) {
      final state = request.query['state'];
      final source = handoverList ?? handovers;
      return {
        'handovers': [
          for (final handover in source)
            if (state == null || handover['state'] == state) handover,
        ],
      };
    };
    for (final work in works) {
      g.json['GET /api/pot-works/${work['id']}'] = (_) => {'work': work};
    }
    g.routes.add((request) {
      const prefix = '/api/handovers/';
      if (request.method != 'GET' || !request.path.startsWith(prefix)) {
        return null;
      }
      final id = request.path.substring(prefix.length);
      if (id.contains('/')) return null;
      for (final handover in handovers) {
        if (handover['id'] != id) continue;
        final gate = handoverGates[id];
        if (gate != null) {
          return gate.future.then((_) => reply(200, {'handover': handover}));
        }
        return reply(200, {'handover': handover});
      }
      return apiError(404, 'not_found', 'Handover not found');
    });
    g.routes.add(_snapshotRoute(snapshots));
    return g;
  }
}

/// Answers `GET /api/sessions/{id}/snapshot` from [snapshots]; a session not
/// listed has no run facts yet.
Route _snapshotRoute(Map<String, Map<String, Object?>> snapshots) {
  return (request) {
    if (request.method != 'GET') return null;
    final match = RegExp(
      r'^/api/sessions/([^/]+)/snapshot$',
    ).firstMatch(request.path);
    if (match == null) return null;
    final id = Uri.decodeComponent(match.group(1)!);
    return reply(200, snapshots[id] ?? snapshotJson());
  };
}

/// A direct conversation with a handoff source and receiver, for the
/// user-message and backfill cases.
class DmHandoffFixture extends ConversationFixture {
  DmHandoffFixture() {
    messages = [
      messageJson(
        1,
        'Can you look into the failing nightly?',
        authorKind: 'user',
        createdAt: at(10, 10),
      ),
      messageJson(
        2,
        'I found the cause; handing it to Tester.',
        authorId: 'p-butler',
        createdAt: at(10, 11),
      ),
    ];
    handovers = [
      handoverJson(
        id: 'h-dm',
        fromPotId: 'p-butler',
        toPotId: 'p-tester',
        threadId: 't-butler',
        messageId: 'm2',
        appliedAt: at(10, 12),
      ),
    ];
  }

  late List<Map<String, Object?>> handovers;
  List<Map<String, Object?>>? handoverList;
  final snapshots = <String, Map<String, Object?>>{};

  void setSessionStatus(String sessionId, String? status) {
    for (final session in workTab.sessions) {
      if (session['id'] == sessionId) {
        session['runStatus'] = status;
      }
    }
  }

  @override
  FakeGateway install([FakeGateway? gateway]) {
    final g = super.install(gateway);
    // Tester may not be in the direct fixture's sessions; add its work
    // session so the label's live state comes from real session data.
    workTab.sessions = [
      ...workTab.sessions,
      sessionJson(
        's-dm-rerun',
        'Rerun the nightly',
        runStatus: 'running',
        updatedAt: at(10, 12),
      ),
    ];
    g.json['GET /api/sessions'] = (_) => {'sessions': workTab.sessions};
    g.json['GET /api/pot-works/w-rerun'] = (_) => {
      'work': workJson(sessionId: 's-dm-rerun', title: 'Rerun the nightly'),
    };
    g.json['GET /api/handovers'] = (request) {
      final state = request.query['state'];
      final source = handoverList ?? handovers;
      return {
        'handovers': [
          for (final handover in source)
            if (state == null || handover['state'] == state) handover,
        ],
      };
    };
    g.json['GET /api/threads/t-butler/messages'] = (request) {
      final before = int.tryParse(request.query['before'] ?? '');
      return {
        'messages': before == null ? messages : older[before] ?? const [],
      };
    };
    g.routes.add(_snapshotRoute(snapshots));
    return g;
  }
}
