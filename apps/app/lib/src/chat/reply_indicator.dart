import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../work/work_data.dart';
import 'chat_data.dart';
import 'chat_list_screen.dart';
import 'pot_avatar_adapter.dart';

/// The three-dot reply indicator of a conversation or group.
///
/// The caller passes the reply rounds that are currently eligible to show
/// (already filtered for capacity, expiry, formal messages and own account),
/// oldest first. This widget owns the per-reply-ID 250 ms show threshold so a
/// fast reply that is already settled, cancelled or invalidated never flashes
/// the three dots. It must stay mounted at the tail of the message list even
/// when [replies] is empty; timers are bound to reply IDs and cancelled when a
/// round ends or the widget is disposed.
///
/// A direct message shows the 62 x 40 three-dot bubble. A group aggregates
/// rounds by pot in stable join order, shows up to three 28 px avatars plus
/// `+N`, and opens a live list of the replying members in the shared pirc
/// sheet. Only real pot data from `potsProvider` is shown; a pot that cannot
/// be resolved gets no invented identity.
class ReplyIndicator extends ConsumerStatefulWidget {
  const ReplyIndicator({
    super.key,
    required this.replies,
    required this.group,
    this.stopping = false,
  });

  /// A direct stop replaces the dots immediately, even before their delay.
  final bool stopping;

  /// Eligible replying rounds, oldest first. Multiple rounds of the same pot
  /// are aggregated into one member.
  final List<ThreadReply> replies;

  /// True in a group conversation, where replying members are shown beside
  /// the dots and tapping opens the member sheet.
  final bool group;

  @override
  ConsumerState<ReplyIndicator> createState() => _ReplyIndicatorState();
}

/// The group avatar join pop from the F prototype (§6.3 / flutter-F §5.9).
const Duration _avatarJoinDuration = Duration(milliseconds: 360);

/// One pot currently replying, with all of its live rounds in this thread.
@immutable
class _ReplyingMember {
  const _ReplyingMember({required this.pot, required this.replies});

  final PotSummary pot;
  final List<ThreadReply> replies;
}

