import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';

/// Builds one timeline entry; the conversation adds its own kinds (results,
/// pot instructions) through [WorkTimeline.messageBuilder].
typedef MessageBuilder =
    Widget? Function(BuildContext context, Message message);

/// Tracks the IME inset across the lifetime of a reverse message list.
///
/// The tracker reads the live [MediaQuery] without subscribing to it, so
/// keyboard animation frames do not rebuild the rows. [initialize] records
/// the inset before the first layout; [compensate] returns the anchored
/// offset when this layout is an IME-driven viewport change. [compensated]
/// accumulates the offsets applied so a list's content-growth adjustment can
/// avoid counting the same viewport delta twice.
class ImeAnchorTracker {
  ImeAnchorTracker(this.context, {this.onAdjusted});

  final BuildContext context;

  /// Called after a layout compensates for an IME viewport change.
  final VoidCallback? onAdjusted;

  double? _inset;
  Size? _size;
  double _compensated = 0;

  double get compensated => _compensated;

  void initialize() {
    _inset ??= _currentInset();
    _size ??= _currentSize();
  }

  ({double insetDelta, bool resized})? _observe() {
    final currentInset = _currentInset();
    final currentSize = _currentSize();
    final previousInset = _inset;
    final previousSize = _size;
    _inset = currentInset;
    _size = currentSize;
    if (previousInset == null || previousSize == null) return null;
    return (
      insetDelta: currentInset - previousInset,
      resized: currentSize != previousSize,
    );
  }

  /// Returns the adjusted offset for a reverse list whose viewport changed
  /// because the IME inset is opening or closing, or null to keep the normal
  /// physics result.
  ///
  /// The inset is always observed so the baseline follows every layout, even
  /// when the change is skipped (resize, user scroll, active growth or
  /// already at the bottom).
  double? compensate({
    required double oldPixels,
    required double newPixels,
    required double oldViewportDimension,
    required double newViewportDimension,
    required double oldMinScrollExtent,
    required double oldMaxScrollExtent,
    required double newMinScrollExtent,
    required double newMaxScrollExtent,
    required bool isScrolling,
    required double velocity,
  }) {
    final observed = _observe();
    if (observed == null || observed.insetDelta == 0 || observed.resized) {
      return null;
    }
    if (isScrolling || velocity != 0) return null;
    if ((oldPixels - newPixels).abs() > 1e-6) return null;
    final viewportDelta = newViewportDimension - oldViewportDimension;
    if (viewportDelta == 0 || observed.insetDelta * viewportDelta >= 0) {
      return null;
    }
    if (oldPixels <= _imeAwayFromBottom ||
        oldPixels < oldMinScrollExtent ||
        oldPixels > oldMaxScrollExtent) {
      return null;
    }
    return (newPixels - viewportDelta)
        .clamp(newMinScrollExtent, newMaxScrollExtent)
        .toDouble();
  }

  /// Advances the inset snapshot without changing the scroll offset.
  void observeLayout() => _observe();

  void recordCompensation(double delta) {
    if (delta == 0) return;
    _compensated += delta;
    onAdjusted?.call();
  }

  static const _imeAwayFromBottom = 48.0;

  Size _currentSize() =>
      context.getInheritedWidgetOfExactType<MediaQuery>()?.data.size ??
      Size.zero;

  double _currentInset() {
    // Scaffold removes the bottom view inset from its body's MediaQuery to
    // avoid double-applying the keyboard; walk up to the outer MediaQuery
    // that still carries the live inset.
    var inset = 0.0;
    context.visitAncestorElements((element) {
      final widget = element.widget;
      if (widget is MediaQuery) {
        final bottom = widget.data.viewInsets.bottom;
        if (bottom > 0) {
          inset = bottom;
          return false;
        }
      }
      return true;
    });
    return inset;
  }
}

/// Keeps a reverse message list's visible anchor steady while the keyboard
/// opens or closes by compensating its scroll offset for the viewport delta.
///
/// The compensation is scoped to a viewport change in the opposite direction
/// of the IME inset change, only while reading away from the bottom. Content
/// growth, rotation, overscroll and user-driven scrolling keep the normal
/// physics.
class ImeAnchorScrollPhysics extends ScrollPhysics {
  const ImeAnchorScrollPhysics({required this.tracker, super.parent});

  final ImeAnchorTracker tracker;

  @override
  ImeAnchorScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      ImeAnchorScrollPhysics(tracker: tracker, parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final base = super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
    final adjusted = tracker.compensate(
      oldPixels: oldPosition.pixels,
      newPixels: newPosition.pixels,
      oldViewportDimension: oldPosition.viewportDimension,
      newViewportDimension: newPosition.viewportDimension,
      oldMinScrollExtent: oldPosition.minScrollExtent,
      oldMaxScrollExtent: oldPosition.maxScrollExtent,
      newMinScrollExtent: newPosition.minScrollExtent,
      newMaxScrollExtent: newPosition.maxScrollExtent,
      isScrolling: isScrolling,
      velocity: velocity,
    );
    if (adjusted == null) return base;
    tracker.recordCompensation(adjusted - base);
    return adjusted;
  }
}

/// A controller whose position also compensates across the position
/// replacement Flutter performs when inherited dependencies change (for
/// example when the shell toggles its keyboard-open scope).
class ImeAnchorScrollController extends ScrollController {
  ImeAnchorScrollController({
    required this.tracker,
    super.keepScrollOffset,
    super.debugLabel,
  });

