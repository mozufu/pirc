import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'tab_swipe.dart';

/// The animated state of one tab branch's content.
///
/// Matches the F prototype panes: the active tab rests at opacity 1 with no
/// offset; tabs left of it rest at -[PircSize.tabContentShift] and tabs
/// right of it at +[PircSize.tabContentShift], both transparent. A tab switch
/// interpolates every pane toward its new resting state over 250 ms (150 ms
/// linear fade without movement under reduced motion, instantly when off).
class TabBranchMotion extends ChangeNotifier {
  double _opacity = 0;
  double _offset = 0;
  bool _visible = false;
  bool _interactive = false;
  bool _surfaceOpaque = false;

  /// Opacity of this branch's content, 0 to 1.
  double get opacity => _opacity;

  /// Local horizontal shift in logical pixels.
  double get offset => _offset;

  /// Whether the branch must paint (active or still fading).
  bool get visible => _visible;

  /// Whether the branch's content can receive input, focus and semantics.
  bool get interactive => _interactive;

  /// Whether the content wrapper paints the opaque page surface behind its
  /// child. The incoming branch keeps this clear while fading over the
  /// outgoing branch; at rest every visible part has an opaque page surface so
  /// nested scaffolds and pane transitions keep their normal backgrounds.
  bool get surfaceOpaque => _surfaceOpaque;

  void _set({
    required double opacity,
    required double offset,
    required bool visible,
    required bool interactive,
    required bool surfaceOpaque,
    bool notify = true,
  }) {
    final changed =
        _opacity != opacity ||
        _offset != offset ||
        _visible != visible ||
        _interactive != interactive ||
        _surfaceOpaque != surfaceOpaque;
    _opacity = opacity;
    _offset = offset;
    _visible = visible;
    _interactive = interactive;
    _surfaceOpaque = surfaceOpaque;
    if (changed && notify) notifyListeners();
  }
}

/// Supplies the branch's [TabBranchMotion] to its tab page.
class TabBranchMotionScope extends InheritedWidget {
  const TabBranchMotionScope({
    super.key,
    required this.motion,
    required super.child,
  });

  final TabBranchMotion motion;

  static TabBranchMotion? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<TabBranchMotionScope>()
      ?.motion;

  @override
  bool updateShouldNotify(TabBranchMotionScope oldWidget) =>
      motion != oldWidget.motion;
}

/// Fades and shifts one part of a tab's content (`list`, `content`, `side`
/// or `placeholder`) without touching the stationary bottom bar or rail.
class TabContentMotion extends StatelessWidget {
  const TabContentMotion({
    super.key,
    required this.motion,
    required this.tabIndex,
    required this.part,
    required this.child,
  });

  final TabBranchMotion? motion;
  final int tabIndex;
  final String part;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final motion = this.motion;
    if (motion == null) return child;
    final surface = PircColorTokens.of(context)['surface.page'];
    return AnimatedBuilder(
      animation: motion,
      child: child,
      builder: (context, child) => Opacity(
        key: ValueKey('tab-content-opacity:$tabIndex:$part'),
        opacity: motion.opacity.clamp(0.0, 1.0),
        child: Transform.translate(
          key: ValueKey('tab-content-shift:$tabIndex:$part'),
          offset: Offset(motion.offset, 0),
          child: ColoredBox(
            key: ValueKey('tab-content-surface:$tabIndex:$part'),
            color: motion.surfaceOpaque
                ? surface
                : surface.withValues(alpha: 0),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Keeps the four tab branches mounted and animates their content panes.
///
/// Every branch keeps its navigator, route, scroll offsets and drafts because
/// the same keyed branch widgets stay in the tree. Hidden branches are
/// offstage with tickers disabled and are not repainted or rebuilt during a
/// switch. The outgoing branch stays painted underneath the incoming one only
/// while its content fades out; the incoming branch's opaque navigation bar or
/// rail sits above it, so navigation does not move.
///
/// During a swipe between tabs ([TabSwipe]) the two pages follow the finger
/// side by side; when it lifts they move on from there.
class TabBranchContainer extends StatefulWidget {
  const TabBranchContainer({
    super.key,
    required this.currentIndex,
    this.unopened,
    required this.children,
  });

  final int currentIndex;

  /// What comes in beside the finger for a tab that was never opened: its
  /// branch is built with the first visit only.
  final Widget Function(int index)? unopened;
  final List<Widget> children;

  @override
  State<TabBranchContainer> createState() => _TabBranchContainerState();

  /// Paints the current branch last so its stationary navigation covers the
  /// outgoing branch's navigation while both are visible.
  static Iterable<int> _paintOrder(int current, int count) sync* {
    for (var index = 0; index < count; index++) {
      if (index != current) yield index;
    }
    yield current;
  }
}

class _TabBranchContainerState extends State<TabBranchContainer> {
  final _swipe = TabSwipe();
  late final _opened = {widget.currentIndex};

  @override
  void didUpdateWidget(TabBranchContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _opened.add(widget.currentIndex);
    // Another way to a tab was faster than the finger.
    if (oldWidget.currentIndex != widget.currentIndex && _swipe.from != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _swipe.release();
      });
    }
  }

  @override
  void dispose() {
    _swipe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final children = widget.children;
    final stack = ColoredBox(
      key: const ValueKey('tab-content-backdrop'),
      color: theme.scaffoldBackgroundColor,
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (final index in TabBranchContainer._paintOrder(
            widget.currentIndex,
            children.length,
          ))
            _TabBranchPanel(
              key: ValueKey('tab-branch-panel:$index'),
              index: index,
              currentIndex: widget.currentIndex,
              swipe: _swipe,
              child: _opened.contains(index)
                  ? children[index]
                  : ValueListenableBuilder(
                      valueListenable: _swipe.neighbour,
                      builder: (context, neighbour, _) => neighbour == index
                          ? widget.unopened?.call(index) ?? children[index]
                          : children[index],
                    ),
            ),
        ],
      ),
    );
    return TabSwipeScope(swipe: _swipe, count: children.length, child: stack);
  }
}

class _TabBranchPanel extends StatefulWidget {
  const _TabBranchPanel({
    super.key,
    required this.index,
    required this.currentIndex,
    required this.swipe,
    required this.child,
  });

