import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/group_data.dart';
import 'package:pirc_app/src/composer/composer_drafts.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

Future<void> _type(WidgetTester tester, Finder field, String text) async {
  await tester.tap(field);
  await tester.pump();
  await tester.enterText(field, text);
  await tester.pump();
}

/// Replaces the fixture's POST handler with one that waits for [hold].
Completer<ApiResponse> _holdPost(FakeGateway gateway, String path) {
  gateway.json.remove('POST $path');
  final hold = Completer<ApiResponse>();
  gateway.routes.insert(0, (request) {
    if (request.method == 'POST' && request.path == path) return hold.future;
    return null;
  });
  return hold;
}

ApiResponse _messageReply(String body, int seq, {String? threadId}) =>
    reply(200, {
      'message': messageJson(
        seq,
        body,
        authorKind: 'user',
        threadId: threadId ?? 't-butler',
      ),
      'woken': const <String>[],
      'refused': const <Object?>[],
    });

Future<void> _selectGroupTarget(
  WidgetTester tester,
  String name, {
  bool settle = true,
}) async {
  Future<void> advance() async {
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  await tester.tap(find.byKey(const ValueKey('group-mention')));
  await advance();
  await tester.tap(
    find.descendant(
      of: find.byKey(const ValueKey('group-mentions')),
      matching: find.text(name),
    ),
  );
  await advance();
}

void main() {
  group('send races', () {
    for (final (label, open, fieldPath, location) in [
      (
        'pot',
        'pot:pot:p-butler',
        '/api/threads/t-butler/messages',
        '/chat?open=pot:p-butler',
      ),
      (
        'group',
        'group:t-mobile',
        '/api/threads/t-mobile/messages',
        '/chat?open=t-mobile',
      ),
    ]) {
      appTest('$label retry and send never duplicate an in-flight post', (
        tester,
      ) async {
        final ChatFixture fixture = label == 'pot'
            ? ConversationFixture()
            : GroupFixture();
        final gateway = fixture.install();
        final container = await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          height: 1200,
          location: location,
          network: FakeNetworkHint(online: false),
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
        final field = find.byKey(const ValueKey('thread-composer-field'));
        await _type(tester, field, 'Hello');
        gateway.sendError = const TransportException('down');
        await tester.tap(find.byKey(const ValueKey('thread-send')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('not-sent-retry')), findsOneWidget);
        final failed = gateway.sent('POST', fieldPath).length;

        gateway.sendError = null;
        final hold = _holdPost(gateway, fieldPath);
        await tester.tap(find.byKey(const ValueKey('not-sent-retry')));
        await tester.pump();
        expect(gateway.sent('POST', fieldPath), hasLength(failed + 1));

        // The composer's send button is still usable while the retry waits;
        // it must not start a second post.
        await tester.tap(find.byKey(const ValueKey('thread-send')));
        await tester.pump();
        expect(gateway.sent('POST', fieldPath), hasLength(failed + 1));

        hold.complete(
          _messageReply(
            'Hello',
            label == 'pot' ? 6 : 8,
            threadId: label == 'pot' ? null : 't-mobile',
          ),
        );
        await tester.pumpAndSettle();
        expect(gateway.sent('POST', fieldPath), hasLength(failed + 1));
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        expect(container.read(composerDraftsProvider).text(open), isNull);
      });
    }

    appTest('group send keeps targets selected while the post is in flight', (
      tester,
    ) async {
      final fixture = GroupFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 1200,
        location: '/chat?open=t-mobile',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await _type(tester, field, 'Hello');
      await _selectGroupTarget(tester, 'Tester');
      expect(find.byKey(const ValueKey('group-target-p-tester')), findsOne);

      final hold = _holdPost(gateway, '/api/threads/t-mobile/messages');
      await tester.tap(find.byKey(const ValueKey('thread-send')));
      await tester.pump();
      expect(
        gateway.sent('POST', '/api/threads/t-mobile/messages'),
        hasLength(1),
      );
      final posted =
          gateway.sent('POST', '/api/threads/t-mobile/messages').single.json!
              as Map;
      expect(posted['mentions'], ['p-tester']);

      await _selectGroupTarget(tester, 'Researcher', settle: false);
      expect(find.byKey(const ValueKey('group-target-p-research')), findsOne);

      hold.complete(_messageReply('Hello', 8, threadId: 't-mobile'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('group-target-p-tester')), findsOne);
      expect(find.byKey(const ValueKey('group-target-p-research')), findsOne);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      final stored = container
          .read(composerDraftsProvider)
          .extra('group:t-mobile', 'targets');
      expect(stored, isA<GroupTargets>());
      expect((stored as GroupTargets).mentions, ['p-tester', 'p-research']);
    });

    appTest(
      'late success after leaving a pot does not restore its sent draft',
      (tester) async {
        final fixture = ConversationFixture();
        final gateway = fixture.install();
        final container = await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          height: 1200,
          location: '/chat?open=pot:p-butler',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
        final field = find.byKey(const ValueKey('thread-composer-field'));
        await _type(tester, field, 'Already sent');

        final hold = _holdPost(gateway, '/api/threads/t-butler/messages');
        await tester.tap(find.byKey(const ValueKey('thread-send')));
        await tester.pump();
        expect(
          gateway.sent('POST', '/api/threads/t-butler/messages'),
          hasLength(1),
        );

        container.read(routerProvider).go('/chat');
        await tester.pumpAndSettle();
        expect(field, findsNothing);
        hold.complete(_messageReply('Already sent', 6));
        await tester.pumpAndSettle();
        expect(
          container.read(composerDraftsProvider).text('pot:pot:p-butler'),
          isNull,
        );

        container.read(routerProvider).go('/chat?open=pot:p-butler');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      },
    );

    appTest(
      'late success after leaving a group clears its sent draft and targets',
      (tester) async {
        final fixture = GroupFixture();
        final gateway = fixture.install();
        final container = await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          height: 1200,
          location: '/chat?open=t-mobile',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
        final field = find.byKey(const ValueKey('thread-composer-field'));
        await _type(tester, field, 'Already sent');
        await _selectGroupTarget(tester, 'Tester');

        final hold = _holdPost(gateway, '/api/threads/t-mobile/messages');
        await tester.tap(find.byKey(const ValueKey('thread-send')));
        await tester.pump();
        expect(
          gateway.sent('POST', '/api/threads/t-mobile/messages'),
          hasLength(1),
        );

        container.read(routerProvider).go('/chat');
        await tester.pumpAndSettle();
        expect(field, findsNothing);
        hold.complete(_messageReply('Already sent', 8, threadId: 't-mobile'));
        await tester.pumpAndSettle();
        final drafts = container.read(composerDraftsProvider);
        expect(drafts.text('group:t-mobile'), isNull);
        expect(drafts.extra('group:t-mobile', 'targets'), isNull);

        container.read(routerProvider).go('/chat?open=t-mobile');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        expect(
          find.byKey(const ValueKey('group-target-p-tester')),
          findsNothing,
        );
      },
    );

    appTest('a late pot success keeps a newer edit made after reopening', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 1200,
        location: '/chat?open=pot:p-butler',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await _type(tester, field, 'Old draft');

      final hold = _holdPost(gateway, '/api/threads/t-butler/messages');
      await tester.tap(find.byKey(const ValueKey('thread-send')));
      await tester.pump();
      expect(
        gateway.sent('POST', '/api/threads/t-butler/messages'),
        hasLength(1),
      );

      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/chat?open=pot:p-butler');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'Old draft');
      await _type(tester, field, 'Newer draft');

      hold.complete(_messageReply('Old draft', 6));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'Newer draft');
      expect(
        container.read(composerDraftsProvider).text('pot:pot:p-butler')?.text,
        'Newer draft',
      );
    });

    appTest(
      'a late group success keeps newer text and targets after reopening',
      (tester) async {
        final fixture = GroupFixture();
        final gateway = fixture.install();
        final container = await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          height: 1200,
          location: '/chat?open=t-mobile',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
        final field = find.byKey(const ValueKey('thread-composer-field'));
        await _type(tester, field, 'Old draft');
        await _selectGroupTarget(tester, 'Tester');

        final hold = _holdPost(gateway, '/api/threads/t-mobile/messages');
        await tester.tap(find.byKey(const ValueKey('thread-send')));
        await tester.pump();
        expect(
          gateway.sent('POST', '/api/threads/t-mobile/messages'),
          hasLength(1),
        );

        container.read(routerProvider).go('/chat');
        await tester.pumpAndSettle();
        container.read(routerProvider).go('/chat?open=t-mobile');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, 'Old draft');
        expect(find.byKey(const ValueKey('group-target-p-tester')), findsOne);
        await _type(tester, field, 'Newer draft');
        await _selectGroupTarget(tester, 'Researcher');

        hold.complete(_messageReply('Old draft', 8, threadId: 't-mobile'));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, 'Newer draft');
        expect(find.byKey(const ValueKey('group-target-p-tester')), findsOne);
        expect(find.byKey(const ValueKey('group-target-p-research')), findsOne);
      },
    );

    appTest('a late pot success does not clear another account draft', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 1200,
        location: '/chat?open=pot:p-butler',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await _type(tester, field, 'Old account');

      final hold = _holdPost(gateway, '/api/threads/t-butler/messages');
      await tester.tap(find.byKey(const ValueKey('thread-send')));
      await tester.pump();
      expect(
        gateway.sent('POST', '/api/threads/t-butler/messages'),
        hasLength(1),
      );

      gateway.capabilities = {
        ...capabilitiesJson(),
        'account': {'user': 'bob'},
      };
      await container.read(connectionProvider.notifier).start();
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).connection?.account, 'bob');
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      await _type(tester, field, 'New account draft');

      hold.complete(_messageReply('Old account', 6));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(field).controller!.text,
        'New account draft',
      );
      expect(
        container.read(composerDraftsProvider).text('pot:pot:p-butler')?.text,
        'New account draft',
      );
    });
  });
}
