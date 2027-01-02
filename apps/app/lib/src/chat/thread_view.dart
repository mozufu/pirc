import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show Listenable, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../composer/composer_input.dart';
import '../expanded_draft.dart';
import '../format.dart';
import '../known_text.dart';
import '../ime_anchor.dart';
import '../linked_text.dart';
import '../message_search.dart';
import '../message_share.dart';
import 'cut_message.dart';
import 'handoff_label.dart';
import 'reply_indicator.dart';
import 'reply_presentation.dart';
import 'thread_cards.dart';
import 'thread_data.dart';
import 'thread_reading.dart';
import '../window_resize.dart';
import '../copy.dart';
import '../platform/files.dart';
import '../work/composer/attachment_input.dart';
import '../work/composer/attachments.dart';
import 'message_files.dart';

/// The messages of a pot conversation or a group (`e-thread`), newest at
/// the bottom: the user's bubbles on the right without an avatar, the
/// pots' on the left with theirs, system messages as notices and their
/// cards indented under the bubbles. Scrolling up loads older pages; the
/// newest message on screen reports [onNewestShown].
class ThreadMessageList extends ConsumerStatefulWidget {
  const ThreadMessageList({
    super.key,
    required this.view,
    this.replies = const ReplyPresentation(),
    required this.avatarOf,
    required this.onLoadOlder,
    required this.onNewestShown,
    this.nameOf,
    this.hostLabelOf,
    this.mineTextOf,
    this.bubbleOf,
    this.onTakeBack,
    this.onPutBack,
  });

  /// Takes back a waiting message of the user (throws when it fails).
  final Future<void> Function(String messageId)? onTakeBack;

  /// Takes one that was not sent back into the message box.
  final Future<void> Function(ThreadMessage message)? onPutBack;

  final ThreadView view;
  final ReplyPresentation replies;

  /// A point of view (E18–E20) builds every author's bubble itself and is
  /// read only: system messages and cards show as notices, without
  /// buttons. Null keeps the conversation's bubbles and live cards.
  ///
  /// The second argument is the handoff label footer for a message that
  /// carries confirmed handovers, or null when it has none. The bubble
  /// places it below its body outside the collapsed fold (`Bubble.footer`).
  final Widget Function(ThreadMessage message, Widget? footer)? bubbleOf;

  /// The avatar of a pot's message (28).
  final Widget Function(ThreadMessage message) avatarOf;

  /// The name above a pot's bubble (groups); null shows none.
  final String? Function(ThreadMessage message)? nameOf;

  /// The host's tag beside its name (groups); null shows none.
  final String? Function(ThreadMessage message)? hostLabelOf;

  /// The text of the user's bubble (a [String] or an [InlineSpan], the
  /// group's mentions in front); by default the message's body.
  final Object Function(ThreadMessage message)? mineTextOf;
  final VoidCallback onLoadOlder;
  final VoidCallback onNewestShown;

  @override
  ConsumerState<ThreadMessageList> createState() => _ThreadMessageListState();
}

/// A date line or a message in reverse display order (newest first).
class _ThreadEntry {
  const _ThreadEntry.day(this.message) : isDay = true;
  const _ThreadEntry.message(this.message) : isDay = false;

  final ThreadMessage message;
  final bool isDay;
}

/// How close to an end counts as being there.
const _nearEnd = 48.0;

/// The reverse list measures offsets from the bottom. When the reader is
/// looking at history, inserting or retracting the dots below the viewport
/// must not move the message being read, even for one frame.
class _ReplyTail extends SingleChildRenderObjectWidget {
  const _ReplyTail({super.key, required super.child});

  @override
  RenderSliverToBoxAdapter createRenderObject(BuildContext context) =>
      _RenderReplyTail();
}

class _RenderReplyTail extends RenderSliverToBoxAdapter {
  double? _previousExtent;

  @override
  void performLayout() {
    super.performLayout();
    final extent = geometry!.scrollExtent;
    final previous = _previousExtent;
    _previousExtent = extent;
    if (previous != null &&
        previous != extent &&
        constraints.scrollOffset > _nearEnd &&
        constraints.scrollOffset >= previous) {
      geometry = SliverGeometry(scrollOffsetCorrection: extent - previous);
    }
  }
}

typedef _ThreadRowBuilder =
    Widget Function(
      BuildContext context,
      ThreadMessage message, {
      required bool animate,
      required bool reveal,
      required bool expanded,
    });

/// A mounted row reuses its built child while its message instance,
/// callbacks, fold choice and revision stay unchanged. Rows disposed out of
/// view release their widgets; nothing is retained in a thread-wide cache.
class _ThreadRow extends StatefulWidget {
  const _ThreadRow({
    super.key,
    required this.message,
    required this.revision,
    required this.builder,
    required this.notices,
    required this.manualExpanded,
    required this.animate,
    required this.reveal,
    required this.revealAllowed,
    required this.anchorKey,
    this.joinsAbove = false,
    this.joinsBelow = false,
    this.waiting,
    this.onTakeBack,
    this.onPutBack,
  });

  /// Whether the message above, and the one below, is of the same row
  /// ([BubbleRun]).
  final bool joinsAbove;
  final bool joinsBelow;

  /// What a message still waiting for a pot says under it.
  final String? waiting;
  final Future<void> Function()? onTakeBack;
  final Future<void> Function()? onPutBack;

  final ThreadMessage message;
  final int revision;
  final List<String> notices;
  final bool manualExpanded;
  final bool animate;
  final bool reveal;
  final bool revealAllowed;
  final GlobalKey anchorKey;
  final _ThreadRowBuilder builder;

  @override
  State<_ThreadRow> createState() => _ThreadRowState();
}

class _ThreadRowState extends State<_ThreadRow> {
  Widget? _child;
  late bool _animate = widget.animate;
  late bool _reveal = widget.reveal;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Callbacks can capture theme colors or strings through this context.
    Theme.of(context);
    Localizations.localeOf(context);
    _child = null;
  }

  @override
  void didUpdateWidget(_ThreadRow old) {
    super.didUpdateWidget(old);
    final differentMessage =
        old.message.id != widget.message.id ||
        old.message.threadId != widget.message.threadId;
    var dirty =
        old.revision != widget.revision ||
        !identical(old.message, widget.message) ||
        old.builder != widget.builder ||
        old.manualExpanded != widget.manualExpanded;
    if (differentMessage) {
      _animate = widget.animate;
      _reveal = widget.reveal;
    } else if (!widget.revealAllowed && _reveal) {
      _reveal = false;
      dirty = true;
    }
    if (dirty) _child = null;
  }

  @override
  Widget build(BuildContext context) {
    // Riverpod pauses its subscriptions while TickerMode is off (an open
    // side pane covers the conversation). Rebuild the child on a parent
    // rebuild there so paused consumers pick up their loaded values;
    // active rows reuse the child.
    final searchExpanded = MessageSearchScope.shouldExpand(
      context,
      widget.message.id,
    );
    if (_child == null || !TickerMode.valuesOf(context).enabled) {
      _child = widget.builder(
        context,
        widget.message,
        animate: _animate,
        reveal: _reveal && widget.revealAllowed,
        expanded: searchExpanded || widget.manualExpanded,
      );
    }
    final anchored = BubbleRun(
      above: widget.joinsAbove,
      below: widget.joinsBelow,
      child: KeyedSubtree(key: widget.anchorKey, child: _child!),
    );
    final Widget body;
    final waiting = widget.waiting;
    if (widget.notices.isEmpty && waiting == null) {
      body = anchored;
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          anchored,
          for (final text in widget.notices) ThreadNotice(text: text),
          if (waiting != null)
            ThreadWaiting(
              text: waiting,
              onTakeBack: widget.onTakeBack,
              onPutBack: widget.onPutBack,
            ),
        ],
      );
    }
    return MessageSearchRow(id: widget.message.id, child: body);
  }
}

