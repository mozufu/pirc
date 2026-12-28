import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';
import 'work_fixtures.dart';

Map<String, Object?> potJson(
  String id,
  String name, {
  int color = 1,
  String intro = '',
  String state = 'active',
  String status = 'idle',
  int needsYou = 0,
  String? avatarImage,
  Map<String, Object?>? budgetLeft,
}) => {
  'id': id,
  'state': state,
  'status': status,
  'needsYou': needsYou,
  'profile': {'name': name, 'avatarColor': color, 'avatarImage': ?avatarImage},
  'work': {'intro': intro},
  'budgetLeft': ?budgetLeft,
  // The Gateway always sends it; a pot without it counts as external.
  'contextTrust': 'clean',
};

Map<String, Object?> threadJson(
  String id, {
  String kind = 'direct',
  String name = '',
  List<String> pots = const [],
  int? updatedAt,
  int unread = 0,
  String? hostPotId,
  int? avatarColor,
  Map<String, Object?>? last,
}) => {
  'id': id,
  'kind': kind,
  'name': name,
  'pots': pots,
  'hostPotId': ?hostPotId,
  'avatarColor': ?avatarColor,
  'updatedAt': updatedAt ?? last?['createdAt'] ?? at(9),
  'unread': unread,
  'revision': 1,
  'lastMessage': ?last,
};

Map<String, Object?> lastJson(
  String body,
  int createdAt, {
  String authorKind = 'pot',
  String? authorId,
  String? authorName,
}) => {
  'authorKind': authorKind,
  'authorId': ?authorId,
  'authorName': ?authorName,
  'body': body,
  'createdAt': createdAt,
};

/// The E1 list: four pots (one paused, one working, one waiting on the
/// user), two groups, plus an archived pot and a pot DM that the Chat tab
/// leaves out.
class ChatFixture {
  List<Map<String, Object?>> pots = [
    potJson('p-butler', 'Butler', color: 1, intro: 'Manager', needsYou: 1),
    potJson(
      'p-tester',
      'Tester',
      color: 2,
      intro: 'Testing',
      status: 'working',
    ),
    potJson('p-research', 'Researcher', color: 3, intro: 'Research'),
    potJson(
      'p-travel',
      'Travel buddy',
      color: 4,
      intro: 'Travel',
      state: 'paused',
      status: 'unavailable',
    ),
    potJson('p-old', 'Old helper', color: 5, state: 'archived'),
  ];

  List<Map<String, Object?>> threads = [
    threadJson(
      't-butler',
      pots: ['p-butler'],
      last: lastJson(
        'Shall I start "Tidy the API docs"?',
        at(9),
        authorId: 'p-butler',
      ),
    ),
    threadJson(
      't-mobile',
      kind: 'group',
      name: 'Mobile team',
      pots: ['p-butler', 'p-research', 'p-tester'],
      hostPotId: 'p-butler',
      unread: 3,
      last: lastJson('OK, I opened a work.', at(10, 34), authorId: 'p-tester'),
    ),
    threadJson(
      't-tester',
      pots: ['p-tester'],
      unread: 1,
      last: lastJson(
        'I passed the nightly problem to you',
        at(10, 42),
        authorId: 'p-tester',
      ),
    ),
    threadJson(
      't-research',
      pots: ['p-research'],
      last: lastJson(
        'Will update: viewInsets changes in split view…',
        at(10, 33),
        authorId: 'p-research',
      ),
    ),
    threadJson(
      't-travel',
      pots: ['p-travel'],
      last: lastJson(
        'The trip on 11/14 is now three days',
        at(18, 0, 1),
        authorId: 'p-travel',
      ),
    ),
    threadJson(
      't-trip',
      kind: 'group',
      name: 'Trip plan',
      pots: ['p-travel', 'p-butler'],
      hostPotId: 'p-travel',
      last: lastJson(
        'Both hotels can still be cancelled for free',
        at(12, 0, 4),
        authorId: 'p-travel',
      ),
    ),
    threadJson('t-old', pots: ['p-old'], updatedAt: at(10, 50)),
    threadJson(
      't-dm',
      kind: 'pot_dm',
      pots: ['p-butler', 'p-tester'],
      updatedAt: at(10, 55),
    ),
  ];

  /// The Work tab's routes, installed first.
  final workTab = WorkFixture();

  /// The pending effect approvals (`GET /api/effect-approvals`).
  List<Map<String, Object?>> get effectApprovals => workTab.effectApprovals;
  set effectApprovals(List<Map<String, Object?>> value) =>
      workTab.effectApprovals = value;

  /// Installs the routes on [gateway] (with the Work tab's, so its badge
  /// reads cleanly).
  FakeGateway install([FakeGateway? gateway]) {
    final target = workTab.install(gateway);
    target.json['GET /api/pots'] = (_) => {'pots': pots};
    target.json['GET /api/threads'] = (_) => {'threads': threads};
    return target;
  }

