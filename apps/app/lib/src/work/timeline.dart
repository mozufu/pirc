import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../ime_anchor.dart';
import '../message_search.dart';
import '../message_share.dart';
import 'message_fold.dart';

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
    this.footer = const [],
    this.questionWaiting = false,
    this.messageBuilder,
    this.sessionId,
  });

  final List<Message> messages;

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
  });

  final Message message;
  final MessageBuilder? messageBuilder;

  @override
  State<_TimelineRow> createState() => _TimelineRowState();
}

class _TimelineRowState extends State<_TimelineRow> {
  Widget? _child;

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

class _WorkTimelineState extends ConsumerState<WorkTimeline> {
  static const _bottomSlack = 48.0;

  late final ImeAnchorTracker _imeAnchor;
  late final ImeAnchorScrollController _controller;
  late final ImeAnchorScrollPhysics _imePhysics;
  bool _atBottom = true;
  bool _unseen = false;
  double? _extent;
  double? _extentCompensated;
  bool _imeCheckScheduled = false;
  bool _motionMoves = true;
  final _messageIndex = <String, int>{};
  List<Message>? _indexedMessages;
  final _rowKeys = <String, GlobalKey>{};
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
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motionMoves = PircMotionPolicy.of(context).moves;
    _imeAnchor.initialize(View.of(context));
  }

  @override
  void dispose() {
    _controller.dispose();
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
    }
  }

  @override
  void didUpdateWidget(WorkTimeline old) {
    super.didUpdateWidget(old);
    final grew =
        !identical(old.messages, widget.messages) ||
        old.footer.length != widget.footer.length;
    if (!grew || !_controller.hasClients) return;
    if (_atBottom) return;
    // Keep what the reader sees: content grew below them. The physics has
    // already shifted for any concurrent IME viewport change, so subtract
    // that compensation from the extent delta.
    _extent = _controller.position.maxScrollExtent;
    _extentCompensated = _imeAnchor.compensated;
    _unseen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients || _extent == null) return;
      final compensated =
          _imeAnchor.compensated -
          (_extentCompensated ?? _imeAnchor.compensated);
      final delta =
          _controller.position.maxScrollExtent - _extent! - compensated;
      _extent = null;
      _extentCompensated = null;
      if (delta > 0) _controller.jumpTo(_controller.offset + delta);
    });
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

  Widget _messageRow(Message message) => KeyedSubtree(
    key: ValueKey<String>('work-message-${message.id}'),
    child: MessageSearchRow(
      id: message.id,
      child: _TimelineRow(
        key: _rowKey(message.id),
        message: message,
        messageBuilder: widget.messageBuilder,
      ),
    ),
  );

  Widget _footerRow(int index, Widget child) => Padding(
    key: ValueKey<String>('work-footer-$index'),
    padding: const EdgeInsets.only(bottom: PircSpacing.stackLg),
    child: child,
  );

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
    final screen = MediaQuery.sizeOf(context);
    if (_stableViewportHeight == null || _stableScreenSize != screen) {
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
    final showJump = !_atBottom && (_unseen || widget.questionWaiting);
    final foldScope = _foldScopeKey;
    ref.listen(messageFoldProvider, (_, _) => _scheduleFoldCheck());
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : MediaQuery.sizeOf(context).height;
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
                itemCount: total,
                findChildIndexCallback: _findItemIndex,
                itemBuilder: (context, index) {
                  final entry = total - 1 - index;
                  if (entry < messages.length) {
                    return _messageRow(messages[entry]);
                  }
                  final footerIndex = entry - messages.length;
                  return _footerRow(footerIndex, footer[footerIndex]);
                },
              ),
              if (showJump)
                Positioned(
                  bottom: PircSpacing.stackMd,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: FilledButton.tonalIcon(
                      onPressed: _toBottom,
                      icon: const Icon(LucideIcons.arrowDown, size: 16),
                      label: Text(
                        widget.questionWaiting
                            ? l10n.questionWaits
                            : l10n.jumpToNewMessages,
                      ),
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
        if (message.content.trim().isNotEmpty)
          FoldableMessageBody(
            messageId: message.id,
            source: message.content,
            streaming: message.isPartial,
          ),
        if (message.images.isNotEmpty) InlineImages(images: message.images),
        if (message.tools.isNotEmpty) ...[
          const SizedBox(height: PircSpacing.stackSm),
          RunCard(tools: message.tools),
        ],
        if (failed || message.stopReason == 'aborted')
          Padding(
            padding: const EdgeInsets.only(top: PircSpacing.stackXs),
            child: Text(
              failed
                  ? (message.errorMessage ?? l10n.turnFailed)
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
    final content = message.content.trim();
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

/// Images in a message or a tool result: thumbnails up to 240 high; a tap
/// shows one whole. Data that does not decode shows a note instead.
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: PircSpacing.stackXs),
      child: Wrap(
        spacing: PircSpacing.stackSm,
        runSpacing: PircSpacing.stackSm,
        children: [
          for (final image in images)
            if (_bytes(image) case final bytes?)
              Semantics(
                image: true,
                button: true,
                label: l10n.imageLabel,
                child: GestureDetector(
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (context) => Dialog(
                      clipBehavior: Clip.antiAlias,
                      child: InteractiveViewer(
                        child: Image.memory(
                          bytes,
                          errorBuilder: (_, _, _) => unreadable(),
                        ),
                      ),
                    ),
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