  final ImeAnchorTracker tracker;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _ImeAnchorScrollPosition(
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    oldPosition: oldPosition,
    debugLabel: debugLabel,
    tracker: tracker,
  );
}

class _ImeAnchorScrollPosition extends ScrollPositionWithSingleContext {
  _ImeAnchorScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
    required this.tracker,
  });

  final ImeAnchorTracker tracker;
  double? _priorViewportDimension;

  @override
  bool applyViewportDimension(double viewportDimension) {
    _priorViewportDimension = hasViewportDimension
        ? this.viewportDimension
        : null;
    return super.applyViewportDimension(viewportDimension);
  }

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final priorViewport = _priorViewportDimension;
    _priorViewportDimension = null;
    if (haveDimensions) {
      return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
    }
    // A replaced position starts without dimensions, so the superclass
    // skips the physics adjustment on this first layout. Apply the same
    // keyboard compensation to the absorbed metrics and report that the
    // viewport must lay out again with the corrected offset.
    final oldPixels = hasPixels ? pixels : 0.0;
    double? adjusted;
    if (priorViewport != null &&
        hasPixels &&
        hasContentDimensions &&
        hasViewportDimension) {
      adjusted = tracker.compensate(
        oldPixels: oldPixels,
        newPixels: oldPixels,
        oldViewportDimension: priorViewport,
        newViewportDimension: viewportDimension,
        oldMinScrollExtent: this.minScrollExtent,
        oldMaxScrollExtent: this.maxScrollExtent,
        newMinScrollExtent: minScrollExtent,
        newMaxScrollExtent: maxScrollExtent,
        isScrolling: isScrollingNotifier.value,
        velocity: 0,
      );
    } else {
      // Still observe the inset so the next layout's baseline is current.
      tracker.observeLayout();
    }
    final accepted = super.applyContentDimensions(
      minScrollExtent,
      maxScrollExtent,
    );
    if (adjusted == null || adjusted == pixels) return accepted;
    final delta = adjusted - oldPixels;
    if (delta != 0) {
      tracker.recordCompensation(delta);
      correctPixels(adjusted);
      return false;
    }
    return accepted;
  }
}

/// The work timeline: a reversed list (newest at the bottom). It follows new
/// output only while the view is at the bottom; otherwise it keeps what the
/// reader sees and offers "New content ↓" (or "A question waits for you ↓").
class WorkTimeline extends StatefulWidget {
  const WorkTimeline({
    super.key,
    required this.messages,
    this.footer = const [],
    this.questionWaiting = false,
    this.messageBuilder,
  });

  final List<Message> messages;

  /// Widgets below the last message (question cards), newest last.
  final List<Widget> footer;
  final bool questionWaiting;
  final MessageBuilder? messageBuilder;

  @override
  State<WorkTimeline> createState() => _WorkTimelineState();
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

class _WorkTimelineState extends State<WorkTimeline> {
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

  @override
  void initState() {
    super.initState();
    _imeAnchor = ImeAnchorTracker(context, onAdjusted: _onImeAdjusted);
    _controller = ImeAnchorScrollController(tracker: _imeAnchor);
    _imePhysics = ImeAnchorScrollPhysics(tracker: _imeAnchor);
    _controller.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motionMoves = PircMotionPolicy.of(context).moves;
    _imeAnchor.initialize();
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

  Widget _messageRow(Message message) => _TimelineRow(
    key: ValueKey<String>('work-message-${message.id}'),
    message: message,
    messageBuilder: widget.messageBuilder,
  );

  Widget _footerRow(int index, Widget child) => Padding(
    key: ValueKey<String>('work-footer-$index'),
    padding: const EdgeInsets.only(bottom: PircSpacing.stackLg),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    _syncMessageIndex();
    final messages = widget.messages;
    final footer = widget.footer;
    final total = messages.length + footer.length;
    final showJump = !_atBottom && (_unseen || widget.questionWaiting);
    return Stack(
      children: [
        ListView.builder(
          controller: _controller,
          physics: _imePhysics,
          reverse: true,
          padding: const EdgeInsets.fromLTRB(
            PircSpacing.gutterPhone,
            PircSpacing.stackLg,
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
                  widget.questionWaiting ? l10n.questionWaits : l10n.newContent,
                ),
              ),
            ),
          ),
      ],
    );
  }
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
                    NativeMarkdown(
                      source: message.content,
                      lineHeight: 24 / 16,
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
          NativeMarkdown(source: message.content, streaming: message.isPartial),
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
                    Text(l10n.toolSteps(tools.length), style: text.bodyMedium),
                    if (running) ...[
                      const SizedBox(width: PircSpacing.stackSm),
                      const StateDot(DotState.running),
                      const SizedBox(width: 4),
                      Text(l10n.stateRunning, style: text.bodySmall),
                    ],
                    if (failed > 0) ...[
                      const SizedBox(width: PircSpacing.stackSm),
                      Icon(
                        LucideIcons.x,
                        size: 14,
                        color: colors['status.danger'],
                      ),
                      Text(
                        l10n.toolFailures(failed),
                        style: text.bodySmall?.copyWith(
                          color: colors['status.danger'],
                        ),
                      ),
                    ],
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
