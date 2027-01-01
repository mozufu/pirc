import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../format.dart';
import '../agent_words.dart';
import '../composer/image_viewer.dart';
import '../known_text.dart';
import '../ime_anchor.dart';
import '../message_search.dart';
import '../message_share.dart';
import '../message_fold.dart';
import '../window_resize.dart';

/// Builds one timeline entry; the conversation adds its own kinds (results,
/// pot instructions) through [WorkTimeline.messageBuilder].
typedef MessageBuilder =
    Widget? Function(BuildContext context, Message message);

/// The work timeline: a reversed list (newest at the bottom). It follows new
/// output only while the view is at the bottom; otherwise it keeps what the
/// reader sees and offers "New messages ↓" (or "A question waits for you ↓").
class WorkTimeline extends ConsumerStatefulWidget {
  const WorkTimeline({
    super.key,
    required this.messages,
    this.header,
    this.footer = const [],
    this.questionWaiting = false,
    this.messageBuilder,
    this.sessionId,
  });

  final List<Message> messages;

  /// Above the first message, scrolling with the history.
  final Widget? header;

  /// Widgets below the last message (question cards), newest last.
  final List<Widget> footer;
  final bool questionWaiting;
  final MessageBuilder? messageBuilder;

  /// Stable conversation identity for the long-message fold choices.
  final String? sessionId;

  @override
  ConsumerState<WorkTimeline> createState() => _WorkTimelineState();
}

/// A mounted row reuses its built child while its message instance and
/// builder stay unchanged. Rows disposed out of view release their widgets;
/// nothing is retained in a timeline-wide cache.
class _TimelineRow extends StatefulWidget {
  const _TimelineRow({
    super.key,
    required this.message,
    required this.messageBuilder,
    this.onDispose,
  });

  final Message message;
  final MessageBuilder? messageBuilder;
  final VoidCallback? onDispose;

  @override
  State<_TimelineRow> createState() => _TimelineRowState();
}

class _TimelineRowState extends State<_TimelineRow> {
  Widget? _child;

  @override
  void dispose() {
    widget.onDispose?.call();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The builder may read theme colors or strings through this context.
    Theme.of(context);
    Localizations.localeOf(context);
    _child = null;
  }

