import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

Map<String, Object?> _reply({
  String id = 'wake_1',
  String phase = 'thinking',
  int version = 2,
  Map<String, Object?> extra = const {},
}) => {
  'id': id,
  'threadId': 't1',
  'potId': 'pot1',
  'triggerMessageId': 'm1',
  'phase': phase,
  'version': version,
  'createdAt': 100,
  'startedAt': 110,
  'expiresAt': 5000,
  'settledAt': null,
  'messageIds': <String>[],
  'reason': null,
  ...extra,
};

(ThreadsApi, FakeTransport) _answering(Object? json, {int status = 200}) {
  final transport = FakeTransport(onSend: (_) async => reply(status, json));
  return (ThreadsApi(ApiClient(transport)), transport);
}

void main() {
  group('replies', () {
    test('a thread reads its replies with the Gateway clock', () async {
      final (threads, transport) = _answering({
        'now': 4000,
        'replies': [
          _reply(),
          _reply(
            id: 'wake_0',
            phase: 'done',
            version: 4,
            extra: {
              'expiresAt': null,
              'settledAt': 300,
              'messageIds': ['m2', 'm3'],
            },
          ),
          _reply(id: 'wake_x', phase: 'something_new'),
        ],
      });
      final replies = await threads.replies('t1');
      expect(transport.requests.single.method, 'GET');
      expect(transport.requests.single.path, '/api/threads/t1/replies');
      expect(replies.now, 4000);
      final [open, done, future] = replies.replies;
      expect(open.phase, ReplyPhase.thinking);
      expect(
        (open.version, open.potId, open.triggerMessageId, open.startedAt),
        (2, 'pot1', 'm1', 110),
      );
      expect(open.phase.isOpen && open.phase.isRunning, isTrue);
      expect(open.liveAt(4000), isTrue);
      expect(open.liveAt(5000), isFalse, reason: 'lapsed on the Gateway clock');
      expect(done.phase, ReplyPhase.done);
      expect(done.messageIds, ['m2', 'm3']);
      expect(done.expiresAt, isNull);
      expect(done.liveAt(0), isFalse);
      expect(future.phase, ReplyPhase.unknown);
      expect(future.phase.isOpen, isFalse);
    });

    test('every phase the Gateway names parses', () {
      for (final phase in [
        'received',
        'thinking',
        'replying',
        'stopping',
        'done',
        'failed',
        'refused',
        'stopped',
      ]) {
        expect(ReplyPhase.parse(phase).name, phase);
      }
      expect(ReplyPhase.parse(null), ReplyPhase.unknown);
      expect(ReplyPhase.parse('unknown'), ReplyPhase.unknown);
      expect(
        {
          for (final p in ReplyPhase.values) p: p.isOpen,
        }.entries.where((e) => e.value).map((e) => e.key.name),
        ['received', 'thinking', 'replying', 'stopping'],
      );
      final failed = ThreadReply.fromJson(
        _reply(phase: 'refused', extra: {'reason': 'Not a member'}),
      );
      expect(failed.reason, 'Not a member');
    });

    test('a stop names the version and reads the answer', () async {
      final (threads, transport) = _answering({
        'reply': _reply(phase: 'stopping', version: 3),
        'result': 'stopping',
        'now': 4100,
      });
      final stop = await threads.stopReply('t1', 'wake 1', version: 2);
      final request = transport.requests.single;
      expect(request.method, 'POST');
      expect(request.path, '/api/threads/t1/replies/wake%201/stop');
      expect(request.json, {'version': 2});
      expect(stop.result, ReplyStopResult.stopping);
      expect(stop.reply.phase, ReplyPhase.stopping);
      expect(stop.now, 4100);
      for (final (name, result) in [
        ('stopped', ReplyStopResult.stopped),
        ('too_late', ReplyStopResult.tooLate),
        ('later', ReplyStopResult.unknown),
      ]) {
        final (threads, _) = _answering({
          'reply': _reply(),
          'result': name,
          'now': 1,
        });
        expect(
          (await threads.stopReply('t1', 'wake_1', version: 1)).result,
          result,
        );
      }
    });

    test('a changed reply is a StaleReply with its current state', () async {
      final (threads, _) = _answering({
        'error': {
          'code': 'stale_reply',
          'message': 'The reply changed; read it again',
          'details': {'reply': _reply(phase: 'replying', version: 3)},
        },
      }, status: 409);
      await expectLater(
        threads.stopReply('t1', 'wake_1', version: 2),
        throwsA(
          isA<StaleReply>().having(
            (e) => e.reply?.phase,
            'reply.phase',
            ReplyPhase.replying,
          ),
        ),
      );
    });

    test('a group refuses the stop with a plain ApiError', () async {
      final (threads, _) = _answering({
        'error': {'code': 'stop_unsupported', 'message': 'Direct only'},
      }, status: 409);
      await expectLater(
        threads.stopReply('g1', 'wake_1', version: 1),
        throwsA(
          isA<ApiError>().having((e) => e.code, 'code', 'stop_unsupported'),
        ),
      );
    });

    test('messages carry the reply that produced them', () {
      expect(
        ThreadMessage.fromJson({
          'id': 'm2',
          'threadId': 't1',
          'seq': 2,
          'authorKind': 'pot',
          'wakeId': 'wake_1',
        }).wakeId,
        'wake_1',
      );
      expect(
        ThreadMessage.fromJson({'id': 'm1', 'threadId': 't1'}).wakeId,
        isNull,
      );
    });

    test('the capability reads as a feature and is off when absent', () {
      final on = Capabilities.fromJson({
        'apiVersion': 2,
        'features': {
          'threadReplies': {'supported': true, 'enabled': true, 'version': 1},
        },
        'hintKinds': ['threads', 'threadReplies'],
      });
      expect(on.threadReplies.usable, isTrue);
      expect(on.threadReplies.version, 1);
      expect(on.hintKindsFor({'threads', 'threadReplies', 'pots'}), {
        'threads',
        'threadReplies',
      });
      final older = Capabilities.fromJson({'apiVersion': 2});
      expect(older.threadReplies.usable, isFalse);
      // A Gateway that lists no kinds is never asked for this one.
      expect(older.hintKindsFor({'threads', 'threadReplies'}), {'threads'});
    });
  });

  group('the thread_replies_changed hint', () {
    test('names the thread; the others name nothing', () {
      final hint = EventMessage.fromJson({
        'type': 'thread_replies_changed',
        'threadId': 't1',
      });
      expect(
        hint,
        isA<HintMessage>().having((h) => h.threadId, 'threadId', 't1'),
      );
      expect(
        EventMessage.fromJson({'type': 'pots_changed'}),
        isA<HintMessage>().having((h) => h.threadId, 'threadId', isNull),
      );
    });

    test('the hint socket asks for it and reports the thread', () {
      fakeAsync((async) {
        final sockets = <FakeEventSocket>[];
        final transport = FakeTransport(
          onConnect: (_) async {
            final socket = FakeEventSocket();
            sockets.add(socket);
            return socket;
          },
        );
        final stream = HintStream(
          transport: transport,
          kinds: const {'threads', 'threadReplies'},
          random: FixedRandom(0),
        );
        final seen = <(String, String?)>[];
        stream.signals.listen((signal) {
          if (signal is HintArrived) seen.add((signal.type, signal.threadId));
        });
        stream.start();
        async.flushMicrotasks();
        expect(transport.connects.single.queryParameters, {
          'threads': '1',
          'threadReplies': '1',
        });
        sockets.single
          ..push({'type': 'thread_replies_changed', 'threadId': 't9'})
          ..push({'type': 'threads_changed'});
        async.flushMicrotasks();
        expect(seen, [
          ('thread_replies_changed', 't9'),
          ('threads_changed', null),
        ]);
        unawaited(stream.close());
      });
    });
  });

  group('the source of a handover', () {
    Map<String, Object?> handover(Map<String, Object?> extra) => {
      'id': 'h1',
      'to': {'kind': 'user'},
      'revision': 1,
      ...extra,
    };

    test('is read, and absent for earlier handovers', () {
      final from = Handover.fromJson(
        handover({'threadId': 't1', 'messageId': 'm1'}),
      );
      expect((from.threadId, from.messageId), ('t1', 'm1'));
      final earlier = Handover.fromJson(
        handover({'threadId': null, 'messageId': null}),
      );
      expect((earlier.threadId, earlier.messageId), (null, null));
      expect(Handover.fromJson(handover({})).messageId, isNull);
    });

    test('a proposal names where the user was', () async {
      final transport = FakeTransport(
        onSend: (_) async => reply(201, {
          'handover': handover({'threadId': 't1', 'messageId': 'm1'}),
        }),
      );
      final created = await DecisionsApi(ApiClient(transport)).createHandover(
        fromPotId: 'pot1',
        to: const HandoverTo.user(),
        threadId: 't1',
        messageId: 'm1',
      );
      expect(transport.requests.single.json, {
        'fromPotId': 'pot1',
        'to': {'kind': 'user'},
        'threadId': 't1',
        'messageId': 'm1',
      });
      expect(created.messageId, 'm1');
      await DecisionsApi(
        ApiClient(transport),
      ).createHandover(fromPotId: 'pot1', to: const HandoverTo.user());
      expect(transport.requests.last.json, {
        'fromPotId': 'pot1',
        'to': {'kind': 'user'},
      }, reason: 'without a source, none is sent');
    });
  });
}
