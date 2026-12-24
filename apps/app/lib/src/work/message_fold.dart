import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../message_search.dart';
import '../message_share.dart';
import '../reading_account.dart';
import '../scripts_note.dart';

/// Manual expand / collapse choices by stable message key. Choices survive
/// row recycling, reloads, rotation and column changes; switching the account
/// clears them because the key starts with the account and session identity.
@immutable
class MessageFoldState {
  const MessageFoldState(this.choices);
  final Map<String, bool> choices;

  bool? choiceOf(String key) => choices[key];
}

final messageFoldProvider =
    NotifierProvider<MessageFoldNotifier, MessageFoldState>(
      MessageFoldNotifier.new,
    );

class MessageFoldNotifier extends Notifier<MessageFoldState> {
  @override
  MessageFoldState build() {
    ref.watch(readingAccountProvider);
    return const MessageFoldState({});
  }

  void setChoice(String key, bool expanded) {
    if (state.choices[key] == expanded) return;
    state = MessageFoldState({...state.choices, key: expanded});
  }
}

/// Reading state for the work timeline: the stable viewport height for the
/// long-message budget, the manual choice of one message, and the anchored
/// toggle callbacks. Each row depends on its own message aspect so changing
/// one message does not rebuild the other rows.
class WorkMessageFoldScope extends InheritedModel<String> {
  const WorkMessageFoldScope({
    super.key,
    required this.scopeKey,
    required this.choices,
    required this.stableViewportHeight,
    required this.onToggle,
    required this.onShare,
    required this.onMessageSized,
    required super.child,
  });

  final String scopeKey;
  final Map<String, bool> choices;
  final double stableViewportHeight;
  final void Function(String messageId, bool expanded) onToggle;
  final Future<void> Function(BuildContext context, String text)? onShare;
  final void Function(String messageId) onMessageSized;

  String _keyOf(String messageId) => '$scopeKey:$messageId';

  bool? choiceOf(String messageId) => choices[_keyOf(messageId)];

  static WorkMessageFoldScope? maybeOf(
    BuildContext context,
    String messageId,
  ) => InheritedModel.inheritFrom<WorkMessageFoldScope>(
    context,
    aspect: messageId,
  );

  @override
  bool isSupportedAspect(Object aspect) => aspect is String;

  @override
  bool updateShouldNotify(WorkMessageFoldScope oldWidget) =>
      oldWidget.scopeKey != scopeKey ||
      oldWidget.stableViewportHeight != stableViewportHeight ||
      oldWidget.choices != choices;

  @override
  bool updateShouldNotifyDependent(
    WorkMessageFoldScope oldWidget,
    Set<String> dependencies,
  ) {
    if (oldWidget.scopeKey != scopeKey ||
        oldWidget.stableViewportHeight != stableViewportHeight) {
      return true;
    }
    for (final messageId in dependencies) {
      if (oldWidget.choiceOf(messageId) != choiceOf(messageId)) return true;
    }
    return false;
  }
}

