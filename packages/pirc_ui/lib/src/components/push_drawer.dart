import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../adaptive_scaffold.dart';
import '../haptics.dart';
import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';

/// The ☰ drawer: it opens over the stationary page from the left edge. The
/// page keeps its width, position and state; a scrim covers only the uncovered
/// part of the page and fades with the drawer. A tap on the uncovered part of
/// the page, Escape or Back closes the drawer.
///
/// The open state is held by the host through [open], [onOpen] and [onClose];
/// only an in-progress drag is kept here. While closed, a rightward drag opens
/// it from where [openFrom] says; while open, a leftward drag on the page or
/// the sidebar closes it.
class PushDrawer extends StatefulWidget {
  const PushDrawer({
    super.key,
    required this.open,
    this.onOpen,
    required this.onClose,
    required this.drawer,
    required this.child,
    this.closeLabel = 'Close',
    this.canOpen,
    this.canDrag,
    this.openFrom = PushDrawerOpenFrom.edge,
  });

  final bool open;
  final VoidCallback? onOpen;
  final VoidCallback onClose;
  final Widget drawer;
  final Widget child;

  /// The accessible name of the area that closes the drawer.
  final String closeLabel;

  /// Extra host gate for starting an opening drag (for example whether the
  /// list is visible in this layout).
  final bool Function()? canOpen;

  /// Extra host gate for any drag in either direction (for example while the
  /// connection is restoring or a route sits above this page).
  final bool Function()? canDrag;

  final PushDrawerOpenFrom openFrom;

  /// 310 on phones, 396 on tablets, 412 on desktops.
  static double widthFor(PircLayout layout) => switch (layout) {
    PircLayout.compact => PircSize.drawerWidthPhone,
    PircLayout.portrait || PircLayout.landscape => PircSize.drawerWidthTablet,
    PircLayout.desktop => PircSize.drawerWidthDesktop,
  };

  @override
  State<PushDrawer> createState() => _PushDrawerState();
}

/// Where a drag to the right opens a [PushDrawer].
enum PushDrawerOpenFrom {
  /// The left edge of the list, before the page's own sideways drags.
  edge,

  /// Anywhere on the list that has no sideways drag of its own.
  page,

  /// Nowhere.
  none,
}

enum _DrawerMotion { enter, exit, cancel }