  final int index;
  final int currentIndex;
  final TabSwipe swipe;
  final Widget child;

  @override
  State<_TabBranchPanel> createState() => _TabBranchPanelState();
}

class _TabBranchPanelState extends State<_TabBranchPanel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    value: 0,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final TabBranchMotion _motion = TabBranchMotion();
  ThemeData? _sourceTheme;
  late ThemeData _branchTheme;
  PircMotionPolicy? _policy;

  double _startOpacity = 0;
  double _startOffset = 0;
  double _targetOpacity = 0;
  double _targetOffset = 0;
  bool _targetVisible = false;
  bool _targetInteractive = false;
  bool _ready = false;

  /// The finger holds this page, or held it until just now.
  bool _swiped = false;

  @override
  void initState() {
    super.initState();
    widget.swipe.addListener(_onSwipe);
    _anim.addListener(_tick);
    _anim.addStatusListener(_onStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = Theme.of(context);
    if (!identical(theme, _sourceTheme)) {
      _sourceTheme = theme;
      _branchTheme = theme.copyWith(
        scaffoldBackgroundColor: Colors.transparent,
      );
    }
    final policy = PircMotionPolicy.of(context);
    if (!_ready) {
      _policy = policy;
      _ready = true;
      final target = _targetFor(policy);
      _setTarget(target);
      _startOpacity = target.opacity;
      _startOffset = target.offset;
      _motion._set(
        opacity: target.opacity,
        offset: target.offset,
        visible: target.visible,
        interactive: target.interactive,
        surfaceOpaque: target.interactive,
        notify: false,
      );
      return;
    }
    if (policy != _policy) {
      _retarget(policy, force: true);
    }
  }

  @override
  void didUpdateWidget(_TabBranchPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_ready) return;
    if (oldWidget.currentIndex != widget.currentIndex ||
        oldWidget.index != widget.index) {
      _retarget(_policy!, force: false);
    }
  }

  @override
  void dispose() {
    widget.swipe.removeListener(_onSwipe);
    _anim.removeListener(_tick);
    _anim.removeStatusListener(_onStatus);
    _anim.dispose();
    _motion.dispose();
    super.dispose();
  }

  ({double opacity, double offset, bool visible, bool interactive}) _targetFor(
    PircMotionPolicy policy,
  ) {
    if (widget.index == widget.currentIndex) {
      return (opacity: 1, offset: 0, visible: true, interactive: true);
    }
    final shift = policy.moves ? PircSize.tabContentShift : 0.0;
    return (
      opacity: 0,
      offset: widget.index < widget.currentIndex ? -shift : shift,
      visible: false,
      interactive: false,
    );
  }

  /// Follows the finger, and starts from there once it lifts.
  void _onSwipe() {
    final policy = _policy;
    if (!_ready || policy == null || !policy.moves) return;
    final offset = widget.swipe.offsetOf(widget.index);
    if (offset != null) {
      _swiped = true;
      _anim.stop();
      _motion._set(
        opacity: 1,
        offset: offset,
        visible: true,
        interactive: widget.index == widget.currentIndex,
        surfaceOpaque: true,
      );
    } else if (widget.swipe.from != null) {
      // Dragged to the other side, or still moving from the last swipe.
      _rest();
    } else if (_swiped) {
      // The tab may change in this same moment; go by where it ends up.
      scheduleMicrotask(() {
        if (mounted && _swiped && widget.swipe.from == null) {
          _retarget(policy, force: true);
        }
      });
    }
  }

