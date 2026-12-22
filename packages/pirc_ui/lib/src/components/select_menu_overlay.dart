import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'select_option_row.dart';

/// Returns the trigger's current rectangle in the nearest navigator
/// overlay's coordinates.
typedef PircAnchorRect = Rect Function();

/// Whether a list should use the selection sheet on a narrow window.
bool pircShouldUseSelectionSheet(
  BuildContext context, {
  required int count,
  required bool longListAsSheet,
  required int narrowLongListThreshold,
}) {
  if (!longListAsSheet) return false;
  final width = MediaQuery.sizeOf(context).width;
  return width < PircBreakpoints.portrait && count > narrowLongListThreshold;
}

/// The ambient [MaterialLocalizations], or null if there is no Material app
/// above [context]. Used for framework labels such as close and dismiss.
MaterialLocalizations? pircMaterialLocalizations(BuildContext context) =>
    Localizations.of<MaterialLocalizations>(context, MaterialLocalizations);

/// Returns [anchorKey]'s trigger rectangle in the nearest navigator
/// overlay's coordinates, or null when it is not laid out.
///
/// The overlay's origin can be offset from the window (for example under a
/// connection banner or inside a nested navigator), so this is not a raw
/// `localToGlobal` rectangle.
Rect? pircAnchorRectInOverlay(BuildContext context, GlobalKey anchorKey) {
  final render = anchorKey.currentContext?.findRenderObject();
  if (render is! RenderBox || !render.hasSize) return null;
  final overlay = Navigator.maybeOf(
    context,
  )?.overlay?.context.findRenderObject();
  if (overlay is RenderBox && overlay.hasSize) {
    return render.localToGlobal(Offset.zero, ancestor: overlay) & render.size;
  }
  return render.localToGlobal(Offset.zero) & render.size;
}

/// Converts a global rectangle (for example a gesture position) into the
/// nearest navigator overlay's coordinates.
Rect pircGlobalRectToOverlay(BuildContext context, Rect globalRect) {
  final overlay = Navigator.maybeOf(
    context,
  )?.overlay?.context.findRenderObject();
  if (overlay is! RenderBox || !overlay.hasSize) return globalRect;
  return globalRect.shift(-overlay.localToGlobal(Offset.zero));
}

/// Shared option list for the anchored menu and the selection sheet.
///
/// It owns keyboard traversal (arrow keys, Home/End), Enter/Space
/// activation through each row, Escape dismissal, focus, and keeping the
/// selected row visible. Disabled options are skipped. It does not draw a
/// surface; the menu and sheet provide the token-styled container.
class PircOptionList<T> extends StatefulWidget {
  const PircOptionList({
    super.key,
    required this.options,
    required this.value,
    required this.onSelected,
    this.onCancel,
    this.focusOnOpen = true,
    this.selectionGroup = false,
  });

  final List<PircSelectOption<T>> options;
  final T? value;
  final ValueChanged<T> onSelected;
  final VoidCallback? onCancel;
  final bool focusOnOpen;
  final bool selectionGroup;

  @override
  State<PircOptionList<T>> createState() => _PircOptionListState<T>();
}

class _PircOptionListState<T> extends State<PircOptionList<T>> {
  final _overlayFocus = FocusNode(debugLabel: 'pirc-option-list');
  final _scroll = ScrollController();
  final List<FocusNode> _nodes = <FocusNode>[];
  final List<GlobalKey> _keys = <GlobalKey>[];
  Size? _viewport;

