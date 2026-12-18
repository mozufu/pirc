import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
// ignore: implementation_imports
import 'package:pirc_render/src/markdown_selection.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _sessionId = 's-perf';

final _completedBodies = <String>[
  'COMPLETED_A\n\n## First\n\nParagraph **alpha** with `code` and a [link](https://example.test).\n\n- one\n- two',
  'COMPLETED_B\n\nSecond body with **bold**, *italic*, and `inline`.\n\n1. first\n2. second',
  'COMPLETED_C\n\nThird body.\n\n> quoted line\n\n```dart\nfinal answer = 42;\n```',
];

Map<String, Object?> _snapshot(String streamText, {required bool streaming}) {
  final session = <String, Object?>{
    ...sessionJson(
      _sessionId,
      'Perf diagnostic',
      runStatus: streaming ? 'running' : null,
    ),
    'runnerState': streaming ? 'running' : 'ready',
    'runnerEpoch': 1,
  };
  return {
    'session': session,
    'history': [
      for (final (index, body) in _completedBodies.indexed)
        {
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': body},
          ],
          'stopReason': 'stop',
          'timestamp': 1000 + index * 100,
          'completedAt': 1050 + index * 100,
        },
    ],
    if (streaming)
      'partialMessage': {
        'base': {
          'role': 'assistant',
          'content': <Object?>[],
          'timestamp': 9000,
        },
        'content': {
          '0': {'type': 'text', 'text': streamText},
        },
      },
    'queue': {'steering': <Object?>[], 'followUp': <Object?>[]},
    if (streaming)
      'run': {
        'id': 'run1',
        'sessionId': _sessionId,
        'status': 'running',
        'startedAt': 9000,
        'endedAt': null,
        'failureReason': null,
      },
    'interactions': <Object?>[],
    'notifications': <Object?>[],
    'widgets': <String, Object?>{},
    'statuses': <String, Object?>{},
    'agent': {
      'model': {'provider': 'p', 'id': 'm1'},
      'thinkingLevel': 'high',
    },
    'watermark': {'epoch': 1, 'sequence': 1},
    'partialOutputLost': false,
  };
}

({FakeGateway gateway, String Function() snapshot}) _install({
  required String? streamText,
}) {
  final gateway = WorkFixture().install();
  final session = <String, Object?>{
    ...sessionJson(
      _sessionId,
      'Perf diagnostic',
      runStatus: streamText == null ? null : 'running',
    ),
    'runnerState': streamText == null ? 'ready' : 'running',
    'runnerEpoch': 1,
  };
  final snapshot = _snapshot(streamText ?? '', streaming: streamText != null);
  gateway.json['GET /api/sessions'] = (_) => {
    'sessions': [session],
  };
  Map<String, Object?>? lease;
  var generation = 0;
  gateway.json['GET /api/sessions/$_sessionId/control'] = (_) => {
    'lease': lease,
  };
  gateway.json['POST /api/sessions/$_sessionId/control/acquire'] = (request) {
    final body = request.json! as Map;
    lease = {
      'clientId': body['clientId'],
      'generation': ++generation,
      'expiresAt': 0,
    };
    return {'lease': lease};
  };
  gateway.json['POST /api/sessions/$_sessionId/control/heartbeat'] = (_) => {
    'lease': lease,
  };
  gateway.json['POST /api/sessions/$_sessionId/control/release'] = (_) => {
    'released': true,
  };
  gateway.json['GET /api/sessions/$_sessionId/snapshot'] = (_) => snapshot;
  return (gateway: gateway, snapshot: () => '$snapshot');
}

class _EventWriter {
  _EventWriter(this.socket);
  final FakeEventSocket socket;
  int _sequence = 1;

  Map<String, Object?> delta(String text) {
    final sequence = ++_sequence;
    return {
      'sessionId': _sessionId,
      'epoch': 1,
      'sequence': sequence,
      'type': 'pi_event',
      'timestamp': 10000 + sequence,
      'data': {
        'type': 'message_update',
        'assistantMessageEvent': {
          'type': 'text_delta',
          'contentIndex': 0,
          'delta': text,
        },
      },
    };
  }

  Map<String, Object?> messageStart() {
    final sequence = ++_sequence;
    return {
      'sessionId': _sessionId,
      'epoch': 1,
      'sequence': sequence,
      'type': 'pi_event',
      'timestamp': 10000 + sequence,
      'data': {
        'type': 'message_start',
        'message': {
          'role': 'assistant',
          'content': <Object?>[],
          'timestamp': 10000 + sequence,
        },
      },
    };
  }

