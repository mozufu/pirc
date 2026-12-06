import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

/// A client whose every request is answered with [json] and [status].
(ApiClient, FakeTransport) _answering(Object? json, {int status = 200}) {
  final transport = FakeTransport(onSend: (_) async => reply(status, json));
  return (ApiClient(transport), transport);
}

Map<String, Object?> _pot({Map<String, Object?> extra = const {}}) => {
  'id': 'pot1',
  'state': 'active',
  'revision': 4,
  'profile': {'name': 'Ada', 'avatarColor': 3, 'personality': ''},
  'work': {'intro': '', 'description': '', 'responsibilities': <Object?>[]},
  'permissions': {
    'reach': 'answer',
    'observe': <Object?>[],
    'dm': {'send': 'all', 'receive': 'all'},
    'workLocations': <Object?>[],
    'maxConcurrentWorks': 2,
    'budgetMoneyMonthMicros': 20000000,
    'budgetTokensDay': 2000000,
  },
  'models': {
    'main': {'provider': 'anthropic', 'model': 'opus'},
    'fallbacks': <Object?>[],
    'thinking': 'high',
    'thinkingAuto': false,
    'workModels': <Object?>[],
  },
  'autonomy': {'intervalS': 86400},
  ...extra,
};

Map<String, Object?> _approval({Map<String, Object?> extra = const {}}) => {
  'id': 'eappr1',
  'potId': 'pot1',
  'sessionId': 'sess9',
  'op': 'bash',
  'argsPreview': '{"command":"git push"}',
  'argsDigest': 'dg1',
  'target': 'bash:git push -> remote origin',
  'effectClass': 'irreversible_or_outbound',
  'trust': 'external',
  'origin': 'user',
  'userAsked': true,
  'causalRoot': 'root1',
  'reason': null,
  'usesBrowserProfile': false,
  'keepsBrowserLogins': false,
  'state': 'pending',
  'denyReason': null,
  'grant': null,
  'createdAt': 10,
  'answeredAt': null,
  'usedAt': null,
  ...extra,
};