  @override
  void didUpdateWidget(_TimelineRow old) {
    super.didUpdateWidget(old);
    if (!identical(old.message, widget.message) ||
        old.messageBuilder != widget.messageBuilder) {
      _child = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Like the thread list, reuse the child only while this row is active.
    final cached = _child;
    if (cached != null && TickerMode.valuesOf(context).enabled) return cached;
    final child = _build(context);
    _child = child;
    return child;
  }

  Widget _build(BuildContext context) {
    final entry =
        widget.messageBuilder?.call(context, widget.message) ??
        _defaultEntry(context, widget.message);
    return Padding(
      padding: const EdgeInsets.only(bottom: PircSpacing.stackLg),
      child: entry,
    );
  }
}

class _WorkTimelineState extends ConsumerState<WorkTimeline>
    with SingleTickerProviderStateMixin {
  static const _bottomSlack = 48.0;

  late final ImeAnchorTracker _imeAnchor;
  late final ImeAnchorScrollController _controller;
  late final ImeAnchorScrollPhysics _imePhysics;
  late final AnimationController _jump;
  bool _atBottom = true;
  bool _unseen = false;
  _ScrollAnchor? _pendingScrollAnchor;
  bool _anchorCheckScheduled = false;
  bool _imeCheckScheduled = false;
  bool _motionMoves = true;
  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  Curve _jumpCurve = PircMotion.ease;
  bool _jumpTarget = false;
  bool _jumpMoves = true;
  bool _tickerEnabled = true;
  String _entranceScope = '';
  final _knownIds = <String>{};
  final _entranceIds = <String>{};
  int _entranceMaxCreatedAt = 0;
  final _messageIndex = <String, int>{};
  List<Message>? _indexedMessages;
  final _rowKeys = <String, GlobalKey>{};
  final _rowWidgets =
      <
        String,
        ({Message message, MessageBuilder? messageBuilder, Widget widget})
      >{};
  final _footerWidgets = <int, ({Widget child, Widget widget})>{};
  double? _stableViewportHeight;
  Size? _stableScreenSize;
  Size? _lastFoldSize;
  _FoldAnchor? _pendingFold;
  bool _foldCheckScheduled = false;
  double _foldTopSlack = 0;

  @override
  void initState() {
    super.initState();
    _imeAnchor = ImeAnchorTracker(onAdjusted: _onImeAdjusted);
    _controller = ImeAnchorScrollController(tracker: _imeAnchor);
    _imePhysics = ImeAnchorScrollPhysics(tracker: _imeAnchor);
    _controller.addListener(_onScroll);
    _jump = AnimationController(
      vsync: this,
      duration: PircMotion.fast,
      animationBehavior: AnimationBehavior.preserve,
    );
    _entranceScope = widget.sessionId ?? '';
    _resetEntrances(widget.messages);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final previous = _policy;
    final next = PircMotionPolicy.of(context);
    _policy = next;
    _motionMoves = next.moves;
    final ticker = TickerMode.valuesOf(context).enabled;
    final tickerChanged = ticker != _tickerEnabled;
    _tickerEnabled = ticker;
    _imeAnchor.initialize(View.of(context));
    if (next != previous || tickerChanged) _syncJumpPolicy();
  }

  @override
  void dispose() {
    _rowWidgets.clear();
    _footerWidgets.clear();
    _controller.dispose();
    _jump.dispose();
    super.dispose();
  }

  void _onImeAdjusted() {
    if (_imeCheckScheduled) return;
    _imeCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _imeCheckScheduled = false;
      if (!mounted || !_controller.hasClients) return;
      _onScroll();
    });
  }

  void _onScroll() {
    final atBottom = _controller.offset <= _bottomSlack;
    if (atBottom != _atBottom) {
      setState(() {
        _atBottom = atBottom;
        if (atBottom) _unseen = false;
      });
      _syncJumpTarget();
    }
  }

  /// The jump pill's presence follows only real facts: scrolled away and
  /// either unseen content grew below or a question waits. Turning the pill
  /// on or off never marks anything read or moves the reading anchor.
  bool get _showJump => !_atBottom && (_unseen || widget.questionWaiting);

  void _syncJumpTarget() => _syncJumpTo(_showJump);

  void _syncJumpTo(bool visible) {
    if (_jumpTarget == visible) return;
    _jumpTarget = visible;
    final target = visible ? 1.0 : 0.0;
    if (_policy.isOff || !_tickerEnabled) {
      _jump.stop();
      _jump.value = target;
      return;
    }
    _jumpMoves = _policy.moves;
    _jumpCurve = _policy.transitionCurve(PircMotion.ease);
    final duration = _policy.transition(PircMotion.fast);
    if (duration == Duration.zero) {
      _jump.stop();
      _jump.value = target;
      return;
    }
    _jump.animateTo(target, duration: duration, curve: Curves.linear);
  }

  /// Preference or visibility changes while the pill is moving finish the
  /// latest target; reduced motion keeps only a linear fade and off jumps.
  void _syncJumpPolicy() {
    final target = _jumpTarget ? 1.0 : 0.0;
    if (_policy.isOff || !_tickerEnabled) {
      _jump.stop();
      _jump.value = target;
      return;
    }
    if (!_jump.isAnimating) return;
    final current = _jumpCurve.transform(_jump.value.clamp(0.0, 1.0));
    _jumpMoves = false;
    _jumpCurve = Curves.linear;
    _jump.stop();
    _jump.value = current.clamp(0.0, 1.0);
    _jump.animateTo(
      target,
      duration: _policy.fadeDuration,
      curve: Curves.linear,
    );
  }

  /// Records the first entrance of each message by session + message.id.
  /// Initial history and backfilled older pages are remembered silently;
  /// streaming updates with the same id never take part.
  void _resetEntrances(List<Message> messages) {
    _knownIds
      ..clear()
      ..addAll(messages.map((message) => message.id));
    _entranceIds.clear();
    _entranceMaxCreatedAt = _maxCreatedAt(messages);
  }

  static int _maxCreatedAt(Iterable<Message> messages) {
    var max = 0;
    for (final message in messages) {
      if (message.createdAt > max) {
        max = message.createdAt;
      }
    }
    return max;
  }

  void _syncEntrances(WorkTimeline old) {
    final scope = widget.sessionId ?? '';
    final messages = widget.messages;
    if (scope != _entranceScope) {
      _entranceScope = scope;
      _resetEntrances(messages);
      return;
    }
    final previous = old.messages;
    if (identical(previous, messages)) return;
    if (messages.isEmpty) {
      if (previous.isNotEmpty) {
        _resetEntrances(messages);
      } else {
        _entranceIds.clear();
      }
      return;
    }
    if (previous.isEmpty) {
      // The first loaded batch after an empty snapshot is history; show it
      // without replaying every row as a new entrance.
      _resetEntrances(messages);
      return;
    }

    final oldLength = previous.length;
    final newLength = messages.length;
    if (oldLength == newLength) {
      // Ordinary same-length update (streaming tokens): unchanged message
      // instances keep their ids, so only inspect the changed instances.
      // A different id at any index still takes the full replacement path.
      var replacement = false;
      for (var i = 0; i < newLength; i++) {
        final before = previous[i];
        final after = messages[i];
        if (identical(before, after)) continue;
        if (before.id != after.id) {
          replacement = true;
          break;
        }
        final createdAt = after.createdAt;
        if (createdAt > _entranceMaxCreatedAt) {
          _entranceMaxCreatedAt = createdAt;
        }
      }
      if (!replacement) return;
    } else if (newLength > oldLength) {
      // Ordinary append: the previous list is an unchanged prefix.
      var prefix = true;
      for (var i = 0; i < oldLength; i++) {
        if (!identical(previous[i], messages[i])) {
          prefix = false;
          break;
        }
      }
      if (prefix) {
        var max = _entranceMaxCreatedAt;
        for (var i = oldLength; i < newLength; i++) {
          final message = messages[i];
          if (_knownIds.add(message.id)) {
            _entranceIds.add(message.id);
          }
          if (message.createdAt > max) max = message.createdAt;
        }
        _entranceMaxCreatedAt = max;
        return;
      }
      // Backfilled history: the previous list is an unchanged suffix. Older
      // pages stay silent; a newer notice inserted above a streaming partial
      // is still a new entrance.
      final offset = newLength - oldLength;
      var suffix = true;
      for (var i = 0; i < oldLength; i++) {
        if (!identical(previous[i], messages[offset + i])) {
          suffix = false;
          break;
        }
      }
      if (suffix) {
        final previousMax = _entranceMaxCreatedAt;
        var max = previousMax;
        for (var i = 0; i < offset; i++) {
          final message = messages[i];
          if (_knownIds.add(message.id) && message.createdAt > previousMax) {
            _entranceIds.add(message.id);
          }
          if (message.createdAt > max) max = message.createdAt;
        }
        _entranceMaxCreatedAt = max;
        return;
      }
    }

    // Slower path for replacements, reorders and mixed changes.
    final oldIds = {for (final message in previous) message.id};
    final currentIds = {for (final message in messages) message.id};
    // A full replacement (snapshot reload or another route's history) is
    // shown directly, not replayed as an entrance.
    if (oldIds.isNotEmpty && !messages.any((m) => oldIds.contains(m.id))) {
      _resetEntrances(messages);
      return;
    }
    _entranceIds.removeWhere((id) => !currentIds.contains(id));
    final previousMax = _maxCreatedAt(previous);
    var lastKnownIndex = -1;
    for (var i = 0; i < messages.length; i++) {
      if (oldIds.contains(messages[i].id)) lastKnownIndex = i;
    }
    for (var i = 0; i < messages.length; i++) {
      final message = messages[i];
      if (!_knownIds.add(message.id)) continue;
      final appended = i > lastKnownIndex;
      final newer = message.createdAt > previousMax;
      if (appended || newer) _entranceIds.add(message.id);
    }
    _entranceMaxCreatedAt = _maxCreatedAt(messages);
  }

  @override
  void didUpdateWidget(WorkTimeline old) {
    super.didUpdateWidget(old);
    if (old.sessionId != widget.sessionId) {
      _rowWidgets.clear();
      _footerWidgets.clear();
    } else if (old.footer.length != widget.footer.length) {
      _footerWidgets.removeWhere((index, _) => index >= widget.footer.length);
    }
    _syncEntrances(old);
    final grew =
        !identical(old.messages, widget.messages) ||
        old.footer.length != widget.footer.length;
    if (grew && _controller.hasClients && !_atBottom) {
      // Keep what the reader sees: content grew below them. Anchor on a
      // visible row's laid-out scroll position rather than the list's
      // maxScrollExtent, whose lazy extent estimate shifts while scrolling.
      _unseen = true;
      _pendingScrollAnchor ??= _captureScrollAnchor();
      if (_pendingScrollAnchor != null && !_anchorCheckScheduled) {
        _anchorCheckScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _anchorCheckScheduled = false;
          final anchor = _pendingScrollAnchor;
          _pendingScrollAnchor = null;
          if (!mounted || !_controller.hasClients || anchor == null) return;
          _applyScrollAnchor(anchor);
        });
      }
    }
    _syncJumpTarget();
  }

  _ScrollAnchor? _captureScrollAnchor() {
    final self = context.findRenderObject();
    if (self is! RenderBox || !self.attached || !self.hasSize) return null;
    final height = self.size.height;
    String? id;
    var bestDistance = double.infinity;
    double? offset;
    for (final entry in _rowKeys.entries) {
      final rowBox = entry.value.currentContext?.findRenderObject();
      if (rowBox is! RenderBox || !rowBox.attached || !rowBox.hasSize) {
        continue;
      }
      final top = rowBox.localToGlobal(Offset.zero, ancestor: self).dy;
      final bottom = top + rowBox.size.height;
      if (bottom <= 0 || top >= height) continue;
      final rowOffset = _rowScrollOffset(rowBox);
      if (rowOffset == null) continue;
      final distance = ((top + bottom) * 0.5 - height * 0.5).abs();
      if (distance < bestDistance) {
        bestDistance = distance;
        id = entry.key;
        offset = rowOffset;
      }
    }
    if (id == null || offset == null) return null;
    return _ScrollAnchor(id: id, offset: offset);
  }

  double? _rowScrollOffset(RenderBox rowBox) {
    final viewport = RenderAbstractViewport.maybeOf(rowBox);
    if (viewport == null) return null;
    return viewport.getOffsetToReveal(rowBox, 0.0).offset;
  }

  void _applyScrollAnchor(_ScrollAnchor anchor) {
    final rowBox = _rowKeys[anchor.id]?.currentContext?.findRenderObject();
    if (rowBox is! RenderBox || !rowBox.attached || !rowBox.hasSize) return;
    final offset = _rowScrollOffset(rowBox);
    if (offset == null) return;
    final delta = offset - anchor.offset;
    if (delta > 0.01) _controller.adjustForContentGrowth(delta);
  }

  void _toBottom() {
    if (!_motionMoves) {
      _controller.jumpTo(0);
      return;
    }
    _controller.animateTo(
      0,
      duration: PircMotion.sheet,
      curve: PircMotion.ease,
    );
  }

  /// Updates the message-ID -> list index map. Streaming updates keep the
  /// list length and IDs; new messages are added incrementally. A stale
  /// lookup repairs the map from the current list.
  void _syncMessageIndex() {
    final messages = widget.messages;
    if (identical(_indexedMessages, messages)) return;
    final previous = _indexedMessages;
    if (previous == null || messages.length < previous.length) {
      _messageIndex.clear();
      for (var i = 0; i < messages.length; i++) {
        _messageIndex[messages[i].id] = i;
      }
    } else if (messages.length > previous.length) {
      for (var i = previous.length; i < messages.length; i++) {
        _messageIndex[messages[i].id] = i;
      }
      if (previous.isNotEmpty) {
        final lastId = previous.last.id;
        final previousIndex = previous.length - 1;
        if (previousIndex >= messages.length ||
            messages[previousIndex].id != lastId) {
          final moved = messages.indexWhere(
            (message) => message.id == lastId,
            previousIndex,
          );
          if (moved >= 0) _messageIndex[lastId] = moved;
        }
      }
    }
    _indexedMessages = messages;
  }

  int? _messageIndexFor(String id) {
    final messages = widget.messages;
    final index = _messageIndex[id];
    if (index != null && index < messages.length && messages[index].id == id) {
      return index;
    }
    _messageIndex.clear();
    for (var i = 0; i < messages.length; i++) {
      _messageIndex[messages[i].id] = i;
    }
    _indexedMessages = messages;
    final rebuilt = _messageIndex[id];
    if (rebuilt != null &&
        rebuilt < messages.length &&
        messages[rebuilt].id == id) {
      return rebuilt;
    }
    return null;
  }

  int? _findItemIndex(Key key) {
    if (key is! ValueKey<String>) return null;
    final value = key.value;
    final messages = widget.messages;
    final footer = widget.footer;
    final total = messages.length + footer.length;
    if (value == 'work-header') return widget.header == null ? null : total;
    if (value.startsWith('work-message-')) {
      final index = _messageIndexFor(value.substring('work-message-'.length));
      return index == null ? null : total - 1 - index;
    }
    if (value.startsWith('work-footer-')) {
      final index = int.tryParse(value.substring('work-footer-'.length));
      if (index == null || index < 0 || index >= footer.length) return null;
      return total - 1 - (messages.length + index);
    }
    return null;
  }

  GlobalKey _rowKey(String id) => _rowKeys.putIfAbsent(id, GlobalKey.new);

  Widget _messageRow(Message message) {
    final builder = widget.messageBuilder;
    final cached = _rowWidgets[message.id];
    if (_tickerEnabled &&
        cached != null &&
        identical(cached.message, message) &&
        cached.messageBuilder == builder) {
      return cached.widget;
    }
    final row = KeyedSubtree(
      key: ValueKey<String>('work-message-${message.id}'),
      child: MessageSearchRow(
        id: message.id,
        child: _EntryMotion(
          key: ValueKey<String>('work-entry-${message.id}'),
          animate: _entranceIds.remove(message.id),
          child: _TimelineRow(
            key: _rowKey(message.id),
            message: message,
            messageBuilder: builder,
            onDispose: () => _rowWidgets.remove(message.id),
          ),
        ),
      ),
    );
    _rowWidgets[message.id] = (
      message: message,
      messageBuilder: builder,
      widget: row,
    );
    return row;
  }

  Widget _footerRow(int index, Widget child) {
    final cached = _footerWidgets[index];
    if (cached != null && identical(cached.child, child)) return cached.widget;
    final row = Padding(
      key: ValueKey<String>('work-footer-$index'),
      padding: const EdgeInsets.only(bottom: PircSpacing.stackLg),
      child: child,
    );
    _footerWidgets[index] = (child: child, widget: row);
    return row;
  }

  String get _foldScopeKey => 'work:${widget.sessionId ?? ''}';

  String _foldKey(String messageId) => '$_foldScopeKey:$messageId';

  void _toggleMessage(String messageId, bool expanded) {
    if (!expanded && _foldTopSlack != 0) {
      _foldTopSlack = 0;
    }
    final self = context.findRenderObject();
    final rowKey = _rowKeys[messageId];
    final rowBox = rowKey?.currentContext?.findRenderObject();
    if (self is RenderBox &&
        rowBox is RenderBox &&
        rowBox.attached &&
        self.hasSize) {
      final rowTop = rowBox.localToGlobal(Offset.zero, ancestor: self).dy;
      _pendingFold = _FoldAnchor(
        id: messageId,
        expanding: expanded,
        anchorTop: rowTop,
      );
      _lastFoldSize = null;
    }
    ref
        .read(messageFoldProvider.notifier)
        .setChoice(_foldKey(messageId), expanded);
    _scheduleFoldCheck();
  }

  void _scheduleFoldCheck() {
    if (_foldCheckScheduled || _pendingFold == null) return;
    _foldCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _foldCheckScheduled = false;
      if (!mounted || _pendingFold == null) return;
      _applyFoldAnchor();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  double? _listContentExtent(RenderBox rowBox) {
    final viewport = RenderAbstractViewport.maybeOf(rowBox);
    if (viewport is! RenderViewportBase) return null;
    RenderSliver? sliver;
    viewport.visitChildren((child) {
      if (sliver == null && child is RenderSliver) sliver = child;
    });
    final extent = sliver?.geometry?.scrollExtent;
    return extent != null && extent.isFinite ? extent : null;
  }

  void _applyFoldAnchor() {
    final pending = _pendingFold;
    if (pending == null || !_controller.hasClients) return;
    final self = context.findRenderObject();
    final rowBox = _rowKeys[pending.id]?.currentContext?.findRenderObject();
    if (self is! RenderBox || rowBox is! RenderBox || !rowBox.attached) {
      _pendingFold = null;
      return;
    }
    final size = rowBox.size;
    final top = rowBox.localToGlobal(Offset.zero, ancestor: self).dy;
    final bottom = top + size.height;
    final viewHeight = self.size.height;
    final double delta;
    if (pending.expanding && _controller.position.maxScrollExtent == 0) {
      // Do not push the end of a short document behind the composer when
      // the expanded conversation fits without any scrolling.
      delta = 0;
    } else if (pending.expanding) {
      delta = pending.anchorTop - top;
    } else if (top < 0) {
      delta = -top;
    } else if (bottom > viewHeight) {
      delta = viewHeight - bottom;
    } else {
      delta = 0;
    }
    if (delta.abs() > 0.01) {
      final position = _controller.position;
      final raw = _controller.offset + delta;
      if (pending.expanding && raw > position.maxScrollExtent + 0.01) {
        // The message is near the end of the history: allow the blank space
        // above it (which was there before expansion) to remain scrollable
        // so its first visible line stays pinned instead of jumping to the
        // top of the content.
        final extent = _listContentExtent(rowBox);
        if (extent != null) {
          final needed = raw + viewHeight - extent;
          if (needed > 0.01) {
            _foldTopSlack += needed;
            setState(() {});
            _scheduleFoldCheck();
            return;
          }
        }
      }
      final target = raw.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      _controller.jumpTo(target);
    }
    if (_lastFoldSize == size) {
      pending.stable++;
    } else {
      pending.stable = 0;
      _lastFoldSize = size;
    }
    if (pending.stable >= 2) {
      _pendingFold = null;
      _lastFoldSize = null;
      return;
    }
    _foldCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _foldCheckScheduled = false;
      if (mounted && _pendingFold != null) _applyFoldAnchor();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _onMessageSized(String messageId) {
    if (_pendingFold?.id == messageId) _scheduleFoldCheck();
  }

  Future<void> _shareMessage(BuildContext context, String text) =>
      shareMessage(context, ref, text);

  double _trackStableViewport(BuildContext context, double height) {
    final screen = context
        .getInheritedWidgetOfExactType<MediaQuery>()!
        .data
        .size;
    if (_stableViewportHeight == null ||
        windowResized(_stableScreenSize, screen)) {
      _stableScreenSize = screen;
      _stableViewportHeight = height;
    } else if (height > _stableViewportHeight!) {
      _stableViewportHeight = height;
    }
    return _stableViewportHeight!;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final folds = ref.watch(messageFoldProvider);
    _syncMessageIndex();
    final messages = widget.messages;
    final footer = widget.footer;
    final total = messages.length + footer.length;
    final foldScope = _foldScopeKey;
    ref.listen(messageFoldProvider, (_, _) => _scheduleFoldCheck());
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : MediaQuery.heightOf(context);
        final stable = _trackStableViewport(context, height);
        return WorkMessageFoldScope(
          scopeKey: foldScope,
          choices: folds.choices,
          stableViewportHeight: stable,
          onToggle: _toggleMessage,
          onShare: _shareMessage,
          onMessageSized: _onMessageSized,
          child: Stack(
            children: [
              ListView.builder(
                controller: _controller,
                physics: _imePhysics,
                reverse: true,
                padding: EdgeInsets.fromLTRB(
                  PircSpacing.gutterPhone,
                  PircSpacing.stackLg + _foldTopSlack,
                  PircSpacing.gutterPhone,
                  PircSpacing.stackLg,
                ),
                itemCount: widget.header == null ? total : total + 1,
                findChildIndexCallback: _findItemIndex,
                itemBuilder: (context, index) {
                  if (index == total) {
                    return Padding(
                      key: const ValueKey<String>('work-header'),
                      padding: const EdgeInsets.only(
                        bottom: PircSpacing.stackLg,
                      ),
                      child: widget.header,
                    );
                  }
                  final entry = total - 1 - index;
                  if (entry < messages.length) {
                    return _messageRow(messages[entry]);
                  }
                  final footerIndex = entry - messages.length;
                  return _footerRow(footerIndex, footer[footerIndex]);
                },
              ),
              Positioned(
                bottom: PircSpacing.stackMd,
                left: 0,
                right: 0,
                child: Center(
                  child: AnimatedBuilder(
                    animation: _jump,
                    builder: (context, _) {
                      final raw = _jump.value.clamp(0.0, 1.0);
                      if (!_jumpTarget && raw <= 0) {
                        return const SizedBox.shrink();
                      }
                      final progress = _jumpCurve
                          .transform(raw)
                          .clamp(0.0, 1.0);
                      final opacity = _policy.isOff ? 1.0 : progress;
                      final scale = _policy.moves && _jumpMoves
                          ? PircMotion.pressScale +
                                (1 - PircMotion.pressScale) * progress
                          : 1.0;
                      return IgnorePointer(
                        ignoring: !_jumpTarget,
                        child: ExcludeSemantics(
                          excluding: !_jumpTarget,
                          child: Opacity(
                            key: const ValueKey('work-jump-opacity'),
                            opacity: opacity,
                            child: Transform.scale(
                              key: const ValueKey('work-jump-scale'),
                              scale: scale,
                              child: _JumpPill(
                                label: widget.questionWaiting
                                    ? l10n.questionWaits
                                    : l10n.jumpToNewMessages,
                                onPressed: _toBottom,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The first entrance of one work document item: fade in with `fast` and
/// rise from 8 below ([PircSize.messageRiseSmall]). Reduced motion keeps
/// the 150 ms linear fade with no offset; off shows the end state directly.
/// Only paint transforms are used, so the reverse list's layout and anchor
/// stay intact while the row enters.
class _EntryMotion extends StatefulWidget {
  const _EntryMotion({super.key, required this.animate, required this.child});

  final bool animate;
  final Widget child;

  @override
  State<_EntryMotion> createState() => _EntryMotionState();
}

class _EntryMotionState extends State<_EntryMotion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: PircMotion.fast,
    value: widget.animate ? 0 : 1,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final bool _animated = widget.animate;
  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  Curve _curve = PircMotion.ease;
  bool _moves = true;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = PircMotionPolicy.of(context);
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final first = !_started;
    final policyChanged = next != _policy;
    _policy = next;
    if (!_animated || next.isOff || !tickerEnabled) {
      _controller.stop();
      _controller.value = 1;
      _started = true;
      return;
    }
    if (first) {
      _started = true;
      _moves = next.moves;
      _curve = next.transitionCurve(PircMotion.ease);
      _controller.duration = next.transition(PircMotion.fast);
      _controller.forward(from: 0);
    } else if (policyChanged && _controller.isAnimating) {
      final current = _curve.transform(_controller.value.clamp(0.0, 1.0));
      _moves = false;
      _curve = Curves.linear;
      _controller.stop();
      _controller.value = current.clamp(0.0, 1.0);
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
    if (!_animated) return widget.child;
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        if (_policy.isOff) return child!;
        final progress = _curve
            .transform(_controller.value.clamp(0.0, 1.0))
            .clamp(0.0, 1.0);
        final moves = _policy.moves && _moves;
        final offset = moves ? PircSize.messageRiseSmall * (1 - progress) : 0.0;
        return Opacity(
          opacity: progress,
          child: Transform.translate(offset: Offset(0, offset), child: child),
        );
      },
    );
  }
}

/// `c-jump`: the floating "New messages" / "A question waits for you" pill.
/// It floats above the timeline (surface.layer + elevation.pop) in warning
/// ink over a 44 px hit target; its visual pill is 36 high.
class _JumpPill extends StatelessWidget {
  const _JumpPill({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final elevation = Theme.of(context).extension<PircElevationTokens>();
    final ink = colors['text.warning'];
    final style = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w500, color: ink);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onPressed,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('work-jump-pill'),
          onTap: onPressed,
          customBorder: const StadiumBorder(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: PircSize.touchTargetMin,
              minWidth: PircSize.touchTargetMin,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors['surface.layer'],
                  borderRadius: BorderRadius.circular(PircRadius.pill),
                  boxShadow: elevation?.pop,
                ),
                child: SizedBox(
                  height: 36,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(LucideIcons.arrowDown, size: 16, color: ink),
                        const SizedBox(width: 6),
                        Text(label, style: style),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScrollAnchor {
  const _ScrollAnchor({required this.id, required this.offset});

  final String id;
  final double offset;
}

class _FoldAnchor {
  _FoldAnchor({
    required this.id,
    required this.expanding,
    required this.anchorTop,
  });
  final String id;
  final bool expanding;
  final double anchorTop;
  int stable = 0;
}

Widget? _defaultEntry(BuildContext context, Message message) =>
    switch (message.role) {
      'user' => UserMessage(message: message),
      'assistant' => AssistantMessage(message: message),
      _ => SystemEvent(message: message),
    };

/// `c-user`: the user's message in a soft bubble, right-aligned.
class UserMessage extends StatelessWidget {
  const UserMessage({super.key, required this.message, this.tag, this.source});

  final Message message;

  /// Shown above the bubble ("From `pot`").
  final Widget? tag;

  /// Shown under the bubble ("Not sent by you").
  final String? source;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        ?tag,
        LayoutBuilder(
          builder: (context, constraints) => ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: tag == null
                  ? constraints.maxWidth * 0.82
                  : constraints.maxWidth,
            ),
            child: WorkMessageMenu(
              messageId: message.id,
              source: message.content,
              borderRadius: BorderRadius.circular(PircRadius.xl),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: PircSpacing.stackLg,
                  vertical: PircSpacing.stackMd,
                ),
                decoration: BoxDecoration(
                  color: colors['surface.bubble'],
                  borderRadius: BorderRadius.circular(PircRadius.xl),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (message.images.isNotEmpty)
                      InlineImages(images: message.images),
                    if (message.content.trim().isNotEmpty)
                      FoldableMessageBody(
                        messageId: message.id,
                        source: message.content,
                        lineHeight: 24 / 16,
                        crossAxisAlignment: CrossAxisAlignment.end,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (source != null)
          Padding(
            padding: const EdgeInsets.only(top: PircSpacing.stackXs),
            child: Text(
              source!,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: colors['text.muted']),
              textAlign: TextAlign.end,
            ),
          ),
      ],
    );
  }
}

/// `c-asst`: the assistant's text without a container, then its tool steps.
class AssistantMessage extends StatelessWidget {
  const AssistantMessage({super.key, required this.message});

  final Message message;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final failed = message.stopReason == 'error';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkMessageMenu(
          messageId: message.id,
          source: message.content,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (message.content.trim().isNotEmpty)
                FoldableMessageBody(
                  messageId: message.id,
                  source: message.content,
                  streaming: message.isPartial,
                ),
              if (message.images.isNotEmpty)
                InlineImages(images: message.images),
            ],
          ),
        ),
        if (message.tools.isNotEmpty) ...[
          const SizedBox(height: PircSpacing.stackSm),
          RunCard(tools: message.tools),
        ],
        if (failed || message.stopReason == 'aborted')
          Padding(
            padding: const EdgeInsets.only(top: PircSpacing.stackXs),
            child: Text(
              failed
                  ? switch (message.errorMessage) {
                      null => l10n.turnFailed,
                      final error when isInterruptedReply(error) =>
                        l10n.turnInterrupted,
                      final error => agentNotice(
                        l10n,
                        claudeCodeText(context, error),
                      ),
                    }
                  : l10n.turnStopped,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: failed ? colors['status.danger'] : colors['text.muted'],
              ),
            ),
          ),
      ],
    );
  }
}

/// `c-run`: tool steps folded into one card: "n tool steps", failures with
/// ✕ and text; expanded, one row per step with its output.
class RunCard extends StatefulWidget {
  const RunCard({super.key, required this.tools});

  final List<ToolCall> tools;

  @override
  State<RunCard> createState() => _RunCardState();
}

class _RunCardState extends State<RunCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final tools = widget.tools;
    final failed = tools.where((tool) => tool.status == 'failed').length;
    final running = tools.any((tool) => tool.status == 'running');
    return Material(
      color: colors['surface.subtle'],
      borderRadius: BorderRadius.circular(PircRadius.md),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: SizedBox(
              height: 44,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: PircSpacing.stackMd,
                ),
                child: Row(
                  children: [
                    Icon(
                      _open
                          ? LucideIcons.chevronDown
                          : LucideIcons.chevronRight,
                      size: PircSize.iconInline,
                    ),
                    const SizedBox(width: PircSpacing.stackSm),
                    Expanded(
                      child: Wrap(
                        spacing: PircSpacing.stackSm,
                        runSpacing: 0,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            l10n.toolSteps(tools.length),
                            style: text.bodyMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (running)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const StateDot(DotState.running),
                                const SizedBox(width: 4),
                                Text(l10n.stateRunning, style: text.bodySmall),
                              ],
                            ),
                          if (failed > 0)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  LucideIcons.x,
                                  size: 14,
                                  color: colors['status.danger'],
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  l10n.toolFailures(failed),
                                  style: text.bodySmall?.copyWith(
                                    color: colors['status.danger'],
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_open)
            for (final tool in tools) _ToolStep(tool: tool)
          else if (tools.any((tool) => tool.images.isNotEmpty))
            // Image results stay visible while the steps are folded.
            Padding(
              padding: const EdgeInsets.fromLTRB(
                PircSpacing.stackMd,
                0,
                PircSpacing.stackMd,
                PircSpacing.stackSm,
              ),
              child: InlineImages(
                images: [for (final tool in tools) ...tool.images],
              ),
            ),
        ],
      ),
    );
  }
}

class _ToolStep extends StatelessWidget {
  const _ToolStep({required this.tool});
  final ToolCall tool;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final (icon, color, label) = switch (tool.status) {
      'failed' => (LucideIcons.x, colors['status.danger'], l10n.stepFailed),
      'running' => (
        LucideIcons.loader,
        colors['accent.default'],
        l10n.stateRunning,
      ),
      _ => (LucideIcons.check, colors['status.success'], l10n.stepDone),
    };
    final output = tool.output?.trim() ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.stackMd,
        0,
        PircSpacing.stackMd,
        PircSpacing.stackSm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: color, semanticLabel: label),
              const SizedBox(width: PircSpacing.stackSm),
              Expanded(
                child: Text(
                  tool.title ?? tool.name,
                  style: text.bodySmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (output.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: PircSpacing.stackXs),
              padding: const EdgeInsets.all(PircSpacing.stackSm),
              decoration: BoxDecoration(
                color: colors['code.bg'],
                borderRadius: BorderRadius.circular(PircRadius.sm),
              ),
              child: Text(
                output.length > 4000 ? '${output.substring(0, 4000)}…' : output,
                style: PircType.monoCode.style(color: colors['code.text']),
              ),
            ),
          if (tool.images.isNotEmpty) InlineImages(images: tool.images),
        ],
      ),
    );
  }
}

/// A system notice in the timeline (compaction, branch, runner notices).
class SystemEvent extends StatelessWidget {
  const SystemEvent({super.key, required this.message});

  final Message message;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final color = switch (message.level) {
      'error' => colors['status.danger'],
      'warning' => colors['text.warning'],
      _ => colors['text.muted'],
    };
    final label = message.label;
    var content = message.content.trim();
    if (message.systemKind == 'notice') {
      content = agentNotice(
        AppLocalizations.of(context),
        claudeCodeText(context, content),
      );
    }
    if (message.claudeUsage case final usage?) {
      return _ClaudeCodeUsageLine(usage: usage);
    }
    if (message.antigravityUsage case final usage?) {
      return _AntigravityUsageLine(usage: usage);
    }
    return Center(
      child: Text(
        [?label, if (content.isNotEmpty) content].join(' · '),
        textAlign: TextAlign.center,
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
      ),
    );
  }
}