  List<PotSummary> get parsedPots => [
    for (final json in pots) PotSummary.fromJson(json),
  ];
  List<PotThread> get parsedThreads => [
    for (final json in threads) PotThread.fromJson(json),
  ];
}

Map<String, Object?> messageJson(
  int seq,
  String body, {
  String authorKind = 'pot',
  String? authorId,
  String? authorName,
  int? createdAt,
  Map<String, Object?>? card,
  String threadId = 't-butler',
}) => {
  'id': 'm$seq',
  'threadId': threadId,
  'seq': seq,
  'authorKind': authorKind,
  'authorId': ?authorId,
  'authorName': ?authorName,
  'body': body,
  'createdAt': createdAt ?? at(9, 0),
  'card': ?card,
};

/// A whole pot as `GET /api/pots/{id}` answers it.
Map<String, Object?> fullPotJson(
  Map<String, Object?> summary, {
  String reach = 'observe',
  int? moneyMicros = 20000000,
  int? tokens = 2000000,
  int revision = 7,
}) => {
  ...summary,
  'revision': revision,
  'permissions': {
    'reach': reach,
    'budgetMoneyMonthMicros': moneyMicros,
    'budgetTokensDay': tokens,
  },
  'models': {
    'main': {'provider': 'anthropic', 'model': 'claude-sonnet'},
  },
};

/// E11: Butler's direct thread (`t-butler`) with a bubble of each side,
/// a model approval, the handoff line with Tester's work and an answered
/// budget request; each card's item, the read position and posting.
class ConversationFixture extends ChatFixture {
  ConversationFixture() {
    pots[0]['budgetLeft'] = {'moneyMicros': 15800000, 'tokens': 1200000};
    pots[0]['needsYou'] = 1;
  }

  late List<Map<String, Object?>> messages = [
    messageJson(
      1,
      'Anything from last night?',
      authorKind: 'user',
      createdAt: at(8, 58),
    ),
    messageJson(
      2,
      "Good morning. Last night's nightly had 3 failures; Tester is "
      'already looking. One thing needs your decision.',
      authorId: 'p-butler',
    ),
    messageJson(
      3,
      '',
      authorKind: 'system',
      card: {'kind': 'model_approval', 'approvalId': 'a1'},
    ),
    messageJson(
      4,
      'Butler asked Tester to handle “Check the nightly test”',
      authorKind: 'system',
      card: {'kind': 'work', 'workId': 'w1', 'sessionId': 's-nightly'},
    ),
    messageJson(
      5,
      '',
      authorKind: 'system',
      card: {'kind': 'budget_request', 'requestId': 'b1'},
    ),
  ];

  /// Messages after the read position.
  int unread = 2;

  /// `GET /api/threads/{id}/messages?before=<seq>` pages, by `before`.
  final older = <int, List<Map<String, Object?>>>{};

  Map<String, Object?> approval = {
    'id': 'a1',
    'potId': 'p-butler',
    'workTitle': 'Tidy the API docs',
    'workspaceId': 'laptop:pirc',
    'provider': 'anthropic',
    'model': 'Claude Opus',
    'thinking': 'high',
    'instruction': 'Compare the three API specs and update the docs.',
    'instructionDigest':
        'b1f6dfbe083cee4dac7f9e25132d7aa50603c1c6ca761ceb0f6a558da47a7c48',
    'reason': 'Three specs disagree',
    'estimateMicros': 300000,
    'remainingMicros': 15800000,
    'state': 'pending',
    'createdAt': at(9),
  };

  Map<String, Object?> budget = {
    'id': 'b1',
    'potId': 'p-butler',
    'window': 'month',
    'amountMicros': 10000000,
    'reason': 'Two more comparison runs',
    'state': 'approved',
    'createdAt': at(9),
  };

  Map<String, Object?> work = {
    'id': 'w1',
    'potId': 'p-tester',
    'sessionId': 's-nightly',
    'workspaceId': 'ci:pirc',
    'title': 'Check the nightly test',
    'state': 'open',
  };

  Map<String, Object?> handover = {
    'id': 'h1',
    'fromPotId': 'p-butler',
    'to': {'kind': 'user'},
    'proposedBy': 'pot',
    'reason': 'You review the release notes yourself',
    'state': 'proposed',
    'revision': 3,
    'items': [
      {'kind': 'responsibility', 'ref': 'r1', 'label': 'Release notes'},
    ],
  };

  Map<String, Object?> root = {
    'id': 'root1',
    'initiatorPot': 'p-butler',
    'state': 'suspended',
    'lastProgressAt': at(8, 30),
    'wakesSinceProgress': 12,
    'messagesSinceProgress': 30,
  };

  /// The posted message's reply; [refused] wakes come with it.
  List<Map<String, Object?>> refused = [];

  Map<String, Object?> get thread => threadJson(
    't-butler',
    pots: ['p-butler'],
    unread: unread,
    last: lastJson('', at(9)),
  )..['lastSeq'] = messages.isEmpty ? 0 : messages.last['seq'];

