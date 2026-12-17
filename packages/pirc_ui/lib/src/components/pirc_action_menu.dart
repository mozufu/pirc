import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'select_menu_overlay.dart';
import 'select_option_row.dart';

/// Opens the shared anchored action menu near [anchorRect] or [anchorPoint].
///
/// Items are [PircSelectOption]s: they can be disabled, danger-coloured,
/// separated by a hairline ([PircSelectOption.dividerBefore]), carry a
/// Lucide icon, and show the selected check when their value equals [value].
/// The returned future is [PircSelected] on selection (including a null
/// value when `T` is nullable) and [PircCancelled] on dismissal.
Future<PircSelectResult<T>> showPircActionMenu<T>(
  BuildContext context, {
  required List<PircSelectOption<T>> items,
  T? value,
  Rect? anchorRect,
  Offset? anchorPoint,
  String? semanticLabel,
  String? barrierLabel,
  bool matchAnchorWidth = false,
  double minWidth = 200,
  double maxWidth = 360,
  double maxHeight = 336,
  bool selectionGroup = false,
}) {
  final Rect rect;
  if (anchorRect != null) {
    rect = anchorRect;
  } else if (anchorPoint != null) {
    rect = Rect.fromLTWH(anchorPoint.dx, anchorPoint.dy, 0, 0);
  } else {
    throw ArgumentError(
      'showPircActionMenu needs an anchorRect or anchorPoint.',
    );
  }
  return showPircAnchoredMenu<T>(
    context,
    options: items,
    value: value,
    anchorRect: () => rect,
    semanticLabel: semanticLabel,
    barrierLabel: barrierLabel,
    matchAnchorWidth: matchAnchorWidth,
    minWidth: minWidth,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    selectionGroup: selectionGroup,
  );
}

/// The shared action/more menu trigger.
///
/// It replaces framework popup menus: an [icon] trigger is a 44 px circular
/// surface, a [child] trigger keeps the caller's layout (for example a
/// panel tab) inside a focusable 44 px minimum target. The trigger has
/// token hover/pressed/focus states, a token-styled [tooltip], keyboard
/// activation (Enter/Space/Arrow keys), and restores focus after closing.
/// The opened list is the anchored menu with danger, divider, icon and
/// selected check styles shared with [PircSelectOption]/[PircOptionRow].
class PircActionMenu<T> extends StatefulWidget {
  const PircActionMenu({
    super.key,
    required this.items,
    this.onSelected,
    this.value,
    this.child,
    this.icon,
    this.tooltip,
    this.semanticLabel,
    this.semanticValue,
    this.enabled = true,
    this.focusNode,
    this.autofocus = false,
    this.selectionGroup = false,
    this.matchAnchorWidth = false,
    this.minMenuWidth = 200,
    this.maxMenuWidth = 360,
    this.menuMaxHeight = 336,
  });

  final List<PircSelectOption<T>> items;
  final ValueChanged<T>? onSelected;

  /// The current/selected item for the check mark.
  final T? value;
  final Widget? child;
  final IconData? icon;
  final String? tooltip;
  final String? semanticLabel;
  final String? semanticValue;
  final bool enabled;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool selectionGroup;
  final bool matchAnchorWidth;
  final double minMenuWidth;
  final double maxMenuWidth;
  final double menuMaxHeight;

  @override
  State<PircActionMenu<T>> createState() => _PircActionMenuState<T>();
}

class _PircActionMenuState<T> extends State<PircActionMenu<T>> {
  FocusNode? _internalFocus;
  final _anchorKey = GlobalKey();
  Rect? _lastAnchor;
  bool _opening = false;
  bool _hover = false;
  bool _pressed = false;
  bool _focusHighlight = false;

  FocusNode get _focusNode =>
      widget.focusNode ??
      (_internalFocus ??= FocusNode(debugLabel: 'pirc-action-menu'));

  bool get _enabled =>
      widget.enabled && widget.onSelected != null && widget.items.isNotEmpty;

  @override
  void dispose() {
    _internalFocus?.dispose();
    super.dispose();
  }

