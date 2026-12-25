// A thread message (pot DM or group) whose POST answer is lost may have been
// saved by the Gateway. It is shown as delivery uncertain with Check status,
// never as "Not sent" with a Retry that posts it again. The draft and group
// targets stay, and a later edited message can still be sent. "Send again"
// posts the unchanged draft once more, only when the user presses it.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

final _field = find.byKey(const ValueKey('thread-composer-field'));
final _send = find.byKey(const ValueKey('thread-send'));
final _notSent = find.byKey(const ValueKey('not-sent'));
final _retry = find.byKey(const ValueKey('not-sent-retry'));
final _uncertain = find.byKey(const ValueKey('send-uncertain'));
final _check = find.byKey(const ValueKey('send-uncertain-check'));
final _sendAgain = find.byKey(const ValueKey('send-uncertain-send-again'));

Finder _mine(String text) =>
    find.byWidgetPredicate((w) => w is Bubble && w.mine && w.text == text);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_field, text);
  await tester.pumpAndSettle();
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  FakeGateway gateway,
  String location, {
  FakeNetworkHint? network,
}) => pumpApp(
  tester,
  gateway: gateway,
  width: 375,
  height: 2000,
  location: location,
  network: network,
  overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  reduceMotion: true,
);

enum _Fault { dropped, timeout, proxy504 }

/// Answers the first `POST` on [route] with [fault] after the fixture's real
/// handler saved the message; later requests pass.
void _loseReply(FakeGateway gateway, String route, _Fault fault) {
  final handler = gateway.json[route]!;
  var first = true;
  gateway.json[route] = (request) {
    if (!first) return handler(request);
    first = false;
    switch (fault) {
      case _Fault.dropped:
        handler(request);
        throw const TransportException('connection reset by peer');
      case _Fault.timeout:
        handler(request);
        throw const RequestTimeout('no answer in time');
      case _Fault.proxy504:
        handler(request);
        return const ApiResponse(504, []);
    }
  };
}

/// Removes the fixture's `POST` route and lets its first call save the
/// message, wait for the returned completer, then fail its reply. Later calls
/// pass through normally.
Completer<void> _holdFirstFailure(
  FakeGateway gateway,
  String route,
  String path,
) {
  final handler = gateway.json.remove(route)!;
  var first = true;
  final hold = Completer<void>();
  gateway.routes.insert(0, (request) async {
    if (request.method == 'POST' && request.path == path) {
      if (first) {
        first = false;
        handler(request);
        await hold.future;
        throw const TransportException('connection reset by peer');
      }
      return reply(200, handler(request));
    }
    return null;
  });
  return hold;
}

/// Removes the fixture's `POST` route and keeps its first call pending until
/// the test finishes it with [succeed], [reject] or [timeout]. Later calls pass
/// through normally.
class _HeldPost {
  _HeldPost._(this._handler, this._hold);

  final Object? Function(ApiRequest request) _handler;
  final Completer<ApiResponse> _hold;
  ApiRequest? _request;

  static _HeldPost start(FakeGateway gateway, String route, String path) {
    final handler = gateway.json.remove(route)!;
    final hold = Completer<ApiResponse>();
    final held = _HeldPost._(handler, hold);
    var first = true;
    gateway.routes.insert(0, (request) async {
      if (request.method != 'POST' || request.path != path) return null;
      if (first) {
        first = false;
        held._request = request;
        return hold.future;
      }
      return reply(201, handler(request));
    });
    return held;
  }

  void succeed() => _hold.complete(reply(201, _handler(_request!)));

  void reject(int status, String code, String message) =>
      _hold.complete(apiError(status, code, message));

  void timeout() =>
      _hold.completeError(const RequestTimeout('no answer in time'));
}

int _savedPot(ConversationFixture fixture, String body) =>
    fixture.messages.where((m) => m['body'] == body).length;

int _savedGroup(GroupFixture fixture, String body) =>
    fixture.messages.where((m) => m['body'] == body).length;

Future<void> _selectGroupTarget(WidgetTester tester, String name) async {
  await _tap(tester, find.byKey(const ValueKey('group-mention')));
  await _tap(
    tester,
    find.descendant(
      of: find.byKey(const ValueKey('group-mentions')),
      matching: find.text(name),
    ),
  );
}