  @override
  FakeGateway install([FakeGateway? gateway]) {
    final g = super.install(gateway);
    g.json['GET /api/pots/p-butler'] = (_) => {'pot': fullPotJson(pots.first)};
    g.json['GET /api/pots/p-butler/thread'] = (_) => {'thread': thread};
    g.json['GET /api/threads/t-butler'] = (_) => {'thread': thread};
    g.json['GET /api/threads/t-butler/messages'] = (request) {
      final before = int.tryParse(request.query['before'] ?? '');
      return {
        'messages': before == null ? messages : older[before] ?? const [],
      };
    };
    g.json['POST /api/threads/t-butler/read'] = (_) => <String, Object?>{};
    g.json['POST /api/threads/t-butler/messages'] = (request) {
      final body = (request.json! as Map)['body'] as String;
      final message = messageJson(
        (messages.last['seq']! as int) + 1,
        body,
        authorKind: 'user',
        createdAt: at(10, 59),
      );
      messages.add(message);
      return {
        'message': message,
        'woken': refused.isEmpty ? ['p-butler'] : const [],
        'refused': refused,
      };
    };
    g.json['GET /api/model-approvals/a1'] = (_) => {'approval': approval};
    g.json['GET /api/budget-requests/b1'] = (_) => {'budgetRequest': budget};
    g.json['GET /api/pot-works/w1'] = (_) => {'work': work};
    g.json['GET /api/handovers/h1'] = (_) => {'handover': handover};
    g.json['GET /api/causal-roots/root1'] = (_) => {'causalRoot': root};
    return g;
  }
}

/// A pot's `combination` holding all three legs and acting unattended
/// (plans/security.md, Step 5).
Map<String, Object?> combinationJson({bool confirmed = false}) => {
  'externalReading': true,
  'sensitiveAccess': true,
  'effectOrOutbound': true,
  'unattended': true,
  'needsConfirmation': true,
  'confirmed': confirmed,
};

/// The Gateway's refusal of a save or create whose combination was not
/// confirmed.
ApiResponse combinationRefusal() => reply(409, {
  'error': {
    'code': 'combination_unconfirmed',
    'message': 'Confirm this combination to save it.',
    'details': {'combination': combinationJson()},
  },
});

/// E12, E13, E24: Butler in full (personality, two responsibilities,
/// observing one project, DMs from two pots, Sonnet adjusting by itself,
/// a review every 2 days), five activity rows, two memory notes and the
/// models. The PATCH, pause, resume and forget routes change the pot as
/// the Gateway does (each change moves the revision on); [conflictOnce]
/// answers the next PATCH with a 409 after another device's change.
class PotProfileFixture extends ConversationFixture {
  PotProfileFixture() {
    pots[0]['work'] = {
      'intro': 'Manager: sorts your to-dos and gives work to the right pots',
    };
  }

  late Map<String, Object?> pot = {
    ...pots.first,
    'revision': 7,
    'profile': {
      'name': 'Butler',
      'avatarColor': 1,
      'personality':
          'Brief, conclusion first. Reminds you without pushing. Asks you '
          'when unsure instead of guessing.',
    },
    'work': {
      'intro': 'Manager: sorts your to-dos and gives work to the right pots',
      'description':
          'Looks at what needs your decision first; picks pots with just '
          'enough permissions; doesn\'t edit files.',
      'responsibilities': [
        {
          'title': 'Sort your decisions every morning',
          'detail': '09:00 · summary',
        },
        {
          'title': 'Watch for stuck work in pirc mobile',
          'detail': 'Suggests something when one is stuck over 30 minutes',
        },
      ],
    },
    'permissions': {
      'reach': 'observe',
      'observe': [
        {'kind': 'workspace', 'ref': 'laptop:pirc', 'lead': false},
      ],
      'dm': {
        'send': 'all',
        'receive': 'selected',
        'sendTo': <String>[],
        'receiveFrom': ['p-tester', 'p-research'],
      },
      'workLocations': <Object?>[],
      'maxConcurrentWorks': 2,
      'budgetMoneyMonthMicros': 20000000,
      'budgetTokensDay': 2000000,
    },
    'models': {
      'main': {'provider': 'anthropic', 'model': 'claude-sonnet'},
      'fallbacks': <Object?>[],
      'thinking': 'medium',
      'thinkingAuto': true,
      'workModels': <Object?>[],
    },
    'autonomy': {'intervalS': 172800},
  };

