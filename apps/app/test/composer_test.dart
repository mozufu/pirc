import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_app/src/work/composer/composer_controller.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/updates_fixture.dart';
import 'support/work_fixtures.dart';

const _binding = {
  'version': 1,
  'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
  'execution': {
    'generation': 7,
    'workspaceId': 'm3air:notes',
    'nodeId': null,
    'modeId': 'default',
  },
};

const _models = [
  {
    'provider': 'anthropic',
    'id': 'opus',
    'name': 'Opus',
    'reasoning': true,
    'thinkingLevels': ['low', 'medium', 'high', 'max'],
  },
  {
    'provider': 'local',
    'id': 'small',
    'name': 'Small',
    'reasoning': true,
    'thinkingLevels': ['low', 'high'],
  },
  {
    'provider': 'local',
    'id': 'tiny',
    'name': 'Tiny',
    'reasoning': false,
    'thinkingLevels': <String>[],
  },
];

/// joined-mid-stream with a binding, a model and (optionally) a running run
/// with a queue; commands are accepted unless [commandReply] says otherwise.
final _now = DateTime(2026, 11, 25, 11);
int _at(Duration offset) => _now.add(offset).millisecondsSinceEpoch;

class _Composer {
  _Composer({
    bool running = false,
    List<String> queue = const [],
    Map<String, Object?>? lease,
    bool checking = false,
    int nodeSchema = 2105,
  }) {
    final snapshot = session.snapshot;
    (snapshot['session']! as Map)['binding'] = _binding;
    snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
    };
    if (running) snapshot['run'] = {'id': 'r1', 'status': 'running'};
    if (checking) {
      snapshot['run'] = {
        'id': 'r1',
        'status': 'succeeded',
        'verification': {
          'roundId': 'chk_1',
          'runId': 'r1',
          'seq': 1,
          'outcome': 'checking',
          'checks': [
            {'name': 'Tests', 'command': 'cargo test'},
          ],
          'results': <Object?>[],
        },
      };
    }
    snapshot['queue'] = {'steering': queue, 'followUp': <String>[]};
    session.lease = lease;
    gateway = session.install();
    gateway.json['GET /api/updates'] = (_) => updatesJson(
      nodes: [
        {
          'id': 'm3air',
          'role': 'node',
          'version': '0.11.0-alpha.1',
          'platform': 'linux-x86_64',
          'schema': nodeSchema,
          'installKind': 'archive',
        },
      ],
    );
    gateway.json['GET /api/models'] = (_) => {'models': _models};
    gateway.json['POST /api/sessions/s2/commands'] = (request) =>
        commandReply?.call(request) ??
        reply(202, {
          'command': {
            'id': (request.json! as Map)['commandId'],
            'sessionId': 's2',
            'status': 'accepted',
          },
        });
  }

  final session = FixtureSession('joined-mid-stream.json');
  late final FakeGateway gateway;
  Object? Function(ApiRequest request)? commandReply;

  List<Map> get payloads => [
    for (final request in gateway.sent('POST', '/api/sessions/s2/commands'))
      (request.json! as Map)['payload'] as Map,
  ];

  Map get lastBody =>
      gateway.sent('POST', '/api/sessions/s2/commands').last.json! as Map;
}

Future<_Composer> _open(
  WidgetTester tester, {
  bool running = false,
  List<String> queue = const [],
  Map<String, Object?>? lease,
  bool checking = false,
  List overrides = const [],
  double width = 1300,
}) async {
  final composer = _Composer(
    running: running,
    queue: queue,
    lease: lease,
    checking: checking,
  );
  await pumpApp(
    tester,
    gateway: composer.gateway,
    width: width,
    location: '/work?open=s2',
    overrides: overrides,
  );
  return composer;
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('composer-field')), text);
  await tester.pump();
}

Future<void> _expand(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('composer-field')));
  await tester.pump();
}

Future<void> _send(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Send'));
  await tester.pumpAndSettle();
}

String _fieldText(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(const Key('composer-field')))
    .controller!
    .text;

