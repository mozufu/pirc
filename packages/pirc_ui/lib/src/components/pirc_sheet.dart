import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'select_menu_overlay.dart';

/// The shared pirc sheet surface: a `surface.layer` panel with a top
/// [PircRadius.panel] radius, overlay shadow, optional handle, title/close
/// header and an optional `surface.grouped` body for grouped settings-like
/// content. Callers supply the body; keyboard insets, scrolling and route
/// motion are owned by [showPircSheet].
class PircSheet extends StatelessWidget {
  const PircSheet({
    super.key,
    required this.child,
    this.title,
    this.closeLabel,
    this.onClose,
    this.showHandle = true,
    this.grouped = false,
    this.semanticLabel,
  });

  final Widget child;
  final String? title;
  final String? closeLabel;
  final VoidCallback? onClose;
  final bool showHandle;
  final bool grouped;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final elevation = Theme.of(context).extension<PircElevationTokens>()!;
    final localizations = pircMaterialLocalizations(context);
    final resolvedCloseLabel =
        closeLabel ?? localizations?.closeButtonTooltip ?? '';
    final radius = BorderRadius.vertical(
      top: Radius.circular(PircRadius.panel),
    );
    final header = title != null || onClose != null
        ? Padding(
            padding: const EdgeInsets.fromLTRB(
              PircSpacing.gutterPhone,
              PircSpacing.stackXs,
              PircSpacing.stackSm,
              PircSpacing.stackXs,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              spacing: PircSpacing.stackSm,
              children: [
                Expanded(
                  child: title == null
                      ? const SizedBox.shrink()
                      : Semantics(
                          header: true,
                          child: Text(
                            title!,
                            softWrap: true,
                            style: text.titleLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                ),
                if (onClose != null)
                  PircSheetCloseButton(
                    tooltip: resolvedCloseLabel,
                    onTap: onClose,
                  ),
              ],
            ),
          )
        : null;

    Widget body = LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.hasBoundedHeight;
        final content = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?header,
            if (bounded) Flexible(child: child) else child,
          ],
        );
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showHandle)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: PircSpacing.stackSm,
                    ),
                    child: Container(
                      key: const ValueKey<String>('pirc-sheet-handle'),
                      width: PircSize.sheetHandleWidth,
                      height: PircSize.sheetHandleHeight,
                      decoration: BoxDecoration(
                        color: colors['line.strong'],
                        borderRadius: BorderRadius.circular(
                          PircSize.sheetHandleHeight / 2,
                        ),
                      ),
                    ),
                  ),
                ),
              if (bounded)
                Flexible(
                  child: grouped
                      ? ColoredBox(
                          color: colors['surface.grouped'],
                          child: content,
                        )
                      : content,
                )
              else
                grouped
                    ? ColoredBox(
                        color: colors['surface.grouped'],
                        child: content,
                      )
                    : content,
            ],
          ),
        );
      },
    );

    Widget surface = DecoratedBox(
      key: const ValueKey<String>('pirc-sheet'),
      decoration: BoxDecoration(
        color: colors['surface.layer'],
        borderRadius: radius,
        boxShadow: elevation.overlayPop,
      ),
      child: ClipRRect(borderRadius: radius, child: body),
    );
    if (semanticLabel != null) {
      surface = Semantics(
        container: true,
        explicitChildNodes: true,
        scopesRoute: true,
        label: semanticLabel,
        child: surface,
      );
    }
    return Focus(autofocus: true, includeSemantics: false, child: surface);
  }
}

/// The round 44 px sheet close button shared by pirc sheets, with hover,
/// press, focus-ring and keyboard activation states.
class PircSheetCloseButton extends StatefulWidget {
  const PircSheetCloseButton({
    super.key,
    required this.tooltip,
    required this.onTap,
  });

  final String tooltip;
  final VoidCallback? onTap;

  @override
  State<PircSheetCloseButton> createState() => _PircSheetCloseButtonState();
}

class _PircSheetCloseButtonState extends State<PircSheetCloseButton> {
  final _focusNode = FocusNode(debugLabel: 'pirc-sheet-close');
  bool _pressed = false;
  bool _hover = false;
  bool _focus = false;

