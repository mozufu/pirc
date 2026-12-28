import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../format.dart';
import '../work/work_data.dart';
import 'chat_data.dart';
import 'handoff_data.dart';
import 'pot_avatar_adapter.dart';
import 'thread_data.dart';
import 'work_card_state.dart';

/// The handoff labels under one message.
///
/// Labels are drawn only from this message's own `ThreadMessage.handovers`,
/// and only when the connection announces `features.messageHandovers` version
/// 1 or later; an older or missing capability shows nothing. It stays mounted
/// under every bubble so a handoff confirmed while the page is open can grow
/// from height 0 and fade in over 300 ms. Rows first built with labels
/// (history, a backfill page, scrolling back) and reduced or off motion show
/// them at the end state without replaying. Labels are keyed by handoff ID and
/// item, so a refreshed or backfilled page keeps the existing label instead of
/// adding a duplicate.
class MessageHandoffLabels extends ConsumerStatefulWidget {
  const MessageHandoffLabels({super.key, required this.message});

  final ThreadMessage message;

  @override
  ConsumerState<MessageHandoffLabels> createState() =>
      _MessageHandoffLabelsState();
}

class _MessageHandoffLabelsState extends ConsumerState<MessageHandoffLabels> {
  Set<String>? _seen;

  @override
  Widget build(BuildContext context) {
    // A standalone thread list without a connection has no capability: do
    // not build the connection provider just to read it.
    final hasConnection = ref.watch(connectionProvider.exists);
    final enabled =
        hasConnection &&
        ref.watch(
          connectionProvider.select(
            (status) =>
                messageHandoversSupported(status.connection?.capabilities),
          ),
        );
    if (!enabled) {
      _seen = null;
      return const SizedBox.shrink();
    }
    final entries = handoffLabelsForMessage(widget.message);
    final keys = {for (final entry in entries) entry.key};
    final added = <String>{};
    final seen = _seen;
    if (seen == null) {
      _seen = {...keys};
    } else {
      for (final entry in entries) {
        if (seen.contains(entry.key)) continue;
        added.add(entry.key);
      }
      _seen = {...keys};
    }
    if (entries.isEmpty) return const SizedBox.shrink();
    return Column(
      key: ValueKey('handoff-labels-${widget.message.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: PircSpacing.stackXs,
      children: [
        for (final (index, entry) in entries.indexed)
          _HandoffEntrance(
            key: ValueKey('handoff-entry-${entry.key}'),
            animate: added.contains(entry.key),
            child: Padding(
              // The bubble footer slot has no gap of its own, so the first
              // label carries the 4 px separation from the bubble. It is
              // inside the entrance so a live reveal grows from zero height.
              padding: EdgeInsets.only(
                top: index == 0 ? PircSpacing.stackXs : 0,
              ),
              child: HandoffLabel(
                key: ValueKey('handoff-label-${entry.key}'),
                entry: entry,
              ),
            ),
          ),
      ],
    );
  }
}

/// One confirmed handoff label: arrow, the receiver's 20 px avatar and name,
/// the work (or moved item) and its live state. A work label follows the same
/// [WorkCardState] resolution as the work card (live session status, then the
/// read-only run facts) and the shared [ResultIndicator]. A succeeded run is
/// a neutral completion, never a success check; an applied handover alone
/// never implies success.
///
/// The receiver's brief "received" acknowledgement times out on its own
/// timer, so it does not wait for an unrelated rebuild. Stopping never maps
/// to a running work fact, and a work re-handed to another pot no longer
/// applies to the old receiver.
class HandoffLabel extends ConsumerStatefulWidget {
  const HandoffLabel({super.key, required this.entry});

  final HandoffLabelEntry entry;

  @override
  ConsumerState<HandoffLabel> createState() => _HandoffLabelState();
}

class _HandoffLabelState extends ConsumerState<HandoffLabel> {
  bool _receivedExpired = false;
  Timer? _receivedTimer;

  @override
  void initState() {
    super.initState();
    _receivedTimer = Timer(PircMotion.react, () {
      if (!mounted) return;
      setState(() => _receivedExpired = true);
    });
  }

  @override
  void didUpdateWidget(covariant HandoffLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.handoverId != widget.entry.handoverId) {
      _receivedTimer?.cancel();
      _receivedExpired = false;
      _receivedTimer = Timer(PircMotion.react, () {
        if (!mounted) return;
        setState(() => _receivedExpired = true);
      });
    }
  }

