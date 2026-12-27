import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

void main() {
  appTest('a failed read after a reset is repeated until one succeeds', (
    tester,
  ) async {
    final session = FixtureSession('joined-mid-stream.json');
    final gateway = session.install();
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/work?open=${session.id}',
      width: 1300,
    );
    final path = '/api/sessions/${session.id}/snapshot';
    var failures = 2;
    gateway.json['GET $path'] = (_) =>
        failures-- > 0 ? apiError(503, 'node_error', 'busy') : session.snapshot;
    final before = gateway.sent('GET', path).length;
    gateway.socket('/api/events')!.push({
      'type': 'reset',
      'reason': 'cursor_expired_or_epoch_changed',
      'watermark': {'epoch': 1, 'sequence': 90},
    });
    await tester.pumpAndSettle();
    expect(gateway.sent('GET', path), hasLength(before + 1));
    expect(find.text('Not up to date. Trying again.'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();
    expect(gateway.sent('GET', path), hasLength(before + 2));
    expect(find.text('Not up to date. Trying again.'), findsOneWidget);

    // Backed off: the next one is later.
    await tester.pump(const Duration(milliseconds: 750));
    expect(gateway.sent('GET', path), hasLength(before + 2));
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();
    expect(gateway.sent('GET', path), hasLength(before + 3));
    expect(find.text('Not up to date. Trying again.'), findsNothing);
  });
}
