import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../motion.dart';
import '../tokens.g.dart';

/// A tab count badge that follows the real count without replaying on rebuilds.
///
/// A badge that appears pops lightly from 0.4 to 1.12 to 1 over
/// [PircMotion.badgePop] (`spring`); a changed number rolls up from 70% below
/// over [PircMotion.badgeRoll] (`enter`). The visual pill is drawn around
/// [child] and starts at its top-right corner, so a longer count grows away
/// from the icon. Only the pill animates: the icon itself stays steady.
///
/// Under reduced motion the scale and slide are skipped, keeping a 150 ms
/// linear fade. With motion off the new count appears immediately. Switching
/// the policy midway finishes at the current target without replaying.
class PircTabBadge extends StatefulWidget {
  const PircTabBadge({
    super.key,
    required this.count,
    required this.child,
    this.iconSize = PircSize.iconBar,
    this.badgeSize,
    this.ringColor,
  });

  /// Unread count shown on the tab; null or 0 hides the badge.
  final int? count;

  /// The icon the badge sits on. Layout size is [iconSize] square.
  final Widget child;

  /// Logical size of [child], used to anchor the pill at its top-right.
  final double iconSize;

  /// Optional optical size override for the pill; defaults to the theme's
  /// badge size.
  final double? badgeSize;

  /// The color behind the tab, drawn as a thin ring that keeps the pill apart
  /// from the icon's strokes; null draws none.
  final Color? ringColor;

  @override
  State<PircTabBadge> createState() => _PircTabBadgeState();
}

class _PircTabBadgeState extends State<PircTabBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pop;

  PircMotionPolicy? _policy;

  @override
  void initState() {
    super.initState();
    _pop = AnimationController(
      vsync: this,
      duration: PircMotion.badgePop,
      value: 1,
      animationBehavior: AnimationBehavior.preserve,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    final previous = _policy;
    _policy = policy;
    if (previous != null && previous != policy && _pop.isAnimating) {
      // A preference change shows the latest fact; never catch up a pop.
      _pop.stop();
      _pop.value = 1;
    }
  }

  @override
  void didUpdateWidget(PircTabBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasVisible = (oldWidget.count ?? 0) > 0;
    final visible = (widget.count ?? 0) > 0;
    if (!wasVisible && visible) {
      final policy = _policy ?? PircMotionPolicy.resolve(systemReduced: false);
      final duration = policy.moves
          ? PircMotion.badgePop
          : policy.transition(PircMotion.badgePop);
      if (duration == Duration.zero) {
        _pop.stop();
        _pop.value = 1;
      } else {
        _pop.duration = duration;
        _pop.forward(from: 0);
      }
    } else if (wasVisible && !visible) {
      _pop.stop();
      _pop.value = 1;
    }
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  String get _label {
    final count = widget.count ?? 0;
    return count > 99 ? '99+' : '$count';
  }

  double _popScale(double t) {
    if (t <= 0) return 0.4;
    if (t >= 1) return 1;
    if (t <= 0.7) {
      return 0.4 + (1.12 - 0.4) * PircMotion.springCurve.transform(t / 0.7);
    }
    final settle = PircMotion.springCurve.transform((t - 0.7) / 0.3);
    return 1.12 + (1 - 1.12) * settle;
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.count ?? 0;
    if (count <= 0) return widget.child;
    final policy = _policy ?? PircMotionPolicy.resolve(systemReduced: false);
    final label = _label;
    final badgeTheme = BadgeTheme.of(context);
    final theme = Theme.of(context);
    final background = badgeTheme.backgroundColor ?? theme.colorScheme.error;
    final foreground = badgeTheme.textColor ?? theme.colorScheme.onError;
    final textStyle = badgeTheme.textStyle ?? theme.textTheme.labelSmall!;
    final largeSize = badgeTheme.largeSize ?? PircSize.badgeHeight;
    final size = widget.badgeSize ?? largeSize;
    final basePadding = badgeTheme.padding;
    final padding = basePadding ?? const EdgeInsets.symmetric(horizontal: 3);

    final rollDuration = policy.transition(PircMotion.badgeRoll);
    final rollCurve = policy.transitionCurve(PircMotion.enterCurve);
    final moves = policy.moves;

    final pill = Semantics(
      label: label,
      excludeSemantics: true,
      child: Container(
        constraints: BoxConstraints(minWidth: size, minHeight: size),
        padding: padding,
        alignment: Alignment.center,
        clipBehavior: Clip.antiAlias,
        decoration: ShapeDecoration(
          color: background,
          shape: StadiumBorder(
            side: switch (widget.ringColor) {
              final ring? => BorderSide(
                color: ring,
                width: 1.5,
                strokeAlign: BorderSide.strokeAlignOutside,
              ),
              null => BorderSide.none,
            },
          ),
        ),
        child: AnimatedSwitcher(
          duration: rollDuration,
          switchInCurve: rollCurve,
          switchOutCurve: rollCurve,
          transitionBuilder: (child, animation) {
            final faded = FadeTransition(opacity: animation, child: child);
            if (!moves) return faded;
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.7),
                end: Offset.zero,
              ).animate(animation),
              child: faded,
            );
          },
          child: Text(
            label,
            key: ValueKey<String>(label),
            maxLines: 1,
            softWrap: false,
            textScaler: TextScaler.noScaling,
            style: textStyle.copyWith(color: foreground),
          ),
        ),
      ),
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        widget.child,
        Positioned.fill(
          child: CustomSingleChildLayout(
            delegate: const _BadgePlacement(),
            child: AnimatedBuilder(
              animation: _pop,
              child: pill,
              builder: (context, child) {
                final t = _pop.value;
                final double scale;
                final double opacity;
                if (moves) {
                  scale = _popScale(t);
                  opacity = (t / 0.7).clamp(0.0, 1.0);
                } else if (policy.isReduced) {
                  scale = 1;
                  opacity = t.clamp(0.0, 1.0);
                } else {
                  scale = 1;
                  opacity = 1;
                }
                return Transform.scale(
                  key: const ValueKey('tab-badge-scale'),
                  scale: scale,
                  alignment: Alignment.center,
                  child: Opacity(opacity: opacity, child: child),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _BadgePlacement extends SingleChildLayoutDelegate {
  const _BadgePlacement();

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      const BoxConstraints();

  @override
  // The leading edge stays at the corner, so no count covers the middle of
  // the icon; one too wide for a narrow tab is moved back.
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    math.min(size.width - 5, size.width + 24 - childSize.width),
    4 - childSize.height / 2,
  );

  @override
  bool shouldRelayout(_BadgePlacement oldDelegate) => false;
}