ProviderContainer _containerFor(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

ComposerController _composerFor(WidgetTester tester) =>
    _containerFor(tester).read(composerProvider('s2').notifier);

/// An accepted command whose agent answered with [data].
Object? Function(ApiRequest) _accepted(Object? data) =>
    (request) => reply(202, {
      'command': {
        'id': (request.json! as Map)['commandId'],
        'sessionId': 's2',
        'status': 'accepted',
        'result': {'type': 'response', 'success': true, 'data': data},
      },
    });

/// Opens the dock section that holds [text].
Future<void> _openDock(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  appTest(
    'on a phone no accessibility area of the composer covers the screen',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final composer = _Composer(
        running: false,
        queue: const [],
        lease: null,
        checking: false,
      );
      await pumpApp(
        tester,
        gateway: composer.gateway,
        width: 375,
        height: 812,
        location: '/work?open=s2',
        reduceMotion: true,
      );
      final field = find.byKey(const Key('composer-field'));
      await tester.tap(field);
      await tester.pumpAndSettle();

      // Nothing that can be tapped or focused is as large as the screen.
      final large = <String>[];
      void walk(SemanticsNode node) {
        final data = node.getSemanticsData();
        if (node.rect.height >= 700 &&
            (data.hasAction(SemanticsAction.tap) ||
                data.hasAction(SemanticsAction.focus))) {
          large.add(data.label);
        }
        node.visitChildren((child) {
          walk(child);
          return true;
        });
      }

      walk(
        tester
            .binding
            .renderViews
            .first
            .owner!
            .semanticsOwner!
            .rootSemanticsNode!,
      );
      expect(large, isEmpty);
      expect(tester.getSemantics(field).rect.height, lessThan(120));
      semantics.dispose();
    },
  );

  group('waiting messages', () {
    appTest('a stop puts back what it cleared, not what was last seen', (
      tester,
    ) async {
      // The queue events are behind: one listed message already ran, one
      // that waits is not listed.
      final c = await _open(tester, running: true, queue: ['already ran']);
      c.commandReply = _accepted({
        'cleared': {
          'steering': <String>[],
          'followUp': ['still waiting'],
        },
      });
      await _type(tester, 'typing');
      await tester.tap(find.byTooltip('Stop this work'));
      await tester.pumpAndSettle();
      expect(_fieldText(tester), 'typing\n\nstill waiting');
    });

    for (final width in <double>[375, 1300]) {
      appTest('send now, remove and clear at ${width.toInt()}', (tester) async {
        final c = await _open(
          tester,
          running: true,
          queue: ['first', 'second'],
          width: width,
        );
        await _openDock(tester, '2 queued messages');
        expect(tester.takeException(), isNull, reason: 'no overflow');

        await tester.tap(find.byKey(const ValueKey('queue-send-now-steer-1')));
        await tester.pumpAndSettle();
        expect(c.payloads.last, {
          'type': 'send_now',
          'queue': 'steering',
          'index': 1,
          'message': 'second',
        });
        expect(_fieldText(tester), '');

        await tester.tap(find.byKey(const ValueKey('queue-remove-steer-0')));
        await tester.pumpAndSettle();
        expect(c.payloads.last, {
          'type': 'remove_queued',
          'queue': 'steering',
          'index': 0,
          'message': 'first',
        });
        expect(_fieldText(tester), 'first');

        c.commandReply = _accepted({
          'steering': ['first', 'second'],
          'followUp': <String>[],
        });
        await tester.tap(find.byKey(const ValueKey('queue-clear')));
        await tester.pumpAndSettle();
        expect(c.payloads.last, {'type': 'clear_queue'});
        expect(_fieldText(tester), 'first\n\nfirst\n\nsecond');
      });
    }

    appTest('a message that was not sent is put back with its file', (
      tester,
    ) async {
      final c = _Composer();
      c.session.snapshot['notSent'] = [
        {'id': 'n1', 'kind': 'steer', 'message': 'drop me'},
        {
          'id': 'n2',
          'kind': 'follow_up',
          'message': 'read this',
          'attachments': [
            {'uploadId': 'up1', 'name': 'log.txt', 'mimeType': 'text/plain'},
          ],
        },
      ];
      await pumpApp(
        tester,
        gateway: c.gateway,
        width: 375,
        location: '/work?open=s2',
      );
      await _openDock(tester, '2 messages not sent');
      await tester.tap(find.byKey(const ValueKey('not-sent-put-back-1')));
      await tester.pumpAndSettle();
      expect(c.payloads.last, {
        'type': 'remove_queued',
        'queue': 'notSent',
        'index': 1,
        'message': 'read this',
      });
      expect(_fieldText(tester), 'read this');
      await _send(tester);
      expect(c.payloads.last, {
        'type': 'prompt',
        'message': 'read this',
        'uploadIds': ['up1'],
      });
      expect(c.gateway.sent('POST', '/api/sessions/s2/uploads'), isEmpty);

      await tester.tap(find.byKey(const ValueKey('not-sent-remove-0')));
      await tester.pumpAndSettle();
      expect(c.payloads.last['message'], 'drop me');
      expect(_fieldText(tester), '');
    });

    appTest('a node from before the command offers no Remove', (tester) async {
      final c = _Composer(running: true, queue: ['first'], nodeSchema: 2104);
      await pumpApp(
        tester,
        gateway: c.gateway,
        width: 1300,
        location: '/work?open=s2',
      );
      await _openDock(tester, '1 queued message');
      expect(find.byKey(const ValueKey('queue-clear')), findsOneWidget);
      expect(find.byKey(const ValueKey('queue-remove-steer-0')), findsNothing);
    });

    appTest('an older Gateway offers no Remove', (tester) async {
      final c = _Composer(running: true, queue: ['first']);
      (c.gateway.capabilities['features']! as Map).remove('queueActions');
      await pumpApp(
        tester,
        gateway: c.gateway,
        width: 1300,
        location: '/work?open=s2',
      );
      await _openDock(tester, '1 queued message');
      expect(find.byKey(const ValueKey('queue-clear')), findsOneWidget);
      expect(find.byKey(const ValueKey('queue-remove-steer-0')), findsNothing);
    });
  });

  group('commands', () {
    appTest('an idle session gets a prompt with the binding', (tester) async {
      final c = await _open(tester);
      await _type(tester, 'Hello there');
      await tester.pump(draftWriteDelay);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('${PrefKeys.draftPrefix}s2'), 'Hello there');
      await _send(tester);
      expect(c.payloads.single, {'type': 'prompt', 'message': 'Hello there'});
      expect(c.lastBody['expectedBinding'], _binding);
      expect((c.lastBody['clientId'] as String), isNotEmpty);
      expect(_fieldText(tester), '');
      expect(prefs.getString('${PrefKeys.draftPrefix}s2'), isNull);
    });

    appTest('while a run is active: steer, queue and stop', (tester) async {
      final c = await _open(tester, running: true);
      expect(find.byTooltip('Stop this work'), findsOneWidget);
      await _type(tester, 'Also check B');
      await _send(tester);
      await tester.tap(find.text('Queue'));
      await tester.pump();
      await _type(tester, 'Then C');
      await _send(tester);
      await tester.tap(find.byTooltip('Stop this work'));
      await tester.pumpAndSettle();
      expect(
        [for (final p in c.payloads) p['type']],
        ['steer', 'follow_up', 'stop'],
      );
      final stop = c.gateway.sent('POST', '/api/sessions/s2/commands').last;
      expect((stop.json! as Map).containsKey('expectedBinding'), isFalse);
    });

    appTest('at phone width a run fits: round Stop beside the toggle', (
      tester,
    ) async {
      // The test font is wider than the app's, so this also stands for
      // large text: the toggle scales down instead of overflowing.
      await _open(tester, running: true, width: 375);
      expect(tester.takeException(), isNull, reason: 'no overflow');
      expect(find.text('Steer'), findsNothing);
      expect(find.text('Queue'), findsNothing);
      expect(find.byKey(const ValueKey('when-toggle')), findsNothing);
      // A 40 circle inside the 48 tap target.
      expect(
        tester.getSize(find.byKey(const Key('stop-button'))),
        const Size.square(48),
      );
    });

    appTest('running checks can be stopped, and sending stays open', (
      tester,
    ) async {
      final c = await _open(tester, checking: true);
      await tester.tap(find.byTooltip('Stop this work'));
      await tester.pumpAndSettle();
      expect(c.payloads, [
        {'type': 'stop'},
      ]);
      await _type(tester, 'Next');
      await _send(tester);
      expect(c.payloads.last, {'type': 'prompt', 'message': 'Next'});
    });

    appTest('a running work offers send and stop at the same time', (
      tester,
    ) async {
      final c = await _open(tester, running: true, width: 375);
      await _type(tester, 'Steer this run');
      expect(find.text('Steer'), findsNothing);
      expect(find.text('Queue'), findsNothing);
      expect(find.byKey(const ValueKey('when-toggle')), findsNothing);
      final stop = tester.widget<IconButton>(
        find.byKey(const Key('stop-button')),
      );
      expect(stop.onPressed, isNotNull);
      final send = tester.widget<IconButton>(
        find.byKey(const Key('send-button')),
      );
      expect(send.onPressed, isNotNull);
      expect(find.byKey(const Key('composer-field')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'no overflow');

      await tester.tap(find.byKey(const Key('stop-button')));
      await tester.pump();
      expect(c.payloads, [
        {'type': 'stop'},
      ]);
      expect(_fieldText(tester), 'Steer this run');
      // A pending stop waits for the host and cannot be sent twice; send
      // waits as well instead of racing the stop.
      expect(find.byTooltip('Stopping…'), findsOneWidget);
      await tester.tap(find.byKey(const Key('stop-button')));
      await tester.pump();
      expect(c.payloads.where((p) => p['type'] == 'stop'), hasLength(1));
      final blocked = tester.widget<IconButton>(
        find.byKey(const Key('send-button')),
      );
      expect(blocked.onPressed, isNull);
    });

    appTest('a stopping run disables both stop and send', (tester) async {
      final c = _Composer(running: true);
      c.session.snapshot['run'] = {'id': 'r1', 'status': 'stopping'};
      await pumpApp(
        tester,
        gateway: c.gateway,
        width: 375,
        location: '/work?open=s2',
      );
      await _type(tester, 'Wait for the stop');
      expect(find.byTooltip('Stopping…'), findsOneWidget);
      expect(find.byTooltip('Stop this work'), findsNothing);
      final stop = tester.widget<IconButton>(
        find.byKey(const Key('stop-button')),
      );
      expect(stop.onPressed, isNull);
      final send = tester.widget<IconButton>(
        find
            .ancestor(
              of: find.byTooltip('Send'),
              matching: find.byType(IconButton),
            )
            .first,
      );
      expect(send.onPressed, isNull);
      expect(find.text('Steer'), findsNothing);
      await tester.tap(find.byKey(const Key('stop-button')));
      await tester.pumpAndSettle();
      expect(c.payloads, isEmpty);
      expect(_fieldText(tester), 'Wait for the stop');
    });

    appTest('a stopping snapshot blocks direct send and stop calls', (
      tester,
    ) async {
      final c = _Composer(running: true);
      c.session.snapshot['run'] = {'id': 'r1', 'status': 'stopping'};
      await pumpApp(
        tester,
        gateway: c.gateway,
        width: 375,
        location: '/work?open=s2',
      );
      final container = _containerFor(tester);
      final composer = _composerFor(tester);
      composer.setDraft('Hidden steer');
      final controlReads = c.gateway
          .sent('GET', '/api/sessions/s2/control')
          .length;
      final send = composer.send(runActive: true);
      final stop = composer.stop();
      await Future.wait([send, stop]);
      await tester.pump();
      expect(c.payloads, isEmpty);
      expect(
        c.gateway.sent('GET', '/api/sessions/s2/control').length,
        controlReads,
        reason: 'a blocked send does not request the control lease',
      );
      expect(container.read(composerProvider('s2')).draft, 'Hidden steer');
      expect(
        container.read(composerProvider('s2')).stopRequested,
        isFalse,
        reason: 'a server stopping state is not a local stop request',
      );
    });

    appTest('direct and rapid calls cannot bypass a pending stop', (
      tester,
    ) async {
      final c = await _open(tester, running: true);
      final container = _containerFor(tester);
      final composer = _composerFor(tester);
      composer.setDraft('Blocked steer');
      final stop = composer.stop();
      final send = composer.send(runActive: true);
      await Future.wait([stop, send]);
      await tester.pump();
      expect(c.payloads, [
        {'type': 'stop'},
      ]);
      await composer.stop();
      await composer.send(runActive: true);
      await tester.pump();
      expect(c.payloads, [
        {'type': 'stop'},
      ]);
      expect(container.read(composerProvider('s2')).draft, 'Blocked steer');
    });

    appTest('a rapid send that loses to a stop sends no steer payload', (
      tester,
    ) async {
      final c = await _open(tester, running: true);
      final container = _containerFor(tester);
      final composer = _composerFor(tester);
      composer.setDraft('Rapid steer');
      final send = composer.send(runActive: true);
      final stop = composer.stop();
      await Future.wait([send, stop]);
      await tester.pumpAndSettle();
      expect(c.payloads.where((p) => p['type'] == 'steer'), isEmpty);
      expect(c.payloads.where((p) => p['type'] == 'stop'), hasLength(1));
      expect(container.read(composerProvider('s2')).draft, 'Rapid steer');
      expect(container.read(composerProvider('s2')).sending, isFalse);
    });

    appTest('a refused stop unlocks direct send and another stop', (
      tester,
    ) async {
      final c = await _open(tester, running: true);
      final container = _containerFor(tester);
      final composer = _composerFor(tester);
      composer.setDraft('Try again');
      var stops = 0;
      c.commandReply = (request) {
        final body = request.json! as Map;
        if ((body['payload'] as Map)['type'] == 'stop') {
          stops++;
          if (stops == 1) {
            return reply(200, {
              'command': {
                'id': body['commandId'],
                'sessionId': 's2',
                'status': 'rejected',
              },
            });
          }
        }
        return reply(202, {
          'command': {
            'id': body['commandId'],
            'sessionId': 's2',
            'status': 'accepted',
          },
        });
      };
      await composer.stop();
      await tester.pump();
      expect(container.read(composerProvider('s2')).stopRequested, isFalse);
      expect(c.payloads.where((p) => p['type'] == 'stop'), hasLength(1));

      await composer.send(runActive: true);
      await tester.pumpAndSettle();
      expect(c.payloads.last, {'type': 'steer', 'message': 'Try again'});

      await composer.stop();
      await tester.pump();
      expect(c.payloads.where((p) => p['type'] == 'stop'), hasLength(2));
    });

    appTest('a terminal failure clears the pending stop lock', (tester) async {
      final c = await _open(tester, running: true);
      final container = _containerFor(tester);
      final composer = _composerFor(tester);
      composer.setDraft('Before stop');
      await composer.stop();
      await tester.pump();
      expect(container.read(composerProvider('s2')).stopRequested, isTrue);

      c.session.snapshot['run'] = {
        'id': 'r1',
        'status': 'failed',
        'failureReason': 'boom',
      };
      await container.read(sessionControllerProvider('s2').notifier).reload();
      await tester.pumpAndSettle();
      expect(container.read(composerProvider('s2')).stopRequested, isFalse);

      composer.setDraft('After failure');
      await composer.send(runActive: false);
      await tester.pumpAndSettle();
      expect(c.payloads.last, {'type': 'prompt', 'message': 'After failure'});
    });

    appTest('offline disables send, stop and the toggle', (tester) async {
      final c = await _open(
        tester,
        running: true,
        overrides: [
          appConnectionStateProvider.overrideWithValue(
            AppConnectionState.offline,
          ),
        ],
      );
      await _type(tester, 'Kept offline');
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('composer-field')))
            .enabled,
        isFalse,
      );
      final stop = tester.widget<IconButton>(
        find.byKey(const Key('stop-button')),
      );
      expect(stop.onPressed, isNull);
      final send = tester.widget<IconButton>(
        find
            .ancestor(
              of: find.byTooltip('Send'),
              matching: find.byType(IconButton),
            )
            .first,
      );
      expect(send.onPressed, isNull);
      expect(find.text('Steer'), findsNothing);
      expect(c.payloads, isEmpty);
    });

    appTest('a refused steer keeps the draft and stop stays available', (
      tester,
    ) async {
      final c = await _open(tester, running: true);
      c.commandReply = (request) {
        final body = request.json! as Map;
        if ((body['payload'] as Map)['type'] == 'stop') {
          return reply(202, {
            'command': {
              'id': body['commandId'],
              'sessionId': 's2',
              'status': 'accepted',
            },
          });
        }
        return reply(200, {
          'command': {
            'id': body['commandId'],
            'sessionId': 's2',
            'status': 'rejected',
          },
        });
      };
      await _type(tester, 'Try this steer');
      await _send(tester);
      expect(find.text('The work refused this message.'), findsOneWidget);
      expect(_fieldText(tester), 'Try this steer');
      expect(c.payloads, [
        {'type': 'steer', 'message': 'Try this steer'},
      ]);
      final stop = tester.widget<IconButton>(
        find.byKey(const Key('stop-button')),
      );
      expect(stop.onPressed, isNotNull);
    });

    appTest('a takeover confirmation does not bypass the running stop', (
      tester,
    ) async {
      final c = await _open(
        tester,
        running: true,
        lease: {
          'clientId': 'other-phone',
          'generation': 4,
          'holder': {
            'name': 'Pixel 9',
            'kind': 'device',
            'lastActionAt': _at(const Duration(seconds: -10)),
          },
        },
        overrides: [clockProvider.overrideWithValue(() => _now)],
      );
      await _type(tester, 'Steer anyway');
      expect(find.byTooltip('Stop this work'), findsOneWidget);
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(
        find.text('Pixel 9 was just working here. Send anyway?'),
        findsOneWidget,
      );
      expect(c.payloads, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(_fieldText(tester), 'Steer anyway');
      final stop = tester.widget<IconButton>(
        find.byKey(const Key('stop-button')),
      );
      expect(stop.onPressed, isNotNull);
    });

    appTest('a session notification opens work and reads the snapshot first', (
      tester,
    ) async {
      final c = _Composer(running: true);
      final snapshot = Completer<ApiResponse>();
      c.gateway.json.remove('GET /api/sessions/s2/snapshot');
      c.gateway.routes.insert(0, (request) {
        if (request.method == 'GET' &&
            request.path == '/api/sessions/s2/snapshot') {
          return snapshot.future;
        }
        return null;
      });
      final notifications = FakeNotifications(
        initial: jsonEncode({'type': 'session', 'sessionId': 's2'}),
      );
      await pumpApp(
        tester,
        gateway: c.gateway,
        width: 375,
        location: '/chat',
        notifications: notifications,
        settle: false,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(c.gateway.sent('GET', '/api/sessions/s2/snapshot'), isNotEmpty);
      expect(find.byKey(const Key('composer-field')), findsNothing);
      expect(find.byKey(const Key('stop-button')), findsNothing);
      expect(c.payloads, isEmpty);

      snapshot.complete(reply(200, c.session.snapshot));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('composer-field')), findsOneWidget);
      await _type(tester, 'Loaded after the snapshot');
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('composer-field')))
            .enabled,
        isTrue,
      );
      expect(find.byTooltip('Stop this work'), findsOneWidget);
      expect(c.payloads, isEmpty);
    });

    appTest('entering the work route waits for the pot works list', (
      tester,
    ) async {
      final c = _Composer(running: true);
      final works = Completer<ApiResponse>();
      c.gateway.json.remove('GET /api/pot-works');
      c.gateway.routes.insert(0, (request) {
        if (request.method == 'GET' && request.path == '/api/pot-works') {
          return works.future;
        }
        return null;
      });
      await pumpApp(
        tester,
        gateway: c.gateway,
        width: 375,
        location: '/work?open=s2',
        settle: false,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final field = find.byKey(const Key('composer-field'));
      expect(field, findsOneWidget);
      expect(tester.widget<TextField>(field).enabled, isFalse);
      expect(
        tester.widget<TextField>(field).decoration!.hintText,
        'Reading the latest state…',
      );
      final send = tester.widget<IconButton>(
        find
            .ancestor(
              of: find.byTooltip('Send'),
              matching: find.byType(IconButton),
            )
            .first,
      );
      expect(send.onPressed, isNull);

      works.complete(reply(200, {'works': <Object?>[]}));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).enabled, isTrue);
      expect(tester.widget<TextField>(field).decoration!.hintText, 'Message…');
    });

    appTest('Stop works without control and sends only the client ID', (
      tester,
    ) async {
      final c = await _open(
        tester,
        running: true,
        lease: {'clientId': 'other-phone', 'generation': 4},
      );
      final stop = tester.widget<IconButton>(
        find.byKey(const Key('stop-button')),
      );
      expect(stop.onPressed, isNotNull);
      await tester.tap(find.byTooltip('Stop this work'));
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(c.lastBody['clientId'], prefs.getString(PrefKeys.clientId));
      expect(c.lastBody.containsKey('generation'), isFalse);
      expect(
        c.gateway.sent('POST', '/api/sessions/s2/control/acquire'),
        isEmpty,
      );
    });

    appTest('sending takes control silently from an idle holder', (
      tester,
    ) async {
      final c = await _open(
        tester,
        lease: {
          'clientId': 'other-phone',
          'generation': 4,
          'holder': {
            'name': 'Pixel 9',
            'kind': 'device',
            'lastActionAt': _at(const Duration(minutes: -2)),
          },
        },
        overrides: [clockProvider.overrideWithValue(() => _now)],
      );
      await _type(tester, 'Hello there');
      final reads = c.gateway.sent('GET', '/api/sessions/s2/control').length;
      await _send(tester);
      expect(
        c.gateway.sent('GET', '/api/sessions/s2/control'),
        hasLength(reads + 1),
      );
      final acquire =
          c.gateway
                  .sent('POST', '/api/sessions/s2/control/acquire')
                  .single
                  .json!
              as Map;
      expect(acquire['force'], isTrue);
      expect(c.lastBody['clientId'], c.session.lease!['clientId']);
      expect(c.lastBody['generation'], c.session.lease!['generation']);
      expect(c.payloads.single['type'], 'prompt');
      expect(
        find.text('Pixel 9 was just working here. Send anyway?'),
        findsNothing,
      );
    });

    appTest('a recently active holder asks once; Cancel and Send', (
      tester,
    ) async {
      final c = await _open(
        tester,
        lease: {
          'clientId': 'other-phone',
          'generation': 4,
          'holder': {
            'name': 'Pixel 9',
            'kind': 'device',
            'lastActionAt': _at(const Duration(seconds: -10)),
          },
        },
        overrides: [clockProvider.overrideWithValue(() => _now)],
      );
      await _type(tester, 'Hello there');
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(
        find.text('Pixel 9 was just working here. Send anyway?'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(c.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
      expect(_fieldText(tester), 'Hello there');

      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('send-anyway')));
      await tester.pumpAndSettle();
      final acquire =
          c.gateway
                  .sent('POST', '/api/sessions/s2/control/acquire')
                  .single
                  .json!
              as Map;
      expect(acquire['force'], isTrue);
      expect(c.lastBody['clientId'], c.session.lease!['clientId']);
      expect(c.payloads.single['type'], 'prompt');
    });

    appTest('stop returns the cleared queue text to the draft', (tester) async {
      final c = await _open(tester, running: true, queue: ['first', 'second']);
      c.commandReply = _accepted({
        'cleared': {
          'steering': ['first', 'second'],
          'followUp': <String>[],
        },
      });
      await _type(tester, 'draft');
      await tester.tap(find.byTooltip('Stop this work'));
      await tester.pumpAndSettle();
      expect(_fieldText(tester), 'draft\n\nfirst\n\nsecond');
    });

    appTest('the thinking picker lists only the model\'s levels', (
      tester,
    ) async {
      final c = await _open(tester);
      await _expand(tester);
      await tester.tap(find.byKey(const Key('model-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Thinking'));
      await tester.pumpAndSettle();
      expect(find.text('Low'), findsOneWidget);
      // The row's subtitle names the current level, then the option.
      expect(find.text('Medium'), findsNWidgets(2));
      expect(find.text('High'), findsOneWidget);
      expect(find.text('Max'), findsOneWidget);
      expect(find.text('Minimal'), findsNothing);
      expect(find.text('Extra high'), findsNothing);
      await tester.tap(find.text('High'));
      await tester.pumpAndSettle();
      expect(c.payloads, [
        {'type': 'set_thinking', 'level': 'high'},
      ]);
    });

    appTest('a model change clamps thinking to the nearest lower level', (
      tester,
    ) async {
      final c = await _open(tester);
      await _expand(tester);
      await tester.tap(find.byKey(const Key('model-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Model'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Small'));
      await tester.pumpAndSettle();
      expect(c.payloads, [
        {'type': 'set_model', 'provider': 'local', 'modelId': 'small'},
        {'type': 'set_thinking', 'level': 'low'},
      ]);
    });

    /// Commands are applied to the snapshot, as a Node applies them.
    void apply(_Composer c) => c.commandReply = (request) {
      final payload = (request.json! as Map)['payload'] as Map;
      final agent = c.session.snapshot['agent']! as Map<String, Object?>;
      if (payload['type'] == 'set_thinking') {
        agent['thinkingLevel'] = payload['level'];
      } else if (payload['type'] == 'set_model') {
        agent['model'] = {
          'provider': payload['provider'],
          'id': payload['modelId'],
        };
      }
      return null;
    };

    Future<void> pick(WidgetTester tester, String row, String choice) async {
      await tester.tap(find.byKey(const Key('model-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, row));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, choice).last);
      await tester.pumpAndSettle();
    }

    appTest('the composer shows an accepted change at once', (tester) async {
      final c = await _open(tester);
      apply(c);
      await _expand(tester);
      await pick(tester, 'Thinking', 'High');
      expect(find.text('Opus · High'), findsOneWidget);
      // A second change keeps the level just chosen: the new model has it.
      await pick(tester, 'Model', 'Small');
      expect(find.text('Small · High'), findsOneWidget);
      expect(c.payloads, [
        {'type': 'set_thinking', 'level': 'high'},
        {'type': 'set_model', 'provider': 'local', 'modelId': 'small'},
      ]);
    });

    appTest('a refused model change leaves the thinking level', (tester) async {
      final c = await _open(tester);
      c.commandReply = (_) => apiError(400, 'invalid_input', 'Unknown model');
      await _expand(tester);
      await pick(tester, 'Model', 'Small');
      expect(c.payloads, [
        {'type': 'set_model', 'provider': 'local', 'modelId': 'small'},
      ]);
      expect(find.text('Opus · Medium'), findsOneWidget);
    });

    appTest('a model without thinking disables the Thinking row', (
      tester,
    ) async {
      final c = _Composer();
      c.session.snapshot['agent'] = {
        'model': {'provider': 'local', 'id': 'tiny'},
      };
      await pumpApp(tester, gateway: c.gateway, location: '/work?open=s2');
      await _expand(tester);
      await tester.tap(find.byKey(const Key('model-button')));
      await tester.pumpAndSettle();
      final row = tester.widget<ListTile>(
        find.ancestor(
          of: find.text('Thinking'),
          matching: find.byType(ListTile),
        ),
      );
      expect(row.enabled, isFalse);
      expect(find.text('This model has no thinking levels'), findsOneWidget);
    });
  });

  appTest('a refused upload keeps the draft and sends nothing', (tester) async {
    final c = _Composer();
    c.gateway.json['POST /api/sessions/s2/uploads'] = (_) =>
        apiError(413, 'payload_too_large', 'Upload exceeds configured limit');
    await pumpApp(
      tester,
      gateway: c.gateway,
      location: '/work?open=s2',
      overrides: [
        filePickerProvider.overrideWithValue(
          () async => AttachmentPick([
            PendingAttachment(
              id: 'a1',
              name: 'big.png',
              mimeType: 'image/png',
              bytes: Uint8List(4),
            ),
          ]),
        ),
      ],
    );
    await _expand(tester);
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    await _type(tester, 'See this');
    await _send(tester);
    expect(
      find.text('big.png: Upload exceeds configured limit'),
      findsOneWidget,
    );
    expect(_fieldText(tester), 'See this');
    expect(find.text('big.png'), findsOneWidget);
    expect(c.payloads, isEmpty);
  });

  appTest('a failed upload names that file and keeps every pending file', (
    tester,
  ) async {
    final c = _Composer();
    final uploads = <String>[];
    c.gateway.json['POST /api/sessions/s2/uploads'] = (request) {
      final name = request.query['filename']!;
      uploads.add(name);
      if (name == 'second.bin') {
        return apiError(
          413,
          'payload_too_large',
          'Upload exceeds configured limit',
        );
      }
      return {
        'upload': {'id': 'upload-$name'},
      };
    };
    var pick = 0;
    await pumpApp(
      tester,
      gateway: c.gateway,
      location: '/work?open=s2',
      overrides: [
        filePickerProvider.overrideWithValue(() async {
          pick++;
          if (pick == 1) {
            return AttachmentPick([
              PendingAttachment(
                id: 'a1',
                name: 'first.png',
                mimeType: 'image/png',
                bytes: Uint8List(2),
              ),
              PendingAttachment(
                id: 'a2',
                name: 'second.bin',
                mimeType: 'application/octet-stream',
                bytes: Uint8List(2),
              ),
            ]);
          }
          return AttachmentPick([
            PendingAttachment(
              id: 'a3',
              name: 'third.png',
              mimeType: 'image/png',
              bytes: Uint8List(2),
            ),
          ]);
        }),
      ],
    );
    await _expand(tester);
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    expect(find.text('first.png'), findsOneWidget);
    expect(find.text('second.bin'), findsOneWidget);
    await _type(tester, 'See these');
    await _send(tester);
    expect(uploads, ['first.png', 'second.bin']);
    expect(
      find.text('second.bin: Upload exceeds configured limit'),
      findsOneWidget,
    );
    expect(_fieldText(tester), 'See these');
    expect(find.text('first.png'), findsOneWidget);
    expect(find.text('second.bin'), findsOneWidget);
    expect(c.payloads, isEmpty);
    final state = _containerFor(tester).read(composerProvider('s2'));
    expect(state.attachments.map((a) => a.id), ['a1', 'a2']);

    // The failed send left the composer usable for another pick.
    await _expand(tester);
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    expect(find.text('first.png'), findsOneWidget);
    expect(find.text('second.bin'), findsOneWidget);
    expect(find.text('third.png'), findsOneWidget);
    expect(
      _containerFor(
        tester,
      ).read(composerProvider('s2')).attachments.map((a) => a.id),
      ['a1', 'a2', 'a3'],
    );
    expect(uploads, ['first.png', 'second.bin']);
  });

  appTest('picker refusals name every refused file in the work composer', (
    tester,
  ) async {
    final c = _Composer();
    await pumpApp(
      tester,
      gateway: c.gateway,
      location: '/work?open=s2',
      overrides: [
        filePickerProvider.overrideWithValue(
          () async => AttachmentPick(
            [
              PendingAttachment(
                id: 'ok',
                name: 'ok.png',
                mimeType: 'image/png',
                bytes: Uint8List(2),
              ),
            ],
            refused: const [
              RefusedFile('big.mov', RefusedFile.tooLarge),
              RefusedFile('huge.mov', RefusedFile.tooLarge),
              RefusedFile('many.txt', RefusedFile.tooMany),
              RefusedFile('bad.bin', RefusedFile.unreadable),
              RefusedFile('empty.bin', RefusedFile.unreadable),
            ],
          ),
        ),
      ],
    );
    await _expand(tester);
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    expect(find.text('ok.png'), findsOneWidget);
    expect(
      find.text(
        'Not added, too large: big.mov, huge.mov.\n'
        'Not added, more than 16 files or 64 MiB at once: many.txt.\n'
        'Not added, could not be read: bad.bin, empty.bin.',
      ),
      findsOneWidget,
    );
  });

  appTest('picker refusals name every refused file for a new conversation', (
    tester,
  ) async {
    final gateway = WorkFixture().install();
    gateway.json['GET /api/models'] = (_) => {'models': _models};
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 812,
      location: '/work?open=new',
      overrides: [
        filePickerProvider.overrideWithValue(
          () async => AttachmentPick(
            [
              PendingAttachment(
                id: 'ok',
                name: 'ok.png',
                mimeType: 'image/png',
                bytes: Uint8List(2),
              ),
            ],
            refused: const [
              RefusedFile('big.mov', RefusedFile.tooLarge),
              RefusedFile('huge.mov', RefusedFile.tooLarge),
              RefusedFile('many.txt', RefusedFile.tooMany),
              RefusedFile('bad.bin', RefusedFile.unreadable),
              RefusedFile('empty.bin', RefusedFile.unreadable),
            ],
          ),
        ),
      ],
      reduceMotion: true,
    );
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    expect(find.text('ok.png'), findsOneWidget);
    expect(
      find.text(
        'Not added, too large: big.mov, huge.mov.\n'
        'Not added, more than 16 files or 64 MiB at once: many.txt.\n'
        'Not added, could not be read: bad.bin, empty.bin.',
      ),
      findsOneWidget,
    );
  });

  appTest('a stale binding keeps the draft and loads a new snapshot', (
    tester,
  ) async {
    final c = await _open(tester);
    c.commandReply = (_) => apiError(409, 'stale_environment', 'moved');
    final snapshots = c.gateway.sent('GET', '/api/sessions/s2/snapshot').length;
    await _type(tester, 'Keep me');
    await _send(tester);
    expect(_fieldText(tester), 'Keep me');
    expect(
      c.gateway.sent('GET', '/api/sessions/s2/snapshot').length,
      snapshots + 1,
    );
    expect(
      find.text("The work's environment changed. Your draft is kept."),
      findsOneWidget,
    );
  });

  appTest('a message refused while pirc updates keeps the draft', (
    tester,
  ) async {
    final c = await _open(tester);
    c.commandReply = (_) => apiError(409, 'update_draining', 'draining');
    await _type(tester, 'After the update');
    await _send(tester);
    expect(_fieldText(tester), 'After the update');
    expect(find.textContaining('pirc is updating'), findsOneWidget);
    // Nothing is sent again by itself: the owner sends it once it is over.
    c.commandReply = null;
    await tester.pump(const Duration(seconds: 5));
    expect(c.payloads, hasLength(1));
  });

  group('an uncertain command', () {
    Future<(_Composer, String)> uncertain(WidgetTester tester) async {
      final c = await _open(tester);
      c.commandReply = (_) => throw const TransportException('dropped');
      await _type(tester, 'Maybe sent');
      await _send(tester);
      final id = c.lastBody['commandId'] as String;
      expect(find.text('Not sure it arrived'), findsOneWidget);
      expect(_fieldText(tester), '', reason: 'never sent again by accident');
      final send = tester.widget<IconButton>(
        find
            .ancestor(
              of: find.byTooltip('Send'),
              matching: find.byType(IconButton),
            )
            .first,
      );
      expect(send.onPressed, isNull);
      return (c, id);
    }

    appTest('is never resent; Check status settles it', (tester) async {
      final (c, id) = await uncertain(tester);
      c.gateway.json['GET /api/sessions/s2/commands/$id'] = (_) => {
        'command': {'id': id, 'sessionId': 's2', 'status': 'accepted'},
      };
      await tester.tap(find.text('Check status'));
      await tester.pumpAndSettle();
      expect(find.text('Not sure it arrived'), findsNothing);
      expect(c.payloads, hasLength(1));
      expect(_fieldText(tester), '');
    });

    appTest('one that never arrived returns to the draft', (tester) async {
      final (c, id) = await uncertain(tester);
      c.gateway.json['GET /api/sessions/s2/commands/$id'] = (_) =>
          apiError(404, 'not_found');
      await tester.tap(find.text('Check status'));
      await tester.pumpAndSettle();
      expect(_fieldText(tester), 'Maybe sent');
      expect(c.payloads, hasLength(1));
    });
  });

  group('first send', () {
    /// A Gateway with one project on an online host and one offline.
    FakeGateway gateway({
      Object? Function(ApiRequest request)? dispatch,
      Object? Function(ApiRequest request)? prepare,
    }) {
      final g = FakeGateway();
      g.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
      g.json['GET /api/nodes'] = (_) => {
        'nodes': [
          {'id': 'laptop', 'workspaces': <Object?>[]},
        ],
      };
      g.json['GET /api/workspaces'] = (_) => {
        'workspaces': [
          {'id': 'laptop:pirc', 'hostId': 'h', 'displayName': 'pirc'},
          {'id': 'nas:photos', 'hostId': 'h2', 'displayName': 'Photos'},
        ],
      };
      g.json['GET /api/models'] = (_) => {'models': _models};
      g.json['POST /api/sessions/new-s/control/acquire'] = (_) => {
        'lease': {'clientId': 'me', 'generation': 1},
      };
      Map<String, Object?> preparation(String op, String state, [Map? extra]) =>
          {
            'preparation': {
              'operationId': op,
              'state': state,
              'sessionId': 'new-s',
              'workspaceId': 'laptop:pirc',
              ...?extra,
            },
          };
      g.routes.add((request) {
        final match = RegExp(
          r'^/api/conversation-submissions/(?:([^/]+)/)?([a-z/-]+)$',
        ).firstMatch(request.path);
        if (match == null) return null;
        final op =
            match[1] ??
            ((request.json as Map?)?['operationId'] as String?) ??
            '';
        final Object? value = switch (match[2]) {
          'prepare' => prepare?.call(request) ?? preparation(op, 'preparing'),
          'accept' => preparation(op, 'accepted'),
          'materialize' => preparation(op, 'ready'),
          'dispatch' => dispatch?.call(request) ?? preparation(op, 'admitted'),
          'receipt' => preparation(op, 'admitted'),
          'retry' => preparation(op, 'admitted'),
          _ => null,
        };
        if (value == null) return null;
        return value is ApiResponse ? value : reply(200, value);
      });
      return g;
    }

    Future<void> compose(WidgetTester tester, FakeGateway g) async {
      await pumpApp(tester, gateway: g, width: 1300, location: '/work');
      await tester.tap(find.byTooltip('New conversation'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workspace-row')));
      await tester.pumpAndSettle();
      // The offline host is listed with its reason and cannot be picked.
      expect(find.text('nas · offline'), findsOneWidget);
      final photos = tester.widget<ListTile>(
        find.ancestor(of: find.text('Photos'), matching: find.byType(ListTile)),
      );
      expect(photos.enabled, isFalse);
      await tester.tap(find.text('pirc').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('new-conversation-field')),
        'Start here',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
    }

    String location(WidgetTester tester) => GoRouterHelper.locationOf(tester);

    appTest('admitted: the conversation opens', (tester) async {
      final g = gateway();
      await compose(tester, g);
      final prepare = g.requests.firstWhere((r) => r.path.endsWith('/prepare'));
      expect(
        ((prepare.json! as Map)['submission'] as Map)['message'],
        'Start here',
      );
      expect(g.requests.any((r) => r.path.endsWith('/dispatch')), isTrue);
      expect(location(tester), '/work?open=new-s');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.firstSendJournal), isNull);
    });

    appTest('uncertain: Check status reads the receipt, never resends', (
      tester,
    ) async {
      final g = gateway(
        dispatch: (_) => throw const TransportException('dropped'),
      );
      await compose(tester, g);
      expect(find.text('Not sure it arrived'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.firstSendJournal), isNotNull);
      await tester.tap(find.text('Check status'));
      await tester.pumpAndSettle();
      expect(
        g.requests.where((r) => r.path.endsWith('/dispatch')),
        hasLength(1),
      );
      expect(g.requests.any((r) => r.path.endsWith('/receipt')), isTrue);
      expect(location(tester), '/work?open=new-s');
    });

    appTest('refused: Send again is a separate retry', (tester) async {
      final g = gateway(
        dispatch: (request) => {
          'preparation': {
            'operationId': request.path.split('/')[3],
            'state': 'admission_failed',
            'sessionId': 'new-s',
            'messageAdmission': {'commandId': 'c1', 'retryEligible': true},
          },
        },
      );
      await compose(tester, g);
      expect(find.text('The first message was refused.'), findsOneWidget);
      expect(g.requests.any((r) => r.path.endsWith('/retry')), isFalse);
      await tester.tap(find.text('Send again'));
      await tester.pumpAndSettle();
      final retry = g.requests.firstWhere((r) => r.path.endsWith('/retry'));
      expect((retry.json! as Map)['previousCommandId'], 'c1');
      expect(location(tester), '/work?open=new-s');
    });

    appTest('a failure before the send says it was not sent', (tester) async {
      final g = gateway(
        prepare: (_) => apiError(503, 'node_offline', 'The host is offline'),
      );
      await compose(tester, g);
      expect(find.text('Not sent.'), findsOneWidget);
      expect(find.text('The host is offline'), findsOneWidget);
    });

    appTest('a first message held by an update says so in the app', (
      tester,
    ) async {
      final g = gateway(
        prepare: (_) => apiError(409, 'update_draining', 'draining'),
      );
      await compose(tester, g);
      expect(find.text('Not sent.'), findsOneWidget);
      expect(find.textContaining('pirc is updating'), findsOneWidget);
      expect(find.text('draining'), findsNothing);
    });

    appTest('a restart with an open operation checks it', (tester) async {
      final g = gateway();
      await pumpApp(
        tester,
        gateway: g,
        width: 1300,
        location: '/work?open=new',
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.firstSendJournal: jsonEncode({
              'operationId': 'op-open',
              'workspaceId': 'laptop:pirc',
              'message': 'Before the restart',
            }),
          },
        ),
      );
      expect(
        g.requests.any(
          (r) => r.path == '/api/conversation-submissions/op-open/receipt',
        ),
        isTrue,
      );
      expect(g.requests.any((r) => r.path.endsWith('/dispatch')), isFalse);
      expect(location(tester), '/work?open=new-s');
    });
  });

  group('new conversation toolbar', () {
    Future<void> openDraft(WidgetTester tester, {double textScale = 1}) async {
      final gateway = WorkFixture().install();
      gateway.json['GET /api/models'] = (_) => {'models': _models};
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/work?open=new',
        reduceMotion: true,
      );
      if (textScale != 1) {
        container.read(textScaleProvider.notifier).select(textScale);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const Key('new-conversation-field')));
      await tester.pumpAndSettle();
    }

    RenderParagraph paragraph(WidgetTester tester, String text) =>
        tester.renderObject<RenderParagraph>(
          find
              .descendant(of: find.text(text), matching: find.byType(RichText))
              .first,
        );

    appTest('at phone width the model label uses the remaining space', (
      tester,
    ) async {
      await openDraft(tester);
      final label = paragraph(tester, 'Default model');
      expect(label.didExceedMaxLines, isFalse);
      final attach = tester.getRect(find.byTooltip('Attach files'));
      final model = tester.getRect(
        find.widgetWithText(TextButton, 'Default model'),
      );
      final send = tester.getRect(find.byTooltip('Send'));
      expect(model.left, greaterThanOrEqualTo(attach.right));
      expect(model.right, lessThanOrEqualTo(send.left));
      expect(
        tester.getRect(find.byKey(const Key('new-conversation-field'))).right,
        greaterThan(0),
      );
      expect(tester.takeException(), isNull);
    });

    appTest('at large text the toolbar controls stay in bounds', (
      tester,
    ) async {
      await openDraft(tester, textScale: 1.3);
      final attach = tester.getRect(find.byTooltip('Attach files'));
      final model = tester.getRect(
        find.widgetWithText(TextButton, 'Default model'),
      );
      final send = tester.getRect(find.byTooltip('Send'));
      expect(attach.left, greaterThanOrEqualTo(12));
      expect(model.left, greaterThanOrEqualTo(attach.right));
      expect(model.right, lessThanOrEqualTo(send.left));
      expect(send.right, lessThanOrEqualTo(375 - 12 - 6 + 0.01));
      expect(find.byKey(const Key('new-conversation-field')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

/// The router's current location.
abstract final class GoRouterHelper {
  static String locationOf(WidgetTester tester) {
    final context = tester.element(find.byType(Navigator).first);
    return GoRouter.of(context).routeInformationProvider.value.uri.toString();
  }
}
