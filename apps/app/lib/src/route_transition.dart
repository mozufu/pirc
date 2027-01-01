import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Whether the width uses the wide, cross-fade page transition (landscape and
/// desktop) instead of the push/back transition with a retreating page.
bool pircRouteIsWide(double width) => width >= PircBreakpoints.landscape;

/// Builds the shared page for a route of the router, with the app's transition
/// instead of a framework page transition. The router keeps [GoRouterState.pageKey] and the location is
/// only used to name the transition widgets for tests.
Page<void> pircRoutePage({
  required BuildContext context,
  required GoRouterState state,
  required Widget child,
}) {
  final motion = PircMotionPolicy.of(context);
  return PircTransitionPage<void>(
    key: state.pageKey,
    restorationId: state.pageKey.value,
    motion: motion,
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
         transitionDuration: PircTransition.page.duration(motion.level),
         reverseTransitionDuration: PircTransition.page.duration(
           motion.level,
           reverse: true,
         ),
       );

  final PircMotionPolicy motion;
  final String location;

  @override
  Route<T> createRoute(BuildContext context) => _PircTransitionRoute<T>(this);
}

/// Opens [page] over everything, without an address of its own, with the same
/// movement as the routes of the router.
Future<T?> pushPircPage<T>(
  BuildContext context,
  String name,
  Widget page, {
  bool rootNavigator = true,
  bool fullscreenDialog = false,
}) => Navigator.of(context, rootNavigator: rootNavigator).push<T>(
  _PircTransitionRoute<T>.pageless(
    name: name,
    content: page,
    motion: PircMotionPolicy.of(context),
    fullscreenDialog: fullscreenDialog,
  ),
);

class _PircTransitionRoute<T> extends PageRoute<T> {
  _PircTransitionRoute(PircTransitionPage<T> page)
    : _motion = page.motion,
      _content = null,
      super(settings: page);

  _PircTransitionRoute.pageless({
    required String name,
    required Widget this._content,
    required this._motion,
    super.fullscreenDialog,
  }) : super(settings: RouteSettings(name: name));

  PircTransitionPage<T>? get _page => switch (settings) {
    final PircTransitionPage<T> page => page,
    _ => null,
  };

  /// What a route without a [_page] shows.
  final Widget? _content;

  PircMotionPolicy _motion;
  bool _nextIsShared = false;
  bool get nextIsShared => _nextIsShared;
  AnimationController? _controller;
  PircMotionPolicy? _pendingMotion;
  bool _motionUpdateScheduled = false;
  bool _disposed = false;

  @override
  Duration get transitionDuration =>
      PircTransition.page.duration(_motion.level);

  @override
  Duration get reverseTransitionDuration =>
      PircTransition.page.duration(_motion.level, reverse: true);

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  bool get fullscreenDialog =>
      _page?.fullscreenDialog ?? super.fullscreenDialog;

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
    child: _page?.child ?? _content!,
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => PircRouteTransition(
    location: _page?.location ?? settings.name!,
    animation: animation,
    secondaryAnimation: secondaryAnimation,
    child: child,
  );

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

  /// Called from the transition widget when its live policy changes.
  void scheduleMotionSync(PircMotionPolicy motion) {
    if (_disposed || motion == _motion) return;
    _pendingMotion = motion;
    if (_motionUpdateScheduled) return;
    _motionUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _motionUpdateScheduled = false;
      final nextMotion = _pendingMotion;
      _pendingMotion = null;
      if (_disposed || nextMotion == null) return;
      _applyMotion(nextMotion);
    });
  }

  void _applyMotion(PircMotionPolicy motion) {
    if (motion == _motion) return;
    _motion = motion;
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
/// Below 900 the entering page moves in from the right ([PircTransition.page])
/// and the page below retreats by [PircGeometry.pageRetreatRatio] under
/// `scrim.push`; back goes the same way. At 900 and wider only the opacity
/// cross-fades. Reduced motion keeps a 150 ms linear fade without displacement;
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
    _route?.scheduleMotionSync(PircMotionPolicy.of(context));
  }

  @override
  Widget build(BuildContext context) {
    final motion = PircMotionPolicy.of(context);
    final width = MediaQuery.widthOf(context);
    final wide = pircRouteIsWide(width);
    final fullNarrow = !wide && motion.isFull;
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
      final curve = motion.isFull ? PircMotion.pageCurve : Curves.linear;
      opacity = curve.transform(primaryRaw);
    } else if (motion.isFull) {
      slideX = 1 - PircMotion.pageCurve.transform(primaryRaw);
    } else {
      // Reduced motion: a 150 ms linear fade with no displacement.
      opacity = primaryRaw;
    }

    final route = _route;
    final sharedNext =
        (route?.nextIsShared ?? false) &&
        !widget.secondaryAnimation.isDismissed;
    if (fullNarrow && sharedNext) {
      final presence = PircMotion.pageCurve.transform(secondaryRaw);
      retreatX = -PircGeometry.pageRetreatRatio * presence;
      scrimProgress = presence;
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
