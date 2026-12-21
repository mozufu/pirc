part of 'adaptive_scaffold.dart';

/// Wraps a pane in a translucent gesture detector. It does not add an opaque
/// hit test layer: taps still reach children and only a rightward horizontal
/// drag that starts within [PircThresholds.gestureEdge] of the pane's left edge is
/// accepted. Child scrollables and selection gestures win their arena
/// normally.
class _PircEdgeBackDetector extends StatefulWidget {
  const _PircEdgeBackDetector({
    required this.paneWidth,
    required this.isEnabled,
    required this.onBegin,
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
    required this.child,
  });

  final double paneWidth;
  final bool Function() isEnabled;
  final bool Function() onBegin;
  final ValueChanged<double> onUpdate;
  final ValueChanged<double> onEnd;
  final VoidCallback onCancel;
  final Widget child;

  @override
  State<_PircEdgeBackDetector> createState() => _PircEdgeBackDetectorState();
}

class _PircEdgeBackDetectorState extends State<_PircEdgeBackDetector> {
  Offset _downLocal = Offset.zero;
  bool _active = false;
  bool _thresholdHaptic = false;

  void _handleDown(DragDownDetails details) {
    _downLocal = details.localPosition;
    _active = false;
    _thresholdHaptic = false;
  }

  void _handleStart(DragStartDetails details) {
    if (!widget.onBegin()) {
      _active = false;
      return;
    }
    _active = true;
    _thresholdHaptic = false;
    _report(details.localPosition);
  }

  void _handleUpdate(DragUpdateDetails details) {
    if (!_active) return;
    _report(details.localPosition);
  }

  void _handleEnd(DragEndDetails details) {
    if (!_active) return;
    _active = false;
    widget.onEnd(details.primaryVelocity ?? 0);
  }

  void _handleCancel() {
    if (!_active) return;
    _active = false;
    widget.onCancel();
  }

  void _report(Offset localPosition) {
    final width = widget.paneWidth;
    if (width <= 0) return;
    final progress = ((localPosition.dx - _downLocal.dx) / width)
        .clamp(0.0, 1.0)
        .toDouble();
    if (!_thresholdHaptic && progress > PircThresholds.gestureCommit) {
      _thresholdHaptic = true;
      PircHaptics.light(context);
    }
    widget.onUpdate(progress);
  }

  @override
  Widget build(BuildContext context) {
    final gestureSettings = MediaQuery.maybeGestureSettingsOf(context);
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        _PaneEdgeDragRecognizer:
            GestureRecognizerFactoryWithHandlers<_PaneEdgeDragRecognizer>(
              () => _PaneEdgeDragRecognizer(debugOwner: this),
              (recognizer) {
                recognizer
                  ..isEnabled = widget.isEnabled
                  ..dragStartBehavior = DragStartBehavior.start
                  ..gestureSettings = gestureSettings
                  ..onDown = _handleDown
                  ..onStart = _handleStart
                  ..onUpdate = _handleUpdate
                  ..onEnd = (details) {
                    if (recognizer._cancelledByPointerCancel) {
                      _handleCancel();
                    } else {
                      _handleEnd(details);
                    }
                  }
                  ..onCancel = _handleCancel;
              },
            ),
      },
      child: widget.child,
    );
  }
}

class _PaneEdgeDragRecognizer extends HorizontalDragGestureRecognizer {
  _PaneEdgeDragRecognizer({super.debugOwner});

  bool Function() isEnabled = _alwaysEnabled;
  static bool _alwaysEnabled() => true;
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

  /// The edge gesture is a finger gesture; trackpad pan/zoom stays with the
  /// content under the pointer (for example horizontal scrollables).
  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) => false;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (!isEnabled()) return false;
    if (event is PointerDownEvent) {
      final x = event.localPosition.dx;
      if (x < 0 || x > PircThresholds.gestureEdge) return false;
    }
    return super.isPointerAllowed(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    if (globalDistanceMoved <= 0) return false;
    return super.hasSufficientGlobalDistanceToAccept(
      pointerDeviceKind,
      deviceTouchSlop,
    );
  }
}