  Map<String, Object?> messageEnd(String text) {
    final sequence = ++_sequence;
    return {
      'sessionId': _sessionId,
      'epoch': 1,
      'sequence': sequence,
      'type': 'pi_event',
      'timestamp': 10000 + sequence,
      'data': {
        'type': 'message_end',
        'message': {
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': text},
          ],
          'stopReason': 'stop',
          'timestamp': 9000,
          'completedAt': 10000 + sequence,
        },
      },
    };
  }
}

Future<void> _pushDelta(
  WidgetTester tester,
  _EventWriter events,
  String text,
) async {
  events.socket.push(events.delta(text));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump();
}

int _count(List<String> parses, String body) =>
    parses.where((parsed) => parsed == body).length;

void main() {
  final parses = <String>[];
  setUp(() {
    parses.clear();
    debugOnMarkdownParse = parses.add;
  });
  tearDown(() => debugOnMarkdownParse = null);

  appTest('completed Work messages do not reparse during streaming', (
    tester,
  ) async {
    const initialStream = 'STREAM_MARKER alpha\n\nSTREAM_MARKER beta';
    final setup = _install(streamText: initialStream);
    final gateway = setup.gateway;
    await pumpApp(
      tester,
      gateway: gateway,
      width: 1300,
      height: 4000,
      location: '/work?open=$_sessionId',
    );
    expect(find.byType(WorkConversation), findsOneWidget);
    for (final body in _completedBodies) {
      expect(
        find.textContaining(body.split('\n').first, findRichText: true),
        findsWidgets,
      );
      expect(_count(parses, body), greaterThan(0));
    }

    final socket = gateway.socket('/api/events')!;
    final events = _EventWriter(socket);

    parses.clear();
    var streamText = initialStream;
    for (var i = 0; i < 12; i++) {
      final piece = ' delta$i';
      streamText += piece;
      await _pushDelta(tester, events, piece);
    }
    for (final body in _completedBodies) {
      expect(_count(parses, body), 0, reason: 'completed message reparsed');
    }
    expect(parses, hasLength(12));
    expect(find.textContaining('delta11', findRichText: true), findsWidgets);

    parses.clear();
    socket.push(events.messageEnd(streamText));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    for (final body in [..._completedBodies, streamText]) {
      if (body == streamText) {
        expect(_count(parses, body), 1);
      } else {
        expect(_count(parses, body), 0, reason: 'completed message reparsed');
      }
    }
    expect(parses, hasLength(1));

    // A new turn adds one row; allow that single list shift, then require the
    // existing messages to stay cached while the next stream grows.
    socket.push(events.messageStart());
    await tester.pump();
    parses.clear();
    for (var i = 0; i < 8; i++) {
      await _pushDelta(tester, events, ' more$i');
    }
    for (final body in [..._completedBodies, streamText]) {
      expect(_count(parses, body), 0, reason: 'existing message reparsed');
    }
    expect(parses, hasLength(8));
  });

  appTest(
    'IME and safe padding frames do not reparse completed Work messages',
    (tester) async {
      final setup = _install(streamText: null);
      await pumpApp(
        tester,
        gateway: setup.gateway,
        width: 390,
        height: 844,
        location: '/work?open=$_sessionId',
      );
      addTearDown(() {
        tester.view.resetViewInsets();
        tester.view.resetPadding();
      });
      final input = find.byType(EditableText);
      expect(input, findsOneWidget);
      await tester.showKeyboard(input);
      await tester.pumpAndSettle();
      expect(
        parses.where((parsed) => _completedBodies.contains(parsed)).length,
        3,
      );

      for (final phase in ['rise', 'fall', 'reverse', 'padding']) {
        parses.clear();
        for (var step = 1; step <= 12; step++) {
          final height = switch (phase) {
            'rise' => step,
            'fall' => 12 - step,
            'reverse' => step <= 6 ? step : 12 - step,
            _ => step <= 6 ? 6 - step : step - 6,
          };
          if (phase == 'padding') {
            tester.view.padding = FakeViewPadding(
              bottom: step.isEven ? 24 : 0,
              top: step.isOdd ? 12 : 0,
            );
          } else {
            tester.view.viewInsets = FakeViewPadding(bottom: 25.0 * height);
          }
          await tester.pump(const Duration(milliseconds: 16));
        }
        for (final body in _completedBodies) {
          expect(_count(parses, body), 0, reason: 'completed message reparsed');
        }
        expect(parses, isEmpty);
      }
    },
  );
}