  List<Map<String, Object?>> activity = [
    _activity(
      'e1',
      'awaiting_approval',
      at(10, 45),
      'Wants to open work '
          'with Claude Opus: compare three API specs',
    ),
    _activity(
      'e2',
      'assign',
      at(10, 40),
      'Check the nightly test: find '
          'the cause first, don\'t change code.',
      to: 'p-tester',
    ),
    _activity(
      'e3',
      'assign',
      at(10, 31),
      'You asked whether split view '
          'on iPad has keyboard problems; please look.',
      to: 'p-research',
    ),
    _activity(
      'e4',
      'awaiting_confirm',
      at(9, 20),
      'Proposed handing '
          '“Watch for stuck work in pirc mobile” to Tester',
    ),
    _activity(
      'e5',
      'dm',
      at(9),
      'Good morning. Last night\'s nightly had '
          '3 failures; Tester is already looking.',
      user: true,
    ),
  ];

  /// Oldest first: a note from before provenance (no `writtenAt`), one
  /// written in a run the user started and promoted, and one an event's run
  /// wrote after reading outside content and wrote again later.
  List<Map<String, Object?>> notes = [
    {
      'id': 'n0',
      'content': 'The Mobile team meets on Mondays.',
      'revision': 1,
      'createdAt': at(16, 0, 3),
      'updatedAt': at(16, 0, 3),
      'trust': 'clean',
      'origin': 'unknown',
      'wakeId': null,
      'promoted': false,
    },
    {
      'id': 'n1',
      'content': 'The user reads summaries at 09:00 and prefers lists.',
      'revision': 1,
      'createdAt': at(8),
      'updatedAt': at(8),
      'writtenAt': at(8),
      'trust': 'clean',
      'origin': 'user',
      'wakeId': 'wake-1',
      'promoted': true,
    },
    {
      'id': 'n2',
      'content':
          'Tester handles CI failures; Researcher answers with '
          'sources.',
      'revision': 1,
      'createdAt': at(8, 30),
      'updatedAt': at(9, 15),
      'writtenAt': at(9, 15),
      'trust': 'external',
      'origin': 'event',
      'wakeId': 'wake-2',
      'promoted': false,
    },
  ];

  /// Answers the next note change with 409, as if another device had
  /// changed the note.
  bool memoryConflictOnce = false;

  /// The PATCH bodies, in order.
  final patches = <Map<String, Object?>>[];

  /// Answers the next PATCH with 409 and moves the revision on, as if
  /// another device had saved.
  bool conflictOnce = false;

  /// Refuses a save of permissions, autonomy or trust without
  /// `confirmCombination`, as the Gateway does for a pot whose capability
  /// combination needs confirmation (plans/security.md, Step 5).
  bool refuseCombination = false;

  static Map<String, Object?> _activity(
    String id,
    String kind,
    int time,
    String summary, {
    String? to,
    bool user = false,
  }) => {
    'id': id,
    'kind': kind,
    'potId': 'p-butler',
    'potName': 'Butler',
    'potAvatarColor': 1,
    'at': time,
    'counterpart': ?(to != null
        ? {'kind': 'pot', 'id': to}
        : user
        ? {'kind': 'user'}
        : null),
    'summary': summary,
    'refs': <String, Object?>{},
  };

  Map<String, Object?> _bump(Map<String, Object?> changes) {
    pot = {...pot, ...changes, 'revision': (pot['revision']! as int) + 1};
    pots[0] = {
      ...pots[0],
      if (changes['state'] != null) 'state': changes['state'],
    };
    return {'pot': pot};
  }

