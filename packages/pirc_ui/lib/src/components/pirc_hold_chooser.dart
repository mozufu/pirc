import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../haptics.dart';
import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import '../transitions.dart';
import 'buttons.dart';

/// One stop of a [PircHoldChooser].
@immutable
class PircHoldStop<T> {
  const PircHoldStop({required this.value, required this.label, this.key});

  final T value;
  final String label;

  /// The key of the stop's row in the open chooser.
  final Key? key;
}

/// A choice made by holding a button and dragging straight up from it.
///
/// Holding [child] opens a track above it with one dot per entry of [stops],
/// the first one nearest the button, each with its label to the left. The
/// rest of the screen is dimmed and the button shows a cancel cross. The
/// height of the finger alone picks the stop; releasing chooses it, and
/// releasing on the button or away from the stops chooses nothing.
///
/// A secondary click, Shift+F10, the context-menu key or
/// [PircHoldChooserState.openToStay] open it to stay: a tap or the arrow keys
/// and Enter choose, Escape, the cross and a tap outside cancel, and the focus
/// returns where it was.
///
/// The chooser is drawn in the root overlay, so nothing clips it.
class PircHoldChooser<T> extends StatefulWidget {
  const PircHoldChooser({
    super.key,
    required this.stops,
    required this.enabled,
    required this.cancelLabel,
    required this.onSelected,
    required this.child,
    this.onOpenChanged,
  });

  final List<PircHoldStop<T>> stops;

  /// Whether it may open. Turning it off closes an open chooser.
  final bool enabled;
  final String cancelLabel;
  final ValueChanged<T> onSelected;
  final ValueChanged<bool>? onOpenChanged;

  /// The button: a square touch target.
  final Widget child;

  @override
  State<PircHoldChooser<T>> createState() => PircHoldChooserState<T>();
}

/// Where the open chooser stands relative to its button.
class _Geometry {
  _Geometry(this.anchor, this.count, double safeTop) {
    final room = anchor.top - safeTop - _bottomGap - 2 * _trackPadding;
    spacing = (room / math.max(1, count)).clamp(_minSpacing, _maxSpacing);
  }

  static const _minSpacing = 40.0;
  static const _maxSpacing = 56.0;
  static const _bottomGap = 4.0;
  static const _trackPadding = 4.0;
  static const trackWidth = 40.0;

  /// How far beside the button's centre a finger still counts.
  static const _sideReach = 120.0;

  /// How far above the last stop a finger still counts.
  static const _overshoot = 24.0;

  final Rect anchor;
  final int count;
  late final double spacing;

  double get trackBottom => anchor.top - _bottomGap;

  double get trackTop => trackBottom - 2 * _trackPadding - count * spacing;

  double center(int index) =>
      trackBottom - _trackPadding - spacing * (index + 0.5);

  /// The stop under [position], or null on the button and away from the stops.
  int? stopAt(Offset position) {
    if ((position.dx - anchor.center.dx).abs() > _sideReach) return null;
    if (position.dy >= trackBottom) return null;
    for (var index = 0; index < count; index++) {
      if (position.dy > center(index) - spacing / 2) return index;
    }
    return position.dy > center(count - 1) - spacing / 2 - _overshoot
        ? count - 1
        : null;
  }
}

