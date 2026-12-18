import 'package:flutter_test/flutter_test.dart';

import 'package:pirc_ui/src/components/pot_state.dart';
import 'package:pirc_ui/src/pot_geometry.g.dart';
import 'package:pirc_ui/src/tokens.g.dart';

final _t0 = DateTime.utc(2026, 12, 18, 12);

DateTime _at(int milliseconds) => _t0.add(Duration(milliseconds: milliseconds));

PotStateInput _input({
  PotSurface surface = PotSurface.list,
  PotMode mode = PotMode.creature,
  String potId = 'pot-a',
  DateTime? now,
  String? threadId,
  String? workId,
  String? handoffId,
  String? replyId,
  String? groupSpeakerPotId,
  PotStatusFacts status = const PotStatusFacts(),
  List<PotEvent> events = const [],
  bool connected = true,
  bool? proactiveExpressions,
  DateTime? proactiveExpressionsEnabledAt,
  Set<String> playedExpressionEventIds = const {},
}) => PotStateInput(
  potId: potId,
  surface: surface,
  mode: mode,
  now: now ?? _t0,
  threadId: threadId,
  workId: workId,
  handoffId: handoffId,
  replyId: replyId,
  groupSpeakerPotId: groupSpeakerPotId,
  status: status,
  events: events,
  connected: connected,
  proactiveExpressions: proactiveExpressions,
  proactiveExpressionsEnabledAt: proactiveExpressionsEnabledAt,
  playedExpressionEventIds: playedExpressionEventIds,
);

PotPresentation _resolve({
  PotSurface surface = PotSurface.list,
  PotMode mode = PotMode.creature,
  String potId = 'pot-a',
  DateTime? now,
  String? threadId,
  String? workId,
  String? handoffId,
  String? replyId,
  String? groupSpeakerPotId,
  PotStatusFacts status = const PotStatusFacts(),
  List<PotEvent> events = const [],
  bool connected = true,
  bool? proactiveExpressions,
  DateTime? proactiveExpressionsEnabledAt,
  Set<String> playedExpressionEventIds = const {},
}) => _input(
  surface: surface,
  mode: mode,
  potId: potId,
  now: now,
  threadId: threadId,
  workId: workId,
  handoffId: handoffId,
  replyId: replyId,
  groupSpeakerPotId: groupSpeakerPotId,
  status: status,
  events: events,
  connected: connected,
  proactiveExpressions: proactiveExpressions,
  proactiveExpressionsEnabledAt: proactiveExpressionsEnabledAt,
  playedExpressionEventIds: playedExpressionEventIds,
).resolve();

PotTypingEvent _typing({
  String id = 'typing-1',
  String potId = 'pot-a',
  String threadId = 'thread-1',
  String replyId = 'reply-1',
  PotTypingStage stage = PotTypingStage.replying,
  int version = 1,
  DateTime? at,
  DateTime? expiresAt,
  String? triggerMessageId,
}) => PotTypingEvent(
  eventId: id,
  at: at ?? _t0,
  potId: potId,
  threadId: threadId,
  replyId: replyId,
  stage: stage,
  version: version,
  expiresAt: expiresAt,
  triggerMessageId: triggerMessageId,
);

PotWaitingEvent _waiting({
  String id = 'waiting-1',
  String potId = 'pot-a',
  String? threadId,
  String? workId,
  String? handoffId,
  bool waiting = true,
  int version = 1,
  DateTime? at,
  DateTime? expiresAt,
}) => PotWaitingEvent(
  eventId: id,
  at: at ?? _t0,
  potId: potId,
  threadId: threadId,
  workId: workId,
  handoffId: handoffId,
  waiting: waiting,
  version: version,
  expiresAt: expiresAt,
);

PotWorkEvent _work({
  String id = 'work-event-1',
  String potId = 'pot-a',
  String? threadId,
  String workId = 'work-1',
  PotWorkState state = PotWorkState.running,
  int version = 1,
  DateTime? at,
  DateTime? expiresAt,
}) => PotWorkEvent(
  eventId: id,
  at: at ?? _t0,
  potId: potId,
  threadId: threadId,
  workId: workId,
  state: state,
  version: version,
  expiresAt: expiresAt,
);

PotHandoffEvent _handoff({
  String id = 'handoff-event-1',
  String handoffId = 'handoff-1',
  String sourceThreadId = 'thread-1',
  String sourceMessageId = 'message-1',
  String fromPotId = 'pot-a',
  String toPotId = 'pot-b',
  String workId = 'work-1',
  PotHandoffStatus status = PotHandoffStatus.confirmed,
  int version = 1,
  DateTime? at,
  DateTime? expiresAt,
}) => PotHandoffEvent(
  eventId: id,
  at: at ?? _t0,
  handoffId: handoffId,
  sourceThreadId: sourceThreadId,
  sourceMessageId: sourceMessageId,
  fromPotId: fromPotId,
  toPotId: toPotId,
  workId: workId,
  status: status,
  version: version,
  expiresAt: expiresAt,
);

PotExpressionEvent _expression({
  String id = 'expression-1',
  String potId = 'pot-a',
  String? threadId = 'thread-1',
  String? replyId,
  String expression = 'question',
  PotExpressionTrigger trigger = PotExpressionTrigger.asksYou,
  bool backfill = false,
  DateTime? at,
  DateTime? expiresAt,
}) => PotExpressionEvent(
  eventId: id,
  at: at ?? _t0,
  potId: potId,
  expression: expression,
  trigger: trigger,
  threadId: threadId,
  replyId: replyId,
  backfill: backfill,
  expiresAt: expiresAt,
);