void main() {
  group('pot trust', () {
    test('a pot reads its trust settings and its context trust', () {
      final pot = Pot.fromJson(
        _pot(
          extra: {
            'trust': {
              'preset': 'strict',
              'outboundAllowlist': ['https://docs.rs/'],
            },
            'contextTrust': 'external',
            'contextExternalSince': 500,
            'contextStartedAt': 100,
          },
        ),
      );
      expect(pot.trust.preset, 'strict');
      expect(pot.trust.outboundAllowlist, ['https://docs.rs/']);
      expect(pot.external, isTrue);
      expect(pot.contextExternalSince, 500);
      expect(pot.contextStartedAt, 100);
      expect(pot.trust.keepBrowserLogins, isFalse);
      expect(pot.input.toJson()['trust'], {
        'preset': 'strict',
        'outboundAllowlist': ['https://docs.rs/'],
        'keepBrowserLogins': false,
      });

      final summary = PotSummary.fromJson(
        _pot(extra: {'contextTrust': 'external', 'contextExternalSince': 7}),
      );
      expect(summary.external, isTrue);
      expect(summary.contextExternalSince, 7);
    });

    test('a pot without the fields is Standard, and its unknown context '
        'counts as external', () {
      final pot = Pot.fromJson(_pot());
      expect(pot.trust.preset, 'standard');
      expect(pot.trust.outboundAllowlist, isEmpty);
      expect(pot.trust.keepBrowserLogins, isFalse);
      expect(pot.contextTrust, 'external');
      expect(pot.external, isTrue);
      expect(PotSummary.fromJson(_pot()).external, isTrue);
      expect(const PotSummary(id: 'p', name: 'P').external, isTrue);
      expect(
        PotSummary.fromJson(_pot(extra: {'contextTrust': 'clean'})).external,
        isFalse,
      );
    });

    test('the trust section is saved with the revision', () async {
      final (api, transport) = _answering({'pot': _pot()});
      await PotsApi(api).update(
        'pot1',
        revision: 4,
        trust: const PotTrust(
          preset: 'trusted',
          outboundAllowlist: ['https://example.com/'],
          keepBrowserLogins: true,
        ),
      );
      final request = transport.requests.single;
      expect(request.method, 'PATCH');
      expect(request.path, '/api/pots/pot1');
      expect(request.json, {
        'revision': 4,
        'trust': {
          'preset': 'trusted',
          'outboundAllowlist': ['https://example.com/'],
          'keepBrowserLogins': true,
        },
      });
    });

    test('a new pot sends its trust', () {
      const input = PotInput(
        profile: PotProfile(name: 'Ada'),
        work: PotWorkSection(),
        permissions: PotPermissions(),
        models: PotModels(
          main: PotModelChoice(provider: 'anthropic', model: 'opus'),
        ),
        trust: PotTrust(preset: 'strict'),
      );
      expect(input.toJson()['trust'], {
        'preset': 'strict',
        'outboundAllowlist': <String>[],
        'keepBrowserLogins': false,
      });
      expect(
        (const PotInput(
          profile: PotProfile(name: 'Ada'),
          work: PotWorkSection(),
          permissions: PotPermissions(),
          models: PotModels(
            main: PotModelChoice(provider: 'anthropic', model: 'opus'),
          ),
        )).toJson()['trust'],
        {
          'preset': 'standard',
          'outboundAllowlist': <String>[],
          'keepBrowserLogins': false,
        },
      );
    });

    test('a pot that keeps its browser logins reads back so', () {
      final pot = Pot.fromJson(
        _pot(
          extra: {
            'trust': {
              'preset': 'standard',
              'outboundAllowlist': <String>[],
              'keepBrowserLogins': true,
            },
          },
        ),
      );
      expect(pot.trust.keepBrowserLogins, isTrue);
    });

    test('reset trust posts the revision only', () async {
      final (api, transport) = _answering({
        'pot': _pot(extra: {'contextTrust': 'clean', 'revision': 5}),
      });
      final pot = await PotsApi(api).resetTrust('pot 1', revision: 4);
      final request = transport.requests.single;
      expect(request.method, 'POST');
      expect(request.path, '/api/pots/pot%201/reset-trust');
      expect(request.json, {'revision': 4});
      expect(pot.revision, 5);
      expect(pot.external, isFalse);
    });

    test('allowlist entries are normalized as the Gateway does', () {
      expect(
        normalizeOutboundEntry('  https://Docs.RS/Serde?Q=1 '),
        'https://docs.rs/Serde?Q=1',
      );
      expect(
        normalizeOutboundEntry('https://example.com'),
        'https://example.com',
      );
      for (final refused in [
        'http://example.com/',
        'https://',
        'https:///path',
        'https://user@example.com/',
        'https://example.com/#top',
        'https://exa mple.com/',
        'https://example.com/\u0007',
        'https://example.com/${'a' * 600}',
        'example.com',
      ]) {
        expect(normalizeOutboundEntry(refused), isNull, reason: refused);
      }
      expect(
        normalizeOutboundAllowlist([
          'https://b.example/',
          'https://A.example/',
          'https://a.example/',
        ]),
        ['https://a.example/', 'https://b.example/'],
      );
      expect(normalizeOutboundAllowlist(['https://a/', 'ftp://b/']), isNull);
    });

    test('allowlist trimming and order match the Gateway (Rust)', () {
      // Rust's trim takes only White_Space: a BOM stays and is refused.
      expect(normalizeOutboundEntry('\uFEFFhttps://a.example/'), isNull);
      expect(normalizeOutboundEntry('https://a.example/\uFEFF'), isNotNull);
      expect(
        normalizeOutboundEntry('\u3000\u2003https://a.example/\u0085\n'),
        'https://a.example/',
      );
      // Control characters (Cc) inside are refused, U+00A0 as whitespace.
      expect(normalizeOutboundEntry('https://a.example/\u0080x'), isNull);
      expect(normalizeOutboundEntry('https://a.example/\u00a0x'), isNull);
      // Sorted by UTF-8 bytes as Rust and SQLite sort, not UTF-16 units.
      const emoji = 'https://a.example/\u{1F600}';
      const fullwidth = 'https://a.example/\uFF5E';
      expect(normalizeOutboundAllowlist([emoji, fullwidth]), [
        fullwidth,
        emoji,
      ]);
      expect(compareUtf8(fullwidth, emoji), lessThan(0));
      expect(fullwidth.compareTo(emoji), greaterThan(0));
      expect(
        normalizeOutboundAllowlist([
          for (var i = 0; i <= maxOutboundEntries; i++) 'https://h$i/',
        ]),
        isNull,
      );
    });

    test('records carry the trust they were made at', () {
      expect(
        PotNote.fromJson({
          'id': 'n',
          'content': 'x',
          'trust': 'external',
        }).trust,
        'external',
      );
      expect(
        PotWork.fromJson({'id': 'w', 'trust': 'external'}).trust,
        'external',
      );
      expect(NotedBy.fromJson({'potId': 'p', 'trust': 'clean'}).trust, 'clean');
      expect(
        ModelApproval.fromJson({
          'id': 'a',
          'contextTrust': 'external',
        }).contextTrust,
        'external',
      );
      expect(
        BudgetRequest.fromJson({
          'id': 'b',
          'contextTrust': 'external',
        }).contextTrust,
        'external',
      );
      expect(
        Handover.fromJson({
          'id': 'h',
          'to': {'kind': 'user'},
          'contextTrust': 'external',
        }).contextTrust,
        'external',
      );
      final message = ThreadMessage.fromJson({
        'id': 'm',
        'authorKind': 'pot',
        'senderTrust': 'external',
        'card': {'kind': 'effect_approval', 'approvalId': 'eappr1'},
      });
      expect(message.senderTrust, 'external');
      expect(message.card, isA<EffectApprovalCard>());
      expect((message.card! as EffectApprovalCard).approvalId, 'eappr1');
      expect(message.card!.kind, 'effect_approval');
    });

    test('activity rows carry origin, trust and the effect approval', () {
      final entry = ActivityEntry.fromJson({
        'id': 'act1',
        'kind': 'effect_approval',
        'origin': 'event',
        'trust': 'external',
        'refs': {'effectApproval': 'eappr1', 'root': 'root1'},
      });
      expect(entry.origin, 'event');
      expect(entry.trust, 'external');
      expect(entry.refs.effectApproval, 'eappr1');
      final plain = ActivityEntry.fromJson({'id': 'act2', 'kind': 'dm'});
      expect(plain.origin, isNull);
      expect(plain.trust, isNull);
    });

    test('a pot proposal carries its context trust', () {
      final state = snapshotState({
        'session': {'id': 's1', 'workspaceId': 'w', 'name': 'Work'},
        'interactions': [
          {
            'id': 'prop1',
            'runnerEpoch': 0,
            'kind': 'confirm',
            'status': 'pending',
            'contextTrust': 'external',
            'request': {'title': 'Save the schedule?'},
          },
          {
            'id': 'q2',
            'runnerEpoch': 1,
            'kind': 'confirm',
            'status': 'pending',
            'request': {'title': 'Continue?'},
          },
        ],
      });
      expect(state.interactions.first.contextTrust, 'external');
      expect(
        state.interactions.first.copyWith(status: 'answered').contextTrust,
        'external',
      );
      expect(state.interactions.last.contextTrust, isNull);
    });
  });

  group('effect approvals', () {
    test('are listed, read and answered with the reviewed digest', () async {
      final detail = _approval(
        extra: {
          'args': '{"command":"git push origin main"}',
          'grantDurationsS': [1800, 7200, 28800],
        },
      );
      final (api, transport) = _answering({
        'effectApprovals': [_approval()],
        'effectApproval': detail,
      });
      final decisions = DecisionsApi(api);
      final list = await decisions.effectApprovals(state: 'pending');
      final one = await decisions.effectApproval('eappr1');
      await decisions.answerEffectApproval(
        'eappr1',
        answer: 'allow_once',
        argsDigest: one.argsDigest,
      );
      await decisions.answerEffectApproval(
        'eappr1',
        answer: 'allow_for',
        durationS: 7200,
        argsDigest: one.argsDigest,
      );
      await decisions.answerEffectApproval(
        'eappr1',
        answer: 'deny',
        reason: 'Not now',
      );
      await decisions.answerEffectApproval('eappr1', answer: 'deny');
      final requests = transport.requests;
      expect(requests[0].path, '/api/effect-approvals');
      expect(requests[0].query, {'state': 'pending'});
      expect(requests[1].path, '/api/effect-approvals/eappr1');
      expect(requests[2].method, 'POST');
      expect(requests[2].path, '/api/effect-approvals/eappr1/answer');
      expect(requests[2].json, {'answer': 'allow_once', 'argsDigest': 'dg1'});
      expect(requests[3].json, {
        'answer': 'allow_for',
        'durationS': 7200,
        'argsDigest': 'dg1',
      });
      expect(requests[4].json, {'answer': 'deny', 'reason': 'Not now'});
      expect(requests[5].json, {'answer': 'deny'});

      final item = list.single;
      expect(item.args, isNull);
      expect(item.grantDurationsS, isNull);
      expect(item.argsPreview, '{"command":"git push"}');
      expect(item.external, isTrue);
      expect(item.userAsked, isTrue);
      expect(item.causalRoot, 'root1');
      expect(item.sessionId, 'sess9');
      expect(item.effectClass, 'irreversible_or_outbound');
      expect(one.args, '{"command":"git push origin main"}');
      expect(one.grantDurationsS, [1800, 7200, 28800]);
      expect(one.pending, isTrue);
    });

    test('the card of the work of a deleted pot has no pot and names it', () {
      final approval = EffectApproval.fromJson(
        _approval(extra: {'potId': null, 'potName': 'Butler (deleted)'}),
      );
      expect(approval.potId, '');
      expect(approval.potName, 'Butler (deleted)');
      expect(approval.sessionId, 'sess9');
      expect(EffectApproval.fromJson(_approval()).potName, isNull);
    });

    test('a raw page read carries its reason and the browser profile', () {
      final approval = EffectApproval.fromJson(
        _approval(
          extra: {
            'op': 'browser_navigate',
            'effectClass': 'raw_page_access',
            'reason': 'The digest leaves out the table',
            'usesBrowserProfile': true,
            'keepsBrowserLogins': true,
            'userAsked': false,
            'grantDurationsS': <Object?>[],
            'state': 'allowed_for',
            'grant': {
              'id': 'egrant1',
              'scopeKind': 'pot',
              'scopeId': 'pot1',
              'effectClass': 'raw_page_access',
              'target': 'page:https://example.com',
              'expiresAt': 9000,
              'active': true,
              'reason': 'The digest leaves out the table',
            },
          },
        ),
      );
      expect(approval.reason, 'The digest leaves out the table');
      expect(approval.usesBrowserProfile, isTrue);
      expect(approval.keepsBrowserLogins, isTrue);
      expect(approval.grantDurationsS, isEmpty);
      expect(approval.grant?.expiresAt, 9000);
      expect(approval.grant?.scopeKind, 'pot');
      expect(approval.grant?.active, isTrue);
      expect(approval.pending, isFalse);
    });

    test('an answer the Gateway would refuse is not sent', () async {
      final (api, transport) = _answering({'effectApproval': _approval()});
      final decisions = DecisionsApi(api);
      for (final send in <Future<Object?> Function()>[
        () => decisions.answerEffectApproval('e', answer: 'allow_once'),
        () => decisions.answerEffectApproval(
          'e',
          answer: 'allow_once',
          argsDigest: 'd',
          reason: 'x',
        ),
        () => decisions.answerEffectApproval(
          'e',
          answer: 'deny',
          argsDigest: 'd',
        ),
        () => decisions.answerEffectApproval(
          'e',
          answer: 'allow_for',
          argsDigest: 'd',
        ),
        () => decisions.answerEffectApproval(
          'e',
          answer: 'allow_once',
          argsDigest: 'd',
          durationS: 1800,
        ),
        () => decisions.answerEffectApproval('e', answer: 'allow'),
      ]) {
        expect(send, throwsArgumentError);
      }
      expect(transport.requests, isEmpty);
    });
  });

  group('pot-approval messages', () {
    Map<String, Object?> raw(Object? details) => {
      'role': 'custom',
      'customType': 'pot-approval',
      'content': 'The user answered this session\'s call bash: allowed.',
      'details': details,
    };

    test('become a system notice from the details', () {
      final message = piMessage(
        raw({
          'origin': 'system',
          'potId': 'pot1',
          'effectApprovalId': 'eappr1',
          'state': 'allowed_once',
          'trust': 'external',
        }),
        now: () => 1,
      )!;
      expect(message.role, 'system');
      expect(message.systemKind, 'pot-approval');
      expect(message.potApproval?.effectApprovalId, 'eappr1');
      expect(message.potApproval?.potId, 'pot1');
      expect(message.potApproval?.state, 'allowed_once');
      expect(message.potApproval?.trust, 'external');
      expect(message.copyWith(content: 'x').potApproval, isNotNull);
    });

    test('without the system origin it is an ordinary custom message', () {
      final message = piMessage(
        raw({'potId': 'pot1', 'effectApprovalId': 'eappr1'}),
        now: () => 1,
      )!;
      expect(message.potApproval, isNull);
      expect(message.systemKind, 'custom');
    });
  });

  group('memory provenance', () {
    Map<String, Object?> note({Map<String, Object?> extra = const {}}) => {
      'id': 'n1',
      'content': 'Likes tabs',
      'revision': 3,
      'createdAt': 5,
      'updatedAt': 6,
      'writtenAt': 4,
      'trust': 'external',
      'origin': 'event',
      'wakeId': 'wake9',
      'promoted': true,
      ...extra,
    };

    test('a note carries its origin, run and promotion', () {
      final full = PotNote.fromJson(note());
      expect(full.trust, 'external');
      expect(full.external, isTrue);
      expect(full.origin, 'event');
      expect(full.wakeId, 'wake9');
      expect(full.promoted, isTrue);
      expect(full.writtenAt, 4);

      final old = PotNote.fromJson({
        'id': 'n',
        'content': 'x',
        'updatedAt': 7,
        'trust': 'clean',
      });
      expect(old.origin, 'unknown');
      expect(old.wakeId, isNull);
      expect(old.promoted, isFalse);
      expect(old.external, isFalse);
      // Without a write time, the last change stands in.
      expect(old.writtenAt, 7);
      // A missing or unknown trust counts as external.
      expect(PotNote.fromJson({'id': 'n'}).external, isTrue);
      expect(PotNote.fromJson({'id': 'n', 'trust': 'odd'}).external, isTrue);

      final odd = PotNote.fromJson(
        note(extra: {'origin': 'future_kind', 'wakeId': null}),
      );
      expect(odd.origin, 'future_kind');
      expect(odd.wakeId, isNull);
    });

    test('edit sends the content and base revision', () async {
      final (api, transport) = _answering({
        'note': note(extra: {'content': 'Likes spaces', 'revision': 4}),
      });
      final edited = await PotsApi(
        api,
      ).editNote('pot1', 'n/1', content: 'Likes spaces', baseRevision: 3);
      final request = transport.requests.single;
      expect(request.method, 'PUT');
      expect(request.path, '/api/pots/pot1/memory/n%2F1');
      expect(request.json, {'content': 'Likes spaces', 'baseRevision': 3});
      expect(edited.content, 'Likes spaces');
      expect(edited.revision, 4);
      expect(edited.origin, 'event');
    });

    test('promote sends the choice and base revision', () async {
      final (api, transport) = _answering({'note': note()});
      final promoted = await PotsApi(
        api,
      ).promoteNote('pot1', 'n1', promoted: true, baseRevision: 3);
      final request = transport.requests.single;
      expect(request.method, 'POST');
      expect(request.path, '/api/pots/pot1/memory/n1/promote');
      expect(request.json, {'promoted': true, 'baseRevision': 3});
      expect(promoted.promoted, isTrue);

      final (api2, transport2) = _answering({
        'note': note(extra: {'promoted': false}),
      });
      final back = await PotsApi(
        api2,
      ).promoteNote('pot1', 'n1', promoted: false, baseRevision: 3);
      expect(transport2.requests.single.json, {
        'promoted': false,
        'baseRevision': 3,
      });
      expect(back.promoted, isFalse);
    });

    test('forget sends the base revision when given', () async {
      final (api, transport) = _answering(null, status: 204);
      await PotsApi(api).forget('pot1', 'n1', baseRevision: 3);
      final request = transport.requests.single;
      expect(request.method, 'DELETE');
      expect(request.path, '/api/pots/pot1/memory/n1');
      expect(request.query, {'baseRevision': '3'});
    });

    test('a stale revision is a 409 revision_conflict', () async {
      for (final send in <Future<Object?> Function(PotsApi)>[
        (pots) => pots.editNote('pot1', 'n1', content: 'x', baseRevision: 1),
        (pots) =>
            pots.promoteNote('pot1', 'n1', promoted: true, baseRevision: 1),
        (pots) async => pots.forget('pot1', 'n1', baseRevision: 1),
      ]) {
        final (api, _) = _answering({
          'error': {'code': 'revision_conflict', 'message': 'The note changed'},
        }, status: 409);
        await expectLater(
          send(PotsApi(api)),
          throwsA(
            isA<ApiError>()
                .having((e) => e.status, 'status', 409)
                .having((e) => e.code, 'code', 'revision_conflict'),
          ),
        );
      }
    });
  });

  group('capability combination', () {
    const combination = {
      'externalReading': true,
      'sensitiveAccess': true,
      'effectOrOutbound': true,
      'unattended': true,
      'needsConfirmation': true,
      'confirmed': false,
    };

    test('a pot reads its combination; without one it is null', () {
      final pot = Pot.fromJson(_pot(extra: {'combination': combination}));
      final read = pot.combination!;
      expect(read.externalReading, isTrue);
      expect(read.sensitiveAccess, isTrue);
      expect(read.effectOrOutbound, isTrue);
      expect(read.unattended, isTrue);
      expect(read.needsConfirmation, isTrue);
      expect(read.confirmed, isFalse);
      expect(Pot.fromJson(_pot()).combination, isNull);
    });

    test('a refused save carries the combination', () async {
      final (api, _) = _answering({
        'error': {
          'code': 'combination_unconfirmed',
          'message': 'Confirm this combination to save it.',
          'details': {'combination': combination},
        },
      }, status: 409);
      final error = await PotsApi(api)
          .update('pot1', revision: 4, autonomy: const PotAutonomy())
          .then<Object?>((_) => null, onError: (Object error) => error);
      expect(error, isA<CombinationUnconfirmed>());
      final refused = error! as CombinationUnconfirmed;
      expect(refused.status, 409);
      expect(refused.code, 'combination_unconfirmed');
      expect(refused.combination?.needsConfirmation, isTrue);
    });

    test('a confirmed save and create send confirmCombination', () async {
      final (api, transport) = _answering({'pot': _pot()});
      final pots = PotsApi(api);
      await pots.update(
        'pot1',
        revision: 4,
        autonomy: const PotAutonomy(),
        confirmCombination: true,
      );
      expect(transport.requests.last.json, {
        'revision': 4,
        'confirmCombination': true,
        'autonomy': {'intervalS': 172800},
      });
      await pots.update('pot1', revision: 4, autonomy: const PotAutonomy());
      expect(
        (transport.requests.last.json! as Map).containsKey(
          'confirmCombination',
        ),
        isFalse,
      );
      const input = PotInput(
        profile: PotProfile(name: 'Ada'),
        work: PotWorkSection(),
        permissions: PotPermissions(),
        models: PotModels(
          main: PotModelChoice(provider: 'anthropic', model: 'opus'),
        ),
      );
      await pots.create(input, confirmCombination: true);
      expect(transport.requests.last.path, '/api/pots');
      expect(
        (transport.requests.last.json! as Map)['confirmCombination'],
        isTrue,
      );
      await pots.create(input);
      expect(transport.requests.last.json, input.toJson());
    });
  });
}
