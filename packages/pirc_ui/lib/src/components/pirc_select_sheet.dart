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
    this.closeLabel = 'Close',
    this.semanticLabel,
  });

  final List<PircSelectOption<T>> options;

  /// The current value; an option with an equal value (including null) shows
  /// the check mark and starts in view.
  final T? value;
  final ValueChanged<T> onSelected;
  final VoidCallback? onCancel;
  final String? title;
  final String closeLabel;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final elevation = Theme.of(context).extension<PircElevationTokens>()!;
    final radius = BorderRadius.vertical(
      top: Radius.circular(PircRadius.panel),
    );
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
              Center(
                child: Container(
                  width: 36,
                  height: 5,
                  margin: const EdgeInsets.only(top: 8, bottom: 2),
                  decoration: BoxDecoration(
                    color: colors['line.strong'],
                    borderRadius: BorderRadius.circular(3),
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
                    _SheetCloseButton(tooltip: closeLabel, onTap: onCancel),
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
        boxShadow: elevation.pop,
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
        label: widget.tooltip,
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
                width: 36,
                height: 36,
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
                    width: 1.5,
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
    return PircOverlayTooltip(message: widget.tooltip, child: button);
  }
}

/// Shows [PircSelectSheet] as a modal bottom sheet in the current navigator.
///
/// The scrim uses the `scrim` token, safe areas are respected and the
/// keyboard inset lifts and caps the sheet. The returned future is always a
/// [PircSelectResult]: [PircSelected] when an option (including null) was
/// chosen, [PircCancelled] when dismissed by close, scrim, Esc or Back.
Future<PircSelectResult<T>> showPircSelectSheet<T>(
  BuildContext context, {
  required List<PircSelectOption<T>> options,
  required T? value,
  String? title,
  String closeLabel = 'Close',
  String? semanticLabel,
  bool barrierDismissible = true,
}) async {
  final colors = PircColorTokens.of(context);
  final policy = PircMotionPolicy.of(context);
  final result = await Navigator.of(context).push<PircSelectResult<T>>(
    _PircSelectSheetRoute<T>(
      options: options,
      value: value,
      title: title,
      closeLabel: closeLabel,
      semanticLabel: semanticLabel,
      scrimColor: colors['scrim'],
      dismissible: barrierDismissible,
      dismissLabel: closeLabel,
      policy: policy,
    ),
  );
  return result ?? PircCancelled<T>();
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
          onSelected: (picked) =>
              Navigator.of(context).pop(PircSelected<T>(picked)),
          onCancel: () => Navigator.of(context).pop(PircCancelled<T>()),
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