class _ReplyIndicatorState extends ConsumerState<ReplyIndicator>
    with SingleTickerProviderStateMixin {
  static const double _avatarOverlap = 7;

  late final AnimationController _dots = AnimationController(
    vsync: this,
    duration: PircMotion.typingDots,
  );

  final Map<String, Timer> _timers = <String, Timer>{};
  final Set<String> _readyIds = <String>{};
  // Insertion-ordered: the stable join order of replying pots.
  final Set<String> _readyPots = <String>{};

  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  bool _visibleNow = false;
  bool _dotsSyncScheduled = false;

  List<_ReplyingMember> _lastBuiltMembers = const <_ReplyingMember>[];
  final ValueNotifier<List<_ReplyingMember>> _sheetMembers =
      ValueNotifier<List<_ReplyingMember>>(const <_ReplyingMember>[]);
  bool _memberSyncScheduled = false;
  bool _sheetOpen = false;
  bool _sheetClosing = false;
  bool _notifierDisposed = false;
  bool _disposed = false;
  ModalRoute<dynamic>? _sheetRoute;
  Future<void>? _sheetFuture;

  @override
  void initState() {
    super.initState();
    _syncTimers();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _policy = PircMotionPolicy.of(context);
    _syncDots();
  }

  @override
  void didUpdateWidget(covariant ReplyIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTimers();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _dots.dispose();
    final route = _sheetRoute;
    if (!_sheetClosing && route != null && route.isActive) {
      _sheetClosing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _dismissRoute(route));
    } else if (!_sheetOpen && route == null) {
      _disposeSheetMembers();
    }
    super.dispose();
  }

  void _syncTimers() {
    final replies = widget.stopping ? const <ThreadReply>[] : widget.replies;
    final ids = <String>{for (final reply in replies) reply.id};
    // Only overlapping rounds share a visible indicator. One snapshot
    // may end a round and introduce a new one for the very same pot.
    final continuing = {
      for (final reply in replies)
        if (_readyIds.contains(reply.id) || _timers.containsKey(reply.id))
          reply.potId,
    };
    for (final id in _timers.keys.toList()) {
      if (!ids.contains(id)) _timers.remove(id)?.cancel();
    }
    _readyIds.removeWhere((id) => !ids.contains(id));
    _readyPots.retainAll(continuing);

    var prefetched = false;
    for (final reply in replies) {
      if (_readyIds.contains(reply.id) || _timers.containsKey(reply.id)) {
        continue;
      }
      if (!prefetched) {
        // Have the real pot identities ready when the threshold elapses.
        ref.read(potsProvider);
        prefetched = true;
      }
      final id = reply.id;
      final potId = reply.potId;
      _timers[id] = Timer(PircThresholds.replyShow, () {
        _timers.remove(id);
        if (!mounted ||
            _disposed ||
            !widget.replies.any((reply) => reply.id == id)) {
          return;
        }
        _readyIds.add(id);
        if (_readyPots.add(potId)) setState(() {});
      });
    }
  }

  List<PotEvent> _typingEvents(List<ThreadReply> replies) => <PotEvent>[
    for (final reply in replies)
      if (reply.id.isNotEmpty)
        PotTypingEvent(
          eventId: reply.id,
          at: DateTime.fromMillisecondsSinceEpoch(0),
          potId: reply.potId,
          threadId: reply.threadId,
          replyId: reply.id,
          stage: PotTypingStage.replying,
          triggerMessageId: reply.triggerMessageId,
          messageIds: reply.messageIds,
          version: reply.version,
        ),
  ];

  bool _sameMembers(List<_ReplyingMember> a, List<_ReplyingMember> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i];
      final right = b[i];
      if (!identical(left.pot, right.pot) ||
          left.replies.length != right.replies.length) {
        return false;
      }
      for (var j = 0; j < left.replies.length; j++) {
        final l = left.replies[j];
        final r = right.replies[j];
        if (l.id != r.id ||
            l.version != r.version ||
            l.threadId != r.threadId) {
          return false;
        }
      }
    }
    return true;
  }

  void _scheduleMemberSync() {
    if (_memberSyncScheduled || _disposed) return;
    _memberSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _memberSyncScheduled = false;
      if (_disposed || _notifierDisposed) return;
      _syncMembers();
    });
  }

  void _syncMembers() {
    final next = _lastBuiltMembers;
    if (next.isEmpty) {
      if (_sheetOpen) {
        _closeSheet();
        return;
      }
      if (_sheetMembers.value.isNotEmpty) {
        _sheetMembers.value = const <_ReplyingMember>[];
      }
      return;
    }
    if (!_sameMembers(_sheetMembers.value, next)) {
      _sheetMembers.value = List<_ReplyingMember>.unmodifiable(next);
    }
  }

  void _scheduleDotsSync() {
    if (_dotsSyncScheduled || _disposed) return;
    _dotsSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dotsSyncScheduled = false;
      if (_disposed || !mounted) return;
      _syncDots();
    });
  }

  void _syncDots() {
    if (_disposed || !mounted) return;
    if (_visibleNow && _policy.allowsLoops) {
      if (!_dots.isAnimating) _dots.repeat();
    } else {
      if (_dots.isAnimating) _dots.stop();
      if (_dots.value != 0) _dots.value = 0;
    }
  }

  void _disposeSheetMembers() {
    if (_notifierDisposed) return;
    _notifierDisposed = true;
    _sheetMembers.dispose();
  }

  void _bindSheetRoute(ModalRoute<dynamic> route) {
    if (identical(_sheetRoute, route)) return;
    _sheetRoute = route;
    route.completed.whenComplete(() {
      if (identical(_sheetRoute, route)) {
        _sheetRoute = null;
        _sheetOpen = false;
        _sheetClosing = false;
      }
      if (_disposed) _disposeSheetMembers();
    }).ignore();
  }

  void _dismissRoute(ModalRoute<dynamic> route) {
    if (!route.isActive) return;
    final navigator = route.navigator;
    if (navigator == null || !navigator.mounted) return;
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  void _openSheet() {
    if (_disposed || _sheetOpen || _sheetClosing) return;
    final members = _lastBuiltMembers;
    if (members.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    if (!_sameMembers(_sheetMembers.value, members)) {
      _sheetMembers.value = List<_ReplyingMember>.unmodifiable(members);
    }
    _sheetOpen = true;
    _sheetClosing = false;
    _sheetRoute = null;
    final future = showPircSheet<void>(
      context,
      grouped: true,
      routeSettings: const RouteSettings(name: 'reply-participants'),
      titleBuilder: (context) => AppLocalizations.of(context).replyingTitle,
      semanticLabel: l10n.replyingTitle,
      contentPadding: const EdgeInsets.only(bottom: PircSpacing.stackXl),
      builder: (sheetContext) {
        final route = ModalRoute.of(sheetContext);
        if (route != null) {
          _bindSheetRoute(route);
          if (_disposed && !_sheetClosing) {
            _sheetClosing = true;
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _dismissRoute(route),
            );
          } else if (!_disposed &&
              !_sheetClosing &&
              _sheetOpen &&
              _lastBuiltMembers.isEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!_disposed) _closeSheet();
            });
          }
        }
        return ValueListenableBuilder<List<_ReplyingMember>>(
          valueListenable: _sheetMembers,
          builder: (context, current, _) => GroupedList(
            key: const ValueKey('reply-participants-sheet'),
            children: [
              for (final member in current)
                GroupedRow(
                  key: ValueKey('reply-participant-${member.pot.id}'),
                  leading: PotAvatar(
                    pot: member.pot,
                    size: AvatarSize.md,
                    surface: PotSurface.group,
                    events: _typingEvents(member.replies),
                    threadId: member.replies.first.threadId,
                    excludeSemantics: true,
                  ),
                  title: member.pot.name,
                ),
            ],
          ),
        );
      },
    );
    _sheetFuture = future;
    future.whenComplete(() {
      if (identical(_sheetFuture, future)) {
        _sheetFuture = null;
        if (_sheetOpen) _sheetClosing = true;
      }
      if (_disposed && _sheetRoute == null) _disposeSheetMembers();
    }).ignore();
  }

  void _closeSheet() {
    if (_disposed || !_sheetOpen || _sheetClosing) return;
    final route = _sheetRoute;
    if (route == null || !route.isActive) return;
    _sheetClosing = true;
    _dismissRoute(route);
  }

  Widget _typingBubble(BuildContext context, {required bool animated}) {
    final colors = PircColorTokens.of(context);
    return Container(
      key: const ValueKey('reply-bubble'),
      constraints: const BoxConstraints(
        minWidth: PircSize.typingBubbleMinWidth,
        minHeight: PircSize.typingBubbleHeight,
        maxHeight: PircSize.typingBubbleHeight,
      ),
      decoration: BoxDecoration(
        color: colors['surface.subtle'],
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(PircRadius.bubble),
          topRight: Radius.circular(PircRadius.bubble),
          bottomRight: Radius.circular(PircRadius.bubble),
          bottomLeft: Radius.circular(PircRadius.bubbleTail),
        ),
      ),
      child: _TypingDots(animation: _dots, animated: animated),
    );
  }

  Widget _memberAvatar(BuildContext context, _ReplyingMember member) {
    final colors = PircColorTokens.of(context);
    return SizedBox.square(
      dimension: AvatarSize.sm.diameter,
      child: PotAvatarView(
        potId: member.pot.id,
        name: member.pot.name,
        avatarColor: member.pot.avatarColor,
        appearance: member.pot.appearance,
        surface: PotSurface.group,
        size: AvatarSize.sm,
        image: watchAvatarImage(ref, member.pot.avatarImage),
        facts: PotAvatarFacts(
          state: member.pot.state,
          status: member.pot.status,
          needsYou: member.pot.needsYou,
        ),
        events: _typingEvents(member.replies),
        threadId: member.replies.first.threadId,
        background: colors['surface.page'],
        ring: true,
        excludeSemantics: true,
      ),
    );
  }

  Widget _avatarStack(BuildContext context, List<_ReplyingMember> members) {
    final policy = PircMotionPolicy.of(context);
    final duration = policy.isFull ? PircMotion.exit : Duration.zero;
    final curve = policy.transitionCurve(PircMotion.ease);
    final shown = members.take(3).toList(growable: false);
    final extra = members.length - shown.length;
    final count = shown.length + (extra > 0 ? 1 : 0);
    final step = AvatarSize.sm.diameter - _avatarOverlap;
    final width = AvatarSize.sm.diameter + step * (count - 1);
    return AnimatedContainer(
      key: const ValueKey('reply-avatars'),
      duration: duration,
      curve: curve,
      width: width,
      height: AvatarSize.sm.diameter,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < shown.length; i++)
            AnimatedPositioned(
              key: ValueKey('reply-avatar-slot-${shown[i].pot.id}'),
              duration: duration,
              curve: curve,
              left: i * step,
              top: 0,
              width: AvatarSize.sm.diameter,
              height: AvatarSize.sm.diameter,
              child: _PopIn(
                key: ValueKey('reply-avatar-${shown[i].pot.id}'),
                child: _memberAvatar(context, shown[i]),
              ),
            ),
          if (extra > 0)
            AnimatedPositioned(
              key: const ValueKey('reply-overflow-slot'),
              duration: duration,
              curve: curve,
              left: shown.length * step,
              top: 0,
              width: AvatarSize.sm.diameter,
              height: AvatarSize.sm.diameter,
              child: _PopIn(
                key: const ValueKey('reply-overflow-pop'),
                child: _OverflowBadge(count: extra),
              ),
            ),
        ],
      ),
    );
  }

  Widget _dm(BuildContext context, String label, bool animate) => Semantics(
    key: const ValueKey('reply-indicator'),
    container: true,
    liveRegion: true,
    label: label,
    excludeSemantics: true,
    child: Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      heightFactor: 1,
      child: _typingBubble(context, animated: animate),
    ),
  );

  Widget _group(
    BuildContext context,
    List<_ReplyingMember> members,
    String label,
    bool animate,
  ) {
    final colors = PircColorTokens.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      heightFactor: 1,
      child: Semantics(
        key: const ValueKey('reply-indicator'),
        container: true,
        button: true,
        liveRegion: true,
        label: label,
        onTap: _openSheet,
        excludeSemantics: true,
        child: InkWell(
          onTap: _openSheet,
          borderRadius: BorderRadius.circular(PircRadius.xl),
          hoverColor: colors['fill.hover'],
          splashColor: colors['fill.hoverStrong'],
          highlightColor: colors['fill.hoverStrong'],
          focusColor: colors['fill.hover'],
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: PircSize.touchTargetMin,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              heightFactor: 1,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                spacing: PircSpacing.stackSm,
                children: [
                  _avatarStack(context, members),
                  _typingBubble(context, animated: animate),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<_ReplyingMember> _members() {
    if (_readyPots.isEmpty) return const <_ReplyingMember>[];
    final pots = ref.watch(potsProvider).value ?? const <PotSummary>[];
    if (pots.isEmpty) return const <_ReplyingMember>[];
    final potsById = <String, PotSummary>{for (final pot in pots) pot.id: pot};
    final repliesByPot = <String, List<ThreadReply>>{};
    for (final reply in widget.replies) {
      if (_readyPots.contains(reply.potId)) {
        repliesByPot.putIfAbsent(reply.potId, () => <ThreadReply>[]).add(reply);
      }
    }
    final members = <_ReplyingMember>[];
    for (final potId in _readyPots) {
      final pot = potsById[potId];
      final replies = repliesByPot[potId];
      if (pot != null && replies != null && replies.isNotEmpty) {
        members.add(_ReplyingMember(pot: pot, replies: replies));
      }
    }
    return members;
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    _policy = policy;
    final members = _members();
    if (!_sameMembers(_lastBuiltMembers, members)) {
      _lastBuiltMembers = members;
      _scheduleMemberSync();
    }
    final visible = members.isNotEmpty;
    if (visible != _visibleNow) {
      _visibleNow = visible;
      _scheduleDotsSync();
    }
    if (widget.stopping) {
      return Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: PircSize.typingBubbleHeight,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                AppLocalizations.of(context).replyStopping,
                style: TextStyle(
                  color: PircColorTokens.of(context)['text.secondary'],
                  fontSize: PircType.secondary.size,
                  height: 18 / PircType.secondary.size,
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (!visible) {
      return const SizedBox.shrink(key: ValueKey('reply-indicator-empty'));
    }
    final l10n = AppLocalizations.of(context);
    final names = members
        .map((member) => member.pot.name)
        .join(l10n.potListSeparator);
    final label = l10n.replyingNames(names);
    final animate = policy.allowsLoops;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: widget.group
          ? _group(context, members, label, animate)
          : _dm(context, label, animate),
    );
  }
}

class _TypingDots extends StatelessWidget {
  const _TypingDots({required this.animation, required this.animated});

  final Animation<double> animation;
  final bool animated;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final color = colors['text.secondary'];
    final dot = PircSize.typingDotDiameter;
    final gap = PircSize.typingDotGap;
    final maxRise = PircSize.typingDotRise;
    final rest = PircGeometry.typingDotRestOpacity;
    final peak = PircGeometry.typingDotPeakOpacity;
    // The prototype keeps static dots at 70 %; the two tokens average 72.5 %.
    final still = (rest + peak) / 2;
    final stagger =
        PircMotion.typingDotStagger.inMicroseconds /
        PircMotion.typingDots.inMicroseconds;

    double liftFor(int i, double phase) {
      if (!animated) return 0;
      final shifted = phase - i * stagger;
      final p = shifted - shifted.floorToDouble();
      if (p < .3) return Curves.easeInOut.transform(p / .3);
      if (p < .6) return 1 - Curves.easeInOut.transform((p - .3) / .3);
      return 0;
    }

    Widget dotAt(int i, double phase) {
      final lift = liftFor(i, phase);
      final opacity = animated ? rest + (peak - rest) * lift : still;
      return Opacity(
        key: ValueKey('reply-dot-$i'),
        opacity: opacity.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, -maxRise * lift),
          child: SizedBox.square(
            dimension: dot,
            child: DecoratedBox(
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ),
        ),
      );
    }

    Widget row(double phase) => Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) SizedBox(width: gap),
          dotAt(i, phase),
        ],
      ],
    );

    if (!animated) return row(0);
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) => row(animation.value),
    );
  }
}

