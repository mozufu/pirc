import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Whether the width uses the wide, cross-fade page transition (landscape and
/// desktop) instead of the push/back transition with a retreating page.
bool pircRouteIsWide(double width) => width >= PircBreakpoints.landscape;

/// Push duration of a shared pirc page: 300 ms `enter` below 900, 150 ms
/// `fast` for the wide cross-fade; the policy turns it into a 150 ms fade
/// under reduced motion and zero when off.
Duration pircRouteForwardDuration(PircMotionPolicy policy, double width) =>
    _pircRouteDuration(policy, width, reverse: false);

/// Pop duration of a shared pirc page: 200 ms `exit` below 900, 150 ms `fast`
/// for the wide cross-fade; 150 ms under reduced motion and zero when off.
Duration pircRouteReverseDuration(PircMotionPolicy policy, double width) =>
    _pircRouteDuration(policy, width, reverse: true);

Duration _pircRouteDuration(
  PircMotionPolicy policy,
  double width, {
  required bool reverse,
}) {
  final full = pircRouteIsWide(width)
      ? PircMotion.fast
      : reverse
      ? PircMotion.exit
      : PircMotion.enter;
  return policy.transition(full);
}

/// Builds the shared page for a real route (`/settings`, `/me` and the
/// settings subpages) with the app's transition instead of a framework page
/// transition. The router keeps [GoRouterState.pageKey] and the location is
/// only used to name the transition widgets for tests.
Page<void> pircRoutePage({
  required BuildContext context,
  required GoRouterState state,
  required Widget child,
}) {
  final motion = PircMotionPolicy.of(context);
  final width = MediaQuery.sizeOf(context).width;
  return PircTransitionPage<void>(
    key: state.pageKey,
    restorationId: state.pageKey.value,
    motion: motion,
    width: width,
    location: state.uri.path,
    child: child,
  );
}

/// A [CustomTransitionPage] whose route listens for live motion policy and
/// width changes, so a change mid-transition finishes toward the latest state
/// (reduced motion becomes a 150 ms linear fade, off snaps to the end).
class PircTransitionPage<T> extends CustomTransitionPage<T> {
  PircTransitionPage({
    required super.child,
    required this.motion,
    required this.width,
    required this.location,
    super.key,
    super.restorationId,
  }) : super(
         transitionsBuilder: (context, animation, secondaryAnimation, child) =>
             PircRouteTransition(
               location: location,
               animation: animation,
               secondaryAnimation: secondaryAnimation,
               child: child,
             ),
         transitionDuration: pircRouteForwardDuration(motion, width),
         reverseTransitionDuration: pircRouteReverseDuration(motion, width),
       );

  final PircMotionPolicy motion;
  final double width;
  final String location;

  @override
  Route<T> createRoute(BuildContext context) => _PircTransitionRoute<T>(this);
}

class _PircTransitionRoute<T> extends PageRoute<T> {
  _PircTransitionRoute(PircTransitionPage<T> page)
    : _motion = page.motion,
      _width = page.width,
      super(settings: page);

  PircTransitionPage<T> get _page => settings as PircTransitionPage<T>;

  PircMotionPolicy _motion;
  double _width;
  bool _nextIsShared = false;
  bool get nextIsShared => _nextIsShared;
  AnimationController? _controller;
  PircMotionPolicy? _pendingMotion;
  double? _pendingWidth;
  bool _motionUpdateScheduled = false;
  bool _disposed = false;

  @override
  Duration get transitionDuration => pircRouteForwardDuration(_motion, _width);

  @override
  Duration get reverseTransitionDuration =>
      pircRouteReverseDuration(_motion, _width);

  @override
  Color? get barrierColor => _page.barrierColor;

  @override
  String? get barrierLabel => _page.barrierLabel;

  @override
  bool get barrierDismissible => _page.barrierDismissible;

  @override
  bool get maintainState => _page.maintainState;

  @override
  bool get fullscreenDialog => _page.fullscreenDialog;

  @override
  bool get opaque => _page.opaque;

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    _nextIsShared = nextRoute is _PircTransitionRoute;
    super.didChangeNext(nextRoute);
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: _page.child,
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _page.transitionsBuilder(context, animation, secondaryAnimation, child);

  @override
  AnimationController createAnimationController() {
    final controller = AnimationController(
      duration: transitionDuration,
      reverseDuration: reverseTransitionDuration,
      debugLabel: 'PircTransitionRoute',
      vsync: navigator!,
      // Reduced motion is our own 150 ms linear fade; the framework must not
      // shorten it to its 5 % disableAnimations scale.
      animationBehavior: AnimationBehavior.preserve,
    );
    _controller = controller;
    return controller;
  }

  /// Called from the transition widget when its live policy or width changes.
  void scheduleMotionSync(PircMotionPolicy motion, double width) {
    if (_disposed) return;
    if (motion == _motion &&
        pircRouteIsWide(width) == pircRouteIsWide(_width)) {
      return;
    }
    _pendingMotion = motion;
    _pendingWidth = width;
    if (_motionUpdateScheduled) return;
    _motionUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _motionUpdateScheduled = false;
      final nextMotion = _pendingMotion;
      final nextWidth = _pendingWidth;
      _pendingMotion = null;
      _pendingWidth = null;
      if (_disposed || nextMotion == null || nextWidth == null) return;
      _applyMotion(nextMotion, nextWidth);
    });
  }

  void _applyMotion(PircMotionPolicy motion, double width) {
    final wideChanged = pircRouteIsWide(width) != pircRouteIsWide(_width);
    if (motion == _motion && !wideChanged) return;
    _motion = motion;
    _width = width;
    final controller = _controller;
    if (controller == null || _disposed) return;
    final forward = transitionDuration;
    final reverse = reverseTransitionDuration;
    final animating =
        controller.isAnimating ||
        controller.status == AnimationStatus.forward ||
        controller.status == AnimationStatus.reverse;
    if (!animating) {
      controller.duration = forward;
      controller.reverseDuration = reverse;
      return;
    }
    final reversing = controller.status == AnimationStatus.reverse;
    final target = reversing ? 0.0 : 1.0;
    final distance = (target - controller.value).abs();
    controller.duration = forward;
    controller.reverseDuration = reverse;
    if (motion.isOff || distance == 0) {
      controller.stop();
      controller.value = target;
      return;
    }
    final source = reversing ? reverse : forward;
    final remaining = source * distance;
    if (remaining <= Duration.zero) {
      controller.stop();
      controller.value = target;
    } else if (reversing) {
      controller.animateBack(target, duration: remaining, curve: Curves.linear);
    } else {
      controller.animateTo(target, duration: remaining, curve: Curves.linear);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// The transition content of a shared pirc page.
///
/// Below 900 the entering page moves from the right over `enter` and the page
/// below retreats by [PircGeometry.pageRetreatRatio] under `scrim.push`; back
/// reverses over `exit`. At 900 and wider only the opacity cross-fades with
/// `fast`. Reduced motion keeps a 150 ms linear fade without displacement;
/// off shows the end state with no transition.
class PircRouteTransition extends StatefulWidget {
  const PircRouteTransition({
    super.key,
    required this.location,
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  final String location;
  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  @override
  State<PircRouteTransition> createState() => _PircRouteTransitionState();
}

class _PircRouteTransitionState extends State<PircRouteTransition> {
  _PircTransitionRoute? _route;
  final _primaryPresence = _PresenceTracker();
  final _secondaryPresence = _PresenceTracker();
  bool? _fullNarrow;

  /// The location this route was built with. The shell route keeps the same
  /// route while its tab path changes; keeping the wrapper keys stable keeps
  /// the tab branches mounted instead of re-inflating the whole shell (and
  /// rebuilding hidden tabs) on every tab switch.
  late final String _location = widget.location;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    _route = route is _PircTransitionRoute ? route : null;
    _route?.scheduleMotionSync(
      PircMotionPolicy.of(context),
      MediaQuery.sizeOf(context).width,
    );
  }

  @override
  Widget build(BuildContext context) {
    final motion = PircMotionPolicy.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final wide = pircRouteIsWide(width);
    final fullNarrow = !wide && motion.isFull;
    if (fullNarrow != _fullNarrow) {
      _fullNarrow = fullNarrow;
      if (fullNarrow) {
        _primaryPresence.reset();
        _secondaryPresence.reset();
      }
    }

    final animation = widget.animation;
    final secondary = widget.secondaryAnimation;
    final reversing = animation.status == AnimationStatus.reverse;
    final primaryRaw = animation.value.clamp(0.0, 1.0);
    final secondaryRaw = secondary.value.clamp(0.0, 1.0);
    final location = _location;

    double opacity = 1;
    double slideX = 0;
    double retreatX = 0;
    double scrimProgress = 0;
    if (motion.isOff) {
      opacity = reversing ? 0 : 1;
    } else if (wide) {
      final curve = motion.isFull ? PircMotion.ease : Curves.linear;
      opacity = curve.transform(primaryRaw);
    } else if (motion.isFull) {
      final presence = _primaryPresence.update(
        raw: primaryRaw,
        status: animation.status,
        enterCurve: PircMotion.enterCurve,
        exitCurve: PircMotion.exitCurve,
      );
      slideX = 1 - presence;
    } else {
      // Reduced motion: a 150 ms linear fade with no displacement.
      opacity = primaryRaw;
    }

    final route = _route;
    final sharedNext =
        (route?.nextIsShared ?? false) &&
        !widget.secondaryAnimation.isDismissed;
    if (fullNarrow) {
      final presence = _secondaryPresence.update(
        raw: secondaryRaw,
        status: secondary.status,
        enterCurve: PircMotion.enterCurve,
        exitCurve: PircMotion.exitCurve,
      );
      if (sharedNext) {
        retreatX = -PircGeometry.pageRetreatRatio * presence;
        scrimProgress = presence;
      }
    } else if (!wide && motion.isReduced && sharedNext) {
      scrimProgress = secondaryRaw;
    }

    final colors = PircColorTokens.of(context);
    final scrimColor = colors['scrim.push'];
    final isCurrent = route?.isCurrent ?? true;
    final active =
        isCurrent && !reversing && widget.secondaryAnimation.isDismissed;

    // Keep the wrapper tree stable across every state: changing motion, width
    // or secondary animation only updates properties, never replacing the
    // subtree under the route (so drafts, focus and scroll positions stay).
    Widget content = Opacity(
      key: ValueKey('pirc-route-opacity:$location'),
      opacity: opacity,
      child: widget.child,
    );
    content = FractionalTranslation(
      key: ValueKey('pirc-route-slide:$location'),
      translation: Offset(slideX, 0),
      child: content,
    );
    content = FractionalTranslation(
      key: ValueKey('pirc-route-retreat:$location'),
      translation: Offset(retreatX, 0),
      child: content,
    );
    content = Stack(
      fit: StackFit.expand,
      children: [
        content,
        Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: ColoredBox(
                key: ValueKey('pirc-route-scrim:$location'),
                color: scrimColor.withValues(
                  alpha: scrimColor.a * scrimProgress.clamp(0.0, 1.0),
                ),
              ),
            ),
          ),
        ),
      ],
    );
    content = ExcludeSemantics(
      excluding: !active,
      child: IgnorePointer(ignoring: !active, child: content),
    );
    return content;
  }
}

