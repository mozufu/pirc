// Every request carries its own ID, errors carry it, and an observer is told
// what happened without any body, query or server message.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_client/src/transport/io_transport.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';
import 'support/observer.dart';

final _format = RegExp(r'^[a-z0-9]{12}$');

void main() {
  group('request IDs', () {
    late FakeTransport transport;
    late RecordingObserver observer;
    late ApiClient api;

    setUp(() {
      observer = RecordingObserver();
      transport = FakeTransport(observer: observer);
      api = ApiClient(transport);
    });

    test('are 12 characters from a-z0-9', () {
      final ids = {for (var i = 0; i < 200; i++) newRequestId()};
      expect(ids, hasLength(200));
      expect(ids.every(_format.hasMatch), isTrue);
    });

    test('each send gets its own, on the request and on the reply', () async {
      transport.onSend = (_) async => reply(200, {'ok': true});
      const request = ApiRequest.get('/api/pots');
      final first = await api.send(request);
      final second = await api.send(request);
      final sent = [for (final r in transport.requests) r.requestId!];
      expect(sent.every(_format.hasMatch), isTrue);
      expect(sent.toSet(), hasLength(2));
      expect([first.requestId, second.requestId], sent);
    });

    test('an error reply carries the ID', () async {
      transport.onSend = (_) async => reply(500, {
        'error': {'code': 'internal', 'message': 'broke'},
      });
      await expectLater(
        api.get('/api/pots'),
        throwsA(
          isA<ApiError>().having(
            (e) => e.requestId,
            'requestId',
            predicate<String?>(
              (id) => id == transport.requests.single.requestId,
            ),
          ),
        ),
      );
    });

    test('a typed refusal carries the ID too', () async {
      transport.onSend = (_) async => reply(409, {
        'error': {'code': 'lost_control', 'message': 'taken'},
      });
      await expectLater(
        api.post('/api/sessions/s/control/heartbeat'),
        throwsA(
          isA<LostControl>().having((e) => e.requestId, 'requestId', isNotNull),
        ),
      );
    });

    test('a request without an answer keeps its ID', () async {
      transport.onSend = (_) async =>
          throw const TransportException('connection reset');
      await expectLater(
        api.get('/api/pots'),
        throwsA(
          isA<TransportException>().having(
            (e) => e.requestId,
            'requestId',
            matches(_format),
          ),
        ),
      );
      expect(observer.requests.single.failure, RequestFailure.network);
      expect(observer.requests.single.status, isNull);
      expect(
        observer.requests.single.requestId,
        transport.requests.single.requestId,
      );
    });

    test('a timeout keeps its ID', () {
      fakeAsync((async) {
        transport.onSend = (_) => Completer<ApiResponse>().future;
        Object? error;
        api.get('/api/pots').catchError((Object e) => error = e);
        async.elapse(const Duration(seconds: 31));
        expect(error, isA<RequestTimeout>());
        expect(
          (error! as RequestTimeout).requestId,
          transport.requests.single.requestId,
        );
        expect(observer.requests.single.failure, RequestFailure.timeout);
      });
    });

    test('the observer gets no body, query or server message', () async {
      transport.onSend = (_) async => reply(403, {
        'error': {
          'code': 'forbidden',
          'message': 'MARKER-message',
          'details': {'x': 'MARKER-details'},
        },
      });
      await api.send(
        const ApiRequest(
          'POST',
          '/api/pots',
          query: {'q': 'MARKER-query'},
          json: {'name': 'MARKER-body'},
        ),
      );
      final report = observer.requests.single;
      expect(report.status, 403);
      expect(report.code, 'forbidden');
      expect(report.path, '/api/pots');
      expect(
        [report.method, report.path, report.code, report.requestId].join(' '),
        isNot(contains('MARKER')),
      );
    });

    test('a command reports that it was sent and how it ended', () async {
      transport.onSend = (request) async => reply(202, {
        'command': {
          'id': 'cmd-1',
          'sessionId': 's1',
          'payload': {'type': 'prompt', 'message': 'MARKER-text'},
          'status': 'accepted',
        },
        'duplicate': false,
      });
      final sender = CommandSender(api, newId: () => 'cmd-1');
      await sender.send(
        sessionId: 's1',
        payload: CommandPayload.prompt('MARKER-text'),
        lease: const ControlLease(clientId: 'c', generation: 1),
        binding: binding,
      );
      expect(
        [
          for (final c in observer.commands)
            (c.commandId, c.sessionId, c.kind, c.result),
        ],
        [
          ('cmd-1', 's1', 'prompt', null),
          ('cmd-1', 's1', 'prompt', CommandResult.accepted),
        ],
      );
      expect(
        observer.commands.last.requestId,
        transport.requests.single.requestId,
      );
    });

    test('a lost command is reported uncertain', () async {
      transport.onSend = (_) async => throw const TransportException('gone');
      final sender = CommandSender(api, newId: () => 'cmd-2');
      await sender.send(
        sessionId: 's1',
        payload: CommandPayload.stop(),
        clientId: 'c',
      );
      expect(observer.commands.last.result, CommandResult.uncertain);
      expect(observer.commands.last.requestId, isNotNull);
    });
  });

  group('stream reports', () {
    test('lost once per outage, then restored with the time away', () {
      fakeAsync((async) {
        final observer = RecordingObserver();
        final sockets = <FakeEventSocket>[];
        var fail = 0;
        final transport = FakeTransport(
          observer: observer,
          onConnect: (_) async {
            if (fail > 0) {
              fail--;
              throw const TransportException(
                'refused',
                requestId: 'abc123abc123',
              );
            }
            final socket = FakeEventSocket();
            sockets.add(socket);
            return socket;
          },
        );
        final stream = SessionEventStream(
          transport: transport,
          sessionId: 's1',
          random: FixedRandom(0),
        )..start();
        async.flushMicrotasks();
        expect(observer.streams, isEmpty);
        fail = 2;
        sockets.single.serverClose(1006);
        async.elapse(const Duration(seconds: 30));
        expect(
          [for (final r in observer.streams) r.change],
          [StreamChange.lost, StreamChange.restored],
        );
        expect(observer.streams.first.closeCode, 1006);
        expect(observer.streams.first.sessionId, 's1');
        expect(observer.streams.last.attempts, 3);
        expect(observer.streams.last.away, isNotNull);
        stream.close();
      });
    });

    test('a reset is a gap', () {
      fakeAsync((async) {
        final observer = RecordingObserver();
        late FakeEventSocket socket;
        final transport = FakeTransport(
          observer: observer,
          onConnect: (_) async => socket = FakeEventSocket(),
        );
        final stream = SessionEventStream(transport: transport, sessionId: 's1')
          ..start();
        async.flushMicrotasks();
        socket.push({
          'type': 'reset',
          'reason': 'cursor_expired_or_epoch_changed',
        });
        async.flushMicrotasks();
        expect(observer.streams.single.change, StreamChange.gap);
        expect(
          observer.streams.single.reason,
          'cursor_expired_or_epoch_changed',
        );
        stream.close();
      });
    });

    test('the hint socket reports too', () {
      fakeAsync((async) {
        final observer = RecordingObserver();
        final sockets = <FakeEventSocket>[];
        final transport = FakeTransport(
          observer: observer,
          onConnect: (_) async {
            sockets.add(FakeEventSocket());
            return sockets.last;
          },
        );
        final stream = HintStream(
          transport: transport,
          kinds: {'pots'},
          random: FixedRandom(0),
        )..start();
        async.flushMicrotasks();
        sockets.last.serverClose(1001);
        async.elapse(const Duration(seconds: 2));
        expect(
          [for (final r in observer.streams) (r.stream, r.change)],
          [
            (StreamKind.hints, StreamChange.lost),
            (StreamKind.hints, StreamChange.restored),
          ],
        );
        stream.close();
      });
    });
  });

  group('dart:io adapter', () {
    late HttpServer server;
    late IoTransport transport;
    final seen = <HttpHeaders>[];
    var status = 200;

    setUp(() async {
      seen.clear();
      status = 200;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        seen.add(request.headers);
        request.response
          ..statusCode = status
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'ok': true}));
        await request.response.close();
      });
      transport = IoTransport(
        TransportConfig(baseUri: Uri.parse('http://127.0.0.1:${server.port}')),
        tokens: const StaticTokenStore(null),
      );
    });

    tearDown(() async {
      transport.close();
      await server.close(force: true);
    });

    test('sends the header, also before pairing', () async {
      final response = await ApiClient(
        transport,
      ).send(const ApiRequest.post('/api/pairing/requests', json: {}));
      final sent = seen.single.value('x-pirc-request-id');
      expect(sent, matches(_format));
      expect(response.requestId, sent);
      expect(seen.single.value('authorization'), isNull);
    });

    test('adds one to a request sent without the client', () async {
      final response = await transport.send(
        const ApiRequest.get('/api/capabilities'),
      );
      expect(response.requestId, seen.single.value('x-pirc-request-id'));
      expect(response.requestId, matches(_format));
    });

    test('a refused upgrade carries the ID it was sent with', () async {
      status = 403;
      await expectLater(
        transport.connectEvents(Uri(path: '/api/hints')),
        throwsA(
          isA<EventSocketRefused>().having(
            (e) => e.requestId,
            'requestId',
            predicate<String?>(
              (id) => id == seen.single.value('x-pirc-request-id'),
            ),
          ),
        ),
      );
    });

    test('a connection that fails keeps the ID', () async {
      await server.close(force: true);
      await expectLater(
        transport.send(const ApiRequest.get('/api/capabilities')),
        throwsA(
          isA<TransportException>().having(
            (e) => e.requestId,
            'requestId',
            matches(_format),
          ),
        ),
      );
    });
  });
}
