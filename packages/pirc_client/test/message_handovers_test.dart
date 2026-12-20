import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

Map<String, Object?> _message(String id, {Object? handovers}) => {
  'id': id,
  'threadId': 't1',
  'seq': 1,
  'authorKind': 'user',
  'body': 'Hello',
  'mentions': <String>[],
  'all': false,
  'createdAt': 100,
  'handovers': ?handovers,
};

Map<String, Object?> _handover({
  String id = 'handover_1',
  Map<String, Object?> extra = const {},
}) => {
  'id': id,
  'fromPotId': 'pot1',
  'toKind': 'pot',
  'toPotId': 'pot2',
  'state': 'applied',
  'appliedAt': 500,
  'items': [
    {'kind': 'work', 'ref': 'w1', 'label': 'Fix the build', 'fit': 'ok'},
    {'kind': 'work', 'ref': 'w2', 'label': 'Other repo', 'fit': 'stop'},
    {'kind': 'reminder', 'ref': 'r1', 'label': 'Check CI', 'fit': 'narrowed'},
  ],
  ...extra,
};

void main() {
  group('the handovers of a message', () {
    test('are read with who took over and what moved', () {
      final message = ThreadMessage.fromJson(
        _message('m1', handovers: [_handover()]),
      );
      final handover = message.handovers.single;
      expect(handover.id, 'handover_1');
      expect(handover.fromPotId, 'pot1');
      expect((handover.toKind, handover.toPotId), ('pot', 'pot2'));
      expect((handover.state, handover.appliedAt), ('applied', 500));
      expect(handover.items.map((item) => item.ref), ['w1', 'w2', 'r1']);
      expect(handover.items.first.isWork, isTrue);
      expect(handover.items.first.label, 'Fix the build');
      expect(handover.items[2].fit, 'narrowed');
      expect(handover.moved.map((item) => item.ref), ['w1', 'r1']);
    });

    test('are empty when the Gateway sends none', () {
      expect(ThreadMessage.fromJson(_message('m1')).handovers, isEmpty);
      expect(
        ThreadMessage.fromJson(_message('m1', handovers: null)).handovers,
        isEmpty,
      );
      expect(
        ThreadMessage.fromJson(_message('m1', handovers: 'x')).handovers,
        isEmpty,
        reason: 'a malformed list reads as none',
      );
    });

    test('keep their order and tolerate missing and unknown fields', () {
      final message = ThreadMessage.fromJson(
        _message(
          'm1',
          handovers: [
            _handover(id: 'handover_a'),
            {
              'id': 'handover_b',
              'toKind': 'user',
              'appliedAt': 600,
              'something': 'new',
            },
          ],
        ),
      );
      expect(message.handovers.map((h) => h.id), ['handover_a', 'handover_b']);
      final user = message.handovers.last;
      expect((user.toKind, user.toPotId, user.fromPotId), ('user', null, null));
      expect(user.state, 'applied');
      expect(user.items, isEmpty);
    });

    test('a page read gives each message its own', () async {
      final transport = FakeTransport(
        onSend: (_) async => reply(200, {
          'messages': [
            _message('m1', handovers: [_handover()]),
            _message('m2'),
          ],
        }),
      );
      final page = await ThreadsApi(
        ApiClient(transport),
      ).messages('t1', before: 90);
      expect(transport.requests.single.path, '/api/threads/t1/messages');
      expect(page.map((m) => m.handovers.length), [1, 0]);
    });
  });

  group('the messageHandovers capability', () {
    test('reads as a feature and is off when absent', () {
      final on = Capabilities.fromJson({
        'apiVersion': 2,
        'features': {
          'messageHandovers': {
            'supported': true,
            'enabled': true,
            'version': 1,
          },
        },
      });
      expect(on.messageHandovers.usable, isTrue);
      expect(on.messageHandovers.version, 1);
      final older = Capabilities.fromJson({'apiVersion': 2});
      expect(older.messageHandovers.usable, isFalse);
      expect(older.messageHandovers.version, isNull);
    });
  });
}
