import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/effect_sheet.dart';
import 'package:pirc_app/src/chat/thread_data.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/work_data.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/activity_fixtures.dart';
import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

const _shortArgs = '{"command":"gh pr comment 42 --body \\"Looks good\\""}';

/// Long arguments: 40 lines once indented, the last one marks the end.
final _longArgs = jsonEncode({
  'to': 'ana@example.com',
  'subject': 'Trip plan',
  'lines': [for (var i = 1; i <= 30; i++) 'Line $i of the plan'],
  'last': 'END-OF-ARGUMENTS',
});

/// The Gateway's digest: `sha256("<op>\n<canonical args>")`, lower-case hex.
String argsDigest(String op, String args) =>
    sha256.convert(utf8.encode('$op\n$args')).toString();

/// An effect approval as `GET /api/effect-approvals/{id}` answers it.
Map<String, Object?> effectJson(
  String id, {
  String op = 'bash',
  String target = 'api.github.com',
  String effectClass = 'irreversible_or_outbound',
  String trust = 'external',
  String origin = 'pot',
  bool userAsked = false,
  String? causalRoot,
  String? reason,
  bool browser = false,
  bool keepsLogins = false,
  String state = 'pending',
  String args = _shortArgs,
  List<int> durations = const [1800, 7200, 28800],
  String? sessionId,
  int? createdAt,
  Map<String, Object?>? grant,
  String? digest,
  String? potId = 'p-butler',
  String? potName,
}) => {
  'id': id,
  'potId': potId,
  'potName': ?potName,
  'sessionId': ?sessionId,
  'op': op,
  'argsPreview': args,
  'argsDigest': digest ?? argsDigest(op, args),
  'args': args,
  'grantDurationsS': durations,
  'target': target,
  'effectClass': effectClass,
  'trust': trust,
  'origin': origin,
  'userAsked': userAsked,
  'causalRoot': ?causalRoot,
  'reason': ?reason,
  'usesBrowserProfile': browser,
  'keepsBrowserLogins': keepsLogins,
  'state': state,
  'grant': ?grant,
  'createdAt': createdAt ?? at(10, 50),
};

/// The P40 case: a raw page read with its reason, in the browser profile.
Map<String, Object?> _p40({bool keepsLogins = false}) => effectJson(
  'e-page',
  op: 'browser.open',
  target: 'https://www.example-hotels.com/booking',
  effectClass: 'raw_page_access',
  reason: 'The booking page shows prices only after you log in',
  browser: true,
  keepsLogins: keepsLogins,
  args: '{"url":"https://www.example-hotels.com/booking?id=88"}',
  durations: const [1800],
);

Map<String, Object?> _userAsked() => effectJson(
  'e-asked',
  op: 'bash',
  target: 'outbound shell',
  userAsked: true,
  args: '{"command":"curl -X POST https://hooks.example.com/deploy"}',
  durations: const [],
);

/// Three calls from one request (two still pending, one with long
/// arguments) and one from another request.
List<Map<String, Object?>> _batch() => [
  effectJson(
    'e-a',
    op: 'calendar.event.create',
    target: 'calendar',
    effectClass: 'reversible_effect',
    causalRoot: 'root-1',
    args: '{"title":"Flight to Osaka","start":"2026-12-10T08:00"}',
    createdAt: at(10, 50),
  ),
  effectJson(
    'e-b',
    op: 'email.send',
    target: 'ana@example.com',
    causalRoot: 'root-1',
    args: _longArgs,
    createdAt: at(10, 51),
  ),
  effectJson(
    'e-c',
    op: 'bash',
    target: 'api.github.com',
    causalRoot: 'root-2',
    createdAt: at(10, 52),
  ),
];

/// Butler's conversation with effect approvals: `GET` by id, the answer
/// route recording each body ([answers]) and the pending list.
class _Effects extends ConversationFixture {
  _Effects([List<Map<String, Object?>>? items]) {
    for (final item in items ?? [effectJson('e1')]) {
      byId[item['id']! as String] = item;
    }
    effectApprovals = [...byId.values];
  }

  final byId = <String, Map<String, Object?>>{};
  final answers = <String, List<Map<String, Object?>>>{};

  /// Answers the next answer with a 409 after another device denied it.
  bool conflictOnce = false;

  /// Holds every answer's reply until it completes.
  Completer<void>? hold;

  @override
  FakeGateway install([FakeGateway? gateway]) {
    final g = super.install(gateway);
    g.routes.add((request) async {
      const prefix = '/api/effect-approvals/';
      if (!request.path.startsWith(prefix)) return null;
      final rest = request.path.substring(prefix.length).split('/');
      final item = byId[rest.first];
      if (item == null) return apiError(404, 'not_found');
      if (request.method == 'GET' && rest.length == 1) {
        return reply(200, {'effectApproval': item});
      }
      if (request.method == 'POST' && rest.length == 2) {
        final body = (request.json! as Map).cast<String, Object?>();
        answers.putIfAbsent(rest.first, () => []).add(body);
        await hold?.future;
        if (conflictOnce) {
          conflictOnce = false;
          _set(rest.first, 'denied');
          return apiError(409, 'already_answered', 'answered');
        }
        _set(rest.first, switch (body['answer']) {
          'deny' => 'denied',
          'allow_for' => 'allowed_for',
          _ => 'allowed_once',
        });
        return reply(200, {'effectApproval': byId[rest.first]});
      }
      return null;
    });
    return g;
  }

  void _set(String id, String state) {
    byId[id] = {...byId[id]!, 'state': state};
    effectApprovals = [
      for (final item in byId.values)
        if (item['state'] == 'pending') item,
    ];
  }
}

Future<(FakeGateway, ProviderContainer)> _pump(
  WidgetTester tester,
  ChatFixture fixture, {
  String location = '/chat?effectApproval=e1',
  double width = 375,
  double? height,
}) async {
  final gateway = fixture.install();
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height ?? 1600,
    location: location,
    reduceMotion: true,
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  );
  return (gateway, container);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) =>
    _tap(tester, find.byKey(ValueKey(key)));

Finder _in(String key, Finder matching) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: matching);

bool _enabled(WidgetTester tester, String key) =>
    tester.widget<ButtonStyleButton>(find.byKey(ValueKey(key))).onPressed !=
    null;

