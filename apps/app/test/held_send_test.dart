// A message the Gateway refuses because it is updating stays in the composer
// and is sent once by itself when the update is over, unless the draft was
// edited, the send cancelled or the app restarted.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/updates/update_plan.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

final _held = find.byKey(const ValueKey('held-send'));
final _cancel = find.byKey(const ValueKey('held-send-cancel'));
final _workField = find.byKey(const Key('composer-field'));
final _threadField = find.byKey(const ValueKey('thread-composer-field'));

/// A Gateway whose update refuses [_refusing] until [over].
class _Update {
  _Update(this.gateway, this.route) {
    gateway.capabilities = {
      ...gateway.capabilities,
      'features': {
        ...gateway.capabilities['features']! as Map,
        'updatePlan': {'supported': true, 'enabled': true, 'version': 1},
      },
    };
    gateway.json['GET /api/updates/plan'] = (_) => {
      'available': true,
      'draining': running,
      'active': null,
      'last': null,
    };
    final saved = gateway.json[route]!;
    gateway.json[route] = (request) =>
        running ? apiError(409, 'update_draining', 'draining') : saved(request);
  }

  final FakeGateway gateway;
  final String route;
  bool running = true;

  List<Map> get posts => [
    for (final request in gateway.sent('POST', route.split(' ').last))
      request.json! as Map,
  ];
}

_Update _work() {
  final session = FixtureSession('joined-mid-stream.json');
  (session.snapshot['session']! as Map)['binding'] = {
    'version': 1,
    'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
    'execution': {
      'generation': 7,
      'workspaceId': 'm3air:notes',
      'nodeId': null,
      'modeId': 'default',
    },
  };
  final gateway = session.install();
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
  gateway.json['POST /api/sessions/s2/commands'] = (request) => reply(202, {
    'command': {
      'id': (request.json! as Map)['commandId'],
      'sessionId': 's2',
      'status': 'accepted',
    },
  });
  return _Update(gateway, 'POST /api/sessions/s2/commands');
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  _Update update, {
  String location = '/work?open=s2',
  Saved? saved,
}) => pumpApp(
  tester,
  gateway: update.gateway,
  width: 375,
  height: 2000,
  location: location,
  saved: saved,
  reduceMotion: true,
  overrides: [
    clockProvider.overrideWithValue(() => fixedNow),
    updatePlanPollProvider.overrideWithValue(const Duration(seconds: 1)),
  ],
);

Future<void> _wait(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  await tester.pumpAndSettle();
}

Future<void> _send(WidgetTester tester, Finder field, String text) async {
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
  await tester.tap(
    field == _workField
        ? find.byTooltip('Send').first
        : find.byKey(const ValueKey('thread-send')),
  );
  await tester.pumpAndSettle();
}