/// What a turn of Claude Code used. The figures are its own: these requests
/// do not pass through pirc, and the cost is an estimate, not a bill.
class _ClaudeCodeUsageLine extends StatelessWidget {
  const _ClaudeCodeUsageLine({required this.usage});

  final ClaudeCodeUsage usage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cost = usage.estimatedCostUsd;
    return Center(
      child: Text(
        [
          l10n.claudeCodeUsage(
            grouped(context, usage.totalInputTokens),
            grouped(context, usage.cacheReadTokens),
            grouped(context, usage.outputTokens),
          ),
          if (cost != null)
            l10n.claudeCodeUsageCost('\$${cost.toStringAsFixed(4)}'),
        ].join(sentenceGap(l10n)),
        key: const ValueKey('claude-code-usage'),
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: PircColorTokens.of(context)['text.muted'],
        ),
      ),
    );
  }
}

/// What a turn of Antigravity used, in its own figures: these requests do not
/// pass through pirc.
class _AntigravityUsageLine extends StatelessWidget {
  const _AntigravityUsageLine({required this.usage});

  final AntigravityUsage usage;

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      AppLocalizations.of(context).antigravityUsage(
        grouped(context, usage.inputTokens),
        grouped(context, usage.cacheReadTokens),
        grouped(context, usage.outputTokens),
      ),
      key: const ValueKey('antigravity-usage'),
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: PircColorTokens.of(context)['text.muted'],
      ),
    ),
  );
}