/// Entry motion for a newly arrived message only: the user's own message
/// rises from below (18 -> 0, scale 0.98 -> 1, fade, 300 ms), and a pot's
/// reply grows from its bottom-left origin (scale 0.9 -> 1, fade, 250 ms).
/// Reduced motion keeps only the 150 ms linear fade; off shows the end state.
class _MessageEntry extends StatefulWidget {
  const _MessageEntry({required this.own, required this.builder});

  final bool own;
  final Widget Function(ValueChanged<bool> onPreviewMeasured) builder;

  @override
  State<_MessageEntry> createState() => _MessageEntryState();
}

class _MessageEntryState extends State<_MessageEntry>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    animationBehavior: AnimationBehavior.preserve,
  );
  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  Curve _curve = PircMotion.enterCurve;
  bool _started = false;
  bool _preview = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = PircMotionPolicy.of(context);
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final first = !_started;
    _policy = next;
    if (next.isOff || !tickerEnabled) {
      _controller.stop();
      _controller.value = 1;
      _started = true;
      return;
    }
    if (first) {
      _started = true;
      final full = widget.own ? PircMotion.enter : PircMotion.bubbleIn;
      _curve = next.transitionCurve(PircMotion.enterCurve);
      _controller.duration = next.transition(full);
      _controller.forward(from: 0);
    } else if (!next.moves && _controller.isAnimating) {
      _curve = Curves.linear;
      _controller.animateTo(
        1,
        duration: next.fadeDuration,
        curve: Curves.linear,
      );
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
      child: widget.builder((overflow) => _preview = overflow),
      builder: (context, child) {
        final progress = _curve
            .transform(_controller.value.clamp(0.0, 1.0))
            .clamp(0.0, 1.0);
        // Keep the same subtree at completion: replacing it would restart
        // a reveal or discard a selection made during the entry.
        final Widget faded = Opacity(opacity: progress, child: child);
        final motion = _policy.moves && !_preview ? progress : 1.0;
        if (widget.own) {
          return Transform.translate(
            offset: Offset(0, 18 * (1 - motion)),
            child: Transform.scale(
              scale:
                  PircGeometry.messageInScale +
                  (1 - PircGeometry.messageInScale) * motion,
              alignment: Alignment.bottomRight,
              child: faded,
            ),
          );
        }
        return ClipRect(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: PircSize.typingBubbleHeight,
            ),
            child: Align(
              alignment: Alignment.bottomLeft,
              heightFactor: motion,
              child: Transform.scale(
                scale:
                    PircGeometry.bubbleInScale +
                    (1 - PircGeometry.bubbleInScale) * motion,
                alignment: Alignment.bottomLeft,
                child: faded,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ReadingAnchor {
  const _ReadingAnchor({
    required this.key,
    required this.pinBottom,
    required this.targetY,
  });

  final GlobalKey key;
  final bool pinBottom;
  final double targetY;
}

class _ThreadMessageListState extends ConsumerState<ThreadMessageList> {
  late final ImeAnchorTracker _imeAnchor;
  late final ImeAnchorScrollController _scroll;
  late final ImeAnchorScrollPhysics _imePhysics;
  bool _imeCheckScheduled = false;
  final _entryIndex = <Key, int>{};
  List<_ThreadEntry> _ordered = const [];
  List<ThreadMessage>? _entriesSource;
  int? _entriesDay;
  int _rowRevision = 0;
  late final _ThreadRowBuilder _rowBuilder = _messageFor;

  final _tailKey = GlobalKey();
  final _messagesSliverKey = GlobalKey();
  final _anchorKeys = <String, GlobalKey>{};

  // Stable reading state.
  String _scope = '';
  final _knownIds = <String>{};
  int _maxKnownSeq = 0;
  final _pendingIds = <String>{};
  final _entryIds = <String>{};
  final _revealIds = <String>{};
  List<ThreadMessage> _visible = const [];
  bool _revealAllowed = false;
  bool _pendingReleaseScheduled = false;

  /// Whether the reader went up by more than a screen. True until the end is
  /// reached again.
  final _far = ValueNotifier(false);

  // Stable conversation height: grows with the list, never shrinks for the
  // keyboard, banner or growing composer; a real window resize resets it.
  Size? _lastWindowSize;
  double? _stableViewportHeight;
  double _viewportHeight = 0;

  // Expansion/collapse scroll anchoring and optional top space that mirrors
  // the previously blank area above a short conversation.
  _ReadingAnchor? _anchor;
  bool _anchorTickScheduled = false;
  Timer? _anchorTimer;
  double _extraTopSpace = 0;

  @override
  void initState() {
    super.initState();
    _imeAnchor = ImeAnchorTracker(onAdjusted: _onImeAdjusted);
    _scroll = ImeAnchorScrollController(tracker: _imeAnchor);
    _imePhysics = ImeAnchorScrollPhysics(tracker: _imeAnchor);
    _scroll.addListener(_check);
    _scope = _scopeOf(widget.view);
    _knownIds.addAll(widget.view.messages.map((message) => message.id));
    _maxKnownSeq = _maxSeq(widget.view.messages);
    _visible = widget.view.messages;
    _afterFrame();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _imeAnchor.initialize(View.of(context));
  }

  @override
  void didUpdateWidget(ThreadMessageList old) {
    super.didUpdateWidget(old);
    if (old.view.messages != widget.view.messages) {
      if (widget.view.messages.isNotEmpty &&
          old.view.messages.isNotEmpty &&
          widget.view.messages.first.seq < old.view.messages.first.seq) {
        _extraTopSpace = 0;
      }
      final nextScope = _scopeOf(widget.view);
      final scopeChanged = nextScope != _scope && old.view.messages.isNotEmpty;
      _scope = nextScope;
      _syncMessages(reset: scopeChanged);
      _afterFrame();
    }
    if (old.bubbleOf != widget.bubbleOf ||
        old.avatarOf != widget.avatarOf ||
        old.nameOf != widget.nameOf ||
        old.hostLabelOf != widget.hostLabelOf ||
        old.mineTextOf != widget.mineTextOf ||
        !listEquals(old.view.thread?.pots, widget.view.thread?.pots)) {
      _rowRevision++;
    }
  }

  @override
  void dispose() {
    _anchorTimer?.cancel();
    _scroll.dispose();
    _far.dispose();
    super.dispose();
  }

  static String _scopeOf(ThreadView view) {
    final id = view.thread?.id;
    if (id != null && id.isNotEmpty) return id;
    for (final message in view.messages) {
      if (message.threadId.isNotEmpty) return message.threadId;
    }
    return '';
  }

  static int _maxSeq(List<ThreadMessage> messages) {
    var max = 0;
    for (final message in messages) {
      if (message.seq > max) max = message.seq;
    }
    return max;
  }

  void _recomputeVisible() {
    final messages = widget.view.messages;
    if (_pendingIds.isEmpty) {
      _visible = messages;
      return;
    }
    final visible = <ThreadMessage>[];
    for (final message in messages) {
      if (!_pendingIds.contains(message.id)) visible.add(message);
    }
    _visible = List<ThreadMessage>.unmodifiable(visible);
  }

  void _syncMessages({required bool reset}) {
    final messages = widget.view.messages;
    if (reset) {
      _knownIds
        ..clear()
        ..addAll(messages.map((message) => message.id));
      _maxKnownSeq = _maxSeq(messages);
      _pendingIds.clear();
      _entryIds.clear();
      _revealIds.clear();
      _extraTopSpace = 0;
      _clearAnchor();
      _visible = messages;
      return;
    }
    final oldMax = _maxKnownSeq;
    final currentIds = <String>{};
    final added = <ThreadMessage>[];
    for (final message in messages) {
      currentIds.add(message.id);
      if (_knownIds.add(message.id) && message.seq > oldMax) {
        added.add(message);
      }
    }
    _maxKnownSeq = math.max(_maxKnownSeq, _maxSeq(messages));
    _pendingIds.removeWhere((id) => !currentIds.contains(id));
    if (added.isEmpty) {
      _recomputeVisible();
      return;
    }
    final following =
        !_scroll.hasClients || _scroll.position.pixels <= _nearEnd;
    if (following) _pendingIds.clear();
    var ownAdded = false;
    for (final message in added) {
      if (!following && !message.fromUser) {
        _pendingIds.add(message.id);
      } else {
        _entryIds.add(message.id);
        if (message.fromPot && following && _revealAllowed) {
          _revealIds.add(message.id);
        }
      }
      if (message.fromUser) ownAdded = true;
    }
    if (!following && ownAdded) {
      // Sending a message always brings the reader to their new message.
      _pendingIds.clear();
    }
    _recomputeVisible();
    if (!following && ownAdded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpToNew();
      });
    }
  }

  void _afterFrame() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _check();
  });

  void _onImeAdjusted() {
    if (_imeCheckScheduled) return;
    _imeCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _imeCheckScheduled = false;
      if (mounted) _check();
    });
  }

  /// The list is reversed: 0 is the bottom (the newest message).
  void _check() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels > position.viewportDimension) {
      _far.value = true;
    } else if (position.pixels <= _nearEnd) {
      _far.value = false;
    }
    if (position.pixels <= _nearEnd) {
      if (_pendingIds.isNotEmpty) {
        _schedulePendingRelease();
      } else {
        widget.onNewestShown();
      }
    }
    if (widget.view.hasOlder &&
        position.pixels >= position.maxScrollExtent - 300) {
      widget.onLoadOlder();
    }
  }

  void _schedulePendingRelease() {
    if (_pendingReleaseScheduled) return;
    _pendingReleaseScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingReleaseScheduled = false;
      if (!mounted || _pendingIds.isEmpty) return;
      if (!_scroll.hasClients || _scroll.position.pixels > _nearEnd) return;
      _releasePending();
    });
  }

  void _releasePending() {
    if (_pendingIds.isEmpty) return;
    setState(() {
      _pendingIds.clear();
      _recomputeVisible();
    });
    _afterFrame();
  }

  void _jumpToNew() {
    _clearAnchor();
    _releasePending();
    if (!_scroll.hasClients) return;
    final policy = PircMotionPolicy.of(context);
    if (!policy.moves) {
      _scroll.jumpTo(0);
      return;
    }
    // Everything on the way is laid out, so a long way is shortened.
    final near = 2 * _scroll.position.viewportDimension;
    if (_scroll.position.pixels > near) _scroll.jumpTo(near);
    _scroll.animateTo(0, duration: PircMotion.standard, curve: PircMotion.ease);
  }

  List<_ThreadEntry> _entries(List<ThreadMessage> messages, DateTime now) {
    final day = DateUtils.dateOnly(now).millisecondsSinceEpoch;
    if (!identical(_entriesSource, messages) || _entriesDay != day) {
      final chronological = <_ThreadEntry>[];
      ThreadMessage? previous;
      for (final message in messages) {
        if (_newDay(previous, message)) {
          chronological.add(_ThreadEntry.day(message));
        }
        chronological.add(_ThreadEntry.message(message));
        previous = message;
      }
      _ordered = List.unmodifiable(chronological.reversed);
      _entriesSource = messages;
      _entriesDay = day;
      _entryIndex.clear();
      for (var index = 0; index < _ordered.length; index++) {
        final entry = _ordered[index];
        _entryIndex[ValueKey(
              '${entry.isDay ? 'day' : 'message'}-${entry.message.seq}',
            )] =
            index;
      }
    }
    return _ordered;
  }

  int? _findItemIndex(Key key) => _entryIndex[key];

  String _readingKey(ThreadMessage message) {
    final threadId = message.threadId.isNotEmpty
        ? message.threadId
        : (widget.view.thread?.id ?? '');
    return threadReadingKey(threadId, message.id);
  }

  /// Whether the entry at [index] goes on with the row of the one above it,
  /// which is the next in [ordered]. What is said under a message ends a row.
  bool _joinsAbove(List<_ThreadEntry> ordered, int index) {
    if (index + 1 >= ordered.length) return false;
    final entry = ordered[index];
    final above = ordered[index + 1];
    if (entry.isDay || above.isDay) return false;
    final previous = above.message;
    return sameRow(previous, entry.message) &&
        !previous.cut &&
        previous.handovers.isEmpty &&
        widget.replies.waiting[previous.id] == null &&
        (widget.replies.notices[previous.id]?.isEmpty ?? true);
  }

  Widget _entryWidget(
    BuildContext context,
    List<_ThreadEntry> ordered,
    int index,
    DateTime now,
    Map<String, bool> reading,
  ) {
    final entry = ordered[index];
    final message = entry.message;
    if (entry.isDay) {
      return _DayLine(
        key: ValueKey('day-${message.seq}'),
        text: dayLine(context, message.createdAt, now),
      );
    }
    final key = _readingKey(message);
    final manual = reading[key] ?? false;
    final animate = _entryIds.remove(message.id);
    final reveal = _revealIds.remove(message.id);
    return _ThreadRow(
      key: ValueKey('message-${message.seq}'),
      message: message,
      joinsAbove: _joinsAbove(ordered, index),
      joinsBelow: index > 0 && _joinsAbove(ordered, index - 1),
      notices: widget.replies.notices[message.id] ?? const [],
      waiting: widget.replies.waiting[message.id]?.text,
      onTakeBack:
          (widget.replies.waiting[message.id]?.canTakeBack ?? false) &&
              message.authorKind == 'user' &&
              widget.onTakeBack != null
          ? () => widget.onTakeBack!(message.id)
          : null,
      onPutBack:
          (widget.replies.waiting[message.id]?.notSent ?? false) &&
              message.authorKind == 'user' &&
              widget.onPutBack != null
          ? () => widget.onPutBack!(message)
          : null,
      revision: _rowRevision,
      manualExpanded: manual,
      animate: animate,
      reveal: reveal,
      revealAllowed: _revealAllowed,
      anchorKey: _anchorKeys.putIfAbsent(key, GlobalKey.new),
      builder: _rowBuilder,
    );
  }

  void _onExpandedChanged(ThreadMessage message, bool expanded) {
    if (!expanded) _extraTopSpace = 0;
    final key = _readingKey(message);
    final anchorKey = _anchorKeys[key];
    final box = anchorKey?.currentContext?.findRenderObject() as RenderBox?;
    if (anchorKey != null && box != null && box.hasSize && _scroll.hasClients) {
      final top = box.localToGlobal(Offset.zero).dy;
      final bottom = top + box.size.height;
      _startAnchor(
        anchorKey,
        pinBottom: !expanded,
        targetY: expanded ? top : bottom,
      );
    }
    ref.read(threadReadingProvider.notifier).setExpanded(key, expanded);
  }

  void _startAnchor(
    GlobalKey key, {
    required bool pinBottom,
    required double targetY,
  }) {
    _anchor = _ReadingAnchor(key: key, pinBottom: pinBottom, targetY: targetY);
    _anchorTimer?.cancel();
    _anchorTimer = Timer(const Duration(milliseconds: 800), () {
      _anchorTimer = null;
      _anchor = null;
    });
    _scheduleAnchorTick();
  }

  void _scheduleAnchorTick() {
    if (_anchorTickScheduled) return;
    _anchorTickScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback(_anchorTick);
  }

  void _clearAnchor() {
    _anchor = null;
    _anchorTimer?.cancel();
    _anchorTimer = null;
  }

  void _anchorTick(Duration _) {
    _anchorTickScheduled = false;
    final anchor = _anchor;
    if (!mounted || anchor == null) return;
    if (!_scroll.hasClients) return;
    final box = anchor.key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      _clearAnchor();
      return;
    }
    final origin = box.localToGlobal(Offset.zero);
    final position = _scroll.position;
    // A short expansion at the end can stay entirely visible. Forcing its
    // previous top would instead push the avatar and action under the input.
    // Keep observing until the animation settles in case it grows taller.
    if (!anchor.pinBottom &&
        position.pixels <= position.minScrollExtent &&
        position.maxScrollExtent == position.minScrollExtent) {
      _scheduleAnchorTick();
      return;
    }
    final currentY = anchor.pinBottom ? origin.dy + box.size.height : origin.dy;
    final diff = anchor.targetY - currentY;
    if (diff.abs() > 0.05) {
      final desired = position.pixels + diff;
      if (desired > position.maxScrollExtent + 0.05 &&
          _ensureTopSpace(desired, position)) {
        _scheduleAnchorTick();
        return;
      }
      final next = desired.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if ((next - position.pixels).abs() > 0.01) position.jumpTo(next);
    }
    if (_anchor != null) _scheduleAnchorTick();
  }

  /// Adds the minimal trailing (top) space so [desired] is a valid offset.
  /// This mirrors the blank area above a short conversation; it keeps the
  /// message's first line in place instead of moving it when the new height
  /// reaches below the viewport.
  bool _ensureTopSpace(double desired, ScrollPosition position) {
    final tail = _tailKey.currentContext?.findRenderObject() as RenderSliver?;
    final messages =
        _messagesSliverKey.currentContext?.findRenderObject() as RenderSliver?;
    if (tail == null || messages == null) return false;
    final contentExtent =
        (tail.geometry?.scrollExtent ?? 0) +
        (messages.geometry?.scrollExtent ?? 0);
    var required = desired + position.viewportDimension - contentExtent;
    if (required <= _extraTopSpace + 0.05) {
      required = _extraTopSpace + (desired - position.maxScrollExtent) + 0.1;
    }
    if (required <= _extraTopSpace + 0.01) return false;
    setState(() {
      _extraTopSpace = required;
    });
    return true;
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _clearAnchor();
    } else if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      _clearAnchor();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final now = ref.read(clockProvider)();
    final messages = widget.view.messages;
    if (messages.isEmpty) {
      return Center(
        child: Text(
          AppLocalizations.of(context).chatNoMessages,
          style: TextStyle(
            fontSize: PircType.meta.size,
            color: colors['text.muted'],
          ),
        ),
      );
    }
    final l10n = AppLocalizations.of(context);
    final reading = ref.watch(threadReadingProvider);
    final revealAllowed =
        ref.watch(characterRevealEnabledProvider) &&
        PircMotionPolicy.of(context).allowsCharacterReveal;
    _revealAllowed = revealAllowed;
    // Explicit navigation to a queued reply must make the target buildable.
    if (_pendingIds.any((id) => MessageSearchScope.shouldExpand(context, id))) {
      _pendingIds.clear();
      _recomputeVisible();
      _afterFrame();
    }
    final ordered = _entries(_visible, now);
    final older = widget.view.hasOlder;
    // What this build's list was made for, so that a change of height alone
    // (the keyboard) does not make, and lay out, its messages again.
    Widget? list;
    double? listHeight;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Read without depending on it: only new constraints matter here.
        final size = context
            .getInheritedWidgetOfExactType<MediaQuery>()!
            .data
            .size;
        final current = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : size.height;
        final initial = _stableViewportHeight == null;
        final resized = windowResized(_lastWindowSize, size);
        if (initial || resized) {
          _stableViewportHeight = current;
        } else if (current > _stableViewportHeight!) {
          _stableViewportHeight = current;
        }
        _lastWindowSize = size;
        final viewportHeight = math.max(0.0, _stableViewportHeight!);
        if (_viewportHeight != viewportHeight) {
          _viewportHeight = viewportHeight;
          if (!initial) _rowRevision++;
        }
        if (list != null && listHeight == viewportHeight) return list!;
        listHeight = viewportHeight;
        return list = Stack(
          fit: StackFit.expand,
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: _onScrollNotification,
              child: CustomScrollView(
                key: const ValueKey('thread-list'),
                controller: _scroll,
                physics: _imePhysics,
                reverse: true,
                semanticChildCount: ordered.length,
                slivers: [
                  // Keep the threshold timers independent of lazy message
                  // rows. A zero-height message row would skew scroll extent
                  // estimates.
                  _ReplyTail(
                    key: _tailKey,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                      child:
                          widget.view.thread == null || widget.bubbleOf != null
                          ? null
                          : ReplyIndicator(
                              key: ValueKey(widget.view.thread!.id),
                              replies: widget.replies.typing,
                              stopping:
                                  widget.replies.current?.phase ==
                                  ReplyPhase.stopping,
                              group: widget.view.thread!.isGroup,
                            ),
                    ),
                  ),
                  SliverPadding(
                    key: _messagesSliverKey,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    sliver: SliverList.separated(
                      findItemIndexCallback: _findItemIndex,
                      itemCount: ordered.length + (older ? 1 : 0),
                      separatorBuilder: (_, index) => SizedBox(
                        height: _joinsAbove(ordered, index)
                            ? BubbleRun.gap
                            : 10,
                      ),
                      itemBuilder: (context, index) => index < ordered.length
                          ? _entryWidget(context, ordered, index, now, reading)
                          : Center(
                              child: SizedBox.square(
                                dimension: 20,
                                child: widget.view.loadingOlder
                                    ? const PircProgress(
                                        size: PircProgressSize.block,
                                      )
                                    : null,
                              ),
                            ),
                    ),
                  ),
                  if (_extraTopSpace > 0)
                    SliverToBoxAdapter(child: SizedBox(height: _extraTopSpace)),
                ],
              ),
            ),
            Positioned(
              bottom: PircSpacing.stackMd,
              left: 0,
              right: 0,
              child: Center(
                child: ValueListenableBuilder(
                  valueListenable: _far,
                  builder: (context, far, _) => PircJumpButton(
                    visible: far || _pendingIds.isNotEmpty,
                    count: _pendingIds.length,
                    label: l10n.jumpToNewest(_pendingIds.length),
                    onPressed: _jumpToNew,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  String _wholeText(BuildContext context, ThreadMessage message) {
    if (message.fromUser && widget.mineTextOf != null) {
      final value = widget.mineTextOf!(message);
      if (value is InlineSpan) {
        return value.toPlainText(includeSemanticsLabels: false);
      }
      return '$value';
    }
    // A message of files alone is copied as their names.
    return message.body;
  }

  Widget _bubbleRow(
    BuildContext context,
    ThreadMessage message,
    Widget bubble, {
    required bool animate,
    required bool reveal,
    required bool expanded,
  }) {
    final l10n = AppLocalizations.of(context);
    Widget content(ValueChanged<bool>? onPreviewMeasured) => BubbleReading(
      onPreviewMeasured: onPreviewMeasured,
      viewportHeight: _viewportHeight,
      expanded: expanded,
      onExpandedChanged: (value) => _onExpandedChanged(message, value),
      expandLabel: l10n.showFullMessage,
      collapseLabel: l10n.collapseMessage,
      reveal: reveal,
      selectTextLabel: l10n.selectText,
      onCopyWhole: () => copyText(context, _wholeText(context, message)),
      copyWholeLabel: l10n.copyWholeMessage,
      shareLabel: l10n.share,
      onShareWhole: () =>
          shareMessage(context, ref, _wholeText(context, message)),
      child: bubble,
    );
    return animate
        ? _MessageEntry(own: message.fromUser, builder: content)
        : content(null);
  }

  /// Under a bubble: that the answer was cut, and the handoff labels.
  Widget _footer(ThreadMessage message) {
    final handoffs = MessageHandoffLabels(
      key: ValueKey('handoff-slot-${message.id}'),
      message: message,
    );
    if (!message.cut) return handoffs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        CutMessageNote(message: message),
        handoffs,
      ],
    );
  }

  Widget _messageFor(
    BuildContext context,
    ThreadMessage message, {
    required bool animate,
    required bool reveal,
    required bool expanded,
  }) {
    final bubbleOf = widget.bubbleOf;
    if (bubbleOf != null) {
      if (message.fromUser || message.fromPot) {
        final footer = message.handovers.isEmpty && !message.cut
            ? null
            : _footer(message);
        return _bubbleRow(
          context,
          message,
          bubbleOf(message, footer),
          animate: animate,
          reveal: reveal,
          expanded: expanded,
        );
      }
      return ThreadNotice(
        text: readOnlyNotice(context, message),
        notice: message.card is NoticeCard ? message.card! as NoticeCard : null,
        readOnly: true,
      );
    }
    if (message.fromUser) {
      return _bubbleRow(
        context,
        message,
        Bubble.mine(
          attached: messageFileParts(message),
          text:
              widget.mineTextOf?.call(message) ??
              linkedText(context, message.words),
          footer: _footer(message),
          footerGap: 0,
        ),
        animate: animate,
        reveal: reveal,
        expanded: expanded,
      );
    }
    if (message.fromPot) {
      return _bubbleRow(
        context,
        message,
        Bubble.document(
          parts: messageParts(message),
          avatar: widget.avatarOf(message),
          name: widget.nameOf?.call(message),
          hostLabel: widget.hostLabelOf?.call(message),
          footer: _footer(message),
          footerGap: 0,
        ),
        animate: animate,
        reveal: reveal,
        expanded: expanded,
      );
    }
    final card = message.card;
    if (card == null || card is UnknownCard || card is NoticeCard) {
      return ThreadCardView(
        card: card ?? const UnknownCard('', {}),
        body: message.body,
      );
    }
    final view = Padding(
      padding: const EdgeInsets.only(left: 36),
      child: ThreadCardView(
        card: card,
        threadPots: widget.view.thread?.pots ?? const [],
        waiting: widget.view.saved,
        animateWork: card is WorkSessionCard && animate,
      ),
    );
    // A work card comes with the line that says who asked for it.
    if (card is WorkSessionCard && message.body.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          ThreadNotice(text: message.body),
          view,
        ],
      );
    }
    return view;
  }

  /// A time line before the first message, a new day, or after an hour
  /// without messages.
  static bool _newDay(ThreadMessage? previous, ThreadMessage message) {
    if (previous == null) return true;
    final a = DateTime.fromMillisecondsSinceEpoch(previous.createdAt);
    final b = DateTime.fromMillisecondsSinceEpoch(message.createdAt);
    return !DateUtils.isSameDay(a, b) || b.difference(a).inMinutes >= 60;
  }
}

