import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/first_send.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

/// A Gateway that holds the dispatch of the first message until [release].
(FakeGateway, FakeSubmissions, Completer<void> release) _gateway() {
  final release = Completer<void>();
  final gateway = FakeGateway();
  gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
  gateway.routes.add((request) async {
    if (request.path.endsWith('/dispatch')) await release.future;
    return null;
  });
  return (gateway, FakeSubmissions(gateway), release);
}

/// A second of frames, without waiting for the progress indicator to end.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Sends "First" on a phone and goes back to the list while it is on its way.
Future<void> _sendAndLeave(WidgetTester tester, FakeGateway gateway) async {
  await pumpApp(
    tester,
    gateway: gateway,
    width: 400,
    location: '/work?open=new',
    reduceMotion: true,
  );
  await pickWorkspace(tester);
  await tester.enterText(newConversationField, 'First');
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Send'));
  await tester.pump();
  await tester.tap(find.byTooltip('Back'));
  await _frames(tester);
  expect(newConversationField, findsNothing);
}

Future<void> _openNew(WidgetTester tester) async {
  await tester.tap(find.byTooltip('New conversation'));
  await tester.pumpAndSettle();
}

String _fieldText(WidgetTester tester) =>
    tester.widget<TextField>(newConversationField).controller!.text;

Future<String?> _storedDraft() async => (await SharedPreferences.getInstance())
    .getString('${PrefKeys.draftPrefix}new');

void main() {
  appTest(
    'leaving during the send: the accepted message is no longer a draft',
    (tester) async {
      final (gateway, submissions, release) = _gateway();
      await _sendAndLeave(tester, gateway);

      release.complete();
      await tester.pumpAndSettle();
      expect(submissions.delivered, ['First']);
      expect(await _storedDraft(), isNull);

      await _openNew(tester);
      expect(_fieldText(tester), isEmpty);
      expect(find.text('Sending…'), findsNothing);
    },
  );

  appTest('while the send is undecided the page shows it as being sent', (
    tester,
  ) async {
    final (gateway, _, release) = _gateway();
    await _sendAndLeave(tester, gateway);

    await tester.tap(find.byTooltip('New conversation'));
    await _frames(tester);
    expect(find.text('Sending…'), findsOneWidget);
    expect(_fieldText(tester), 'First');
    release.complete();
    await tester.pumpAndSettle();
  });

  appTest('a restart during the send: the draft goes once it is accepted', (
    tester,
  ) async {
    final (gateway, submissions, release) = _gateway();
    await _sendAndLeave(tester, gateway);
    final prefs = await SharedPreferences.getInstance();
    final saved = Saved(
      prefs: {for (final key in prefs.getKeys()) key: prefs.get(key)!},
    );
    await disposeApp(tester);
    // The Gateway got the message; the app never read its answer.
    release.complete();
    await tester.pump();
    expect(submissions.delivered, ['First']);

    await pumpApp(
      tester,
      gateway: gateway,
      width: 400,
      location: '/work?open=new',
      reduceMotion: true,
      saved: saved,
    );
    expect(await _storedDraft(), isNull);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await _openNew(tester);
    expect(_fieldText(tester), isEmpty);
  });

  for (final (state, admission) in <(String, Map<String, Object?>)>[
    ('stopped', {'stopRequested': true, 'stopConfirmed': true}),
    ('admission_failed', {'outcome': 'not_admitted'}),
    ('admission_failed', {'commandId': 'c-1', 'retryEligible': true}),
  ]) {
    for (final action in ['Edit message', 'Discard']) {
      appTest('a $state first message $admission: $action reaches a usable '
          'composer', (tester) async {
        final gateway = FakeGateway();
        gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
        final submissions = FakeSubmissions(gateway);
        submissions.faults['dispatch'] = (s) {
          s!
            ..state = state
            ..admission = admission;
          return null;
        };
        await pumpApp(
          tester,
          gateway: gateway,
          location: '/work?open=new',
          reduceMotion: true,
        );
        await pickWorkspace(tester);
        await sendDraft(tester, 'First');
        expect(tester.widget<TextField>(newConversationField).enabled, isFalse);

        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        if (action == 'Discard') {
          await tester.tap(find.text('Discard').last);
          await tester.pumpAndSettle();
        }

        expect(submissions.deleted, ['new-1']);
        expect(tester.widget<TextField>(newConversationField).enabled, isTrue);
        expect(_fieldText(tester), action == 'Discard' ? isEmpty : 'First');
        expect(await _storedDraft(), action == 'Discard' ? isNull : 'First');
      });
    }
  }

  appTest('one retry keeps one ID until it is answered', (tester) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
    final submissions = FakeSubmissions(gateway);
    final refused = {'commandId': 'c-1', 'retryEligible': true};
    FakeSubmission refuse(FakeSubmission? s) => s!
      ..state = 'admission_failed'
      ..admission = refused;
    submissions.faults['dispatch'] = (s) {
      refuse(s);
      return null;
    };
    submissions.faults['retry'] = (_) =>
        throw const TransportException('dropped');
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/work?open=new',
      reduceMotion: true,
    );
    await pickWorkspace(tester);
    await sendDraft(tester, 'First');

    // Two taps before the page redraws.
    await tester.tap(find.text('Send again'));
    await tester.tap(find.text('Send again'));
    await tester.pumpAndSettle();
    // The answer was lost; the Gateway still has the refused attempt.
    await tester.tap(find.text('Check status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send again'));
    await tester.pumpAndSettle();

    final ids = [
      for (final request in gateway.requests)
        if (request.path.endsWith('/retry')) (request.json! as Map)['retryId'],
    ];
    expect(ids.length, greaterThan(1));
    expect(ids.toSet(), hasLength(1));
  });

  appTest('a first message refused after leaving marks its row', (
    tester,
  ) async {
    final (gateway, submissions, release) = _gateway();
    gateway.json['GET /api/sessions'] = (_) => {
      'sessions': [sessionJson('new-1', 'First')],
    };
    submissions.faults['dispatch'] = (s) {
      s!
        ..state = 'admission_failed'
        ..admission = {'outcome': 'not_admitted'};
      return null;
    };
    await _sendAndLeave(tester, gateway);
    expect(find.textContaining('Not sent'), findsNothing);

    release.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Not sent'), findsOneWidget);
  });
}
