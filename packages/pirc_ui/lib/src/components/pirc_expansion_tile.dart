import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../tokens.g.dart';

/// A shared expansion tile with the pirc Lucide chevron and motion policy.
///
/// The header is a [ListTile] so tap, keyboard activation, focus and
/// semantics stay with the framework control. The chevron follows the
/// expanded state with Lucide `chevronDown` / `chevronUp`.
///
/// Under [PircMotionLevel.full] the body height and opacity follow the
/// [ExpansionTileThemeData.expansionAnimationStyle] timings. Under
/// [PircMotionLevel.reduced] the body appears at its final height and only
/// fades linearly over [PircMotion.fast]; when motion is off it changes
/// immediately. A live policy change mid-flight takes effect without
/// restarting the callbacks: [onExpansionChanged] is only called when the
/// user or controller actually toggles the tile, never by an animation tick
/// or rebuild. [initiallyExpanded] does not call [onExpansionChanged].
class PircExpansionTile extends StatefulWidget {
  const PircExpansionTile({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.leading,
    this.trailing,
    this.showTrailingIcon = true,
    this.controlAffinity,
    this.initiallyExpanded = false,
    this.maintainState = false,
    this.onExpansionChanged,
    this.enabled = true,
    this.dense,
    this.minTileHeight,
    this.tilePadding,
    this.childrenPadding,
    this.expandedAlignment,
    this.expandedCrossAxisAlignment,
    this.backgroundColor,
    this.collapsedBackgroundColor,
    this.textColor,
    this.collapsedTextColor,
    this.iconColor,
    this.collapsedIconColor,
    this.shape,
    this.collapsedShape,
    this.clipBehavior,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final bool showTrailingIcon;
  final ListTileControlAffinity? controlAffinity;
  final List<Widget> children;
  final bool initiallyExpanded;
  final bool maintainState;
  final ValueChanged<bool>? onExpansionChanged;
  final bool enabled;
  final bool? dense;
  final double? minTileHeight;
  final EdgeInsetsGeometry? tilePadding;
  final EdgeInsetsGeometry? childrenPadding;
  final AlignmentGeometry? expandedAlignment;
  final CrossAxisAlignment? expandedCrossAxisAlignment;
  final Color? backgroundColor;
  final Color? collapsedBackgroundColor;
  final Color? textColor;
  final Color? collapsedTextColor;
  final Color? iconColor;
  final Color? collapsedIconColor;
  final ShapeBorder? shape;
  final ShapeBorder? collapsedShape;
  final Clip? clipBehavior;

  @override
  State<PircExpansionTile> createState() => _PircExpansionTileState();
}

class _PircExpansionTileState extends State<PircExpansionTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late bool _expanded;

  bool _motionInitialized = false;
  PircMotionLevel _liveLevel = PircMotionLevel.full;
  PircMotionLevel _appliedLevel = PircMotionLevel.full;
  PircMotionLevel? _pendingLevel;
  bool _syncScheduled = false;

  Duration _fullForward = PircMotion.enter;
  Duration _fullReverse = PircMotion.exit;
  Curve _fullCurve = Curves.easeIn;
  Curve? _fullReverseCurve;

  bool _presenceInitialized = false;
  bool _presenceReversing = false;
  double _presenceAnchorRaw = 0;
  double _presenceAnchor = 0;
  double _presenceLastRaw = 0;
  double _presenceLast = 0;
  Curve? _presenceForwardCurve;
  Curve? _presenceReverseCurve;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
    _controller = AnimationController(
      vsync: this,
      duration: _fullForward,
      reverseDuration: _fullReverse,
      value: _expanded ? 1.0 : 0.0,
      animationBehavior: AnimationBehavior.preserve,
    )..addStatusListener(_handleStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final style = ExpansionTileTheme.of(context).expansionAnimationStyle;
    _fullForward = style?.duration ?? PircMotion.enter;
    _fullReverse = style?.reverseDuration ?? PircMotion.exit;
    _fullCurve = style?.curve ?? Curves.easeIn;
    _fullReverseCurve = style?.reverseCurve;

    final policy = PircMotionPolicy.of(context);
    _liveLevel = policy.level;
    if (!_motionInitialized) {
      _motionInitialized = true;
      _appliedLevel = policy.level;
      _configureController(policy);
      return;
    }
    if (policy.level == _appliedLevel) {
      _pendingLevel = null;
      if (!_controller.isAnimating) _configureController(policy);
      return;
    }
    _pendingLevel = policy.level;
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      final next = _pendingLevel;
      _pendingLevel = null;
      if (!mounted || next == null || next == _appliedLevel) return;
      _applyMotion(next);
    });
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    super.dispose();
  }

  ({Duration forward, Duration reverse, Curve curve, Curve reverseCurve})
  _timing(PircMotionPolicy policy) {
    if (policy.isOff) {
      return (
        forward: Duration.zero,
        reverse: Duration.zero,
        curve: Curves.linear,
        reverseCurve: Curves.linear,
      );
    }
    if (policy.isReduced) {
      return (
        forward: PircMotion.fast,
        reverse: PircMotion.fast,
        curve: Curves.linear,
        reverseCurve: Curves.linear,
      );
    }
    return (
      forward: _fullForward,
      reverse: _fullReverse,
      curve: _fullCurve,
      reverseCurve: _fullReverseCurve ?? _fullCurve,
    );
  }

  void _configureController(PircMotionPolicy policy) {
    final timing = _timing(policy);
    _controller.duration = timing.forward;
    _controller.reverseDuration = timing.reverse;
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !_expanded && mounted) {
      setState(() {});
    }
  }

  void _toggle() {
    if (!widget.enabled) return;
    final next = !_expanded;
    setState(() => _expanded = next);
    widget.onExpansionChanged?.call(next);
    if (!mounted) return;
    final policy = PircMotionPolicy(_liveLevel);
    _configureController(policy);
    _appliedLevel = policy.level;
    if (policy.isOff) {
      _controller.stop();
      _controller.value = next ? 1.0 : 0.0;
    } else if (next) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  void _applyMotion(PircMotionLevel level) {
    final policy = PircMotionPolicy(level);
    final target = _expanded ? 1.0 : 0.0;
    final current = _controller.value;
    final wasAnimating = _controller.isAnimating;
    _configureController(policy);
    _appliedLevel = level;
    if (level == PircMotionLevel.off) {
      _controller.stop();
      _controller.value = target;
      return;
    }
    if (wasAnimating) {
      final distance = (target - current).abs();
      final timing = _timing(policy);
      final full = target == 1.0 ? timing.forward : timing.reverse;
      final remaining = Duration(
        microseconds: (full.inMicroseconds * distance).round(),
      );
      if (distance == 0 || remaining <= Duration.zero) {
        _controller.stop();
        _controller.value = target;
      } else if (target == 0.0) {
        _controller.animateBack(
          target,
          duration: remaining,
          curve: Curves.linear,
        );
      } else {
        _controller.animateTo(
          target,
          duration: remaining,
          curve: Curves.linear,
        );
      }
    }
  }

  void _resetPresence() {
    _presenceInitialized = false;
    _presenceForwardCurve = null;
    _presenceReverseCurve = null;
  }

  /// Maps the raw controller value to the body's presence (0 collapsed, 1
  /// expanded). Normal expansion follows the forward curve over elapsed time;
  /// normal collapse follows the reverse curve over elapsed time, so the exit
  /// starts slowly and reaches zero when dismissed. A direction change midway
  /// anchors at the last painted value so the body does not jump.
  double _fullPresence(Curve forward, Curve reverse) {
    final status = _controller.status;
    final reversing =
        status == AnimationStatus.reverse ||
        status == AnimationStatus.dismissed;
    if (!_presenceInitialized ||
        _presenceForwardCurve != forward ||
        _presenceReverseCurve != reverse) {
      _presenceInitialized = true;
      _presenceForwardCurve = forward;
      _presenceReverseCurve = reverse;
      _presenceReversing = reversing;
      _presenceAnchorRaw = reversing ? 1.0 : 0.0;
      _presenceAnchor = reversing ? 1.0 : 0.0;
    } else if (reversing != _presenceReversing) {
      _presenceAnchorRaw = _presenceLastRaw;
      _presenceAnchor = _presenceLast;
      _presenceReversing = reversing;
    }
    final raw = _controller.value.clamp(0.0, 1.0);
    final double presence;
    if (_presenceReversing) {
      final span = _presenceAnchorRaw;
      final elapsed = span <= 0
          ? 1.0
          : ((_presenceAnchorRaw - raw) / span).clamp(0.0, 1.0);
      presence = _presenceAnchor * (1 - reverse.transform(elapsed));
    } else {
      final span = 1 - _presenceAnchorRaw;
      final elapsed = span <= 0
          ? 1.0
          : ((raw - _presenceAnchorRaw) / span).clamp(0.0, 1.0);
      presence =
          _presenceAnchor + (1 - _presenceAnchor) * forward.transform(elapsed);
    }
    _presenceLastRaw = raw;
    _presenceLast = presence.clamp(0.0, 1.0);
    return _presenceLast;
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    final theme = ExpansionTileTheme.of(context);
    final header = _buildHeader(context, theme);
    final bodyContent = _buildBodyContent(context, theme);
    final body = _buildBody(policy, bodyContent);

    final collapsed = widget.collapsedShape ?? theme.collapsedShape;
    final expanded = widget.shape ?? theme.shape;
    final hasShape =
        widget.shape != null ||
        theme.shape != null ||
        widget.collapsedShape != null ||
        theme.collapsedShape != null;
    final fallbackCollapsed = const Border(
      top: BorderSide(color: Colors.transparent),
      bottom: BorderSide(color: Colors.transparent),
    );
    final dividerColor = Theme.of(context).dividerColor;
    final fallbackExpanded = Border(
      top: BorderSide(color: dividerColor),
      bottom: BorderSide(color: dividerColor),
    );
    final shape = _expanded
        ? expanded ?? fallbackExpanded
        : collapsed ?? fallbackCollapsed;
    final background =
        (_expanded
            ? widget.backgroundColor ?? theme.backgroundColor
            : widget.collapsedBackgroundColor ??
                  theme.collapsedBackgroundColor) ??
        Colors.transparent;
    final clip = widget.clipBehavior ?? theme.clipBehavior ?? Clip.antiAlias;

    Widget tile = Column(
      mainAxisSize: MainAxisSize.min,
      children: [header, body],
    );
    if (hasShape) {
      return Material(
        clipBehavior: clip,
        color: background,
        shape: shape,
        child: tile,
      );
    }
    if (background.a > 0) {
      tile = Material(type: MaterialType.transparency, child: tile);
    }
    return DecoratedBox(
      decoration: ShapeDecoration(color: background, shape: shape),
      child: tile,
    );
  }

  Widget _buildHeader(BuildContext context, ExpansionTileThemeData theme) {
    final localizations = MaterialLocalizations.of(context);
    final expanded = _expanded;
    final onTapHint = expanded
        ? localizations.expansionTileExpandedTapHint
        : localizations.expansionTileCollapsedTapHint;
    final semanticsHint = switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS =>
        expanded
            ? '${localizations.collapsedHint}\n ${localizations.expansionTileExpandedHint}'
            : '${localizations.expandedHint}\n ${localizations.expansionTileCollapsedHint}',
      _ => expanded ? localizations.collapsedHint : localizations.expandedHint,
    };

    final listTileTheme = ListTileTheme.of(context);
    final affinity = switch (widget.controlAffinity ??
        listTileTheme.controlAffinity ??
        ListTileControlAffinity.trailing) {
      ListTileControlAffinity.leading => ListTileControlAffinity.leading,
      ListTileControlAffinity.trailing ||
      ListTileControlAffinity.platform => ListTileControlAffinity.trailing,
    };
    final chevron = Icon(
      expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown,
      size: PircSize.iconRow,
    );
    Widget? leading = widget.leading;
    Widget? trailing = widget.trailing;
    if (affinity == ListTileControlAffinity.leading) {
      leading ??= chevron;
    } else if (widget.showTrailingIcon) {
      trailing ??= chevron;
    }

    final iconColor = expanded
        ? widget.iconColor ?? theme.iconColor
        : widget.collapsedIconColor ?? theme.collapsedIconColor;
    final textColor = expanded
        ? widget.textColor ?? theme.textColor
        : widget.collapsedTextColor ?? theme.collapsedTextColor;
    final child = ListTileTheme.merge(
      iconColor: iconColor,
      textColor: textColor,
      child: ListTile(
        enabled: widget.enabled,
        onTap: _toggle,
        dense: widget.dense,
        contentPadding: widget.tilePadding ?? theme.tilePadding,
        minTileHeight: widget.minTileHeight,
        leading: leading,
        title: widget.title,
        subtitle: widget.subtitle,
        trailing: trailing,
        internalAddSemanticForOnTap: true,
      ),
    );
    final semantics = Semantics(
      expanded: expanded,
      hint: semanticsHint,
      onTapHint: onTapHint,
      child: child,
    );
    if (defaultTargetPlatform == TargetPlatform.android) {
      return Semantics(
        label: semanticsHint,
        liveRegion: true,
        accessibilityFocusBlockType: AccessibilityFocusBlockType.blockNode,
        child: semantics,
      );
    }
    return semantics;
  }

  Widget _buildBodyContent(BuildContext context, ExpansionTileThemeData theme) {
    final alignment =
        widget.expandedAlignment ?? theme.expandedAlignment ?? Alignment.center;
    final padding =
        widget.childrenPadding ?? theme.childrenPadding ?? EdgeInsets.zero;
    final cross =
        widget.expandedCrossAxisAlignment ?? CrossAxisAlignment.center;
    return Align(
      alignment: alignment,
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: cross,
          children: widget.children,
        ),
      ),
    );
  }

  Widget _buildBody(PircMotionPolicy policy, Widget child) {
    return AnimatedBuilder(
      animation: _controller,
      child: child,
      builder: (context, bodyChild) {
        final collapsed = !_expanded;
        final atRest = policy.isOff || _controller.isDismissed;
        final closed = collapsed && atRest;
        final double factor;
        final double opacity;
        if (policy.isOff) {
          _resetPresence();
          factor = _expanded ? 1.0 : 0.0;
          opacity = _expanded ? 1.0 : 0.0;
        } else if (policy.isReduced) {
          _resetPresence();
          factor = closed ? 0.0 : 1.0;
          opacity = _controller.value.clamp(0.0, 1.0);
        } else {
          final timing = _timing(policy);
          final presence = _fullPresence(timing.curve, timing.reverseCurve);
          factor = presence;
          opacity = presence;
        }
        final showBody = !(closed && !widget.maintainState);
        final Widget content = showBody
            ? ClipRect(
                child: Align(
                  heightFactor: factor,
                  child: Opacity(opacity: opacity, child: bodyChild),
                ),
              )
            : const SizedBox.shrink();
        // Keep the wrapper tree stable while opening, closing and when the
        // policy changes. Hidden or closing content cannot take focus or
        // hits, is not announced, and stops tickers when closed.
        return Offstage(
          offstage: closed,
          child: TickerMode(
            enabled: !closed,
            child: ExcludeFocus(
              excluding: !_expanded,
              child: IgnorePointer(
                ignoring: !_expanded,
                child: ExcludeSemantics(excluding: !_expanded, child: content),
              ),
            ),
          ),
        );
      },
    );
  }
}
