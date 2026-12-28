import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/chat/handoff_label.dart';
import 'package:pirc_app/src/chat/thread_cards.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/handoff_fixture.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _entry = 'h1:work:w-rerun';

Future<(FakeGateway, ProviderContainer)> _pump(
  WidgetTester tester,
  HandoffFixture fixture, {
  String location = '/chat?open=t-mobile',
  double width = 375,
  double height = 2000,
  bool reduceMotion = true,
  Map<String, Object> extraPrefs = const {},
  void Function(FakeGateway gateway)? configure,
}) async {
  final gateway = fixture.install();
  configure?.call(gateway);
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: location,
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: reduceMotion,
    saved: Saved(
      prefs: {
        PrefKeys.gatewayUrl: 'https://gateway.test/',
        PrefKeys.idleMotion: false,
        ...extraPrefs,
      },
    ),
  );
  return (gateway, container);
}

Finder _entryFinder([String key = _entry]) =>
    find.byKey(ValueKey('handoff-entry-$key'));

Finder _labelFinder([String key = _entry]) =>
    find.byKey(ValueKey('handoff-label-$key'));

double _opacity(WidgetTester tester, [String key = _entry]) => tester
    .widget<Opacity>(
      find.descendant(of: _entryFinder(key), matching: find.byType(Opacity)),
    )
    .opacity;

PircPotAvatar _avatar(WidgetTester tester, [String key = _entry]) =>
    tester.widget<PircPotAvatar>(
      find.descendant(
        of: _labelFinder(key),
        matching: find.byType(PircPotAvatar),
      ),
    );

ResultIndicator _result(WidgetTester tester, [String key = _entry]) =>
    tester.widget<ResultIndicator>(
      find.descendant(
        of: _labelFinder(key),
        matching: find.byType(ResultIndicator),
      ),
    );

void _hint(FakeGateway gateway, String type) =>
    gateway.socket('/api/hints')!.push({'type': type});

Future<void> _waitForLabel(WidgetTester tester) async {
  for (var i = 0; i < 40 && find.byType(HandoffLabel).evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 1));
  }
  expect(find.byType(HandoffLabel), findsOneWidget);
}