class _PushDrawerState extends State<PushDrawer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.open ? 1 : 0,
    // Reduced motion uses our own 150 ms linear fade; do not let the framework
    // compress it to 5% under the platform disableAnimations flag.
    animationBehavior: AnimationBehavior.preserve,
  );

  PircMotionPolicy? _policy;
  double? _animationTarget;
  double? _pendingExternalTarget;
  _DrawerMotion _motionKind = _DrawerMotion.enter;

  bool _dragging = false;
  bool _dragActive = false;
  bool _staleDrag = false;
  bool _thresholdHaptic = false;
  bool _pointerOpening = true;
  bool _dragOpening = true;
  Offset _downLocal = Offset.zero;
  double _dragStartX = 0;
  double _dragStartValue = 0;
  double _dragWidth = 0;
  double _dragMaxWidth = 0;
  PircLayout _dragLayout = PircLayout.compact;
  final GlobalKey _drawerKey = GlobalKey(debugLabel: 'push drawer');
  FocusNode? _focusBeforeOpen;
  bool _closingFromOpen = false;

  double _drawerWidth = 0;
  double _maxWidth = 0;
  PircLayout _layout = PircLayout.compact;
  double _listLeft = 0;
  double _listTop = 0;
  double _listBottom = double.infinity;
  bool _active = true;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener(_onStatus);
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
  }

  bool _onHardwareKey(KeyEvent event) {
    if (!_active) return false;
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        !widget.open &&
        (_dragActive || _dragging)) {
      _dismissOrCancel();
      return true;
    }
    return false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    final previous = _policy;
    _policy = policy;
    if (previous == null || previous == policy) return;
    if (_dragging) {
      // The finger owns the current position; the next build reaches the new
      // transform mode without restarting the gesture.
      return;
    }
    final target = _animationTarget;
    if (target != null && _controller.isAnimating) {
      _startAnimation(target, kind: _motionKind);
      return;
    }
    if (_controller.isAnimating) {
      _startAnimation(
        widget.open ? 1 : 0,
        kind: widget.open ? _DrawerMotion.enter : _DrawerMotion.exit,
      );
      return;
    }
    final settled = widget.open ? 1.0 : 0.0;
    if ((_controller.value - settled).abs() > 1e-6) {
      _controller.value = settled;
    }
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(PushDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open == widget.open) return;
    final target = widget.open ? 1.0 : 0.0;
    if (widget.open) {
      _rememberFocusBeforeOpen();
      _closingFromOpen = false;
    } else {
      _closingFromOpen = true;
    }
    _dragActive = false;
    _dragging = false;
    _staleDrag = false;
    _pendingExternalTarget = null;
    final kind = widget.open ? _DrawerMotion.enter : _DrawerMotion.exit;
    final alreadyMoving = _animationTarget == target && _controller.isAnimating;
    if (alreadyMoving) {
      _motionKind = kind;
    } else {
      _startAnimation(target, kind: kind);
    }
    if (!widget.open && _controller.value <= 1e-6) {
      _closingFromOpen = false;
      _scheduleFocusRestore();
    }
  }

  bool _isInside(BuildContext child, BuildContext ancestor) {
    if (child == ancestor) return true;
    var found = false;
    child.visitAncestorElements((element) {
      if (element == ancestor) {
        found = true;
        return false;
      }
      return true;
    });
    return found;
  }

  void _rememberFocusBeforeOpen() {
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || focused is FocusScopeNode) return;
    final focusedContext = focused.context;
    if (focusedContext == null) return;
    final drawerContext = _drawerKey.currentContext;
    if (drawerContext != null && _isInside(focusedContext, drawerContext)) {
      return;
    }
    _focusBeforeOpen = focused;
  }

  void _scheduleFocusRestore() {
    final remembered = _focusBeforeOpen;
    if (remembered == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _focusBeforeOpen != remembered) return;
      if (widget.open || _dragging || _controller.value > 1e-6) return;
      _focusBeforeOpen = null;
      if (!TickerMode.valuesOf(context).enabled) return;
      final rememberedContext = remembered.context;
      if (rememberedContext == null || !remembered.canRequestFocus) return;
      final current = FocusManager.instance.primaryFocus;
      var restore = current == null || current.context == null;
      if (!restore) {
        final currentContext = current.context!;
        final drawerContext = _drawerKey.currentContext;
        if (drawerContext != null && _isInside(currentContext, drawerContext)) {
          restore = true;
        }
        if (current is FocusScopeNode && _isInside(context, currentContext)) {
          restore = true;
        }
      }
      if (!restore) return;
      remembered.requestFocus();
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _controller.removeStatusListener(_onStatus);
    _controller.dispose();
    super.dispose();
  }

  PircMotionPolicy get _currentPolicy =>
      _policy ?? PircMotionPolicy.resolve(systemReduced: false);

  void _onStatus(AnimationStatus status) {
    final target = _animationTarget;
    if (target == null || _controller.isAnimating) return;
    if ((_controller.value - target).abs() > 1e-6) return;
    _animationTarget = null;
    if (!widget.open && _controller.value <= 1e-6) {
      _closingFromOpen = false;
      _scheduleFocusRestore();
    }
    if (mounted) setState(() {});
  }

  void _startAnimation(double target, {required _DrawerMotion kind}) {
    _motionKind = kind;
    _animationTarget = target;
    final policy = _currentPolicy;
    final (fullDuration, fullCurve) = switch (kind) {
      _DrawerMotion.enter => (PircMotion.pageIn, PircMotion.pageCurve),
      _DrawerMotion.exit => (PircMotion.pageOut, PircMotion.pageCurve),
      _DrawerMotion.cancel => (PircMotion.standard, PircMotion.ease),
    };
    final duration = policy.transition(fullDuration);
    final curve = policy.transitionCurve(fullCurve);
    final distance = (target - _controller.value).abs();
    _controller.stop();
    if (duration == Duration.zero || distance < 1e-6) {
      _controller.value = target;
      _animationTarget = null;
      return;
    }
    _controller.animateTo(target, duration: duration, curve: curve);
  }

  double _clampWidth(double requested, double maxWidth) {
    final cap = math.max(0.0, maxWidth - PircSize.drawerMinPageVisible);
    return requested.clamp(0.0, cap).toDouble();
  }

  bool _allowedForDrag(bool opening) {
    if (!_active) return false;
    if (MediaQuery.viewInsetsOf(context).bottom > 0) return false;
    if (widget.canDrag != null && !widget.canDrag!()) return false;
    if (opening) {
      if (widget.onOpen == null) return false;
      if (widget.canOpen != null && !widget.canOpen!()) return false;
    }
    return true;
  }

  bool _allowRootPointer(PointerDownEvent event) {
    if (_drawerWidth <= 0) return false;
    if (!widget.open) {
      final y = event.localPosition.dy;
      if (widget.openFrom != PushDrawerOpenFrom.page ||
          y < _listTop ||
          y > _listBottom ||
          !_allowedForDrag(true)) {
        return false;
      }
      _pointerOpening = true;
      return true;
    }
    if (!_allowedForDrag(false)) {
      _pointerOpening = false;
      return false;
    }
    _pointerOpening = false;
    return true;
  }

  bool _allowEdgePointer(PointerDownEvent _) {
    if (_drawerWidth <= 0 || widget.open) return false;
    if (widget.openFrom != PushDrawerOpenFrom.edge) return false;
    if (!_allowedForDrag(true)) return false;
    _pointerOpening = true;
    return true;
  }

  void _handleDown(DragDownDetails details) {
    _downLocal = details.localPosition;
  }

  void _handleStart(DragStartDetails details) {
    if (_dragActive || _staleDrag) return;
    final opening = _pointerOpening;
    if (opening) {
      if (widget.open) return;
    } else if (!widget.open) {
      return;
    }
    if (!_allowedForDrag(opening)) return;
    _dragActive = true;
    _dragging = true;
    _dragOpening = opening;
    _thresholdHaptic = false;
    _dragStartX = _downLocal.dx;
    _dragStartValue = _controller.value;
    _dragWidth = _drawerWidth;
    _dragMaxWidth = _maxWidth;
    _dragLayout = _layout;
    _staleDrag = false;
    _controller.stop();
    _animationTarget = null;
    _updateDrag(details.localPosition);
    if (mounted) setState(() {});
  }

  void _handleUpdate(DragUpdateDetails details) {
    if (!_dragActive || _staleDrag) return;
    if (!_allowedForDrag(_dragOpening)) {
      _rejectDrag();
      return;
    }
    _updateDrag(details.localPosition);
  }

  void _updateDrag(Offset localPosition) {
    if (!_dragActive || _staleDrag) return;
    final width = _dragWidth;
    if (width <= 0) return;
    final dx = localPosition.dx - _dragStartX;
    final next = (_dragStartValue + dx / width).clamp(0.0, 1.0).toDouble();
    if (!_thresholdHaptic) {
      final threshold = PircThresholds.gestureCommit;
      final crossed = _dragOpening ? next > threshold : (1 - next) > threshold;
      if (crossed) {
        _thresholdHaptic = true;
        PircHaptics.light(context);
      }
    }
    if ((next - _controller.value).abs() > 1e-9) {
      _controller.value = next;
    }
  }

  void _handleEnd(DragEndDetails details) {
    if (!_dragActive) return;
    final opening = _dragOpening;
    if (!_allowedForDrag(opening)) {
      _rejectDrag();
      return;
    }
    final progress = _controller.value;
    final velocity = details.primaryVelocity ?? 0;
    final commit = opening
        ? progress > PircThresholds.gestureCommit ||
              velocity > PircThresholds.gestureFling
        : (1 - progress) > PircThresholds.gestureCommit ||
              velocity < -PircThresholds.gestureFling;
    _dragActive = false;
    _dragging = false;
    _staleDrag = false;
    if (opening) {
      if (commit) {
        _startAnimation(1, kind: _DrawerMotion.enter);
        _expectExternalOpen(1);
        widget.onOpen?.call();
      } else {
        _startAnimation(0, kind: _DrawerMotion.cancel);
      }
    } else {
      if (commit) {
        _startAnimation(0, kind: _DrawerMotion.exit);
        _expectExternalOpen(0);
        widget.onClose();
      } else {
        _startAnimation(1, kind: _DrawerMotion.cancel);
      }
    }
    if (mounted) setState(() {});
  }

  void _expectExternalOpen(double target) {
    _pendingExternalTarget = target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_pendingExternalTarget != target) return;
      _pendingExternalTarget = null;
      final expectedOpen = target == 1;
      if (widget.open != expectedOpen) {
        _startAnimation(widget.open ? 1 : 0, kind: _DrawerMotion.cancel);
        if (mounted) setState(() {});
      }
    });
  }

  void _handleCancel() {
    if (!_dragActive) return;
    _rejectDrag();
  }

  void _rejectDrag() {
    if (!_dragActive && !_dragging) return;
    _dragActive = false;
    _dragging = false;
    _staleDrag = false;
    _pendingExternalTarget = null;
    _startAnimation(widget.open ? 1 : 0, kind: _DrawerMotion.cancel);
    if (mounted) setState(() {});
  }

  void _dismissOrCancel() {
    if (widget.open) {
      widget.onClose();
      return;
    }
    if (_dragActive || _dragging) {
      _dragActive = false;
      _dragging = false;
      _staleDrag = false;
      _pendingExternalTarget = null;
      _startAnimation(0, kind: _DrawerMotion.cancel);
      if (mounted) setState(() {});
    }
  }

  void _markStaleDrag() {
    if (!_dragging || _staleDrag) return;
    _staleDrag = true;
    _dragActive = false;
    _dragging = false;
    _pendingExternalTarget = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _staleDrag = false;
      _startAnimation(widget.open ? 1 : 0, kind: _DrawerMotion.cancel);
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    _active =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    final dragAllowed = _allowedForDrag(_dragOpening);
    if (_dragging && !dragAllowed) {
      _markStaleDrag();
    }
    final blocksPop = widget.open || _dragging || _controller.value > 0;
    return PopScope(
      canPop: !blocksPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _dismissOrCancel();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _dismissOrCancel,
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxWidth = constraints.maxWidth;
            final maxHeight = constraints.maxHeight;
            final layout = PircLayout.forWidth(maxWidth);
            final padding = MediaQuery.paddingOf(context);
            final requested = PushDrawer.widthFor(layout);
            final width = _clampWidth(requested, maxWidth);
            final listLeft =
                padding.left +
                (layout == PircLayout.compact ? 0 : layout.railWidth + 1);
            final listTop = padding.top;
            final bottomBar = layout == PircLayout.compact
                ? PircSize.tabBarHeight
                : 0.0;
            final listBottom = maxHeight - bottomBar - padding.bottom;
            _layout = layout;
            _maxWidth = maxWidth;
            _drawerWidth = width;
            _listLeft = listLeft;
            _listTop = listTop;
            _listBottom = listBottom;
            if (_dragging &&
                !_staleDrag &&
                (layout != _dragLayout ||
                    maxWidth != _dragMaxWidth ||
                    width != _dragWidth)) {
              _markStaleDrag();
            }
            final gestureSettings = MediaQuery.maybeGestureSettingsOf(context);
            return _dragDetector(
              acceptPointer: _allowRootPointer,
              gestureSettings: gestureSettings,
              child: ClipRect(
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) {
                    final shown = _controller.value.clamp(0.0, 1.0).toDouble();
                    return _buildScene(
                      context,
                      policy: policy,
                      width: width,
                      shown: shown,
                      gestureSettings: gestureSettings,
                    );
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  RawGestureDetector _dragDetector({
    required bool Function(PointerDownEvent) acceptPointer,
    required DeviceGestureSettings? gestureSettings,
    required Widget child,
  }) => RawGestureDetector(
    behavior: HitTestBehavior.translucent,
    gestures: <Type, GestureRecognizerFactory>{
      _PushDrawerDragGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<
            _PushDrawerDragGestureRecognizer
          >(() => _PushDrawerDragGestureRecognizer(debugOwner: this), (
            recognizer,
          ) {
            recognizer.acceptPointer = acceptPointer;
            recognizer.isOpening = () => _pointerOpening;
            recognizer.dragStartBehavior = DragStartBehavior.start;
            recognizer.gestureSettings = gestureSettings;
            recognizer.onDown = _handleDown;
            recognizer.onStart = _handleStart;
            recognizer.onUpdate = _handleUpdate;
            recognizer.onEnd = (details) {
              if (recognizer._cancelledByPointerCancel) {
                _handleCancel();
              } else {
                _handleEnd(details);
              }
            };
            recognizer.onCancel = _handleCancel;
          }),
    },
    child: child,
  );

  Widget _buildScene(
    BuildContext context, {
    required PircMotionPolicy policy,
    required double width,
    required double shown,
    required DeviceGestureSettings? gestureSettings,
  }) {
    final colors = PircColorTokens.of(context);
    final open = widget.open;
    final following = policy.moves || _dragging;
    final pageExcluded =
        open || _closingFromOpen || (_dragging && !_dragOpening);
    final pageSemanticsExcluded = pageExcluded || _dragging;
    final page = IgnorePointer(
      ignoring: pageSemanticsExcluded,
      child: ExcludeFocus(
        excluding: pageExcluded,
        child: ExcludeSemantics(
          excluding: pageSemanticsExcluded,
          child: widget.child,
        ),
      ),
    );

    final drawerInteractive =
        open &&
        _pendingExternalTarget != 0 &&
        !_closingFromOpen &&
        !(_dragging && !_dragOpening);
    final drawer = IgnorePointer(
      ignoring: !drawerInteractive,
      child: ExcludeSemantics(
        excluding: !drawerInteractive,
        child: ExcludeFocus(
          excluding: !drawerInteractive,
          child: Focus(
            autofocus: open,
            child: Material(
              key: _drawerKey,
              color: colors['surface.sidebar'],
              child: widget.drawer,
            ),
          ),
        ),
      ),
    );

    final drawerOffset = following ? width * (shown - 1) : 0.0;
    final drawerOpacity = following ? 1.0 : shown;
    final scrimLeft = drawerOffset + width;
    // One wrapper shape for every motion policy so changing the preference
    // never remounts the page or the drawer state.
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(key: const ValueKey('pirc-drawer-page'), child: page),
        if (shown > 0)
          Positioned(
            key: const ValueKey('pirc-drawer-scrim'),
            left: scrimLeft,
            top: 0,
            bottom: 0,
            right: 0,
            child: Semantics(
              button: true,
              label: widget.closeLabel,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: open ? widget.onClose : null,
                child: ColoredBox(
                  color: colors['scrim'].withValues(
                    alpha: colors['scrim'].a * shown,
                  ),
                ),
              ),
            ),
          ),
        if (shown > 0)
          Positioned(
            key: const ValueKey('pirc-drawer-panel'),
            left: 0,
            top: 0,
            bottom: 0,
            width: width,
            child: Transform.translate(
              offset: Offset(drawerOffset, 0),
              child: Opacity(
                opacity: drawerOpacity.clamp(0.0, 1.0),
                child: drawer,
              ),
            ),
          ),
        Positioned(
          key: const ValueKey('pirc-drawer-edge'),
          left: _listLeft,
          top: _listTop,
          width: PircThresholds.gestureEdge,
          height: math.max(0.0, _listBottom - _listTop),
          child: _dragDetector(
            acceptPointer: _allowEdgePointer,
            gestureSettings: gestureSettings,
            child: const SizedBox.expand(),
          ),
        ),
      ],
    );
  }
}

class _PushDrawerDragGestureRecognizer extends HorizontalDragGestureRecognizer {
  _PushDrawerDragGestureRecognizer({super.debugOwner});

  bool Function(PointerDownEvent event) acceptPointer = (_) => false;
  bool Function() isOpening = () => true;
  bool _cancelledByPointerCancel = false;

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerCancelEvent) {
      _cancelledByPointerCancel = true;
      try {
        super.handleEvent(event);
      } finally {
        _cancelledByPointerCancel = false;
      }
      return;
    }
    super.handleEvent(event);
  }

  /// The drawer gesture is a finger gesture; trackpad pan/zoom stays with the
  /// content under the pointer.
  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) => false;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (event is PointerDownEvent) {
      if (!acceptPointer(event)) return false;
    }
    return super.isPointerAllowed(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    if (globalDistanceMoved == 0) return false;
    final opening = isOpening();
    if (opening ? globalDistanceMoved <= 0 : globalDistanceMoved >= 0) {
      return false;
    }
    return super.hasSufficientGlobalDistanceToAccept(
      pointerDeviceKind,
      deviceTouchSlop,
    );
  }
}
