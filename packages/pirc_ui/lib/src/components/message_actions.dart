part of 'bubble.dart';

/// One code-block action offered by [PircMessageActions].
///
/// The app supplies the localized label and copies the block's original
/// source; the shared menu only presents the row and routes the selection.
@immutable
class PircMessageCodeAction {
  const PircMessageCodeAction({
    required this.label,
    required this.onSelected,
    this.icon = LucideIcons.code,
  });

  final String label;
  final VoidCallback onSelected;
  final IconData icon;
}

/// Builds the pirc-styled selection toolbar for a message body.
///
/// The platform still supplies the selection items (cut/copy/paste/select
/// all/look up/search/share) and their actions. Whole-message copy and share
/// are added next to the platform copy item, so a partial selection copies
/// only the selected range while the message actions always use the complete
/// original source. All callers share this builder so no default framework
/// toolbar skin appears.
Widget pircMessageSelectionMenu(
  BuildContext context,
  SelectableRegionState state, {
  VoidCallback? onCopyWhole,
  String? copyWholeLabel,
  String? shareLabel,
  VoidCallback? onShareWhole,
}) {
  final items = [...state.contextMenuButtonItems];
  final shareText = shareLabel;
  final onShare = onShareWhole;
  final hasShare =
      onShare != null && (shareText == null || shareText.isNotEmpty);
  if (hasShare) {
    items.removeWhere((item) => item.type == ContextMenuButtonType.share);
  }
  final custom = <ContextMenuButtonItem>[];
  if (onCopyWhole != null) {
    custom.add(
      ContextMenuButtonItem(
        label:
            copyWholeLabel ?? MaterialLocalizations.of(context).copyButtonLabel,
        onPressed: () {
          state.hideToolbar();
          state.clearSelection();
          onCopyWhole();
        },
      ),
    );
  }
  if (hasShare) {
    custom.add(
      ContextMenuButtonItem(
        label: shareText ?? MaterialLocalizations.of(context).shareButtonLabel,
        onPressed: () {
          state.hideToolbar();
          state.clearSelection();
          onShare();
        },
      ),
    );
  }
  if (custom.isNotEmpty) {
    var at = items.indexWhere(
      (item) => item.type == ContextMenuButtonType.copy,
    );
    if (at < 0) {
      at = items.indexWhere(
        (item) => item.type == ContextMenuButtonType.selectAll,
      );
    }
    if (at < 0) {
      items.addAll(custom);
    } else {
      items.insertAll(at + 1, custom);
    }
  }
  return PircTextSelectionToolbar(
    anchors: state.contextMenuAnchors,
    buttonItems: items,
    onDismiss: () => state.hideToolbar(),
  );
}

/// The scrim behind a message action menu: the shared scrim token at a
/// restrained strength, so the bubble stays visible while the menu is open.
const double _messageMenuScrimOpacity = 0.35;

const _messageSelectionHighlightKey = ValueKey<String>(
  'pirc-message-selection-highlight',
);
const _messageFocusRingKey = ValueKey<String>('pirc-message-focus-ring');

enum _MessageMenuTrigger { longPress, secondaryTap, keyboardMenu }

