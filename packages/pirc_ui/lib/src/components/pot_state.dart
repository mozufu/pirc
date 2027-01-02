import 'package:flutter/foundation.dart';

import '../tokens.g.dart';

/// The nine pot states resolved from scoped backend facts (plan F §4.2).
///
/// The enum names match the generated `moodToEyes` keys in
/// [PircPotGeometry.moodToEyes].
enum PotMood {
  idle,
  received,
  thinking,
  replying,
  working,
  waiting,
  done,
  paused,
  off,
}

/// The bottom-right badge for solid-color and image appearances.
///
/// The enum names match the generated `badgePriority` list in
/// [PircPotGeometry.badgePriority]. Only one badge is shown at a time.
enum PotBadge { off, quota, waiting, typing, working, paused, lead }

/// The surface asking for a pot presentation. Each surface has its own scope.
enum PotSurface { list, profile, dm, group, history, work, handoff }

/// The appearance source of a pot. Only color and shape are user settings.
enum PotMode { creature, solid, image }

/// The resolved appearance state for one pot on one surface.
@immutable
class PotPresentation {
  const PotPresentation({
    this.mood = PotMood.idle,
    this.badge,
    this.expression,
    this.animate = true,
  });

  /// The single primary state after surface scope and priority resolution.
  final PotMood mood;

  /// The single valid badge, or null when the source or scope shows none.
  final PotBadge? badge;

  /// A generated expression id from [PircPotGeometry.expressions], or null.
  final String? expression;

  /// Whether live motion (loops, hops, state animation) is allowed here.
  ///
  /// Quiet list rows, history, paused/off states, disconnected snapshots,
  /// and non-speaking group members keep their static look.
  final bool animate;

  PotPresentation copyWith({
    PotMood? mood,
    PotBadge? badge,
    String? expression,
    bool? animate,
    bool clearBadge = false,
    bool clearExpression = false,
  }) => PotPresentation(
    mood: mood ?? this.mood,
    badge: clearBadge ? null : (badge ?? this.badge),
    expression: clearExpression ? null : (expression ?? this.expression),
    animate: animate ?? this.animate,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PotPresentation &&
          other.mood == mood &&
          other.badge == badge &&
          other.expression == expression &&
          other.animate == animate;

  @override
  int get hashCode => Object.hash(mood, badge, expression, animate);

  @override
  String toString() =>
      'PotPresentation(mood: $mood, badge: $badge, '
      'expression: $expression, animate: $animate)';
}

/// Settled whole-pot facts from the latest snapshot, not tied to one thread.
///
/// Display priority never changes these facts, permissions, unread counts or
/// work results. `working` is the whole-pot status used by list and profile;
/// DM and group surfaces require thread-scoped work facts instead.
@immutable
class PotStatusFacts {
  const PotStatusFacts({
    this.paused = false,
    this.unavailable = false,
    this.quotaExhausted = false,
    this.working = false,
    this.waiting = false,
    this.isGroupHost = false,
  });

  /// The pot is paused by the user.
  final bool paused;

  /// The pot cannot work (host offline, shut down, blocked).
  final bool unavailable;

  /// The pot's quota is used up. The mood is also [PotMood.off], while the
  /// badge is [PotBadge.quota] unless [unavailable] has higher priority.
  final bool quotaExhausted;

  /// Whole-pot `pot.status == working`. Used only by list and profile.
  final bool working;

  /// Unscoped whole-pot `needsYou`. Used only by list and profile; DM, group,
  /// work and handoff surfaces require scoped waiting facts.
  final bool waiting;

  /// The pot is the host of the group being resolved. The lead badge is
  /// still only shown on [PotSurface.group].
  final bool isGroupHost;
}

/// Base type for scoped facts and events already limited to this account/pot.
@immutable
sealed class PotEvent {
  const PotEvent({required this.eventId, required this.at, this.expiresAt});

  /// Stable event identity used for duplicate rejection and expression replay.
  final String eventId;

  /// When this fact or event was received/confirmed by the client.
  final DateTime at;

