import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Both editors use the same root navigator and respect the app motion setting.
Future<T?> pushPotEditor<T>(BuildContext context, String name, Widget page) {
  final policy = PircMotionPolicy.of(context);
  return Navigator.of(context, rootNavigator: true).push<T>(
    PageRouteBuilder<T>(
      settings: RouteSettings(name: name),
      fullscreenDialog: true,
      transitionDuration: policy.isOff
          ? Duration.zero
          : policy.moves
          ? PircMotion.enter
          : PircMotion.fast,
      reverseTransitionDuration: policy.isOff
          ? Duration.zero
          : policy.moves
          ? PircMotion.exit
          : PircMotion.fast,
      pageBuilder: (_, _, _) => page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (policy.isOff) return child;
        if (!policy.moves) {
          return FadeTransition(opacity: animation, child: child);
        }
        final curved = animation.drive(
          CurveTween(
            curve: animation.status == AnimationStatus.reverse
                ? PircMotion.exitCurve
                : PircMotion.enterCurve,
          ),
        );
        return SlideTransition(
          position: Tween(
            begin: const Offset(0, 0.04),
            end: Offset.zero,
          ).animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        );
      },
    ),
  );
}
