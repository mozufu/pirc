import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../reason_words.dart';
import '../../l10n/app_localizations.dart';
import 'pot_sign.dart';
import 'thread_data.dart';
import 'thread_replies.dart';

/// A pot's reply shows its dots from the moment the pot has the message until
/// its answer is there, also while it uses tools or has said something on the
/// way.
class ReplyPresentation {
  const ReplyPresentation({
    this.current,
    this.typing = const [],
    this.notices = const {},
    this.waiting = const {},
    this.sign,
  });

  final ThreadReply? current;
  final List<ThreadReply> typing;
  final Map<String, List<String>> notices;

  /// What the messages not yet with their pot say, by message ID, and
  /// whether each can be taken back. One that is [notSent] goes back into the
  /// message box.
  final Map<String, ({String text, bool canTakeBack, bool notSent})> waiting;

  /// What the pot of a direct chat shows for a moment on its avatar.
  final PotSign? sign;

  List<PotTypingEvent> events(DateTime now) {
    final reply = current;
    if (reply == null) return const [];
    // Nobody knows yet that the pot has the message.
    if (reply.checking) return const [];
    // Its question says what it waits for.
    if (reply.asking) return const [];
    final stage = switch (reply.phase) {
      ReplyPhase.received => PotTypingStage.received,
      ReplyPhase.thinking => PotTypingStage.thinking,
      ReplyPhase.replying when typing.contains(reply) =>
        PotTypingStage.replying,
      _ => null,
    };
    if (stage == null) return const [];
    return [
      PotTypingEvent(
        eventId: '${reply.id}:${reply.version}',
        at: now,
        threadId: reply.threadId,
        potId: reply.potId,
        replyId: reply.id,
        version: reply.version,
        stage: stage,
      ),
    ];
  }
}

ReplyPresentation watchReplies(
  WidgetRef ref,
  ThreadView view,
  AppLocalizations l10n,
  String Function(String) nameOf,
) {
  final thread = view.thread;
  if (thread == null || (!thread.isDirect && !thread.isGroup)) {
    return const ReplyPresentation();
  }
  final rounds = ref.watch(threadRepliesProvider(thread.id));
  return presentReplies(thread, view.messages, rounds, l10n, nameOf);
}

ReplyPresentation presentReplies(
  PotThread thread,
  List<ThreadMessage> messages,
  List<ThreadReply> rounds,
  AppLocalizations l10n,
  String Function(String) nameOf,
) {
  if (rounds.isEmpty) return const ReplyPresentation();
  final typing = <ThreadReply>[];
  final notices = <String, List<String>>{};
  ThreadReply? current;
  final paused = <String, List<String>>{};
  final busy = <String, List<String>>{};
  final joined = <String>{};
  final hostAway = <String>{};
  final checking = <String>{};
  final short = <String>{};
  final notSent = <String>{};
  // Snapshots are oldest first. A queued wake must never displace a run
  // that is already in flight, including a pending stop.
  for (final reply in rounds) {
    if (reply.threadId != thread.id) continue;
    if (reply.phase.isOpen) {
      if (!thread.pots.contains(reply.potId)) continue;
      // Nothing is happening for a waiting message: no dots and no stop.
      if (reply.waiting != null) {
        final trigger = reply.triggerMessageId;
        if (trigger == null) continue;
        if (reply.waiting == 'host_away') {
          hostAway.add(trigger);
        } else if (reply.waiting == 'budget') {
          short.add(trigger);
        } else {
          (paused[trigger] ??= []).add(nameOf(reply.potId));
        }
        continue;
      }
      if (reply.busyElsewhere) {
        if (reply.triggerMessageId case final trigger?) {
          (busy[trigger] ??= []).add(nameOf(reply.potId));
        }
        continue;
      }
      if (reply.joined) {
        if (reply.triggerMessageId case final trigger?) joined.add(trigger);
      }
      if (reply.checking) {
        if (reply.triggerMessageId case final trigger?) checking.add(trigger);
      }
      if (thread.isDirect &&
          (current == null ||
              (current.phase == ReplyPhase.received &&
                  reply.phase != ReplyPhase.received))) {
        current = reply;
      }
      if (reply.phase != ReplyPhase.stopping &&
          !reply.asking &&
          !reply.checking) {
        typing.add(reply);
      }
      continue;
    }
    // The Gateway posts its own system messages for stopped and failed
    // runs. Delivery failures instead live on the reply itself, including
    // when the pot left the group while its wake was queued.
    final trigger = reply.triggerMessageId;
    if (trigger == null) continue;
    if (reply.notSent) notSent.add(trigger);
    final failedDelivery =
        reply.phase == ReplyPhase.failed && reply.startedAt == null;
    if (!failedDelivery && reply.phase != ReplyPhase.refused) continue;
    final reason = reply.reason ?? '';
    final name = nameOf(reply.potId);
    (notices[trigger] ??= []).add(
      reason.isEmpty
          ? l10n.replyFailed(name)
          : l10n.threadRefused(name, replyReason(l10n, reason)),
    );
  }
  if (typing.isNotEmpty) {
    // One that waits behind the pot's present reply is not with it yet.
    typing.removeWhere(
      (reply) =>
          reply.phase == ReplyPhase.received &&
          rounds.any(
            (other) =>
                other.threadId == reply.threadId &&
                other.potId == reply.potId &&
                other.phase.isOpen &&
                other.phase != ReplyPhase.received,
          ),
    );
    // A message of the round that its snapshot does not name yet can be the
    // answer: the messages were read after the replies. One the snapshot of an
    // open round names was sent on the way.
    typing.removeWhere(
      (reply) => messages.any(
        (message) =>
            message.fromPot &&
            message.wakeId == reply.id &&
            !reply.messageIds.contains(message.id),
      ),
    );
  }
  // The newest round that is settled, and only while nothing else goes on.
  final told = current ?? (thread.isDirect ? rounds.lastOrNull : null);
  final trigger = told == null || told.threadId != thread.id
      ? null
      : told.phase.isOpen && told.asking
      ? PotExpressionTrigger.asksYou
      : told.phase == ReplyPhase.failed
      ? PotExpressionTrigger.failedNeedsYou
      : null;
  return ReplyPresentation(
    current: current,
    sign: trigger == null
        ? null
        : (
            threadId: thread.id,
            potId: told!.potId,
            replyId: told.id,
            trigger: trigger,
          ),
    typing: typing,
    notices: notices,
    waiting: {
      for (final trigger in joined)
        trigger: (text: l10n.threadJoined, canTakeBack: false, notSent: false),
      for (final trigger in checking)
        trigger: (
          text: l10n.threadChecking,
          canTakeBack: false,
          notSent: false,
        ),
      for (final MapEntry(:key, :value) in paused.entries)
        key: (
          text: l10n.threadWaitingPaused(value.join(l10n.potListSeparator)),
          canTakeBack: true,
          notSent: false,
        ),
      for (final MapEntry(:key, :value) in busy.entries)
        key: (
          text: l10n.threadWaitingBusy(value.join(l10n.potListSeparator)),
          canTakeBack: true,
          notSent: false,
        ),
      for (final trigger in short)
        trigger: (
          text: l10n.threadWaitingBudget,
          canTakeBack: true,
          notSent: false,
        ),
      for (final trigger in hostAway)
        trigger: (
          text: l10n.threadWaitingHost,
          canTakeBack: true,
          notSent: false,
        ),
      for (final trigger in notSent)
        trigger: (text: l10n.sendNotSent, canTakeBack: true, notSent: true),
    },
  );
}