/// The longest pause within a row of messages, in milliseconds.
const _rowPause = 5 * 60 * 1000;

/// Whether [next] goes on with what the same sender wrote in [previous], soon
/// enough to be one row with it.
bool sameRow(ThreadMessage previous, ThreadMessage next) =>
    !previous.isSystem &&
    previous.authorKind == next.authorKind &&
    previous.authorId == next.authorId &&
    withinRow(previous.createdAt, next.createdAt);

/// Whether two messages of one sender are close enough in time for a row.
bool withinRow(int previous, int next) => next - previous < _rowPause;

/// A system message in a read-only view: its text, else what its card is
/// about (the Activity tag of that kind).
String readOnlyNotice(BuildContext context, ThreadMessage message) {
  if (message.body.isNotEmpty) return message.body;
  final l10n = AppLocalizations.of(context);
  return switch (message.card) {
    ModelApprovalCard() => l10n.activityKindAwaitingApproval,
    BudgetRequestCard() => l10n.activityKindBudgetRequest,
    HandoverCard() => l10n.activityKindHandoverProposed,
    LoopGuardCard() => l10n.activityKindLoopGuard,
    EffectApprovalCard() => l10n.activityKindEffectApproval,
    WorkSessionCard() => l10n.activityKindWorkOpened,
    final PotQuestionCard card => questionTitle(l10n, card.interaction.title),
    final UnknownCard card => l10n.cardUnknown(card.kind),
    NoticeCard() => '',
    null => '',
  };
}