class _MessageMenuCommand {
  const _MessageMenuCommand({
    required this.label,
    required this.icon,
    required this.onSelected,
    this.selectText = false,
    this.dividerBefore = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onSelected;
  final bool selectText;
  final bool dividerBefore;
}

class _ShowMessageMenuIntent extends Intent {
  const _ShowMessageMenuIntent();
}

class _PircMessageHighlightScope extends InheritedWidget {
  const _PircMessageHighlightScope({
    required this.selection,
    required this.focusHighlight,
    required super.child,
  });

  final Animation<double> selection;
  final bool focusHighlight;

  static _PircMessageHighlightScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PircMessageHighlightScope>();

  @override
  bool updateShouldNotify(_PircMessageHighlightScope oldWidget) =>
      selection != oldWidget.selection ||
      focusHighlight != oldWidget.focusHighlight;
}

class _MessageHighlightLayer extends StatelessWidget {
  const _MessageHighlightLayer({
    required this.selected,
    required this.focusHighlight,
    required this.borderRadius,
    required this.child,
  });

  final double selected;
  final bool focusHighlight;
  final BorderRadius borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    Widget decorated = child;
    if (selected > 0) {
      final fill = colors['fill.active'];
      decorated = DecoratedBox(
        key: _messageSelectionHighlightKey,
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          color: fill.withValues(alpha: fill.a * selected),
          borderRadius: borderRadius,
        ),
        child: decorated,
      );
    }
    if (focusHighlight) {
      final accent = colors['accent.default'];
      decorated = DecoratedBox(
        key: _messageFocusRingKey,
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          border: Border.all(color: accent, width: PircSize.strokeFocus),
        ),
        child: decorated,
      );
    }
    return decorated;
  }
}

/// Paints the shared message selection tint and keyboard focus ring around a
/// descendant such as a Chat bubble, following its own border radius.
class _PircMessageHighlight extends StatefulWidget {
  const _PircMessageHighlight({
    required this.borderRadius,
    required this.child,
  });

  final BorderRadius borderRadius;
  final Widget child;

  @override
  State<_PircMessageHighlight> createState() => _PircMessageHighlightState();
}

class _PircMessageHighlightState extends State<_PircMessageHighlight> {
  /// Keeps what is marked while the marks come and go.
  final _childKey = GlobalKey(debugLabel: 'message-highlight-child');

  @override
  Widget build(BuildContext context) {
    final scope = _PircMessageHighlightScope.maybeOf(context);
    final child = KeyedSubtree(key: _childKey, child: widget.child);
    if (scope == null) return child;
    return AnimatedBuilder(
      animation: scope.selection,
      child: child,
      builder: (context, child) => _MessageHighlightLayer(
        selected: scope.selection.value.clamp(0.0, 1.0),
        focusHighlight: scope.focusHighlight,
        borderRadius: widget.borderRadius,
        child: child!,
      ),
    );
  }
}

/// Wraps a message bubble or document body with the shared message actions.
///
/// A long press, secondary click (right-click) or the keyboard menu key
/// (`Shift+F10` / ContextMenu) opens the pirc message menu near [child]. The
/// message itself never moves or scales. A touch long press marks the selected
/// message with a restrained token tint and scrim; the accent focus ring is
/// reserved for keyboard focus. A desktop right-click opens the anchored menu
/// with a simpler fade and no scrim. A Chat message paints the tint and
/// keyboard ring on its bubble shape through [highlightDescendant] instead of
/// wrapping the whole row. The menu enters from the message anchor and fades
/// out on exit, with
/// reduced motion keeping a linear fade and motion off jumping straight to the
/// end state. Closing by tapping outside, Escape or Back restores focus. On a
/// narrow window with too little room around the anchor the menu uses
/// [PircSelectSheet]; on desktop and wider layouts it uses the anchored pirc
/// menu. The default framework selection toolbar is never shown.
///
/// The wrapper only takes long-press, secondary-click and keyboard-menu
/// gestures. Taps, links, drags, horizontal scrolling and the parent's swipe
/// back keep their own gestures. [onSelectText] should switch the body to
/// native selection and focus it; the wrapper then stops intercepting
/// gestures while selection is active.
class PircMessageActions extends StatefulWidget {
  const PircMessageActions({
    super.key,
    required this.child,
    this.onCopyWhole,
    this.copyWholeLabel,
    this.onSelectText,
    this.selectTextLabel,
    this.onShareWhole,
    this.shareLabel,
    this.codeActions = const [],
    this.codeActionsBuilder,
    this.menuLabel,
    this.barrierLabel,
    this.enabled = true,
    this.liftOnOpen = true,
    this.highlightDescendant = false,
    this.borderRadius,
    this.onMenuOpenChanged,
    this.focusNode,
    this.autofocus = false,
  });