void main() {
  group('pot conversation', () {
    const path = '/api/threads/t-butler/messages';
    const route = 'POST $path';

    for (final fault in _Fault.values) {
      appTest('${fault.name}: uncertain, keeps the draft, Check status only '
          'reads again', (tester) async {
        final fixture = ConversationFixture();
        final gateway = fixture.install();
        _loseReply(gateway, route, fault);
        await _open(tester, gateway, '/chat?open=pot:p-butler');
        await _type(tester, 'Order the parts');
        await _tap(tester, _send);

        expect(_savedPot(fixture, 'Order the parts'), 1);
        expect(find.byKey(const ValueKey('not-sent')), findsNothing);
        expect(_retry, findsNothing);
        expect(_uncertain, findsOneWidget);
        expect(find.text('Not sure it arrived'), findsOneWidget);
        expect(find.textContaining('draft is kept'), findsOneWidget);
        expect(find.text('Check status'), findsOneWidget);
        expect(
          tester.widget<TextField>(_field).controller!.text,
          'Order the parts',
        );
        expect(_mine('Order the parts'), findsOneWidget);
        final posts = gateway.sent('POST', path).length;
        expect(posts, 1);

        // Tapping Send again with the same draft does not post it twice.
        await _tap(tester, _send);
        expect(gateway.sent('POST', path).length, posts);
        expect(_savedPot(fixture, 'Order the parts'), 1);

        // Check status reads the conversation again; it never resends.
        final reads = gateway
            .sent('GET', '/api/threads/t-butler/messages')
            .length;
        await _tap(tester, _check);
        expect(
          gateway.sent('GET', '/api/threads/t-butler/messages').length,
          greaterThan(reads),
        );
        expect(gateway.sent('POST', path).length, posts);
        expect(
          tester.widget<TextField>(_field).controller!.text,
          'Order the parts',
        );
        expect(_uncertain, findsOneWidget);
        expect(_notSent, findsNothing);
      });
    }

    appTest('Send again posts the unchanged draft once and clears it', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final hold = _holdFirstFailure(gateway, route, path);
      await _open(tester, gateway, '/chat?open=pot:p-butler');
      await _type(tester, 'Order the parts');
      hold.complete();
      await _tap(tester, _send);
      expect(_uncertain, findsOneWidget);
      expect(gateway.sent('POST', path), hasLength(1));

      await _tap(tester, _sendAgain);
      expect(gateway.sent('POST', path), hasLength(2));
      expect(_uncertain, findsNothing);
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
      expect(_mine('Order the parts'), findsWidgets);
    });

    appTest('a second lost answer after Send again is uncertain again', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      gateway.json[route] = (_) =>
          throw const TransportException('connection reset by peer');
      await _open(tester, gateway, '/chat?open=pot:p-butler');
      await _type(tester, 'Order the parts');
      await _tap(tester, _send);
      await _tap(tester, _sendAgain);
      expect(gateway.sent('POST', path), hasLength(2));
      expect(_uncertain, findsOneWidget);
      expect(_notSent, findsNothing);
      expect(
        tester.widget<TextField>(_field).controller!.text,
        'Order the parts',
      );
    });

    appTest('a saved identical message is not claimed as success', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      fixture.messages.add(
        messageJson(6, 'Order the parts', authorKind: 'user'),
      );
      final gateway = fixture.install();
      _loseReply(gateway, route, _Fault.dropped);
      await _open(tester, gateway, '/chat?open=pot:p-butler');
      await _type(tester, 'Order the parts');
      await _tap(tester, _send);
      gateway.socket('/api/hints')!.push({'type': 'threads_changed'});
      await tester.pumpAndSettle();

      // The existing identical message did not clear the draft or the note.
      expect(_savedPot(fixture, 'Order the parts'), 2);
      expect(
        tester.widget<TextField>(_field).controller!.text,
        'Order the parts',
      );
      expect(_uncertain, findsOneWidget);
      expect(_mine('Order the parts'), findsNWidgets(2));
    });

    appTest('leaving before the failure keeps the reopened draft guarded', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final hold = _holdFirstFailure(gateway, route, path);
      final container = await _open(tester, gateway, '/chat?open=pot:p-butler');
      await _type(tester, 'Order the parts');
      await tester.tap(_send);
      await tester.pump();
      expect(gateway.sent('POST', path), hasLength(1));

      // Leave while the POST is still in flight; the failure arrives unmounted.
      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      expect(_field, findsNothing);
      hold.complete();
      await tester.pumpAndSettle();

      container.read(routerProvider).go('/chat?open=pot:p-butler');
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(_field).controller!.text,
        'Order the parts',
      );
      expect(_uncertain, findsOneWidget);
      await _tap(tester, _send);
      expect(gateway.sent('POST', path), hasLength(1));
      expect(_savedPot(fixture, 'Order the parts'), 1);
    });

    appTest('a reopened draft never starts a second POST while the first is '
        'in flight, and success clears it', (tester) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final held = _HeldPost.start(gateway, route, path);
      final container = await _open(tester, gateway, '/chat?open=pot:p-butler');
      await _type(tester, 'Order the parts');
      await tester.tap(_send);
      await tester.pump();
      expect(gateway.sent('POST', path), hasLength(1));

      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/chat?open=pot:p-butler');
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(_field).controller!.text,
        'Order the parts',
      );
      await tester.tap(_send);
      await tester.pump();
      expect(gateway.sent('POST', path), hasLength(1));

      held.succeed();
      await tester.pumpAndSettle();
      gateway.socket('/api/hints')!.push({'type': 'threads_changed'});
      await tester.pumpAndSettle();
      expect(gateway.sent('POST', path), hasLength(1));
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
      expect(_uncertain, findsNothing);
      expect(_mine('Order the parts'), findsOneWidget);
      expect(_savedPot(fixture, 'Order the parts'), 1);
    });

    appTest('a reopened draft stays guarded when the first POST times out', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final held = _HeldPost.start(gateway, route, path);
      final container = await _open(tester, gateway, '/chat?open=pot:p-butler');
      await _type(tester, 'Order the parts');
      await tester.tap(_send);
      await tester.pump();
      expect(gateway.sent('POST', path), hasLength(1));

      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/chat?open=pot:p-butler');
      await tester.pumpAndSettle();
      await tester.tap(_send);
      await tester.pump();
      expect(gateway.sent('POST', path), hasLength(1));

      held.timeout();
      await tester.pumpAndSettle();
      expect(gateway.sent('POST', path), hasLength(1));
      expect(
        tester.widget<TextField>(_field).controller!.text,
        'Order the parts',
      );
      expect(_uncertain, findsOneWidget);
      expect(_notSent, findsNothing);
      expect(_retry, findsNothing);
      expect(_savedPot(fixture, 'Order the parts'), 0);
    });

    appTest('a completed rejection clears the in-flight guard for the '
        'reopened draft', (tester) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final held = _HeldPost.start(gateway, route, path);
      final container = await _open(tester, gateway, '/chat?open=pot:p-butler');
      await _type(tester, 'Order the parts');
      await tester.tap(_send);
      await tester.pump();
      expect(gateway.sent('POST', path), hasLength(1));

      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/chat?open=pot:p-butler');
      await tester.pumpAndSettle();
      await tester.tap(_send);
      await tester.pump();
      expect(gateway.sent('POST', path), hasLength(1));

      held.reject(400, 'invalid_body', 'The message is too long');
      await tester.pumpAndSettle();
      expect(gateway.sent('POST', path), hasLength(1));

      await _tap(tester, _send);
      expect(gateway.sent('POST', path), hasLength(2));
      expect(_savedPot(fixture, 'Order the parts'), 1);
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
    });

    for (final (name, response) in [
      ('empty 200', const ApiResponse(200, [])),
      ('missing message', reply(200, {'woken': <Object?>[]})),
      (
        'invalid message',
        reply(201, {
          'message': {
            'id': 'm6',
            'threadId': 't-butler',
            'seq': 0,
            'authorKind': 'user',
            'body': 'Order the parts',
          },
        }),
      ),
    ]) {
      appTest('$name 2xx is uncertain, keeps the draft, Check status only '
          'reads again', (tester) async {
        final fixture = ConversationFixture();
        final gateway = fixture.install();
        gateway.json[route] = (_) => response;
        await _open(tester, gateway, '/chat?open=pot:p-butler');
        await _type(tester, 'Order the parts');
        await _tap(tester, _send);

        expect(gateway.sent('POST', path), hasLength(1));
        expect(_uncertain, findsOneWidget);
        expect(_notSent, findsNothing);
        expect(_retry, findsNothing);
        expect(find.text('Check status'), findsOneWidget);
        expect(
          tester.widget<TextField>(_field).controller!.text,
          'Order the parts',
        );
        final reads = gateway
            .sent('GET', '/api/threads/t-butler/messages')
            .length;
        await _tap(tester, _check);
        expect(
          gateway.sent('GET', '/api/threads/t-butler/messages').length,
          greaterThan(reads),
        );
        await _tap(tester, _send);
        expect(gateway.sent('POST', path), hasLength(1));
        expect(
          tester.widget<TextField>(_field).controller!.text,
          'Order the parts',
        );
        expect(
          fixture.messages.where((m) => m['body'] == 'Order the parts'),
          isEmpty,
        );
      });
    }

    appTest('an offline hint after the POST was sent is still uncertain', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final hold = _holdFirstFailure(gateway, route, path);
      final hint = FakeNetworkHint();
      await _open(tester, gateway, '/chat?open=pot:p-butler', network: hint);
      await _type(tester, 'Order the parts');
      await tester.tap(_send);
      await tester.pump();
      expect(gateway.sent('POST', path), hasLength(1));

      // The hints go offline while the request is already on its way.
      hint.set(false);
      gateway.socket('/api/hints')!.serverClose(1006);
      await tester.pump();
      await tester.pump();
      hold.complete();
      await tester.pumpAndSettle();

      expect(_savedPot(fixture, 'Order the parts'), 1);
      expect(_uncertain, findsOneWidget);
      expect(_notSent, findsNothing);
      expect(_retry, findsNothing);
      expect(
        tester.widget<TextField>(_field).controller!.text,
        'Order the parts',
      );
    });

    appTest('a failure after a new draft does not touch the new draft', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final hold = _holdFirstFailure(gateway, route, path);
      await _open(tester, gateway, '/chat?open=pot:p-butler');
      await _type(tester, 'First message');
      await tester.tap(_send);
      await tester.pump();
      expect(gateway.sent('POST', path), hasLength(1));

      // The user starts a different draft while the first send is in flight.
      await _type(tester, 'Second message');
      hold.complete();
      await tester.pumpAndSettle();

      expect(_savedPot(fixture, 'First message'), 1);
      expect(
        tester.widget<TextField>(_field).controller!.text,
        'Second message',
      );
      expect(_uncertain, findsNothing);
      expect(_notSent, findsNothing);
      await _tap(tester, _send);
      expect(_savedPot(fixture, 'Second message'), 1);
      expect(gateway.sent('POST', path), hasLength(2));
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
    });

    appTest('a failure after an account switch does not touch the new '
        'account draft', (tester) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final hold = _holdFirstFailure(gateway, route, path);
      final container = await _open(tester, gateway, '/chat?open=pot:p-butler');
      await _type(tester, 'Old account');
      await tester.tap(_send);
      await tester.pump();
      expect(gateway.sent('POST', path), hasLength(1));

      gateway.capabilities = {
        ...capabilitiesJson(),
        'account': {'user': 'bob'},
      };
      await container.read(connectionProvider.notifier).start();
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).connection?.account, 'bob');
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
      await _type(tester, 'New account');

      hold.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(_field).controller!.text, 'New account');
      expect(_uncertain, findsNothing);
      expect(_notSent, findsNothing);
      await _tap(tester, _send);
      expect(_savedPot(fixture, 'New account'), 1);
      expect(gateway.sent('POST', path), hasLength(2));
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
    });

    appTest('an edited draft is a new subsequent send', (tester) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      _loseReply(gateway, route, _Fault.proxy504);
      await _open(tester, gateway, '/chat?open=pot:p-butler');
      await _type(tester, 'First message');
      await _tap(tester, _send);
      expect(_uncertain, findsOneWidget);

      await _type(tester, 'Second message');
      expect(_uncertain, findsNothing);
      await _tap(tester, _send);
      expect(_uncertain, findsNothing);
      expect(_savedPot(fixture, 'First message'), 1);
      expect(_savedPot(fixture, 'Second message'), 1);
      expect(gateway.sent('POST', path), hasLength(2));
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
    });

    appTest('control: known offline stays Not sent with Retry', (tester) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      await _open(
        tester,
        gateway,
        '/chat?open=pot:p-butler',
        network: FakeNetworkHint(online: false),
      );
      await _type(tester, 'Hello');
      gateway.sendError = const TransportException('down');
      await _tap(tester, _send);
      expect(find.text('Not sent · No internet connection'), findsOneWidget);
      expect(_notSent, findsOneWidget);
      expect(_retry, findsOneWidget);
      expect(_uncertain, findsNothing);
      expect(_savedPot(fixture, 'Hello'), 0);
      expect(gateway.sent('POST', path), isEmpty);

      gateway.sendError = null;
      await _tap(tester, _retry);
      expect(gateway.sent('POST', path), hasLength(1));
      expect(_savedPot(fixture, 'Hello'), 1);
      expect(_notSent, findsNothing);
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
    });

    appTest('control: a known rejection is retryable and not uncertain', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final normal = gateway.json[route]!;
      var refuse = true;
      gateway.json[route] = (request) => refuse
          ? apiError(400, 'invalid_body', 'The message is too long')
          : normal(request);
      await _open(tester, gateway, '/chat?open=pot:p-butler');
      await _type(tester, 'Hello');
      await _tap(tester, _send);
      expect(find.text('The message is too long'), findsOneWidget);
      expect(_uncertain, findsNothing);
      expect(_notSent, findsNothing);
      expect(tester.widget<TextField>(_field).controller!.text, 'Hello');
      expect(_savedPot(fixture, 'Hello'), 0);

      refuse = false;
      await _tap(tester, _send);
      expect(_savedPot(fixture, 'Hello'), 1);
      expect(find.text('The message is too long'), findsNothing);
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
    });

    appTest('control: an answered send is saved once, no note', (tester) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      await _open(tester, gateway, '/chat?open=pot:p-butler');
      await _type(tester, 'Hello');
      await _tap(tester, _send);
      expect(_savedPot(fixture, 'Hello'), 1);
      expect(_notSent, findsNothing);
      expect(_uncertain, findsNothing);
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
    });
  });

  group('group conversation', () {
    const route = 'POST /api/threads/t-mobile/messages';

    for (final fault in [_Fault.dropped, _Fault.proxy504]) {
      appTest('${fault.name}: keeps the draft and targets, Check status '
          'only reads again', (tester) async {
        final fixture = GroupFixture();
        final gateway = fixture.install();
        _loseReply(gateway, route, fault);
        await _open(tester, gateway, '/chat?open=t-mobile');
        await _type(tester, 'Order the parts');
        await _selectGroupTarget(tester, 'Tester');
        await _tap(tester, _send);

        expect(_savedGroup(fixture, 'Order the parts'), 1);
        expect(fixture.posts, hasLength(1));
        expect(_notSent, findsNothing);
        expect(_retry, findsNothing);
        expect(_uncertain, findsOneWidget);
        expect(find.text('Not sure it arrived'), findsOneWidget);
        expect(
          tester.widget<TextField>(_field).controller!.text,
          'Order the parts',
        );
        expect(
          find.byKey(const ValueKey('group-target-p-tester')),
          findsOneWidget,
        );

        // Send with the unchanged draft does not post it again.
        await _tap(tester, _send);
        expect(fixture.posts, hasLength(1));
        expect(_savedGroup(fixture, 'Order the parts'), 1);

        final reads = gateway
            .sent('GET', '/api/threads/t-mobile/messages')
            .length;
        await _tap(tester, _check);
        expect(
          gateway.sent('GET', '/api/threads/t-mobile/messages').length,
          greaterThan(reads),
        );
        expect(fixture.posts, hasLength(1));
        expect(
          find.byKey(const ValueKey('group-target-p-tester')),
          findsOneWidget,
        );

        // An edited subsequent message sends once with the same targets.
        await _type(tester, 'Following up');
        await _tap(tester, _send);
        expect(fixture.posts, hasLength(2));
        expect(fixture.posts.last['body'], 'Following up');
        expect(fixture.posts.last['mentions'], ['p-tester']);
        expect(_savedGroup(fixture, 'Following up'), 1);
        expect(_uncertain, findsNothing);
        expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
      });
    }

    appTest('a reopened group draft with targets never starts a second POST '
        'while the first is in flight', (tester) async {
      const path = '/api/threads/t-mobile/messages';
      final fixture = GroupFixture();
      final gateway = fixture.install();
      final held = _HeldPost.start(gateway, route, path);
      final container = await _open(tester, gateway, '/chat?open=t-mobile');
      await _type(tester, 'Order the parts');
      await _selectGroupTarget(tester, 'Tester');
      await tester.tap(_send);
      await tester.pump();
      expect(gateway.sent('POST', path), hasLength(1));

      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/chat?open=t-mobile');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('group-target-p-tester')),
        findsOneWidget,
      );
      await tester.tap(_send);
      await tester.pump();
      expect(gateway.sent('POST', path), hasLength(1));

      held.timeout();
      await tester.pumpAndSettle();
      expect(gateway.sent('POST', path), hasLength(1));
      expect(_uncertain, findsOneWidget);
      expect(_notSent, findsNothing);
      expect(
        tester.widget<TextField>(_field).controller!.text,
        'Order the parts',
      );
      expect(
        find.byKey(const ValueKey('group-target-p-tester')),
        findsOneWidget,
      );
    });

    appTest('an empty 2xx for a group message is uncertain and keeps the '
        'draft and targets', (tester) async {
      const path = '/api/threads/t-mobile/messages';
      final fixture = GroupFixture();
      final gateway = fixture.install();
      gateway.json[route] = (_) => const ApiResponse(200, []);
      await _open(tester, gateway, '/chat?open=t-mobile');
      await _type(tester, 'Order the parts');
      await _selectGroupTarget(tester, 'Tester');
      await _tap(tester, _send);

      expect(gateway.sent('POST', path), hasLength(1));
      expect(fixture.posts, isEmpty);
      expect(_uncertain, findsOneWidget);
      expect(_notSent, findsNothing);
      expect(
        tester.widget<TextField>(_field).controller!.text,
        'Order the parts',
      );
      expect(
        find.byKey(const ValueKey('group-target-p-tester')),
        findsOneWidget,
      );
      await _tap(tester, _check);
      await _tap(tester, _send);
      expect(gateway.sent('POST', path), hasLength(1));
    });

    appTest('leaving before the failure keeps the reopened group draft and '
        'targets guarded', (tester) async {
      const path = '/api/threads/t-mobile/messages';
      final fixture = GroupFixture();
      final gateway = fixture.install();
      final hold = _holdFirstFailure(gateway, route, path);
      final container = await _open(tester, gateway, '/chat?open=t-mobile');
      await _type(tester, 'Order the parts');
      await _selectGroupTarget(tester, 'Tester');
      await tester.tap(_send);
      await tester.pump();
      expect(fixture.posts, hasLength(1));

      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      expect(_field, findsNothing);
      hold.complete();
      await tester.pumpAndSettle();

      container.read(routerProvider).go('/chat?open=t-mobile');
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(_field).controller!.text,
        'Order the parts',
      );
      expect(_uncertain, findsOneWidget);
      expect(
        find.byKey(const ValueKey('group-target-p-tester')),
        findsOneWidget,
      );
      await _tap(tester, _send);
      expect(fixture.posts, hasLength(1));
      await _type(tester, 'Following up');
      await _tap(tester, _send);
      expect(fixture.posts, hasLength(2));
      expect(fixture.posts.last['body'], 'Following up');
      expect(fixture.posts.last['mentions'], ['p-tester']);
    });

    appTest('Send again keeps the targets of a group message', (tester) async {
      final fixture = GroupFixture();
      final gateway = fixture.install();
      _loseReply(gateway, route, _Fault.dropped);
      await _open(tester, gateway, '/chat?open=t-mobile');
      await _type(tester, 'Order the parts');
      await _selectGroupTarget(tester, 'Tester');
      await _tap(tester, _send);
      expect(_uncertain, findsOneWidget);
      await _tap(tester, _sendAgain);
      expect(fixture.posts, hasLength(2));
      expect(fixture.posts.last['body'], 'Order the parts');
      expect(fixture.posts.last['mentions'], ['p-tester']);
      expect(_uncertain, findsNothing);
      expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
    });
  });
}
