import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';

/// The shape of a [PircPressable]'s hover, press and focus surface.
enum PircPressableShape { rounded, pill, circle }

/// A shared focusable press layer for swatches, handover controls and small
/// buttons. Hover uses `fill.hover`; press and hold uses `fill.hoverStrong`;
/// the child stays on its own fill and can shrink to [PircMotion.pressScale]
/// on press while a row ([shrinkOnPress] false) never shrinks. A visible
/// accent inner focus ring appears for keyboard focus, and Enter/Space
/// activate once through [FocusableActionDetector].
class PircPressable extends StatefulWidget {
  const PircPressable({
    super.key,
    required this.child,
    this.onTap,
    this.focusNode,
    this.autofocus = false,
    this.semanticLabel,
    this.button = true,
    this.checked,
    this.expanded,
    this.selected = false,
    this.inMutuallyExclusiveGroup = false,
    this.excludeSemantics = false,
    this.selectedBackground,
    this.baseColor,
    this.shape = PircPressableShape.rounded,
    this.borderRadius,
    this.padding = EdgeInsets.zero,
    this.constraints,
    this.shrinkOnPress = true,
    this.showFocusRing = true,
    this.mouseCursor,
    this.onFocusChange,
  });

  final Widget child;
  final VoidCallback? onTap;
  final FocusNode? focusNode;
  final bool autofocus;
  final String? semanticLabel;
  final bool button;
  final bool? checked;
  final bool? expanded;
  final bool selected;
  final bool inMutuallyExclusiveGroup;
  final bool excludeSemantics;

  /// The fill when [selected]; otherwise the layer stays transparent over
  /// the page or uses [baseColor].
  final Color? selectedBackground;
  final Color? baseColor;
  final PircPressableShape shape;
  final BorderRadiusGeometry? borderRadius;
  final EdgeInsetsGeometry padding;
  final BoxConstraints? constraints;

  /// Small buttons shrink on press over 150 ms; whole rows do not.
  final bool shrinkOnPress;
  final bool showFocusRing;
  final MouseCursor? mouseCursor;
  final ValueChanged<bool>? onFocusChange;

  @override
  State<PircPressable> createState() => _PircPressableState();
}

class _PircPressableState extends State<PircPressable> {
  FocusNode? _internalFocus;
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  FocusNode get _focusNode =>
      widget.focusNode ??
      (_internalFocus ??= FocusNode(debugLabel: 'pirc-pressable'));

  bool get _enabled => widget.onTap != null;

  @override
  void dispose() {
    _internalFocus?.dispose();
    super.dispose();
  }

  void _activate() {
    if (!_enabled) return;
    widget.onTap!.call();
  }

  void _setPressed(bool value) {
    if (!_enabled || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    final enabled = _enabled;
    final focused = enabled && _focused && widget.showFocusRing;
    final shape = switch (widget.shape) {
      PircPressableShape.circle => const CircleBorder(),
      PircPressableShape.pill => const StadiumBorder(),
      PircPressableShape.rounded => RoundedRectangleBorder(
        borderRadius:
            widget.borderRadius ?? BorderRadius.circular(PircRadius.md),
      ),
    };
    final ring = BoxDecoration(
      shape: widget.shape == PircPressableShape.circle
          ? BoxShape.circle
          : BoxShape.rectangle,
      borderRadius: widget.shape == PircPressableShape.circle
          ? null
          : widget.shape == PircPressableShape.pill
          ? BorderRadius.circular(PircRadius.pill)
          : (widget.borderRadius ?? BorderRadius.circular(PircRadius.md)),
      border: focused
          ? Border.all(
              color: colors['accent.default'],
              width: PircSize.strokeFocus,
            )
          : null,
    );
    final background = !enabled && widget.baseColor == null
        ? Colors.transparent
        : _pressed
        ? colors['fill.hoverStrong']
        : (_hovered || focused)
        ? colors['fill.hover']
        : widget.selected && widget.selectedBackground != null
        ? widget.selectedBackground!
        : (widget.baseColor ?? Colors.transparent);
    final surface = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: ring,
      child: Material(
        color: background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shadowColor: Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: widget.padding,
          child: ConstrainedBox(
            constraints: widget.constraints ?? const BoxConstraints(),
            child: widget.child,
          ),
        ),
      ),
    );
    final scaled = AnimatedScale(
      scale: enabled && _pressed && widget.shrinkOnPress && policy.moves
          ? PircMotion.pressScale
          : 1.0,
      duration: policy.moves ? PircMotion.pressDuration : Duration.zero,
      curve: policy.transitionCurve(PircMotion.ease),
      alignment: Alignment.center,
      child: surface,
    );
    final gesture = enabled
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _activate,
            onTapDown: (_) => _setPressed(true),
            onTapUp: (_) => _setPressed(false),
            onTapCancel: () => _setPressed(false),
            child: scaled,
          )
        : scaled;
    final focusable = FocusableActionDetector(
      enabled: enabled,
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      mouseCursor: enabled
          ? (widget.mouseCursor ?? SystemMouseCursors.click)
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
        if (enabled && _hovered != value) {
          setState(() => _hovered = value);
        }
      },
      onFocusChange: (value) {
        if (_focused == value) return;
        setState(() => _focused = value);
        widget.onFocusChange?.call(value);
      },
      child: gesture,
    );
    return Semantics(
      container: true,
      button: widget.button,
      enabled: enabled,
      selected:
          widget.button &&
              widget.checked == null &&
              (widget.selected ||
                  widget.inMutuallyExclusiveGroup ||
                  widget.selectedBackground != null)
          ? widget.selected
          : null,
      checked: widget.checked,
      expanded: widget.expanded,
      inMutuallyExclusiveGroup: widget.inMutuallyExclusiveGroup,
      label: widget.semanticLabel,
      onTap: enabled ? _activate : null,
      excludeSemantics: widget.excludeSemantics,
      child: focusable,
    );
  }
}
