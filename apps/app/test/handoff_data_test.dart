import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/handoff_data.dart';
import 'package:pirc_app/src/chat/handoff_index.dart';
import 'package:pirc_client/pirc_client.dart';

Handover _handover({
  String id = 'h1',
  String state = 'applied',
  String? threadId = 't1',
  String? messageId = 'm1',
  int revision = 1,
  int createdAt = 100,
  List<(String kind, String ref, String label, String fit)> items = const [
    ('work', 'w1', 'Rerun tests', 'ok'),
  ],
}) => Handover(
  id: id,
  to: const HandoverTo.pot('p2'),
  fromPotId: 'p1',
  state: state,
  revision: revision,
  createdAt: createdAt,
  appliedAt: state == 'applied' ? createdAt + 1 : null,
  threadId: threadId,
  messageId: messageId,
  items: [
    for (final (kind, ref, label, fit) in items)
      HandoverEntry(
        item: HeldItem(kind: kind, ref: ref, label: label),
        fit: fit,
      ),
  ],
);

void main() {
  group('handoff label association', () {
    test(
      'supplemental card IDs skip listed and duplicate IDs and stay capped',
      () {
        expect(supplementalHandoverIds(['a', 'b', 'a', 'c'], {'b'}), [
          'a',
          'c',
        ]);
        final many = [for (var i = 0; i < 30; i++) 'h$i'];
        expect(supplementalHandoverIds(many, {'h29'}), [
          for (var i = 9; i < 29; i++) 'h$i',
        ]);
        expect(supplementalHandoverIds(const [], const {}), isEmpty);
      },
    );

    test('only applied handovers with the exact source thread and message', () {
      final labels = handoffLabelsForThread([
        _handover(id: 'ok'),
        _handover(id: 'proposed', state: 'proposed', messageId: 'm2'),
        _handover(id: 'rejected', state: 'rejected', messageId: 'm3'),
        _handover(id: 'other-thread', threadId: 't2'),
        _handover(id: 'no-thread', threadId: null),
        _handover(id: 'no-message', messageId: null),
        _handover(id: 'empty-message', messageId: ''),
      ], threadId: 't1');
      expect([for (final label in labels) label.handoverId], ['ok']);
      expect(labels.single.messageId, 'm1');
      expect(labels.single.threadId, 't1');
      expect(labels.single.kind, 'work');
      expect(labels.single.ref, 'w1');
      expect(labels.single.title, 'Rerun tests');
      expect(labels.single.isWork, isTrue);
      expect(labels.single.toPot, isTrue);
      expect(labels.single.key, 'ok:work:w1');
    });

    test('missing or mismatched source never guesses another message', () {
      expect(
        handoffLabelsForThread([
          _handover(id: 'no-source', messageId: null),
          _handover(id: 'other-thread', threadId: 't2'),
        ], threadId: 't1'),
        isEmpty,
      );
      expect(handoffLabelsForThread([_handover()], threadId: ''), isEmpty);
      final grouped = handoffLabelsByMessage([
        _handover(id: 'no-source', messageId: null),
        _handover(id: 'ok'),
      ], threadId: 't1');
      expect(grouped.keys, ['m1']);
    });

    test('merge by handoff ID keeps the latest revision once', () {
      final older = _handover(
        revision: 1,
        items: const [
          ('work', 'w-old', 'Old work', 'ok'),
          ('work', 'w2', 'Second work', 'ok'),
        ],
      );
      final newer = _handover(
        revision: 2,
        items: const [
          ('work', 'w1', 'Rerun tests', 'ok'),
          ('work', 'w1', 'Rerun tests', 'ok'),
          ('work', 'stopped', 'Did not move', 'stop'),
          ('reminder', 'r1', 'Follow up', 'narrowed'),
        ],
      );
      final labels = handoffLabelsForThread([
        newer,
        older,
        newer,
      ], threadId: 't1');
      expect(
        [for (final label in labels) label.key],
        ['h1:work:w1', 'h1:reminder:r1'],
      );
      expect(
        [for (final label in labels) label.title],
        ['Rerun tests', 'Follow up'],
      );
      expect([for (final label in labels) label.revision], [2, 2]);
      expect(labels[1].isWork, isFalse);
    });

    test('dedupes the latest revision before state, thread or source '
        'filtering', () {
      final old = _handover(
        id: 'h1',
        revision: 1,
        messageId: 'm-old',
        state: 'applied',
      );
      for (final (reason, newer) in [
        ('rejected', _handover(id: 'h1', revision: 2, state: 'rejected')),
        ('thread changed', _handover(id: 'h1', revision: 2, threadId: 't2')),
        (
          'no source message',
          _handover(id: 'h1', revision: 2, messageId: null),
        ),
      ]) {
        expect(
          handoffLabelsForThread([old, newer], threadId: 't1'),
          isEmpty,
          reason: reason,
        );
        expect(
          handoffLabelsForThread([newer, old], threadId: 't1'),
          isEmpty,
          reason: '$reason (late older record)',
        );
      }
      final resourced = _handover(
        id: 'h1',
        revision: 2,
        messageId: 'm-new',
        state: 'applied',
      );
      expect(
        handoffLabelsForThread([
          old,
          resourced,
        ], threadId: 't1').single.messageId,
        'm-new',
      );
      expect(
        handoffLabelsForThread([
          _handover(id: 'h1', revision: 3, state: 'rejected'),
          old,
        ], threadId: 't1'),
        isEmpty,
      );
    });

    test('multiple handovers on one message keep a stable order', () {
      final labels = handoffLabelsForThread([
        _handover(id: 'b', createdAt: 200, messageId: 'm1'),
        _handover(
          id: 'a',
          createdAt: 100,
          messageId: 'm1',
          items: const [('work', 'w2', 'Second work', 'ok')],
        ),
      ], threadId: 't1');
      final grouped = handoffLabelsByMessage([
        _handover(id: 'b', createdAt: 200, messageId: 'm1'),
        _handover(
          id: 'a',
          createdAt: 100,
          messageId: 'm1',
          items: const [('work', 'w2', 'Second work', 'ok')],
        ),
      ], threadId: 't1');
      expect(
        [for (final label in grouped['m1']!) label.handoverId],
        ['a', 'b'],
      );
      expect([for (final label in labels) label.handoverId], ['a', 'b']);
    });
  });
}