  @override
  void dispose() {
    _receivedTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final pots = ref.watch(potsProvider).value ?? const <PotSummary>[];
    PotSummary? receiver;
    if (entry.toPot) {
      for (final pot in pots) {
        if (pot.id == entry.toPotId) {
          receiver = pot;
          break;
        }
      }
    }
    final now = ref.watch(clockProvider)();
    final runChecksSupported = ref.watch(
      knownCapabilitiesProvider.select(
        (capabilities) => capabilities?.supportsRunChecks ?? false,
      ),
    );
    PotWork? work;
    Session? session;
    WorkCardState? workState;
    if (entry.isWork) {
      final workValue = ref.watch(potWorkProvider(entry.ref));
      final sessionsValue = ref.watch(sessionsProvider);
      work = workValue.value;
      final belongsToReceiver =
          work != null &&
          (entry.toKind == 'user' ||
              (work.potId == entry.toPotId && work.state == 'open'));
      if (work != null && !belongsToReceiver) {
        // The work was re-handed to another pot or taken over; the old
        // receiver no longer owns its live state.
        workState = const WorkCardState(phase: WorkCardPhase.unknown);
      } else {
        if (work != null) {
          for (final candidate in sessionsValue.value ?? const <Session>[]) {
            if (candidate.id == work.sessionId) {
              session = candidate;
              break;
            }
          }
        }
        final liveStatus = session?.runStatus;
        final needsRun =
            sessionsValue.hasValue &&
            session != null &&
            (liveStatus == null || liveStatus.isEmpty);
        final AsyncValue<WorkRunFacts>? runValue = needsRun
            ? ref.watch(workRunFactsProvider(session.id))
            : null;
        final runLookup = WorkRunLookup.of(runValue, needed: needsRun);
        final sessionsResolved =
            sessionsValue.hasValue || sessionsValue.hasError;
        final loading =
            (workValue.isLoading && work == null) ||
            (sessionsValue.isLoading && !sessionsResolved);
        workState = resolveWorkCardState(
          liveStatus: liveStatus,
          run: runLookup.facts,
          waitingForRun: runLookup.loading,
          loading: loading,
          runChecksSupported: runChecksSupported,
        );
      }
    }
    final display = workState == null
        ? null
        : resolveWorkCardDisplay(workState, l10n);
    final phase = workState?.phase;
    final resultStatus = display?.resultStatus;
    final user = entry.toKind == 'user';
    final deletedReceiver = entry.receiverDeleted;
    final name = user
        ? l10n.chatAuthorYou
        : deletedReceiver
        ? (entry.toName ?? '')
        : (receiver?.name ?? '');
    final events = _avatarEvents(
      entry,
      receiver,
      now,
      receivedExpired: _receivedExpired,
      resultStatus: resultStatus,
      roundIdentity: display?.roundIdentity,
    );
    final checking = workState?.verification?.outcome == CheckOutcome.checking;
    final stateLabel = phase == null
        ? (user || deletedReceiver
              ? null
              : potAvatarStateLabel(l10n, PotMood.received))
        : switch (phase) {
            WorkCardPhase.loading => l10n.cardWorkResultUnknown,
            WorkCardPhase.queued => l10n.stateQueued,
            WorkCardPhase.running when checking =>
              display?.statusLabel ?? l10n.chatChecksChecking,
            WorkCardPhase.running => potAvatarStateLabel(l10n, PotMood.working),
            WorkCardPhase.waiting => potAvatarStateLabel(l10n, PotMood.waiting),
            WorkCardPhase.stopping => l10n.stateStopping,
            WorkCardPhase.completed =>
              display?.statusLabel ?? l10n.cardWorkRunFinished,
            WorkCardPhase.failed => l10n.cardWorkRunFailed,
            WorkCardPhase.cancelled =>
              workState?.runStatus == 'interrupted'
                  ? l10n.jobInterrupted
                  : l10n.statusStopped,
            WorkCardPhase.unknown => l10n.cardWorkResultUnknown,
          };
    final Widget? avatar;
    if (user) {
      avatar = Avatar.custom(
        name: l10n.chatAuthorYou,
        me: true,
        diameter: PircSize.avatarXs,
        fontSize: 11, // Avatar initial geometry, not a typography role.
      );
    } else if (receiver != null) {
      avatar = PotAvatarView(
        key: ValueKey('handoff-avatar-${entry.key}'),
        potId: receiver.id,
        name: receiver.name,
        avatarColor: receiver.avatarColor,
        appearance: receiver.appearance,
        surface: PotSurface.handoff,
        diameter: PircSize.avatarXs,
        image: watchAvatarImage(ref, receiver.avatarImage),
        facts: PotAvatarFacts(
          state: receiver.state,
          status: receiver.status,
          needsYou: receiver.needsYou,
        ),
        events: events,
        now: now,
        threadId: entry.threadId,
        workId: entry.isWork ? entry.ref : null,
        handoffId: entry.handoverId,
        background: colors['surface.page'],
        excludeSemantics: true,
      );
    } else if (deletedReceiver) {
      // The receiver pot was deleted: keep the label without an avatar or a
      // guessed identity.
      avatar = null;
    } else {
      // The receiver is not in the loaded pot list yet; keep the layout
      // without inventing an identity.
      avatar = const SizedBox.square(dimension: PircSize.avatarXs);
    }
    final roundIdentity = display?.roundIdentity;
    final Widget? status = resultStatus == null
        ? null
        : ResultIndicator(
            key: ValueKey(
              roundIdentity == null
                  ? 'handoff-result-${entry.key}'
                  : 'handoff-result-${entry.key}-$roundIdentity',
            ),
            status: resultStatus,
            size: ProgressRingSize.inline,
            semanticLabel: stateLabel,
          );
    final text = [
      if (name.isNotEmpty) name,
      if (stateLabel != null && stateLabel.isNotEmpty) stateLabel,
      if (entry.title.isNotEmpty) entry.title,
    ].join(', ');
    final titleSpan = entry.title.isEmpty
        ? ''
        : name.isEmpty
        ? entry.title
        : ' · ${entry.title}';
    return Semantics(
      container: true,
      label: text,
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 32),
        padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
        decoration: BoxDecoration(
          color: colors['surface.page'],
          borderRadius: BorderRadius.circular(PircRadius.md),
          border: Border.all(color: colors['line.default']),
        ),
        child: Row(
          spacing: PircSpacing.stackSm,
          children: [
            Icon(
              LucideIcons.arrowRight,
              size: 14,
              color: colors['text.secondary'],
            ),
            Expanded(
              child: Row(
                spacing: 6,
                children: [
                  ?avatar,
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          if (name.isNotEmpty)
                            TextSpan(
                              text: name,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: colors['text.primary'],
                              ),
                            ),
                          if (titleSpan.isNotEmpty) TextSpan(text: titleSpan),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: PircType.secondary.size,
                        height: 18 / PircType.secondary.size,
                        color: colors['text.secondary'],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ?status,
          ],
        ),
      ),
    );
  }