String _text(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

void main() {
  group('work', () {
    appTest('is sent once after the update, under the same key', (
      tester,
    ) async {
      final update = _work();
      await _open(tester, update);
      await _send(tester, _workField, 'After the update');
      expect(_held, findsOneWidget);
      expect(find.text('Will be sent after the update'), findsOneWidget);
      await _wait(tester);
      expect(update.posts, hasLength(1), reason: 'not while updating');
      expect(_text(tester, _workField), 'After the update');

      update.running = false;
      await _wait(tester);
      await _wait(tester);
      expect(update.posts, hasLength(2));
      expect(update.posts.last['commandId'], update.posts.first['commandId']);
      expect(_text(tester, _workField), '');
      expect(_held, findsNothing);
    });

    appTest('is sent though another conversation is on screen', (tester) async {
      final update = _work();
      final container = await _open(tester, update);
      await _send(tester, _workField, 'After the update');
      container.read(routerProvider).go('/me');
      await tester.pumpAndSettle();

      update.running = false;
      await _wait(tester);
      expect(update.posts, hasLength(2));
    });

    appTest('is not sent once the draft was edited, even back again', (
      tester,
    ) async {
      final update = _work();
      await _open(tester, update);
      await _send(tester, _workField, 'After the update');
      await tester.enterText(_workField, 'After the update!');
      await tester.pumpAndSettle();
      expect(_held, findsNothing);
      await tester.enterText(_workField, 'After the update');

      update.running = false;
      await _wait(tester);
      expect(update.posts, hasLength(1));
      expect(_text(tester, _workField), 'After the update');
    });

    appTest('is not sent once cancelled', (tester) async {
      final update = _work();
      await _open(tester, update);
      await _send(tester, _workField, 'After the update');
      await tester.tap(_cancel);
      await tester.pumpAndSettle();
      expect(_held, findsNothing);

      update.running = false;
      await _wait(tester);
      expect(update.posts, hasLength(1));
      expect(_text(tester, _workField), 'After the update');
    });

    appTest('keeps its draft and is not sent after a restart', (tester) async {
      final update = _work();
      await _open(tester, update);
      await _send(tester, _workField, 'After the update');
      final preferences = await SharedPreferences.getInstance();
      final kept = <String, Object>{
        for (final key in preferences.getKeys()) key: preferences.get(key)!,
      };
      await disposeApp(tester);

      update.running = false;
      await _open(tester, update, saved: Saved()..prefs.addAll(kept));
      await _wait(tester);
      expect(_text(tester, _workField), 'After the update');
      expect(update.posts, hasLength(1));
      expect(_held, findsNothing);
    });
  });

  group('pot conversation', () {
    const route = 'POST /api/threads/t-butler/messages';

    (_Update, ConversationFixture) pot() {
      final fixture = ConversationFixture();
      return (_Update(fixture.install(), route), fixture);
    }

    int saved(ConversationFixture fixture) =>
        fixture.messages.where((m) => m['body'] == 'Order the parts').length;

    for (final away in [null, '/me', '/chat?open=pot:p-other']) {
      appTest(
        'is sent once after the update${away == null ? '' : ', with $away open'}',
        (tester) async {
          final (update, fixture) = pot();
          final container = await _open(
            tester,
            update,
            location: '/chat?open=pot:p-butler',
          );
          await _send(tester, _threadField, 'Order the parts');
          expect(_held, findsOneWidget);
          if (away != null) {
            container.read(routerProvider).go(away);
            await tester.pumpAndSettle();
          }

          update.running = false;
          await _wait(tester);
          await _wait(tester);
          expect(update.posts, hasLength(2));
          expect(saved(fixture), 1);
          // To the thread's own ID, not the chat's key.
          expect([
            for (final request in update.gateway.requests)
              if (request.method == 'POST' &&
                  request.path.endsWith('/messages'))
                request.path,
          ], List.filled(2, '/api/threads/t-butler/messages'));
          if (away == null) {
            expect(_text(tester, _threadField), '');
            expect(_held, findsNothing);
          }
        },
      );
    }

    appTest('is not sent once the draft was edited', (tester) async {
      final (update, fixture) = pot();
      await _open(tester, update, location: '/chat?open=pot:p-butler');
      await _send(tester, _threadField, 'Order the parts');
      await tester.enterText(_threadField, 'Order two parts');
      await tester.pumpAndSettle();
      expect(_held, findsNothing);

      update.running = false;
      await _wait(tester);
      expect(update.posts, hasLength(1));
      expect(saved(fixture), 0);
    });
  });

  group('group conversation', () {
    appTest('is sent once after the update', (tester) async {
      final fixture = GroupFixture();
      final gateway = fixture.install();
      final route = gateway.json.keys.singleWhere(
        (key) => key.startsWith('POST ') && key.endsWith('/messages'),
      );
      final update = _Update(gateway, route);
      await _open(
        tester,
        update,
        location: '/chat?open=${route.split('/')[3]}',
      );
      await _send(tester, _threadField, 'Order the parts');
      expect(_held, findsOneWidget);

      update.running = false;
      await _wait(tester);
      await _wait(tester);
      expect(update.posts, hasLength(2));
      expect(_text(tester, _threadField), '');
      expect(_held, findsNothing);
    });
  });
}