  static const double _visualSize =
      PircSize.touchTargetMin - PircSpacing.stackSm;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _activate() {
    if (widget.onTap != null) widget.onTap!();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    final enabled = widget.onTap != null;
    final label = widget.tooltip.isEmpty ? null : widget.tooltip;
    final button = FocusableActionDetector(
      enabled: enabled,
      focusNode: _focusNode,
      mouseCursor: enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _activate();
            return null;
          },
        ),
      },
      onShowHoverHighlight: (value) {
        if (_hover == value) return;
        setState(() => _hover = value);
      },
      onShowFocusHighlight: (value) {
        if (_focus == value) return;
        setState(() => _focus = value);
      },
      child: Semantics(
        button: true,
        enabled: enabled,
        label: label,
        onTap: enabled ? _activate : null,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? _activate : null,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          child: SizedBox.square(
            dimension: PircSize.touchTargetMin,
            child: Center(
              child: AnimatedContainer(
                duration: policy.fadeDuration,
                curve: policy.fadeCurve,
                width: _visualSize,
                height: _visualSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _pressed
                      ? colors['fill.hoverStrong']
                      : _hover
                      ? colors['fill.hover']
                      : Colors.transparent,
                ),
                foregroundDecoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: _focus
                        ? colors['accent.default']
                        : Colors.transparent,
                    width: PircSize.strokeFocus,
                  ),
                ),
                child: Icon(
                  LucideIcons.x,
                  size: PircSize.iconBar,
                  color: colors['text.secondary'],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (label == null) return button;
    return Tooltip(message: label, child: button);
  }
}

/// Shows a shared pirc sheet in the current navigator.
///
/// [builder] returns the scrollable body. The route owns the surface, handle,
/// optional title/close header, safe area, keyboard inset and height cap;
/// [grouped] paints the body on `surface.grouped` over the `surface.layer`
/// handle strip. Back, Escape, the scrim (when [isDismissible]) and the close
/// button dismiss with `null`; content can pop a value with the sheet's
/// navigator context.
///
/// Motion follows [PircMotionPolicy]: full slide + fade, a 150 ms linear fade
/// only under reduced motion, and an instant change when off; platform
/// `disableAnimations` takes priority over the app's full preference.
Future<T?> showPircSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  String? title,
  String Function(BuildContext)? titleBuilder,
  String? closeLabel,
  String? barrierLabel,
  String? semanticLabel,
  bool grouped = false,
  bool showHandle = true,
  bool showCloseButton = true,
  bool isDismissible = true,
  bool useSafeArea = true,
  bool useRootNavigator = false,
  double maxHeightRatio = _sheetMaxHeightRatio,
  EdgeInsetsGeometry? contentPadding,
  RouteSettings? routeSettings,
}) {
  final colors = PircColorTokens.of(context);
  final policy = PircMotionPolicy.of(context);
  final localizations = pircMaterialLocalizations(context);
  final resolvedBarrier =
      barrierLabel ??
      localizations?.modalBarrierDismissLabel ??
      localizations?.closeButtonTooltip ??
      '';
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final captured = InheritedTheme.capture(from: context, to: navigator.context);
  final route = _PircSheetRoute<T>(
    builder: builder,
    title: title,
    titleBuilder: titleBuilder,
    closeLabel: closeLabel,
    semanticLabel: semanticLabel,
    scrimColor: colors['scrim'],
    dismissible: isDismissible,
    dismissLabel: resolvedBarrier,
    showHandle: showHandle,
    showCloseButton: showCloseButton,
    grouped: grouped,
    useSafeArea: useSafeArea,
    maxHeightRatio: maxHeightRatio,
    contentPadding: contentPadding,
    captured: captured,
    policy: policy,
    settings: routeSettings,
  );
  return navigator.push<T>(route);
}

/// The prototype's sheet height cap (`.c-sheet { max-height: 86% }`).
const double _sheetMaxHeightRatio = 0.86;

/// Matches the themed Material modal sheet's wide-window cap.
const double _sheetMaxWidth = 640;

