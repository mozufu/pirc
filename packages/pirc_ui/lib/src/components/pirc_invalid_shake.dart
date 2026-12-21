import 'package:flutter/widgets.dart';

import '../motion.dart';
import '../tokens.g.dart';
import 'feedback_motion_visibility.dart';

/// Triggers an explicit-invalid shake on the nearest [PircInvalidShake].
///
/// The shake is a one-shot response to a rejected action, never a typing
/// effect: call [shake] once for each explicit invalid submission.
class PircInvalidShakeController extends ChangeNotifier {
  int _revision = 0;

  /// Increases on every [shake] call.
  int get revision => _revision;

  void shake() {
    _revision++;
    notifyListeners();
  }
}

/// F §5.10 invalid input feedback: horizontally shakes [child] 6 -> -6 -> -4
/// -> 3 -> 0 over [PircMotion.invalidShake] (300 ms) when [controller] fires.
///
/// The red border and error text are the caller's normal field state and are
/// shown at once in every motion mode. Under reduced motion only that border
/// and text remain, with no movement; motion off also leaves [child] at rest.
/// A new trigger replaces a running shake instead of stacking. Hidden,
/// off-screen and backgrounded widgets never tick and return at rest without
/// replaying the shake.
class PircInvalidShake extends StatefulWidget {
  const PircInvalidShake({
    super.key,
    required this.child,
    this.controller,
    this.transformKey = defaultTransformKey,
  });

  /// Default key on the [Transform] that carries the horizontal offset.
  static const defaultTransformKey = Key('pirc-invalid-shake');

  final Widget child;

  /// Fires a shake when notified. Without a controller the widget stays at
  /// rest.
  final PircInvalidShakeController? controller;

  /// Key on the [Transform] carrying the offset, for tests and capture
  /// harnesses.
  final Key? transformKey;

  @override
  State<PircInvalidShake> createState() => _PircInvalidShakeState();
}

class _PircInvalidShakeState extends State<PircInvalidShake>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: PircMotion.invalidShake,
    // The motion policy decides reduced/off explicitly; keep Flutter's own
    // disableAnimations shortcut from shortening a full-policy run.
    animationBehavior: AnimationBehavior.preserve,
  )..addListener(_onTick);

  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  bool _tickerEnabled = true;
  bool _appActive = true;
  bool _visibilityCheckScheduled = false;
  int _seenRevision = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appActive = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _attachController(widget.controller);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextPolicy = PircMotionPolicy.of(context);
    final nextTicker = TickerMode.valuesOf(context).enabled;
    final changed = nextPolicy != _policy || nextTicker != _tickerEnabled;
    _policy = nextPolicy;
    _tickerEnabled = nextTicker;
    if (changed && _controller.isAnimating) _settle();
  }

  @override
  void didUpdateWidget(covariant PircInvalidShake oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_onController);
      _attachController(widget.controller);
    }
  }

  void _attachController(PircInvalidShakeController? controller) {
    _seenRevision = controller?.revision ?? 0;
    controller?.addListener(_onController);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (active == _appActive) return;
    _appActive = active;
    if (!active) _settle();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller?.removeListener(_onController);
    _controller.dispose();
    super.dispose();
  }

  bool get _canAnimate =>
      _policy.isFull &&
      _tickerEnabled &&
      _appActive &&
      feedbackMotionIsVisible(context);

  void _onController() {
    final controller = widget.controller;
    if (controller == null || controller.revision == _seenRevision) return;
    _seenRevision = controller.revision;
    if (!mounted) return;
    if (!_canAnimate) {
      _settle();
      return;
    }
    _controller.stop();
    _controller.forward(from: 0);
  }

  void _onTick() {
    if (!_controller.isAnimating) return;
    if (!_canAnimate) {
      _settle();
      return;
    }
    if (_visibilityCheckScheduled) return;
    _visibilityCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityCheckScheduled = false;
      if (!mounted || !_controller.isAnimating) return;
      if (!_canAnimate) _settle();
    });
  }

  void _settle() {
    if (_controller.isAnimating) _controller.stop();
    if (_controller.value != 0) _controller.value = 0;
  }

  /// Linear keyframes from F §5.10: 0 -> 6 -> -6 -> -4 -> 3 -> 0.
  static double _offsetAt(double t) {
    final progress = t.clamp(0.0, 1.0);
    const values = <double>[0, 6, -6, -4, 3, 0];
    final scaled = progress * (values.length - 1);
    final index = scaled.floor().clamp(0, values.length - 2);
    final local = scaled - index;
    return values[index] + (values[index + 1] - values[index]) * local;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, child) {
      final dx = _policy.isFull ? _offsetAt(_controller.value) : 0.0;
      return Transform.translate(
        key: widget.transformKey,
        offset: Offset(dx, 0),
        child: child,
      );
    },
    child: widget.child,
  );
}
