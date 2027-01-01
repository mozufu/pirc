import 'dart:async';

import 'package:flutter/material.dart';

import 'components/pirc_form_dialog.dart';
import 'motion.dart';
import 'tokens.g.dart';

/// How what opens over the app comes in and goes out: the one table.
///
/// Everything takes [PircMotion.pageIn] to come in and [PircMotion.pageOut] to
/// go out, along the same path and with the even [PircMotion.pageCurve].
/// Reduced motion leaves a fade of 150 ms, and off leaves nothing.
enum PircTransition {
  /// A full page slides in from the right, over the page below, which moves
  /// back a little. Where the window is wide it fades.
  page,

  /// A sheet slides up from the bottom by its own height, solid on its way.
  sheet,

  /// A dialog fades with a slight scale around its middle. A form that fills
  /// a phone comes in as a [page].
  dialog,

  /// A menu fades with a slight scale out of what it belongs to.
  menu,

  /// A picture on the whole screen fades: a scale would show its edges.
  viewer,

  /// A tab follows the finger, or fades.
  tab;

  Duration duration(PircMotionLevel level, {bool reverse = false}) =>
      PircMotionPolicy(
        level,
      ).transition(reverse ? PircMotion.pageOut : PircMotion.pageIn);
}

/// The size a dialog or menu comes in with.
const double pircOverlayScale = 0.96;

/// A route over the page that moves as its [transition] says, and follows a
/// change of the motion setting while it does.
mixin PircOverlayRoute<T> on ModalRoute<T> {
  PircTransition get transition;

  /// The movement in the window of [context].
  PircTransition transitionIn(BuildContext context) => transition;

  /// The motion level when the route is pushed.
  PircMotionLevel get initialLevel;
  late PircMotionLevel _level = initialLevel;

  /// The point, in the overlay, that a menu grows from.
  Offset? get transitionOrigin => null;

  @override
  Duration get transitionDuration => transition.duration(_level);

  @override
  Duration get reverseTransitionDuration =>
      transition.duration(_level, reverse: true);

  @override
  Curve get barrierCurve =>
      _level == PircMotionLevel.full ? PircMotion.pageCurve : Curves.linear;

  @override
  AnimationController createAnimationController() => AnimationController(
    duration: transitionDuration,
    reverseDuration: reverseTransitionDuration,
    debugLabel: '$runtimeType',
    vsync: navigator!,
    // Reduced motion is our own 150 ms linear fade, not the framework's
    // shortened controller duration for platform disableAnimations.
    animationBehavior: AnimationBehavior.preserve,
  );

  void _syncMotion(PircMotionLevel level) {
    if (level == _level) return;
    _level = level;
    final c = controller;
    if (c == null) return;
    c.duration = transitionDuration;
    c.reverseDuration = reverseTransitionDuration;
    final target = switch (c.status) {
      AnimationStatus.forward => 1.0,
      AnimationStatus.reverse => 0.0,
      _ => c.value,
    };
    final distance = (target - c.value).abs();
    if (level == PircMotionLevel.off) {
      c.value = target;
    } else if (distance > 0) {
      // Only what is left of the way takes its time.
      unawaited(
        target == 1
            ? c.animateTo(1, duration: transitionDuration * distance)
            : c.animateBack(0, duration: reverseTransitionDuration * distance),
      );
    }
    changedInternalState();
  }

  /// Slides [sheet], what the route shows without the space around it, by its
  /// own height: a low sheet moves from the first frame on, as a high one does.
  Widget sliding(Animation<double> animation, Widget sheet) => AnimatedBuilder(
    animation: animation,
    child: sheet,
    builder: (context, child) => FractionalTranslation(
      translation: Offset(
        0,
        _level == PircMotionLevel.full
            ? 1 - PircMotion.pageCurve.transform(animation.value.clamp(0, 1))
            : 0,
      ),
      child: child,
    ),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => PircOverlayTransition(
    animation: animation,
    transition: transitionIn(context),
    initialLevel: _level,
    onLevelChanged: _syncMotion,
    origin: transitionOrigin,
    child: child,
  );
}

/// The movement of a [PircTransition] over the page, for the live
/// [PircMotionPolicy].
class PircOverlayTransition extends StatefulWidget {
  const PircOverlayTransition({
    super.key,
    required this.animation,
    required this.transition,
    required this.initialLevel,
    required this.onLevelChanged,
    this.origin,
    required this.child,
  });

  final Animation<double> animation;
  final PircTransition transition;
  final PircMotionLevel initialLevel;
  final ValueChanged<PircMotionLevel> onLevelChanged;

  /// The point, in the overlay, that the child grows from; its middle if null.
  final Offset? origin;
  final Widget child;

  @override
  State<PircOverlayTransition> createState() => _PircOverlayTransitionState();
}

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
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.animation,
    child: widget.child,
    builder: (context, child) {
      final raw = widget.animation.value.clamp(0.0, 1.0);
      final shown = switch (_level) {
        PircMotionLevel.full => PircMotion.pageCurve.transform(raw),
        PircMotionLevel.reduced => raw,
        PircMotionLevel.off => 1.0,
      };
      Widget moved = child!;
      if (_level == PircMotionLevel.full) {
        switch (widget.transition) {
          case PircTransition.dialog || PircTransition.menu:
            final scale = pircOverlayScale + (1 - pircOverlayScale) * shown;
            final origin = widget.origin;
            moved = Transform(
              transform: Matrix4.diagonal3Values(scale, scale, 1),
              alignment: origin == null ? Alignment.center : null,
              origin: origin,
              child: child,
            );
          case PircTransition.page:
            // Solid on its way, as it covers what is below.
            return _leaving(
              FractionalTranslation(
                translation: Offset(1 - shown, 0),
                child: child,
              ),
            );
          case PircTransition.sheet ||
              PircTransition.viewer ||
              PircTransition.tab:
            break;
        }
      }
      return _leaving(
        Opacity(
          key: const ValueKey('pirc-overlay-opacity'),
          // A sheet slides inside its route, see [PircOverlayRoute.sliding].
          opacity:
              _level == PircMotionLevel.full &&
                  widget.transition == PircTransition.sheet
              ? 1
              : shown,
          child: moved,
        ),
      );
    },
  );

  /// Nothing that goes out can be pressed or read any more.
  Widget _leaving(Widget child) {
    final leaves = widget.animation.status == AnimationStatus.reverse;
    return ExcludeSemantics(
      excluding: leaves,
      child: IgnorePointer(ignoring: leaves, child: child),
    );
  }
}