  /// Exclusive validity end. At or after this instant the event is expired.
  final DateTime? expiresAt;
}

/// Stages of the `thread.typing` reply lifecycle.
enum PotTypingStage {
  /// The message truly reached the pot.
  received,

  /// The pot is processing with no output yet.
  thinking,

  /// Output has started; this conversation is being answered.
  replying,

  /// The round finished.
  ended,

  /// The round was refused.
  refused,

  /// The round failed.
  failed,

  /// The round was cancelled.
  cancelled,
}

/// A thread-scoped reply lifecycle event (`thread.typing`).
@immutable
class PotTypingEvent extends PotEvent {
  const PotTypingEvent({
    required super.eventId,
    required super.at,
    required this.potId,
    required this.threadId,
    required this.replyId,
    required this.stage,
    this.triggerMessageId,
    this.messageIds = const <String>[],
    this.version = 0,
    super.expiresAt,
  });

  final String potId;
  final String threadId;
  final String replyId;
  final String? triggerMessageId;

  /// The delivered message ids linked to the end of the round.
  final List<String> messageIds;
  final PotTypingStage stage;
  final int version;
}

/// A scoped "waiting for you" fact (question, approval or input needed).
@immutable
class PotWaitingEvent extends PotEvent {
  const PotWaitingEvent({
    required super.eventId,
    required super.at,
    required this.potId,
    this.threadId,
    this.workId,
    this.handoffId,
    this.waiting = true,
    this.version = 0,
    super.expiresAt,
  });

  final String potId;
  final String? threadId;
  final String? workId;
  final String? handoffId;
  final bool waiting;
  final int version;
}

/// The trigger ids from `data/pot-avatar.json` `triggerOptions`.
enum PotExpressionTrigger {
  pots('pots'),
  asksYou('event:asksYou'),
  failedNeedsYou('event:failedNeedsYou'),
  retrying('event:retrying'),
  quotaLow('event:quotaLow'),
  workDone('event:workDone'),
  scheduledWaiting('event:scheduledWaiting'),
  handoffReceived('event:handoffReceived');

  const PotExpressionTrigger(this.wireId);

  final String wireId;
}

/// The expression that always goes with [trigger], such as "?" with a question,
/// or null where the pot chooses.
String? potExpressionFor(PotExpressionTrigger trigger) =>
    _defaultExpressionForTrigger[trigger.wireId];

/// A short expression event (`pot.expression`) linked to a chat reply.
@immutable
class PotExpressionEvent extends PotEvent {
  const PotExpressionEvent({
    required super.eventId,
    required super.at,
    required this.potId,
    required this.expression,
    required this.trigger,
    this.threadId,
    this.replyId,
    this.backfill = false,
    super.expiresAt,
  });

  /// The author pot. Expressions from another pot are ignored.
  final String potId;
  final String? threadId;
  final String? replyId;

  /// A generated id from [PircPotGeometry.expressions].
  final String expression;
  final PotExpressionTrigger trigger;

  /// History backfill never replays expressions.
  final bool backfill;
}

/// States of a linked work item.
enum PotWorkState { running, waiting, completed, failed, cancelled, unknown }

/// A scoped work fact. Work cards and handoff labels use only their linked
/// work id; one item finishing does not change another work.
@immutable
class PotWorkEvent extends PotEvent {
  const PotWorkEvent({
    required super.eventId,
    required super.at,
    required this.potId,
    required this.workId,
    required this.state,
    this.threadId,
    this.version = 0,
    super.expiresAt,
  });

  final String potId;
  final String? threadId;
  final String workId;
  final PotWorkState state;
  final int version;
}

/// Handoff lifecycle states. Only [confirmed] expands the handoff label.
enum PotHandoffStatus { proposed, confirmed, refused, withdrawn, completed }

/// A confirmed handoff fact (`handoff.confirmed`).
@immutable
class PotHandoffEvent extends PotEvent {
  const PotHandoffEvent({
    required super.eventId,
    required super.at,
    required this.handoffId,
    required this.sourceThreadId,
    required this.sourceMessageId,
    required this.fromPotId,
    required this.toPotId,
    required this.workId,
    required this.status,
    this.version = 0,
    super.expiresAt,
  });

