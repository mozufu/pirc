import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/activity/activity_data.dart';
import 'package:pirc_app/src/chat/thread_data.dart';

import 'support/activity_fixtures.dart';
import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

List<Map<String, Object?>> _messages(int first, int last) => [
  for (var seq = first; seq <= last; seq++)
    messageJson(seq, 'Message $seq', authorId: 'p-butler'),
];

Map<String, Object?> _entry(int n) => activityJson(
  'x$n',
  'review',
  'p-butler',
  'Looked at its duties $n',
  at(9) + n * 60000,
);

/// Rows newest first, from [last] down to [first].
List<Map<String, Object?>> _entries(int first, int last) => [
  for (var n = last; n >= first; n--) _entry(n),
];

Map<String, Object?> _sent(String id, int minute) =>
    messageJson(minute, 'Sent $id', authorId: 'p-tester', threadId: 't-dm')
      ..['id'] = id
      ..['createdAt'] = at(9) + minute * 60000;

void main() {
  appTest('an older page of a chat that was read anew is read again', (
    tester,
  ) async {
    final fixture = ConversationFixture()..messages = _messages(71, 120);
    final gateway = fixture.install();
    final held = Completer<void>();
    gateway.json.remove('GET /api/threads/t-butler/messages');
    gateway.routes.add((request) async {
      if (request.path != '/api/threads/t-butler/messages') return null;
      final before = int.tryParse(request.query['before'] ?? '');
      if (before == null) return reply(200, {'messages': fixture.messages});
      if (before == 71) await held.future;
      return reply(200, {
        'messages': _messages(before - 50 < 1 ? 1 : before - 50, before - 1),
      });
    });
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/chat?open=t-butler',
      reduceMotion: true,
    );
    final provider = threadControllerProvider('t-butler');
    final controller = container.read(provider.notifier);
    final older = controller.loadOlder();
    // More than a page arrives: the list starts again from the newest.
    fixture.messages = _messages(171, 220);
    await controller.refresh();
    held.complete();
    await older;
    await tester.pumpAndSettle();

    expect(
      [for (final m in container.read(provider).messages) m.seq],
      [for (var seq = 121; seq <= 220; seq++) seq],
    );
  });

  appTest('an older page of the activity that was read anew is read again', (
    tester,
  ) async {
    final fixture = ActivityFixture();
    final gateway = fixture.install();
    var newest = _entries(71, 120);
    final held = Completer<void>();
    gateway.json.remove('GET /api/activity');
    gateway.routes.add((request) async {
      if (request.path != '/api/activity') return null;
      final before = request.query['before'];
      if (before == null) {
        final oldest = newest.last['id']! as String;
        return reply(200, {'activity': newest, 'nextBefore': oldest});
      }
      final cursor = int.parse(before.substring(1));
      if (cursor == 71) await held.future;
      return reply(200, {
        'activity': _entries(cursor - 50, cursor - 1),
        'nextBefore': 'x${cursor - 50}',
      });
    });
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/chat',
      reduceMotion: true,
    );
    const query = (potId: null, kind: null);
    final provider = activityFeedProvider(query);
    final watch = container.listen(provider, (_, _) {});
    addTearDown(watch.close);
    await tester.pumpAndSettle();
    final controller = container.read(provider.notifier);
    final older = controller.loadOlder();
    newest = _entries(171, 220);
    await controller.refresh();
    held.complete();
    await older;

    expect(
      [for (final e in container.read(provider).entries) e.id],
      [for (var n = 220; n >= 121; n--) 'x$n'],
    );
  });

  appTest('a new message keeps every row of a point of view', (tester) async {
    final fixture = ActivityFixture();
    final gateway = fixture.install();
    var view = {
      ...fixture.testerView,
      'sent': [_sent('s3', 3), _sent('s2', 2)],
      'nextBefore': 's2',
    };
    gateway.json['GET /api/pots/p-tester/view'] = (request) =>
        request.query['before'] == null
        ? view
        : {
            ...fixture.testerView,
            'sent': [_sent('s1', 1)],
          };
    await pumpApp(
      tester,
      gateway: gateway,
      height: 2000,
      location: '/activity?pot=p-tester&open=pov:p-tester',
      reduceMotion: true,
    );
    await tester.tap(find.byKey(const ValueKey('pov-sent-older')));
    await tester.pumpAndSettle();

    view = {
      ...fixture.testerView,
      'sent': [_sent('s4', 4), _sent('s3', 3)],
      'nextBefore': 's3',
    };
    gateway.socket('/api/hints')!.push({'type': 'threads_changed'});
    await tester.pumpAndSettle();

    for (final id in ['s4', 's3', 's2', 's1']) {
      expect(find.byKey(ValueKey('pov-sent-$id')), findsOneWidget, reason: id);
    }
    expect(find.byKey(const ValueKey('pov-sent-older')), findsNothing);
  });

  appTest('a failed older page of the activity waits for Try again', (
    tester,
  ) async {
    final fixture = ActivityFixture();
    final gateway = fixture.install();
    var fail = true;
    var older = 0;
    gateway.json['GET /api/activity'] = (request) {
      if (request.query['before'] == null) {
        return {'activity': _entries(1, 3), 'nextBefore': 'x1'};
      }
      older++;
      return fail
          ? apiError(503, 'unavailable', 'The database is busy')
          : {'activity': _entries(0, 0)};
    };
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 1400,
      location: '/activity',
      reduceMotion: true,
    );
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(older, 1);
    expect(find.text('The database is busy'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(older, 2);
    expect(find.byKey(const ValueKey('activity-x0')), findsOneWidget);
  });

  appTest('a shared notification lists every note', (tester) async {
    final fixture = ActivityFixture();
    final long = 'The third one is long. ' * 8;
    fixture.notifications = [
      {
        'id': 'n9',
        'eventId': 'ev9',
        'sourceKind': 'session',
        'sourceRef': 's-nightly',
        'condition': 'run_failed',
        'observations': [
          for (final (pot, name, note) in [
            ('p-butler', 'Butler', 'The nightly failed'),
            ('p-tester', 'Tester', 'Three timeouts'),
            ('p-research', 'Researcher', long),
          ])
            {'potId': pot, 'potName': name, 'note': note, 'createdAt': at(9)},
        ],
        'state': 'open',
        'createdAt': at(9),
        'updatedAt': at(9),
      },
    ];
    await pumpApp(
      tester,
      gateway: fixture.install(),
      height: 1600,
      location: '/activity',
      reduceMotion: true,
    );
    expect(find.text('Butler: The nightly failed'), findsOneWidget);
    expect(find.text('Tester: Three timeouts'), findsOneWidget);
    // Only the note that does not fit offers to show all of it.
    expect(find.text('Show full note'), findsOneWidget);
    final third = find.byKey(const ValueKey('note-n9-p-research'));
    final folded = tester.getSize(third).height;
    await tester.tap(find.text('Show full note'));
    await tester.pumpAndSettle();
    expect(tester.getSize(third).height, greaterThan(folded));
    expect(find.text('Show less'), findsOneWidget);
  });
}
