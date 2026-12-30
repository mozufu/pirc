import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/decision_sheet.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/pot_no_limits.dart';
import 'settings_pots_test.dart' show PotsSettingsFixture;

const _settings = '/chat?open=settings:p-butler';
const _profile = '/chat?open=pot:p-butler&side=profile';

final _sheet = find.byKey(const ValueKey('no-limits-sheet'));
final _money = find.byKey(const ValueKey('budget-money-switch'));
final _tokens = find.byKey(const ValueKey('budget-tokens-switch'));
final _save = find.byKey(const ValueKey('save-reach'));

Future<void> _pump(
  WidgetTester tester,
  FakeGateway gateway, {
  String location = _settings,
}) => pumpApp(
  tester,
  gateway: gateway,
  width: 375,
  height: 9000,
  location: location,
  reduceMotion: true,
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

final _card = find.byKey(const ValueKey('card-budget-b1'));
final _nothingToRaise = find.textContaining(
  'there is no limit for an approval to raise',
);

Finder _inCard(Finder matching) =>
    find.descendant(of: _card, matching: matching);

/// Butler with an open budget request and [money] left this month (null: no
/// limit at all); the answers it gets go to [answers].
FakeGateway _openRequest(
  ConversationFixture fixture, {
  required int? money,
  int? tokens,
  required List<Object?> answers,
}) {
  fixture.pots[0]['budgetLeft'] = {'moneyMicros': money, 'tokens': tokens};
  fixture.budget = {...fixture.budget, 'state': 'pending'};
  final gateway = noLimitsGateway(fixture);
  gateway.json['GET /api/pots/p-butler'] = (_) => {
    'pot': fullPotJson(fixture.pots.first, moneyMicros: money, tokens: tokens),
  };
  gateway.json['POST /api/budget-requests/b1/answer'] = (request) {
    answers.add(request.json);
    fixture.budget = {...fixture.budget, 'state': 'denied'};
    return {'budgetRequest': fixture.budget};
  };
  return gateway;
}

bool _on(WidgetTester tester, Finder finder) =>
    tester.widget<PircSwitch>(finder).value;

bool _locked(WidgetTester tester, Finder finder) =>
    tester.widget<PircSwitch>(finder).onChanged == null;

/// The PATCH bodies the Gateway got, answering each with the saved pot.
List<Map<String, Object?>> _patches(
  FakeGateway gateway,
  PotProfileFixture fixture, {
  Object? Function(Map<String, Object?> body)? refuse,
}) {
  final sent = <Map<String, Object?>>[];
  gateway.json['PATCH /api/pots/p-butler'] = (request) {
    final body = (request.json! as Map).cast<String, Object?>();
    sent.add(body);
    final refusal = refuse?.call(body);
    if (refusal != null) return refusal;
    fixture.pot = {
      ...fixture.pot,
      'permissions': body['permissions'],
      'revision': (fixture.pot['revision']! as int) + 1,
    };
    return {'pot': fixture.pot};
  };
  return sent;
}

void main() {
  testWidgets(
    'turning off the second limit asks first, and Cancel keeps it on',
    (tester) async {
      final fixture = noLimitsProfile();
      final gateway = noLimitsGateway(fixture);
      final sent = _patches(gateway, fixture);
      await _pump(tester, gateway);

      // The first one off is an ordinary change.
      await _tap(tester, _money);
      expect(_sheet, findsNothing);
      expect(_locked(tester, _tokens), isFalse);

      await _tap(tester, _tokens);
      expect(_sheet, findsOneWidget);
      expect(find.text('Turn off both limits?'), findsOneWidget);
      expect(find.textContaining('Butler wakes by itself.'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('cancel-no-limits')));
      expect(_sheet, findsNothing);
      expect(_on(tester, _tokens), isTrue);
      expect(find.byKey(const ValueKey('budget-tokens')), findsOneWidget);

      await _tap(tester, _tokens);
      await _tap(tester, find.byKey(const ValueKey('confirm-no-limits')));
      expect(_on(tester, _tokens), isFalse);
      expect(_on(tester, _money), isFalse);
      expect(find.textContaining('Both limits are off'), findsOneWidget);
      expect(sent, isEmpty, reason: 'nothing is saved before Save');

      await _tap(tester, _save);
      expect(sent.single['confirmNoLimits'], isTrue);
      final permissions = sent.single['permissions']! as Map<String, Object?>;
      expect(permissions, containsPair('budgetMoneyMonthMicros', null));
      expect(permissions, containsPair('budgetTokensDay', null));
    },
  );

  testWidgets('with only the limit asked for off there is nothing to raise', (
    tester,
  ) async {
    final answers = <Object?>[];
    // The request is for money; the daily token limit is still on.
    final gateway = _openRequest(
      ConversationFixture(),
      money: null,
      tokens: 500000,
      answers: answers,
    );
    final off = find.textContaining('This limit of Butler is off now');
    await _pump(tester, gateway, location: '/chat?open=t-butler');
    expect(_inCard(off), findsOneWidget);
    expect(_inCard(find.text('Dismiss request')), findsOneWidget);
    expect(find.text('Approve'), findsNothing);

    unawaited(showBudgetRequestSheet(tester.element(_card), 'b1'));
    await tester.pumpAndSettle();
    expect(off, findsNWidgets(2));
    expect(find.text('No budget limit'), findsNothing);
    expect(find.text('Approve'), findsNothing);
    expect(find.text('Approve another amount'), findsNothing);
    await _tap(tester, find.text('Dismiss request').last);
    expect(answers, [
      {'answer': 'deny'},
    ]);
    expect(_inCard(find.textContaining('Dismissed')), findsOneWidget);
  });

  testWidgets('a limit turned on again is turned off only by asking again', (
    tester,
  ) async {
    final fixture = noLimitsProfile(money: null);
    final gateway = noLimitsGateway(fixture);
    final sent = _patches(gateway, fixture);
    await _pump(tester, gateway);
    await _tap(tester, _tokens);
    await _tap(tester, find.byKey(const ValueKey('confirm-no-limits')));
    await _tap(tester, _money);
    expect(_sheet, findsNothing);
    await _tap(tester, _money);
    expect(_sheet, findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('cancel-no-limits')));
    await _tap(tester, _save);
    expect(sent.single, isNot(contains('confirmNoLimits')));
  });

  testWidgets('a pot without limits saves other permissions without asking', (
    tester,
  ) async {
    final fixture = noLimitsProfile(money: null, tokens: null);
    final gateway = noLimitsGateway(fixture);
    final sent = _patches(gateway, fixture);
    await _pump(tester, gateway);
    expect(_on(tester, _money), isFalse);
    expect(_on(tester, _tokens), isFalse);
    await _tap(tester, find.byKey(const ValueKey('max-works-more')));
    await _tap(tester, _save);
    expect(_sheet, findsNothing);
    expect(sent.single, isNot(contains('confirmNoLimits')));
    expect(sent.single['permissions'], containsPair('budgetTokensDay', null));
  });

  testWidgets('a save the Gateway wants confirmed asks, then saves', (
    tester,
  ) async {
    // The pot had no limits when it was read; another device has since
    // given it one without moving what this screen holds.
    final fixture = noLimitsProfile(money: null, tokens: null);
    final gateway = noLimitsGateway(fixture);
    final sent = _patches(
      gateway,
      fixture,
      refuse: (body) => body['confirmNoLimits'] == true
          ? null
          : reply(409, {
              'error': {
                'code': 'limits_unconfirmed',
                'message': 'Confirm this to save it.',
              },
            }),
    );
    await _pump(tester, gateway);
    await _tap(tester, find.byKey(const ValueKey('max-works-more')));
    await _tap(tester, _save);
    expect(_sheet, findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('cancel-no-limits')));
    expect(sent, hasLength(1), reason: 'Cancel saves nothing');
    await _tap(tester, _save);
    await _tap(tester, find.byKey(const ValueKey('confirm-no-limits')));
    expect(sent, hasLength(3));
    expect(sent.last['confirmNoLimits'], isTrue);
    expect(find.byKey(const ValueKey('saved-reach')), findsOneWidget);
  });

  testWidgets('an older Gateway keeps one limit on', (tester) async {
    final fixture = noLimitsProfile();
    await _pump(tester, noLimitsGateway(fixture, supported: false));
    await _tap(tester, _money);
    expect(_locked(tester, _tokens), isTrue);
    await _tap(tester, _tokens);
    expect(_sheet, findsNothing);
    expect(_on(tester, _tokens), isTrue);
  });

  testWidgets('the profile says a pot has no budget limit', (tester) async {
    final fixture = noLimitsProfile(money: null, tokens: null);
    await _pump(tester, noLimitsGateway(fixture), location: _profile);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('may-do-budget')),
        matching: find.text('No budget limit'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the header, the budget card and its sheet say so too', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    final answers = <Object?>[];
    final gateway = _openRequest(fixture, money: null, answers: answers);
    await _pump(tester, gateway, location: '/chat?open=t-butler');
    expect(find.textContaining('Observing · No budget limit'), findsOneWidget);
    // An approval has nothing to raise, so only dismissing is offered.
    expect(_inCard(_nothingToRaise), findsOneWidget);
    expect(_inCard(find.text('Dismiss request')), findsOneWidget);
    for (final label in ['Deny', 'Approve', 'Approve another amount']) {
      expect(_inCard(find.text(label)), findsNothing, reason: label);
    }

    unawaited(showBudgetRequestSheet(tester.element(_card), 'b1'));
    await tester.pumpAndSettle();
    expect(find.text('No budget limit'), findsOneWidget);
    expect(_nothingToRaise, findsNWidgets(2));
    expect(find.text('Dismiss request'), findsNWidgets(2));
    expect(find.text('Approve'), findsNothing);
    expect(find.text('Approve another amount'), findsNothing);

    await _tap(tester, find.text('Dismiss request').last);
    expect(answers, [
      {'answer': 'deny'},
    ]);
  });

  testWidgets('dismissing on the card denies the request', (tester) async {
    final answers = <Object?>[];
    final gateway = _openRequest(
      ConversationFixture(),
      money: null,
      answers: answers,
    );
    await _pump(tester, gateway, location: '/chat?open=t-butler');
    await _tap(tester, _inCard(find.text('Dismiss request')));
    expect(answers, [
      {'answer': 'deny'},
    ]);
    // Afterwards it reads as what was pressed.
    expect(_inCard(find.textContaining('Dismissed')), findsOneWidget);
    expect(find.textContaining('Denied'), findsNothing);
  });

  testWidgets('a limit turned on again brings the approval back', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    final gateway = _openRequest(fixture, money: null, answers: []);
    await _pump(tester, gateway, location: '/chat?open=t-butler');
    expect(_inCard(find.text('Approve')), findsNothing);

    fixture.pots[0]['budgetLeft'] = {'moneyMicros': 5000000, 'tokens': null};
    gateway.socket('/api/hints')!.push({'type': 'pots_changed'});
    await tester.pumpAndSettle();
    for (final label in ['Deny', 'Approve', 'Approve another amount']) {
      expect(_inCard(find.text(label)), findsOneWidget, reason: label);
    }
    expect(find.text('Dismiss request'), findsNothing);
    expect(_nothingToRaise, findsNothing);
  });

  testWidgets('an approval the Gateway refuses says why', (tester) async {
    // The limits went off elsewhere and this device has not heard yet.
    final gateway = _openRequest(
      ConversationFixture(),
      money: 5000000,
      answers: [],
    );
    gateway.json['POST /api/budget-requests/b1/answer'] = (_) => reply(422, {
      'error': {
        'code': 'budget_unlimited',
        'message': 'This pot has no budget limit now.',
      },
    });
    await _pump(tester, gateway, location: '/chat?open=t-butler');
    await _tap(tester, _inCard(find.text('Approve')));
    expect(
      _inCard(find.textContaining('This limit is off now')),
      findsOneWidget,
    );
    expect(_inCard(find.text('Approve')), findsOneWidget);
  });

  testWidgets('a new pot is created without limits only once confirmed', (
    tester,
  ) async {
    final gateway = noLimitsGateway(ChatFixture());
    gateway.json['GET /api/models'] = (_) => {
      'models': [
        {'provider': 'anthropic', 'id': 'claude-sonnet', 'name': 'Sonnet'},
      ],
    };
    final created = <Map<String, Object?>>[];
    gateway.json['POST /api/pots'] = (request) {
      created.add((request.json! as Map).cast<String, Object?>());
      return {'pot': potJson('p-new', 'Researcher')};
    };
    await _pump(tester, gateway, location: '/chat?open=new-pot');
    Future<void> next() => _tap(tester, find.byKey(const ValueKey('pot-next')));
    await tester.enterText(
      find.byKey(const ValueKey('pot-name')),
      'Researcher',
    );
    await next();
    await next();
    await _tap(tester, find.byKey(const ValueKey('reach-work')));
    await _tap(tester, _money);
    await _tap(tester, _tokens);
    expect(find.textContaining('Researcher wakes by itself.'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('confirm-no-limits')));
    await next();
    await next();
    expect(created.single['confirmNoLimits'], isTrue);
    expect(
      created.single['permissions'],
      containsPair('budgetMoneyMonthMicros', null),
    );
  });

  testWidgets('the settings list reads right with a pot that has none', (
    tester,
  ) async {
    final fixture = PotsSettingsFixture();
    final permissions =
        fixture.pots.first['permissions']! as Map<String, Object?>;
    fixture.pots.first['permissions'] = {
      ...permissions,
      'budgetMoneyMonthMicros': null,
      'budgetTokensDay': null,
    };
    await _pump(tester, noLimitsGateway(fixture), location: '/settings/pots');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('pots-row-p-butler')),
        matching: find.textContaining('No budget limit'),
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('A pot with no limit of its own'),
      findsOneWidget,
    );
  });
}