  final String handoffId;
  final String sourceThreadId;
  final String sourceMessageId;
  final String fromPotId;
  final String toPotId;
  final String workId;
  final PotHandoffStatus status;

  /// Confirmed version; the latest valid version wins.
  final int version;
}

/// All scoped inputs for one pure resolution.
@immutable
class PotStateInput {
  const PotStateInput({
    required this.potId,
    required this.surface,
    required this.mode,
    required this.now,
    this.threadId,
    this.workId,
    this.handoffId,
    this.replyId,
    this.groupSpeakerPotId,
    this.status = const PotStatusFacts(),
    this.events = const <PotEvent>[],
    this.connected = true,
    this.proactiveExpressions,
    this.proactiveExpressionsEnabledAt,
    this.playedExpressionEventIds = const <String>{},
  });

  final String potId;
  final PotSurface surface;
  final PotMode mode;
  final DateTime now;

  /// Required for [PotSurface.dm] and [PotSurface.group] live state.
  final String? threadId;

  /// Linked work id for [PotSurface.work].
  final String? workId;

  /// Linked handoff id for [PotSurface.handoff], and a work fallback.
  final String? handoffId;

  /// Optional reply id filter for chat reply state and expressions.
  final String? replyId;

  /// The live speaker of a group surface. Other members stay still.
  final String? groupSpeakerPotId;

  final PotStatusFacts status;
  final List<PotEvent> events;

  /// False means the snapshot is stale. Live performance stops, but this
  /// never asserts that the pot is shut down.
  final bool connected;

  /// Null means unset, reset or preference not loaded: always off.
  final bool? proactiveExpressions;

  /// The instant the proactive preference was turned on. Only events
  /// received strictly after this instant may play proactively.
  final DateTime? proactiveExpressionsEnabledAt;

  /// Expression event ids that already played and must not replay.
  final Set<String> playedExpressionEventIds;

  PotPresentation resolve() => resolvePotPresentation(this);
}

/// The resolver result plus the expression event id that would play, so a
/// caller can add it to [PotStateInput.playedExpressionEventIds].
@immutable
class PotResolution {
  const PotResolution({required this.presentation, this.expressionEventId});

