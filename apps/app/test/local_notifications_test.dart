import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/notifications/notification_open.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/router.dart';

import 'support/harness.dart';
import 'support/local_notifications_fixture.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

/// The window goes behind another one, or comes back to the front.
void _window(WidgetTester tester, {required bool focused}) {
  tester.binding.handleAppLifecycleStateChanged(
    focused ? AppLifecycleState.resumed : AppLifecycleState.inactive,
  );
}

/// The whole app against [server], its window behind another one unless
/// [focused].
Future<ProviderContainer> _open(
  WidgetTester tester,
  WaitingGateway server, {
  bool focused = false,
  String location = '/chat',
  Map<String, Object> prefs = const {},
}) async {
  addTearDown(() => _window(tester, focused: true));
  _window(tester, focused: true);
  if (!focused) _window(tester, focused: false);
  final container = await pumpApp(
    tester,
    gateway: server.gateway,
    notifications: server.notifications,
    location: location,
    saved: Saved(
      prefs: {PrefKeys.gatewayUrl: 'https://gateway.test/', ...prefs},
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _hint(
  WidgetTester tester,
  WaitingGateway server,
  String type,
) async {
  server.hint(type);
  await tester.pumpAndSettle();
}

List<String> _titles(WaitingGateway server) => [
  for (final shown in server.notifications.shown) shown.title,
];

Map<String, Object?> _target(LocalNotification notification) =>
    jsonDecode(notification.target) as Map<String, Object?>;

String _location(ProviderContainer container) => container
    .read(routerProvider)
    .routeInformationProvider
    .value
    .uri
    .toString();

void main() {
  appTest('a new question notifies with its session and title', (tester) async {
    final server = WaitingGateway();
    await _open(tester, server);
    expect(server.notifications.shown, isEmpty);

    server.ask('s1');
    await _hint(tester, server, 'sessions_changed');

    final shown = server.notifications.shown.single;
    expect(shown.title, 'Check the nightly test is waiting for you');
    expect(shown.body, 'Run only the failed cases?');
    expect(shown.id, 'question:s1:q1:1');
    expect(_target(shown), {
      'type': 'question',
      'sessionId': 's1',
      'interactionId': 'q1',
      'epoch': '1',
    });

    // Read again: the same question does not notify again.
    await _hint(tester, server, 'sessions_changed');
    expect(server.notifications.shown, hasLength(1));
    expect(server.notifications.removed, isEmpty);

    // Answered elsewhere: the notification is taken back.
    server.answer('s1');
    await _hint(tester, server, 'sessions_changed');
    expect(server.notifications.removed, ['question:s1:q1:1']);
  }, variant: _mac);

  appTest('approvals, budget requests and handovers notify', (tester) async {
    final server = WaitingGateway();
    await _open(tester, server);

    server.approvals.add(WaitingGateway.approval('a1'));
    server.effects.add(WaitingGateway.effect('e1'));
    await _hint(tester, server, 'approvals_changed');
    server.budgets.add(WaitingGateway.budget('b1'));
    await _hint(tester, server, 'budget_requests_changed');
    server.handovers.add(WaitingGateway.handover('h1'));
    // The user's own proposal is not news to them.
    server.handovers.add(WaitingGateway.handover('h2', by: 'user'));
    await _hint(tester, server, 'threads_changed');

    expect(_titles(server), [
      'Tester asks to use a model',
      'Tester needs your approval',
      'Tester asks for more budget',
      'Tester proposes a handover',
    ]);
    // Nothing the pot wrote or chose is in the words.
    for (final shown in server.notifications.shown) {
      expect('${shown.title} ${shown.body}', isNot(contains('git push')));
      expect('${shown.title} ${shown.body}', isNot(contains('Nightly')));
    }
    expect(server.notifications.shown.map(_target), [
      {'type': 'approval', 'approvalId': 'a1'},
      {'type': 'effectApproval', 'effectApprovalId': 'e1'},
      {'type': 'budget', 'budgetRequestId': 'b1'},
      {'type': 'thread', 'threadId': 't-tester'},
    ]);
    for (final shown in server.notifications.shown) {
      expect(NotificationOpen.parse(shown.target), isNotNull);
    }

    server.approvals.clear();
    await _hint(tester, server, 'approvals_changed');
    expect(server.notifications.removed, ['approval:a1']);
  }, variant: _mac);

  appTest('a missed schedule run notifies', (tester) async {
    final server = WaitingGateway();
    server.schedules.add(WaitingGateway.schedule('sch1', status: null));
    await _open(tester, server);

    server.schedules[0] = WaitingGateway.schedule('sch1');
    server.schedules.add(
      WaitingGateway.schedule('sch2', run: 'run-2', notify: 'none'),
    );
    server.schedules.add(
      WaitingGateway.schedule('sch3', run: 'run-3', status: 'failed'),
    );
    await _hint(tester, server, 'schedules_changed');

    final shown = server.notifications.shown.single;
    expect(shown.title, 'Every morning was missed');
    expect(shown.body, 'Allow it to run it now, or dismiss it.');
    expect(_target(shown), {
      'type': 'run',
      'runId': 'run-1',
      'scheduleId': 'sch1',
      'action': 'view',
    });

    // Run or dismissed: taken back.
    server.schedules[0] = WaitingGateway.schedule('sch1', status: 'dismissed');
    await _hint(tester, server, 'schedules_changed');
    expect(server.notifications.removed, ['run:run-1']);
  }, variant: _mac);

  appTest('the words are in the app language', (tester) async {
    final server = WaitingGateway();
    await _open(tester, server, prefs: {PrefKeys.language: 'zh-TW'});

    server.ask('s1', name: 'New session', title: '');
    await _hint(tester, server, 'sessions_changed');

    final shown = server.notifications.shown.single;
    expect(shown.title, '新對話 正在等你回覆');
  }, variant: _mac);

  appTest('nothing notifies while the window is in front', (tester) async {
    final server = WaitingGateway();
    await _open(tester, server, focused: true);

    server.ask('s1');
    await _hint(tester, server, 'sessions_changed');
    server.approvals.add(WaitingGateway.approval('a1'));
    await _hint(tester, server, 'approvals_changed');
    expect(server.notifications.shown, isEmpty);

    // Seen there: going to another window does not bring it up.
    _window(tester, focused: false);
    await _hint(tester, server, 'sessions_changed');
    await _hint(tester, server, 'approvals_changed');
    expect(server.notifications.shown, isEmpty);
  }, variant: _mac);

  appTest('a minimised or hidden window is not in front', (tester) async {
    final server = WaitingGateway();
    await _open(tester, server);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);

    server.approvals.add(WaitingGateway.approval('a1'));
    server.hint('approvals_changed');
    // No frame is drawn while hidden; the list is read all the same.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(server.notifications.shown, hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  }, variant: _mac);

  appTest('what already waited at the start does not notify', (tester) async {
    final server = WaitingGateway();
    server.ask('s1');
    server.approvals.add(WaitingGateway.approval('a1'));
    server.effects.add(WaitingGateway.effect('e1'));
    server.budgets.add(WaitingGateway.budget('b1'));
    server.handovers.add(WaitingGateway.handover('h1'));
    server.schedules.add(WaitingGateway.schedule('sch1'));
    await _open(tester, server);
    expect(server.notifications.shown, isEmpty);
  }, variant: _mac);

  appTest('a question whose first read failed stays silent', (tester) async {
    final server = WaitingGateway();
    server.ask('s1');
    final snapshot = server.gateway.json['GET /api/sessions/s1/snapshot']!;
    server.gateway.json['GET /api/sessions/s1/snapshot'] = (_) =>
        apiError(503, 'unavailable');
    await _open(tester, server);

    server.gateway.json['GET /api/sessions/s1/snapshot'] = snapshot;
    await _hint(tester, server, 'sessions_changed');
    expect(server.notifications.shown, isEmpty);

    // A later question of that session does notify.
    server.ask('s1', question: 'q2');
    await _hint(tester, server, 'sessions_changed');
    expect(server.notifications.shown.single.id, 'question:s1:q2:1');
  }, variant: _mac);

  appTest('a second question of a waiting session notifies', (tester) async {
    final server = WaitingGateway();
    await _open(tester, server);
    server.ask('s1');
    await _hint(tester, server, 'sessions_changed');
    // The list says the same as before: the session still waits.
    server.ask('s1', question: 'q2');
    await _hint(tester, server, 'sessions_changed');
    expect(
      [for (final shown in server.notifications.shown) shown.id],
      ['question:s1:q1:1', 'question:s1:q2:1'],
    );
  }, variant: _mac);

  appTest('a reconnect or a reload does not notify again', (tester) async {
    final server = WaitingGateway();
    final container = await _open(tester, server);
    server.ask('s1');
    server.approvals.add(WaitingGateway.approval('a1'));
    server.schedules.add(WaitingGateway.schedule('sch1'));
    for (final hint in [
      'sessions_changed',
      'approvals_changed',
      'schedules_changed',
    ]) {
      await _hint(tester, server, hint);
    }
    expect(server.notifications.shown, hasLength(3));

    int reads() => server.gateway.sent('GET', '/api/model-approvals').length;
    var before = reads();
    // The hint socket reconnects: every list is read again.
    server.gateway.socket('/api/hints')!.serverClose(1006);
    await tester.pump(const Duration(seconds: 40));
    await tester.pumpAndSettle();
    expect(reads(), greaterThan(before));
    before = reads();
    // And the connection starts over.
    await container.read(connectionProvider.notifier).start();
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(reads(), greaterThan(before));

    expect(server.notifications.shown, hasLength(3));
    expect(server.notifications.removed, isEmpty);
    expect(server.notifications.removedAll, 0);

    // What appeared meanwhile still notifies, once.
    server.approvals.add(WaitingGateway.approval('a2'));
    await _hint(tester, server, 'approvals_changed');
    await _hint(tester, server, 'approvals_changed');
    expect(server.notifications.shown, hasLength(4));
  }, variant: _mac);

  appTest('an item answered in the meantime does not notify', (tester) async {
    final server = WaitingGateway();
    // The system answers about the permission only after the item is gone.
    final held = Completer<void>();
    final slow = _SlowPermission(held.future);
    server.notifications = slow;
    await _open(tester, server);

    server.approvals.add(WaitingGateway.approval('a1'));
    await _hint(tester, server, 'approvals_changed');
    server.approvals.clear();
    await _hint(tester, server, 'approvals_changed');
    held.complete();
    await tester.pumpAndSettle();

    expect(slow.shown, isEmpty);
  }, variant: _mac);

  appTest('without the permission nothing is shown', (tester) async {
    final server = WaitingGateway();
    server.notifications.granted = false;
    await _open(tester, server);
    server.approvals.add(WaitingGateway.approval('a1'));
    await _hint(tester, server, 'approvals_changed');

    expect(server.notifications.shown, isEmpty);
    // The app never asks by itself.
    expect(server.notifications.asked, 0);

    // Allowed later: what was already there stays quiet, the next one shows.
    server.notifications.granted = true;
    await _hint(tester, server, 'approvals_changed');
    server.approvals.add(WaitingGateway.approval('a2'));
    await _hint(tester, server, 'approvals_changed');
    expect(server.notifications.shown.single.id, 'approval:a2');
  }, variant: _mac);

  appTest('each category has its own switch', (tester) async {
    final server = WaitingGateway();
    await _open(tester, server, prefs: {PrefKeys.notifyNeedsYou: false});
    server.approvals.add(WaitingGateway.approval('a1'));
    await _hint(tester, server, 'approvals_changed');
    server.schedules.add(WaitingGateway.schedule('sch1'));
    await _hint(tester, server, 'schedules_changed');

    expect(server.notifications.shown.single.id, 'run:run-1');
  }, variant: _mac);

  appTest('missed runs can be off while the rest is on', (tester) async {
    final server = WaitingGateway();
    await _open(tester, server, prefs: {PrefKeys.notifyMissedRuns: false});
    server.schedules.add(WaitingGateway.schedule('sch1'));
    await _hint(tester, server, 'schedules_changed');
    server.approvals.add(WaitingGateway.approval('a1'));
    await _hint(tester, server, 'approvals_changed');

    expect(server.notifications.shown.single.id, 'approval:a1');
  }, variant: _mac);

  appTest('a sign-out takes the notifications back', (tester) async {
    final server = WaitingGateway();
    final container = await _open(tester, server);
    server.approvals.add(WaitingGateway.approval('a1'));
    await _hint(tester, server, 'approvals_changed');

    await container.read(connectionProvider.notifier).unpair();
    await tester.pumpAndSettle();

    expect(server.notifications.removedAll, 1);
  }, variant: _mac);

  appTest('a confirmation the Gateway asks for notifies once', (tester) async {
    final server = WaitingGateway();
    await _open(tester, server);
    expect(server.notifications.shown, isEmpty);

    // It puts no session into waiting for input: only the list holds it.
    server.proposals.add(WaitingGateway.proposal('s2'));
    await _hint(tester, server, 'proposals_changed');

    final shown = server.notifications.shown.single;
    expect(shown.title, 'Plan the week is waiting for you');
    expect(shown.body, 'Create this event?');
    expect(shown.id, _proposalId);
    expect(_target(shown), {
      'type': 'question',
      'sessionId': 's2',
      'interactionId': 'calendar:cp1:1',
      'epoch': '0',
    });

    await _hint(tester, server, 'proposals_changed');
    server.gateway.socket('/api/hints')!.serverClose(1006);
    await tester.pump(const Duration(seconds: 40));
    await tester.pumpAndSettle();
    expect(server.notifications.shown, hasLength(1));
    expect(server.notifications.removed, isEmpty);

    // Answered, withdrawn or expired: taken back.
    server.proposals.clear();
    await _hint(tester, server, 'proposals_changed');
    expect(server.notifications.removed, [_proposalId]);
  }, variant: _mac);

  appTest('the confirmations of a deleted chat are taken back', (tester) async {
    final server = WaitingGateway();
    await _open(tester, server);
    server.proposals.add(WaitingGateway.proposal('s2'));
    await _hint(tester, server, 'proposals_changed');

    // A deletion is announced as a change of the sessions.
    server.proposals.clear();
    await _hint(tester, server, 'sessions_changed');
    expect(server.notifications.removed, [_proposalId]);
  }, variant: _mac);

  appTest('confirmations that waited at the start stay quiet', (tester) async {
    final server = WaitingGateway();
    server.proposals.add(WaitingGateway.proposal('s2'));
    final list = server.gateway.json['GET /api/pending-proposals']!;
    server.gateway.json['GET /api/pending-proposals'] = (_) =>
        apiError(503, 'unavailable');
    await _open(tester, server);

    // The first answer it does give is what was already there.
    server.gateway.json['GET /api/pending-proposals'] = list;
    await _hint(tester, server, 'proposals_changed');
    expect(server.notifications.shown, isEmpty);

    // Also where a session that starts waiting shows the same one.
    server.ask(
      's2',
      question: 'calendar:cp1:1',
      title: 'Create this event?',
      epoch: 0,
    );
    await _hint(tester, server, 'sessions_changed');
    expect(server.notifications.shown, isEmpty);

    server.proposals.add(
      WaitingGateway.proposal(
        's3',
        id: 'p9',
        expiresAt: DateTime.utc(2000).millisecondsSinceEpoch,
      ),
    );
    await _hint(tester, server, 'proposals_changed');
    expect(server.notifications.shown, isEmpty);
  }, variant: _mac);

  appTest('one also read from a waiting session is one item', (tester) async {
    final server = WaitingGateway();
    await _open(tester, server);

    server.ask(
      's2',
      name: 'Plan the week',
      question: 'calendar:cp1:1',
      title: 'Create this event?',
      epoch: 0,
    );
    server.proposals.add(WaitingGateway.proposal('s2'));
    await _hint(tester, server, 'sessions_changed');
    await _hint(tester, server, 'proposals_changed');
    expect(server.notifications.shown.single.id, _proposalId);

    // Answered: the list says so before the session is read again, and what
    // was read of the session earlier does not bring it back.
    server.proposals.clear();
    await _hint(tester, server, 'proposals_changed');
    expect(server.notifications.removed, [_proposalId]);
    await _hint(tester, server, 'sessions_changed');
    expect(server.notifications.shown, hasLength(1));
    expect(server.notifications.removed, [_proposalId]);
  }, variant: _mac);

  appTest('confirmations follow the Needs you switch', (tester) async {
    final server = WaitingGateway();
    await _open(tester, server, prefs: {PrefKeys.notifyNeedsYou: false});
    server.proposals.add(WaitingGateway.proposal('s2'));
    await _hint(tester, server, 'proposals_changed');
    expect(server.notifications.shown, isEmpty);
  }, variant: _mac);

  appTest('a confirmation is quiet while the window is in front', (
    tester,
  ) async {
    final server = WaitingGateway();
    await _open(tester, server, focused: true);
    server.proposals.add(WaitingGateway.proposal('s2'));
    await _hint(tester, server, 'proposals_changed');
    _window(tester, focused: false);
    await _hint(tester, server, 'proposals_changed');
    expect(server.notifications.shown, isEmpty);
  }, variant: _mac);

  appTest('an older Gateway is not asked for confirmations', (tester) async {
    final server = WaitingGateway(listsProposals: false);
    await _open(tester, server);
    await _hint(tester, server, 'sessions_changed');
    expect(_proposalReads(server), 0);
    expect(
      server.gateway.socket('/api/hints')!.target.queryParameters,
      isNot(contains('proposals')),
    );

    // The rest notifies as before.
    server.approvals.add(WaitingGateway.approval('a1'));
    await _hint(tester, server, 'approvals_changed');
    expect(server.notifications.shown.single.id, 'approval:a1');
  }, variant: _mac);

  appTest('a click on a confirmation opens its question', (tester) async {
    final server = WaitingGateway();
    const path = 'GET /api/sessions/s2/interactions/calendar%3Acp1%3A1';
    server.gateway.json[path] = (_) => {
      'state': 'pending',
      'epoch': '0',
      'question': {'kind': 'confirm', 'title': 'Create this event?'},
      'choices': <Object?>[],
    };
    final container = await _open(tester, server, location: '/calendar');
    server.proposals.add(WaitingGateway.proposal('s2'));
    await _hint(tester, server, 'proposals_changed');

    _window(tester, focused: true);
    server.notifications.tap(server.notifications.shown.single.target);
    await tester.pumpAndSettle();
    expect(
      server.gateway.sent(
        'GET',
        '/api/sessions/s2/interactions/calendar%3Acp1%3A1',
      ),
      hasLength(1),
    );
    expect(_location(container), '/work?open=s2');
  }, variant: _mac);

  appTest('a click opens the item, also from another tab', (tester) async {
    final server = WaitingGateway();
    final container = await _open(tester, server, location: '/calendar');
    server.approvals.add(WaitingGateway.approval('a1'));
    server.schedules.add(WaitingGateway.schedule('sch1'));
    await _hint(tester, server, 'approvals_changed');
    await _hint(tester, server, 'schedules_changed');
    server.ask('s1');
    await _hint(tester, server, 'sessions_changed');
    final [approval, run, question] = server.notifications.shown;

    _window(tester, focused: true);
    // The item is gone by the time of the click: its page still opens and
    // reads it.
    server.approvals.clear();
    server.notifications.tap(approval.target);
    await tester.pumpAndSettle();
    expect(_location(container), startsWith('/work'));
    expect(server.gateway.sent('GET', '/api/model-approvals/a1'), isNotEmpty);

    server.notifications.tap(run.target);
    await tester.pumpAndSettle();
    expect(_location(container), '/calendar?open=run%3Arun-1');

    server.notifications.tap(question.target);
    await tester.pumpAndSettle();
    expect(
      server.gateway.sent('GET', '/api/sessions/s1/interactions/q1'),
      isNotEmpty,
    );
  }, variant: _mac);
}

const _proposalId = 'question:s2:calendar:cp1:1:0';

int _proposalReads(WaitingGateway server) =>
    server.gateway.sent('GET', '/api/pending-proposals').length;

/// Answers about the permission when [held] completes.
class _SlowPermission extends FakeLocalNotifications {
  _SlowPermission(this.held) : super(granted: true);

  final Future<void> held;

  @override
  Future<NotificationPermission> permission() async {
    await held;
    return super.permission();
  }
}
