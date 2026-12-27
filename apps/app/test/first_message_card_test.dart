import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/second_tab_session.dart';

const _pending = '/api/conversation-submissions';

/// A conversation created elsewhere whose first message was not sent.
(ControlledSession, List<String>) _session(
  WidgetTester tester, {
  required String state,
}) {
  final s = ControlledSession(tester);
  s.session.snapshot['history'] = <Object?>[];
  s.session.snapshot.remove('partialMessage');
  s.session.snapshot['queue'] = <Object?>[];
  s.session.snapshot.remove('run');
  s.session.snapshot['interactions'] = <Object?>[];
  final calls = <String>[];
  var current = state;
  Map<String, Object?> preparation() => {
    'preparation': {
      'operationId': 'op-1',
      'sessionId': 's2',
      'workspaceId': 'm3air:notes',
      'state': current,
      'accepted': true,
      'submission': {'message': 'Write the release notes'},
    },
  };
  s.gateway.routes.insert(0, (ApiRequest request) {
    final path = request.path;
    if (path == '$_pending/session/s2') {
      return current == 'admitted'
          ? apiError(404, 'not_found', 'none')
          : reply(200, preparation());
    }
    if (path.startsWith('$_pending/op-1/')) {
      calls.add(path.split('/').last);
      current = path.endsWith('/dispatch') ? 'admitted' : 'ready';
      return reply(200, preparation());
    }
    if (request.method == 'DELETE' && path == '/api/sessions/s2') {
      calls.add('delete');
      return reply(204);
    }
    return null;
  });
  return (s, calls);
}

void main() {
  for (final (state, steps) in [
    ('ready', ['dispatch']),
    ('accepted', ['materialize', 'dispatch']),
  ]) {
    appTest('a second device sends the first message again ($state)', (
      tester,
    ) async {
      final (s, calls) = _session(tester, state: state);
      await s.open();
      expect(find.text('Write the release notes'), findsOneWidget);
      expect(find.text('Not sent.'), findsOneWidget);

      await tester.tap(find.text('Send again'));
      await tester.pumpAndSettle();

      expect(calls, steps);
      expect(find.text('Write the release notes'), findsNothing);
    });
  }

  appTest('a second device discards the first message', (tester) async {
    final (s, calls) = _session(tester, state: 'ready');
    await s.open();

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard').last);
    await tester.pumpAndSettle();

    expect(calls, ['delete']);
    expect(ControlledSession.composer, findsNothing);
  });
}