  @override
  void initState() {
    super.initState();
    _syncNodes();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepare());
  }

  @override
  void didUpdateWidget(covariant PircOptionList<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.options.length != widget.options.length) {
      _disposeNodes();
      _syncNodes();
      WidgetsBinding.instance.addPostFrameCallback((_) => _prepare());
    }
  }

  void _syncNodes() {
    for (var i = 0; i < widget.options.length; i++) {
      _nodes.add(FocusNode(debugLabel: 'pirc-option-$i'));
      _keys.add(GlobalKey(debugLabel: 'pirc-option-$i'));
    }
  }

  void _disposeNodes() {
    for (final node in _nodes) {
      node.dispose();
    }
    _nodes.clear();
    _keys.clear();
  }

  @override
  void dispose() {
    _disposeNodes();
    _scroll.dispose();
    _overlayFocus.dispose();
    super.dispose();
  }

  int _indexOfSelected() =>
      widget.options.indexWhere((option) => option.value == widget.value);

  int _firstEnabledFrom(int start, int step) {
    final count = widget.options.length;
    if (count == 0) return -1;
    var index = start;
    for (var tries = 0; tries < count; tries++) {
      if (index >= 0 && index < count && widget.options[index].enabled) {
        return index;
      }
      index += step;
    }
    return -1;
  }

  void _prepare() {
    if (!mounted) return;
    final selected = _indexOfSelected();
    final firstEnabled = _firstEnabledFrom(0, 1);
    final int focusIndex;
    if (selected >= 0 && widget.options[selected].enabled) {
      focusIndex = selected;
    } else {
      focusIndex = firstEnabled;
    }
    if (widget.focusOnOpen) {
      if (focusIndex >= 0) {
        _nodes[focusIndex].requestFocus();
      } else {
        _overlayFocus.requestFocus();
      }
    }
    // Keep the current/selected option in view even when it is off screen.
    if (selected >= 0) {
      final target = _keys[selected].currentContext;
      if (target != null) {
        Scrollable.ensureVisible(target, alignment: 0.5);
      }
    }
  }

  void _ensureSelectedVisible() {
    if (!mounted) return;
    final selected = _indexOfSelected();
    if (selected < 0 || selected >= _keys.length) return;
    final target = _keys[selected].currentContext;
    if (target == null) return;
    final policy = PircMotionPolicy.of(context);
    Scrollable.ensureVisible(
      target,
      alignment: 0.5,
      duration: policy.moves ? PircMotion.standard : Duration.zero,
      curve: policy.transitionCurve(PircMotion.ease),
    );
  }

  void _move(int step) {
    final count = widget.options.length;
    if (count == 0) return;
    var current = _nodes.indexWhere((node) => node.hasFocus);
    if (current < 0) {
      current = _indexOfSelected();
      if (current < 0 || !widget.options[current].enabled) {
        current = _firstEnabledFrom(
          step > 0 ? 0 : count - 1,
          step > 0 ? 1 : -1,
        );
      }
    } else {
      current = _firstEnabledFrom((current + step) % count, step);
    }
    if (current < 0) return;
    _nodes[current].requestFocus();
    final target = _keys[current].currentContext;
    if (target == null) return;
    final policy = PircMotionPolicy.of(context);
    Scrollable.ensureVisible(
      target,
      alignmentPolicy: step > 0
          ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
          : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      duration: policy.moves ? PircMotion.fast : Duration.zero,
      curve: policy.transitionCurve(PircMotion.ease),
    );
  }

  void _jumpToEdge(bool end) {
    if (widget.options.isEmpty) return;
    final index = end
        ? _firstEnabledFrom(widget.options.length - 1, -1)
        : _firstEnabledFrom(0, 1);
    if (index < 0) return;
    _nodes[index].requestFocus();
    final target = _keys[index].currentContext;
    if (target == null) return;
    final policy = PircMotionPolicy.of(context);
    Scrollable.ensureVisible(
      target,
      alignment: end ? 1.0 : 0.0,
      duration: policy.moves ? PircMotion.fast : Duration.zero,
      curve: policy.transitionCurve(PircMotion.ease),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      widget.onCancel?.call();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _move(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _move(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      _jumpToEdge(false);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      _jumpToEdge(true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var i = 0; i < widget.options.length; i++) {
      final option = widget.options[i];
      if (option.dividerBefore && i > 0) {
        children.add(const PircMenuDivider());
      }
      children.add(
        KeyedSubtree(
          key: _keys[i],
          child: PircOptionRow(
            label: option.label,
            subtitle: option.subtitle,
            icon: option.icon,
            leading: option.leading,
            selected: option.value == widget.value,
            danger: option.danger,
            enabled: option.enabled,
            focusNode: _nodes[i],
            semanticLabel: option.semanticLabel,
            selectionGroup: widget.selectionGroup,
            onTap: option.enabled
                ? () => widget.onSelected(option.value)
                : null,
          ),
        ),
      );
    }
    return Focus(
      focusNode: _overlayFocus,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          if (_viewport != null && _viewport != size) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _ensureSelectedVisible(),
            );
          }
          _viewport = size;
          return ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false, overscroll: false),
            child: SingleChildScrollView(
              controller: _scroll,
              physics: const ClampingScrollPhysics(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// How an anchored menu opens and closes.
enum PircAnchoredMenuMotion {
  /// Shared default: fade with a small scale around the overlay center on
  /// enter and exit.
  standard,

  /// Fade with a small scale around [PircOverlayTransition.anchorOrigin] on
  /// enter, then fade only on exit.
  anchored,

  /// Fade in and out without displacement or scale.
  fade,
}

/// The overlay open/close transition shared by the anchored menu and the
/// selection sheet. It reads the live [PircMotionPolicy]:
/// - full: the designed curve, small scale/slide and fade;
/// - reduced: a 150 ms linear fade without displacement or scale;
/// - off: no transition at all.
class PircOverlayTransition extends StatefulWidget {
  const PircOverlayTransition({
    super.key,
    required this.animation,
    required this.kind,
    required this.initialLevel,
    required this.onLevelChanged,
    this.anchorOrigin,
    this.fadeExit = false,
    required this.child,
  });

  final Animation<double> animation;
  final PircOverlayMotionKind kind;
  final PircMotionLevel initialLevel;
  final ValueChanged<PircMotionLevel> onLevelChanged;

  /// The point, in overlay coordinates, that an anchored menu grows from.
  final Offset? anchorOrigin;

  /// Whether the exit is a plain fade while the entry keeps its motion.
  final bool fadeExit;
  final Widget child;

  @override
  State<PircOverlayTransition> createState() => _PircOverlayTransitionState();
}

enum PircOverlayMotionKind { menu, sheet, anchoredMenu, fade }

class _PircOverlayTransitionState extends State<PircOverlayTransition> {
  late PircMotionLevel _level = widget.initialLevel;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final live = PircMotionPolicy.of(context).level;
    if (live == _level) return;
    _level = live;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onLevelChanged(live);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.animation,
      child: widget.child,
      builder: (context, child) {
        final reverse = widget.animation.status == AnimationStatus.reverse;
        final raw = widget.animation.value.clamp(0.0, 1.0);
        final dismissing = reverse;
        final double opacity;
        Widget? transformed;
        if (_level == PircMotionLevel.off) {
          opacity = 1;
        } else if (_level == PircMotionLevel.reduced) {
          opacity = raw;
        } else {
          switch (widget.kind) {
            case PircOverlayMotionKind.menu:
              final curved = PircMotion.ease.transform(raw);
              opacity = curved;
              final scale = 0.98 + 0.02 * curved;
              transformed = Transform.scale(
                scale: scale,
                alignment: Alignment.center,
                child: child,
              );
            case PircOverlayMotionKind.sheet:
              if (reverse && widget.fadeExit) {
                opacity = PircMotion.ease.transform(raw);
              } else {
                final curve = reverse
                    ? PircMotion.exitCurve
                    : PircMotion.enterCurve;
                final curved = curve.transform(raw);
                opacity = curved;
                transformed = FractionalTranslation(
                  translation: Offset(0, 0.06 * (1 - curved)),
                  child: child,
                );
              }
            case PircOverlayMotionKind.anchoredMenu:
              final curved = PircMotion.ease.transform(raw);
              opacity = curved;
              if (!reverse) {
                final scale = 0.96 + 0.04 * curved;
                final origin = widget.anchorOrigin;
                transformed = origin == null
                    ? Transform.scale(
                        scale: scale,
                        alignment: Alignment.center,
                        child: child,
                      )
                    : Transform(
                        transform: Matrix4.diagonal3Values(scale, scale, 1),
                        origin: origin,
                        child: child,
                      );
              }
            case PircOverlayMotionKind.fade:
              opacity = PircMotion.ease.transform(raw);
          }
        }
        Widget result = Opacity(opacity: opacity, child: transformed ?? child!);
        if (dismissing) {
          result = ExcludeSemantics(child: IgnorePointer(child: result));
        }
        return result;
      },
    );
  }
}

/// Shows the token-styled anchored menu for a select field or action menu.
///
/// Placement follows the trigger rectangle, aligns to the trigger where it
/// fits and clamps inside the safe area, flips above when there is not
/// enough space below, scrolls inside its height cap and accounts for the
/// keyboard inset. It listens to the overlay's [MediaQuery] so resizing or
/// opening the keyboard re-places it.
Future<PircSelectResult<T>> showPircAnchoredMenu<T>(
  BuildContext context, {
  required List<PircSelectOption<T>> options,
  required T? value,
  required PircAnchorRect anchorRect,
  String? semanticLabel,
  String? barrierLabel,
  bool matchAnchorWidth = true,
  double minWidth = 200,
  double maxWidth = 360,
  double maxHeight = 336,
  double gap = PircSpacing.stackXs,
  bool selectionGroup = true,
  Color? barrierColor,

  /// How the menu enters and exits; the default keeps the shared motion.
  PircAnchoredMenuMotion motion = PircAnchoredMenuMotion.standard,
  bool Function(T value)? canSelect,
}) {
  final policy = PircMotionPolicy.of(context);
  final localizations = pircMaterialLocalizations(context);
  final dismissLabel =
      barrierLabel ?? localizations?.modalBarrierDismissLabel ?? '';
  // A menu opened from a dialog, sheet or another popup sits on that popup's
  // surface; remember the trigger's route before pushing the menu route.
  final nested = ModalRoute.of(context) is PopupRoute;
  final route = _PircAnchoredMenuRoute<T>(
    options: options,
    value: value,
    anchorRect: anchorRect,
    nested: nested,
    semanticLabel: semanticLabel,
    dismissLabel: dismissLabel,
    matchAnchorWidth: matchAnchorWidth,
    minWidth: minWidth,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    gap: gap,
    selectionGroup: selectionGroup,
    menuBarrierColor: barrierColor,
    motion: motion,
    canSelect: canSelect,
    policy: policy,
  );
  unawaited(Navigator.of(context).push<PircSelectResult<T>>(route));
  return route.result;
}

class _PircAnchoredMenuRoute<T> extends PopupRoute<PircSelectResult<T>> {
  _PircAnchoredMenuRoute({
    required this.options,
    required this.value,
    required this.anchorRect,
    required this.nested,
    required this.semanticLabel,
    required this.dismissLabel,
    required this.matchAnchorWidth,
    required this.minWidth,
    required this.maxWidth,
    required this.maxHeight,
    required this.gap,
    required this.selectionGroup,
    required this.menuBarrierColor,
    required this.motion,
    required this.canSelect,
    required PircMotionPolicy policy,
  }) : _level = policy.level;

  final List<PircSelectOption<T>> options;
  final T? value;
  final PircAnchorRect anchorRect;
  final bool nested;
  final String? semanticLabel;
  final String dismissLabel;
  final bool matchAnchorWidth;
  final double minWidth;
  final double maxWidth;
  final double maxHeight;
  final double gap;
  final bool selectionGroup;
  final Color? menuBarrierColor;
  final PircAnchoredMenuMotion motion;
  final bool Function(T value)? canSelect;
  PircMotionLevel _level;
  final Completer<PircSelectResult<T>> _result =
      Completer<PircSelectResult<T>>();
  bool _finishing = false;
  bool _popped = false;

  Future<PircSelectResult<T>> get result => _result.future;

  void _complete(PircSelectResult<T> result) {
    if (!_result.isCompleted) _result.complete(result);
  }

  void _finish(PircSelectResult<T> result) {
    if (_finishing || _popped) return;
    _finishing = true;
    _complete(result);
    navigator?.pop(result);
  }

  @override
  bool didPop(PircSelectResult<T>? result) {
    if (_popped) return false;
    _popped = true;
    _finishing = true;
    _complete(result ?? PircCancelled<T>());
    return super.didPop(result);
  }

  @override
  void dispose() {
    _complete(PircCancelled<T>());
    super.dispose();
  }

  @override
  Color? get barrierColor => menuBarrierColor ?? Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => dismissLabel;

  @override
  bool get opaque => false;

  @override
  Duration get transitionDuration =>
      _level == PircMotionLevel.off ? Duration.zero : PircMotion.fast;

  @override
  Duration get reverseTransitionDuration =>
      _level == PircMotionLevel.off ? Duration.zero : PircMotion.fast;

  @override
  AnimationController createAnimationController() {
    return AnimationController(
      duration: transitionDuration,
      reverseDuration: reverseTransitionDuration,
      debugLabel: 'PircAnchoredMenuRoute',
      vsync: navigator!,
      // Reduced motion is our own 150 ms linear fade, not the framework's
      // shortened controller duration for platform disableAnimations.
      animationBehavior: AnimationBehavior.preserve,
    );
  }

  void _syncMotion(PircMotionLevel level) {
    if (level == _level) return;
    _level = level;
    final c = controller;
    if (c == null) return;
    c.duration = transitionDuration;
    c.reverseDuration = reverseTransitionDuration;
    if (c.status == AnimationStatus.forward) {
      if (level == PircMotionLevel.off) {
        c.value = 1;
      } else {
        c.animateTo(1, duration: transitionDuration, curve: Curves.linear);
      }
    } else if (c.status == AnimationStatus.reverse) {
      if (level == PircMotionLevel.off) {
        c.value = 0;
      } else {
        c.animateBack(
          0,
          duration: reverseTransitionDuration,
          curve: Curves.linear,
        );
      }
    }
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return Builder(
      builder: (context) {
        final mq = MediaQuery.of(context);
        final colors = PircColorTokens.of(context);
        final elevation = Theme.of(context).extension<PircElevationTokens>()!;
        final surface =
            nested && Theme.of(context).brightness == Brightness.dark
            ? colors['surface.subtle']
            : colors['surface.layer'];
        final menu = DecoratedBox(
          key: const ValueKey<String>('pirc-select-menu'),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(PircRadius.lg),
            boxShadow: elevation.overlayFloat,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(PircRadius.lg),
            child: Padding(
              padding: const EdgeInsets.all(PircSpacing.stackXs),
              child: PircOptionList<T>(
                options: options,
                value: value,
                selectionGroup: selectionGroup,
                onSelected: (picked) {
                  if (canSelect?.call(picked) == false) return;
                  _finish(PircSelected<T>(picked));
                },
                onCancel: () => _finish(PircCancelled<T>()),
              ),
            ),
          ),
        );
        final labelled = semanticLabel == null
            ? menu
            : Semantics(
                container: true,
                explicitChildNodes: true,
                label: semanticLabel,
                child: menu,
              );
        return _PircMenuPlacement(
          anchorRect: anchorRect,
          padding: mq.padding,
          viewInsetsBottom: mq.viewInsets.bottom,
          minWidth: minWidth,
          maxWidth: maxWidth,
          matchAnchorWidth: matchAnchorWidth,
          menuMaxHeight: maxHeight,
          gap: gap,
          child: labelled,
        );
      },
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final kind = switch (motion) {
      PircAnchoredMenuMotion.standard => PircOverlayMotionKind.menu,
      PircAnchoredMenuMotion.anchored => PircOverlayMotionKind.anchoredMenu,
      PircAnchoredMenuMotion.fade => PircOverlayMotionKind.fade,
    };
    final anchor = motion == PircAnchoredMenuMotion.anchored
        ? anchorRect()
        : null;
    return PircOverlayTransition(
      animation: animation,
      kind: kind,
      initialLevel: _level,
      onLevelChanged: _syncMotion,
      anchorOrigin: anchor != null && anchor.isFinite ? anchor.center : null,
      child: child,
    );
  }
}

class _PircMenuPlacement extends StatefulWidget {
  const _PircMenuPlacement({
    required this.anchorRect,
    required this.padding,
    required this.viewInsetsBottom,
    required this.minWidth,
    required this.maxWidth,
    required this.matchAnchorWidth,
    required this.menuMaxHeight,
    required this.gap,
    required this.child,
  });

  final PircAnchorRect anchorRect;
  final EdgeInsets padding;
  final double viewInsetsBottom;
  final double minWidth;
  final double maxWidth;
  final bool matchAnchorWidth;
  final double menuMaxHeight;
  final double gap;
  final Widget child;

  @override
  State<_PircMenuPlacement> createState() => _PircMenuPlacementState();
}

class _PircMenuPlacementState extends State<_PircMenuPlacement> {
  late Rect _anchor;
  bool _measureScheduled = false;

  @override
  void initState() {
    super.initState();
    _anchor = widget.anchorRect();
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant _PircMenuPlacement oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The trigger may move during the same frame as a resize or keyboard
    // inset change. Read it now and check again after layout.
    _anchor = widget.anchorRect();
    _scheduleMeasure();
  }

  void _scheduleMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      final next = widget.anchorRect();
      if (next != _anchor) {
        setState(() => _anchor = next);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return CustomSingleChildLayout(
      delegate: _PircMenuLayoutDelegate(
        anchorRect: _anchor,
        padding: widget.padding,
        viewInsetsBottom: widget.viewInsetsBottom,
        minWidth: widget.minWidth,
        maxWidth: widget.maxWidth,
        matchAnchorWidth: widget.matchAnchorWidth,
        menuMaxHeight: widget.menuMaxHeight,
        gap: widget.gap,
      ),
      child: widget.child,
    );
  }
}

class _PircMenuLayoutDelegate extends SingleChildLayoutDelegate {
  _PircMenuLayoutDelegate({
    required this.anchorRect,
    required this.padding,
    required this.viewInsetsBottom,
    required this.minWidth,
    required this.maxWidth,
    required this.matchAnchorWidth,
    required this.menuMaxHeight,
    required this.gap,
  });

  final Rect anchorRect;
  final EdgeInsets padding;
  final double viewInsetsBottom;
  final double minWidth;
  final double maxWidth;
  final bool matchAnchorWidth;
  final double menuMaxHeight;
  final double gap;

  static const _safeInset = PircSpacing.stackSm;

  Rect _bounds(Size size) {
    final left = (padding.left + _safeInset).clamp(0.0, size.width).toDouble();
    final top = (padding.top + _safeInset).clamp(0.0, size.height).toDouble();
    final rawRight = size.width - padding.right - _safeInset;
    final right = rawRight.clamp(left, size.width).toDouble();
    final rawBottom =
        size.height - math.max(padding.bottom, viewInsetsBottom) - _safeInset;
    final bottom = rawBottom.clamp(top, size.height).toDouble();
    return Rect.fromLTRB(left, top, right, bottom);
  }

  Rect _anchorForBounds(Rect bounds) {
    if (anchorRect.isFinite) return anchorRect;
    return Rect.fromLTWH(bounds.left, bounds.top, 0, 0);
  }

  double _width(Size size, Rect bounds) {
    final available = bounds.width;
    final wanted = matchAnchorWidth
        ? anchorRect.width.clamp(minWidth, maxWidth)
        : minWidth.clamp(minWidth, maxWidth);
    return math.min(wanted, available);
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final bounds = _bounds(size);
    final anchor = _anchorForBounds(bounds);
    final width = _width(size, bounds);
    final spaceBelow = bounds.bottom - (anchor.bottom + gap);
    final spaceAbove = (anchor.top - gap) - bounds.top;
    final sideRoom = math.max(0.0, math.max(spaceBelow, spaceAbove));
    final usableHeight = bounds.height;
    final room = sideRoom > 0 ? math.min(usableHeight, sideRoom) : usableHeight;
    final maxHeight = math.min(menuMaxHeight, room);
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      minHeight: 0,
      maxHeight: math.max(0.0, maxHeight),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final bounds = _bounds(size);
    final anchor = _anchorForBounds(bounds);
    var left = anchor.left;
    if (left + childSize.width > bounds.right) {
      left = bounds.right - childSize.width;
    }
    if (left < bounds.left) left = bounds.left;
    left = left
        .clamp(
          bounds.left,
          math.max(bounds.left, bounds.right - childSize.width),
        )
        .toDouble();

    final below = anchor.bottom + gap;
    final above = anchor.top - gap - childSize.height;
    final spaceBelow = bounds.bottom - below;
    final spaceAbove = anchor.top - gap - bounds.top;

    double top;
    if (childSize.height <= spaceBelow) {
      top = below;
    } else if (childSize.height <= spaceAbove) {
      top = above;
    } else if (spaceBelow >= spaceAbove) {
      top = below;
    } else {
      top = above;
    }
    top = top
        .clamp(
          bounds.top,
          math.max(bounds.top, bounds.bottom - childSize.height),
        )
        .toDouble();
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(covariant _PircMenuLayoutDelegate oldDelegate) =>
      oldDelegate.anchorRect != anchorRect ||
      oldDelegate.padding != padding ||
      oldDelegate.viewInsetsBottom != viewInsetsBottom ||
      oldDelegate.minWidth != minWidth ||
      oldDelegate.maxWidth != maxWidth ||
      oldDelegate.matchAnchorWidth != matchAnchorWidth ||
      oldDelegate.menuMaxHeight != menuMaxHeight ||
      oldDelegate.gap != gap;
}