/// Images in a message or a tool result: thumbnails up to 240 high; a tap
/// shows them on the whole screen. Data that does not decode shows a note
/// instead.
class InlineImages extends StatelessWidget {
  const InlineImages({super.key, required this.images});

  final List<InlineImage> images;

  static Uint8List? _bytes(InlineImage image) {
    try {
      return base64Decode(image.base64);
    } on FormatException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    Widget unreadable() => Text(
      l10n.imageUnreadable,
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: colors['text.muted']),
    );
    final decoded = [for (final image in images) _bytes(image)];
    final viewable = [
      for (final (index, bytes) in decoded.indexed)
        if (bytes != null)
          ViewerImage(id: index, bytes: bytes, name: l10n.imageLabel),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: PircSpacing.stackXs),
      child: Wrap(
        spacing: PircSpacing.stackSm,
        runSpacing: PircSpacing.stackSm,
        children: [
          for (final (index, bytes) in decoded.indexed)
            if (bytes != null)
              Semantics(
                image: true,
                button: true,
                label: l10n.imageLabel,
                child: GestureDetector(
                  onTap: () => showImageViewer(
                    context,
                    images: viewable,
                    initial: viewable.indexWhere((image) => image.id == index),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(PircRadius.sm),
                    child: ConstrainedBox(
                      // At least a tap target, however small the image.
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                        maxHeight: 240,
                        maxWidth: 320,
                      ),
                      child: Image.memory(
                        bytes,
                        fit: BoxFit.contain,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => unreadable(),
                      ),
                    ),
                  ),
                ),
              )
            else
              unreadable(),
        ],
      ),
    );
  }
}