void main() {
  group('effect approval sheet', () {
    appTest('shows the action, the full arguments and the notes', (
      tester,
    ) async {
      await _pump(tester, _Effects());
      expect(find.text('Butler asks before an action'), findsOneWidget);
      expect(find.text('Action'), findsOneWidget);
      expect(find.text('bash'), findsOneWidget);
      expect(find.text('api.github.com'), findsOneWidget);
      expect(find.text('Cannot be undone, or leaves pirc'), findsOneWidget);
      expect(find.text('Its own conversation'), findsOneWidget);
      expect(
        find.text(
          const JsonEncoder.withIndent('  ').convert(jsonDecode(_shortArgs)),
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('has read outside content', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Why'), findsNothing);
      for (final label in [
        'Allow for 30 minutes',
        'Allow for 2 hours',
        'Allow for 8 hours',
        'Allow once',
        'Deny',
        'Deny with a reason',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
    });

    appTest('fits the screen at 375x812 with bottom inset and padding, and '
        'scrolls only when taller', (tester) async {
      await tester.runAsync(loadGoldenFonts);
      tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
      await _pump(tester, _Effects(), width: 375, height: 812);
      final sheet = find.byKey(const ValueKey('pirc-sheet'));
      final allow = find.byKey(const ValueKey('effect-allow-once-e1'));
      expect(find.text('Butler asks before an action'), findsOneWidget);
      final sheetRect = tester.getRect(sheet);
      expect(sheetRect.top, greaterThanOrEqualTo(47));
      expect(sheetRect.bottom, lessThanOrEqualTo(812));
      expect(tester.getRect(allow).bottom, lessThanOrEqualTo(812 - 34));
      expect(allow.hitTestable(), findsOneWidget);
      final scrollable = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const ValueKey('pirc-sheet-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(scrollable.position.maxScrollExtent, 0);
      expect(tester.takeException(), isNull);
    }, tags: ['fonts']);

    appTest(
      'scrolls to its actions when content is taller than the screen',
      (tester) async {
        await tester.runAsync(loadGoldenFonts);
        final fixture = _Effects();
        await _pump(tester, fixture, width: 375, height: 500);
        final scrollable = tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(const ValueKey('pirc-sheet-scroll')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(scrollable.position.maxScrollExtent, greaterThan(0));
        final allow = find.byKey(const ValueKey('effect-allow-once-e1'));
        await _tap(tester, allow);
        expect(fixture.answers['e1'], [
          {
            'answer': 'allow_once',
            'argsDigest': argsDigest('bash', _shortArgs),
          },
        ]);
        expect(find.text('Butler asks before an action'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      tags: ['fonts'],
    );

    appTest('a card of the work of a deleted pot names that pot', (
      tester,
    ) async {
      await _pump(
        tester,
        _Effects([
          effectJson(
            'e1',
            potId: null,
            potName: 'Butler (deleted)',
            sessionId: 's1',
          ),
        ]),
      );
      expect(
        find.text('Butler (deleted) asks before an action'),
        findsOneWidget,
      );
      expect(find.text('Butler asks before an action'), findsNothing);
      expect(find.text('bash'), findsOneWidget);
      expect(find.text('Allow once'), findsOneWidget);
    });

    appTest('Allow once sends the digest of the arguments shown', (
      tester,
    ) async {
      final fixture = _Effects();
      await _pump(tester, fixture);
      await _tapKey(tester, 'effect-allow-once-e1');
      expect(fixture.answers['e1'], [
        {'answer': 'allow_once', 'argsDigest': argsDigest('bash', _shortArgs)},
      ]);
      expect(find.text('Butler asks before an action'), findsNothing);
    });

    appTest('Allow for sends the duration with the digest', (tester) async {
      final fixture = _Effects();
      await _pump(tester, fixture);
      await _tapKey(tester, 'effect-allow-for-e1-7200');
      expect(fixture.answers['e1'], [
        {
          'answer': 'allow_for',
          'durationS': 7200,
          'argsDigest': argsDigest('bash', _shortArgs),
        },
      ]);
    });

    appTest('Deny with a reason sends the reason and no digest', (
      tester,
    ) async {
      final fixture = _Effects();
      await _pump(tester, fixture);
      await _tapKey(tester, 'effect-deny-reason-e1');
      await tester.enterText(
        find.byKey(const ValueKey('effect-deny-reason')),
        'Not this repository',
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Deny and send the reason'));
      expect(fixture.answers['e1'], [
        {'answer': 'deny', 'reason': 'Not this repository'},
      ]);
    });

    appTest('long arguments are collapsed, never cut, and must be opened '
        'before an allow', (tester) async {
      final fixture = _Effects([effectJson('e1', args: _longArgs)]);
      await _pump(tester, fixture);
      expect(
        find.textContaining('Open the arguments to review them'),
        findsOneWidget,
      );
      expect(_enabled(tester, 'effect-allow-once-e1'), isFalse);
      expect(_enabled(tester, 'effect-allow-for-e1-1800'), isFalse);
      expect(_enabled(tester, 'effect-deny-e1'), isTrue);
      await _tapKey(tester, 'effect-args-e1');
      expect(
        find.textContaining('END-OF-ARGUMENTS', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('Line 30 of the plan', findRichText: true),
        findsOneWidget,
      );
      expect(fixture.answers, isEmpty);
      expect(_enabled(tester, 'effect-allow-once-e1'), isTrue);
      await _tapKey(tester, 'effect-allow-once-e1');
      expect(
        fixture.answers['e1']!.single['argsDigest'],
        argsDigest('bash', _longArgs),
      );
    });

    appTest('P40: the reason, the browser profile and one duration', (
      tester,
    ) async {
      await _pump(
        tester,
        _Effects([_p40()]),
        location: '/chat?effectApproval=e-page',
      );
      expect(find.text('Why'), findsOneWidget);
      expect(
        find.text('The booking page shows prices only after you log in'),
        findsOneWidget,
      );
      expect(find.text('Reads a web page itself'), findsOneWidget);
      expect(
        find.textContaining(
          'Uses a temporary browser profile with no logins, deleted afterwards.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining("Uses the pot's kept"), findsNothing);
      expect(find.text('Allow for 30 minutes'), findsOneWidget);
      expect(find.text('Allow for 2 hours'), findsNothing);
    });

    appTest('a pot that keeps its browser logins says it uses that profile', (
      tester,
    ) async {
      await _pump(
        tester,
        _Effects([_p40(keepsLogins: true)]),
        location: '/chat?effectApproval=e-page',
      );
      expect(
        find.textContaining(
          "Uses the pot's kept browser profile and any sites logged in there.",
        ),
        findsOneWidget,
      );
      expect(find.textContaining('temporary browser profile'), findsNothing);
    });

    appTest('a call without a browser profile says nothing about one', (
      tester,
    ) async {
      await _pump(
        tester,
        _Effects([effectJson('e1', keepsLogins: true)]),
        location: '/chat?effectApproval=e1',
      );
      expect(find.textContaining('browser profile'), findsNothing);
    });

    appTest('the user asked: says so; allowed once only', (tester) async {
      await _pump(
        tester,
        _Effects([_userAsked()]),
        location: '/chat?effectApproval=e-asked',
      );
      expect(
        find.textContaining('You asked for this in this message'),
        findsOneWidget,
      );
      expect(
        find.textContaining('This can be allowed once only.'),
        findsOneWidget,
      );
      expect(find.textContaining('Allow for'), findsNothing);
      expect(find.text('Allow once'), findsOneWidget);
    });

    appTest('a clean context has no outside-content note', (tester) async {
      await _pump(tester, _Effects([effectJson('e1', trust: 'clean')]));
      expect(
        find.textContaining('has read outside content', findRichText: true),
        findsNothing,
      );
    });

    appTest('a 409 reads the card again and shows its answer', (tester) async {
      final fixture = _Effects()..conflictOnce = true;
      await _pump(tester, fixture);
      await _tapKey(tester, 'effect-allow-once-e1');
      expect(fixture.answers['e1'], hasLength(1));
      expect(find.text('Answered · Denied'), findsOneWidget);
      expect(find.byKey(const ValueKey('effect-allow-once-e1')), findsNothing);
    });

    appTest('cards of one request share the sheet; "allow all" sends one '
        'answer per card', (tester) async {
      final fixture = _Effects(_batch());
      await _pump(tester, fixture, location: '/chat?effectApproval=e-a');
      expect(find.byKey(const ValueKey('effect-group')), findsOneWidget);
      expect(find.textContaining('2 actions from one request'), findsOneWidget);
      expect(find.byKey(const ValueKey('effect-card-e-a')), findsOneWidget);
      expect(find.byKey(const ValueKey('effect-card-e-b')), findsOneWidget);
      expect(find.byKey(const ValueKey('effect-card-e-c')), findsNothing);
      expect(
        find.text('Open the arguments of every action to allow them all.'),
        findsOneWidget,
      );
      expect(_enabled(tester, 'effect-allow-all'), isFalse);
      await _tapKey(tester, 'effect-args-e-b');
      expect(_enabled(tester, 'effect-allow-all'), isTrue);
      await _tap(tester, find.text('Allow all 2 shown, once each'));
      expect(fixture.answers['e-a'], [
        {
          'answer': 'allow_once',
          'argsDigest': fixture.byId['e-a']!['argsDigest'],
        },
      ]);
      expect(fixture.answers['e-b'], [
        {
          'answer': 'allow_once',
          'argsDigest': argsDigest('email.send', _longArgs),
        },
      ]);
      expect(fixture.answers['e-c'], isNull);
      // Each card shows its own answer; the sheet stays open.
      expect(find.byKey(const ValueKey('effect-group')), findsOneWidget);
      expect(find.textContaining('Allowed once'), findsNWidgets(2));
    });

    appTest('in a group each card still answers on its own', (tester) async {
      final fixture = _Effects(_batch());
      await _pump(tester, fixture, location: '/chat?effectApproval=e-b');
      await _tapKey(tester, 'effect-deny-e-a');
      expect(fixture.answers['e-a'], [
        {'answer': 'deny'},
      ]);
      expect(fixture.answers['e-b'], isNull);
      expect(find.byKey(const ValueKey('effect-group')), findsOneWidget);
    });
  });

  group('exact arguments', () {
    const exact =
        '{"big":18446744073709551615,"e":1e21,"list":[],'
        '"neg":-0,"s":"a,b:{c}\\"d\\"","x":1.50}';

    test('the text shown keeps every token as sent', () {
      final shown = prettyArgs(exact);
      for (final token in [
        '18446744073709551615',
        '1e21',
        '-0',
        '1.50',
        r'"a,b:{c}\"d\""',
        '"list": []',
      ]) {
        expect(shown, contains(token), reason: token);
      }
      // Only line breaks and indentation are added between tokens.
      String squeeze(String text) =>
          text.replaceAll(RegExp(r'\n *'), '').replaceAll('": ', '":');
      expect(squeeze(shown), exact);
      expect(shown.split('\n').first, '{');
      expect(shown.split('\n')[1], '  "big": 18446744073709551615,');
    });

    test('invisible and direction characters show as escapes', () {
      // "x" + RIGHT-TO-LEFT OVERRIDE + "moc.live@ana", a zero-width space,
      // a byte order mark and a tag character (U+E0041).
      const hidden =
          '{"to":"x\u202emoc.live@ana","z":"a\u200bb\ufeff",'
          '"t":"q\u{E0041}","e":"\\u202e"}';
      final shown = prettyArgs(hidden);
      expect(shown, contains(r'"x\u202emoc.live@ana"'));
      expect(shown, contains(r'"a\u200bb\ufeff"'));
      expect(shown, contains(r'"q\udb40\udc41"'));
      // An escape already in the text stays as it is.
      expect(shown, contains(r'"e": "\u202e"'));
      for (final unit in [0x202e, 0x200b, 0xfeff, 0xdb40]) {
        expect(shown.codeUnits, isNot(contains(unit)), reason: '$unit');
      }
      // The shown text still decodes to the same value.
      expect(jsonDecode(shown), jsonDecode(hidden));
    });

    test('control characters show as escapes', () {
      const raw = '{"to":"a\u007fb\u0085c\u009bd"}';
      final shown = prettyArgs(raw);
      expect(shown, contains(r'"a\u007fb\u0085c\u009bd"'));
      expect(jsonDecode(shown), jsonDecode(raw));
    });

    appTest('the sheet shows big numbers, -0 and exponents as sent', (
      tester,
    ) async {
      await _pump(tester, _Effects([effectJson('e1', args: exact)]));
      await _tapKey(tester, 'effect-args-e1');
      for (final token in ['18446744073709551615', '1e21', '-0,', '1.50']) {
        expect(
          find.textContaining(token, findRichText: true),
          findsOneWidget,
          reason: token,
        );
      }
      expect(find.textContaining('18446744073709552000'), findsNothing);
    });

    appTest('arguments that do not match the digest cannot be allowed', (
      tester,
    ) async {
      final fixture = _Effects([effectJson('e1', digest: 'f' * 64)]);
      await _pump(tester, fixture);
      expect(
        find.textContaining('does not match the one pirc recorded'),
        findsOneWidget,
      );
      expect(_enabled(tester, 'effect-allow-once-e1'), isFalse);
      for (final d in [1800, 7200, 28800]) {
        expect(_enabled(tester, 'effect-allow-for-e1-$d'), isFalse);
      }
      expect(_enabled(tester, 'effect-deny-e1'), isTrue);
      await _tapKey(tester, 'effect-deny-e1');
      expect(fixture.answers['e1'], [
        {'answer': 'deny'},
      ]);
    });

    test('the digest is sha256 of the op, a line break and the args', () {
      final approval = EffectApproval.fromJson(effectJson('e1'));
      expect(argsMatchDigest(approval), isTrue);
      expect(
        argsMatchDigest(
          EffectApproval.fromJson(effectJson('e1', digest: 'ABC')),
        ),
        isFalse,
      );
    });
  });

  group('one sheet per pot', () {
    appTest('two pots sharing a causal root are not grouped', (tester) async {
      final fixture = _Effects([
        effectJson('e-a', causalRoot: 'root-1', createdAt: at(10, 50)),
        effectJson(
          'e-t',
          potId: 'p-tester',
          causalRoot: 'root-1',
          createdAt: at(10, 51),
        ),
      ]);
      await _pump(tester, fixture, location: '/chat?effectApproval=e-a');
      expect(find.byKey(const ValueKey('effect-group')), findsNothing);
      expect(find.text('Butler asks before an action'), findsOneWidget);
      expect(find.byKey(const ValueKey('effect-allow-once-e-t')), findsNothing);
      expect(find.byKey(const ValueKey('effect-allow-all')), findsNothing);
    });

    appTest('closing the sheet while "allow all" runs still sends every '
        'answer, without errors', (tester) async {
      final fixture = _Effects(_batch())..hold = Completer<void>();
      await _pump(tester, fixture, location: '/chat?effectApproval=e-a');
      await _tapKey(tester, 'effect-args-e-b');
      await tester.ensureVisible(
        find.byKey(const ValueKey('effect-allow-all')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('effect-allow-all')));
      await tester.pump();
      expect(fixture.answers.keys, ['e-a']);
      expect(_enabled(tester, 'effect-close'), isFalse);
      expect(_enabled(tester, 'effect-allow-all'), isFalse);
      // Closed anyway (the route is taken off).
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('effect-group')), findsNothing);
      fixture.hold!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(fixture.answers.keys, unorderedEquals(['e-a', 'e-b']));
      expect(fixture.answers['e-b']!.single['answer'], 'allow_once');
    });
  });

  group('where approvals show', () {
    appTest('the thread card opens the sheet', (tester) async {
      final fixture = _Effects([_p40()]);
      fixture.messages.add(
        messageJson(
          6,
          '',
          authorKind: 'system',
          card: {'kind': 'effect_approval', 'approvalId': 'e-page'},
        ),
      );
      await _pump(tester, fixture, location: '/chat?open=pot:p-butler');
      final card = find.byKey(const ValueKey('card-effect-e-page'));
      expect(card, findsOneWidget);
      expect(
        _in(
          'card-effect-e-page',
          find.textContaining('browser.open · https://www.example-hotels.com'),
        ),
        findsOneWidget,
      );
      expect(
        _in(
          'card-effect-e-page',
          find.textContaining('Uses a temporary browser profile'),
        ),
        findsOneWidget,
      );
      await _tap(tester, _in('card-effect-e-page', find.text('Review')));
      expect(find.text('Why'), findsOneWidget);
    });

    appTest('the thread card of a pot that keeps logins says so', (
      tester,
    ) async {
      final fixture = _Effects([_p40(keepsLogins: true)]);
      fixture.messages.add(
        messageJson(
          6,
          '',
          authorKind: 'system',
          card: {'kind': 'effect_approval', 'approvalId': 'e-page'},
        ),
      );
      await _pump(tester, fixture, location: '/chat?open=pot:p-butler');
      expect(
        _in(
          'card-effect-e-page',
          find.textContaining("Uses the pot's kept browser profile"),
        ),
        findsOneWidget,
      );
    });

    appTest('an answered thread card is one line', (tester) async {
      final fixture = _Effects([effectJson('e1', state: 'denied')]);
      fixture.messages.add(
        messageJson(
          6,
          '',
          authorKind: 'system',
          card: {'kind': 'effect_approval', 'approvalId': 'e1'},
        ),
      );
      await _pump(tester, fixture, location: '/chat?open=pot:p-butler');
      expect(
        _in(
          'card-effect-e1',
          find.textContaining('Denied · bash · api.github.com'),
        ),
        findsOneWidget,
      );
    });

    appTest('the Work tab lists a pending one, counts it and opens it', (
      tester,
    ) async {
      final fixture = _Effects([_p40()]);
      final (_, container) = await _pump(tester, fixture, location: '/work');
      final row = find.byKey(const ValueKey('work-effect-e-page'));
      expect(row, findsOneWidget);
      expect(
        find.textContaining(
          'Waiting for you · browser.open · Reads a web page itself',
          findRichText: true,
        ),
        findsOneWidget,
      );
      final withOne = container.read(workBadgeProvider);
      fixture.effectApprovals = [];
      container.invalidate(pendingEffectApprovalsProvider);
      await tester.pumpAndSettle();
      expect(container.read(workBadgeProvider), withOne - 1);
      fixture.effectApprovals = [_p40()];
      container.invalidate(pendingEffectApprovalsProvider);
      await tester.pumpAndSettle();
      await _tapKey(tester, 'work-effect-e-page');
      expect(find.text('Butler asks before an action'), findsOneWidget);
    });

    appTest('a work session shows the pot-approval message as a system '
        'line that opens the sheet', (tester) async {
      final s = FixtureSession('joined-mid-stream.json');
      (s.snapshot['history']! as List).add({
        'role': 'custom',
        'customType': 'pot-approval',
        'content': 'The user allowed the call.',
        'details': {
          'origin': 'system',
          'potId': 'p-butler',
          'effectApprovalId': 'e1',
          'state': 'allowed_once',
          'trust': 'external',
        },
        'timestamp': 1500,
      });
      final gateway = s.install();
      gateway.json['GET /api/effect-approvals/e1'] = (_) => {
        'effectApproval': effectJson('e1', state: 'allowed_once'),
      };
      await pumpApp(tester, gateway: gateway, location: '/work?open=s2');
      final line = find.byKey(const ValueKey('pot-approval-e1'));
      expect(line, findsOneWidget);
      expect(
        _in(
          'pot-approval-e1',
          find.textContaining("From pirc · You allowed this session's call"),
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('The user allowed the call.', findRichText: true),
        findsNothing,
      );
      await _tap(tester, line);
      expect(find.text('Answered · Allowed once'), findsOneWidget);
    });

    appTest('a pot-approval without the system origin is not a card', (
      tester,
    ) async {
      final s = FixtureSession('joined-mid-stream.json');
      (s.snapshot['history']! as List).add({
        'role': 'custom',
        'customType': 'pot-approval',
        'content': 'Pretend approval',
        'details': {'potId': 'p-butler', 'effectApprovalId': 'e1'},
        'timestamp': 1500,
      });
      await pumpApp(tester, gateway: s.install(), location: '/work?open=s2');
      expect(find.byKey(const ValueKey('pot-approval-e1')), findsNothing);
    });
  });

  group('trust labels and notes', () {
    appTest('the pot header says it has read outside content, with the '
        'time', (tester) async {
      final fixture = ConversationFixture();
      fixture.pots[0]['contextTrust'] = 'external';
      fixture.pots[0]['contextExternalSince'] = at(9, 30);
      await _pump(tester, fixture, location: '/chat?open=pot:p-butler');
      expect(
        _in('trust-label', find.text('Has read outside content since 09:30')),
        findsOneWidget,
      );
    });

    RenderParagraph paragraph(WidgetTester tester, Finder text) =>
        tester.renderObject<RenderParagraph>(
          find.descendant(of: text, matching: find.byType(RichText)).first,
        );

    appTest('with larger text at 375 the header label may wrap, never cut', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final fixture = ConversationFixture();
      fixture.pots[0]['contextTrust'] = 'external';
      fixture.pots[0]['contextExternalSince'] = at(9, 30);
      await _pump(tester, fixture, location: '/chat?open=pot:p-butler');
      final label = paragraph(
        tester,
        find.text('Has read outside content since 09:30'),
      );
      expect(label.maxLines, isNull);
      expect(label.didExceedMaxLines, isFalse);
      expect(label.textScaler.scale(10), closeTo(13, 0.01));
      expect(label.overflow, isNot(TextOverflow.ellipsis));
    });

    appTest('with larger text at 375 the settings row may wrap, never cut', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final fixture = PotProfileFixture();
      fixture.pot['contextTrust'] = 'external';
      fixture.pot['contextExternalSince'] = at(9, 30);
      await _pump(tester, fixture, location: '/chat?open=settings:p-butler');
      final subtitle = find.text('Has read outside content since 09:30');
      await tester.ensureVisible(subtitle);
      await tester.pumpAndSettle();
      final row = paragraph(tester, subtitle);
      expect(row.didExceedMaxLines, isFalse);
      expect(row.maxLines, isNull);
      expect(row.overflow, isNot(TextOverflow.ellipsis));
    });

    appTest('a clean pot header shows no label', (tester) async {
      await _pump(
        tester,
        ConversationFixture(),
        location: '/chat?open=pot:p-butler',
      );
      expect(find.byKey(const ValueKey('trust-label')), findsNothing);
      expect(find.textContaining('outside content'), findsNothing);
    });

    appTest('model approval, budget and handover cards note an external '
        'context', (tester) async {
      final fixture = ConversationFixture();
      fixture.approval['contextTrust'] = 'external';
      fixture.budget = {...fixture.budget, 'state': 'pending'};
      fixture.budget['contextTrust'] = 'external';
      fixture.handover['contextTrust'] = 'external';
      fixture.messages.add(
        messageJson(
          6,
          '',
          authorKind: 'system',
          card: {'kind': 'handover', 'handoverId': 'h1'},
        ),
      );
      await _pump(tester, fixture, location: '/chat?open=pot:p-butler');
      expect(
        find.textContaining(
          'This came from a context that has read outside content.',
          findRichText: true,
        ),
        findsNWidgets(3),
      );
    });

    appTest('the model approval sheet notes an external context', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      fixture.approval['contextTrust'] = 'external';
      await _pump(tester, fixture, location: '/chat?approval=a1');
      expect(find.text('Butler wants to use Claude Opus'), findsOneWidget);
      expect(
        find.textContaining(
          'This came from a context that has read outside content.',
          findRichText: true,
        ),
        findsWidgets,
      );
    });

    appTest('activity rows show the origin and trust; a pot filter shows '
        'its label', (tester) async {
      final fixture = ActivityFixture();
      fixture.pots[0]['contextTrust'] = 'external';
      fixture.activity.insert(
        0,
        activityJson(
          'e-x',
          'effect_approval',
          'p-butler',
          'Wants to read the booking page',
          at(10, 58),
          refs: {'effectApproval': 'e-page'},
        )..addAll({'origin': 'event', 'trust': 'external'}),
      );
      fixture.activity.insert(
        1,
        activityJson('e-y', 'dm', 'p-butler', 'Sent the trip plan', at(10, 57))
          ..addAll({'origin': 'user', 'trust': 'clean'}),
      );
      final gateway = fixture.install();
      gateway.json['GET /api/effect-approvals/e-page'] = (_) => {
        'effectApproval': _p40(),
      };
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 1600,
        location: '/activity?pot=p-butler',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(
        find.text('From an event · Had read outside content'),
        findsOneWidget,
      );
      expect(find.text('You asked'), findsOneWidget);
      expect(
        _in('activity-trust-label', find.text('Has read outside content')),
        findsOneWidget,
      );
      await _tapKey(tester, 'activity-e-x');
      expect(find.text('Butler asks before an action'), findsOneWidget);
    });

    appTest('a work question from an external context notes it', (
      tester,
    ) async {
      final s = FixtureSession('joined-mid-stream.json')
        ..snapshot['interactions'] = [
          {
            'id': 'q1',
            'kind': 'confirm',
            'runnerEpoch': 0,
            'status': 'pending',
            'expiresAt': fixedNow
                .add(const Duration(minutes: 14))
                .millisecondsSinceEpoch,
            'contextTrust': 'external',
            'request': {
              'title': 'Save the schedule?',
              'message': 'Every Monday 09:00',
            },
          },
        ];
      await pumpApp(
        tester,
        gateway: s.install(),
        location: '/work?open=s2',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(find.byKey(const ValueKey('question-external')), findsOneWidget);
    });
  });

  group('pot settings', () {
    const settings = '/chat?open=settings:p-butler';

    appTest('the preset saves with the revision', (tester) async {
      final fixture = PotProfileFixture();
      await _pump(tester, fixture, location: settings);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('trust-presets')),
          matching: find.text('Standard (default)'),
        ),
        findsOneWidget,
      );
      await _tapKey(tester, 'trust-trusted');
      await _tapKey(tester, 'save-reach');
      final patch = fixture.patches.single;
      expect(patch['revision'], 7);
      expect(patch['trust'], {
        'preset': 'trusted',
        'outboundAllowlist': <Object?>[],
        'keepBrowserLogins': false,
      });
    });

    appTest('Keep browser logins is off, explained, and saves with the '
        'revision', (tester) async {
      final fixture = PotProfileFixture();
      final (_, container) = await _pump(tester, fixture, location: settings);
      final switchOf = find.byKey(const ValueKey('browser-keep-switch'));
      expect(find.text('Keep browser logins'), findsOneWidget);
      expect(
        find.textContaining("Butler's browser starts signed out each time"),
        findsOneWidget,
      );
      expect(tester.widget<PircSwitch>(switchOf).value, isFalse);
      expect(
        _enabled(tester, 'save-reach'),
        isFalse,
        reason: 'nothing changed',
      );
      await _tapKey(tester, 'browser-keep-switch');
      expect(tester.widget<PircSwitch>(switchOf).value, isTrue);
      await _tapKey(tester, 'save-reach');
      final patch = fixture.patches.single;
      expect(patch['revision'], 7);
      expect(patch['trust'], {
        'preset': 'standard',
        'outboundAllowlist': <Object?>[],
        'keepBrowserLogins': true,
      });
      // The same words in Traditional Chinese.
      container.read(languageProvider.notifier).select('zh-TW');
      await tester.pumpAndSettle();
      expect(find.text('保留瀏覽器登入'), findsOneWidget);
      expect(find.textContaining('每次都從未登入的狀態開始'), findsOneWidget);
    });

    appTest('a pot that keeps its browser logins is read back with the '
        'setting on', (tester) async {
      final fixture = PotProfileFixture();
      fixture.pot['trust'] = {
        'preset': 'standard',
        'outboundAllowlist': <Object?>[],
        'keepBrowserLogins': true,
      };
      await _pump(tester, fixture, location: settings);
      expect(
        tester
            .widget<PircSwitch>(
              find.byKey(const ValueKey('browser-keep-switch')),
            )
            .value,
        isTrue,
      );
      expect(
        _enabled(tester, 'save-reach'),
        isFalse,
        reason: 'nothing changed',
      );
      await _tapKey(tester, 'browser-keep-switch');
      await _tapKey(tester, 'save-reach');
      expect(fixture.patches.single['trust'], {
        'preset': 'standard',
        'outboundAllowlist': <Object?>[],
        'keepBrowserLogins': false,
      });
    });

    appTest('the allowlist adds normalized addresses, refuses bad ones and '
        'saves', (tester) async {
      final fixture = PotProfileFixture();
      await _pump(tester, fixture, location: settings);
      expect(find.byKey(const ValueKey('outbound-empty')), findsOneWidget);
      for (final bad in [
        'http://docs.example.com/',
        'https://user@docs.example.com/',
        'https://docs.example.com/a b',
        'https://docs.example.com/#top',
        'https:///path',
      ]) {
        await tester.enterText(
          find.byKey(const ValueKey('outbound-field')),
          bad,
        );
        await _tapKey(tester, 'outbound-add');
        expect(
          _in('outbound-error', find.textContaining('Use an https:// address')),
          findsOneWidget,
          reason: bad,
        );
      }
      await tester.enterText(
        find.byKey(const ValueKey('outbound-field')),
        'https://Docs.Example.com/api',
      );
      await _tapKey(tester, 'outbound-add');
      await tester.enterText(
        find.byKey(const ValueKey('outbound-field')),
        'https://a.example.com/',
      );
      await _tapKey(tester, 'outbound-add');
      expect(find.byKey(const ValueKey('outbound-error')), findsNothing);
      expect(
        find.byKey(const ValueKey('outbound-https://docs.example.com/api')),
        findsOneWidget,
      );
      await _tap(tester, find.byTooltip('Remove https://a.example.com/'));
      expect(
        find.byKey(const ValueKey('outbound-https://a.example.com/')),
        findsNothing,
      );
      await _tapKey(tester, 'save-reach');
      expect(fixture.patches.single['trust'], {
        'preset': 'standard',
        'outboundAllowlist': ['https://docs.example.com/api'],
        'keepBrowserLogins': false,
      });
    });

    appTest('a combination not yet confirmed shows the warning; Save waits '
        'for "I understand" and confirms it', (tester) async {
      final fixture = PotProfileFixture();
      fixture.pot['combination'] = combinationJson();
      await _pump(tester, fixture, location: settings);
      expect(
        _in('section-reach', find.byKey(const ValueKey('combination-warning'))),
        findsOneWidget,
      );
      expect(find.text('This pot holds a risky combination'), findsOneWidget);
      expect(_enabled(tester, 'save-reach'), isFalse);
      await _tapKey(tester, 'combination-confirm');
      expect(_enabled(tester, 'save-reach'), isTrue);
      await _tapKey(tester, 'save-reach');
      final patch = fixture.patches.single;
      expect(patch['confirmCombination'], isTrue);
      expect(patch['revision'], 7);
      expect(patch.keys, containsAll(['permissions', 'autonomy', 'trust']));
    });

    appTest('another section saves without the confirmation', (tester) async {
      final fixture = PotProfileFixture()..refuseCombination = true;
      fixture.pot['combination'] = combinationJson(confirmed: true);
      await _pump(tester, fixture, location: settings);
      await tester.enterText(find.byKey(const ValueKey('pot-name')), 'Bert');
      await tester.pumpAndSettle();
      await _tapKey(tester, 'save-look');
      final patch = fixture.patches.single;
      expect(patch.containsKey('confirmCombination'), isFalse);
      expect(patch.containsKey('profile'), isTrue);
      expect(find.byKey(const ValueKey('error-look')), findsNothing);
    });

    appTest('a save refused for the combination shows the warning and sends '
        'the confirmation', (tester) async {
      final fixture = PotProfileFixture()..refuseCombination = true;
      await _pump(tester, fixture, location: settings);
      expect(find.byKey(const ValueKey('combination-warning')), findsNothing);
      await _tapKey(tester, 'trust-trusted');
      await _tapKey(tester, 'save-reach');
      expect(fixture.patches, hasLength(1));
      expect(fixture.patches.single.containsKey('confirmCombination'), isFalse);
      expect(find.byKey(const ValueKey('combination-warning')), findsOneWidget);
      expect(find.byKey(const ValueKey('error-reach')), findsNothing);
      expect(_enabled(tester, 'save-reach'), isFalse);
      await _tapKey(tester, 'combination-confirm');
      await _tapKey(tester, 'save-reach');
      expect(fixture.patches, hasLength(2));
      expect(fixture.patches.last['confirmCombination'], isTrue);
      expect(fixture.patches.last['trust'], {
        'preset': 'trusted',
        'outboundAllowlist': <Object?>[],
        'keepBrowserLogins': false,
      });
      expect(find.byKey(const ValueKey('combination-warning')), findsNothing);
    });

    appTest('a change of the draft clears a refusal and its tick', (
      tester,
    ) async {
      final fixture = PotProfileFixture()..refuseCombination = true;
      await _pump(tester, fixture, location: settings);
      await _tapKey(tester, 'trust-trusted');
      await _tapKey(tester, 'save-reach');
      await _tapKey(tester, 'combination-confirm');
      await _tapKey(tester, 'trust-strict');
      expect(find.byKey(const ValueKey('combination-warning')), findsNothing);
      await _tapKey(tester, 'save-reach');
      expect(fixture.patches, hasLength(2));
      expect(fixture.patches.last.containsKey('confirmCombination'), isFalse);
      expect(find.byKey(const ValueKey('combination-warning')), findsOneWidget);
      expect(_enabled(tester, 'save-reach'), isFalse);
    });

    appTest('an edit of another section and a refresh at the same revision '
        'keep a refusal and its tick', (tester) async {
      final fixture = PotProfileFixture()..refuseCombination = true;
      final (gateway, container) = await _pump(
        tester,
        fixture,
        location: settings,
      );
      await _tapKey(tester, 'trust-trusted');
      await _tapKey(tester, 'save-reach');
      await _tapKey(tester, 'combination-confirm');
      expect(_enabled(tester, 'save-reach'), isTrue);
      final reads = gateway.sent('GET', '/api/pots/p-butler').length;
      await tester.enterText(find.byKey(const ValueKey('pot-name')), 'Bert');
      await tester.pumpAndSettle();
      container.invalidate(potProvider('p-butler'));
      await tester.pumpAndSettle();
      expect(
        gateway.sent('GET', '/api/pots/p-butler').length,
        greaterThan(reads),
      );
      expect(find.byKey(const ValueKey('combination-warning')), findsOneWidget);
      expect(_enabled(tester, 'save-reach'), isTrue);
      await _tapKey(tester, 'save-reach');
      expect(fixture.patches.last['confirmCombination'], isTrue);
    });

    appTest('a saved allowlist is read back', (tester) async {
      final fixture = PotProfileFixture();
      fixture.pot['trust'] = {
        'preset': 'strict',
        'outboundAllowlist': ['https://docs.example.com/'],
      };
      await _pump(tester, fixture, location: settings);
      expect(
        find.byKey(const ValueKey('outbound-https://docs.example.com/')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<RadioRow>(find.byKey(const ValueKey('trust-strict')))
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('save-reach')))
            .onPressed,
        isNull,
        reason: 'nothing changed',
      );
    });

    appTest('reset trust confirmation keeps complete long text readable at '
        'every width', (tester) async {
      for (final width in const [375.0, 700.0, 1000.0, 1300.0]) {
        final fixture = PotProfileFixture();
        fixture.pot['contextTrust'] = 'external';
        fixture.pot['contextExternalSince'] = at(9, 30);
        await pumpApp(
          tester,
          gateway: fixture.install(),
          width: width,
          height: 2400,
          location: settings,
          reduceMotion: true,
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        await _tapKey(tester, 'settings-reset-trust');
        final dialog = find.byKey(const ValueKey('reset-trust-dialog'));
        expect(dialog, findsOneWidget);
        expect(find.text("Reset Butler's trust?"), findsOneWidget);
        expect(
          find.textContaining('will not remember this one'),
          findsOneWidget,
        );
        expect(
          tester
              .getSize(find.textContaining('will not remember this one'))
              .height,
          greaterThan(44),
          reason: 'long body wraps at width $width',
        );
        final sheet = find.byKey(const ValueKey('pirc-sheet'));
        expect(sheet, findsOneWidget);
        final rect = tester.getRect(sheet);
        final expectedWidth = width > 640 ? 640.0 : width;
        expect(rect.width, closeTo(expectedWidth, 0.5), reason: 'width $width');
        expect(rect.center.dx, closeTo(width / 2, 1));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(width));
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.bottom, lessThanOrEqualTo(2400));
        final cancel = find.descendant(
          of: dialog,
          matching: find.widgetWithText(FilledButton, 'Cancel'),
        );
        final confirm = find.byKey(const ValueKey('confirm-reset-trust'));
        expect(cancel, findsOneWidget);
        expect(confirm, findsOneWidget);
        for (final action in [cancel, confirm]) {
          final actionRect = tester.getRect(action);
          expect(actionRect.left, greaterThanOrEqualTo(rect.left));
          expect(actionRect.right, lessThanOrEqualTo(rect.right));
          expect(actionRect.top, greaterThanOrEqualTo(rect.top));
          expect(actionRect.bottom, lessThanOrEqualTo(rect.bottom));
          expect(
            actionRect.height,
            greaterThanOrEqualTo(PircSize.touchTargetMin),
          );
        }
        expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
        expect(tester.takeException(), isNull);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        await disposeApp(tester);
      }
    });

    appTest('Reset trust confirms what it does, then posts the revision', (
      tester,
    ) async {
      final fixture = PotProfileFixture();
      fixture.pot['contextTrust'] = 'external';
      fixture.pot['contextExternalSince'] = at(9, 30);
      final resets = <Object?>[];
      final gateway = fixture.install();
      gateway.json['POST /api/pots/p-butler/reset-trust'] = (request) {
        resets.add(request.json);
        fixture.pot = {
          ...fixture.pot,
          'contextTrust': 'clean',
          'contextExternalSince': null,
          'revision': 8,
        };
        return {'pot': fixture.pot};
      };
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2400,
        location: settings,
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(
        _in(
          'settings-reset-trust',
          find.text('Has read outside content since 09:30'),
        ),
        findsOneWidget,
      );
      await _tapKey(tester, 'settings-reset-trust');
      final dialog = find.byKey(const ValueKey('reset-trust-dialog'));
      expect(dialog, findsOneWidget);
      expect(find.text("Reset Butler's trust?"), findsOneWidget);
      final body = find.textContaining('will not remember this one');
      expect(body, findsOneWidget);
      expect(
        find.textContaining('You can still read the conversation.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('notes and reminders keep their own trust level'),
        findsOneWidget,
      );
      // Cancel sends nothing.
      await _tap(tester, _in('reset-trust-dialog', find.text('Cancel')));
      expect(resets, isEmpty);
      await _tapKey(tester, 'settings-reset-trust');
      await _tapKey(tester, 'confirm-reset-trust');
      expect(resets, [
        {'revision': 7},
      ]);
      expect(
        _in('settings-reset-trust', find.text('Has not read outside content')),
        findsOneWidget,
      );
    });
  });

  appTest('an open decision sheet follows a later theme change', (
    tester,
  ) async {
    final (_, container) = await _pump(tester, _Effects([effectJson('e1')]));
    expect(find.byType(EffectApprovalSheet), findsOneWidget);
    Brightness sheetBrightness() =>
        Theme.of(tester.element(find.byType(EffectApprovalSheet))).brightness;
    expect(sheetBrightness(), Brightness.light);
    container.read(themeModeProvider.notifier).select(ThemeMode.dark);
    await tester.pumpAndSettle();
    expect(sheetBrightness(), Brightness.dark);
  });

  group('golden images', () {
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final w = width.toInt();
        Future<ProviderContainer> golden(
          WidgetTester tester,
          ChatFixture fixture,
          String location,
        ) async {
          await tester.runAsync(loadGoldenFonts);
          final (_, container) = await _pump(
            tester,
            fixture,
            location: location,
            width: width,
            height: goldenHeight(width),
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          return container;
        }

        Future<void> match(WidgetTester tester, String name) async {
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/${name}_${w}_${mode.name}.png'),
          );
          await disposeApp(tester);
        }

        for (final (name, items, id) in [
          ('effect_sheet', [effectJson('e1')], 'e1'),
          ('effect_sheet_p40', [_p40()], 'e-page'),
          ('effect_sheet_user_asked', [_userAsked()], 'e-asked'),
          ('effect_sheet_group', _batch(), 'e-a'),
        ]) {
          testWidgets('$name $w ${mode.name}', (tester) async {
            await golden(tester, _Effects(items), '/chat?effectApproval=$id');
            await match(tester, name);
          }, tags: ['golden']);
        }

        testWidgets('pot header external $w ${mode.name}', (tester) async {
          final fixture = ConversationFixture();
          fixture.pots[0]['contextTrust'] = 'external';
          fixture.pots[0]['contextExternalSince'] = at(9, 30);
          await golden(tester, fixture, '/chat?open=pot:p-butler');
          await match(tester, 'pot_header_external');
        }, tags: ['golden']);

        testWidgets('trust presets settings $w ${mode.name}', (tester) async {
          await golden(
            tester,
            PotProfileFixture(),
            '/chat?open=settings:p-butler&section=reach',
          );
          await Scrollable.ensureVisible(
            tester.element(find.byKey(const ValueKey('trust-presets'))),
            alignment: 0.3,
          );
          await tester.pumpAndSettle();
          await match(tester, 'trust_presets_settings');
        }, tags: ['golden']);

        testWidgets('pot settings combination $w ${mode.name}', (tester) async {
          final fixture = PotProfileFixture();
          fixture.pot['combination'] = combinationJson();
          await golden(
            tester,
            fixture,
            '/chat?open=settings:p-butler&section=reach',
          );
          await Scrollable.ensureVisible(
            tester.element(find.byKey(const ValueKey('combination-warning'))),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await match(tester, 'pot_settings_combination');
        }, tags: ['golden']);

        testWidgets('pot settings browser logins $w ${mode.name}', (
          tester,
        ) async {
          final fixture = PotProfileFixture();
          fixture.pot['trust'] = {
            'preset': 'standard',
            'outboundAllowlist': <Object?>[],
            'keepBrowserLogins': true,
          };
          await golden(
            tester,
            fixture,
            '/chat?open=settings:p-butler&section=reach',
          );
          await Scrollable.ensureVisible(
            tester.element(find.byKey(const ValueKey('browser-keep'))),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await match(tester, 'pot_settings_browser');
        }, tags: ['golden']);

        testWidgets('reset trust dialog $w ${mode.name}', (tester) async {
          await golden(
            tester,
            PotProfileFixture(),
            '/chat?open=settings:p-butler',
          );
          await _tapKey(tester, 'settings-reset-trust');
          await match(tester, 'reset_trust_dialog');
        }, tags: ['golden']);
      }
    }
  });
}