  @override
  FakeGateway install([FakeGateway? gateway]) {
    final g = super.install(gateway);
    g.json['GET /api/pots/p-butler'] = (_) => {'pot': pot};
    g.json['PATCH /api/pots/p-butler'] = (request) {
      final body = (request.json! as Map).cast<String, Object?>();
      patches.add(body);
      if (conflictOnce) {
        conflictOnce = false;
        _bump({});
        return apiError(
          409,
          'revision_conflict',
          'The pot changed; reload it and try again',
        );
      }
      if (body['revision'] != pot['revision']) {
        return apiError(409, 'revision_conflict', 'stale');
      }
      final decides = [
        'permissions',
        'autonomy',
        'trust',
      ].any(body.containsKey);
      if (refuseCombination && decides && body['confirmCombination'] != true) {
        return combinationRefusal();
      }
      return _bump(
        {...body}
          ..remove('revision')
          ..remove('confirmCombination'),
      );
    };
    g.json['POST /api/pots/p-butler/pause'] = (request) {
      patches.add({'pause': request.json});
      return _bump({'state': 'paused'});
    };
    g.json['POST /api/pots/p-butler/resume'] = (request) {
      patches.add({'resume': request.json});
      return _bump({'state': 'active'});
    };
    g.json['GET /api/activity'] = (_) => {'activity': activity};
    g.json['GET /api/pots/p-butler/memory'] = (_) => {
      'notes': notes,
      'budget': 8000,
    };
    // The note routes check `baseRevision` as the Gateway does.
    g.routes.add((request) {
      const prefix = '/api/pots/p-butler/memory/';
      if (!request.path.startsWith(prefix)) return null;
      final rest = request.path.substring(prefix.length);
      final promote = rest.endsWith('/promote');
      final id = promote ? rest.substring(0, rest.length - 8) : rest;
      final index = notes.indexWhere((note) => note['id'] == id);
      if (index < 0) return apiError(404, 'not_found', 'No such note');
      final note = notes[index];
      final body = request.json is Map
          ? (request.json! as Map).cast<String, Object?>()
          : const <String, Object?>{};
      final base = switch (request.method) {
        'DELETE' => int.tryParse(request.query['baseRevision'] ?? ''),
        _ => body['baseRevision'] as int?,
      };
      if (memoryConflictOnce || (base != null && base != note['revision'])) {
        memoryConflictOnce = false;
        notes[index] = {...note, 'revision': (note['revision']! as int) + 1};
        return apiError(409, 'revision_conflict', 'The note changed');
      }
      switch ((request.method, promote)) {
        case ('DELETE', false):
          notes = [
            for (final n in notes)
              if (n['id'] != id) n,
          ];
          return reply(204);
        case ('PUT', false):
          final changed = {
            ...note,
            'content': body['content'],
            'revision': (note['revision']! as int) + 1,
            // The user's edit leaves the pot's write time.
            'updatedAt': at(10, 50),
          };
          notes[index] = changed;
          return reply(200, {'note': changed});
        case ('POST', true):
          final changed = {...note, 'promoted': body['promoted'] == true};
          notes[index] = changed;
          return reply(200, {'note': changed});
      }
      return null;
    });
    g.json['GET /api/models'] = (_) => {
      'models': [
        {
          'provider': 'anthropic',
          'id': 'claude-sonnet',
          'name': 'Claude Sonnet',
          'reasoning': true,
          'thinkingLevels': ['low', 'medium', 'high', 'max'],
        },
        {
          'provider': 'anthropic',
          'id': 'claude-opus',
          'name': 'Claude Opus',
          'reasoning': true,
          'thinkingLevels': ['low', 'medium', 'high', 'xhigh', 'max'],
        },
      ],
      'defaultModel': {
        'provider': 'anthropic',
        'id': 'claude-sonnet',
        'thinking': 'medium',
      },
    };
    return g;
  }
}

/// E14–E17: Butler holds two responsibilities, a follow-up, a work and the
/// Mobile team's host role. Researcher (observing) and Tester (may start
/// work) can take them; Travel buddy is left out so the receivers are E14's.
/// The handover, preview and retire routes answer as the Gateway does
/// (`handover.rs` fit, `retire.rs` dropped and the preview's sentences),
/// and record their bodies.
class HandoverFixture extends PotProfileFixture {
  HandoverFixture() {
    pots = [
      pots[0],
      pots[2],
      {
        ...pots[1],
        'budgetLeft': {'tokens': 1200000},
      },
      pots[4],
    ];
    messages.add(
      messageJson(
        6,
        '',
        authorKind: 'system',
        card: {'kind': 'handover', 'handoverId': 'h1'},
      ),
    );
    handover = {
      'id': 'h1',
      'fromPotId': 'p-butler',
      'to': {'kind': 'pot', 'potId': 'p-tester'},
      'proposedBy': 'pot',
      'reason': 'Tester already watches the nightly runs',
      'state': 'proposed',
      'revision': 3,
      'items': [
        {
          'kind': 'responsibility',
          'ref': 'r2',
          'label': 'Watch for stuck work in pirc mobile',
          'fit': 'ok',
        },
      ],
    };
  }

  /// Adds the thread of a deleted pot whose host has not cleaned up.
  Map<String, Object?> addCleanupThread() {
    final gone = <String, Object?>{
      'id': 't-gone',
      'kind': 'direct',
      'name': 'Scribe',
      'pots': <Object?>[],
      'lastSeq': 0,
      'updatedAt': at(10, 30),
      'revision': 1,
      'unread': 0,
      'cleanupPending': true,
    };
    threads.add(gone);
    return gone;
  }

  List<Map<String, Object?>> held = [
    {
      'kind': 'responsibility',
      'ref': 'r1',
      'label': 'Sort your decisions every morning',
    },
    {
      'kind': 'responsibility',
      'ref': 'r2',
      'label': 'Watch for stuck work in pirc mobile',
    },
    {
      'kind': 'reminder',
      'ref': 'rem1',
      'label': 'Start “Tidy the API docs” after task A',
    },
    {'kind': 'work', 'ref': 'w-sched', 'label': 'Tidy the schedule report'},
    {'kind': 'group_host', 'ref': 't-mobile', 'label': 'Mobile team'},
  ];

  /// Created handovers, by ID.
  final created = <String, Map<String, Object?>>{};

  /// Bodies of POST /api/handovers, …/confirm, …/reject, the previews and
  /// the retire, in order.
  final handoverBodies = <Map<String, Object?>>[];
  final confirms = <String, Object?>{};
  final rejects = <String>[];
  final previews = <Map<String, Object?>>[];
  final retires = <Map<String, Object?>>[];

