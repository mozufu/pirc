import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'buttons.dart';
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

    Widget body = LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.hasBoundedHeight;
        final titleWidget = title == null
            ? const SizedBox.shrink()
            : Semantics(
                header: true,
                child: Text(
                  title!,
                  softWrap: true,
                  style: text.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                ),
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
                          : bounded
                          ? ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: math.max(
                                  0,
                                  constraints.maxHeight *
                                      _sheetMaxHeaderHeightRatio,
                                ),
                              ),
                              child: SingleChildScrollView(child: titleWidget),
                            )
                          : titleWidget,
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
      child: ClipRRect(
        borderRadius: radius,
        child: Material(type: MaterialType.transparency, child: body),
      ),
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

/// The shared confirmation body: a wrapping message and/or custom content,
/// then a secondary Cancel and a primary confirm action in that order. A
/// dangerous confirmation uses the soft danger button for its confirm
/// action. Callers that need to change the confirm action while open (a
/// typed name, a preview that loads or confirms over the network) build
/// their own state around this widget inside [showPircSheet].
class PircConfirmSheet extends StatelessWidget {
  const PircConfirmSheet({
    super.key,
    this.message,
    this.child,
    required this.cancelLabel,
    required this.confirmLabel,
    required this.onCancel,
    required this.onConfirm,
    this.cancelKey,
    this.confirmKey,
    this.danger = false,
  });

  final String? message;
  final Widget? child;
  final String cancelLabel;
  final String confirmLabel;
  final VoidCallback? onCancel;
  final VoidCallback? onConfirm;
  final Key? cancelKey;
  final Key? confirmKey;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = PircColorTokens.of(context);
    final body = message != null || child != null
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: PircSpacing.stackMd,
            children: [
              if (message != null)
                Text(
                  message!,
                  style: text.bodyMedium?.copyWith(
                    color: colors['text.primary'],
                  ),
                ),
              ?child,
            ],
          )
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.gutterPhone,
        PircSpacing.stackXs,
        PircSpacing.gutterPhone,
        PircSpacing.stackXl,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackLg,
        children: [
          ?body,
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: PircSpacing.stackSm,
              children: [
                Expanded(
                  child: FilledButton(
                    key: cancelKey,
                    style: plainButtonStyle(context),
                    onPressed: onCancel,
                    child: Text(cancelLabel),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    key: confirmKey,
                    style: danger
                        ? dangerButtonStyle(context)
                        : inkButtonStyle(context),
                    onPressed: onConfirm,
                    child: Text(confirmLabel),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows a shared confirmation sheet. Resolves to true only when the confirm
/// action is chosen; Cancel, close, Escape, Back and the scrim resolve false.
///
/// It uses [showPircSheet] with [PircConfirmSheet], so handle, surface,
/// padding, button order, keyboard inset, safe areas and reduced motion match
/// every pirc sheet. [useRootNavigator] defaults to true as the replaced
/// dialogs did. Pass [danger] for destructive actions; custom content and
/// stateful actions can use [PircConfirmSheet] directly inside [showPircSheet].
Future<bool> showPircConfirmSheet(
  BuildContext context, {
  Key? key,
  required String title,
  String? message,
  Widget? child,
  required String confirmLabel,
  required String cancelLabel,
  bool danger = false,
  Key? confirmKey,
  Key? cancelKey,
  bool showCloseButton = true,
  bool isDismissible = true,
  bool useRootNavigator = true,
  bool useSafeArea = true,
  bool grouped = false,
  String? closeLabel,
  String? barrierLabel,
  String? semanticLabel,
  double maxHeightRatio = _sheetMaxHeightRatio,
  EdgeInsetsGeometry? contentPadding,
  RouteSettings? routeSettings,
}) async {
  final result = await showPircSheet<bool>(
    context,
    title: title,
    closeLabel: closeLabel,
    barrierLabel: barrierLabel,
    semanticLabel: semanticLabel,
    grouped: grouped,
    showCloseButton: showCloseButton,
    isDismissible: isDismissible,
    useRootNavigator: useRootNavigator,
    useSafeArea: useSafeArea,
    maxHeightRatio: maxHeightRatio,
    contentPadding: contentPadding,
    routeSettings: routeSettings,
    builder: (sheetContext) => PircConfirmSheet(
      key: key,
      message: message,
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
      cancelKey: cancelKey,
      confirmKey: confirmKey,
      danger: danger,
      onCancel: () => Navigator.of(sheetContext).pop(false),
      onConfirm: () => Navigator.of(sheetContext).pop(true),
      child: child,
    ),
  );
  return result == true;
}

/// Round 44 px sheet close button shared by pirc sheets, with hover,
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
  final policy = PircMotionPolicy.of(context);
  final localizations = pircMaterialLocalizations(context);
  final resolvedBarrier =
      barrierLabel ??
      localizations?.modalBarrierDismissLabel ??
      localizations?.closeButtonTooltip ??
      '';
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final route = _PircSheetRoute<T>(
    builder: builder,
    title: title,
    titleBuilder: titleBuilder,
    closeLabel: closeLabel,
    semanticLabel: semanticLabel,
    dismissible: isDismissible,
    dismissLabel: resolvedBarrier,
    showHandle: showHandle,
    showCloseButton: showCloseButton,
    grouped: grouped,
    useSafeArea: useSafeArea,
    maxHeightRatio: maxHeightRatio,
    contentPadding: contentPadding,
    policy: policy,
    settings: routeSettings,
  );
  return navigator.push<T>(route);
}

/// The prototype's sheet height cap (`.c-sheet { max-height: 86% }`).
const double _sheetMaxHeightRatio = 0.86;

/// Matches the themed Material modal sheet's wide-window cap.
const double _sheetMaxWidth = 640;

/// A sheet title on a narrow window with large text can wrap taller than the
/// sheet itself. Keep the header visible but cap its share so the body and
/// its actions stay reachable; a taller title scrolls in place.
const double _sheetMaxHeaderHeightRatio = 0.4;

class _PircSheetRoute<T> extends PopupRoute<T> {
  _PircSheetRoute({
    required this.builder,
    required this.title,
    required this.titleBuilder,
    required this.closeLabel,
    required this.semanticLabel,
    required this.dismissible,
    required this.dismissLabel,
    required this.showHandle,
    required this.showCloseButton,
    required this.grouped,
    required this.useSafeArea,
    required this.maxHeightRatio,
    required this.contentPadding,
    required PircMotionPolicy policy,
    super.settings,
  }) : _level = policy.level;

  final WidgetBuilder builder;
  final String? title;
  final String Function(BuildContext)? titleBuilder;
  final String? closeLabel;
  final String? semanticLabel;
  final bool dismissible;
  final String dismissLabel;
  final bool showHandle;
  final bool showCloseButton;
  final bool grouped;
  final bool useSafeArea;
  final double maxHeightRatio;
  final EdgeInsetsGeometry? contentPadding;
  PircMotionLevel _level;

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => dismissible;

  /// Follows the live theme (light and dark scrim differ) while the sheet is
  /// open; reading the token from the navigator context also lets Navigator
  /// call [changedExternalState] when the theme changes.
  @override
  Color? get barrierColor {
    final host = navigator;
    if (host == null) return null;
    return PircColorTokens.of(host.context)['scrim'];
  }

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
          onClose: showCloseButton
              ? () => Navigator.of(context).maybePop()
              : null,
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
              child: SizedBox(width: double.infinity, child: sheet),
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