  static List<PotEvent> _avatarEvents(
    HandoffLabelEntry entry,
    PotSummary? receiver,
    DateTime now, {
    required bool receivedExpired,
    ResultStatus? resultStatus,
    String? roundIdentity,
  }) {
    if (receiver == null) return const [];
    final workStateEvent = entry.isWork && resultStatus != null
        ? switch (resultStatus) {
            ResultStatus.running => PotWorkState.running,
            ResultStatus.needsInput => PotWorkState.waiting,
            ResultStatus.completed ||
            ResultStatus.partial => PotWorkState.completed,
            ResultStatus.failed => PotWorkState.failed,
            ResultStatus.cancelled => PotWorkState.cancelled,
            // Stopping, loading and unknown are not running; stopping must
            // not keep the old owner breathing.
            _ => null,
          }
        : null;
    if (workStateEvent == null && receivedExpired) return const [];
    final nowMs = now.millisecondsSinceEpoch;
    final applied = entry.appliedAt;
    final at = DateTime.fromMillisecondsSinceEpoch(
      applied > 0 && applied <= nowMs ? applied : 0,
    );
    final events = <PotEvent>[
      PotHandoffEvent(
        eventId: 'handoff:${entry.handoverId}:${entry.kind}:${entry.ref}',
        at: at,
        handoffId: entry.handoverId,
        sourceThreadId: entry.threadId,
        sourceMessageId: entry.messageId,
        fromPotId: entry.fromPotId ?? '',
        toPotId: receiver.id,
        workId: entry.isWork ? entry.ref : '',
        status: PotHandoffStatus.confirmed,
        version: 1,
      ),
    ];
    if (workStateEvent != null) {
      events.add(
        PotWorkEvent(
          eventId:
              'handoff-work:${entry.handoverId}:${entry.ref}'
              '${roundIdentity == null ? '' : ':$roundIdentity'}',
          at: at,
          potId: receiver.id,
          threadId: entry.threadId,
          workId: entry.ref,
          state: workStateEvent,
          version: 1,
        ),
      );
    }
    return events;
  }
}

/// Height grow and fade over 300 ms (`enter`), or straight to the end under
/// reduced motion and when motion is off.
class _HandoffEntrance extends StatefulWidget {
  const _HandoffEntrance({
    super.key,
    required this.animate,
    required this.child,
  });

  final bool animate;
  final Widget child;

  @override
  State<_HandoffEntrance> createState() => _HandoffEntranceState();
}

class _HandoffEntranceState extends State<_HandoffEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _started = false;
  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = PircMotionPolicy.of(context);
    final first = !_started;
    _policy = next;
    if (first) {
      _started = true;
      if (!widget.animate) {
        _controller.value = 1;
      } else {
        final duration = next.snap(PircMotion.enter);
        if (duration == Duration.zero) {
          _controller.value = 1;
        } else {
          _controller.duration = duration;
          _controller.forward(from: 0);
        }
      }
    } else if (_controller.isAnimating && !next.isFull) {
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final curve = _policy.snapCurve(PircMotion.enterCurve);
        final t = curve
            .transform(_controller.value.clamp(0.0, 1.0))
            .clamp(0.0, 1.0);
        return ClipRect(
          child: Align(
            alignment: Alignment.topLeft,
            heightFactor: t,
            child: Opacity(opacity: t, child: child),
          ),
        );
      },
    );
  }
}