  /// Answers the next confirm with this refusal.
  ApiResponse? confirmRefusal;

  /// Answers the next retire with this refusal.
  ApiResponse? retireRefusal;

  /// The usable consents the handover card and the retire preview name.
  List<Map<String, Object?>> consents = [];

  /// Whether Mobile team has another member who could host it, so that the
  /// preview blocks leaving it without a host (`retire.rs`).
  bool groupNeedsHost = false;

  /// Only a proposed handover names them, as the Gateway does.
  Map<String, Object?> _withConsents(Map<String, Object?> handover) =>
      handover['state'] == 'proposed'
      ? {...handover, 'consents': consents}
      : handover;

  static const _names = {'p-research': 'Researcher', 'p-tester': 'Tester'};

  /// An item's fit at a receiver, as `handover.rs` decides it for these
  /// pots: Researcher observes, so Butler's responsibilities narrow there
  /// and it may not open work; Tester may start work where it runs.
  static (String, String?) fitAt(Map<String, Object?> item, Object? to) {
    final target = (to! as Map).cast<String, Object?>();
    final kind = item['kind'];
    if (target['kind'] == 'user') {
      return switch (kind) {
        'work' => ('ok', null),
        'responsibility' => (
          'stop',
          'The user does not hold a pot\'s responsibilities',
        ),
        'reminder' => ('stop', 'The reminder ends'),
        _ => ('stop', 'A group is hosted by a pot'),
      };
    }
    final pot = target['potId'];
    final name = _names[pot] ?? '';
    if (pot == 'p-research') {
      if (kind == 'responsibility' && item['ref'] == 'r1') {
        return ('narrowed', '$name may do less');
      }
      if (kind == 'work') return ('stop', '$name may not work there');
    }
    return ('ok', null);
  }

  static String _dropped(Object? kind, Object? mode) => switch (kind) {
    'responsibility' =>
      mode == 'archive' ? 'stays with the archived pot' : 'is removed',
    'reminder' => 'is cancelled',
    'work' => 'goes on without a pot; you take it over',
    _ => 'the group has no host',
  };

  Map<String, Object?> _preview(Map<String, Object?> body) {
    final targets = [
      for (final target in (body['targets'] as List? ?? const []))
        (target as Map).cast<String, Object?>(),
    ];
    final mode = body['mode'];
    final hostKept = targets.any(
      (t) => t['kind'] == 'group_host' && (t['to']! as Map)['kind'] == 'pot',
    );
    return {
      'blocked': [
        if (groupNeedsHost && !hostKept)
          {
            'kind': 'group_host',
            'ref': 't-mobile',
            'label': 'Mobile team',
            'reason': 'Choose a new host for the group first',
          },
      ],
      'mode': mode,
      'consents': consents,
      'revision': pot['revision'],
      'items': [
        for (final item in held)
          () {
            final target = targets.firstWhere(
              (t) => t['kind'] == item['kind'] && t['ref'] == item['ref'],
              orElse: () => {
                'to': {'kind': 'none'},
              },
            );
            final to = target['to'];
            if ((to! as Map)['kind'] == 'none') {
              return {
                ...item,
                'to': to,
                'fit': 'stop',
                'reason': _dropped(item['kind'], mode),
              };
            }
            final (fit, reason) = fitAt(item, to);
            return {...item, 'to': to, 'fit': fit, 'reason': reason};
          }(),
      ],
      'stops': [
        '2 waiting messages and events are dropped',
        if (mode == 'archive')
          'Butler takes no wakes and does nothing until restored'
        else
          'Its session, memory, personality and settings are deleted',
      ],
      'kept': [
        'Its activity and its messages in threads, with its name, until '
            'your retention removes them',
        if (mode == 'archive')
          'Its personality, settings and memory; restoring does not take '
              'handed-over items back',
      ],
    };
  }

  Map<String, Object?> _decided(String id, String state) {
    final current = id == 'h1' ? handover : created[id]!;
    final next = {
      ...current,
      'state': state,
      'revision': (current['revision']! as int) + 1,
    };
    if (id == 'h1') {
      handover = next;
    } else {
      created[id] = next;
    }
    return {'handover': next};
  }

