import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Whether the width uses the wide, cross-fade page transition (landscape and
/// desktop) instead of the push/back transition with a retreating page.
bool pircRouteIsWide(double width) => width >= PircBreakpoints.landscape;

/// Push duration of a shared pirc page: 300 ms `enter` below 900, 150 ms
/// `fast` for the wide cross-fade; the policy turns it into a 150 ms fade
/// under reduced motion and zero when off.
Duration pircRouteForwardDuration(PircMotionPolicy policy, double width) {
  if (policy.isOff) return Duration.zero;
  return policy.transition(
    pircRouteIsWide(width) ? PircMotion.fast : PircMotion.enter,
  );
}

/// Pop duration of a shared pirc page: 200 ms `exit` below 900, 150 ms `fast`
/// for the wide cross-fade; 150 ms under reduced motion and zero when off.
Duration pircRouteReverseDuration(PircMotionPolicy policy, double width) {
  if (policy.isOff) return Duration.zero;
  return policy.transition(
    pircRouteIsWide(width) ? PircMotion.fast : PircMotion.exit,
  );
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
      _wide = pircRouteIsWide(page.width),
      super(settings: page);

  PircTransitionPage<T> get _page => settings as PircTransitionPage<T>;

  PircMotionPolicy _motion;
  bool _wide;
  AnimationController? _controller;
  PircMotionPolicy? _pendingMotion;
  double? _pendingWidth;
  bool _motionUpdateScheduled = false;
  bool _disposed = false;

  Duration _forward(PircMotionPolicy policy) => policy.isOff
      ? Duration.zero
      : policy.transition(_wide ? PircMotion.fast : PircMotion.enter);

  Duration _reverse(PircMotionPolicy policy) => policy.isOff
      ? Duration.zero
      : policy.transition(_wide ? PircMotion.fast : PircMotion.exit);

  @override
  Duration get transitionDuration => _forward(_motion);

  @override
  Duration get reverseTransitionDuration => _reverse(_motion);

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
    final wide = pircRouteIsWide(width);
    if (motion == _motion && wide == _wide) return;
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
    final wide = pircRouteIsWide(width);
    if (motion == _motion && wide == _wide) return;
    _motion = motion;
    _wide = wide;
    final controller = _controller;
    if (controller == null || _disposed) return;
    final forward = _forward(motion);
    final reverse = _reverse(motion);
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
    final animation = widget.animation;
    final secondary = widget.secondaryAnimation;
    final reversing = animation.status == AnimationStatus.reverse;
    final primaryRaw = animation.value.clamp(0.0, 1.0);
    final secondaryRaw = secondary.value.clamp(0.0, 1.0);
    final colors = PircColorTokens.of(context);
    final location = widget.location;

    double opacity = 1;
    double? slideX;
    if (motion.isOff) {
      opacity = reversing ? 0 : 1;
    } else if (wide) {
      final curve = motion.isFull ? PircMotion.ease : Curves.linear;
      opacity = curve.transform(primaryRaw);
    } else if (motion.isFull) {
      final curve = reversing ? PircMotion.exitCurve : PircMotion.enterCurve;
      final progress = curve.transform(primaryRaw);
      slideX = 1 - progress;
    } else {
      // Reduced motion: a 150 ms linear fade with no displacement.
      opacity = primaryRaw;
    }

    Widget content = widget.child;
    if (slideX != null) {
      content = FractionalTranslation(
        key: ValueKey('pirc-route-slide:$location'),
        translation: Offset(slideX, 0),
        child: content,
      );
    }
    content = Opacity(
      key: ValueKey('pirc-route-opacity:$location'),
      opacity: opacity,
      child: content,
    );

    if (!wide && !motion.isOff && secondaryRaw > 0) {
      final double progress;
      if (motion.isFull) {
        final curve = secondary.status == AnimationStatus.reverse
            ? PircMotion.exitCurve
            : PircMotion.enterCurve;
        progress = curve.transform(secondaryRaw);
        content = FractionalTranslation(
          key: ValueKey('pirc-route-retreat:$location'),
          translation: Offset(-PircGeometry.pageRetreatRatio * progress, 0),
          child: content,
        );
      } else {
        // Reduced motion keeps the fade of the scrim but does not retreat.
        progress = secondaryRaw;
      }
      final scrimColor = colors['scrim.push'];
      content = Stack(
        fit: StackFit.expand,
        children: [
          content,
          Positioned.fill(
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: ColoredBox(
                  key: ValueKey('pirc-route-scrim:$location'),
                  color: scrimColor.withValues(alpha: scrimColor.a * progress),
                ),
              ),
            ),
          ),
        ],
      );
    }

    final route = _route;
    final isCurrent = route?.isCurrent ?? true;
    final active =
        isCurrent && !reversing && widget.secondaryAnimation.isDismissed;
    if (!active) {
      content = ExcludeSemantics(
        excluding: true,
        child: ExcludeFocus(
          excluding: true,
          child: IgnorePointer(ignoring: true, child: content),
        ),
      );
    }
    return content;
  }
}