/// The body of one work message with the long-message fold. It uses the
/// document block renderer for collapsed previews, keeps tools, errors and
/// other message parts outside this widget, and keeps whole-message copy and
/// share bound to the complete original source.
class FoldableMessageBody extends StatefulWidget {
  const FoldableMessageBody({
    super.key,
    required this.messageId,
    required this.source,
    this.streaming = false,
    this.fontSize,
    this.lineHeight,
    this.compact = false,
    this.textColor,
    this.alignment = WrapAlignment.start,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final String messageId;
  final String source;
  final bool streaming;
  final double? fontSize;
  final double? lineHeight;
  final bool compact;
  final Color? textColor;
  final WrapAlignment alignment;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  State<FoldableMessageBody> createState() => _FoldableMessageBodyState();
}

class _FoldableMessageBodyState extends State<FoldableMessageBody> {
  final _selectionKey = GlobalKey<SelectionAreaState>();
  final _bodyKey = GlobalKey(debugLabel: 'foldable-message-body');

  /// Keeps NativeMarkdown from adding its own gesture-owning SelectionArea
  /// while the message menu owns long press and right click. Selection mode
  /// replaces this with the real SelectionArea.
  final _idleSelection = StaticSelectionContainerDelegate();

  bool _overflow = false;
  bool _localExpanded = false;
  bool? _lastExpanded;
  bool _crossScreenFold = false;
  int _fadeRevision = 0;
  bool _selecting = false;
  bool _selectionMade = false;

  /// Kept: rows rebuild often and the answer needs a parse.
  late bool _holdsScripts = NativeMarkdown.holdsScripts(widget.source);

  @override
  void didUpdateWidget(FoldableMessageBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _holdsScripts = NativeMarkdown.holdsScripts(widget.source);
    }
  }

  @override
  void dispose() {
    _idleSelection.dispose();
    super.dispose();
  }

  void _onPreviewOverflow(bool value) {
    if (!mounted) return;
    if (_overflow != value) setState(() => _overflow = value);
  }

  void _onFullHeight(double height, double budget) {
    if (!mounted) return;
    final over = height > budget + 0.05;
    if (_overflow != over) setState(() => _overflow = over);
  }

  void _clearSelection() {
    _selectionKey.currentState?.selectableRegion.clearSelection();
  }

  void _enterSelectText() {
    setState(() {
      _selecting = true;
      _selectionMade = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_selecting) return;
      final region = _selectionKey.currentState?.selectableRegion;
      if (region == null) return;
      region.selectAll();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_selecting) return;
        _selectionKey.currentState?.selectableRegion.selectAll(
          SelectionChangedCause.toolbar,
        );
      });
    });
  }

  void _onSelectionChanged(SelectedContent? content) {
    final selected = content != null && content.plainText.trim().isNotEmpty;
    if (selected) _selectionMade = true;
    if (!selected && _selecting && _selectionMade) {
      _selectionMade = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_selecting) return;
        setState(() {
          _selecting = false;
          _selectionMade = false;
        });
      });
    }
  }

  List<({String source, Rect? rect})> _renderedCodeBlocks() {
    final root = _bodyKey.currentContext;
    if (root == null) return const [];
    final blocks = <({String source, Rect? rect})>[];
    void visit(Element element) {
      final child = element.widget;
      if (child is NativeCodeBlock) {
        final box = element.findRenderObject();
        final rect = box is RenderBox && box.hasSize
            ? box.localToGlobal(Offset.zero) & box.size
            : null;
        blocks.add((source: child.source, rect: rect));
        // Code blocks do not contain other code blocks; do not walk their
        // selectable/highlighted text descendants.
        return;
      }
      element.visitChildren(visit);
    }

    root.visitChildElements(visit);
    return blocks;
  }

  List<PircMessageCodeAction> _codeActions(Offset? globalPosition) {
    final blocks = _renderedCodeBlocks();
    if (blocks.isEmpty) return const [];
    final l10n = AppLocalizations.of(context);
    if (globalPosition != null) {
      for (final block in blocks) {
        if (block.rect?.contains(globalPosition) ?? false) {
          final source = block.source;
          return [
            PircMessageCodeAction(
              label: l10n.copyCode,
              onSelected: () => copyMessage(context, source),
            ),
          ];
        }
      }
    }
    if (blocks.length == 1) {
      final source = blocks.single.source;
      return [
        PircMessageCodeAction(
          label: l10n.copyCode,
          onSelected: () => copyMessage(context, source),
        ),
      ];
    }
    return [
      for (var i = 0; i < blocks.length; i++)
        PircMessageCodeAction(
          label: '${l10n.copyCode} ${i + 1}',
          onSelected: () => copyMessage(context, blocks[i].source),
        ),
    ];
  }

  double _budget(BuildContext context, WorkMessageFoldScope? scope) {
    final lineHeight = NativeMarkdown.lineHeightFor(
      context,
      fontSize: widget.fontSize ?? PircType.row.size,
      lineHeight: widget.lineHeight,
      compact: widget.compact,
    );
    final stable =
        scope?.stableViewportHeight ?? MediaQuery.sizeOf(context).height;
    var lines = (stable * .5 / lineHeight).floor();
    lines = lines.clamp(3, 12);
    return lines * lineHeight;
  }

  void _toggle(bool expanded) {
    if (!expanded) {
      _clearSelection();
      if (_selecting) {
        setState(() {
          _selecting = false;
          _selectionMade = false;
        });
      }
    }
    final scope = WorkMessageFoldScope.maybeOf(context, widget.messageId);
    if (scope != null) {
      scope.onToggle(widget.messageId, expanded);
    } else {
      setState(() => _localExpanded = expanded);
    }
  }

  double _estimatedFullHeight(BuildContext context) {
    final lineHeight = NativeMarkdown.lineHeightFor(
      context,
      fontSize: widget.fontSize ?? PircType.row.size,
      lineHeight: widget.lineHeight,
      compact: widget.compact,
    );
    final text = widget.source;
    final hardLines = text.split(RegExp(r'\r\n|\r|\n|\u2028|\u2029')).length;
    final wrappedLines = (text.length / 44).ceil();
    return math.max(hardLines, wrappedLines) * lineHeight;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = WorkMessageFoldScope.maybeOf(context, widget.messageId);
    final manual = scope?.choiceOf(widget.messageId);
    final expanded =
        (manual ?? _localExpanded) ||
        MessageSearchScope.shouldExpand(context, widget.messageId);
    final budget = _budget(context, scope);
    final policy = PircMotionPolicy.of(context);
    final stable =
        scope?.stableViewportHeight ?? MediaQuery.sizeOf(context).height;
    bool expandedChanged = false;
    if (_lastExpanded == null) {
      _lastExpanded = expanded;
    } else if (_lastExpanded != expanded) {
      _lastExpanded = expanded;
      expandedChanged = true;
      final estimated = _estimatedFullHeight(context);
      _crossScreenFold = (estimated - budget).abs() > stable;
    }
    final useFade = policy.isReduced || (policy.isFull && _crossScreenFold);
    if (expandedChanged && useFade) _fadeRevision++;
    final Widget body = expanded
        ? _HeightReporter(
            onHeight: (height) => _onFullHeight(height, budget),
            child: NativeMarkdown(
              source: widget.source,
              streaming: widget.streaming,
              fontSize: widget.fontSize ?? PircType.row.size,
              lineHeight: widget.lineHeight,
              textColor: widget.textColor,
              compact: widget.compact,
              alignment: widget.alignment,
            ),
          )
        : NativeMarkdown(
            source: widget.source,
            streaming: widget.streaming,
            fontSize: widget.fontSize ?? PircType.row.size,
            lineHeight: widget.lineHeight,
            textColor: widget.textColor,
            compact: widget.compact,
            alignment: widget.alignment,
            previewMaxHeight: budget,
            onPreviewOverflowChanged: _onPreviewOverflow,
          );
    final onShare = scope?.onShare;
    final keyedBody = KeyedSubtree(key: _bodyKey, child: body);
    final Widget selectable;
    if (_selecting) {
      selectable = SelectionArea(
        key: _selectionKey,
        onSelectionChanged: _onSelectionChanged,
        contextMenuBuilder: (menuContext, state) => pircMessageSelectionMenu(
          menuContext,
          state,
          onCopyWhole: () => copyMessage(context, widget.source),
          copyWholeLabel: l10n.copyWholeMessage,
          shareLabel: l10n.share,
          onShareWhole: onShare == null
              ? null
              : () => onShare(context, widget.source),
        ),
        child: keyedBody,
      );
    } else {
      selectable = PircMessageActions(
        onCopyWhole: () => copyMessage(context, widget.source),
        copyWholeLabel: l10n.copyWholeMessage,
        onSelectText: _enterSelectText,
        selectTextLabel: l10n.selectText,
        shareLabel: l10n.share,
        onShareWhole: onShare == null
            ? null
            : () => onShare(context, widget.source),
        codeActionsBuilder: _codeActions,
        child: SelectionContainer(delegate: _idleSelection, child: keyedBody),
      );
    }
    final footer = _overflow
        ? Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 2,
              runSpacing: 2,
              children: [
                () {
                  final label = expanded
                      ? l10n.collapseMessage
                      : l10n.showFullMessage;
                  void toggle() => _toggle(!expanded);
                  return Semantics(
                    container: true,
                    button: true,
                    expanded: expanded,
                    label: label,
                    onTap: toggle,
                    excludeSemantics: true,
                    child: TextButton.icon(
                      key: ValueKey('message-fold-${widget.messageId}'),
                      onPressed: toggle,
                      icon: Icon(
                        expanded
                            ? LucideIcons.chevronUp
                            : LucideIcons.chevronDown,
                        size: 16,
                      ),
                      label: Text(label),
                    ),
                  );
                }(),
                IconButton(
                  key: ValueKey('copy-whole-${widget.messageId}'),
                  tooltip: l10n.copyWholeMessage,
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  icon: const Icon(LucideIcons.copy),
                  onPressed: () => copyMessage(context, widget.source),
                ),
                if (onShare != null)
                  IconButton(
                    key: ValueKey('share-whole-${widget.messageId}'),
                    tooltip: l10n.share,
                    iconSize: 16,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    icon: const Icon(LucideIcons.share2),
                    onPressed: () => onShare(context, widget.source),
                  ),
              ],
            ),
          )
        : null;
    Widget content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: widget.crossAxisAlignment,
      children: [
        // Above the body, so a folded message keeps it in view.
        if (_holdsScripts) const ScriptsNote(),
        selectable,
        ?footer,
      ],
    );
    if (_overflow && policy.isFull && !_crossScreenFold) {
      content = AnimatedSize(
        alignment: Alignment.topLeft,
        duration: PircMotion.standard,
        curve: PircMotion.ease,
        child: content,
      );
    }
    return _SizeReporter(
      onSizeChanged: (_) => scope?.onMessageSized(widget.messageId),
      child: _FadeOnChange(
        trigger: _fadeRevision,
        duration: useFade ? policy.fadeDuration : Duration.zero,
        curve: policy.fadeCurve,
        child: content,
      ),
    );
  }
}