  @override
  FakeGateway install([FakeGateway? gateway]) {
    final g = super.install(gateway);
    g.json['GET /api/pots/p-butler/held'] = (_) => {'items': held};
    g.json['GET /api/pots/p-research'] = (_) => {
      'pot': fullPotJson(pots[1], reach: 'observe'),
    };
    g.json['GET /api/pots/p-tester'] = (_) => {
      'pot': fullPotJson(pots[2], reach: 'work'),
    };
    g.json['GET /api/handovers/h1'] = (_) => {
      'handover': _withConsents(handover),
    };
    g.json['POST /api/handovers'] = (request) {
      final body = (request.json! as Map).cast<String, Object?>();
      handoverBodies.add(body);
      final id = 'h${created.length + 2}';
      final refs = [for (final ref in body['items']! as List) (ref as Map)];
      created[id] = {
        'id': id,
        'fromPotId': body['fromPotId'],
        'to': body['to'],
        'proposedBy': 'user',
        'reason': '',
        'state': 'proposed',
        'revision': 1,
        'items': [
          for (final item in held)
            if (refs.any(
              (r) => r['kind'] == item['kind'] && r['ref'] == item['ref'],
            ))
              () {
                final (fit, reason) = fitAt(item, body['to']);
                return {...item, 'fit': fit, 'reason': ?reason};
              }(),
        ],
      };
      return {'handover': created[id]};
    };
    g.routes.add((request) {
      const prefix = '/api/handovers/';
      if (!request.path.startsWith(prefix)) return null;
      final rest = request.path.substring(prefix.length).split('/');
      final id = rest.first;
      if (request.method == 'GET' && rest.length == 1) {
        final found = id == 'h1' ? handover : created[id];
        return found == null
            ? apiError(404, 'not_found', 'Handover not found')
            : reply(200, {'handover': _withConsents(found)});
      }
      if (request.method != 'POST' || rest.length != 2) return null;
      if (rest[1] == 'confirm') {
        confirms[id] = request.json;
        final refusal = confirmRefusal;
        if (refusal != null) {
          confirmRefusal = null;
          return refusal;
        }
        return reply(200, _decided(id, 'applied'));
      }
      if (rest[1] == 'reject') {
        rejects.add(id);
        return reply(200, _decided(id, 'rejected'));
      }
      return null;
    });
    g.json['POST /api/pots/p-butler/retire/preview'] = (request) {
      final body = (request.json! as Map).cast<String, Object?>();
      previews.add(body);
      return _preview(body);
    };
    g.json['POST /api/pots/p-butler/retire'] = (request) {
      final body = (request.json! as Map).cast<String, Object?>();
      retires.add(body);
      final refusal = retireRefusal;
      if (refusal != null) {
        retireRefusal = null;
        return refusal;
      }
      if (body['mode'] == 'archive') {
        pots[0] = {...pots[0], 'state': 'archived'};
        pot = {...pot, 'state': 'archived'};
        return {'pot': pot, 'deleted': false, 'handovers': <Object?>[]};
      }
      pots.removeAt(0);
      return {'deleted': true, 'handovers': <Object?>[]};
    };
    return g;
  }
}

/// E32–E35: "Mobile team" (`t-mobile`) with Butler hosting Researcher and
/// Tester; the E33 messages (a question, Butler's answer, the handoff
/// line, Researcher's answer, the user's message to Tester, Tester's
/// reply with its work card). Each member reads in full (its reach and
/// budget). Posting, the read position, creating, editing (the PATCH
/// moves the revision on; [conflictOnce] answers the next one 409 after
/// another device's change) and deleting change the fixture as the
/// Gateway does.
class GroupFixture extends ChatFixture {
  GroupFixture() {
    pots[0]['budgetLeft'] = {'moneyMicros': 15800000, 'tokens': 1200000};
    pots[1]['status'] = 'idle';
    pots[1]['budgetLeft'] = {'tokens': 1200000};
    pots[2]['budgetLeft'] = {'moneyMicros': 4000000, 'tokens': 1500000};
    group = threads[1];
  }

  late Map<String, Object?> group;

  late List<Map<String, Object?>> messages = [
    messageJson(
      1,
      'Before the login page is fixed, will iPad split view have the '
      'same problem?',
      authorKind: 'user',
      createdAt: at(10, 20),
      threadId: 't-mobile',
    ),
    messageJson(
      2,
      "This needs a look at how Flutter behaves; I'll ask Researcher.",
      authorId: 'p-butler',
      createdAt: at(10, 21),
      threadId: 't-mobile',
    ),
    messageJson(
      3,
      'Butler handed it to Researcher · it uses its own permissions',
      authorKind: 'system',
      createdAt: at(10, 21),
      threadId: 't-mobile',
    ),
    messageJson(
      4,
      'Will update: viewInsets changes in split view. But the iPad '
      'floating keyboard reports 0, which needs its own handling.',
      authorId: 'p-research',
      createdAt: at(10, 30),
      threadId: 't-mobile',
    ),
    {
      ...messageJson(
        5,
        'add a test for the iPad floating keyboard',
        authorKind: 'user',
        createdAt: at(10, 32),
        threadId: 't-mobile',
      ),
      'mentions': ['p-tester'],
    },
    messageJson(
      6,
      'OK, I opened a work.',
      authorId: 'p-tester',
      createdAt: at(10, 34),
      threadId: 't-mobile',
    ),
    messageJson(
      7,
      '',
      authorKind: 'system',
      createdAt: at(10, 34),
      threadId: 't-mobile',
      card: {'kind': 'work', 'workId': 'w2', 'sessionId': 's-ipad'},
    ),
  ];