/// "Today 09:00", "Yesterday 18:00", else the date and time.
String dayLine(BuildContext context, int millis, DateTime now) {
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context).toLanguageTag();
  final time = DateTime.fromMillisecondsSinceEpoch(millis);
  final days = daysBetween(time, now);
  final clock = DateFormat.Hm(locale).format(time);
  return switch (days) {
    0 => l10n.threadDayToday(clock),
    1 => l10n.threadDayYesterday(clock),
    _ => DateFormat.MMMd(locale).add_Hm().format(time),
  };
}

/// `e-day`: the time, centred (12, muted).
class _DayLine extends StatelessWidget {
  const _DayLine({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: PircType.captionSmall.size,
        height: 16 / PircType.captionSmall.size,
        color: PircColorTokens.of(context)['text.muted'],
      ),
    ),
  );
}

/// The composer of a pot conversation or a group (`c-wrap` /
/// `c-composer`): a single compact row when empty and unfocused, expanding
/// to the field over the tools row on focus or content, with the send/stop
/// button always in reach. [onSend] gets the trimmed text and answers
/// whether it was sent (the field is then emptied; otherwise the draft
/// stays).
///
/// There is one button: Send while the field has text; with an empty field,
/// Stop while there is [onStop]. [stopping] disables that Stop while the host
/// confirms. The field, focus and draft stay as they are either way.
///
/// A draft that reaches four visual lines offers the shared larger editing
/// mode without losing the draft, selection, composition or focus.
class ThreadComposer extends StatefulWidget {
  const ThreadComposer({
    super.key,
    required this.hint,
    required this.onSend,
    this.enabled = true,
    this.above,
    this.tools = const [],
    this.controller,
    this.onStop,
    this.stopping = false,
    this.attachments = const [],
    this.files,
    this.onAttach,
    this.onTake,
    this.onRemoveAttachment,
    this.onReplaceAttachment,
  });

