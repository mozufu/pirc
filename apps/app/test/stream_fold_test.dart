// the same reply, once streamed over /api/events and once loaded
// from the session history, must end in the same folded message.
//
// Everything runs through the real app: FakeGateway -> SessionController ->
// reduceEvent -> WorkTimeline -> FoldableMessageBody -> NativeMarkdown.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _sessionId = 's-fold';

/// A usual agent reply: one sentence, then a code block of 30 lines.
final _code = [
  for (var i = 1; i <= 30; i++) 'line_$i = compute($i)',
].join('\n');
final _codeReply = 'Here is the script:\n\n```python\n$_code\n```\n\nRun it.';

/// A reply whose first paragraphs carry inline markup.
final _markupReply = [
  for (var i = 1; i <= 12; i++)
    'Step $i: **important part $i** and [the guide $i](https://example.test/$i) follow.',
].join('\n\n');

Map<String, Object?> _snapshot({String? partial, String? finished}) => {
  'session': {
    ...sessionJson(
      _sessionId,
      'Lab',
      runStatus: partial == null ? null : 'running',
    ),
    'runnerState': partial == null ? 'ready' : 'running',
    'runnerEpoch': 1,
  },
  'history': [
    if (finished != null)
      {
        'role': 'assistant',
        'content': [
          {'type': 'text', 'text': finished},
        ],
        'stopReason': 'stop',
        'timestamp': 9000,
        'completedAt': 9500,
      },
  ],
  if (partial != null)
    'partialMessage': {
      'base': {'role': 'assistant', 'content': <Object?>[], 'timestamp': 9000},
      'content': {
        '0': {'type': 'text', 'text': partial},
      },
    },
  'queue': {'steering': <Object?>[], 'followUp': <Object?>[]},
  if (partial != null)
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

FakeGateway _gateway({String? partial, String? finished}) {
  final gateway = WorkFixture().install();
  final snapshot = _snapshot(partial: partial, finished: finished);
  gateway.json['GET /api/sessions'] = (_) => {
    'sessions': [snapshot['session']],
  };
  gateway.json['GET /api/sessions/$_sessionId/snapshot'] = (_) => snapshot;
  Map<String, Object?>? lease;
  gateway.json['GET /api/sessions/$_sessionId/control'] = (_) => {
    'lease': lease,
  };
  gateway.json['POST /api/sessions/$_sessionId/control/acquire'] = (request) {
    lease = {
      'clientId': (request.json! as Map)['clientId'],
      'generation': 1,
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
  return gateway;
}

Map<String, Object?> _event(int sequence, Map<String, Object?> data) => {
  'sessionId': _sessionId,
  'epoch': 1,
  'sequence': sequence,
  'type': 'pi_event',
  'timestamp': 10000 + sequence,
  'data': data,
};

/// Streams [reply] in pieces of [size] UTF-16 units, one frame per 100 ms,
/// then ends the message with its full text.
Future<void> _stream(
  WidgetTester tester,
  FakeGateway gateway,
  String reply,
  int size,
) async {
  final socket = gateway.socket('/api/events')!;
  var sequence = 1;
  for (var at = 0; at < reply.length; at += size) {
    final end = at + size > reply.length ? reply.length : at + size;
    socket.push(
      _event(++sequence, {
        'type': 'message_update',
        'assistantMessageEvent': {
          'type': 'text_delta',
          'contentIndex': 0,
          'delta': reply.substring(at, end),
        },
      }),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }
  socket.push(
    _event(++sequence, {
      'type': 'message_end',
      'message': {
        'role': 'assistant',
        'content': [
          {'type': 'text', 'text': reply},
        ],
        'stopReason': 'stop',
        'timestamp': 9000,
        'completedAt': 9500,
      },
    }),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// The text painted for the message, one entry for each paragraph.
List<String> _shown(WidgetTester tester) => [
  for (final rich in tester.widgetList<RichText>(
    find.descendant(
      of: find.byType(NativeMarkdown).first,
      matching: find.byType(RichText),
    ),
  ))
    rich.text.toPlainText(),
];

void main() {
  final clipboard = <String>[];
  setUp(() {
    clipboard.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  Future<List<String>> open(
    WidgetTester tester, {
    required String reply,
    int? streamedBy,
  }) async {
    final gateway = streamedBy == null
        ? _gateway(finished: reply)
        : _gateway(partial: '');
    await pumpApp(
      tester,
      gateway: gateway,
      width: 390,
      height: 844,
      location: '/work?open=$_sessionId',
      settle: false,
      reduceMotion: true,
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(WorkConversation), findsOneWidget);
    if (streamedBy != null) await _stream(tester, gateway, reply, streamedBy);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    return _shown(tester);
  }

  /// Presses "Copy" of every code block that is shown; returns the clipboard.
  Future<List<String>> copyShownCode(WidgetTester tester) async {
    final copy = find.descendant(
      of: find.byType(NativeCodeBlock),
      matching: find.text('Copy'),
    );
    final count = copy.evaluate().length;
    for (var i = 0; i < count; i++) {
      await tester.tap(copy.at(i), warnIfMissed: false);
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 1500));
    return [...clipboard];
  }

  appTest('control: a reply from the history copies its whole code', (
    tester,
  ) async {
    await open(tester, reply: _codeReply);
    final copied = await copyShownCode(tester);
    for (final text in copied) {
      expect(text, _code);
    }
  });

  appTest('a completed streamed reply copies its whole code', (tester) async {
    await open(tester, reply: _codeReply, streamedBy: 7);
    final copied = await copyShownCode(tester);
    for (final text in copied) {
      expect(text, _code, reason: 'a part of the code was copied');
    }
  });

  appTest('control: the folded history reply shows no raw markup', (
    tester,
  ) async {
    final shown = await open(tester, reply: _markupReply);
    expect(shown.join('\n'), isNot(contains('**')));
    expect(shown.join('\n'), isNot(contains('](')));
  });

  for (final size in [5, 11]) {
    appTest('a completed streamed reply shows no raw markup, $size', (
      tester,
    ) async {
      final shown = await open(tester, reply: _markupReply, streamedBy: size);
      expect(
        shown.join('\n'),
        isNot(contains('**')),
        reason: 'cut markup in the finished message',
      );
      expect(shown.join('\n'), isNot(contains('](')));
    });
  }

  appTest('both ways show the same folded message', (tester) async {
    final history = await open(tester, reply: _codeReply);
    await disposeApp(tester);
    final streamed = await open(tester, reply: _codeReply, streamedBy: 7);
    expect(streamed, history);
  });
}