  final Widget child;

  /// Copies the complete original message, independent of any collapse.
  final VoidCallback? onCopyWhole;

  /// Localized "Copy whole message" label; falls back to the platform copy
  /// label when null.
  final String? copyWholeLabel;

  /// Switches the body to native text selection.
  final VoidCallback? onSelectText;

  /// Localized "Select text" label; defaults to "Select text".
  final String? selectTextLabel;

  /// Shares the complete original message; omit to hide the share action.
  final VoidCallback? onShareWhole;

  /// Localized share label. Null uses the platform share label; an empty
  /// string hides share even when [onShareWhole] is set.
  final String? shareLabel;

  /// Static code-block copy actions (for a body with known code blocks).
  final List<PircMessageCodeAction> codeActions;

  /// Builds code-block actions at open time from the press position, so a
  /// document can offer copy for the code block under the press.
  final List<PircMessageCodeAction> Function(Offset? globalPosition)?
  codeActionsBuilder;

  /// Screen-reader name for the menu; optional.
  final String? menuLabel;

  /// Barrier/sheet dismissal label; null derives the localized
  /// [MaterialLocalizations.modalBarrierDismissLabel].
  final String? barrierLabel;

  final bool enabled;

  /// Whether a touch long press marks the selected message with the
  /// restrained selection tint while the menu is open. The message itself
  /// never translates or scales.
  final bool liftOnOpen;

  /// Whether the selected tint and keyboard focus ring are painted by a
  /// descendant [_PircMessageHighlight] instead of around [child]. A Chat
  /// message uses this to tint only the bubble and keep the whole row's
  /// gestures and anchor.
  final bool highlightDescendant;

  /// The shape of [child] for the tint and the ring around it.
  final BorderRadius? borderRadius;

  /// Reports menu visibility so a revealing body can pause its playback.
  final ValueChanged<bool>? onMenuOpenChanged;

  final FocusNode? focusNode;
  final bool autofocus;

  @override
  State<PircMessageActions> createState() => _PircMessageActionsState();
}