class _FadeOnChange extends StatefulWidget {
  const _FadeOnChange({
    required this.trigger,
    required this.duration,
    required this.curve,
    required this.child,
  });

  final int trigger;
  final Duration duration;
  final Curve curve;
  final Widget child;

  @override
  State<_FadeOnChange> createState() => _FadeOnChangeState();
}

class _FadeOnChangeState extends State<_FadeOnChange>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1,
    duration: widget.duration,
  );

  @override
  void didUpdateWidget(_FadeOnChange oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.duration != oldWidget.duration) {
      _controller.duration = widget.duration;
    }
    if (widget.trigger != oldWidget.trigger) {
      if (widget.duration == Duration.zero) {
        _controller.value = 1;
      } else {
        _controller.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    child: widget.child,
    builder: (context, child) => Opacity(
      opacity: widget.curve.transform(_controller.value).clamp(0.0, 1.0),
      child: child,
    ),
  );
}

class _SizeReporter extends SingleChildRenderObjectWidget {
  const _SizeReporter({required this.onSizeChanged, required super.child});
  final ValueChanged<Size> onSizeChanged;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSizeReporter(onSizeChanged);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSizeReporter renderObject,
  ) {
    renderObject.onSizeChanged = onSizeChanged;
  }
}

class _RenderSizeReporter extends RenderProxyBox {
  _RenderSizeReporter(this.onSizeChanged);
  ValueChanged<Size> onSizeChanged;
  Size? _last;
  bool _scheduled = false;

  @override
  void performLayout() {
    super.performLayout();
    final size = this.size;
    if (_last == size) return;
    _last = size;
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (attached) onSizeChanged(size);
    });
  }
}

/// Reports a child's laid-out height after layout when it changes, without
/// painting or taking part in hit testing itself.
class _HeightReporter extends SingleChildRenderObjectWidget {
  const _HeightReporter({required this.onHeight, required super.child});
  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHeightReporter(onHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHeightReporter renderObject,
  ) {
    renderObject.onHeight = onHeight;
  }
}

class _RenderHeightReporter extends RenderProxyBox {
  _RenderHeightReporter(this.onHeight);
  ValueChanged<double> onHeight;
  double? _last;
  bool _scheduled = false;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (_last != null && (height - _last!).abs() < 0.25) return;
    _last = height;
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (attached) onHeight(height);
    });
  }
}