class PircHoldChooserState<T> extends State<PircHoldChooser<T>>
    with SingleTickerProviderStateMixin {
  final _portal = OverlayPortalController(debugLabel: 'pirc-hold-chooser');
  final _highlighted = ValueNotifier<int?>(null);
  final _scope = FocusScopeNode(debugLabel: 'pirc-hold-chooser');
  final List<FocusNode> _stopFocus = [];
  late final AnimationController _enter;

  /// Where the button stands in the root overlay, and that overlay's size.
  final _place = ValueNotifier<(Rect, Size)?>(null);
  FocusNode? _returnFocus;
  bool _measuring = false;
  bool _open = false;
  bool _stays = false;

  bool get isOpen => _open;

  /// Opens the chooser to stay until a choice or a cancel.
  void openToStay() => _show(stays: true);

  void _show({required bool stays}) {
    if (_open || !widget.enabled || widget.stops.isEmpty) return;
    while (_stopFocus.length < widget.stops.length) {
      _stopFocus.add(FocusNode(debugLabel: 'pirc-hold-stop'));
    }
    _returnFocus = stays ? FocusManager.instance.primaryFocus : null;
    _highlighted.value = null;
    _place.value = _measure();
    setState(() {
      _open = true;
      _stays = stays;
    });
    _portal.show();
    final policy = PircMotionPolicy.of(context);
    if (policy.isOff) {
      _enter.value = 1;
    } else {
      _enter.duration = PircTransition.menu.duration(policy.level);
      _enter.forward(from: 0);
    }
    widget.onOpenChanged?.call(true);
    if (stays) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _open) _stopFocus.first.requestFocus();
      });
    }
  }

  /// Closes without choosing.
  void close() {
    if (!_open) return;
    final previous = _returnFocus;
    _returnFocus = null;
    _highlighted.value = null;
    _enter.stop();
    _portal.hide();
    setState(() => _open = false);
    widget.onOpenChanged?.call(false);
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (previous.context != null && previous.canRequestFocus) {
          previous.requestFocus();
        }
      });
    }
  }

  void _choose(int index) {
    if (!_open || !widget.enabled) return;
    final value = widget.stops[index].value;
    close();
    widget.onSelected(value);
  }

  void _closeAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) close();
    });
  }

  @override
  void initState() {
    super.initState();
    _enter = AnimationController(
      vsync: this,
      duration: PircMotion.pageIn,
      animationBehavior: AnimationBehavior.preserve,
    );
  }

  @override
  void didUpdateWidget(PircHoldChooser<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_open && !widget.enabled) _closeAfterFrame();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A page that is no longer shown takes its chooser with it.
    if (_open && !TickerMode.valuesOf(context).enabled) _closeAfterFrame();
  }

  @override
  void dispose() {
    _highlighted.dispose();
    _place.dispose();
    _scope.dispose();
    for (final node in _stopFocus) {
      node.dispose();
    }
    _enter.dispose();
    super.dispose();
  }

  (Rect, Size)? _measure() {
    final box = context.findRenderObject();
    final overlay = Overlay.of(
      context,
      rootOverlay: true,
    ).context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || overlay is! RenderBox) return null;
    return (
      box.localToGlobal(Offset.zero, ancestor: overlay) & box.size,
      overlay.size,
    );
  }

  /// The button moves with the keyboard and the composer around it; the open
  /// chooser follows it after the frame that moved it.
  void _followAnchor() {
    if (_measuring) return;
    _measuring = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measuring = false;
      if (!mounted || !_open) return;
      _place.value = _measure() ?? _place.value;
    });
  }

  static double _safeTop(BuildContext context) {
    final view = View.of(context);
    return view.viewPadding.top / view.devicePixelRatio;
  }

  int? _stopAt(Offset global) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return _Geometry(
      box.localToGlobal(Offset.zero) & box.size,
      widget.stops.length,
      _safeTop(context),
    ).stopAt(global);
  }

  void _track(Offset global) {
    if (!_open || _stays) return;
    final next = _stopAt(global);
    if (next == _highlighted.value) return;
    _highlighted.value = next;
    if (next != null) PircHaptics.light(context);
  }

  void _release(Offset global) {
    if (!_open || _stays) return;
    final index = _stopAt(global);
    index == null ? close() : _choose(index);
  }

  KeyEventResult _onAnchorKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || !widget.enabled) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final menu =
        key == LogicalKeyboardKey.contextMenu ||
        (key == LogicalKeyboardKey.f10 &&
            HardwareKeyboard.instance.isShiftPressed);
    if (!menu) return KeyEventResult.ignored;
    openToStay();
    return KeyEventResult.handled;
  }

  KeyEventResult _onOpenKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      close();
      return KeyEventResult.handled;
    }
    // Up goes away from the button, as the stops stand.
    final step =
        key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowRight
        ? 1
        : key == LogicalKeyboardKey.arrowDown ||
              key == LogicalKeyboardKey.arrowLeft
        ? -1
        : 0;
    if (step == 0) return KeyEventResult.ignored;
    final at = _stopFocus.indexWhere((node) => node.hasFocus);
    final next = (math.max(0, at) + step).clamp(0, widget.stops.length - 1);
    _stopFocus[next].requestFocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    if (_open) _followAnchor();
    return OverlayPortal(
      controller: _portal,
      overlayLocation: OverlayChildLocation.rootOverlay,
      overlayChildBuilder: _buildOverlay,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onAnchorKey,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTap: enabled ? openToStay : null,
          onLongPressStart: enabled ? (_) => _show(stays: false) : null,
          onLongPressMoveUpdate: enabled
              ? (details) => _track(details.globalPosition)
              : null,
          onLongPressEnd: enabled
              ? (details) => _release(details.globalPosition)
              : null,
          onLongPressCancel: enabled
              ? () {
                  if (!_stays) close();
                }
              : null,
          child: widget.child,
        ),
      ),
    );
  }

  Widget _buildOverlay(BuildContext context) {
    // A new size or keyboard moves the button.
    MediaQuery.sizeOf(context);
    MediaQuery.viewInsetsOf(context);
    _followAnchor();
    return ValueListenableBuilder<(Rect, Size)?>(
      valueListenable: _place,
      builder: (context, place, _) => place == null
          ? const SizedBox.shrink()
          : _buildChooser(context, place.$1, place.$2),
    );
  }

  Widget _buildChooser(BuildContext context, Rect anchor, Size size) {
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    final geometry = _Geometry(anchor, widget.stops.length, _safeTop(context));
    final trackLeft = anchor.center.dx - _Geometry.trackWidth / 2;
    final fade = CurvedAnimation(
      parent: _enter,
      curve: policy.transitionCurve(PircMotion.pageCurve),
    );
    Widget grow(Widget child) => policy.moves
        ? ScaleTransition(
            scale: Tween(begin: pircOverlayScale, end: 1.0).animate(fade),
            alignment: Alignment(
              2 * anchor.center.dx / size.width - 1,
              2 * geometry.trackBottom / size.height - 1,
            ),
            child: child,
          )
        : child;
    return Positioned.fill(
      child: FocusScope(
        node: _scope,
        onKeyEvent: _onOpenKey,
        child: BlockSemantics(
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            child: Stack(
              key: const ValueKey('send-choice-overlay'),
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: close,
                    child: FadeTransition(
                      opacity: fade,
                      child: ColoredBox(
                        key: const ValueKey('hold-chooser-scrim'),
                        color: colors['scrim'],
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: FadeTransition(
                    opacity: fade,
                    child: grow(
                      Stack(
                        children: [
                          Positioned(
                            left: trackLeft,
                            top: geometry.trackTop,
                            width: _Geometry.trackWidth,
                            height: geometry.trackBottom - geometry.trackTop,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                key: const ValueKey('hold-chooser-track'),
                                decoration: BoxDecoration(
                                  color: colors['surface.input'],
                                  borderRadius: BorderRadius.circular(
                                    PircRadius.pill,
                                  ),
                                  border: Border.all(
                                    color: colors['line.default'],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          for (var i = 0; i < widget.stops.length; i++)
                            Positioned(
                              right:
                                  size.width - trackLeft - _Geometry.trackWidth,
                              top: geometry.center(i) - geometry.spacing / 2,
                              height: geometry.spacing,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: math.max(
                                    _Geometry.trackWidth,
                                    trackLeft +
                                        _Geometry.trackWidth -
                                        PircSpacing.stackSm,
                                  ),
                                ),
                                child: _buildStop(context, i),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned.fromRect(
                  rect: anchor,
                  child: Semantics(
                    button: true,
                    label: widget.cancelLabel,
                    onTap: close,
                    excludeSemantics: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: close,
                      child: Center(
                        child: Container(
                          key: const ValueKey('hold-chooser-cancel'),
                          width: PircSize.composerSend,
                          height: PircSize.composerSend,
                          decoration: BoxDecoration(
                            color: colors['surface.input'],
                            shape: BoxShape.circle,
                            border: Border.all(color: colors['line.default']),
                          ),
                          child: Icon(
                            LucideIcons.x,
                            size: PircSize.iconRow,
                            color: colors['text.primary'],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStop(BuildContext context, int index) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final stop = widget.stops[index];
    return ValueListenableBuilder<int?>(
      key: stop.key,
      valueListenable: _highlighted,
      builder: (context, highlighted, _) => ListenableBuilder(
        listenable: _stopFocus[index],
        builder: (context, _) {
          final selected = _stays
              ? _stopFocus[index].hasFocus
              : highlighted == index;
          final dot = selected ? 18.0 : 8.0;
          return PircPressable(
            semanticLabel: stop.label,
            excludeSemantics: true,
            selected: selected,
            inMutuallyExclusiveGroup: true,
            shape: PircPressableShape.pill,
            shrinkOnPress: false,
            showFocusRing: false,
            focusNode: _stopFocus[index],
            onTap: () => _choose(index),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors['surface.input'],
                      borderRadius: BorderRadius.circular(PircRadius.pill),
                      border: Border.all(
                        color: selected
                            ? colors['accent.default']
                            : colors['line.default'],
                        width: selected ? PircSize.strokeFocus : 1,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: PircSpacing.stackMd,
                        vertical: PircSpacing.stackXs,
                      ),
                      child: Text(
                        stop.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelLarge?.copyWith(
                          color: selected
                              ? colors['text.primary']
                              : colors['text.secondary'],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: PircSpacing.stackSm),
                SizedBox(
                  width: _Geometry.trackWidth,
                  child: Center(
                    child: AnimatedContainer(
                      key: ValueKey('hold-chooser-dot-$index'),
                      duration: PircMotionPolicy.of(
                        context,
                      ).snap(PircMotion.fast),
                      width: dot,
                      height: dot,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: selected
                            ? colors['accent.default']
                            : colors['text.faint'],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