/// Pops a newly joined group avatar in (0.4 -> 1.12 -> 1 over 360 ms with
/// the spring curve). Reduced motion fades only; off shows the end state.
class _PopIn extends StatefulWidget {
  const _PopIn({super.key, required this.child});

  final Widget child;

  @override
  State<_PopIn> createState() => _PopInState();
}

class _PopInState extends State<_PopIn> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _avatarJoinDuration,
    animationBehavior: AnimationBehavior.preserve,
  );
  late PircMotionPolicy _policy;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    if (!_started) {
      _started = true;
      _policy = policy;
      _controller.duration = policy.isFull
          ? _avatarJoinDuration
          : policy.fadeDuration;
      if (policy.isOff) {
        _controller.value = 1;
      } else {
        _controller.forward(from: 0);
      }
      return;
    }
    final changed = _policy != policy;
    _policy = policy;
    if (changed) {
      // A midway preference change shows the latest facts without a replay.
      _controller
        ..stop()
        ..value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _scaleAt(double t) {
    final v = t.clamp(0.0, 1.0);
    if (v <= 0) return 0.4;
    if (v < 0.7) {
      final u = PircMotion.springCurve.transform((v / 0.7).clamp(0.0, 1.0));
      return 0.4 + (1.12 - 0.4) * u;
    }
    final u = PircMotion.springCurve.transform(
      ((v - 0.7) / 0.3).clamp(0.0, 1.0),
    );
    return 1.12 + (1.0 - 1.12) * u;
  }

  double _opacityAt(double t) {
    final v = t.clamp(0.0, 1.0);
    if (v >= 0.7) return 1;
    return PircMotion.springCurve
        .transform((v / 0.7).clamp(0.0, 1.0))
        .clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final policy = _policy;
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = _controller.value;
        final opacity = policy.isOff
            ? 1.0
            : policy.isFull
            ? _opacityAt(t)
            : t.clamp(0.0, 1.0);
        final scale = policy.isFull ? _scaleAt(t) : 1.0;
        return Opacity(
          opacity: opacity,
          child: Transform.scale(scale: scale, child: child),
        );
      },
    );
  }
}

class _OverflowBadge extends StatelessWidget {
  const _OverflowBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Container(
      key: const ValueKey('reply-overflow'),
      width: AvatarSize.sm.diameter,
      height: AvatarSize.sm.diameter,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors['surface.subtle'],
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: colors['surface.page'], spreadRadius: 2)],
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '+$count',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: PircType.captionSmall.size,
            height: 16 / PircType.captionSmall.size,
            fontWeight: FontWeight.w600,
            color: colors['text.secondary'],
          ),
        ),
      ),
    );
  }
}