/// Shows a dialog as [showDialog] does, with the app's own movement. A [form]
/// is a [PircFormDialog], which slides in where it fills the page.
Future<T?> showPircDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool form = false,
  Color? barrierColor,
  RouteSettings? routeSettings,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  return navigator.push<T>(
    _PircDialogRoute<T>(
      form: form,
      initialLevel: PircMotionPolicy.of(context).level,
      barrierDismissible: barrierDismissible,
      barrierColor:
          barrierColor ??
          DialogTheme.of(context).barrierColor ??
          Theme.of(context).dialogTheme.barrierColor ??
          Colors.black54,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      settings: routeSettings,
      pageBuilder: (_, _, _) =>
          SafeArea(child: themes.wrap(Builder(builder: builder))),
    ),
  );
}

class _PircDialogRoute<T> extends RawDialogRoute<T> with PircOverlayRoute<T> {
  _PircDialogRoute({
    required this.form,
    required this.initialLevel,
    required super.pageBuilder,
    super.barrierColor,
    super.barrierDismissible,
    super.barrierLabel,
    super.settings,
  });

  final bool form;

  @override
  final PircMotionLevel initialLevel;

  @override
  PircTransition get transition => PircTransition.dialog;

  @override
  PircTransition transitionIn(BuildContext context) =>
      form &&
          PircFormDialog.fills(
            MediaQuery.paddingOf(
              context,
            ).deflateSize(MediaQuery.sizeOf(context)),
          )
      ? PircTransition.page
      : transition;
}

/// Opens [page], which shows a picture on the whole screen.
Future<T?> pushPircViewer<T>(BuildContext context, String name, Widget page) =>
    Navigator.of(context, rootNavigator: true).push<T>(
      _PircViewerRoute<T>(
        initialLevel: PircMotionPolicy.of(context).level,
        content: page,
        settings: RouteSettings(name: name),
      ),
    );

class _PircViewerRoute<T> extends PageRoute<T> with PircOverlayRoute<T> {
  _PircViewerRoute({
    required this.initialLevel,
    required this.content,
    super.settings,
  }) : super(fullscreenDialog: true);

  final Widget content;

  @override
  final PircMotionLevel initialLevel;

  @override
  PircTransition get transition => PircTransition.viewer;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(scopesRoute: true, explicitChildNodes: true, child: content);
}
