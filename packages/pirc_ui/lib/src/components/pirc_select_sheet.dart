import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'select_menu_overlay.dart';
import 'select_option_row.dart';

/// The long-list single-selection sheet.
///
/// It reuses [PircSelectOption] and [PircOptionRow]: a 28-radius
/// `surface.layer` sheet with a `pop` shadow, handle, 20/600 title, close
/// button, wrapping rows, a Lucide check on the current option and a
/// scrollable list that opens with the current option in view.
///
/// Choosing an option calls [onSelected] with its typed value (including a
/// null/empty option when `T` is nullable). [onCancel] runs only for
/// cancellation (close, scrim, Esc, Back); those paths never call
/// [onSelected]. The surrounding [showPircSelectSheet] route returns
/// [PircSelected] or [PircCancelled] so the two are always distinguishable.
class PircSelectSheet<T> extends StatelessWidget {
  const PircSelectSheet({
    super.key,
    required this.options,
    required this.value,
    required this.onSelected,
    this.onCancel,
    this.title,
    this.closeLabel,
    this.semanticLabel,
    this.showHandle = true,
  });

  final List<PircSelectOption<T>> options;

  /// The current value; an option with an equal value (including null) shows
  /// the check mark and starts in view.
  final T? value;
  final ValueChanged<T> onSelected;
  final VoidCallback? onCancel;
  final String? title;

  /// Close button tooltip/semantics label. Null derives the localized
  /// [MaterialLocalizations.closeButtonTooltip].
  final String? closeLabel;
  final String? semanticLabel;

  /// Draws the shared handle. When embedded in a Material [BottomSheet]
  /// whose theme/config already shows its drag handle, the duplicate is
  /// suppressed automatically.
  final bool showHandle;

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
    final hostSheet = context.findAncestorWidgetOfExactType<BottomSheet>();
    final hostHasHandle =
        hostSheet != null &&
        (hostSheet.showDragHandle ??
            Theme.of(context).bottomSheetTheme.showDragHandle ??
            false);
    final drawHandle = showHandle && !hostHasHandle;
    Widget body = LayoutBuilder(
      builder: (context, constraints) {
        final list = PircOptionList<T>(
          options: options,
          value: value,
          selectionGroup: true,
          onSelected: onSelected,
          onCancel: onCancel,
        );
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (drawHandle)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.only(
                      top: PircSpacing.stackSm,
                      bottom: PircSpacing.stackXs / 2,
                    ),
                    child: Container(
                      key: const ValueKey<String>('pirc-select-sheet-handle'),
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
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 8, 4),
                child: Row(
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
                    _SheetCloseButton(
                      tooltip: resolvedCloseLabel,
                      onTap: onCancel,
                    ),
                  ],
                ),
              ),
              if (constraints.hasBoundedHeight)
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      PircSpacing.stackXs,
                      0,
                      PircSpacing.stackXs,
                      PircSpacing.stackSm,
                    ),
                    child: list,
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    PircSpacing.stackXs,
                    0,
                    PircSpacing.stackXs,
                    PircSpacing.stackSm,
                  ),
                  child: list,
                ),
            ],
          ),
        );
      },
    );
    body = DecoratedBox(
      key: const ValueKey<String>('pirc-select-sheet'),
      decoration: BoxDecoration(
        color: colors['surface.layer'],
        borderRadius: radius,
        boxShadow: elevation.overlayPop,
      ),
      child: ClipRRect(borderRadius: radius, child: body),
    );
    if (semanticLabel == null) return body;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      scopesRoute: true,
      label: semanticLabel,
      child: body,
    );
  }
}

class _SheetCloseButton extends StatefulWidget {
  const _SheetCloseButton({required this.tooltip, required this.onTap});

  final String tooltip;
  final VoidCallback? onTap;

  @override
  State<_SheetCloseButton> createState() => _SheetCloseButtonState();
}

