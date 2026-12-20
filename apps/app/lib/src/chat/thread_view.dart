import 'dart:math' as math;

import 'package:flutter/foundation.dart' show Listenable, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../format.dart';
import '../ime_anchor.dart';
import 'reply_indicator.dart';
import 'reply_presentation.dart';
import 'thread_cards.dart';
import 'thread_data.dart';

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
  });

  final ThreadView view;
  final ReplyPresentation replies;

  /// A point of view (E18–E20) builds every author's bubble itself and is
  /// read only: system messages and cards show as notices, without
  /// buttons. Null keeps the conversation's bubbles and live cards.
  final Widget Function(ThreadMessage message)? bubbleOf;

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
  const _ReplyTail({required super.child});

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

/// A mounted row reuses its built child while its message instance and
/// callback revision stay unchanged. Rows disposed out of view release their
/// widgets; nothing is retained in a thread-wide cache.
class _ThreadRow extends StatefulWidget {
  const _ThreadRow({
    super.key,
    required this.message,
    required this.revision,
    required this.builder,
    required this.notices,
  });

  final ThreadMessage message;
  final int revision;
  final List<String> notices;
  final Widget Function(BuildContext context, ThreadMessage message) builder;

  @override
  State<_ThreadRow> createState() => _ThreadRowState();
}

