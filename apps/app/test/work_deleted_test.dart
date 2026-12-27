import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

Future<(FixtureSession, FakeGateway)> _open(WidgetTester tester) async {
  final session = FixtureSession('joined-mid-stream.json');
  final gateway = session.install();
  await pumpApp(
    tester,
    gateway: gateway,
    location: '/work?open=${session.id}',
    width: 1300,
  );
  return (session, gateway);
}

Future<void> _expectGone(
  WidgetTester tester,
  FixtureSession session,
  FakeGateway gateway,
) async {
  expect(find.text('This work was deleted.'), findsOneWidget);
  expect(find.widgetWithText(OutlinedButton, 'Back'), findsOneWidget);
  expect(find.byKey(const Key('composer-field')), findsNothing);
  final about = '/api/sessions/${session.id}/';
  int requests() => gateway.requests
      .where((request) => request.path.startsWith(about))
      .length;
  final before = requests();
  await tester.pump(const Duration(seconds: 40));
  expect(requests(), before);
}

void main() {
  appTest('an open conversation deleted elsewhere stops and says so', (
    tester,
  ) async {
    final (session, gateway) = await _open(tester);
    gateway.socket('/api/events')!.push({
      'sessionId': session.id,
      'epoch': 1,
      'sequence': 90,
      'timestamp': 1,
      'type': 'session_deleted',
      'data': {'sessionId': session.id},
    });
    await tester.pumpAndSettle();
    await _expectGone(tester, session, gateway);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Back'));
    await tester.pumpAndSettle();
    expect(find.text('This work was deleted.'), findsNothing);
  });

  appTest('a copy still on screen finds its conversation deleted', (
    tester,
  ) async {
    final (session, gateway) = await _open(tester);
    // Deleted while the event socket was away: the next connect is refused.
    gateway.connectErrors['/api/events'] = const EventSocketRefused(
      404,
      'gone',
    );
    gateway.socket('/api/events')!.serverClose(1006);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    await _expectGone(tester, session, gateway);
  });
}
