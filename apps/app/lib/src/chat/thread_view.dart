import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../format.dart';
import '../ime_anchor.dart';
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
    required this.avatarOf,
    required this.onLoadOlder,
    required this.onNewestShown,
    this.nameOf,
    this.hostLabelOf,
    this.mineTextOf,
    this.bubbleOf,
  });

  final ThreadView view;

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

/// A mounted row reuses its built child while its message instance and
/// callback revision stay unchanged. Rows disposed out of view release their
/// widgets; nothing is retained in a thread-wide cache.
class _ThreadRow extends StatefulWidget {
  const _ThreadRow({
    super.key,
    required this.message,
    required this.revision,
    required this.builder,
  });

  final ThreadMessage message;
  final int revision;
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
    final cached = _child;
    if (cached != null && TickerMode.valuesOf(context).enabled) return cached;
    final child = widget.builder(context, widget.message);
    _child = child;
    return child;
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
    return ListView.separated(
      key: const ValueKey('thread-list'),
      controller: _scroll,
      physics: _imePhysics,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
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
class ThreadComposer extends StatefulWidget {
  const ThreadComposer({
    super.key,
    required this.hint,
    required this.onSend,
    this.enabled = true,
    this.above,
    this.tools = const [],
    this.controller,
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

  @override
  State<ThreadComposer> createState() => _ThreadComposerState();
}

class _ThreadComposerState extends State<ThreadComposer> {
  TextEditingController? _own;
  TextEditingController get _text =>
      widget.controller ?? (_own ??= TextEditingController());
  bool _sending = false;
  bool _hasText = false;
  String _lastText = '';
  TextRange _lastComposing = TextRange.empty;
  int _textVersion = 0;

  @override
  void initState() {
    super.initState();
    final controller = _text;
    _lastText = controller.text;
    _lastComposing = controller.value.composing;
    _hasText = controller.text.trim().isNotEmpty;
    controller.addListener(_onTextChanged);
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
  }

  @override
  void dispose() {
    _text.removeListener(_onTextChanged);
    _own?.dispose();
    super.dispose();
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final elevation = Theme.of(context).extension<PircElevationTokens>();
    final canSend = widget.enabled && !_sending && _hasText;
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
                      tooltip: l10n.send,
                      padding: EdgeInsets.zero,
                      style: IconButton.styleFrom(
                        minimumSize: const Size.square(PircSize.composerButton),
                        backgroundColor: colors['action.primary'],
                        foregroundColor: colors['action.onPrimary'],
                        disabledBackgroundColor: colors['surface.subtle'],
                        disabledForegroundColor: colors['text.faint'],
                      ),
                      onPressed: canSend ? _send : null,
                      icon: _sending
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(LucideIcons.arrowUp, size: 18),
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