class _PircSheetRoute<T> extends PopupRoute<T> {
  _PircSheetRoute({
    required this.builder,
    required this.title,
    required this.titleBuilder,
    required this.closeLabel,
    required this.semanticLabel,
    required this.scrimColor,
    required this.dismissible,
    required this.dismissLabel,
    required this.showHandle,
    required this.showCloseButton,
    required this.grouped,
    required this.useSafeArea,
    required this.maxHeightRatio,
    required this.contentPadding,
    required this.captured,
    required PircMotionPolicy policy,
    super.settings,
  }) : _level = policy.level;

  final WidgetBuilder builder;
  final String? title;
  final String Function(BuildContext)? titleBuilder;
  final String? closeLabel;
  final String? semanticLabel;
  final Color scrimColor;
  final bool dismissible;
  final String dismissLabel;
  final bool showHandle;
  final bool showCloseButton;
  final bool grouped;
  final bool useSafeArea;
  final double maxHeightRatio;
  final EdgeInsetsGeometry? contentPadding;
  final CapturedThemes captured;
  PircMotionLevel _level;

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => dismissible;

  @override
  Color? get barrierColor => scrimColor;

  @override
  String? get barrierLabel => dismissLabel;

  @override
  Curve get barrierCurve =>
      _level == PircMotionLevel.full ? PircMotion.ease : Curves.linear;

  @override
  Duration get transitionDuration => switch (_level) {
    PircMotionLevel.full => PircMotion.enter,
    PircMotionLevel.reduced => PircMotion.fast,
    PircMotionLevel.off => Duration.zero,
  };

  @override
  Duration get reverseTransitionDuration => switch (_level) {
    PircMotionLevel.full => PircMotion.exit,
    PircMotionLevel.reduced => PircMotion.fast,
    PircMotionLevel.off => Duration.zero,
  };

  @override
  AnimationController createAnimationController() {
    return AnimationController(
      duration: transitionDuration,
      reverseDuration: reverseTransitionDuration,
      debugLabel: 'PircSheetRoute',
      vsync: navigator!,
      // Reduced motion is our own 150 ms linear fade, not the framework's
      // shortened controller duration for platform disableAnimations.
      animationBehavior: AnimationBehavior.preserve,
    );
  }

  void _syncMotion(PircMotionLevel level) {
    if (level == _level) return;
    _level = level;
    final c = controller;
    if (c == null) return;
    c.duration = transitionDuration;
    c.reverseDuration = reverseTransitionDuration;
    if (c.status == AnimationStatus.forward) {
      if (level == PircMotionLevel.off) {
        c.value = 1;
      } else {
        c.animateTo(1, duration: transitionDuration, curve: Curves.linear);
      }
    } else if (c.status == AnimationStatus.reverse) {
      if (level == PircMotionLevel.off) {
        c.value = 0;
      } else {
        c.animateBack(
          0,
          duration: reverseTransitionDuration,
          curve: Curves.linear,
        );
      }
    }
    changedInternalState();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return Builder(
      builder: (context) {
        final mq = MediaQuery.of(context);
        final topInset = useSafeArea ? mq.padding.top : 0.0;
        final bottomInset = mq.viewInsets.bottom;
        final usableHeight = math.max(
          0.0,
          mq.size.height - topInset - bottomInset,
        );
        final sheet = PircSheet(
          title: titleBuilder?.call(context) ?? title,
          closeLabel: closeLabel,
          onClose: showCloseButton ? () => Navigator.of(context).pop() : null,
          showHandle: showHandle,
          grouped: grouped,
          semanticLabel: semanticLabel,
          child: SingleChildScrollView(
            key: const ValueKey<String>('pirc-sheet-scroll'),
            padding: contentPadding ?? EdgeInsets.zero,
            child: Builder(builder: builder),
          ),
        );
        return Padding(
          padding: EdgeInsets.only(top: topInset, bottom: bottomInset),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: _sheetMaxWidth,
                maxHeight: usableHeight * maxHeightRatio,
              ),
              child: SizedBox(
                width: double.infinity,
                child: captured.wrap(sheet),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return PircOverlayTransition(
      animation: animation,
      kind: PircOverlayMotionKind.sheet,
      initialLevel: _level,
      onLevelChanged: _syncMotion,
      child: child,
    );
  }
}
