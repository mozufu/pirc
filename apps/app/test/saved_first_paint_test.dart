import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/cache/snapshot_reads.dart';
import 'package:pirc_app/src/cache/snapshot_store.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/settings/settings_widgets.dart' show appVersion;
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/saved_visits.dart';
import 'support/work_fixtures.dart';

/// A start that has saved answers of the last visit: the screens show them at
/// once, say from when they are, switch off what must not run on old data,
/// and the Gateway's own answer replaces them in place.

/// A row of the work list (its title is part of rich text).
Finder _row(String title) => find.textContaining(title, findRichText: true);

Finder _banner(String text) => find.descendant(
  of: find.byType(ConnectionBanner),
  matching: find.textContaining(text),
);

void main() {
  group('the work list', () {
    appTest('opens with the saved list, says from when, and keeps '
        'a saved approval closed', (tester) async {
      final work = WorkFixture();
      final last = await firstVisit(tester, work.install(), '/work');
      expect(last.saved.prefs.containsKey(snapshotIdentityKey), isTrue);

      await nextVisit(tester, last, unreachableGateway(), '/work');
      await tester.pumpAndSettle();

      expect(_row('Fix the login keyboard'), findsOneWidget);
      expect(_banner('Not connected to the Gateway · showing'), findsOneWidget);
      // The approval was read before; it may be answered or expired by now.
      expect(_row('Compare three API specs'), findsOneWidget);
      expect(
        find.textContaining('Waiting for the latest state', findRichText: true),
        findsOneWidget,
      );
      await tester.tap(_row('Compare three API specs'));
      await tester.pumpAndSettle();
      expect(find.text('Approve'), findsNothing);
    });

    appTest('with no network the saved list says so', (tester) async {
      final work = WorkFixture();
      final last = await firstVisit(tester, work.install(), '/work');
      final hint = FakeNetworkHint(online: false);
      await pumpApp(
        tester,
        gateway: unreachableGateway(),
        saved: last.saved,
        location: '/work',
        width: 375,
        height: 1600,
        reduceMotion: true,
        network: hint,
        overrides: [
          persistentSnapshotBackendProvider.overrideWithValue(last.backend),
          clockProvider.overrideWithValue(() => fixedNow),
        ],
      );
      await tester.pumpAndSettle();
      expect(_banner('No internet connection · showing'), findsOneWidget);
      expect(_row('Fix the login keyboard'), findsOneWidget);
    });

    appTest('the Gateway answer replaces the saved list in place and '
        'reopens the approval', (tester) async {
      final work = WorkFixture();
      final last = await firstVisit(tester, work.install(), '/work');

      final gateway = work.install(unreachableGateway());
      final container = await nextVisit(tester, last, gateway, '/work');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Waiting for the latest state', findRichText: true),
        findsOneWidget,
      );

      work.sessions = [
        ...work.sessions,
        sessionJson('s-new', 'A brand new session'),
      ];
      gateway.sendError = null;
      container.read(connectionProvider.notifier).retryNow();
      await tester.pumpAndSettle();

      expect(_row('A brand new session'), findsOneWidget);
      expect(find.textContaining('showing'), findsNothing);
      expect(
        find.textContaining('Waiting for the latest state', findRichText: true),
        findsNothing,
      );
      expect(container.read(snapshotMarksProvider), isEmpty);
    });

    appTest('a hint that reads the list again also saves it', (tester) async {
      final work = WorkFixture();
      final gateway = work.install();
      final last = await firstVisit(
        tester,
        gateway,
        '/work',
        then: (_) async {
          work.sessions = [
            ...work.sessions,
            sessionJson('s-hinted', 'Arrived by a hint'),
          ];
          gateway.socket('/api/hints')!.push({'type': 'sessions_changed'});
          await tester.pumpAndSettle();
          expect(_row('Arrived by a hint'), findsOneWidget);
        },
      );

      await nextVisit(tester, last, unreachableGateway(), '/work');
      await tester.pumpAndSettle();
      expect(_row('Arrived by a hint'), findsOneWidget);
    });
  });

  group('a conversation', () {
    appTest('opens with its saved messages, keeps the draft while the '
        'Gateway answers', (tester) async {
      final fixture = ConversationFixture();
      final last = await firstVisit(
        tester,
        fixture.install(),
        '/chat?open=pot:p-butler',
      );

      final gateway = fixture.install(unreachableGateway());
      final container = await nextVisit(
        tester,
        last,
        gateway,
        '/chat?open=pot:p-butler',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('thread-composer-field')),
        findsOneWidget,
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      final before = find.byType(Bubble).evaluate().length;
      expect(before, greaterThan(0));
      await tester.enterText(field, 'Typed while it loads');
      await tester.pump();

      gateway.sendError = null;
      container.read(connectionProvider.notifier).retryNow();
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(field).controller!.text,
        'Typed while it loads',
      );
      expect(
        find.byType(Bubble).evaluate().length,
        greaterThanOrEqualTo(before),
      );
      expect(find.textContaining('showing'), findsNothing);
    });
  });

  group('a conversation while connected', () {
    appTest('shows its saved page while the Gateway\'s is still being read', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      final last = await firstVisit(
        tester,
        fixture.install(),
        '/chat?open=pot:p-butler',
      );

      final hold = Completer<void>();
      final gateway = HeldRead('/api/threads/t-butler/messages', hold);
      fixture.install(gateway);
      await nextVisit(tester, last, gateway, '/chat?open=pot:p-butler');
      await tester.pump(const Duration(milliseconds: 300));
      // The connection is up, the messages are still on their way.
      expect(find.byType(Bubble), findsWidgets);
      expect(_banner('showing'), findsNothing);

      hold.complete();
      await tester.pumpAndSettle();
      expect(find.byType(Bubble), findsWidgets);
    });
  });

  group('a saved conversation and its decision cards', () {
    appTest('waits for the Gateway page before Review can be used', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      final last = await firstVisit(
        tester,
        fixture.install(),
        '/chat?open=pot:p-butler',
      );

      final hold = Completer<void>();
      final gateway = HeldRead('/api/threads/t-butler/messages', hold);
      fixture.install(gateway);
      await nextVisit(tester, last, gateway, '/chat?open=pot:p-butler');
      await tester.pump(const Duration(milliseconds: 300));

      final review = find.widgetWithText(FilledButton, 'Review');
      expect(find.text('Butler wants to use Claude Opus'), findsOneWidget);
      expect(review, findsOneWidget);
      expect(tester.widget<FilledButton>(review).onPressed, isNull);
      expect(find.text('Waiting for the latest state'), findsOneWidget);
      await tester.tap(review, warnIfMissed: false);
      await tester.pump();
      expect(find.text('Allow once'), findsNothing);

      hold.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(review).onPressed, isNotNull);
      expect(find.text('Waiting for the latest state'), findsNothing);
    });
  });

  group('a saved conversation and a budget request', () {
    appTest('keeps Approve and Deny off until the Gateway page arrives', (
      tester,
    ) async {
      final fixture = ConversationFixture();
      fixture.budget['state'] = 'pending';
      final last = await firstVisit(
        tester,
        fixture.install(),
        '/chat?open=pot:p-butler',
      );

      final hold = Completer<void>();
      final gateway = HeldRead('/api/threads/t-butler/messages', hold);
      fixture.install(gateway);
      await nextVisit(tester, last, gateway, '/chat?open=pot:p-butler');
      await tester.pump(const Duration(milliseconds: 300));

      Finder button(String label) => find.widgetWithText(FilledButton, label);
      expect(button('Approve'), findsOneWidget);
      expect(tester.widget<FilledButton>(button('Approve')).onPressed, isNull);
      expect(find.text('Waiting for the latest state'), findsWidgets);

      hold.complete();
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(button('Approve')).onPressed,
        isNotNull,
      );
    });
  });

  group('what is kept, and for whom', () {
    const first = SnapshotScope(gateway: 'https://g.test/', account: 'ana');
    const other = SnapshotScope(gateway: 'https://g.test/', account: 'bo');

    ProviderContainer container(
      MemorySnapshotBackend backend,
      SharedPreferences prefs, {
      bool web = false,
    }) {
      final c = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          persistentSnapshotBackendProvider.overrideWithValue(backend),
          isWebProvider.overrideWithValue(web),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    Future<SharedPreferences> prefs([Map<String, Object> values = const {}]) {
      SharedPreferences.setMockInitialValues(values);
      return SharedPreferences.getInstance();
    }

    test('an account switch drops the old account\'s answers', () async {
      final backend = MemorySnapshotBackend();
      final c = container(backend, await prefs());
      final store = c.read(snapshotStoreProvider);
      final identity = c.read(snapshotIdentityProvider.notifier);
      await identity.connected(first);
      await store.write(first, 'threads', {'x': 1});
      await identity.connected(other);
      await store.write(other, 'threads', {'y': 1});
      expect(await store.read(first, 'threads'), isNull);
      expect(await store.read(other, 'threads'), isNotNull);
    });

    test('signing out or unpairing drops the Gateway\'s answers and the '
        'identity', () async {
      final backend = MemorySnapshotBackend();
      final p = await prefs();
      final c = container(backend, p);
      final store = c.read(snapshotStoreProvider);
      final identity = c.read(snapshotIdentityProvider.notifier);
      await identity.connected(first);
      await store.write(first, 'threads', {'x': 1});
      expect(p.getString(snapshotIdentityKey), isNotNull);
      await identity.ended();
      expect(await store.read(first, 'threads'), isNull);
      expect(p.getString(snapshotIdentityKey), isNull);
      expect(c.read(snapshotIdentityProvider), isNull);
    });

    test('a changed Gateway drops the previous Gateway\'s answers', () async {
      final backend = MemorySnapshotBackend();
      final c = container(backend, await prefs());
      final store = c.read(snapshotStoreProvider);
      final identity = c.read(snapshotIdentityProvider.notifier);
      await identity.connected(first);
      await store.write(first, 'threads', {'x': 1});
      const elsewhere = SnapshotScope(
        gateway: 'https://elsewhere.test/',
        account: 'ana',
      );
      await identity.connected(elsewhere);
      expect(await store.read(first, 'threads'), isNull);
    });

    test('a shared computer keeps nothing: memory only, and what an earlier '
        'visit left is deleted', () async {
      final backend = MemorySnapshotBackend();
      // An earlier visit left an answer on the device.
      final earlier = SnapshotStore(backend, appVersion: appVersion);
      await earlier.write(first, 'threads', {'x': 1});
      earlier.close();
      expect(await backend.list(), isNotEmpty);

      final p = await prefs({PrefKeys.sharedComputer: true});
      final c = container(backend, p, web: true);
      expect(c.read(sharedComputerProvider), isTrue);
      final store = c.read(snapshotStoreProvider);
      await store.write(first, 'threads', {'y': 1});
      expect(await store.read(first, 'threads'), isNotNull);
      await Future<void>.delayed(Duration.zero);
      expect(await backend.list(), isEmpty);

      // The identity is not remembered either.
      await c.read(snapshotIdentityProvider.notifier).connected(first);
      expect(p.getString(snapshotIdentityKey), isNull);
    });

    test('native builds always keep, whatever the switch says', () async {
      final backend = MemorySnapshotBackend();
      final p = await prefs({PrefKeys.sharedComputer: true});
      final c = container(backend, p);
      expect(c.read(sharedComputerProvider), isFalse);
    });
  });
}
