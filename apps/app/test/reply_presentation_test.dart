import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations_en.dart';
import 'package:pirc_app/src/chat/reply_presentation.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';

ThreadReply _round(
  String id,
  ReplyPhase phase, {
  String thread = 't',
  String pot = 'p',
  List<String> posted = const [],
  String? reason,
  String? waiting,
  bool busyElsewhere = false,
  bool asking = false,
  bool checking = false,
}) => ThreadReply(
  id: id,
  threadId: thread,
  potId: pot,
  triggerMessageId: 'trigger-$id',
  phase: phase,
  version: 3,
  messageIds: posted,
  reason: reason,
  waiting: waiting,
  busyElsewhere: busyElsewhere,
  asking: asking,
  checking: checking,
);

ReplyPresentation _show(
  List<ThreadReply> rounds, {
  bool group = false,
  List<ThreadMessage> messages = const [],
}) => presentReplies(
  PotThread.fromJson(
    threadJson('t', kind: group ? 'group' : 'direct', pots: ['p']),
  ),
  messages,
  rounds,
  AppLocalizationsEn(),
  (id) => id,
);

void main() {
  test(
    'a queued wake cannot take the stop from a running or stopping reply',
    () {
      for (final phase in [
        ReplyPhase.thinking,
        ReplyPhase.replying,
        ReplyPhase.stopping,
      ]) {
        final current = _round('current', phase);
        final queued = _round('next', ReplyPhase.received);
        for (final rounds in [
          [current, queued],
          [queued, current],
        ]) {
          final view = _show(rounds);
          expect(view.current, same(current));
          if (phase == ReplyPhase.stopping) {
            expect(view.typing, isEmpty);
            expect(view.events(DateTime(2026)), isEmpty);
          } else {
            expect(
              view.events(DateTime(2026)).single.stage,
              phase == ReplyPhase.thinking
                  ? PotTypingStage.thinking
                  : PotTypingStage.replying,
            );
          }
        }
      }
    },
  );

  test(
    'the dots show from the moment the pot has the message to its answer',
    () {
      for (final group in [false, true]) {
        for (final phase in ReplyPhase.values) {
          final shows = const {
            ReplyPhase.received,
            ReplyPhase.thinking,
            ReplyPhase.replying,
          }.contains(phase);
          final view = _show([_round('r', phase)], group: group);
          expect(view.typing, hasLength(shows ? 1 : 0), reason: '$phase');
        }
        // Its question, or a text, says what it waits for.
        for (final quiet in [
          _round('r', ReplyPhase.thinking, asking: true),
          _round('r', ReplyPhase.replying, asking: true),
          _round('r', ReplyPhase.thinking, checking: true),
          _round('r', ReplyPhase.received, busyElsewhere: true),
          for (final reason in ['paused', 'budget', 'host_away'])
            _round('r', ReplyPhase.received, waiting: reason),
        ]) {
          final view = _show([quiet], group: group);
          expect(view.typing, isEmpty);
          expect(view.events(DateTime(2026)), isEmpty);
          expect(view.waiting, hasLength(quiet.asking ? 0 : 1));
        }
      }
    },
  );

  test('each message suppresses only its own dots, in either read order', () {
    final active = _round('active', ReplyPhase.replying);
    final onTheWay = _round('multiple', ReplyPhase.replying, posted: ['a']);
    final view = _show(
      [
        _round('other', ReplyPhase.replying, thread: 'elsewhere'),
        _round('left', ReplyPhase.replying, pot: 'former'),
        _round('early', ReplyPhase.replying),
        onTheWay,
        active,
      ],
      group: true,
      messages: [
        ThreadMessage.fromJson(
          messageJson(1, 'First', threadId: 't', authorId: 'p')
            ..['wakeId'] = 'early',
        ),
        // Sent before the end, as the snapshot of the open round says.
        ThreadMessage.fromJson(
          messageJson(2, 'One moment', threadId: 't', authorId: 'p')
            ..['id'] = 'a'
            ..['wakeId'] = 'multiple',
        ),
      ],
    );
    expect(view.current, isNull);
    expect(view.typing, [onTheWay, active]);
  });

  test(
    'preserves each delivery refusal, without duplicating host stop notices',
    () {
      final view = _show([
        _round('first', ReplyPhase.refused, reason: 'Paused'),
        _round('second', ReplyPhase.refused, pot: 'former', reason: 'Left'),
        _round('third', ReplyPhase.stopped),
      ], group: true);
      expect(view.notices.keys, ['trigger-first', 'trigger-second']);
      expect(view.notices['trigger-first']!.single, contains('Paused'));
      expect(view.notices['trigger-second']!.single, contains('Left'));
      expect(view.typing, isEmpty);
    },
  );
}