class _ThreadRowState extends State<_ThreadRow> {
  Widget? _child;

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
    if (old.revision != widget.revision ||
        !identical(old.message, widget.message) ||
        old.builder != widget.builder) {
      _child = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Riverpod pauses its subscriptions while TickerMode is off (an open
    // side pane covers the conversation). Rebuild the child on a parent
    // rebuild there so paused consumers pick up their loaded values;
    // active rows reuse the child.
    if (_child == null || !TickerMode.valuesOf(context).enabled) {
      _child = widget.builder(context, widget.message);
    }
    if (widget.notices.isEmpty) return _child!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        _child!,
        for (final text in widget.notices) ThreadNotice(text: text),
      ],
    );
  }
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
  late final Widget Function(BuildContext, ThreadMessage) _rowBuilder =
      _messageFor;

  @override
  void initState() {
    super.initState();
    _imeAnchor = ImeAnchorTracker(onAdjusted: _onImeAdjusted);
    _scroll = ImeAnchorScrollController(tracker: _imeAnchor);
    _imePhysics = ImeAnchorScrollPhysics(tracker: _imeAnchor);
    _scroll.addListener(_check);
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
    if (old.view.messages != widget.view.messages) _afterFrame();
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
    _scroll.dispose();
    super.dispose();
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
    if (position.pixels <= _nearEnd) widget.onNewestShown();
    if (widget.view.hasOlder &&
        position.pixels >= position.maxScrollExtent - 300) {
      widget.onLoadOlder();
    }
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

  Widget _entryWidget(BuildContext context, _ThreadEntry entry, DateTime now) {
    final message = entry.message;
    if (entry.isDay) {
      return _DayLine(
        key: ValueKey('day-${message.seq}'),
        text: dayLine(context, message.createdAt, now),
      );
    }
    return _ThreadRow(
      key: ValueKey('message-${message.seq}'),
      message: message,
      notices: widget.replies.notices[message.id] ?? const [],
      revision: _rowRevision,
      builder: _rowBuilder,
    );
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
          style: TextStyle(fontSize: 13.5, color: colors['text.muted']),
        ),
      );
    }
    final ordered = _entries(messages, now);
    final older = widget.view.hasOlder;
    return CustomScrollView(
      key: const ValueKey('thread-list'),
      controller: _scroll,
      physics: _imePhysics,
      reverse: true,
      semanticChildCount: ordered.length,
      slivers: [
        // Keep the threshold timers independent of lazy message rows. A
        // zero-height message row would skew scroll extent estimates.
        _ReplyTail(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: widget.view.thread == null || widget.bubbleOf != null
                ? null
                : ReplyIndicator(
                    key: ValueKey(widget.view.thread!.id),
                    replies: widget.replies.typing,
                    stopping:
                        widget.replies.current?.phase == ReplyPhase.stopping,
                    group: widget.view.thread!.isGroup,
                  ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          sliver: SliverList.separated(
            findItemIndexCallback: _findItemIndex,
            itemCount: ordered.length + (older ? 1 : 0),
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) => index < ordered.length
                ? _entryWidget(context, ordered[index], now)
                : Center(
                    child: SizedBox.square(
                      dimension: 20,
                      child: widget.view.loadingOlder
                          ? const CircularProgressIndicator(strokeWidth: 2)
                          : null,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _messageFor(BuildContext context, ThreadMessage message) {
    final bubbleOf = widget.bubbleOf;
    if (bubbleOf != null) {
      if (message.fromUser || message.fromPot) return bubbleOf(message);
      return ThreadNotice(text: readOnlyNotice(context, message));
    }
    if (message.fromUser) {
      return Bubble.mine(
        text: widget.mineTextOf?.call(message) ?? message.body,
      );
    }
    if (message.fromPot) {
      return Bubble(
        text: message.body,
        avatar: widget.avatarOf(message),
        name: widget.nameOf?.call(message),
        hostLabel: widget.hostLabelOf?.call(message),
      );
    }
    final card = message.card;
    if (card == null || card is UnknownCard) {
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
    final UnknownCard card => l10n.cardUnknown(card.kind),
    null => '',
  };
}

/// "Today 09:00", "Yesterday 18:00", else the date and time.
String dayLine(BuildContext context, int millis, DateTime now) {
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context).toLanguageTag();
  final time = DateTime.fromMillisecondsSinceEpoch(millis);
  final days = DateUtils.dateOnly(
    now,
  ).difference(DateUtils.dateOnly(time)).inDays;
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
        fontSize: 12,
        height: 16 / 12,
        color: PircColorTokens.of(context)['text.muted'],
      ),
    ),
  );
}

/// The composer of a pot conversation or a group (`c-wrap` /
/// `c-composer`): the field over the tools row with the send button.
/// [onSend] gets the trimmed text and answers whether it was sent (the
/// field is then emptied; otherwise the draft stays).
///
/// With [onStop], the send arrow becomes a stop button while a reply can be
/// stopped; [stopping] disables that button while the host confirms. The
/// field, focus and draft stay as they are either way.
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
  });

  final String hint;
  final Future<bool> Function(String body) onSend;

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

  /// Stops the reply in flight; null shows the send arrow.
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
  bool _sending = false;
  bool _hasText = false;
  String _lastText = '';
  TextRange _lastComposing = TextRange.empty;
  int _textVersion = 0;

  late final AnimationController _arrow;
  late final AnimationController _stop;
  late final Listenable _icons;
  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  Duration _arrowDuration = PircMotion.fast;
  Duration _stopDuration = PircMotion.standard;
  Curve _arrowCurve = PircMotion.ease;
  Curve _stopCurve = PircMotion.springCurve;

  @override
  void initState() {
    super.initState();
    final controller = _text;
    _lastText = controller.text;
    _lastComposing = controller.value.composing;
    _hasText = controller.text.trim().isNotEmpty;
    controller.addListener(_onTextChanged);
    final showStop = _showsStop;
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
    _arrowCurve = next.transitionCurve(PircMotion.ease);
    _stopCurve = next.transitionCurve(PircMotion.springCurve);
    if (changed) _syncIcons();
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
      _lastComposing = next.value.composing;
      _textVersion++;
      _hasText = next.text.trim().isNotEmpty;
    }
    final wasStop = old.stopping || old.onStop != null;
    final isStop = widget.stopping || widget.onStop != null;
    if (wasStop != isStop) _syncIcons();
  }

  @override
  void dispose() {
    _arrow.dispose();
    _stop.dispose();
    _text.removeListener(_onTextChanged);
    _own?.dispose();
    super.dispose();
  }

  bool get _showsStop => widget.stopping || widget.onStop != null;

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
    if (text != _lastText || value.composing != _lastComposing) {
      _lastText = text;
      _lastComposing = value.composing;
      _textVersion++;
    }
    final hasText = text.trim().isNotEmpty;
    if (hasText != _hasText && mounted) {
      setState(() => _hasText = hasText);
    }
  }

  Future<void> _send() async {
    if (widget.stopping || widget.onStop != null) return;
    final controller = _text;
    final version = _textVersion;
    final body = controller.text.trim();
    if (body.isEmpty || _sending) return;
    setState(() => _sending = true);
    final sent = await widget.onSend(body);
    if (!mounted) return;
    // A delayed success only clears the text it sent, with no later edits
    // in the same controller; a new draft or composition stays.
    if (sent && identical(_text, controller) && _textVersion == version) {
      controller.clear();
    }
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
          return const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          );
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
    final elevation = Theme.of(context).extension<PircElevationTokens>();
    final showStop = _showsStop;
    final isStopping = widget.stopping;
    final sendMode = !showStop;
    final canSend = sendMode && widget.enabled && !_sending && _hasText;
    final canStop =
        showStop && !isStopping && widget.enabled && widget.onStop != null;
    final onPressed = sendMode
        ? (canSend ? _send : null)
        : (canStop ? widget.onStop : null);
    final tooltip = isStopping
        ? l10n.replyStopping
        : showStop
        ? l10n.stopThisReply
        : l10n.send;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.composerSideInset,
        0,
        PircSpacing.composerSideInset,
        8,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors['surface.input'],
          borderRadius: BorderRadius.circular(PircRadius.panel),
          boxShadow: elevation?.float,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?widget.above,
            TextField(
              key: const ValueKey('thread-composer-field'),
              controller: _text,
              enabled: widget.enabled,
              onEditingComplete: showStop ? () {} : null,
              minLines: 1,
              maxLines: 8,
              style: TextStyle(
                fontSize: 16,
                height: 24 / 16,
                color: colors['text.primary'],
              ),
              decoration: InputDecoration(
                hintText: widget.hint,
                hintStyle: TextStyle(
                  fontSize: 16,
                  height: 24 / 16,
                  color: colors['text.faint'],
                ),
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                isCollapsed: true,
                contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 8, 8),
              child: Row(
                children: [
                  ...widget.tools,
                  const Spacer(),
                  SizedBox.square(
                    dimension: PircSize.composerButton,
                    child: IconButton(
                      key: const ValueKey('thread-send'),
                      tooltip: tooltip,
                      padding: EdgeInsets.zero,
                      style: IconButton.styleFrom(
                        minimumSize: const Size.square(PircSize.composerButton),
                        backgroundColor: colors['action.primary'],
                        foregroundColor: colors['action.onPrimary'],
                        disabledBackgroundColor: colors['surface.subtle'],
                        disabledForegroundColor: colors['text.faint'],
                      ),
                      onPressed: onPressed,
                      icon: _buildIcon(sendMode: sendMode, sending: _sending),
                    ),
                  ),
                ],
              ),
            ),
          ],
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