/// Maps a route controller's raw value to how much of the route is still
/// present, keeping the visual position continuous when the direction flips
/// mid-transition. Normal pushes use `enter` over elapsed time; normal pops
/// use `exit` over elapsed time, so the 200 ms exit starts slowly.
class _PresenceTracker {
  bool _initialized = false;
  bool _reversing = false;
  double _anchorRaw = 0;
  double _anchorPresence = 0;
  double _lastRaw = 0;
  double _lastPresence = 0;

  void reset() => _initialized = false;

  double update({
    required double raw,
    required AnimationStatus status,
    required Curve enterCurve,
    required Curve exitCurve,
  }) {
    final reversing =
        status == AnimationStatus.reverse ||
        status == AnimationStatus.dismissed;
    if (!_initialized) {
      _initialized = true;
      _reversing = reversing;
      _anchorRaw = reversing ? 1 : 0;
      _anchorPresence = reversing ? 1 : 0;
      _lastRaw = raw;
      _lastPresence = _anchorPresence;
    } else if (reversing != _reversing) {
      _anchorRaw = _lastRaw;
      _anchorPresence = _lastPresence;
      _reversing = reversing;
    }
    final double presence;
    if (reversing) {
      final span = _anchorRaw;
      final elapsed = span <= 0
          ? 1.0
          : ((_anchorRaw - raw) / span).clamp(0.0, 1.0);
      presence = _anchorPresence * (1 - exitCurve.transform(elapsed));
    } else {
      final span = 1 - _anchorRaw;
      final elapsed = span <= 0
          ? 1.0
          : ((raw - _anchorRaw) / span).clamp(0.0, 1.0);
      presence =
          _anchorPresence +
          (1 - _anchorPresence) * enterCurve.transform(elapsed);
    }
    _lastRaw = raw;
    _lastPresence = presence;
    return presence.clamp(0.0, 1.0);
  }
}