  final PotPresentation presentation;
  final String? expressionEventId;
}

/// The specification's maximum expression lifetime (1-2 s).
@visibleForTesting
const potExpressionMaxDuration = Duration(seconds: 2);

/// Resolves one pot's presentation from scoped facts, events, source mode,
/// surface and time. This is a pure function; it never calls a backend.
PotPresentation resolvePotPresentation(PotStateInput input) =>
    resolvePotState(input).presentation;

/// Resolves the presentation and reports the played expression event id.
PotResolution resolvePotState(PotStateInput input) {
  if (input.surface == PotSurface.history) {
    return const PotResolution(
      presentation: PotPresentation(
        mood: PotMood.idle,
        badge: null,
        expression: null,
        animate: false,
      ),
    );
  }

  final now = input.now;
  final status = input.status;

  // Confirmed handoffs are needed to link work and handoff surfaces first.
  final confirmedHandoffs = _confirmedHandoffs(input, now);

  final linkedWorkId = _linkedWorkIdForInput(input, confirmedHandoffs);
  final relatedWorkIds = <String>{
    for (final handoff in confirmedHandoffs.values)
      if (input.threadId != null &&
          handoff.sourceThreadId == input.threadId &&
          handoff.toPotId == input.potId)
        handoff.workId,
  };

  final typing = _resolveTyping(input, now);
  final waiting = _resolveWaiting(
    input,
    now,
    linkedWorkId: linkedWorkId,
    relatedWorkIds: relatedWorkIds,
    confirmedHandoffs: confirmedHandoffs,
  );
  final work = _resolveWork(
    input,
    now,
    linkedWorkId: linkedWorkId,
    relatedWorkIds: relatedWorkIds,
  );
  final handoff = _resolveHandoff(
    input,
    now,
    confirmedHandoffs: confirmedHandoffs,
  );

  final wholePotWaiting =
      (input.surface == PotSurface.list ||
          input.surface == PotSurface.profile) &&
      status.waiting;
  final waitingActive = waiting || work.waiting || wholePotWaiting;

  final settlement = _settledMood(status);
  final mood =
      settlement ??
      _liveMood(
        input.surface,
        typing: typing,
        waiting: waitingActive,
        work: work,
        handoff: handoff,
      );

  final badge = _resolveBadge(
    input,
    status: status,
    typingReplying: typing.replying,
    waiting: waitingActive,
    working: work.working,
  );

  final blockedByFailure =
      typing.blocked ||
      work.blocked ||
      status.unavailable ||
      status.quotaExhausted ||
      status.paused;

  final expressionEvent = input.connected
      ? _resolveExpression(
          input,
          now,
          baseMood: mood,
          blockedByFailure: blockedByFailure,
        )
      : null;

  final animate = _resolveAnimate(
    input,
    mood: mood,
    participating: typing.participating || handoff.participating,
  );

  return PotResolution(
    presentation: PotPresentation(
      mood: mood,
      badge: badge,
      expression: expressionEvent?.expression,
      animate: animate,
    ),
    expressionEventId: expressionEvent?.eventId,
  );
}

// Generated ids and trigger mappings.
final Map<String, String> _defaultExpressionForTrigger = {
  for (final entry in PircPotGeometry.expressions.entries)
    if (entry.value.defaultTrigger case final trigger?
        when trigger.startsWith('event:'))
      trigger: entry.key,
};

final Set<String> _proactiveExpressionIds = {
  for (final entry in PircPotGeometry.expressions.entries)
    if (entry.value.defaultTrigger == 'pots') entry.key,
};

PotMood? _settledMood(PotStatusFacts status) {
  if (status.unavailable || status.quotaExhausted) return PotMood.off;
  if (status.paused) return PotMood.paused;
  return null;
}

PotMood _liveMood(
  PotSurface surface, {
  required _TypingResolution typing,
  required bool waiting,
  required _WorkResolution work,
  required _HandoffResolution handoff,
}) {
  if (waiting) return PotMood.waiting;

  if (surface == PotSurface.work || surface == PotSurface.handoff) {
    if (work.working) return PotMood.working;
    if (work.done) return PotMood.done;
    if (surface == PotSurface.handoff && handoff.received) {
      return PotMood.received;
    }
    return PotMood.idle;
  }

  if (typing.replying) return PotMood.replying;
  if (typing.thinking) return PotMood.thinking;
  if (typing.received || handoff.received) return PotMood.received;
  if (work.working) return PotMood.working;
  if (work.done) return PotMood.done;
  return PotMood.idle;
}

PotBadge? _resolveBadge(
  PotStateInput input, {
  required PotStatusFacts status,
  required bool typingReplying,
  required bool waiting,
  required bool working,
}) {
  // Creative source has no badges; eyes and expressions carry the state.
  if (input.mode == PotMode.creature) return null;
  if (input.surface == PotSurface.history) return null;

  final active = <String, bool>{
    'off': status.unavailable,
    'quota': status.quotaExhausted,
    'waiting': waiting,
    'typing': typingReplying,
    'working': working,
    'paused': status.paused,
    'lead': input.surface == PotSurface.group && status.isGroupHost,
  };
  for (final id in PircPotGeometry.badgePriority) {
    if (active[id] ?? false) return PotBadge.values.byName(id);
  }
  return null;
}

bool _resolveAnimate(
  PotStateInput input, {
  required PotMood mood,
  required bool participating,
}) {
  if (!input.connected) return false;
  if (input.surface == PotSurface.history) return false;
  if (mood == PotMood.paused || mood == PotMood.off) return false;

  switch (input.surface) {
    case PotSurface.history:
      return false;
    case PotSurface.list:
      // Quiet list: staggered idle blink and working breathing remain. A
      // received mood permits the painter's one-shot special reaction for
      // shapes that define one (pudding, sprout, cat) without a general hop;
      // the painter owns the shape allowlist.
      return mood == PotMood.idle ||
          mood == PotMood.working ||
          mood == PotMood.received;
    case PotSurface.group:
      final speaker = input.groupSpeakerPotId;
      if (speaker != null) return speaker == input.potId;
      // Only members taking part in this reply or handoff animate.
      return participating;
    case PotSurface.profile:
    case PotSurface.dm:
    case PotSurface.work:
    case PotSurface.handoff:
      return true;
  }
}

// ---------------------------------------------------------------------------
// Typing

class _TypingResolution {
  bool received = false;
  bool thinking = false;
  bool replying = false;
  bool blocked = false;
  bool participating = false;
}

bool _typingScopeMatches(PotStateInput input, PotTypingEvent event) {
  if (event.potId != input.potId) return false;
  if (input.replyId != null && event.replyId != input.replyId) return false;
  switch (input.surface) {
    case PotSurface.list:
    case PotSurface.profile:
      return true;
    case PotSurface.dm:
    case PotSurface.group:
      return input.threadId != null && event.threadId == input.threadId;
    case PotSurface.history:
    case PotSurface.work:
    case PotSurface.handoff:
      return false;
  }
}

_TypingResolution _resolveTyping(PotStateInput input, DateTime now) {
  final result = _TypingResolution();
  final seen = <String>{};
  final latestByReply = <String, PotTypingEvent>{};

  for (final raw in input.events) {
    if (raw is! PotTypingEvent) continue;
    if (raw.eventId.isEmpty) continue;
    if (raw.at.isAfter(now)) continue;
    if (!_typingScopeMatches(input, raw)) continue;
    if (!seen.add(raw.eventId)) continue;
    final current = latestByReply[raw.replyId];
    if (current == null ||
        raw.version > current.version ||
        (raw.version == current.version && !raw.at.isBefore(current.at))) {
      latestByReply[raw.replyId] = raw;
    }
  }

  for (final event in latestByReply.values) {
    if (_isExpired(event, now)) continue;
    switch (event.stage) {
      case PotTypingStage.received:
        result.received = true;
        result.participating = true;
      case PotTypingStage.thinking:
        result.thinking = true;
        result.participating = true;
      case PotTypingStage.replying:
        result.replying = true;
        result.participating = true;
      case PotTypingStage.ended:
      case PotTypingStage.cancelled:
        break;
      case PotTypingStage.refused:
      case PotTypingStage.failed:
        result.blocked = true;
    }
  }
  return result;
}

// ---------------------------------------------------------------------------
// Waiting

bool _waitingScopeMatches(
  PotStateInput input,
  PotWaitingEvent event, {
  required String? linkedWorkId,
  required Set<String> relatedWorkIds,
  required Map<String, PotHandoffEvent> confirmedHandoffs,
}) {
  if (event.potId != input.potId) return false;
  switch (input.surface) {
    case PotSurface.list:
    case PotSurface.profile:
      return true;
    case PotSurface.dm:
    case PotSurface.group:
      if (input.threadId == null) return false;
      if (event.threadId == input.threadId) return true;
      if (event.workId != null && relatedWorkIds.contains(event.workId)) {
        return true;
      }
      if (event.handoffId != null) {
        final handoff = confirmedHandoffs[event.handoffId];
        return handoff != null &&
            handoff.sourceThreadId == input.threadId &&
            handoff.toPotId == input.potId;
      }
      return false;
    case PotSurface.work:
      if (linkedWorkId != null && event.workId == linkedWorkId) return true;
      return input.handoffId != null && event.handoffId == input.handoffId;
    case PotSurface.handoff:
      return (input.handoffId != null && event.handoffId == input.handoffId) ||
          (linkedWorkId != null && event.workId == linkedWorkId);
    case PotSurface.history:
      return false;
  }
}

bool _resolveWaiting(
  PotStateInput input,
  DateTime now, {
  required String? linkedWorkId,
  required Set<String> relatedWorkIds,
  required Map<String, PotHandoffEvent> confirmedHandoffs,
}) {
  final seen = <String>{};
  final latestByScope = <String, PotWaitingEvent>{};

  for (final raw in input.events) {
    if (raw is! PotWaitingEvent) continue;
    if (raw.eventId.isEmpty) continue;
    if (raw.at.isAfter(now)) continue;
    if (!_waitingScopeMatches(
      input,
      raw,
      linkedWorkId: linkedWorkId,
      relatedWorkIds: relatedWorkIds,
      confirmedHandoffs: confirmedHandoffs,
    )) {
      continue;
    }
    if (!seen.add(raw.eventId)) continue;
    final scopeKey =
        '${raw.threadId ?? ''}\u0000${raw.workId ?? ''}\u0000${raw.handoffId ?? ''}';
    final current = latestByScope[scopeKey];
    if (current == null ||
        raw.version > current.version ||
        (raw.version == current.version && !raw.at.isBefore(current.at))) {
      latestByScope[scopeKey] = raw;
    }
  }

  for (final event in latestByScope.values) {
    if (_isExpired(event, now)) continue;
    if (event.waiting) return true;
  }
  return false;
}

// ---------------------------------------------------------------------------
// Work

class _WorkResolution {
  bool working = false;
  bool waiting = false;
  bool done = false;
  bool blocked = false;
}

String? _linkedWorkIdForInput(
  PotStateInput input,
  Map<String, PotHandoffEvent> confirmedHandoffs,
) {
  switch (input.surface) {
    case PotSurface.work:
      if (input.workId != null) return input.workId;
      if (input.handoffId != null) {
        return confirmedHandoffs[input.handoffId]?.workId;
      }
      return null;
    case PotSurface.handoff:
      if (input.handoffId == null) return null;
      return confirmedHandoffs[input.handoffId]?.workId;
    case PotSurface.list:
    case PotSurface.profile:
    case PotSurface.dm:
    case PotSurface.group:
    case PotSurface.history:
      return null;
  }
}

bool _workScopeMatches(
  PotStateInput input,
  PotWorkEvent event, {
  required String? linkedWorkId,
  required Set<String> relatedWorkIds,
}) {
  if (event.potId != input.potId) return false;
  switch (input.surface) {
    case PotSurface.list:
    case PotSurface.profile:
      return true;
    case PotSurface.dm:
    case PotSurface.group:
      if (input.threadId == null) return false;
      return event.threadId == input.threadId ||
          relatedWorkIds.contains(event.workId);
    case PotSurface.work:
    case PotSurface.handoff:
      // Work and handoff labels read only their linked work id.
      return linkedWorkId != null && event.workId == linkedWorkId;
    case PotSurface.history:
      return false;
  }
}

bool _workWithinDoneWindow(PotWorkEvent event, DateTime now) {
  if (event.at.isAfter(now)) return false;
  return now.isBefore(event.at.add(PircMotion.avatarPulse));
}

_WorkResolution _resolveWork(
  PotStateInput input,
  DateTime now, {
  required String? linkedWorkId,
  required Set<String> relatedWorkIds,
}) {
  final result = _WorkResolution();
  final seen = <String>{};
  final latestByWork = <String, PotWorkEvent>{};

  for (final raw in input.events) {
    if (raw is! PotWorkEvent) continue;
    if (raw.eventId.isEmpty) continue;
    if (raw.at.isAfter(now)) continue;
    if (!_workScopeMatches(
      input,
      raw,
      linkedWorkId: linkedWorkId,
      relatedWorkIds: relatedWorkIds,
    )) {
      continue;
    }
    if (!seen.add(raw.eventId)) continue;
    final current = latestByWork[raw.workId];
    if (current == null ||
        raw.version > current.version ||
        (raw.version == current.version && !raw.at.isBefore(current.at))) {
      latestByWork[raw.workId] = raw;
    }
  }

  // The whole-pot working status is only a list/profile fact.
  if ((input.surface == PotSurface.list ||
          input.surface == PotSurface.profile) &&
      input.status.working) {
    result.working = true;
  }

  for (final event in latestByWork.values) {
    if (_isExpired(event, now)) continue;
    switch (event.state) {
      case PotWorkState.running:
        result.working = true;
      case PotWorkState.waiting:
        result.waiting = true;
      case PotWorkState.completed:
        if (_workWithinDoneWindow(event, now)) result.done = true;
      case PotWorkState.failed:
      case PotWorkState.cancelled:
      case PotWorkState.unknown:
        result.blocked = true;
    }
  }
  return result;
}

// ---------------------------------------------------------------------------
// Handoffs

Map<String, PotHandoffEvent> _confirmedHandoffs(
  PotStateInput input,
  DateTime now,
) {
  final seen = <String>{};
  final latest = <String, PotHandoffEvent>{};

  for (final raw in input.events) {
    if (raw is! PotHandoffEvent) continue;
    if (raw.eventId.isEmpty) continue;
    if (raw.at.isAfter(now)) continue;
    if (!seen.add(raw.eventId)) continue;
    if (raw.status != PotHandoffStatus.confirmed) continue;
    final current = latest[raw.handoffId];
    if (current == null ||
        raw.version > current.version ||
        (raw.version == current.version && !raw.at.isBefore(current.at))) {
      latest[raw.handoffId] = raw;
    }
  }
  latest.removeWhere((_, event) => _isExpired(event, now));
  return latest;
}

class _HandoffResolution {
  bool received = false;
  bool participating = false;
}

_HandoffResolution _resolveHandoff(
  PotStateInput input,
  DateTime now, {
  required Map<String, PotHandoffEvent> confirmedHandoffs,
}) {
  final result = _HandoffResolution();

  if (input.surface == PotSurface.handoff) {
    final handoff = input.handoffId == null
        ? null
        : confirmedHandoffs[input.handoffId];
    if (handoff == null || input.potId != handoff.toPotId) {
      return result;
    }
    result.participating = true;
    if (_linkedWorkState(input, now, handoff.workId) == null) {
      result.received = true;
    }
    return result;
  }

  if (input.surface != PotSurface.dm && input.surface != PotSurface.group) {
    return result;
  }
  if (input.threadId == null) return result;

  for (final handoff in confirmedHandoffs.values) {
    if (handoff.sourceThreadId != input.threadId) continue;
    if (handoff.toPotId != input.potId) continue;
    result.participating = true;
    if (_linkedWorkState(input, now, handoff.workId) == null) {
      result.received = true;
    }
  }
  return result;
}

PotWorkEvent? _linkedWorkState(
  PotStateInput input,
  DateTime now,
  String workId,
) {
  final seen = <String>{};
  PotWorkEvent? latest;
  for (final raw in input.events) {
    if (raw is! PotWorkEvent) continue;
    if (raw.eventId.isEmpty) continue;
    if (raw.at.isAfter(now)) continue;
    if (raw.potId != input.potId) continue;
    if (raw.workId != workId) continue;
    if (!seen.add(raw.eventId)) continue;
    if (latest == null ||
        raw.version > latest.version ||
        (raw.version == latest.version && !raw.at.isBefore(latest.at))) {
      latest = raw;
    }
  }
  if (latest == null || _isExpired(latest, now)) return null;
  return latest;
}

// ---------------------------------------------------------------------------
// Expressions

bool _expressionSurfaceAllows(PotStateInput input) {
  switch (input.surface) {
    case PotSurface.dm:
    case PotSurface.group:
    case PotSurface.profile:
      return true;
    case PotSurface.list:
      // Quiet list never plays full expressions.
      return false;
    case PotSurface.history:
    case PotSurface.work:
    case PotSurface.handoff:
      return false;
  }
}

bool _expressionScopeMatches(PotStateInput input, PotExpressionEvent event) {
  if (event.potId != input.potId) return false;
  switch (input.surface) {
    case PotSurface.dm:
    case PotSurface.group:
      if (input.threadId == null || event.threadId != input.threadId) {
        return false;
      }
      if (input.replyId != null && event.replyId != input.replyId) {
        return false;
      }
      if (input.surface == PotSurface.group &&
          input.groupSpeakerPotId != null &&
          input.groupSpeakerPotId != input.potId) {
        return false;
      }
      return true;
    case PotSurface.profile:
      if (input.replyId != null && event.replyId != input.replyId) {
        return false;
      }
      return true;
    case PotSurface.list:
    case PotSurface.history:
    case PotSurface.work:
    case PotSurface.handoff:
      return false;
  }
}

bool _expressionTimeValid(PotExpressionEvent event, DateTime now) {
  if (now.isBefore(event.at)) return false;
  final maxEnd = event.at.add(potExpressionMaxDuration);
  final expiresAt = event.expiresAt;
  final end = expiresAt != null && expiresAt.isBefore(maxEnd)
      ? expiresAt
      : maxEnd;
  return now.isBefore(end);
}

bool _proactiveMoodAllowed(PotMood mood) => switch (mood) {
  PotMood.idle ||
  PotMood.received ||
  PotMood.thinking ||
  PotMood.replying ||
  PotMood.working => true,
  PotMood.waiting || PotMood.done || PotMood.paused || PotMood.off => false,
};

bool _expressionCandidateValid(
  PotStateInput input,
  PotExpressionEvent event, {
  required PotMood baseMood,
  required bool blockedByFailure,
}) {
  if (!PircPotGeometry.expressions.containsKey(event.expression)) {
    return false;
  }

  final mandatoryExpected = _defaultExpressionForTrigger[event.trigger.wireId];
  if (mandatoryExpected != null) {
    // A question triggers "?" and a failure that needs handling triggers "!".
    // These always apply and cannot be replaced by another expression.
    return event.expression == mandatoryExpected;
  }

  // Every other expression is proactive and limited to the spec whitelist.
  if (!_proactiveExpressionIds.contains(event.expression)) return false;
  if (input.proactiveExpressions != true) return false;
  final enabledAt = input.proactiveExpressionsEnabledAt;
  if (enabledAt == null) return false;
  if (!event.at.isAfter(enabledAt)) return false;
  if (blockedByFailure) return false;
  if (!_proactiveMoodAllowed(baseMood)) return false;
  return true;
}

PotExpressionEvent? _resolveExpression(
  PotStateInput input,
  DateTime now, {
  required PotMood baseMood,
  required bool blockedByFailure,
}) {
  if (!input.connected) return null;
  if (!_expressionSurfaceAllows(input)) return null;

  final seen = <String>{};
  PotExpressionEvent? latest;
  for (final raw in input.events) {
    if (raw is! PotExpressionEvent) continue;
    if (raw.eventId.isEmpty) continue;
    if (raw.potId != input.potId) continue;
    if (!seen.add(raw.eventId)) continue;
    if (raw.backfill) continue;
    if (raw.at.isAfter(now)) continue;
    if (!_expressionScopeMatches(input, raw)) continue;
    if (!_expressionCandidateValid(
      input,
      raw,
      baseMood: baseMood,
      blockedByFailure: blockedByFailure,
    )) {
      continue;
    }
    if (latest == null || !raw.at.isBefore(latest.at)) latest = raw;
  }
  if (latest == null) return null;

  // Latest-only: once the latest valid event has played or expired, older
  // events do not roll back into view.
  if (input.playedExpressionEventIds.contains(latest.eventId)) return null;
  if (!_expressionTimeValid(latest, now)) return null;
  return latest;
}

bool _isExpired(PotEvent event, DateTime now) {
  final expiresAt = event.expiresAt;
  return expiresAt != null && !now.isBefore(expiresAt);
}
