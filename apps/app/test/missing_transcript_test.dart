import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

void main() {
  appTest('a missing transcript is named, and continuing is the choice', (
    tester,
  ) async {
    final session = FixtureSession('joined-mid-stream.json');
    session.snapshot['transcriptMissing'] = '/node/sessions/a/session.jsonl';
    final gateway = session.install();
    gateway.capabilities = capabilitiesJson(transcriptRecovery: true);
    final path = '/api/sessions/${session.id}/transcript';
    gateway.json['POST $path'] = (_) {
      session.snapshot.remove('transcriptMissing');
      return {'ok': true};
    };
    await pumpApp(
      tester,
      gateway: gateway,
      width: 420,
      height: 900,
      location: '/work?open=${session.id}',
    );

    final notice = find.textContaining('/node/sessions/a/session.jsonl');
    expect(notice, findsOneWidget);
    expect(gateway.sent('POST', path), isEmpty);

    await tester.tap(find.text('Continue without the history'));
    await tester.pumpAndSettle();
    expect(gateway.sent('POST', path), hasLength(1));
    expect(notice, findsNothing);
  });

  appTest('a Gateway without the request still names the missing transcript', (
    tester,
  ) async {
    final session = FixtureSession('joined-mid-stream.json');
    session.snapshot['transcriptMissing'] = '/node/sessions/a/session.jsonl';
    await pumpApp(
      tester,
      gateway: session.install(),
      width: 420,
      height: 900,
      location: '/work?open=${session.id}',
    );

    expect(
      find.textContaining('/node/sessions/a/session.jsonl'),
      findsOneWidget,
    );
    expect(find.text('Continue without the history'), findsNothing);
  });
}