  Rect _currentAnchor() {
    final render = _anchorKey.currentContext?.findRenderObject();
    if (render is RenderBox && render.hasSize) {
      return _lastAnchor = render.localToGlobal(Offset.zero) & render.size;
    }
    return _lastAnchor ?? Rect.zero;
  }

  Future<void> _open() async {
    if (!_enabled || _opening) return;
    setState(() => _opening = true);
    final result = await showPircAnchoredMenu<T>(
      context,
      options: widget.items,
      value: widget.value,
      anchorRect: _currentAnchor,
      semanticLabel: widget.semanticLabel ?? widget.tooltip,
      matchAnchorWidth: widget.matchAnchorWidth,
      minWidth: widget.minMenuWidth,
      maxWidth: widget.maxMenuWidth,
      maxHeight: widget.menuMaxHeight,
      selectionGroup: widget.selectionGroup,
    );
    if (!mounted) return;
    setState(() => _opening = false);
    final route = ModalRoute.of(context);
    if ((route == null || route.isCurrent) && _enabled) {
      _focusNode.requestFocus();
    }
    if (result case PircSelected<T>(:final value)) {
      widget.onSelected?.call(value);
    }
  }

  Widget _trigger(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    final active = _opening || _focusHighlight;
    final borderColor = active ? colors['accent.default'] : Colors.transparent;
    final Widget visual;
    if (widget.child != null) {
      final background = !_enabled
          ? Colors.transparent
          : _pressed
          ? colors['fill.hoverStrong']
          : _hover
          ? colors['fill.hover']
          : Colors.transparent;
      visual = AnimatedContainer(
        duration: policy.fadeDuration,
        curve: policy.fadeCurve,
        constraints: const BoxConstraints(
          minHeight: PircSize.touchTargetMin,
          minWidth: PircSize.touchTargetMin,
        ),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(PircRadius.md),
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(PircRadius.md),
          border: Border.all(color: borderColor, width: 1.5),
        ),
        child: Align(
          alignment: Alignment.center,
          heightFactor: 1,
          child: widget.child,
        ),
      );
    } else {
      final background = _pressed
          ? colors['fill.hoverStrong']
          : _hover
          ? colors['fill.hover']
          : Colors.transparent;
      visual = AnimatedContainer(
        duration: policy.fadeDuration,
        curve: policy.fadeCurve,
        width: PircSize.touchTargetMin,
        height: PircSize.touchTargetMin,
        decoration: BoxDecoration(color: background, shape: BoxShape.circle),
        foregroundDecoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: borderColor, width: 1.5),
        ),
        child: Center(
          child: Icon(
            widget.icon ?? LucideIcons.ellipsis,
            size: PircSize.iconBar,
            color: _enabled
                ? (_hover || active
                      ? colors['text.primary']
                      : colors['text.secondary'])
                : colors['text.faint'],
          ),
        ),
      );
    }

    final semanticsLabel = widget.semanticLabel ?? widget.tooltip;
    final interactive = FocusableActionDetector(
      enabled: _enabled,
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      mouseCursor: _enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.arrowDown): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.arrowUp): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _open();
            return null;
          },
        ),
      },
      onShowHoverHighlight: (value) {
        if (_hover == value) return;
        setState(() => _hover = value);
      },
      onShowFocusHighlight: (value) {
        if (_focusHighlight == value) return;
        setState(() => _focusHighlight = value);
      },
      child: Semantics(
        button: true,
        enabled: _enabled,
        label: semanticsLabel,
        value: widget.semanticValue,
        onTap: _enabled ? _open : null,
        excludeSemantics: semanticsLabel != null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _enabled ? _open : null,
          onTapDown: _enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: _enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: _enabled ? () => setState(() => _pressed = false) : null,
          child: KeyedSubtree(key: _anchorKey, child: visual),
        ),
      ),
    );
    Widget result = _enabled
        ? interactive
        : Opacity(opacity: 0.45, child: interactive);
    if (widget.tooltip != null) {
      result = PircOverlayTooltip(message: widget.tooltip!, child: result);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) => _trigger(context);
}