void main() {
  appTest('capability gating: absent, unsupported, disabled or an older '
      'version shows no label and reads no handover list', (tester) async {
    final cases = <String, Map<String, Object?>?>{
      'absent': null,
      'unsupported': {'supported': false, 'enabled': true, 'version': 1},
      'disabled': {'supported': true, 'enabled': false, 'version': 1},
      'old version': {'supported': true, 'enabled': true, 'version': 0},
      'malformed version': {'supported': true, 'enabled': true, 'version': '1'},
    };
    for (final MapEntry(key: name, value: feature) in cases.entries) {
      final fixture = HandoffFixture();
      fixture.messageHandoversCapability = feature;
      final (gateway, _) = await _pump(tester, fixture);
      expect(find.byType(HandoffLabel), findsNothing, reason: name);
      expect(gateway.sent('GET', '/api/handovers'), isEmpty, reason: name);
      expect(gateway.sent('GET', '/api/handovers/h1'), isEmpty, reason: name);
      await disposeApp(tester);
    }

    final supported = HandoffFixture();
    supported.messageHandoversCapability = {
      'supported': true,
      'enabled': true,
      'version': 2,
    };
    await _pump(tester, supported);
    expect(find.byType(HandoffLabel), findsOneWidget);
  });

  appTest('a message without handoff labels reserves no footer space; a '
      'label keeps the 4 px separation from its bubble', (tester) async {
    final fixture = HandoffFixture(sessionStatus: 'idle');
    await _pump(tester, fixture, reduceMotion: true);
    final question = find.text('Who can fix #412 and update the changelog?');
    final answer = find.text(
      'I looked; it is the test timeout. I asked Tester to rerun.',
    );
    final mineBubble = find.ancestor(
      of: question,
      matching: find.byType(Bubble),
    );
    final mineBody = find
        .ancestor(of: question, matching: find.byType(Container))
        .first;
    final mineSlot = find.byKey(const ValueKey('handoff-slot-m1'));
    expect(mineSlot, findsOneWidget);
    expect(tester.getSize(mineSlot), Size.zero);
    expect(tester.getSize(mineBubble).height, tester.getSize(mineBody).height);
    expect(
      tester.getBottomLeft(mineBubble).dy,
      tester.getBottomLeft(mineBody).dy,
    );

    final potBubble = find.ancestor(of: answer, matching: find.byType(Bubble));
    final potBody = find
        .ancestor(of: answer, matching: find.byType(Container))
        .first;
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(
      tester.getTopLeft(_labelFinder()).dy - tester.getBottomLeft(potBody).dy,
      PircSpacing.stackXs,
    );
    expect(
      tester.getBottomLeft(potBubble).dy,
      greaterThan(tester.getBottomLeft(potBody).dy),
    );
  });

  appTest('absent or disabled handoff capability keeps the no-label layout '
      'without a footer gap', (tester) async {
    final cases = <String, Map<String, Object?>?>{
      'absent': null,
      'disabled': {'supported': true, 'enabled': false, 'version': 1},
    };
    for (final MapEntry(key: name, value: capability) in cases.entries) {
      final fixture = HandoffFixture(sessionStatus: 'idle');
      fixture.messageHandoversCapability = capability;
      await _pump(tester, fixture, reduceMotion: true);
      expect(find.byType(HandoffLabel), findsNothing, reason: name);
      final answer = find.text(
        'I looked; it is the test timeout. I asked Tester to rerun.',
      );
      final bubble = find.ancestor(of: answer, matching: find.byType(Bubble));
      final body = find
          .ancestor(of: answer, matching: find.byType(Container))
          .first;
      final slot = find.byKey(const ValueKey('handoff-slot-m2'));
      expect(slot, findsOneWidget, reason: name);
      expect(tester.getSize(slot), Size.zero, reason: name);
      expect(
        tester.getBottomLeft(bubble).dy,
        tester.getBottomLeft(body).dy,
        reason: name,
      );
      await disposeApp(tester);
    }
  });

  appTest('a pot-proposed handover recorded on the user message it answers '
      'stays under that user bubble, never the later pot reply', (
    tester,
  ) async {
    final fixture = DmHandoffFixture();
    fixture.handovers = [
      handoverJson(
        id: 'h-dm',
        fromPotId: 'p-butler',
        toPotId: 'p-tester',
        threadId: 't-butler',
        messageId: 'm1',
        appliedAt: at(10, 12),
      ),
    ];
    final gateway = fixture.install();
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 1600,
      location: '/chat?open=pot:p-butler',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byType(HandoffLabel),
        matching: find.byWidgetPredicate(
          (widget) => widget is Bubble && widget.mine,
        ),
      ),
      findsOneWidget,
    );
    final reply = find.text('I found the cause; handing it to Tester.');
    expect(
      tester.getTopLeft(_labelFinder('h-dm:work:w-rerun')).dy,
      lessThan(tester.getTopLeft(reply).dy),
    );
    expect(_result(tester, 'h-dm:work:w-rerun').status, ResultStatus.running);
    expect(gateway.sent('GET', '/api/handovers'), isEmpty);
    expect(gateway.sent('GET', '/api/handovers/h-dm'), isEmpty);
  });

  appTest('a handover to the user shows You and the user avatar, not a pot '
      'identity', (tester) async {
    final fixture = DmHandoffFixture();
    fixture.handovers = [
      handoverJson(
        id: 'h-dm',
        fromPotId: 'p-butler',
        toKind: 'user',
        toPotId: null,
        threadId: 't-butler',
        messageId: 'm2',
        appliedAt: at(10, 12),
      ),
    ];
    final gateway = fixture.install();
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 1600,
      location: '/chat?open=pot:p-butler',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(
      find.descendant(
        of: _labelFinder('h-dm:work:w-rerun'),
        matching: find.textContaining('You', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _labelFinder('h-dm:work:w-rerun'),
        matching: find.byType(Avatar),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _labelFinder('h-dm:work:w-rerun'),
        matching: find.byType(PircPotAvatar),
      ),
      findsNothing,
    );
    expect(_result(tester, 'h-dm:work:w-rerun').status, ResultStatus.running);
    expect(gateway.sent('GET', '/api/handovers'), isEmpty);
  });

  appTest('a confirmed handoff shows under its exact source message with '
      'receiver, work, state and no duplicate card', (tester) async {
    final handle = tester.ensureSemantics();
    final fixture = HandoffFixture();
    fixture.messages.add(
      messageJson(
        3,
        '',
        authorKind: 'system',
        threadId: 't-mobile',
        card: {'kind': 'handover', 'handoverId': 'h1'},
      ),
    );
    final (gateway, _) = await _pump(tester, fixture);
    expect(find.byType(HandoffLabel), findsOneWidget);
    final label = tester.widget<HandoffLabel>(find.byType(HandoffLabel));
    expect(label.entry.handoverId, 'h1');
    expect(label.entry.messageId, 'm2');
    expect(_labelFinder(), findsOneWidget);
    expect(
      find.descendant(
        of: _labelFinder(),
        matching: find.byIcon(LucideIcons.arrowRight),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _labelFinder(),
        matching: find.textContaining('Tester', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _labelFinder(),
        matching: find.textContaining('Rerun #412 tests', findRichText: true),
      ),
      findsOneWidget,
    );
    final avatar = _avatar(tester);
    expect(avatar.diameter, 20);
    expect(avatar.surface, PotSurface.handoff);
    expect(avatar.shapeId, 'cat');
    expect(avatar.presentation.mood, PotMood.working);
    expect(avatar.statusLabel, 'Working');
    expect(avatar.excludeSemantics, isTrue);
    final result = _result(tester);
    expect(result.status, ResultStatus.running);
    expect(result.size, ProgressRingSize.inline);
    expect(find.byType(ProgressRing), findsOneWidget);
    final semantics = tester.getSemantics(find.byType(HandoffLabel)).label;
    expect(semantics, contains('Tester, Working, Rerun #412 tests'));
    expect('Tester'.allMatches(semantics), hasLength(1));
    // The label is below the sender's text, not moved onto the card.
    final senderText = find.text(
      'I looked; it is the test timeout. I asked Tester to rerun.',
    );
    expect(
      tester.getTopLeft(_labelFinder()).dy,
      greaterThan(tester.getBottomLeft(senderText).dy),
    );
    // The original card stays where it was and now shows its decided line.
    expect(find.byType(HandoverCardView), findsOneWidget);
    expect(find.byKey(const ValueKey('card-handover-h1')), findsOneWidget);
    expect(find.text('Handover confirmed'), findsOneWidget);
    expect(find.byType(HandoffLabel), findsOneWidget);
    // The card reads its own detail; labels never read the owner-wide list.
    expect(gateway.sent('GET', '/api/handovers/h1'), hasLength(1));
    expect(gateway.sent('GET', '/api/handovers'), isEmpty);
    handle.dispose();
  });

  appTest('a label needs no detail request; a card detail never supplies a '
      'label for another message', (tester) async {
    final fixture = HandoffFixture();
    final (gateway, _) = await _pump(tester, fixture);
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(gateway.sent('GET', '/api/handovers'), isEmpty);
    expect(gateway.sent('GET', '/api/handovers/h1'), isEmpty);
    await disposeApp(tester);

    final carded = HandoffFixture();
    carded.handovers = [
      handoverJson(id: 'h-old', state: 'applied', messageId: null),
    ];
    carded.messages.add(
      messageJson(
        3,
        '',
        authorKind: 'system',
        threadId: 't-mobile',
        card: {'kind': 'handover', 'handoverId': 'h-old'},
      ),
    );
    carded.messages.add(
      messageJson(
        4,
        'A later live message',
        authorId: 'p-research',
        createdAt: at(10, 23),
        threadId: 't-mobile',
      ),
    );
    final (second, _) = await _pump(tester, carded);
    expect(find.byType(HandoffLabel), findsNothing);
    expect(find.byKey(const ValueKey('card-handover-h-old')), findsOneWidget);
    expect(find.text('Handover confirmed'), findsOneWidget);
    expect(second.sent('GET', '/api/handovers/h-old'), hasLength(1));
    expect(second.sent('GET', '/api/handovers'), isEmpty);
  });

  appTest('a proposal or rejected handoff stays on its card with no label', (
    tester,
  ) async {
    for (final state in ['proposed', 'rejected']) {
      final fixture = HandoffFixture();
      fixture.handovers = [handoverJson(state: state)];
      fixture.messages.add(
        messageJson(
          3,
          '',
          authorKind: 'system',
          threadId: 't-mobile',
          card: {'kind': 'handover', 'handoverId': 'h1'},
        ),
      );
      final (gateway, _) = await _pump(tester, fixture);
      expect(find.byType(HandoffLabel), findsNothing, reason: state);
      expect(find.byKey(const ValueKey('card-handover-h1')), findsOneWidget);
      if (state == 'proposed') {
        expect(find.text('Researcher proposes a handover'), findsOneWidget);
        expect(find.text('Review'), findsOneWidget);
      } else {
        expect(find.text('Handover rejected'), findsOneWidget);
      }
      expect(gateway.sent('GET', '/api/handovers'), isEmpty);
      await disposeApp(tester);
    }
  });

  appTest('missing or unreliable source never guesses another message and '
      'keeps the original record', (tester) async {
    final fixture = HandoffFixture();
    fixture.handovers = [
      handoverJson(id: 'h-no-message', state: 'applied', messageId: null),
      handoverJson(id: 'h-other-thread', threadId: 't-elsewhere'),
      handoverJson(id: 'h-gone', messageId: 'm-missing'),
      handoverJson(id: 'h-empty-message', messageId: ''),
    ];
    fixture.messages.add(
      messageJson(
        3,
        '',
        authorKind: 'system',
        threadId: 't-mobile',
        card: {'kind': 'handover', 'handoverId': 'h-no-message'},
      ),
    );
    final (gateway, _) = await _pump(tester, fixture);
    expect(find.byType(HandoffLabel), findsNothing);
    expect(
      find.byKey(const ValueKey('card-handover-h-no-message')),
      findsOneWidget,
    );
    expect(find.text('Handover confirmed'), findsOneWidget);
    expect(gateway.sent('GET', '/api/handovers'), isEmpty);
  });

  appTest('a deleted receiver is named as the record names it', (tester) async {
    final fixture = HandoffFixture();
    fixture.handovers = [handoverJson(toPotId: null, toName: 'Tester')];
    await _pump(tester, fixture);
    expect(
      find.descendant(
        of: _labelFinder(),
        matching: find.textContaining('Tester', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _labelFinder(), matching: find.byType(PircPotAvatar)),
      findsNothing,
    );
  });

  appTest('a deleted receiver pot keeps the label with no avatar and no '
      'guessed identity', (tester) async {
    final handle = tester.ensureSemantics();
    final fixture = HandoffFixture();
    fixture.handovers = [handoverJson(toPotId: null)];
    final (gateway, _) = await _pump(tester, fixture);
    expect(find.byType(HandoffLabel), findsOneWidget);
    final entry = tester.widget<HandoffLabel>(find.byType(HandoffLabel)).entry;
    expect(entry.toKind, 'pot');
    expect(entry.toPotId, isNull);
    expect(entry.receiverDeleted, isTrue);
    expect(
      find.descendant(of: _labelFinder(), matching: find.byType(PircPotAvatar)),
      findsNothing,
    );
    expect(
      find.descendant(of: _labelFinder(), matching: find.byType(Avatar)),
      findsNothing,
    );
    expect(
      find.descendant(
        of: _labelFinder(),
        matching: find.textContaining('Tester', findRichText: true),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: _labelFinder(),
        matching: find.textContaining('Rerun #412 tests', findRichText: true),
      ),
      findsOneWidget,
    );
    final semantics = tester.getSemantics(find.byType(HandoffLabel)).label;
    expect(semantics, isNot(contains('Tester')));
    expect(semantics, contains('Rerun #412 tests'));
    expect(gateway.sent('GET', '/api/handovers'), isEmpty);
    handle.dispose();
  });

  appTest('a null fromPotId is independent of a live receiver', (tester) async {
    final fixture = HandoffFixture();
    fixture.handovers = [handoverJson(fromPotId: null)];
    await _pump(tester, fixture);
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(
      find.descendant(
        of: _labelFinder(),
        matching: find.textContaining('Tester', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(_avatar(tester).diameter, 20);
  });

  appTest('the receiver shows received first and continues into working or '
      'waiting only from the real session state, updating in place', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final fixture = HandoffFixture(sessionStatus: 'idle');
    final (gateway, _) = await _pump(tester, fixture);
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(_avatar(tester).presentation.mood, PotMood.received);
    expect(_avatar(tester).statusLabel, 'Message received');
    expect(
      tester.getSemantics(find.byType(HandoffLabel)).label,
      contains('Tester, Result unknown, Rerun #412 tests'),
    );
    expect(_result(tester).status, ResultStatus.unknown);
    expect(find.byType(ProgressRing), findsNothing);
    expect(_opacity(tester), 1);

    fixture.setSessionStatus('s-rerun', 'running');
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(_avatar(tester).presentation.mood, PotMood.working);
    expect(_avatar(tester).statusLabel, 'Working');
    expect(_result(tester).status, ResultStatus.running);
    expect(find.byType(ProgressRing), findsOneWidget);
    expect(gateway.sent('GET', '/api/sessions/s-rerun/snapshot'), isEmpty);
    expect(_opacity(tester), 1);

    fixture.setSessionStatus('s-rerun', 'waiting_input');
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(_avatar(tester).presentation.mood, PotMood.waiting);
    // The avatar's localized state is the same fact read once in the label.
    expect(_avatar(tester).statusLabel, 'Waiting for you');
    expect(_result(tester).status, ResultStatus.needsInput);
    expect(find.byType(ProgressRing), findsNothing);
    expect(_opacity(tester), 1);

    fixture.setSessionStatus('s-rerun', null);
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(find.byType(HandoffLabel), findsOneWidget);
    // The brief received acknowledgement is over; no unrelated rebuild
    // revived it.
    expect(_avatar(tester).presentation.mood, PotMood.idle);
    expect(_avatar(tester).statusLabel, 'Idle');
    expect(_result(tester).status, ResultStatus.unknown);
    expect(_opacity(tester), 1);
    handle.dispose();
  });

  appTest('received times out on its own timer and is not replayed by an '
      'unrelated rebuild', (tester) async {
    final fixture = HandoffFixture(sessionStatus: 'idle');
    final (gateway, _) = await _pump(tester, fixture);
    expect(_avatar(tester).presentation.mood, PotMood.received);
    await tester.pump(PircMotion.react + const Duration(milliseconds: 1));
    await tester.pump();
    expect(_avatar(tester).presentation.mood, PotMood.idle);
    expect(_avatar(tester).statusLabel, 'Idle');
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(_avatar(tester).presentation.mood, PotMood.idle);
    expect(_result(tester).status, ResultStatus.unknown);
  });

  appTest('stopping keeps its result mark without implying the receiver is '
      'running', (tester) async {
    final fixture = HandoffFixture();
    final (gateway, _) = await _pump(tester, fixture);
    expect(_avatar(tester).presentation.mood, PotMood.working);
    expect(_result(tester).status, ResultStatus.running);

    fixture.setSessionStatus('s-rerun', 'stopping');
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(_result(tester).status, ResultStatus.stopping);
    expect(_avatar(tester).presentation.mood, isNot(PotMood.working));
    expect(_avatar(tester).statusLabel, isNot('Working'));

    await tester.pump(PircMotion.react + const Duration(milliseconds: 1));
    await tester.pump();
    expect(_avatar(tester).presentation.mood, PotMood.idle);
    expect(_result(tester).status, ResultStatus.stopping);
  });

  appTest('a work re-handed to another pot stops the old receiver breathing', (
    tester,
  ) async {
    final fixture = HandoffFixture();
    final (gateway, _) = await _pump(tester, fixture);
    expect(_avatar(tester).presentation.mood, PotMood.working);
    expect(_result(tester).status, ResultStatus.running);

    fixture.works[0]['potId'] = 'p-research';
    _hint(gateway, 'pots_changed');
    await tester.pumpAndSettle();
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(_result(tester).status, ResultStatus.unknown);
    expect(_avatar(tester).presentation.mood, isNot(PotMood.working));
    expect(_avatar(tester).statusLabel, isNot('Working'));
    await tester.pump(PircMotion.react + const Duration(milliseconds: 1));
    await tester.pump();
    expect(_avatar(tester).presentation.mood, PotMood.idle);
  });

  appTest('terminal run facts update the label in place; applied never '
      'implies success', (tester) async {
    final handle = tester.ensureSemantics();
    final fixture = HandoffFixture(sessionStatus: null);
    fixture.snapshots['s-rerun'] = snapshotJson(status: 'succeeded');
    final (gateway, _) = await _pump(tester, fixture);
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(_result(tester).status, ResultStatus.partial);
    expect(find.byType(ProgressRing), findsNothing);
    expect(
      find.descendant(
        of: _labelFinder(),
        matching: find.textContaining('Run finished', findRichText: true),
      ),
      findsNothing,
      reason:
          'the label keeps the compact name and work; the mark carries state',
    );
    expect(
      tester.getSemantics(find.byType(HandoffLabel)).label,
      contains('Tester, Run finished, Rerun #412 tests'),
    );
    expect(_opacity(tester), 1);

    fixture.snapshots['s-rerun'] = snapshotJson(
      status: 'failed',
      failureReason: 'Exit code 1',
    );
    fixture.touchSession('s-rerun');
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(_result(tester).status, ResultStatus.failed);
    expect(
      tester.getSemantics(find.byType(HandoffLabel)).label,
      contains('Tester, Run failed, Rerun #412 tests'),
    );

    fixture.snapshots['s-rerun'] = snapshotJson(status: 'cancelled');
    fixture.touchSession('s-rerun');
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(_result(tester).status, ResultStatus.cancelled);
    expect(
      tester.getSemantics(find.byType(HandoffLabel)).label,
      contains('Tester, Stopped, Rerun #412 tests'),
    );

    fixture.snapshots['s-rerun'] = snapshotJson(status: 'interrupted');
    fixture.touchSession('s-rerun');
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(_result(tester).status, ResultStatus.cancelled);
    expect(
      tester.getSemantics(find.byType(HandoffLabel)).label,
      contains('Tester, Interrupted, Rerun #412 tests'),
    );

    fixture.snapshots['s-rerun'] = snapshotJson(
      status: 'running',
      interactions: [
        {'id': 'q1', 'status': 'pending'},
      ],
    );
    fixture.touchSession('s-rerun');
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(_result(tester).status, ResultStatus.needsInput);

    fixture.snapshots['s-rerun'] = snapshotJson(status: 'something_new');
    fixture.touchSession('s-rerun');
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(_result(tester).status, ResultStatus.unknown);
    handle.dispose();
  });

  appTest('multiple works on one message get independent labels and states', (
    tester,
  ) async {
    final fixture = HandoffFixture();
    fixture.handovers = [
      handoverJson(
        items: [
          {
            'kind': 'work',
            'ref': 'w-rerun',
            'label': 'Rerun #412 tests',
            'fit': 'ok',
          },
          {
            'kind': 'work',
            'ref': 'w-changelog',
            'label': 'Update changelog',
            'fit': 'ok',
          },
          {
            'kind': 'work',
            'ref': 'w-stopped',
            'label': 'Did not move',
            'fit': 'stop',
          },
        ],
      ),
    ];
    fixture.works.add(
      workJson(
        id: 'w-changelog',
        title: 'Update changelog',
        sessionId: 's-changelog',
      ),
    );
    fixture.workTab.sessions.add(
      sessionJson(
        's-changelog',
        'Update changelog',
        runStatus: 'waiting_input',
        updatedAt: at(10, 22),
      ),
    );
    final (gateway, _) = await _pump(tester, fixture);
    expect(find.byType(HandoffLabel), findsNWidgets(2));
    expect(_labelFinder('h1:work:w-rerun'), findsOneWidget);
    expect(_labelFinder('h1:work:w-changelog'), findsOneWidget);
    expect(_labelFinder('h1:work:w-stopped'), findsNothing);
    expect(
      find.descendant(
        of: _labelFinder('h1:work:w-rerun'),
        matching: find.textContaining('Rerun #412 tests', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _labelFinder('h1:work:w-changelog'),
        matching: find.textContaining('Update changelog', findRichText: true),
      ),
      findsOneWidget,
    );
    final avatars = tester
        .widgetList<PircPotAvatar>(
          find.descendant(
            of: find.byType(HandoffLabel),
            matching: find.byType(PircPotAvatar),
          ),
        )
        .toList();
    expect(
      [for (final avatar in avatars) avatar.presentation.mood],
      [PotMood.working, PotMood.waiting],
    );

    fixture.setSessionStatus('s-rerun', 'waiting_input');
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(find.byType(HandoffLabel), findsNWidgets(2));
    expect(
      tester
          .widget<PircPotAvatar>(
            find.descendant(
              of: _labelFinder('h1:work:w-rerun'),
              matching: find.byType(PircPotAvatar),
            ),
          )
          .presentation
          .mood,
      PotMood.waiting,
    );
    final labels = tester
        .widgetList<HandoffLabel>(find.byType(HandoffLabel))
        .toList();
    expect(
      [for (final label in labels) label.entry.ref],
      ['w-rerun', 'w-changelog'],
    );
    // Each label changed in place; no new labels were added.
    expect(_labelFinder('h1:work:w-rerun'), findsOneWidget);
    expect(_labelFinder('h1:work:w-changelog'), findsOneWidget);
  });

  appTest('multiple handovers on one message are ordered by appliedAt and '
      'keyed by handover and item', (tester) async {
    final fixture = HandoffFixture();
    fixture.handovers = [
      handoverJson(
        id: 'h-later',
        appliedAt: at(10, 25),
        items: [
          {
            'kind': 'reminder',
            'ref': 'r1',
            'label': 'Late reminder',
            'fit': 'ok',
          },
        ],
      ),
      handoverJson(
        id: 'h-earlier',
        appliedAt: at(10, 22),
        items: [
          {
            'kind': 'reminder',
            'ref': 'r1',
            'label': 'Early reminder',
            'fit': 'ok',
          },
        ],
      ),
    ];
    final (gateway, _) = await _pump(tester, fixture);
    final labels = tester
        .widgetList<HandoffLabel>(find.byType(HandoffLabel))
        .toList();
    expect(
      [for (final label in labels) label.entry.key],
      ['h-earlier:reminder:r1', 'h-later:reminder:r1'],
    );
    expect(
      find.descendant(
        of: _labelFinder('h-earlier:reminder:r1'),
        matching: find.textContaining('Early reminder', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _labelFinder('h-later:reminder:r1'),
        matching: find.textContaining('Late reminder', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(_labelFinder('h-later:reminder:r1')).dy -
          tester.getBottomLeft(_labelFinder('h-earlier:reminder:r1')).dy,
      PircSpacing.stackXs,
    );
    expect(gateway.sent('GET', '/api/handovers'), isEmpty);
  });

  appTest('a collapsed body keeps the handoff label outside the fold', (
    tester,
  ) async {
    final fixture = HandoffFixture();
    fixture.messages[1] = messageJson(
      2,
      List.generate(20, (i) => 'Line $i of the long message').join('\n'),
      authorId: 'p-research',
      createdAt: at(10, 21),
      threadId: 't-mobile',
    );
    await _pump(tester, fixture);
    expect(find.text('Show full message'), findsOneWidget);
    expect(find.byType(HandoffLabel), findsOneWidget);
    final list = find.byKey(const ValueKey('thread-list'));
    expect(
      tester.getRect(_labelFinder()).overlaps(tester.getRect(list)),
      isTrue,
    );
    final height = tester.getSize(_labelFinder()).height;
    await tester.tap(find.text('Show full message'));
    await tester.pumpAndSettle();
    expect(find.text('Collapse'), findsOneWidget);
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(tester.getSize(_labelFinder()).height, height);
    expect(
      find.descendant(
        of: _labelFinder(),
        matching: find.textContaining('Line 19', findRichText: true),
      ),
      findsNothing,
    );
    expect(
      tester.getRect(_labelFinder()).overlaps(tester.getRect(list)),
      isTrue,
    );
  });

  appTest('a retained message and a deleted sender keep the label; a source '
      'message that is gone shows none', (tester) async {
    final fixture = HandoffFixture();
    fixture.messages[1] = messageJson(
      2,
      'I looked; it is the test timeout. I asked Tester to rerun.',
      authorName: 'Researcher',
      createdAt: at(10, 21),
      threadId: 't-mobile',
    );
    fixture.handovers = [handoverJson(fromPotId: null)];
    await _pump(tester, fixture);
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(
      find.descendant(
        of: _labelFinder(),
        matching: find.textContaining('Tester', findRichText: true),
      ),
      findsOneWidget,
    );

    await disposeApp(tester);
    final missing = HandoffFixture();
    missing.messages = [missing.messages.first];
    missing.handovers = [handoverJson(messageId: 'm2')];
    await _pump(tester, missing);
    expect(find.byType(HandoffLabel), findsNothing);
  });

  appTest('a late confirmation expands in place and a rejection removes the '
      'label while the original card stays', (tester) async {
    final fixture = HandoffFixture();
    fixture.handovers = [handoverJson(state: 'proposed', revision: 1)];
    fixture.messages.add(
      messageJson(
        3,
        '',
        authorKind: 'system',
        threadId: 't-mobile',
        card: {'kind': 'handover', 'handoverId': 'h1'},
      ),
    );
    final (gateway, _) = await _pump(tester, fixture);
    expect(find.byType(HandoffLabel), findsNothing);
    expect(find.text('Researcher proposes a handover'), findsOneWidget);
    final systemCards = find.byType(HandoverCardView).evaluate().length;
    final reads = gateway.sent('GET', '/api/threads/t-mobile/messages').length;

    fixture.handovers = [handoverJson(state: 'applied', revision: 2)];
    _hint(gateway, 'threads_changed');
    await tester.pumpAndSettle();
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(find.text('Handover confirmed'), findsOneWidget);
    expect(find.byType(HandoverCardView).evaluate().length, systemCards);
    final confirmedReads = gateway
        .sent('GET', '/api/threads/t-mobile/messages')
        .length;
    expect(confirmedReads, greaterThan(reads));

    fixture.handovers = [handoverJson(state: 'rejected', revision: 3)];
    _hint(gateway, 'threads_changed');
    await tester.pumpAndSettle();
    expect(find.byType(HandoffLabel), findsNothing);
    expect(find.byKey(const ValueKey('card-handover-h1')), findsOneWidget);
    expect(find.text('Handover rejected'), findsOneWidget);
    expect(
      gateway.sent('GET', '/api/threads/t-mobile/messages').length,
      greaterThan(confirmedReads),
    );
    expect(gateway.sent('GET', '/api/handovers'), isEmpty);
  });

  appTest('a refresh updates labels without duplicate entries or replay', (
    tester,
  ) async {
    final fixture = HandoffFixture(sessionStatus: 'idle');
    final (gateway, _) = await _pump(
      tester,
      fixture,
      reduceMotion: false,
      extraPrefs: {PrefKeys.motion: 'full'},
    );
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(_opacity(tester), 1);
    final reads = gateway.sent('GET', '/api/threads/t-mobile/messages').length;
    for (var i = 0; i < 2; i++) {
      _hint(gateway, 'threads_changed');
      await tester.pumpAndSettle();
      expect(find.byType(HandoffLabel), findsOneWidget);
      expect(_opacity(tester), 1);
    }
    expect(
      gateway.sent('GET', '/api/threads/t-mobile/messages').length,
      greaterThan(reads),
    );
    expect(gateway.sent('GET', '/api/handovers'), isEmpty);
  });

  appTest('a backfill page carries its own handoff label at the end state '
      'without duplicate card or replay', (tester) async {
    final fixture = HandoffFixture(sessionStatus: 'idle');
    fixture.handovers = [handoverJson(messageId: 'm50')];
    fixture.messages = [
      for (var seq = 51; seq <= 100; seq++)
        messageJson(
          seq,
          'Message $seq',
          authorId: 'p-research',
          createdAt: at(9) + seq * 1000,
          threadId: 't-mobile',
        ),
    ];
    fixture.older[51] = [
      messageJson(
        50,
        'Older handoff source',
        authorId: 'p-research',
        createdAt: at(9) + 50000,
        threadId: 't-mobile',
      ),
    ];
    final (gateway, _) = await _pump(
      tester,
      fixture,
      height: 812,
      reduceMotion: false,
      extraPrefs: {PrefKeys.motion: 'full'},
    );
    expect(find.byType(HandoffLabel), findsNothing);
    expect(find.byType(HandoverCardView), findsNothing);
    await tester.dragUntilVisible(
      find.text('Older handoff source'),
      find.byKey(const ValueKey('thread-list')),
      const Offset(0, 400),
    );
    await tester.pumpAndSettle();
    expect(find.byType(HandoffLabel), findsOneWidget);
    final label = tester.widget<HandoffLabel>(find.byType(HandoffLabel));
    expect(label.entry.messageId, 'm50');
    expect(label.entry.handoverId, 'h1');
    expect(_entryFinder(), findsOneWidget);
    expect(_opacity(tester), 1);
    // Refreshing the thread again keeps the handoff on its exact message.
    _hint(gateway, 'threads_changed');
    await tester.pumpAndSettle();
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(_labelFinder(), findsOneWidget);
    expect(find.byType(HandoverCardView), findsNothing);
    expect(gateway.sent('GET', '/api/handovers'), isEmpty);
    expect(gateway.sent('GET', '/api/handovers/h1'), isEmpty);
  });

  appTest('history labels start at the end state in full motion', (
    tester,
  ) async {
    final fixture = HandoffFixture(sessionStatus: 'idle');
    await _pump(
      tester,
      fixture,
      reduceMotion: false,
      extraPrefs: {PrefKeys.motion: 'full'},
    );
    expect(find.byType(HandoffLabel), findsOneWidget);
    expect(_opacity(tester), 1);
    expect(_entryFinder().hitTestable(), findsOneWidget);
  });

  appTest('a live confirmation grows and fades over 300 ms and snaps under '
      'reduced motion, off and a midway switch', (tester) async {
    Future<(FakeGateway, ProviderContainer, HandoffFixture)> live({
      bool reduceMotion = false,
      Map<String, Object> prefs = const {PrefKeys.motion: 'full'},
    }) async {
      final fixture = HandoffFixture(sessionStatus: 'idle');
      fixture.handovers = [handoverJson(state: 'proposed')];
      final (gateway, container) = await _pump(
        tester,
        fixture,
        reduceMotion: reduceMotion,
        extraPrefs: prefs,
      );
      expect(find.byType(HandoffLabel), findsNothing);
      fixture.handovers = [handoverJson(state: 'applied')];
      _hint(gateway, 'threads_changed');
      return (gateway, container, fixture);
    }

    // Full motion: start at 0, mid-frame grows, end settles.
    final (liveGateway, _, _) = await live();
    await _waitForLabel(tester);
    expect(liveGateway.sent('GET', '/api/handovers'), isEmpty);
    expect(_opacity(tester), 0);
    expect(tester.getSize(_entryFinder()).height, 0);
    await tester.pump(const Duration(milliseconds: 150));
    final midOpacity = _opacity(tester);
    final midHeight = tester.getSize(_entryFinder()).height;
    expect(midOpacity, greaterThan(0));
    expect(midOpacity, lessThan(1));
    expect(midHeight, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 1));
    expect(_opacity(tester), 1);
    expect(tester.getSize(_entryFinder()).height, greaterThan(midHeight));
    expect(
      tester.getSize(_entryFinder()).height,
      tester.getSize(_labelFinder()).height + PircSpacing.stackXs,
    );
    await disposeApp(tester);

    // Reduced motion goes straight to the end.
    await live(reduceMotion: true);
    await _waitForLabel(tester);
    expect(_opacity(tester), 1);
    await disposeApp(tester);
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();

    // Motion fully off goes straight to the end.
    await live(prefs: {PrefKeys.motion: 'off'});
    await _waitForLabel(tester);
    expect(_opacity(tester), 1);
    await disposeApp(tester);

    // Switching to off midway finishes at the end.
    final (_, container, _) = await live();
    await _waitForLabel(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(_opacity(tester), lessThan(1));
    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.off);
    await tester.pump();
    expect(_opacity(tester), 1);
  });

  appTest('a handoff work indicator uses the authoritative check round, not '
      'the applied handover', (tester) async {
    final handle = tester.ensureSemantics();
    final fixture = HandoffFixture(sessionStatus: null);
    fixture.snapshots['s-rerun'] = snapshotJson(status: 'succeeded');
    final (gateway, _) = await _pump(tester, fixture);
    expect(_result(tester).status, ResultStatus.partial);
    expect(
      tester.getSemantics(find.byType(HandoffLabel)).label,
      contains('Tester, Run finished, Rerun #412 tests'),
    );
    expect(gateway.sent('GET', '/api/sessions/s-rerun/checks'), isEmpty);
    expect(gateway.sent('POST', '/api/sessions/s-rerun/checks'), isEmpty);
    handle.dispose();
  });

  appTest('verified, checksFailed, checking and unknown rounds update the '
      'handoff indicator in place with round identity', (tester) async {
    final handle = tester.ensureSemantics();
    final fixture = HandoffFixture(sessionStatus: null);
    fixture.snapshots['s-rerun'] = snapshotJson(status: 'succeeded');
    final (gateway, _) = await _pump(
      tester,
      fixture,
      configure: (gateway) => setRunChecksCapability(gateway),
    );
    expect(_result(tester).status, ResultStatus.partial);

    fixture.snapshots['s-rerun'] = {
      'run': {
        'id': 'r1',
        'status': 'succeeded',
        'verification': verificationRoundJson(
          id: 'round-10',
          runId: 'r1',
          seq: 1,
          outcome: 'checking',
          checks: [checkSpecJson()],
        ),
      },
      'interactions': <Object?>[],
    };
    _hint(gateway, 'run_checks_changed');
    await tester.pumpAndSettle();
    expect(_result(tester).status, ResultStatus.running);
    expect(_result(tester).semanticLabel, 'Running checks');
    expect(find.byType(ProgressRing), findsOneWidget);
    expect(
      tester.getSemantics(find.byType(HandoffLabel)).label,
      contains('Tester, Running checks, Rerun #412 tests'),
    );
    final checkingKey = _result(tester).key;

    fixture.snapshots['s-rerun'] = {
      'run': {
        'id': 'r1',
        'status': 'succeeded',
        'verification': verifiedRoundJson(
          id: 'round-10',
          runId: 'r1',
          seq: 1,
          passed: 32,
        ),
      },
      'interactions': <Object?>[],
    };
    _hint(gateway, 'run_checks_changed');
    await tester.pumpAndSettle();
    expect(_result(tester).status, ResultStatus.completed);
    expect(_result(tester).semanticLabel, 'Checks passed');
    expect(_result(tester).key, checkingKey);
    expect(
      tester.getSemantics(find.byType(HandoffLabel)).label,
      'Tester, Checks passed, Rerun #412 tests',
    );

    fixture.snapshots['s-rerun'] = {
      'run': {
        'id': 'r1',
        'status': 'succeeded',
        'verification': verificationRoundJson(
          id: 'round-11',
          runId: 'r1',
          seq: 2,
          outcome: 'checksFailed',
          checks: [checkSpecJson()],
          results: [checkResultJson(state: 'failed', exitCode: 1)],
        ),
      },
      'interactions': <Object?>[],
    };
    _hint(gateway, 'run_checks_changed');
    await tester.pumpAndSettle();
    expect(_result(tester).status, ResultStatus.partial);
    expect(_result(tester).semanticLabel, 'Checks failed');
    expect(_result(tester).key, isNot(checkingKey));
    expect(find.byType(ProgressRing), findsNothing);
    expect(
      tester.getSemantics(find.byType(HandoffLabel)).label,
      contains('Tester, Checks failed, Rerun #412 tests'),
    );

    fixture.snapshots['s-rerun'] = {
      'run': {
        'id': 'r1',
        'status': 'succeeded',
        'verification': verificationRoundJson(
          id: '',
          runId: 'r1',
          seq: 0,
          outcome: 'unknown',
          reason: 'host_unsupported',
          checks: [],
          results: [],
        ),
      },
      'interactions': <Object?>[],
    };
    _hint(gateway, 'run_checks_changed');
    await tester.pumpAndSettle();
    expect(_result(tester).status, ResultStatus.unknown);
    expect(_result(tester).semanticLabel, 'Checks unknown');
    expect(find.byType(ProgressRing), findsNothing);
    expect(
      tester.getSemantics(find.byType(HandoffLabel)).label,
      contains('Tester, Checks unknown, Rerun #412 tests'),
    );
    expect(gateway.sent('POST', '/api/sessions/s-rerun/checks'), isEmpty);
    expect(gateway.sent('GET', '/api/sessions/s-rerun/checks'), isEmpty);
    handle.dispose();
  });

  appTest('an unsupported runChecks Gateway keeps the handoff neutral', (
    tester,
  ) async {
    final fixture = HandoffFixture(sessionStatus: null);
    fixture.snapshots['s-rerun'] = {
      'run': {
        'id': 'r1',
        'status': 'succeeded',
        'verification': verifiedRoundJson(runId: 'r1'),
      },
      'interactions': <Object?>[],
    };
    final (gateway, _) = await _pump(tester, fixture);
    expect(_result(tester).status, ResultStatus.partial);
    expect(_result(tester).semanticLabel, 'Run finished');
    expect(
      tester.getSemantics(find.byType(HandoffLabel)).label,
      contains('Tester, Run finished, Rerun #412 tests'),
    );
    expect(gateway.sent('POST', '/api/sessions/s-rerun/checks'), isEmpty);
  });
}