void main() {
  group('public surface and generated ids', () {
    test('enums match generated mood and badge ids', () {
      expect(
        PotMood.values.map((mood) => mood.name).toList(),
        PircPotGeometry.moodToEyes.keys.toList(),
      );
      expect(
        PotBadge.values.map((badge) => badge.name).toList(),
        PircPotGeometry.badgePriority,
      );
      expect(PotSurface.values.map((surface) => surface.name).toList(), const [
        'list',
        'profile',
        'dm',
        'group',
        'history',
        'work',
        'handoff',
      ]);
      expect(PotMode.values.map((mode) => mode.name).toList(), const [
        'creature',
        'solid',
        'image',
      ]);
    });

    test('presentation defaults and equality are const and immutable', () {
      const presentation = PotPresentation();
      expect(presentation.mood, PotMood.idle);
      expect(presentation.badge, isNull);
      expect(presentation.expression, isNull);
      expect(presentation.animate, isTrue);
      expect(const PotPresentation(), presentation);
      expect(
        presentation.hashCode,
        const PotPresentation(mood: PotMood.idle, animate: true).hashCode,
      );
      expect(
        const PotPresentation(mood: PotMood.working, badge: PotBadge.working),
        isNot(presentation),
      );
      expect(
        const PotPresentation(
          mood: PotMood.idle,
          animate: false,
        ).copyWith(animate: true),
        presentation,
      );
      expect(
        const PotPresentation(
          badge: PotBadge.waiting,
          expression: 'question',
        ).copyWith(clearBadge: true, clearExpression: true),
        presentation,
      );
    });
  });

  group('settled status and list/profile priority', () {
    test('cannot work and quota override paused and live behavior', () {
      final events = [_waiting(), _typing(), _work()];
      final unavailable = _resolve(
        status: const PotStatusFacts(
          paused: true,
          unavailable: true,
          quotaExhausted: true,
        ),
        events: events,
      );
      expect(unavailable.mood, PotMood.off);
      expect(unavailable.animate, isFalse);

      final quota = _resolve(
        mode: PotMode.solid,
        status: const PotStatusFacts(paused: true, quotaExhausted: true),
        events: events,
      );
      expect(quota.mood, PotMood.off);
      expect(quota.badge, PotBadge.quota);

      final paused = _resolve(
        status: const PotStatusFacts(paused: true),
        events: events,
      );
      expect(paused.mood, PotMood.paused);
      expect(paused.animate, isFalse);
    });

    test('list and profile use whole-pot priority', () {
      final waiting = _waiting();
      final replying = _typing(id: 'replying', replyId: 'reply-r');
      final thinking = _typing(
        id: 'thinking',
        replyId: 'reply-t',
        stage: PotTypingStage.thinking,
      );
      final received = _typing(
        id: 'received',
        replyId: 'reply-x',
        stage: PotTypingStage.received,
      );
      final running = _work(id: 'work-running', workId: 'work-a');
      final done = _work(
        id: 'work-done',
        workId: 'work-b',
        state: PotWorkState.completed,
      );

      var events = <PotEvent>[
        waiting,
        replying,
        thinking,
        received,
        running,
        done,
      ];
      expect(
        _resolve(surface: PotSurface.list, events: events).mood,
        PotMood.waiting,
      );
      expect(
        _resolve(surface: PotSurface.profile, events: events).mood,
        PotMood.waiting,
      );

      events = [replying, thinking, received, running, done];
      expect(
        _resolve(surface: PotSurface.list, events: events).mood,
        PotMood.replying,
      );

      events = [thinking, received, running, done];
      expect(
        _resolve(surface: PotSurface.list, events: events).mood,
        PotMood.thinking,
      );

      events = [received, running, done];
      expect(
        _resolve(surface: PotSurface.list, events: events).mood,
        PotMood.received,
      );

      events = [running, done];
      expect(
        _resolve(surface: PotSurface.list, events: events).mood,
        PotMood.working,
      );

      events = [done];
      expect(
        _resolve(surface: PotSurface.list, events: events).mood,
        PotMood.done,
      );

      events = [];
      expect(
        _resolve(surface: PotSurface.list, events: events).mood,
        PotMood.idle,
      );

      // Whole-pot working status is a list/profile fact.
      expect(
        _resolve(
          surface: PotSurface.list,
          status: const PotStatusFacts(working: true),
        ).mood,
        PotMood.working,
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          status: const PotStatusFacts(working: true),
        ).mood,
        PotMood.idle,
      );
    });

    test(
      'list is quiet: expressions stay off and received only permits one-shot',
      () {
        final expression = _expression(
          expression: 'question',
          trigger: PotExpressionTrigger.asksYou,
        );
        expect(
          _resolve(surface: PotSurface.list, events: [expression]).expression,
          isNull,
        );
        expect(
          _resolve(
            surface: PotSurface.profile,
            events: [expression],
          ).expression,
          'question',
        );
        expect(_resolve(surface: PotSurface.list).animate, isTrue);
        expect(
          _resolve(
            surface: PotSurface.list,
            status: const PotStatusFacts(working: true),
          ).animate,
          isTrue,
        );
        expect(
          _resolve(surface: PotSurface.list, events: [_waiting()]).animate,
          isFalse,
        );
        expect(
          _resolve(surface: PotSurface.list, events: [_typing()]).animate,
          isFalse,
        );
        expect(
          _resolve(
            surface: PotSurface.list,
            events: [_typing(stage: PotTypingStage.thinking)],
          ).animate,
          isFalse,
        );
        // List received stays quiet: no expression or general hop. The
        // painter owns the shape allowlist for the one-shot reaction.
        final received = _resolve(
          surface: PotSurface.list,
          events: [_typing(stage: PotTypingStage.received)],
        );
        expect(received.mood, PotMood.received);
        expect(received.animate, isTrue);
        expect(received.expression, isNull);
        expect(
          _resolve(
            surface: PotSurface.list,
            events: [_work(state: PotWorkState.completed)],
          ).animate,
          isFalse,
        );
      },
    );
  });

  group('surface scope and linked ids', () {
    test('dm header ignores another thread and global facts still apply', () {
      final otherThread = [
        _waiting(threadId: 'other'),
        _typing(threadId: 'other'),
        _work(threadId: 'other'),
        _expression(
          threadId: 'other',
          expression: 'question',
          trigger: PotExpressionTrigger.asksYou,
        ),
      ];
      final other = _resolve(
        surface: PotSurface.dm,
        threadId: 'thread-1',
        events: otherThread,
      );
      expect(other.mood, PotMood.idle);
      expect(other.expression, isNull);

      final ownWaiting = _resolve(
        surface: PotSurface.dm,
        threadId: 'thread-1',
        events: [
          _waiting(threadId: 'other'),
          _waiting(id: 'own', threadId: 'thread-1'),
        ],
      );
      expect(ownWaiting.mood, PotMood.waiting);

      final ownThinking = _resolve(
        surface: PotSurface.dm,
        threadId: 'thread-1',
        events: [
          _typing(threadId: 'other'),
          _typing(
            id: 'own',
            threadId: 'thread-1',
            stage: PotTypingStage.thinking,
          ),
        ],
      );
      expect(ownThinking.mood, PotMood.thinking);

      final ownWork = _resolve(
        surface: PotSurface.dm,
        threadId: 'thread-1',
        events: [
          _work(id: 'other-work', threadId: 'other'),
          _work(id: 'own-work', threadId: 'thread-1'),
        ],
      );
      expect(ownWork.mood, PotMood.working);

      final overridden = _resolve(
        surface: PotSurface.dm,
        threadId: 'thread-1',
        status: const PotStatusFacts(paused: true),
        events: [_typing(threadId: 'thread-1')],
      );
      expect(overridden.mood, PotMood.paused);
    });

    test('dm related work follows a confirmed handoff in that thread', () {
      final handoff = _handoff(
        handoffId: 'handoff-1',
        sourceThreadId: 'thread-1',
        toPotId: 'pot-a',
        workId: 'work-linked',
      );
      // The work fact carries another thread id; the confirmed handoff links it.
      final work = _work(
        id: 'work-event-linked',
        threadId: 'thread-other',
        workId: 'work-linked',
      );
      final resolved = _resolve(
        surface: PotSurface.dm,
        threadId: 'thread-1',
        events: [handoff, work],
      );
      expect(resolved.mood, PotMood.working);

      final received = _resolve(
        surface: PotSurface.dm,
        threadId: 'thread-1',
        events: [handoff],
      );
      expect(received.mood, PotMood.received);

      final wrongPot = _resolve(
        surface: PotSurface.dm,
        potId: 'pot-c',
        threadId: 'thread-1',
        events: [handoff],
      );
      expect(wrongPot.mood, PotMood.idle);
    });

    test('group resolves per pot and animates only the live speaker', () {
      final replyingA = _typing(
        id: 'typing-a',
        potId: 'pot-a',
        threadId: 'group-1',
      );
      final replyingB = _typing(
        id: 'typing-b',
        potId: 'pot-b',
        threadId: 'group-1',
      );
      final events = [replyingA, replyingB];

      final a = _resolve(
        surface: PotSurface.group,
        potId: 'pot-a',
        threadId: 'group-1',
        events: events,
      );
      expect(a.mood, PotMood.replying);
      expect(a.animate, isTrue);

      final idleB = _resolve(
        surface: PotSurface.group,
        potId: 'pot-b',
        threadId: 'group-1',
        events: [replyingA],
      );
      expect(idleB.mood, PotMood.idle);
      expect(idleB.animate, isFalse);

      final nonSpeaker = _resolve(
        surface: PotSurface.group,
        potId: 'pot-b',
        threadId: 'group-1',
        groupSpeakerPotId: 'pot-a',
        events: events,
      );
      expect(nonSpeaker.mood, PotMood.replying);
      expect(nonSpeaker.animate, isFalse);

      final speaker = _resolve(
        surface: PotSurface.group,
        potId: 'pot-a',
        threadId: 'group-1',
        groupSpeakerPotId: 'pot-a',
        events: events,
      );
      expect(speaker.mood, PotMood.replying);
      expect(speaker.animate, isTrue);

      // Working or waiting alone is not taking part in a reply or handoff.
      final workingOnly = _resolve(
        surface: PotSurface.group,
        potId: 'pot-a',
        threadId: 'group-1',
        events: [_work(potId: 'pot-a', threadId: 'group-1')],
      );
      expect(workingOnly.mood, PotMood.working);
      expect(workingOnly.animate, isFalse);
      final waitingOnly = _resolve(
        surface: PotSurface.group,
        potId: 'pot-a',
        threadId: 'group-1',
        events: [_waiting(potId: 'pot-a', threadId: 'group-1')],
      );
      expect(waitingOnly.mood, PotMood.waiting);
      expect(waitingOnly.animate, isFalse);

      final nonSpeakerExpression = _resolve(
        surface: PotSurface.group,
        potId: 'pot-b',
        threadId: 'group-1',
        groupSpeakerPotId: 'pot-a',
        events: [
          _expression(
            id: 'expr-b',
            potId: 'pot-b',
            threadId: 'group-1',
            expression: 'question',
            trigger: PotExpressionTrigger.asksYou,
          ),
        ],
      );
      expect(nonSpeakerExpression.expression, isNull);
    });

    test('group handoff receiver joins only through the same thread', () {
      final handoff = _handoff(
        handoffId: 'handoff-1',
        sourceThreadId: 'group-1',
        fromPotId: 'pot-a',
        toPotId: 'pot-b',
        workId: 'work-1',
      );
      final received = _resolve(
        surface: PotSurface.group,
        potId: 'pot-b',
        threadId: 'group-1',
        events: [handoff],
      );
      expect(received.mood, PotMood.received);
      expect(received.animate, isTrue);

      final working = _resolve(
        surface: PotSurface.group,
        potId: 'pot-b',
        threadId: 'group-1',
        events: [
          handoff,
          _work(potId: 'pot-b', workId: 'work-1'),
        ],
      );
      expect(working.mood, PotMood.working);
      expect(working.animate, isTrue);

      final otherThread = _resolve(
        surface: PotSurface.group,
        potId: 'pot-b',
        threadId: 'group-2',
        events: [handoff],
      );
      expect(otherThread.mood, PotMood.idle);
      expect(otherThread.animate, isFalse);

      final sender = _resolve(
        surface: PotSurface.group,
        potId: 'pot-a',
        threadId: 'group-1',
        events: [handoff],
      );
      expect(sender.mood, PotMood.idle);
    });

    test(
      'history is static identity with no live state, badge or expression',
      () {
        final presentation = _resolve(
          surface: PotSurface.history,
          mode: PotMode.solid,
          status: const PotStatusFacts(
            paused: true,
            unavailable: true,
            quotaExhausted: true,
            isGroupHost: true,
          ),
          events: [
            _waiting(threadId: 'thread-1'),
            _typing(),
            _work(),
            _expression(
              expression: 'question',
              trigger: PotExpressionTrigger.asksYou,
            ),
          ],
        );
        expect(
          presentation,
          const PotPresentation(
            mood: PotMood.idle,
            badge: null,
            expression: null,
            animate: false,
          ),
        );
      },
    );

    test('work card reads only its linked work id', () {
      final running = _work(workId: 'work-1');
      final resolved = _resolve(
        surface: PotSurface.work,
        mode: PotMode.solid,
        workId: 'work-1',
        events: [
          running,
          _work(
            id: 'finish-other',
            workId: 'work-2',
            state: PotWorkState.completed,
          ),
          _waiting(id: 'other-wait', workId: 'work-2'),
          _typing(),
        ],
      );
      expect(resolved.mood, PotMood.working);
      expect(resolved.badge, PotBadge.working);
      expect(resolved.expression, isNull);
      expect(resolved.animate, isTrue);

      final completed = _resolve(
        surface: PotSurface.work,
        workId: 'work-1',
        events: [
          _work(
            id: 'done-1',
            workId: 'work-1',
            state: PotWorkState.completed,
            version: 2,
          ),
        ],
      );
      expect(completed.mood, PotMood.done);

      final completedLater = _resolve(
        surface: PotSurface.work,
        workId: 'work-1',
        now: _at(1200),
        events: [
          _work(
            id: 'done-1',
            workId: 'work-1',
            state: PotWorkState.completed,
            version: 2,
          ),
        ],
      );
      expect(completedLater.mood, PotMood.idle);

      final failed = _resolve(
        surface: PotSurface.work,
        workId: 'work-1',
        events: [
          _work(
            id: 'failed-1',
            workId: 'work-1',
            state: PotWorkState.failed,
            version: 2,
          ),
        ],
      );
      expect(failed.mood, PotMood.idle);

      final waiting = _resolve(
        surface: PotSurface.work,
        mode: PotMode.solid,
        workId: 'work-1',
        events: [
          _work(workId: 'work-1'),
          _waiting(workId: 'work-1'),
        ],
      );
      expect(waiting.mood, PotMood.waiting);
      expect(waiting.badge, PotBadge.waiting);

      // A handoff id can supply the linked work id when workId is absent.
      final viaHandoff = _resolve(
        surface: PotSurface.work,
        workId: null,
        handoffId: 'handoff-1',
        events: [
          _handoff(handoffId: 'handoff-1', workId: 'work-1'),
          _work(workId: 'work-1'),
        ],
      );
      expect(viaHandoff.mood, PotMood.working);
    });

    test('handoff label reads only the linked confirmed handoff and work', () {
      final handoff = _handoff(
        handoffId: 'handoff-1',
        toPotId: 'pot-b',
        workId: 'work-1',
      );
      PotPresentation resolveHandoff({
        List<PotEvent> extra = const [],
        PotMode mode = PotMode.creature,
        String potId = 'pot-b',
        String? handoffId = 'handoff-1',
        DateTime? now,
      }) => _resolve(
        surface: PotSurface.handoff,
        mode: mode,
        potId: potId,
        handoffId: handoffId,
        now: now,
        events: [handoff, ...extra],
      );

      // Confirmed handoff without a working work fact shows received.
      expect(resolveHandoff().mood, PotMood.received);
      expect(resolveHandoff(mode: PotMode.solid).badge, isNull);
      expect(resolveHandoff(extra: [_typing()]).mood, PotMood.received);
      expect(
        resolveHandoff(
          extra: [
            _expression(
              expression: 'question',
              trigger: PotExpressionTrigger.asksYou,
            ),
          ],
        ).expression,
        isNull,
      );

      // Only the linked work id changes the handoff state.
      expect(
        resolveHandoff(
          extra: [
            _work(
              id: 'other-work',
              workId: 'work-2',
              state: PotWorkState.completed,
            ),
          ],
        ).mood,
        PotMood.received,
      );
      final working = resolveHandoff(
        mode: PotMode.solid,
        extra: [_work(potId: 'pot-b', workId: 'work-1')],
      );
      expect(working.mood, PotMood.working);
      expect(working.badge, PotBadge.working);
      expect(working.animate, isTrue);

      final waiting = resolveHandoff(
        extra: [
          _work(potId: 'pot-b', workId: 'work-1', state: PotWorkState.waiting),
        ],
      );
      expect(waiting.mood, PotMood.waiting);

      final done = resolveHandoff(
        extra: [
          _work(
            potId: 'pot-b',
            workId: 'work-1',
            state: PotWorkState.completed,
          ),
        ],
      );
      expect(done.mood, PotMood.done);

      // Once the work terminal fact is older than 1.2 s it does not revert to
      // received, and a failed work never becomes done.
      expect(
        resolveHandoff(
          now: _at(1200),
          extra: [
            _work(
              potId: 'pot-b',
              workId: 'work-1',
              state: PotWorkState.completed,
            ),
          ],
        ).mood,
        PotMood.idle,
      );
      expect(
        resolveHandoff(
          extra: [
            _work(potId: 'pot-b', workId: 'work-1', state: PotWorkState.failed),
          ],
        ).mood,
        PotMood.idle,
      );

      // Sender, other handoff id and non-confirmed statuses have no label state.
      expect(resolveHandoff(potId: 'pot-a').mood, PotMood.idle);
      expect(resolveHandoff(handoffId: 'handoff-2').mood, PotMood.idle);
      expect(
        resolveHandoff(
          handoffId: 'handoff-1',
          extra: [
            _handoff(
              id: 'proposal',
              handoffId: 'handoff-3',
              status: PotHandoffStatus.proposed,
            ),
          ],
        ).mood,
        PotMood.received,
      );
      expect(
        _resolve(
          surface: PotSurface.handoff,
          potId: 'pot-b',
          handoffId: 'handoff-3',
          events: [
            _handoff(
              id: 'proposal',
              handoffId: 'handoff-3',
              status: PotHandoffStatus.proposed,
            ),
          ],
        ).mood,
        PotMood.idle,
      );
    });
  });

  group('typing lifecycle', () {
    test('stages map to received, thinking and replying', () {
      for (final (stage, mood) in [
        (PotTypingStage.received, PotMood.received),
        (PotTypingStage.thinking, PotMood.thinking),
        (PotTypingStage.replying, PotMood.replying),
      ]) {
        final presentation = _resolve(
          surface: PotSurface.dm,
          mode: PotMode.solid,
          threadId: 'thread-1',
          events: [_typing(stage: stage, triggerMessageId: 'message-7')],
        );
        expect(presentation.mood, mood);
        expect(
          presentation.badge,
          stage == PotTypingStage.replying ? PotBadge.typing : isNull,
        );
      }
      for (final stage in [
        PotTypingStage.ended,
        PotTypingStage.refused,
        PotTypingStage.failed,
        PotTypingStage.cancelled,
      ]) {
        expect(
          _resolve(
            surface: PotSurface.dm,
            threadId: 'thread-1',
            events: [_typing(stage: stage)],
          ).mood,
          PotMood.idle,
        );
      }
    });

    test('latest version wins and terminal stages cancel older activity', () {
      final events = <PotEvent>[
        _typing(id: 'v1', version: 1, stage: PotTypingStage.replying),
        _typing(id: 'v2', version: 2, stage: PotTypingStage.thinking),
      ];
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: events,
        ).mood,
        PotMood.thinking,
      );

      events.add(_typing(id: 'v3', version: 3, stage: PotTypingStage.ended));
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: events,
        ).mood,
        PotMood.idle,
      );

      // A late event from an older round must not revive the reply.
      events.addAll([
        _typing(
          id: 'old-ended',
          replyId: 'reply-0',
          version: 4,
          at: _t0,
          stage: PotTypingStage.ended,
        ),
        _typing(
          id: 'late-old',
          replyId: 'reply-0',
          version: 1,
          at: _at(-100),
          stage: PotTypingStage.replying,
        ),
      ]);
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: events,
        ).mood,
        PotMood.idle,
      );
    });

    test('different reply ids keep their own latest stage with priority', () {
      final events = <PotEvent>[
        _typing(
          id: 'reply-a-ended',
          replyId: 'reply-a',
          version: 5,
          stage: PotTypingStage.ended,
        ),
        _typing(
          id: 'reply-b-received',
          replyId: 'reply-b',
          version: 2,
          stage: PotTypingStage.received,
        ),
        _typing(
          id: 'reply-c-thinking',
          replyId: 'reply-c',
          version: 1,
          stage: PotTypingStage.thinking,
        ),
      ];
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: events,
        ).mood,
        PotMood.thinking,
      );
      events.add(
        _typing(
          id: 'reply-d-replying',
          replyId: 'reply-d',
          version: 1,
          stage: PotTypingStage.replying,
        ),
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: events,
        ).mood,
        PotMood.replying,
      );
      // Ending the highest-priority reply falls back to the still-valid one.
      events.add(
        _typing(
          id: 'reply-d-ended',
          replyId: 'reply-d',
          version: 2,
          stage: PotTypingStage.ended,
        ),
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: events,
        ).mood,
        PotMood.thinking,
      );
    });

    test('duplicates, future events and reply id filter are rejected', () {
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: [
            _typing(id: 'same', stage: PotTypingStage.thinking),
            _typing(id: 'same', stage: PotTypingStage.replying, version: 9),
          ],
        ).mood,
        PotMood.thinking,
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: [_typing(at: _at(1), stage: PotTypingStage.replying)],
        ).mood,
        PotMood.idle,
      );
      final filtered = _resolve(
        surface: PotSurface.dm,
        threadId: 'thread-1',
        replyId: 'reply-2',
        events: [
          _typing(id: 'one', replyId: 'reply-1'),
          _typing(
            id: 'two',
            replyId: 'reply-2',
            stage: PotTypingStage.thinking,
          ),
        ],
      );
      expect(filtered.mood, PotMood.thinking);
    });

    test('expiry clears state, does not revive older versions and renews', () {
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          now: _t0,
          events: [_typing(expiresAt: _t0)],
        ).mood,
        PotMood.idle,
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          now: _at(999),
          events: [_typing(expiresAt: _at(1000))],
        ).mood,
        PotMood.replying,
      );

      // The latest (expired) version stays authoritative over older versions.
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          now: _at(2000),
          events: [
            _typing(
              id: 'v1',
              version: 1,
              stage: PotTypingStage.replying,
              expiresAt: _at(5000),
            ),
            _typing(
              id: 'v2',
              version: 2,
              stage: PotTypingStage.thinking,
              expiresAt: _at(2000),
            ),
          ],
        ).mood,
        PotMood.idle,
      );

      // A long reply renews its validity with a newer version.
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          now: _at(4000),
          events: [
            _typing(
              id: 'v1',
              version: 1,
              stage: PotTypingStage.replying,
              expiresAt: _at(3000),
            ),
            _typing(
              id: 'v2',
              version: 2,
              stage: PotTypingStage.replying,
              expiresAt: _at(6000),
            ),
          ],
        ).mood,
        PotMood.replying,
      );
    });
  });

  group('waiting facts', () {
    test('newer waiting=false cancels and expiry clears waiting', () {
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: [
            _waiting(id: 'w1', threadId: 'thread-1', version: 1),
            _waiting(
              id: 'w2',
              threadId: 'thread-1',
              version: 2,
              waiting: false,
            ),
          ],
        ).mood,
        PotMood.idle,
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          now: _at(1000),
          events: [
            _waiting(id: 'w1', threadId: 'thread-1', expiresAt: _at(1000)),
          ],
        ).mood,
        PotMood.idle,
      );
      expect(
        _resolve(
          surface: PotSurface.list,
          events: [_waiting(threadId: 'any-thread')],
        ).mood,
        PotMood.waiting,
      );
    });

    test('waiting badges follow scope', () {
      expect(
        _resolve(
          surface: PotSurface.dm,
          mode: PotMode.solid,
          threadId: 'thread-1',
          events: [_waiting(threadId: 'other')],
        ).badge,
        isNull,
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          mode: PotMode.solid,
          threadId: 'thread-1',
          events: [_waiting(threadId: 'thread-1')],
        ).badge,
        PotBadge.waiting,
      );
      expect(
        _resolve(
          surface: PotSurface.work,
          mode: PotMode.solid,
          workId: 'work-1',
          events: [_waiting(workId: 'work-2')],
        ).badge,
        isNull,
      );
    });

    test('unscoped status waiting applies to list and profile only', () {
      const waiting = PotStatusFacts(waiting: true);
      for (final surface in [PotSurface.list, PotSurface.profile]) {
        final presentation = _resolve(
          surface: surface,
          mode: PotMode.solid,
          status: waiting,
        );
        expect(presentation.mood, PotMood.waiting);
        expect(presentation.badge, PotBadge.waiting);
      }
      expect(
        _resolve(surface: PotSurface.list, status: waiting).animate,
        isFalse,
      );
      expect(
        _resolve(
          surface: PotSurface.list,
          status: waiting,
          events: [_typing()],
        ).mood,
        PotMood.waiting,
      );
      expect(
        _resolve(
          surface: PotSurface.list,
          status: const PotStatusFacts(waiting: true, paused: true),
        ).mood,
        PotMood.paused,
      );

      // DM, group, work and handoff require scoped waiting facts.
      expect(
        _resolve(
          surface: PotSurface.dm,
          mode: PotMode.solid,
          threadId: 'thread-1',
          status: waiting,
        ).mood,
        PotMood.idle,
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          mode: PotMode.solid,
          threadId: 'thread-1',
          status: waiting,
        ).badge,
        isNull,
      );
      expect(
        _resolve(
          surface: PotSurface.group,
          threadId: 'group-1',
          status: waiting,
        ).mood,
        PotMood.idle,
      );
      expect(
        _resolve(
          surface: PotSurface.work,
          workId: 'work-1',
          status: waiting,
        ).mood,
        PotMood.idle,
      );
      expect(
        _resolve(
          surface: PotSurface.handoff,
          potId: 'pot-b',
          handoffId: 'handoff-1',
          status: waiting,
          events: [_handoff(handoffId: 'handoff-1', toPotId: 'pot-b')],
        ).mood,
        PotMood.received,
      );
    });
  });

  group('expressions', () {
    test('mandatory question and exclaim ignore the proactive preference', () {
      for (final (trigger, expression) in [
        (PotExpressionTrigger.asksYou, 'question'),
        (PotExpressionTrigger.failedNeedsYou, 'exclaim'),
      ]) {
        for (final enabled in [null, false, true]) {
          final presentation = _resolve(
            surface: PotSurface.dm,
            threadId: 'thread-1',
            proactiveExpressions: enabled,
            events: [
              _expression(
                id: 'expr-$expression',
                expression: expression,
                trigger: trigger,
              ),
            ],
          );
          expect(presentation.expression, expression);
        }
      }

      // Mandatory expressions are not hidden by a high-priority state.
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          status: const PotStatusFacts(unavailable: true),
          events: [
            _expression(
              expression: 'exclaim',
              trigger: PotExpressionTrigger.failedNeedsYou,
            ),
          ],
        ).expression,
        'exclaim',
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: [
            _waiting(threadId: 'thread-1'),
            _expression(
              expression: 'question',
              trigger: PotExpressionTrigger.asksYou,
            ),
          ],
        ).expression,
        'question',
      );
    });

    test(
      'mandatory question and exclaim stay ahead of proactive events in a block',
      () {
        final mandatoryQuestion = _expression(
          id: 'mandatory-question',
          expression: 'question',
          trigger: PotExpressionTrigger.asksYou,
          at: _at(100),
        );
        final mandatoryExclaim = _expression(
          id: 'mandatory-exclaim',
          expression: 'exclaim',
          trigger: PotExpressionTrigger.failedNeedsYou,
          at: _at(100),
        );
        final proactive = _expression(
          id: 'newer-proactive',
          expression: 'happy',
          trigger: PotExpressionTrigger.pots,
          at: _at(200),
        );

        String? resolveIn({
          PotStatusFacts status = const PotStatusFacts(),
          List<PotEvent> extra = const [],
          PotSurface surface = PotSurface.dm,
          String? threadId = 'thread-1',
          List<PotEvent> mandatory = const [],
        }) => _resolve(
          surface: surface,
          threadId: threadId,
          now: _at(300),
          status: status,
          proactiveExpressions: true,
          proactiveExpressionsEnabledAt: _t0,
          events: [...mandatory, proactive, ...extra],
        ).expression;

        for (final status in [
          const PotStatusFacts(unavailable: true),
          const PotStatusFacts(quotaExhausted: true),
          const PotStatusFacts(paused: true),
        ]) {
          expect(
            resolveIn(status: status, mandatory: [mandatoryQuestion]),
            'question',
          );
          expect(
            resolveIn(status: status, mandatory: [mandatoryExclaim]),
            'exclaim',
          );
        }
        // Pending approval / waiting and failure/refusal also block the
        // proactive overlay while the mandatory mark still plays.
        expect(
          resolveIn(
            mandatory: [mandatoryQuestion],
            extra: [_waiting(threadId: 'thread-1')],
          ),
          'question',
        );
        expect(
          resolveIn(
            mandatory: [mandatoryExclaim],
            extra: [_typing(stage: PotTypingStage.failed)],
          ),
          'exclaim',
        );
        expect(
          resolveIn(
            surface: PotSurface.profile,
            threadId: null,
            status: const PotStatusFacts(waiting: true),
            mandatory: [mandatoryQuestion],
          ),
          'question',
        );
        expect(
          resolveIn(
            mandatory: [mandatoryExclaim],
            extra: [_work(threadId: 'thread-1', state: PotWorkState.failed)],
          ),
          'exclaim',
        );
      },
    );

    test('mandatory triggers reject mismatches and unknown values', () {
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: [
            _expression(
              expression: 'happy',
              trigger: PotExpressionTrigger.asksYou,
            ),
          ],
        ).expression,
        isNull,
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: [
            _expression(
              expression: 'question',
              trigger: PotExpressionTrigger.failedNeedsYou,
            ),
          ],
        ).expression,
        isNull,
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: [
            _expression(
              expression: 'not-a-form',
              trigger: PotExpressionTrigger.asksYou,
            ),
          ],
        ).expression,
        isNull,
      );
    });

    test(
      'backfill, other author, other thread and other surface are skipped',
      () {
        expect(
          _resolve(
            surface: PotSurface.dm,
            threadId: 'thread-1',
            events: [
              _expression(
                expression: 'question',
                trigger: PotExpressionTrigger.asksYou,
                backfill: true,
              ),
            ],
          ).expression,
          isNull,
        );
        expect(
          _resolve(
            surface: PotSurface.dm,
            threadId: 'thread-1',
            events: [
              _expression(
                potId: 'pot-other',
                expression: 'question',
                trigger: PotExpressionTrigger.asksYou,
              ),
            ],
          ).expression,
          isNull,
        );
        expect(
          _resolve(
            surface: PotSurface.dm,
            threadId: 'thread-1',
            events: [
              _expression(
                threadId: 'thread-2',
                expression: 'question',
                trigger: PotExpressionTrigger.asksYou,
              ),
            ],
          ).expression,
          isNull,
        );
        for (final surface in [
          PotSurface.list,
          PotSurface.history,
          PotSurface.work,
          PotSurface.handoff,
        ]) {
          expect(
            _resolve(
              surface: surface,
              threadId: 'thread-1',
              events: [
                _expression(
                  expression: 'question',
                  trigger: PotExpressionTrigger.asksYou,
                ),
              ],
            ).expression,
            isNull,
          );
        }
      },
    );

    test('expression expiry is capped to two seconds', () {
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          now: _at(1999),
          events: [
            _expression(
              expression: 'question',
              trigger: PotExpressionTrigger.asksYou,
            ),
          ],
        ).expression,
        'question',
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          now: _at(2000),
          events: [
            _expression(
              expression: 'question',
              trigger: PotExpressionTrigger.asksYou,
            ),
          ],
        ).expression,
        isNull,
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          now: _at(2000),
          events: [
            _expression(
              expression: 'question',
              trigger: PotExpressionTrigger.asksYou,
              expiresAt: _at(10000),
            ),
          ],
        ).expression,
        isNull,
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          now: _at(499),
          events: [
            _expression(
              expression: 'question',
              trigger: PotExpressionTrigger.asksYou,
              expiresAt: _at(500),
            ),
          ],
        ).expression,
        'question',
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          now: _at(500),
          events: [
            _expression(
              expression: 'question',
              trigger: PotExpressionTrigger.asksYou,
              expiresAt: _at(500),
            ),
          ],
        ).expression,
        isNull,
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          events: [
            _expression(
              at: _at(1),
              expression: 'question',
              trigger: PotExpressionTrigger.asksYou,
            ),
          ],
        ).expression,
        isNull,
      );
    });

    test('proactive expressions require preference, boundary and whitelist', () {
      final allowedAt = _t0.add(const Duration(seconds: 1));
      final now = allowedAt.add(const Duration(milliseconds: 100));
      PotPresentation proactive({
        bool? enabled = true,
        DateTime? enabledAt,
        PotExpressionEvent? event,
        PotSurface surface = PotSurface.dm,
        String? threadId = 'thread-1',
        PotStatusFacts status = const PotStatusFacts(),
        List<PotEvent> extra = const [],
      }) => _resolve(
        surface: surface,
        threadId: threadId,
        now: now,
        status: status,
        proactiveExpressions: enabled,
        proactiveExpressionsEnabledAt: enabledAt,
        events: [?event, ...extra],
      );

      final happy = _expression(
        id: 'happy-1',
        expression: 'happy',
        trigger: PotExpressionTrigger.pots,
        at: allowedAt,
      );
      expect(proactive(event: happy, enabledAt: _t0).expression, 'happy');
      expect(
        proactive(event: happy, enabled: null, enabledAt: _t0).expression,
        isNull,
      );
      expect(
        proactive(event: happy, enabled: false, enabledAt: _t0).expression,
        isNull,
      );
      expect(proactive(event: happy, enabledAt: null).expression, isNull);
      expect(
        proactive(
          event: _expression(
            id: 'too-early',
            expression: 'happy',
            trigger: PotExpressionTrigger.pots,
            at: _t0,
          ),
          enabledAt: _t0,
        ).expression,
        isNull,
      );
      expect(
        proactive(
          event: _expression(
            id: 'before',
            expression: 'happy',
            trigger: PotExpressionTrigger.pots,
            at: _at(-1),
          ),
          enabledAt: _t0,
        ).expression,
        isNull,
      );

      // All generated `pots` expressions are allowed; sleep and sweat are not.
      final proactiveIds = [
        for (final entry in PircPotGeometry.expressions.entries)
          if (entry.value.defaultTrigger == 'pots') entry.key,
      ];
      expect(proactiveIds, isNotEmpty);
      for (final id in proactiveIds) {
        expect(
          proactive(
            event: _expression(
              id: 'expr-$id',
              expression: id,
              trigger: PotExpressionTrigger.pots,
              at: allowedAt,
            ),
            enabledAt: _t0,
          ).expression,
          id,
        );
      }
      for (final invalid in ['sleep', 'sweat', 'question', 'exclaim']) {
        expect(
          proactive(
            event: _expression(
              id: 'expr-$invalid',
              expression: invalid,
              trigger: PotExpressionTrigger.pots,
              at: allowedAt,
            ),
            enabledAt: _t0,
          ).expression,
          isNull,
        );
      }
    });

    test(
      'proactive expressions do not cover waiting, off, paused or errors',
      () {
        final expression = _expression(
          id: 'happy-1',
          expression: 'happy',
          trigger: PotExpressionTrigger.pots,
          at: _at(1000),
        );
        PotPresentation resolveWith({
          PotStatusFacts status = const PotStatusFacts(),
          List<PotEvent> events = const [],
          String? threadId = 'thread-1',
        }) => _resolve(
          surface: PotSurface.dm,
          threadId: threadId,
          now: _at(1100),
          status: status,
          proactiveExpressions: true,
          proactiveExpressionsEnabledAt: _t0,
          events: [expression, ...events],
        );

        expect(resolveWith().expression, 'happy');
        expect(
          resolveWith(events: [_waiting(threadId: 'thread-1')]).expression,
          isNull,
        );
        expect(
          resolveWith(
            status: const PotStatusFacts(unavailable: true),
          ).expression,
          isNull,
        );
        expect(
          resolveWith(status: const PotStatusFacts(paused: true)).expression,
          isNull,
        );
        expect(
          resolveWith(
            status: const PotStatusFacts(quotaExhausted: true),
          ).expression,
          isNull,
        );
        expect(
          resolveWith(
            events: [
              _work(threadId: 'thread-1', state: PotWorkState.completed),
            ],
          ).expression,
          isNull,
        );
        expect(
          resolveWith(
            events: [_work(threadId: 'thread-1', state: PotWorkState.failed)],
          ).expression,
          isNull,
        );
        expect(
          resolveWith(
            events: [_typing(stage: PotTypingStage.failed)],
          ).expression,
          isNull,
        );
        expect(
          resolveWith(
            events: [_typing(stage: PotTypingStage.refused)],
          ).expression,
          isNull,
        );
        // Working and replying can still show the proactive overlay.
        expect(
          resolveWith(events: [_work(threadId: 'thread-1')]).expression,
          'happy',
        );
        expect(resolveWith(events: [_typing()]).expression, 'happy');
      },
    );

    test(
      'only the latest valid expression plays and duplicates never replay',
      () {
        final enabledAt = _t0;
        final first = _expression(
          id: 'first',
          expression: 'happy',
          trigger: PotExpressionTrigger.pots,
          at: _at(100),
        );
        final second = _expression(
          id: 'second',
          expression: 'wink',
          trigger: PotExpressionTrigger.pots,
          at: _at(200),
        );
        final resolved = resolvePotState(
          _input(
            surface: PotSurface.dm,
            threadId: 'thread-1',
            now: _at(1000),
            proactiveExpressions: true,
            proactiveExpressionsEnabledAt: enabledAt,
            events: [second, first, first],
          ),
        );
        expect(resolved.presentation.expression, 'wink');
        expect(resolved.expressionEventId, 'second');

        // A later hard-invalid expression does not hide an older valid one.
        final latestValid = _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          now: _at(1000),
          proactiveExpressions: true,
          proactiveExpressionsEnabledAt: enabledAt,
          events: [
            first,
            _expression(
              id: 'unknown',
              expression: 'not-a-form',
              trigger: PotExpressionTrigger.pots,
              at: _at(300),
            ),
          ],
        );
        expect(latestValid.expression, 'happy');

        // The latest valid event was already played: never roll back to the
        // older unplayed event.
        final playedLatest = resolvePotState(
          _input(
            surface: PotSurface.dm,
            threadId: 'thread-1',
            now: _at(1000),
            proactiveExpressions: true,
            proactiveExpressionsEnabledAt: enabledAt,
            playedExpressionEventIds: const {'second'},
            events: [first, second],
          ),
        );
        expect(playedLatest.presentation.expression, isNull);
        expect(playedLatest.expressionEventId, isNull);
        expect(
          _resolve(
            surface: PotSurface.dm,
            threadId: 'thread-1',
            now: _at(1000),
            proactiveExpressions: true,
            proactiveExpressionsEnabledAt: enabledAt,
            playedExpressionEventIds: const {'first', 'second'},
            events: [first, second],
          ).expression,
          isNull,
        );

        // A newer unplayed expression still plays after an older played one.
        final third = _expression(
          id: 'third',
          expression: 'heart',
          trigger: PotExpressionTrigger.pots,
          at: _at(300),
        );
        expect(
          resolvePotState(
            _input(
              surface: PotSurface.dm,
              threadId: 'thread-1',
              now: _at(1000),
              proactiveExpressions: true,
              proactiveExpressionsEnabledAt: enabledAt,
              playedExpressionEventIds: const {'first', 'second'},
              events: [first, second, third],
            ),
          ).expressionEventId,
          'third',
        );

        // If the newest valid event expires before an older one, the older
        // one must not roll back into view even though it is still valid.
        final olderExpiresLater = _expression(
          id: 'older',
          expression: 'happy',
          trigger: PotExpressionTrigger.pots,
          at: _at(100),
        );
        final newerExpiresFirst = _expression(
          id: 'newer',
          expression: 'wink',
          trigger: PotExpressionTrigger.pots,
          at: _at(200),
          expiresAt: _at(500),
        );
        expect(
          _resolve(
            surface: PotSurface.dm,
            threadId: 'thread-1',
            now: _at(400),
            proactiveExpressions: true,
            proactiveExpressionsEnabledAt: enabledAt,
            events: [olderExpiresLater, newerExpiresFirst],
          ).expression,
          'wink',
        );
        expect(
          _resolve(
            surface: PotSurface.dm,
            threadId: 'thread-1',
            now: _at(600),
            proactiveExpressions: true,
            proactiveExpressionsEnabledAt: enabledAt,
            events: [olderExpiresLater, newerExpiresFirst],
          ).expression,
          isNull,
        );

        // Turning the preference off removes proactive expressions immediately.
        expect(
          _resolve(
            surface: PotSurface.dm,
            threadId: 'thread-1',
            now: _at(1000),
            proactiveExpressions: false,
            proactiveExpressionsEnabledAt: enabledAt,
            events: [first],
          ).expression,
          isNull,
        );
      },
    );

    test('expression reply linkage and profile surface', () {
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          replyId: 'reply-1',
          events: [
            _expression(
              id: 'other-reply',
              replyId: 'reply-2',
              expression: 'question',
              trigger: PotExpressionTrigger.asksYou,
            ),
          ],
        ).expression,
        isNull,
      );
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          replyId: 'reply-1',
          events: [
            _expression(
              id: 'own-reply',
              replyId: 'reply-1',
              expression: 'question',
              trigger: PotExpressionTrigger.asksYou,
            ),
          ],
        ).expression,
        'question',
      );
      expect(
        _resolve(
          surface: PotSurface.profile,
          events: [
            _expression(
              threadId: 'thread-1',
              expression: 'question',
              trigger: PotExpressionTrigger.asksYou,
            ),
          ],
        ).expression,
        'question',
      );
    });
  });

  group('badges and source mode', () {
    test('creature has no badges; solid and image show one badge', () {
      final allFacts = _resolve(
        surface: PotSurface.group,
        mode: PotMode.creature,
        threadId: 'group-1',
        status: const PotStatusFacts(unavailable: true, isGroupHost: true),
        events: [],
      );
      expect(allFacts.badge, isNull);

      for (final mode in [PotMode.solid, PotMode.image]) {
        expect(
          _resolve(
            surface: PotSurface.group,
            mode: mode,
            threadId: 'group-1',
            status: const PotStatusFacts(isGroupHost: true),
          ).badge,
          PotBadge.lead,
        );
        expect(
          _resolve(
            surface: PotSurface.dm,
            mode: mode,
            threadId: 'thread-1',
            status: const PotStatusFacts(isGroupHost: true),
          ).badge,
          isNull,
        );
      }
    });

    test('badge priority is exact and scope-aware', () {
      PotBadge? badgeWith({
        PotStatusFacts status = const PotStatusFacts(),
        List<PotEvent> events = const [],
        PotSurface surface = PotSurface.group,
      }) => _resolve(
        surface: surface,
        mode: PotMode.solid,
        threadId: surface == PotSurface.group ? 'group-1' : 'thread-1',
        status: status,
        events: events,
      ).badge;

      final waiting = _waiting(id: 'wait', threadId: 'group-1');
      final typing = _typing(id: 'type', threadId: 'group-1');
      final working = _work(id: 'work', threadId: 'group-1');

      final all = _resolve(
        surface: PotSurface.group,
        mode: PotMode.solid,
        threadId: 'group-1',
        status: const PotStatusFacts(
          unavailable: true,
          quotaExhausted: true,
          paused: true,
          isGroupHost: true,
        ),
        events: [waiting, typing, working],
      ).badge;
      expect(all, PotBadge.off);

      expect(
        badgeWith(
          status: const PotStatusFacts(
            quotaExhausted: true,
            paused: true,
            isGroupHost: true,
          ),
          events: [waiting, typing, working],
        ),
        PotBadge.quota,
      );
      expect(
        badgeWith(
          status: const PotStatusFacts(paused: true, isGroupHost: true),
          events: [waiting, typing, working],
        ),
        PotBadge.waiting,
      );
      expect(
        badgeWith(
          status: const PotStatusFacts(paused: true, isGroupHost: true),
          events: [typing, working],
        ),
        PotBadge.typing,
      );
      expect(
        badgeWith(
          status: const PotStatusFacts(paused: true, isGroupHost: true),
          events: [working],
        ),
        PotBadge.working,
      );
      expect(
        badgeWith(
          status: const PotStatusFacts(paused: true, isGroupHost: true),
        ),
        PotBadge.paused,
      );
      expect(
        badgeWith(status: const PotStatusFacts(isGroupHost: true)),
        PotBadge.lead,
      );
      expect(badgeWith(), isNull);

      // Scope checks on non-group surfaces.
      expect(
        badgeWith(
          surface: PotSurface.dm,
          events: [
            _waiting(threadId: 'other'),
            _typing(threadId: 'other'),
            _work(threadId: 'other'),
          ],
        ),
        isNull,
      );
      // A thinking or received stage is not the typing badge.
      expect(
        badgeWith(
          surface: PotSurface.dm,
          events: [
            _typing(
              id: 'think',
              threadId: 'thread-1',
              stage: PotTypingStage.thinking,
            ),
          ],
        ),
        isNull,
      );
      // Expired behavior no longer supplies a badge.
      expect(
        _resolve(
          surface: PotSurface.dm,
          mode: PotMode.solid,
          threadId: 'thread-1',
          now: _at(1000),
          events: [
            _typing(threadId: 'thread-1', expiresAt: _at(1000)),
            _waiting(threadId: 'thread-1', expiresAt: _at(1000)),
          ],
        ).badge,
        isNull,
      );
    });
  });

  group('disconnect and lifecycle boundaries', () {
    test('disconnect stops live performance without asserting shutdown', () {
      final typing = _typing(expiresAt: _at(5000));
      final stale = _resolve(
        surface: PotSurface.dm,
        mode: PotMode.solid,
        threadId: 'thread-1',
        connected: false,
        events: [typing, _expression()],
      );
      expect(stale.mood, PotMood.replying);
      expect(stale.animate, isFalse);
      expect(stale.expression, isNull);
      // It remains cached until expiry, and never turns into off by itself.
      expect(
        _resolve(
          surface: PotSurface.dm,
          threadId: 'thread-1',
          connected: false,
          now: _at(5000),
          events: [typing],
        ).mood,
        PotMood.idle,
      );

      final idle = _resolve(surface: PotSurface.list, connected: false);
      expect(idle.mood, PotMood.idle);
      expect(idle.animate, isFalse);
      expect(idle.badge, isNull);

      final settledOff = _resolve(
        surface: PotSurface.dm,
        mode: PotMode.solid,
        threadId: 'thread-1',
        connected: false,
        status: const PotStatusFacts(unavailable: true),
      );
      expect(settledOff.mood, PotMood.off);
      expect(settledOff.badge, PotBadge.off);
      expect(settledOff.animate, isFalse);

      // Reconnecting with the same valid event shows it live again.
      final live = _resolve(
        surface: PotSurface.dm,
        threadId: 'thread-1',
        events: [_expression()],
      );
      expect(live.expression, 'question');
      expect(live.animate, isTrue);
    });

    test('group non-participants stay still and work/handoff are live', () {
      expect(
        _resolve(
          surface: PotSurface.group,
          potId: 'pot-a',
          threadId: 'group-1',
        ).animate,
        isFalse,
      );
      expect(
        _resolve(
          surface: PotSurface.work,
          workId: 'work-1',
          events: [_work(workId: 'work-1')],
        ).animate,
        isTrue,
      );
      expect(
        _resolve(
          surface: PotSurface.handoff,
          potId: 'pot-b',
          handoffId: 'handoff-1',
          events: [_handoff(handoffId: 'handoff-1', toPotId: 'pot-b')],
        ).animate,
        isTrue,
      );
      expect(
        _resolve(
          surface: PotSurface.work,
          workId: 'work-1',
          connected: false,
        ).animate,
        isFalse,
      );
    });

    test('paused and off states never animate and keep settings facts', () {
      expect(
        _resolve(status: const PotStatusFacts(paused: true)).animate,
        isFalse,
      );
      expect(
        _resolve(status: const PotStatusFacts(unavailable: true)).animate,
        isFalse,
      );
      final done = _resolve(
        surface: PotSurface.profile,
        events: [_work(state: PotWorkState.completed)],
      );
      expect(done.mood, PotMood.done);
      expect(done.animate, isTrue);
      // Done resolves current state again after 1.2 s.
      expect(
        _resolve(
          surface: PotSurface.profile,
          now: _at(1200),
          events: [
            _work(id: 'done', state: PotWorkState.completed),
            _work(
              id: 'still-running',
              workId: 'work-2',
              state: PotWorkState.running,
            ),
          ],
        ).mood,
        PotMood.working,
      );
    });
  });
}