class _SheetCloseButtonState extends State<_SheetCloseButton> {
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

/// Shows [PircSelectSheet] as a modal bottom sheet in the current navigator.
///
/// The scrim uses the `scrim` token, safe areas are respected and the
/// keyboard inset lifts and caps the sheet. The returned future is always a
/// [PircSelectResult]: [PircSelected] when an option (including null) was
/// chosen, [PircCancelled] when dismissed by close, scrim, Esc or Back. It
/// completes as soon as the choice is committed, before the exit animation
/// finishes, so callers never wait on motion to dispatch work.
Future<PircSelectResult<T>> showPircSelectSheet<T>(
  BuildContext context, {
  required List<PircSelectOption<T>> options,
  required T? value,
  String? title,
  String? closeLabel,
  String? barrierLabel,
  String? semanticLabel,
  bool barrierDismissible = true,
  bool showHandle = true,
  bool Function(T value)? canSelect,
}) {
  final colors = PircColorTokens.of(context);
  final policy = PircMotionPolicy.of(context);
  final localizations = pircMaterialLocalizations(context);
  final resolvedLabel = closeLabel ?? localizations?.closeButtonTooltip ?? '';
  final resolvedBarrier =
      barrierLabel ?? localizations?.modalBarrierDismissLabel ?? resolvedLabel;
  final route = _PircSelectSheetRoute<T>(
    options: options,
    value: value,
    title: title,
    closeLabel: resolvedLabel,
    semanticLabel: semanticLabel,
    scrimColor: colors['scrim'],
    dismissible: barrierDismissible,
    dismissLabel: resolvedBarrier,
    showHandle: showHandle,
    canSelect: canSelect,
    policy: policy,
  );
  unawaited(Navigator.of(context).push<PircSelectResult<T>>(route));
  return route.result;
}

class _PircSelectSheetRoute<T> extends PopupRoute<PircSelectResult<T>> {
  _PircSelectSheetRoute({
    required this.options,
    required this.value,
    required this.title,
    required this.closeLabel,
    required this.semanticLabel,
    required this.scrimColor,
    required this.dismissible,
    required this.dismissLabel,
    required this.showHandle,
    required this.canSelect,
    required PircMotionPolicy policy,
  }) : _level = policy.level;

  final List<PircSelectOption<T>> options;
  final T? value;
  final String? title;
  final String closeLabel;
  final String? semanticLabel;
  final Color scrimColor;
  final bool dismissible;
  final String dismissLabel;
  final bool showHandle;
  final bool Function(T value)? canSelect;
  PircMotionLevel _level;
  final Completer<PircSelectResult<T>> _result =
      Completer<PircSelectResult<T>>();
  bool _finishing = false;
  bool _popped = false;

  Future<PircSelectResult<T>> get result => _result.future;

  void _complete(PircSelectResult<T> result) {
    if (!_result.isCompleted) _result.complete(result);
  }

  void _finish(PircSelectResult<T> result) {
    if (_finishing || _popped) return;
    _finishing = true;
    _complete(result);
    navigator?.pop(result);
  }

  @override
  bool didPop(PircSelectResult<T>? result) {
    if (_popped) return false;
    _popped = true;
    _finishing = true;
    _complete(result ?? PircCancelled<T>());
    return super.didPop(result);
  }

  @override
  void dispose() {
    _complete(PircCancelled<T>());
    super.dispose();
  }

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
      debugLabel: 'PircSelectSheetRoute',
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
        final sheet = PircSelectSheet<T>(
          options: options,
          value: value,
          title: title,
          closeLabel: closeLabel,
          semanticLabel: semanticLabel,
          showHandle: showHandle,
          onSelected: (picked) {
            if (canSelect?.call(picked) == false) return;
            _finish(PircSelected<T>(picked));
          },
          onCancel: () => _finish(PircCancelled<T>()),
        );
        return Padding(
          padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: double.infinity,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight:
                      (mq.size.height - mq.viewInsets.bottom) *
                      _sheetMaxHeightRatio,
                ),
                child: sheet,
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

/// The prototype's sheet height cap (`.c-sheet { max-height: 86% }`).
const double _sheetMaxHeightRatio = 0.86;
