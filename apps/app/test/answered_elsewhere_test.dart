import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/second_tab_session.dart';

const _id = 'schedule-proposal:p1';

Map<String, Object?> _card({String status = 'pending', bool? confirmed}) => {
  'id': _id,
  'sessionId': 's2',
  'runnerEpoch': 0,
  'kind': 'confirm',
  'status': status,
  if (status == 'answered') ...{
    'answeredBy': 'other-phone',
    'resolvedAt': 1,
    'confirmed': confirmed,
  },
  'request': {
    'method': 'confirm',
    'title': 'Schedule this task?',
    'confirmLabel': 'Approve',
    'cancelLabel': 'Reject',
  },
};

ControlledSession _session(WidgetTester tester) {
  final s = ControlledSession(tester);
  s.session.snapshot.remove('run');
  s.session.snapshot.remove('partialMessage');
  s.session.snapshot['queue'] = <Object?>[];
  s.session.snapshot['interactions'] = [_card()];
  return s;
}

void main() {
  appTest('another device answers first: the card says how and where', (
    tester,
  ) async {
    final s = _session(tester);
    await s.open();
    expect(find.text('Approve'), findsOneWidget);

    s.push('interaction_answered', {
      'interactionId': _id,
      'interactionEpoch': 0,
      'status': 'answered',
      'answeredBy': 'other-phone',
      'resolvedAt': s.now,
      'confirmed': true,
    });
    await tester.pumpAndSettle();

    expect(find.text('Approve'), findsNothing);
    expect(find.textContaining('Approved on'), findsOneWidget);
  });

  appTest('pressed here after it was answered: the card says so', (
    tester,
  ) async {
    final s = _session(tester);
    await s.open();
    // The event has not arrived: the answer is refused.
    s.gateway.routes.insert(0, (ApiRequest request) {
      if (!request.path.endsWith('/answer')) return null;
      s.session.snapshot['interactions'] = [
        _card(status: 'answered', confirmed: false),
      ];
      return apiError(409, 'stale_interaction', 'answered already');
    });

    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Declined on'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
  });
}
