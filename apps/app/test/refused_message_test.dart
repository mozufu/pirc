import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/second_tab_session.dart';

void main() {
  for (final (reason, shown) in [
    ('Node is offline', 'The host is offline, so the message was not sent.'),
    (
      'the workspace is read only',
      'The work refused this message: the workspace is read only',
    ),
  ]) {
    appTest('a refused message says why: $reason', (tester) async {
      final s = ControlledSession(tester);
      s.gateway.routes.insert(
        0,
        (request) => request.path.endsWith('/commands')
            ? reply(202, {
                'command': {
                  'id': (request.json! as Map)['commandId'],
                  'sessionId': 's2',
                  'status': 'rejected',
                  'error': reason,
                },
              })
            : null,
      );
      await s.open();
      await s.type('Hello');
      await s.press();

      expect(find.text(shown), findsOneWidget);
      expect(s.draft, 'Hello');
    });
  }
}