  final String hint;
  final Future<bool> Function(String body) onSend;

  /// The files of the message; they make a message on their own too.
  final List<PendingAttachment> attachments;

  /// Where dropped and pasted pictures come from, if the device gives any.
  final FilesPlatform? files;

  /// Opens the file picker; null when the chat takes no files.
  final VoidCallback? onAttach;
  final void Function(FilePick pick)? onTake;
  final ValueChanged<String>? onRemoveAttachment;
  final void Function(String id, PendingAttachment next)? onReplaceAttachment;

  /// Buttons at the left of the tools row (a group's @).
  final List<Widget> tools;

  /// The field's text, when the caller needs it; else the composer keeps
  /// its own.
  final TextEditingController? controller;

  /// False while offline: the field and the button are disabled and the
  /// draft is kept.
  final bool enabled;

  /// Shown inside the composer above the field (group targets).
  final Widget? above;

  /// Stops the reply in flight; null leaves the button as Send.
  final VoidCallback? onStop;

  /// True while a stop request waits for the host: the stop button is
  /// disabled and reads "Stopping reply…".
  final bool stopping;

  @override
  State<ThreadComposer> createState() => _ThreadComposerState();
}

class _ThreadComposerState extends State<ThreadComposer>
    with TickerProviderStateMixin {
  TextEditingController? _own;
  TextEditingController get _text =>
      widget.controller ?? (_own ??= TextEditingController());
  final FocusNode _focus = FocusNode(debugLabel: 'thread-composer');
  bool _sending = false;

  /// Runs for half a second after the button turned from Send into Stop: a tap
  /// meant for Send does not stop (P82).
  Timer? _stopGuard;
  final _buttonFocus = FocusNode(debugLabel: 'thread-composer-send');
  bool _hasText = false;
  bool _hasContent = false;
  bool _showsExpand = false;
  double? _measureWidth;
  TextStyle? _measureStyle;
  TextScaler? _measureTextScaler;
  TextDirection? _measureDirection;
  String _lastText = '';

  /// The text being sent, for as long as the field's text still starts with
  /// it: what follows was typed after.
  String? _sentText;

  late final AnimationController _arrow;
  late final AnimationController _stop;
  late final AnimationController _press;
  late final Listenable _icons;
  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  Duration _arrowDuration = PircMotion.fast;
  Duration _stopDuration = PircMotion.standard;
  Duration _pressDuration = PircMotion.pressDuration;
  Curve _arrowCurve = PircMotion.ease;
  Curve _stopCurve = PircMotion.springCurve;
  bool _pressed = false;
  bool _shownStop = false;

  @override
  void initState() {
    super.initState();
    final controller = _text;
    _lastText = controller.text;
    _hasText = controller.text.trim().isNotEmpty;
    _hasContent = controller.text.isNotEmpty;
    controller.addListener(_onTextChanged);
    _focus.addListener(_onFocusChanged);
    final showStop = _showsStop;
    _shownStop = showStop;
    _arrow = AnimationController(
      vsync: this,
      duration: _arrowDuration,
      value: showStop ? 0 : 1,
      animationBehavior: AnimationBehavior.preserve,
    );
    _stop = AnimationController(
      vsync: this,
      duration: _stopDuration,
      value: showStop ? 1 : 0,
      animationBehavior: AnimationBehavior.preserve,
    );
    _press = AnimationController(
      vsync: this,
      duration: _pressDuration,
      animationBehavior: AnimationBehavior.preserve,
    );
    _icons = Listenable.merge([_arrow, _stop]);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = PircMotionPolicy.of(context);
    final changed = next != _policy;
    _policy = next;
    _arrowDuration = next.transition(PircMotion.fast);
    _stopDuration = next.transition(PircMotion.standard);
    _pressDuration = next.transition(PircMotion.pressDuration);
    _arrowCurve = next.transitionCurve(PircMotion.ease);
    _stopCurve = next.transitionCurve(PircMotion.springCurve);
    if (changed) {
      _syncIcons();
      if (!next.moves) {
        _pressed = false;
        _press.stop();
        _press.value = 0;
      }
    }
  }

  @override
  void didUpdateWidget(ThreadComposer old) {
    super.didUpdateWidget(old);
    final previous = old.controller ?? _own;
    final next = _text;
    if (!identical(previous, next)) {
      previous?.removeListener(_onTextChanged);
      next.addListener(_onTextChanged);
      _lastText = next.text;
      _sentText = null;
      _hasText = next.text.trim().isNotEmpty;
      _hasContent = next.text.isNotEmpty;
      _measureWidth = null;
      _showsExpand = false;
    }
    _syncStop();
  }

  /// Follows a button that turned between Send and Stop.
  void _syncStop() {
    final isStop = _showsStop;
    if (isStop == _shownStop) return;
    _shownStop = isStop;
    _syncIcons();
    _stopGuard?.cancel();
    _stopGuard = isStop
        ? Timer(const Duration(milliseconds: 500), () => _stopGuard = null)
        : null;
    if (isStop && _buttonFocus.hasFocus) {
      _buttonFocus.unfocus(
        disposition: UnfocusDisposition.previouslyFocusedChild,
      );
    }
  }

  @override
  void dispose() {
    _stopGuard?.cancel();
    _arrow.dispose();
    _stop.dispose();
    _press.dispose();
    _text.removeListener(_onTextChanged);
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    _buttonFocus.dispose();
    _own?.dispose();
    super.dispose();
  }

  bool get _showsStop =>
      (widget.stopping || widget.onStop != null) &&
      _text.text.trim().isEmpty &&
      widget.attachments.isEmpty;

  void _setPressed(bool pressed) {
    if (!_policy.moves || _policy.isOff) {
      _pressed = false;
      _press.stop();
      _press.value = 0;
      return;
    }
    if (_pressed == pressed) return;
    _pressed = pressed;
    if (!pressed && _press.value <= 0.001) {
      _press.stop();
      _press.value = 0;
      return;
    }
    _press.animateTo(
      pressed ? 1 : 0,
      duration: _pressDuration,
      curve: PircMotion.ease,
    );
  }

  void _syncIcons() {
    final arrowTarget = _showsStop ? 0.0 : 1.0;
    final stopTarget = _showsStop ? 1.0 : 0.0;
    if (_policy.isOff) {
      _arrow.stop();
      _arrow.value = arrowTarget;
      _stop.stop();
      _stop.value = stopTarget;
      return;
    }
    if (_arrow.value != arrowTarget || _arrow.isAnimating) {
      _arrow.animateTo(
        arrowTarget,
        duration: _arrowDuration,
        curve: Curves.linear,
      );
    }
    if (_stop.value != stopTarget || _stop.isAnimating) {
      _stop.animateTo(
        stopTarget,
        duration: _stopDuration,
        curve: Curves.linear,
      );
    }
  }

  void _onTextChanged() {
    final value = _text.value;
    final text = value.text;
    final textChanged = text != _lastText;
    if (textChanged) {
      _lastText = text;
      final sent = _sentText;
      // Edited back to the sent text, it is a draft of its own again.
      if (sent != null && (text == sent || !text.startsWith(sent))) {
        _sentText = null;
      }
    }
    final hasText = text.trim().isNotEmpty;
    final hasContent = text.isNotEmpty;
    final showsExpand = textChanged ? _needsExpand(text) : _showsExpand;
    if ((hasText != _hasText ||
            hasContent != _hasContent ||
            showsExpand != _showsExpand) &&
        mounted) {
      setState(() {
        _hasText = hasText;
        _hasContent = hasContent;
        _showsExpand = showsExpand;
      });
    }
    if (mounted) _syncStop();
  }

  bool _needsExpand(String text) {
    final width = _measureWidth;
    final style = _measureStyle;
    final textScaler = _measureTextScaler;
    final direction = _measureDirection;
    if (text.isEmpty ||
        width == null ||
        style == null ||
        textScaler == null ||
        direction == null) {
      return false;
    }
    return draftVisualLineCount(
          text,
          style: style,
          maxWidth: width,
          textDirection: direction,
          textScaler: textScaler,
        ) >=
        expandedDraftLineThreshold;
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _expandDraft() async {
    if (!widget.enabled) return;
    _focus.requestFocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    await showExpandedDraft(context, controller: _text, onChanged: (_) {});
  }

  Widget _buildExpandButton(BuildContext context, {required bool visible}) {
    if (!visible) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    return SizedBox.square(
      dimension: PircSize.composerButton,
      child: IconButton(
        key: expandDraftButtonKey,
        tooltip: l10n.expandDraft,
        padding: EdgeInsets.zero,
        color: colors['text.secondary'],
        onPressed: widget.enabled ? _expandDraft : null,
        icon: const Icon(LucideIcons.maximize2, size: 20),
      ),
    );
  }

  Future<void> _send() async {
    final controller = _text;
    final submitted = controller.text;
    final body = controller.text.trim();
    if ((body.isEmpty && widget.attachments.isEmpty) || _sending) return;
    setState(() => _sending = true);
    _sentText = submitted;
    final sent = await widget.onSend(body);
    if (!mounted) return;
    // A delayed success removes what it sent from the same controller; a
    // draft that no longer starts with it was rewritten and stays.
    if (sent && identical(_text, controller) && _sentText == submitted) {
      controller.value = withoutSentText(controller.value, submitted.length);
    }
    _sentText = null;
    setState(() {
      _sending = false;
      _hasText = _text.text.trim().isNotEmpty;
    });
  }

  Widget _buildIcon({required bool sendMode, required bool sending}) {
    final policy = _policy;
    return AnimatedBuilder(
      animation: _icons,
      builder: (context, _) {
        if (sendMode && sending && _stop.value == 0) {
          return const PircProgress(size: PircProgressSize.inline);
        }
        final arrow = _arrowCurve.transform(_arrow.value);
        final stop = _stopCurve.transform(_stop.value);
        final moves = policy.moves;
        final arrowLayer = Opacity(
          key: const ValueKey('thread-send-arrow'),
          opacity: arrow.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: moves ? Offset(0, -8 * (1 - arrow)) : Offset.zero,
            child: Transform.scale(
              scale: moves ? 0.6 + 0.4 * arrow : 1.0,
              child: const Icon(LucideIcons.arrowUp, size: 18),
            ),
          ),
        );
        final stopLayer = Opacity(
          key: const ValueKey('thread-stop-icon'),
          opacity: stop.clamp(0.0, 1.0),
          child: Transform.rotate(
            angle: moves ? -math.pi / 4 * (1 - stop) : 0,
            child: Transform.scale(
              scale: moves ? 0.5 + 0.5 * stop : 1.0,
              child: const _ComposerStopGlyph(),
            ),
          ),
        );
        return Stack(
          alignment: Alignment.center,
          children: [
            if (_arrow.value > 0)
              IgnorePointer(child: ExcludeSemantics(child: arrowLayer)),
            if (_stop.value > 0)
              IgnorePointer(child: ExcludeSemantics(child: stopLayer)),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final showStop = _showsStop;
    final isStopping = widget.stopping;
    final sendMode = !showStop;
    final canSend =
        sendMode &&
        widget.enabled &&
        !_sending &&
        (_hasText || widget.attachments.isNotEmpty);
    final canStop =
        showStop && !isStopping && widget.enabled && widget.onStop != null;
    final onPressed = sendMode
        ? (canSend ? _send : null)
        : (canStop
              ? () {
                  if (_stopGuard == null) widget.onStop?.call();
                }
              : null);
    final tooltip = !showStop
        ? l10n.send
        : isStopping
        ? l10n.replyStopping
        : l10n.stopThisReply;
    // The theme's style first, as the field itself merges it: the draft is also
    // measured with this one, and on the Web a text laid out without the
    // theme's fallback families makes the engine fetch fonts and lay the whole
    // page out again while the user types.
    final fieldStyle =
        (Theme.of(context).textTheme.bodyLarge ?? const TextStyle()).copyWith(
          fontSize: PircType.composer.size,
          height: 24 / PircType.composer.size,
          color: colors['text.primary'],
        );
    final sendButton = Listener(
      onPointerDown: onPressed == null ? null : (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedBuilder(
        animation: _press,
        builder: (context, child) => Transform.scale(
          key: const ValueKey('thread-send-press'),
          scale: _policy.moves
              ? 1 - (1 - PircMotion.pressScale) * _press.value
              : 1.0,
          child: child,
        ),
        child: SizedBox.square(
          dimension: PircSize.composerButton,
          child: Center(
            child: IconButton(
              key: const ValueKey('thread-send'),
              focusNode: _buttonFocus,
              tooltip: tooltip,
              padding: EdgeInsets.zero,
              style: IconButton.styleFrom(
                backgroundColor: colors['action.primary'],
                foregroundColor: colors['action.onPrimary'],
                disabledBackgroundColor: colors['surface.subtle'],
                disabledForegroundColor: colors['text.faint'],
                animationDuration: _policy.transition(PircMotion.standard),
              ).merge(composerActionStyle),
              onPressed: onPressed,
              icon: _buildIcon(sendMode: sendMode, sending: _sending),
            ),
          ),
        ),
      ),
    );
    return TextFieldTapRegion(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          PircSpacing.composerSideInset,
          0,
          PircSpacing.composerSideInset,
          PircSpacing.stackMd,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final expanded =
                _focus.hasFocus ||
                _hasContent ||
                widget.attachments.isNotEmpty ||
                widget.above != null;
            final compactHeight = composerAvailableHeight(context) < 320;
            final singleRow = !expanded || compactHeight;
            final toolsWidth = widget.tools.length * PircSize.composerButton;
            final attach = widget.onAttach == null
                ? null
                : SizedBox.square(
                    dimension: PircSize.composerButton,
                    child: IconButton(
                      key: const ValueKey('thread-attach'),
                      tooltip: l10n.attach,
                      padding: EdgeInsets.zero,
                      color: colors['text.secondary'],
                      onPressed: widget.enabled ? widget.onAttach : null,
                      icon: const Icon(LucideIcons.plus),
                    ),
                  );
            // In the one-line row the field starts after the paper clip.
            final leftPadding = singleRow && attach != null
                ? 8.0 + PircSize.composerButton
                : 20.0;
            final singleRowRightPadding =
                56.0 + toolsWidth + (_hasContent ? PircSize.composerButton : 0);
            final fieldTextWidth = singleRow
                ? math.max(
                    0.0,
                    constraints.maxWidth - leftPadding - singleRowRightPadding,
                  )
                : math.max(0.0, constraints.maxWidth - 40);
            final direction = Directionality.of(context);
            final textScaler = MediaQuery.textScalerOf(context);
            if (_measureWidth != fieldTextWidth ||
                _measureStyle != fieldStyle ||
                _measureTextScaler != textScaler ||
                _measureDirection != direction) {
              _measureWidth = fieldTextWidth;
              _measureStyle = fieldStyle;
              _measureTextScaler = textScaler;
              _measureDirection = direction;
              _showsExpand = _needsExpand(_text.text);
            }
            final expandButton = _buildExpandButton(
              context,
              visible: _showsExpand,
            );
            final platform = widget.enabled ? widget.files : null;
            void take(FilePick pick) => widget.onTake?.call(pick);
            final field = Actions(
              actions: pasteActions(files: platform, onPick: take),
              child: ComposerField(
                hasAttachments: widget.attachments.isNotEmpty,
                contentInsertionConfiguration: keyboardImages(
                  files: platform,
                  onPick: take,
                ),
                contextMenuBuilder: (context, editable) => composerContextMenu(
                  context,
                  editable,
                  files: platform,
                  onPick: take,
                ),
                fieldKey: const ValueKey('thread-composer-field'),
                controller: _text,
                focusNode: _focus,
                enabled: widget.enabled,
                onEditingComplete: showStop ? () {} : null,
                onSubmit: () {
                  if (canSend) _send();
                },
                style: fieldStyle,
                decoration: InputDecoration(
                  hintText: widget.hint,
                  hintMaxLines: 1,
                  hintStyle: TextStyle(
                    fontSize: PircType.composer.size,
                    height: 24 / PircType.composer.size,
                    color: colors['text.faint'],
                  ),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  isCollapsed: true,
                  contentPadding: EdgeInsets.fromLTRB(
                    leftPadding,
                    14,
                    singleRow ? singleRowRightPadding : 20,
                    14,
                  ),
                ),
              ),
            );
            final shell = DecoratedBox(
              key: const ValueKey('thread-composer-shell'),
              decoration: composerSurface(context),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ?widget.above,
                  ComposerAttachmentRow(
                    attachments: widget.attachments,
                    onDeleted: (id) => widget.onRemoveAttachment?.call(id),
                    onReplaced: (id, next) =>
                        widget.onReplaceAttachment?.call(id, next),
                  ),
                  Stack(
                    key: const ValueKey('thread-composer-main'),
                    alignment: Alignment.bottomRight,
                    children: [
                      AnimatedPadding(
                        duration: compactHeight
                            ? Duration.zero
                            : _policy.snap(PircMotion.exit),
                        curve: PircMotion.ease,
                        padding: EdgeInsets.only(bottom: singleRow ? 0 : 48),
                        child: field,
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 6, 6),
                        child: Row(
                          mainAxisSize: singleRow
                              ? MainAxisSize.min
                              : MainAxisSize.max,
                          children: [
                            if (!singleRow && attach != null)
                              const SizedBox(width: PircSize.composerButton),
                            ...widget.tools,
                            if (!singleRow) const Spacer(),
                            expandButton,
                            sendButton,
                          ],
                        ),
                      ),
                      // It stays where it is when the row grows.
                      if (attach != null)
                        Positioned(
                          left: singleRow ? 4 : 8,
                          bottom: 6,
                          child: attach,
                        ),
                    ],
                  ),
                ],
              ),
            );
            final files = widget.files;
            return files == null
                ? shell
                : ComposerDropTarget(
                    files: files,
                    enabled: widget.enabled,
                    onPick: take,
                    child: shell,
                  );
          },
        ),
      ),
    );
  }
}

/// The filled stop square of the chat composer (F §6.2: 12 of 24 units in
/// the 18 px icon box), in the button's icon colour so disabling dims it.
class _ComposerStopGlyph extends StatelessWidget {
  const _ComposerStopGlyph();

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 18,
    child: Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: IconTheme.of(context).color,
          borderRadius: BorderRadius.circular(1.9),
        ),
        child: const SizedBox.square(dimension: 9),
      ),
    ),
  );
}