  /// What each member may do (`GET /api/pots/{id}`).
  Map<String, Map<String, Object?>> get full => {
    'p-butler': fullPotJson(pots[0], reach: 'work'),
    'p-tester': fullPotJson(pots[1], reach: 'work', moneyMicros: null),
    'p-research': fullPotJson(pots[2], reach: 'observe', moneyMicros: 5000000),
    'p-travel': fullPotJson(pots[3], reach: 'answer'),
  };

  /// Bodies of the requests, by kind.
  final posts = <Map<String, Object?>>[];
  final creates = <Map<String, Object?>>[];
  final patches = <Map<String, Object?>>[];
  int deletes = 0;

  /// The posted message's refused wakes.
  List<Map<String, Object?>> refused = [];

  /// The next create, post or patch answers this instead.
  ApiResponse? createRefusal;
  ApiResponse? postRefusal;
  ApiResponse? patchRefusal;

  /// The next PATCH finds the group changed by another device: the name
  /// changes and the revision moves on, then it answers 409.
  bool conflictOnce = false;

  Map<String, Object?> get thread => {
    ...group,
    'lastSeq': messages.isEmpty ? 0 : messages.last['seq'],
  };

  @override
  FakeGateway install([FakeGateway? gateway]) {
    final g = super.install(gateway);
    for (final MapEntry(key: id, value: pot) in full.entries) {
      g.json['GET /api/pots/$id'] = (_) => {'pot': pot};
    }
    g.json['GET /api/threads/t-mobile'] = (_) => threads.contains(group)
        ? {'thread': thread}
        : apiError(404, 'not_found', 'No such thread');
    g.json['GET /api/threads/t-mobile/messages'] = (request) => {
      'messages': request.query['before'] == null ? messages : const [],
    };
    g.json['POST /api/threads/t-mobile/read'] = (_) => <String, Object?>{};
    g.json['GET /api/pot-works/w2'] = (_) => {
      'work': {
        'id': 'w2',
        'potId': 'p-tester',
        'sessionId': 's-ipad',
        'workspaceId': 'ci:pirc',
        'title': 'Add the iPad floating keyboard test',
        'state': 'open',
      },
    };
    g.json['POST /api/threads/t-mobile/messages'] = (request) {
      final body = (request.json! as Map).cast<String, Object?>();
      posts.add(body);
      final refusal = postRefusal;
      if (refusal != null) {
        postRefusal = null;
        return refusal;
      }
      final message = {
        ...messageJson(
          (messages.last['seq']! as int) + 1,
          body['body']! as String,
          authorKind: 'user',
          createdAt: at(10, 59),
          threadId: 't-mobile',
        ),
        'mentions': body['mentions'] ?? const <String>[],
        'all': body['all'] ?? false,
      };
      messages.add(message);
      return {
        'message': message,
        'woken': ['p-butler'],
        'refused': refused,
      };
    };
    g.json['PATCH /api/threads/t-mobile'] = (request) {
      final body = (request.json! as Map).cast<String, Object?>();
      patches.add(body);
      if (conflictOnce) {
        conflictOnce = false;
        group['name'] = 'Mobile crew';
        group['revision'] = (group['revision']! as int) + 1;
        return apiError(409, 'revision_conflict', 'The group changed');
      }
      final refusal = patchRefusal;
      if (refusal != null) {
        patchRefusal = null;
        return refusal;
      }
      if (body['revision'] != group['revision']) {
        return apiError(409, 'revision_conflict', 'The group changed');
      }
      for (final key in ['name', 'avatarColor', 'avatarImage', 'hostPotId']) {
        if (body.containsKey(key)) group[key] = body[key];
      }
      if (body['memberPotIds'] case final List<Object?> ids) {
        group['pots'] = [...ids];
      }
      group['revision'] = (group['revision']! as int) + 1;
      return {'thread': thread};
    };
    g.json['DELETE /api/threads/t-mobile'] = (_) {
      deletes++;
      threads.remove(group);
      return <String, Object?>{};
    };
    g.json['POST /api/threads'] = (request) {
      final body = (request.json! as Map).cast<String, Object?>();
      creates.add(body);
      final refusal = createRefusal;
      if (refusal != null) {
        createRefusal = null;
        return refusal;
      }
      final made = threadJson(
        't-new',
        kind: 'group',
        name: body['name']! as String,
        pots: [...(body['memberPotIds']! as List).cast<String>()],
        hostPotId: body['hostPotId'] as String?,
        avatarColor: body['avatarColor'] as int?,
        updatedAt: at(10, 59),
      );
      threads.add(made);
      return {'thread': made};
    };
    g.json['GET /api/threads/t-new'] = (_) => {
      'thread': threads.firstWhere((t) => t['id'] == 't-new'),
    };
    g.json['GET /api/threads/t-new/messages'] = (_) => {
      'messages': <Object?>[],
    };
    return g;
  }
}
