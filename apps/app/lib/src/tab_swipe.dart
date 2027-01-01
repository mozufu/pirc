import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Where a swipe between the tabs stands. The tab branches follow it: the
/// page under the finger moves by [dx] and its neighbour comes in beside it.
class TabSwipe extends ChangeNotifier {
  int? _from;
  double _dx = 0;
  double _width = 0;
  int _last = 0;
  bool _disposed = false;

  /// The neighbour that shows beside the dragged page, kept until the pages
  /// stand still.
  final ValueNotifier<int?> neighbour = ValueNotifier(null);

  /// The tab under the finger; null while nothing is dragged.
  int? get from => _from;
  double get dx => _dx;
  double get width => _width;

  /// How far [index] stands from its place, or null when it does not show.
  double? offsetOf(int index) {
    final from = _from;
    if (from == null) return null;
    if (index == from) return _dx;
    if (_dx == 0 || index != from + (_dx < 0 ? 1 : -1)) return null;
    return _dx + (index - from) * _width;
  }

  void begin(int from, {required double width, required int count}) {
    _from = from;
    _dx = 0;
    _width = width;
    _last = count - 1;
    neighbour.value = null;
    notifyListeners();
  }

  void move(double delta) {
    final from = _from;
    if (from == null) return;
    _dx = (_dx + delta).clamp(
      from == _last ? 0.0 : -_width,
      from == 0 ? 0.0 : _width,
    );
    if (_dx != 0) neighbour.value = from + (_dx < 0 ? 1 : -1);
    notifyListeners();
  }

  /// The tab to open when the finger lifts with [velocity]; null to go back.
  int? targetFor(double velocity) {
    final from = _from;
    if (from == null || _dx == 0) return null;
    final step = _dx < 0 ? 1 : -1;
    final along = -velocity * step;
    final passed = _dx.abs() > _width * PircThresholds.gestureCommit;
    final flung = along > PircThresholds.gestureFling;
    final back = along < -PircThresholds.gestureFling;
    return (passed && !back) || flung ? from + step : null;
  }

  /// The finger is off: the pages move on by themselves.
  void release() {
    if (_from == null || _disposed) return;
    _from = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    neighbour.dispose();
    super.dispose();
  }
}

class TabSwipeScope extends StatelessWidget {
  const TabSwipeScope({
    super.key,
    required this.swipe,
    required this.count,
    required this.child,
  });

  final TabSwipe swipe;
  final int count;
  final Widget child;

  static TabSwipeScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TabSwipeInherited>()?.scope;

  /// The tab that comes in beside the finger. Rebuilds [context] only when
  /// this changes, not with each movement.
  static int? neighbourOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_TabSwipeNeighbour>()
      ?.notifier
      ?.value;

  @override
  Widget build(BuildContext context) => _TabSwipeInherited(
    scope: this,
    child: _TabSwipeNeighbour(notifier: swipe.neighbour, child: child),
  );
}

class _TabSwipeNeighbour extends InheritedNotifier<ValueNotifier<int?>> {
  const _TabSwipeNeighbour({required super.notifier, required super.child});
}

class _TabSwipeInherited extends InheritedWidget {
  const _TabSwipeInherited({required this.scope, required super.child});

  final TabSwipeScope scope;

  @override
  bool updateShouldNotify(_TabSwipeInherited oldWidget) =>
      scope.swipe != oldWidget.scope.swipe ||
      scope.count != oldWidget.scope.count;
}

/// Takes a finger's sideways drag on the root page of tab [index] to the
/// neighbouring tab. Whatever scrolls sideways in [child] keeps its own drags,
/// and so does the drawer, left of the first tab.
class TabSwipeDetector extends StatefulWidget {
  const TabSwipeDetector({
    super.key,
    required this.index,
    required this.canStart,
    required this.onSelect,
    required this.child,
  });

  final int index;

  /// Asked when a finger goes down and while it drags.
  final bool Function() canStart;
  final ValueChanged<int> onSelect;
  final Widget child;

  @override
  State<TabSwipeDetector> createState() => _TabSwipeDetectorState();
}

class _TabSwipeDetectorState extends State<TabSwipeDetector> {
  TabSwipe? _swipe;
  int _count = 0;
  bool _dragging = false;
  bool _told = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = TabSwipeScope.maybeOf(context);
    _swipe = scope?.swipe;
    _count = scope?.count ?? 0;
  }

  @override
  void dispose() {
    if (_dragging) {
      final swipe = _swipe;
      WidgetsBinding.instance.addPostFrameCallback((_) => swipe?.release());
    }
    super.dispose();
  }

  void _start(DragStartDetails details) {
    final width = context.size?.width ?? 0;
    if (width <= 0 || !widget.canStart()) return;
    _dragging = true;
    _told = false;
    _swipe!.begin(widget.index, width: width, count: _count);
  }

  void _update(DragUpdateDetails details) {
    if (!_dragging) return;
    if (!widget.canStart()) return _cancel();
    final swipe = _swipe!..move(details.primaryDelta ?? 0);
    if (!_told && swipe.dx.abs() > swipe.width * PircThresholds.gestureCommit) {
      _told = true;
      PircHaptics.light(context);
    }
  }

  void _end(DragEndDetails details) {
    if (!_dragging) return;
    if (!widget.canStart()) return _cancel();
    _dragging = false;
    final swipe = _swipe!;
    final target = swipe.targetFor(details.primaryVelocity ?? 0);
    swipe.release();
    if (target != null) widget.onSelect(target);
  }

  void _cancel() {
    if (!_dragging) return;
    _dragging = false;
    _swipe!.release();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.translucent,
    excludeFromSemantics: true,
    gestures: {
      _TabDragRecognizer:
          GestureRecognizerFactoryWithHandlers<_TabDragRecognizer>(
            () => _TabDragRecognizer(debugOwner: this),
            (recognizer) => recognizer
              // Also where nothing else wants the finger.
              ..onlyAcceptDragOnThreshold = true
              ..canStart = (() => _swipe != null && widget.canStart())
              ..hasPrevious = widget.index > 0
              ..hasNext = widget.index < _count - 1
              ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
              ..onStart = _start
              ..onUpdate = _update
              ..onEnd = ((details) =>
                  recognizer.pointerCancelled ? _cancel() : _end(details))
              ..onCancel = _cancel,
          ),
    },
    child: widget.child,
  );
}

class _TabDragRecognizer extends HorizontalDragGestureRecognizer {
  _TabDragRecognizer({super.debugOwner})
    : super(
        supportedDevices: {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
        },
      );

  bool Function() canStart = () => false;
  bool hasPrevious = false;
  bool hasNext = false;
  bool pointerCancelled = false;

  @override
  void handleEvent(PointerEvent event) {
    pointerCancelled = event is PointerCancelEvent;
    super.handleEvent(event);
    pointerCancelled = false;
  }

  @override
  bool isPointerAllowed(PointerEvent event) =>
      (event is! PointerDownEvent || canStart()) &&
      super.isPointerAllowed(event);

  /// A drag towards no tab belongs to whoever else wants it.
  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) =>
      (globalDistanceMoved > 0 ? hasPrevious : hasNext) &&
      super.hasSufficientGlobalDistanceToAccept(
        pointerDeviceKind,
        deviceTouchSlop,
      );
}