class _PircMessageActionsState extends State<PircMessageActions>
    with SingleTickerProviderStateMixin {
  final _targetKey = GlobalKey(debugLabel: 'pirc-message-actions');
  late final AnimationController _selectionController = AnimationController(
    vsync: this,
    duration: PircMotion.fast,
    animationBehavior: AnimationBehavior.preserve,
  );
  FocusNode? _internalFocus;
  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  bool _hasMotion = false;
  bool _menuOpen = false;
  bool _touchSelected = false;
  bool _opening = false;
  bool _focusHighlight = false;
  Offset? _secondaryPosition;

  FocusNode get _focusNode =>
      widget.focusNode ??
      (_internalFocus ??= FocusNode(debugLabel: 'pirc-message-actions'));

  bool get _selectionActive => _menuOpen && _touchSelected && widget.liftOnOpen;

  @override
  void initState() {
    super.initState();
    HardwareTyping.instance;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    final previous = _policy.level;
    _policy = policy;
    if (!_hasMotion) {
      _hasMotion = true;
      _selectionController.value = _selectionActive ? 1 : 0;
      return;
    }
    if (previous == policy.level) return;
    final target = _selectionActive ? 1.0 : 0.0;
    if (policy.isOff) {
      _selectionController.stop();
      _selectionController.value = target;
    } else if (_selectionController.isAnimating) {
      _selectionController.animateTo(
        target,
        duration: policy.fadeDuration,
        curve: policy.fadeCurve,
      );
    }
  }

  @override
  void didUpdateWidget(covariant PircMessageActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.liftOnOpen != widget.liftOnOpen && _menuOpen) {
      _animateSelection();
    }
  }

  void _animateSelection() {
    if (!mounted) return;
    final policy = _policy;
    final target = _selectionActive ? 1.0 : 0.0;
    _selectionController.stop();
    if (policy.isOff) {
      _selectionController.value = target;
      return;
    }
    _selectionController.animateTo(
      target,
      duration: policy.fadeDuration,
      curve: policy.fadeCurve,
    );
  }

  @override
  void dispose() {
    _selectionController.dispose();
    _internalFocus?.dispose();
    super.dispose();
  }

  Rect _globalRect() {
    final box = _targetKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      return box.localToGlobal(Offset.zero) & box.size;
    }
    return Rect.zero;
  }

  Rect _visibleViewport(BuildContext context) {
    final size = MediaQuery.maybeSizeOf(context);
    if (size == null) return _globalRect();
    final padding = MediaQuery.maybePaddingOf(context) ?? EdgeInsets.zero;
    final insets = MediaQuery.maybeViewInsetsOf(context) ?? EdgeInsets.zero;
    return Rect.fromLTRB(
      padding.left,
      padding.top,
      size.width - padding.right,
      size.height - math.max(padding.bottom, insets.bottom),
    );
  }

  Rect _anchorRectFor(BuildContext context, Offset? pointerPosition) {
    final rect = _globalRect();
    final viewport = _visibleViewport(context);
    final fullyVisible =
        rect.isFinite &&
        rect.left >= viewport.left - 0.5 &&
        rect.right <= viewport.right + 0.5 &&
        rect.top >= viewport.top - 0.5 &&
        rect.bottom <= viewport.bottom + 0.5;
    final tall = rect.isFinite && rect.height > viewport.height * 0.5;
    if (pointerPosition != null) {
      if (!fullyVisible || tall) {
        // A long or partly offscreen document has no useful single rectangle:
        // anchor the menu at the pointer that opened it.
        return Rect.fromLTWH(pointerPosition.dx, pointerPosition.dy, 0, 0);
      }
      final visible = rect.intersect(viewport);
      return visible.isEmpty ? rect : visible;
    }
    // A normal bubble keeps its rectangle as the keyboard anchor. A long or
    // partly offscreen body has no usable edges, so anchor at its visible
    // start instead of a 2,000 px rectangle that leaves no room.
    if (!fullyVisible || tall) {
      final visible = rect.isFinite ? rect.intersect(viewport) : rect;
      if (visible.isFinite && !visible.isEmpty) {
        return Rect.fromLTWH(visible.left, visible.top, 0, 0);
      }
    }
    if (rect.isFinite) {
      final visible = rect.intersect(viewport);
      if (!visible.isEmpty) return visible;
    }
    return rect;
  }

  List<_MessageMenuCommand> _buildCommands(
    BuildContext context,
    Offset? globalPosition,
  ) {
    final l10n = MaterialLocalizations.of(context);
    final commands = <_MessageMenuCommand>[];
    final onCopyWhole = widget.onCopyWhole;
    if (onCopyWhole != null) {
      commands.add(
        _MessageMenuCommand(
          label: widget.copyWholeLabel ?? l10n.copyButtonLabel,
          icon: LucideIcons.copy,
          onSelected: onCopyWhole,
        ),
      );
    }
    final onSelectText = widget.onSelectText;
    if (onSelectText != null) {
      commands.add(
        _MessageMenuCommand(
          label: widget.selectTextLabel ?? 'Select text',
          icon: LucideIcons.textSelect,
          onSelected: onSelectText,
          selectText: true,
        ),
      );
    }
    final codeActions = <PircMessageCodeAction>[
      ...widget.codeActions,
      ...?widget.codeActionsBuilder?.call(globalPosition),
    ];
    for (final action in codeActions) {
      commands.add(
        _MessageMenuCommand(
          label: action.label,
          icon: action.icon,
          onSelected: action.onSelected,
        ),
      );
    }
    final onShareWhole = widget.onShareWhole;
    final shareLabel = widget.shareLabel;
    if (onShareWhole != null && (shareLabel == null || shareLabel.isNotEmpty)) {
      commands.add(
        _MessageMenuCommand(
          label: shareLabel ?? l10n.shareButtonLabel,
          icon: LucideIcons.share2,
          onSelected: onShareWhole,
          dividerBefore: commands.isNotEmpty,
        ),
      );
    }
    return commands;
  }

  bool _useSheet(BuildContext context, Rect anchor, int count) {
    final size = MediaQuery.sizeOf(context);
    if (size.width >= PircBreakpoints.portrait) return false;
    final padding = MediaQuery.paddingOf(context);
    final insets = MediaQuery.viewInsetsOf(context);
    final needed =
        count * PircSize.touchTargetPreferred + PircSpacing.stackMd * 2;
    const gap = PircSpacing.stackMd;
    final above = anchor.top - padding.top - gap;
    final below =
        size.height - padding.bottom - insets.bottom - anchor.bottom - gap;
    final hasHorizontal = size.width - padding.horizontal >= 200;
    return !hasHorizontal || math.max(above, below) < needed;
  }

  Color _restrainedScrim(PircColorTokens colors) {
    final token = colors['scrim'];
    return token.withValues(alpha: token.a * _messageMenuScrimOpacity);
  }

  Future<PircSelectResult<int>> _showMenu(
    BuildContext context, {
    required Rect anchorRect,
    required List<_MessageMenuCommand> commands,
    required _MessageMenuTrigger trigger,
  }) {
    final options = <PircSelectOption<int>>[
      for (var i = 0; i < commands.length; i++)
        PircSelectOption<int>(
          value: i,
          label: commands[i].label,
          icon: commands[i].icon,
          dividerBefore: commands[i].dividerBefore,
        ),
    ];
    final colors = PircColorTokens.of(context);
    final touch = trigger == _MessageMenuTrigger.longPress;
    final scrim = touch ? _restrainedScrim(colors) : Colors.transparent;
    final l10n = MaterialLocalizations.of(context);
    final barrierLabel = widget.barrierLabel ?? l10n.modalBarrierDismissLabel;
    if (_useSheet(context, anchorRect, commands.length)) {
      return showPircSelectSheet<int>(
        context,
        options: options,
        value: null,
        closeLabel: l10n.closeButtonTooltip,
        barrierLabel: barrierLabel,
        semanticLabel: widget.menuLabel,
        scrimColor: scrim,
        fadeExit: true,
      );
    }
    final overlayRect = pircGlobalRectToOverlay(context, anchorRect);
    return showPircAnchoredMenu<int>(
      context,
      options: options,
      value: null,
      anchorRect: () => overlayRect,
      semanticLabel: widget.menuLabel,
      barrierLabel: barrierLabel,
      matchAnchorWidth: false,
      minWidth: 200,
      maxWidth: 320,
      maxHeight: 336,
      gap: PircSpacing.stackXs,
      selectionGroup: false,
      barrierColor: scrim,
      motion: trigger == _MessageMenuTrigger.secondaryTap
          ? PircAnchoredMenuMotion.fade
          : PircAnchoredMenuMotion.anchored,
    );
  }

  /// Whether [focus] is a text field of a touch device whose keyboard was put
  /// away, and which is not written in with a real keyboard.
  bool _keyboardIsAway(BuildContext context, FocusNode? focus) {
    final touch = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    final field = focus?.context;
    return touch &&
        !HardwareTyping.instance.seen &&
        field != null &&
        field.findAncestorStateOfType<EditableTextState>() != null &&
        View.of(context).viewInsets.bottom <= 0;
  }

  void _restoreFocus(FocusNode? previous) {
    if (!mounted) return;
    if (previous != null &&
        previous.context != null &&
        previous.context!.mounted &&
        previous.canRequestFocus) {
      previous.requestFocus();
    } else {
      _focusNode.requestFocus();
    }
  }

  Future<void> _openMenu(
    BuildContext context, {
    Offset? globalPosition,
    bool haptic = false,
    _MessageMenuTrigger trigger = _MessageMenuTrigger.keyboardMenu,
  }) async {
    if (!widget.enabled || _opening) return;
    final commands = _buildCommands(context, globalPosition);
    if (commands.isEmpty) return;
    _opening = true;
    final anchorRect = _anchorRectFor(context, globalPosition);
    var previousFocus = FocusManager.instance.primaryFocus;
    if (trigger == _MessageMenuTrigger.longPress &&
        _keyboardIsAway(context, previousFocus)) {
      // A text field keeps the focus when its keyboard is put away. Given back
      // after the menu, the focus would bring the keyboard up.
      previousFocus!.unfocus();
      previousFocus = null;
    }
    if (haptic) PircHaptics.light(context);
    setState(() {
      _menuOpen = true;
      _touchSelected = trigger == _MessageMenuTrigger.longPress;
    });
    _animateSelection();
    widget.onMenuOpenChanged?.call(true);
    PircSelectResult<int> result;
    try {
      result = await _showMenu(
        context,
        anchorRect: anchorRect,
        commands: commands,
        trigger: trigger,
      );
    } finally {
      _opening = false;
    }
    if (!mounted) return;
    setState(() {
      _menuOpen = false;
      _touchSelected = false;
    });
    _animateSelection();
    widget.onMenuOpenChanged?.call(false);
    if (result case PircSelected<int>(:final value)) {
      if (value < 0 || value >= commands.length) {
        _restoreFocus(previousFocus);
        return;
      }
      final command = commands[value];
      if (command.selectText) {
        command.onSelected();
      } else {
        _restoreFocus(previousFocus);
        command.onSelected();
      }
    } else {
      _restoreFocus(previousFocus);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    Widget content = KeyedSubtree(key: _targetKey, child: widget.child);
    if (widget.highlightDescendant) {
      content = _PircMessageHighlightScope(
        selection: _selectionController,
        focusHighlight: _focusHighlight,
        child: content,
      );
    } else {
      content = AnimatedBuilder(
        animation: _selectionController,
        child: content,
        builder: (context, child) => _MessageHighlightLayer(
          selected: _selectionController.value.clamp(0.0, 1.0),
          focusHighlight: _focusHighlight,
          borderRadius:
              widget.borderRadius ?? BorderRadius.circular(PircRadius.lg),
          child: child!,
        ),
      );
    }
    if (widget.menuLabel != null) {
      content = Semantics(
        container: true,
        label: widget.menuLabel,
        child: content,
      );
    }
    return FocusableActionDetector(
      enabled: widget.enabled,
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      mouseCursor: SystemMouseCursors.basic,
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.contextMenu):
            _ShowMessageMenuIntent(),
        SingleActivator(LogicalKeyboardKey.f10, shift: true):
            _ShowMessageMenuIntent(),
      },
      actions: <Type, Action<Intent>>{
        _ShowMessageMenuIntent: CallbackAction<_ShowMessageMenuIntent>(
          onInvoke: (_) {
            _openMenu(context, trigger: _MessageMenuTrigger.keyboardMenu);
            return null;
          },
        ),
      },
      onShowFocusHighlight: (value) {
        if (_focusHighlight == value) return;
        setState(() => _focusHighlight = value);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPressStart: (details) => _openMenu(
          context,
          globalPosition: details.globalPosition,
          haptic: true,
          trigger: _MessageMenuTrigger.longPress,
        ),
        onSecondaryTapDown: (details) =>
            _secondaryPosition = details.globalPosition,
        onSecondaryTap: () => _openMenu(
          context,
          globalPosition: _secondaryPosition,
          trigger: _MessageMenuTrigger.secondaryTap,
        ),
        child: content,
      ),
    );
  }
}
