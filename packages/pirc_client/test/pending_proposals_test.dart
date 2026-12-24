import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  test('reads the waiting confirmations of every chat', () async {
    final transport = FakeTransport(
      onSend: (_) async => reply(200, {
        'proposals': [
          {
            'sessionId': 's1',
            'sessionName': 'Plan the week',
            'interactionId': 'calendar:cp_1:1',
            'epoch': '0',
            'kind': 'calendar',
            'title': 'Create this event?',
            'createdAt': 5,
            'expiresAt': 9,
          },
          {
            'sessionId': 's2',
            'interactionId': 'memory:p1:0',
            'epoch': '0',
            'expiresAt': null,
          },
        ],
      }),
    );
    final [calendar, memory] = await DecisionsApi(
      ApiClient(transport),
    ).pendingProposals();
    expect(transport.requests.single.method, 'GET');
    expect(transport.requests.single.path, '/api/pending-proposals');
    expect(
      (
        calendar.sessionId,
        calendar.sessionName,
        calendar.interactionId,
        calendar.epoch,
        calendar.kind,
        calendar.title,
        calendar.createdAt,
        calendar.expiresAt,
      ),
      (
        's1',
        'Plan the week',
        'calendar:cp_1:1',
        '0',
        'calendar',
        'Create this event?',
        5,
        9,
      ),
    );
    expect(memory.expiresAt, isNull);
  });

  test('the route is asked for only where the Gateway announces it', () {
    Capabilities of(Object? feature) => Capabilities.fromJson({
      'apiVersion': 2,
      'features': {'pendingProposals': ?feature},
    });
    expect(
      of({
        'supported': true,
        'enabled': true,
        'version': 1,
      }).listsPendingProposals,
      isTrue,
    );
    expect(of(null).listsPendingProposals, isFalse);
    expect(
      of({'supported': true, 'enabled': true}).listsPendingProposals,
      isFalse,
    );

    final listed = Capabilities.fromJson({
      'apiVersion': 2,
      'hintKinds': ['sessions', 'proposals'],
    });
    expect(listed.hintKindsFor({'sessions', 'proposals'}), {
      'sessions',
      'proposals',
    });
    // A Gateway that lists no kinds is not asked: it closes on unknown ones.
    final older = Capabilities.fromJson({'apiVersion': 2});
    expect(older.hintKindsFor({'sessions', 'proposals'}), {'sessions'});
  });
}
