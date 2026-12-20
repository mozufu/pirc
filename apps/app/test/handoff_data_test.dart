import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/handoff_data.dart';
import 'package:pirc_client/pirc_client.dart';

ThreadMessage _message({
  String id = 'm1',
  String threadId = 't1',
  List<MessageHandover> handovers = const [],
}) => ThreadMessage(
  id: id,
  threadId: threadId,
  seq: 1,
  authorKind: 'pot',
  authorId: 'p1',
  body: 'Body',
  handovers: handovers,
);

MessageHandover _handover({
  String id = 'h1',
  String? fromPotId = 'p1',
  String toKind = 'pot',
  String? toPotId = 'p2',
  String state = 'applied',
  int appliedAt = 100,
  List<MessageHandoverItem> items = const [
    MessageHandoverItem(
      kind: 'work',
      ref: 'w1',
      label: 'Rerun tests',
      fit: 'ok',
    ),
  ],
}) => MessageHandover(
  id: id,
  fromPotId: fromPotId,
  toKind: toKind,
  toPotId: toPotId,
  state: state,
  appliedAt: appliedAt,
  items: items,
);

Capabilities _capabilities(Map<String, Object?>? feature) =>
    Capabilities.fromJson({
      'apiVersion': 2,
      'features': {'messageHandovers': ?feature},
    });

void main() {
  group('the messageHandovers capability gate', () {
    test('needs a usable version 1 or later', () {
      expect(messageHandoversSupported(null), isFalse);
      expect(messageHandoversSupported(_capabilities(null)), isFalse);
      expect(
        messageHandoversSupported(
          _capabilities({'supported': false, 'enabled': true, 'version': 1}),
        ),
        isFalse,
      );
      expect(
        messageHandoversSupported(
          _capabilities({'supported': true, 'enabled': false, 'version': 1}),
        ),
        isFalse,
      );
      expect(
        messageHandoversSupported(
          _capabilities({'supported': true, 'enabled': true, 'version': 0}),
        ),
        isFalse,
      );
      expect(
        messageHandoversSupported(
          _capabilities({'supported': true, 'enabled': true, 'version': '1'}),
        ),
        isFalse,
        reason: 'a malformed version counts as absent',
      );
      expect(
        messageHandoversSupported(
          _capabilities({'supported': true, 'enabled': true}),
        ),
        isFalse,
      );
      expect(
        messageHandoversSupported(
          _capabilities({'supported': true, 'enabled': true, 'version': 1}),
        ),
        isTrue,
      );
      expect(
        messageHandoversSupported(
          _capabilities({'supported': true, 'enabled': true, 'version': 2}),
        ),
        isTrue,
      );
    });
  });

  group('handoff labels from one message', () {
    test(
      'come only from that message, skipping stopped and malformed items',
      () {
        final message = _message(
          id: 'm2',
          threadId: 't-mobile',
          handovers: [
            _handover(
              items: const [
                MessageHandoverItem(
                  kind: 'work',
                  ref: 'w1',
                  label: 'Rerun tests',
                  fit: 'ok',
                ),
                MessageHandoverItem(
                  kind: 'work',
                  ref: 'w1',
                  label: 'Rerun tests',
                  fit: 'ok',
                ),
                MessageHandoverItem(
                  kind: 'work',
                  ref: 'w-stop',
                  label: 'Did not move',
                  fit: 'stop',
                ),
                MessageHandoverItem(kind: '', ref: 'r0', label: 'No kind'),
                MessageHandoverItem(kind: 'reminder', ref: '', label: 'No ref'),
                MessageHandoverItem(
                  kind: 'reminder',
                  ref: 'r1',
                  label: 'Follow up',
                  fit: 'narrowed',
                ),
              ],
            ),
            _handover(id: 'proposed', state: 'proposed'),
            _handover(id: 'rejected', state: 'rejected'),
          ],
        );
        final labels = handoffLabelsForMessage(message);
        expect(
          [for (final label in labels) label.key],
          ['h1:work:w1', 'h1:reminder:r1'],
        );
        final first = labels.first;
        expect(first.handoverId, 'h1');
        expect(first.threadId, 't-mobile');
        expect(first.messageId, 'm2');
        expect(first.fromPotId, 'p1');
        expect(first.toKind, 'pot');
        expect(first.toPotId, 'p2');
        expect(first.appliedAt, 100);
        expect(first.kind, 'work');
        expect(first.ref, 'w1');
        expect(first.title, 'Rerun tests');
        expect(first.isWork, isTrue);
        expect(first.toPot, isTrue);
        expect(first.receiverDeleted, isFalse);
        expect(labels[1].isWork, isFalse);
      },
    );

    test('a disabled capability reports no labels', () {
      final message = _message(handovers: [_handover()]);
      expect(handoffLabelsForMessage(message, enabled: false), isEmpty);
      expect(handoffLabelsForMessage(_message()), isEmpty);
    });

    test('ordered by appliedAt while preserving item order and ties', () {
      final labels = handoffLabelsForMessage(
        _message(
          handovers: [
            _handover(
              id: 'later',
              appliedAt: 300,
              items: const [
                MessageHandoverItem(kind: 'work', ref: 'w3', label: 'Third'),
              ],
            ),
            _handover(
              id: 'early',
              appliedAt: 100,
              items: const [
                MessageHandoverItem(kind: 'work', ref: 'w1', label: 'First'),
                MessageHandoverItem(kind: 'reminder', ref: 'r1', label: 'Two'),
              ],
            ),
            _handover(
              id: 'same-time-b',
              appliedAt: 200,
              items: const [
                MessageHandoverItem(kind: 'work', ref: 'w2b', label: 'B'),
              ],
            ),
            _handover(
              id: 'same-time-a',
              appliedAt: 200,
              items: const [
                MessageHandoverItem(kind: 'work', ref: 'w2a', label: 'A'),
              ],
            ),
          ],
        ),
      );
      expect(
        [for (final label in labels) label.key],
        [
          'early:work:w1',
          'early:reminder:r1',
          'same-time-b:work:w2b',
          'same-time-a:work:w2a',
          'later:work:w3',
        ],
      );
    });

    test('the same kind and ref from two handovers stays two labels', () {
      final labels = handoffLabelsForMessage(
        _message(
          handovers: [
            _handover(id: 'a', appliedAt: 100),
            _handover(id: 'b', appliedAt: 200),
          ],
        ),
      );
      expect(
        [for (final label in labels) label.key],
        ['a:work:w1', 'b:work:w1'],
      );
    });

    test('a user receiver keeps its kind and a deleted pot has no id', () {
      final user = handoffLabelsForMessage(
        _message(handovers: [_handover(toKind: 'user', toPotId: null)]),
      ).single;
      expect((user.toKind, user.toPotId), ('user', null));
      expect(user.toPot, isFalse);
      expect(user.receiverDeleted, isFalse);

      final deleted = handoffLabelsForMessage(
        _message(handovers: [_handover(toPotId: null)]),
      ).single;
      expect((deleted.toKind, deleted.toPotId), ('pot', null));
      expect(deleted.toPot, isFalse);
      expect(deleted.receiverDeleted, isTrue);

      final senderDeleted = handoffLabelsForMessage(
        _message(handovers: [_handover(fromPotId: null)]),
      ).single;
      expect(senderDeleted.fromPotId, isNull);
      expect(senderDeleted.toPot, isTrue);
    });
  });
}