  /// Stands where the tab rests, at once.
  void _rest() {
    _swiped = false;
    _setTarget(_targetFor(_policy!));
    _anim.stop();
    _settle();
  }

  void _setTarget(
    ({double opacity, double offset, bool visible, bool interactive}) target,
  ) {
    _targetOpacity = target.opacity;
    _targetOffset = target.offset;
    _targetVisible = target.visible;
    _targetInteractive = target.interactive;
  }

  void _retarget(PircMotionPolicy policy, {required bool force}) {
    var target = _targetFor(policy);
    if (_swiped && !target.visible && policy.moves) {
      // A page that was under the finger leaves beside the other one, whole.
      final width = widget.swipe.width;
      target = (
        opacity: 1,
        offset: widget.index < widget.currentIndex ? -width : width,
        visible: false,
        interactive: false,
      );
    }
    final sameTarget =
        _targetOpacity == target.opacity &&
        _targetOffset == target.offset &&
        _targetVisible == target.visible &&
        _targetInteractive == target.interactive;
    if (!force && sameTarget) return;
    _policy = policy;

    // A hidden pane that changes sides (or policy) snaps to its new resting
    // state without animating or notifying the hidden tab's subtree.
    if (!_motion.visible && !_anim.isAnimating && !target.visible) {
      _setTarget(target);
      _startOpacity = target.opacity;
      _startOffset = target.offset;
      _anim.stop();
      _anim.value = 0;
      _motion._set(
        opacity: target.opacity,
        offset: target.offset,
        visible: false,
        interactive: false,
        surfaceOpaque: false,
        notify: false,
      );
      return;
    }

    final startOpacity = _motion.opacity.clamp(0.0, 1.0);
    final startOffset = policy.moves ? _motion.offset : 0.0;
    _setTarget(target);
    _startOpacity = startOpacity;
    _startOffset = startOffset;
    _anim.stop();
    _anim.value = 0;
    final sameValues =
        (startOpacity - target.opacity).abs() < 1e-9 &&
        (startOffset - target.offset).abs() < 1e-9;
    if (policy.isOff || sameValues) {
      _settle();
      return;
    }
    final duration = policy.transition(PircMotion.standard);
    if (duration == Duration.zero) {
      _settle();
      return;
    }
    _motion._set(
      opacity: startOpacity,
      offset: startOffset,
      visible: true,
      interactive: target.interactive,
      surfaceOpaque: false,
    );
    _anim.animateTo(1, duration: duration, curve: Curves.linear);
  }

  void _settle() {
    if (_swiped) {
      _swiped = false;
      _setTarget(_targetFor(_policy!));
    }
    final neighbour = widget.swipe.neighbour;
    if (widget.index == widget.currentIndex && neighbour.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.swipe.from == null) neighbour.value = null;
      });
    }
    _motion._set(
      opacity: _targetOpacity,
      offset: _targetOffset,
      visible: _targetVisible,
      interactive: _targetInteractive,
      surfaceOpaque: _targetInteractive,
    );
  }

  void _tick() {
    final policy = _policy!;
    final raw = _anim.value;
    if (raw >= 1 - 1e-9) {
      _settle();
      return;
    }
    final opacityT = (policy.isFull ? PircMotion.ease : Curves.linear)
        .transform(raw)
        .clamp(0.0, 1.0);
    final offsetT = (policy.isFull ? PircMotion.enterCurve : Curves.linear)
        .transform(raw)
        .clamp(0.0, 1.0);
    final opacity = _startOpacity + (_targetOpacity - _startOpacity) * opacityT;
    final offset = _startOffset + (_targetOffset - _startOffset) * offsetT;
    _motion._set(
      opacity: opacity,
      offset: offset,
      visible: true,
      interactive: _targetInteractive,
      surfaceOpaque: false,
    );
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _settle();
  }

  @override
  Widget build(BuildContext context) {
    final wrapped = TabBranchMotionScope(
      motion: _motion,
      child: Theme(data: _branchTheme, child: widget.child),
    );
    return AnimatedBuilder(
      animation: _motion,
      child: wrapped,
      builder: (context, child) => Offstage(
        offstage: !_motion.visible,
        child: TickerMode(
          enabled: _motion.interactive,
          child: ExcludeSemantics(
            excluding: !_motion.interactive,
            child: ExcludeFocus(
              excluding: !_motion.interactive,
              child: IgnorePointer(
                ignoring: !_motion.interactive,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
