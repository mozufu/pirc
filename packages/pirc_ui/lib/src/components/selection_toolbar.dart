import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoLocalizations;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import '../tokens.g.dart';

/// The pirc-styled text selection toolbar.
///
/// Flutter builds the overlay entry and returns the platform's
/// [ContextMenuButtonItem]s for the field; this widget paints the opened menu
/// in pirc's surface and type tokens. It keeps the platform's button items,
/// order and actions (cut, copy, paste, select all, look up, search, share,
/// …), labels custom items by their provided label and wraps long rows inside
/// the screen width instead of overflowing. When the anchor is near the top it
/// flips below the selection and clamps horizontally to the screen.
///
/// [onDismiss], when provided, handles Escape while the toolbar is open,
/// whether focus stays in the field or moves to a toolbar item.
class PircTextSelectionToolbar extends StatefulWidget {
  const PircTextSelectionToolbar({
    super.key,
    required this.anchors,
    required this.buttonItems,
    this.onDismiss,
    this.autofocusFirst = false,
    this.semanticLabel,
  });

  /// Anchors in the editable field's global coordinates, as given by
  /// `EditableTextState.contextMenuAnchors`.
  final TextSelectionToolbarAnchors anchors;

  /// The platform's menu items for the field, or custom items with overridden
  /// callbacks (for example a Paste that also reads clipboard images).
  final List<ContextMenuButtonItem> buttonItems;

  /// Called when Escape is pressed while the toolbar is open. The caller
  /// usually hides the selection toolbar.
  final VoidCallback? onDismiss;

  /// Moves focus to the first enabled item when the toolbar opens. Off by
  /// default so pointer-opened selections keep focus in the field.
  final bool autofocusFirst;

  /// Optional name for the toolbar as a group.
  final String? semanticLabel;

  /// The localized label for [item] on the current platform. A custom [label]
  /// on the item always wins.
  static String labelFor(BuildContext context, ContextMenuButtonItem item) {
    if (item.label != null) return item.label!;
    switch (Theme.of(context).platform) {
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        final localizations = CupertinoLocalizations.of(context);
        return switch (item.type) {
          ContextMenuButtonType.cut => localizations.cutButtonLabel,
          ContextMenuButtonType.copy => localizations.copyButtonLabel,
          ContextMenuButtonType.paste => localizations.pasteButtonLabel,
          ContextMenuButtonType.selectAll => localizations.selectAllButtonLabel,
          ContextMenuButtonType.lookUp => localizations.lookUpButtonLabel,
          ContextMenuButtonType.searchWeb => localizations.searchWebButtonLabel,
          ContextMenuButtonType.share => localizations.shareButtonLabel,
          ContextMenuButtonType.delete ||
          ContextMenuButtonType.liveTextInput ||
          ContextMenuButtonType.custom => '',
        };
      case TargetPlatform.android:
      case TargetPlatform.fuchsia:
      case TargetPlatform.linux:
      case TargetPlatform.windows:
        final localizations = MaterialLocalizations.of(context);
        return switch (item.type) {
          ContextMenuButtonType.cut => localizations.cutButtonLabel,
          ContextMenuButtonType.copy => localizations.copyButtonLabel,
          ContextMenuButtonType.paste => localizations.pasteButtonLabel,
          ContextMenuButtonType.selectAll => localizations.selectAllButtonLabel,
          ContextMenuButtonType.delete =>
            localizations.deleteButtonTooltip.toUpperCase(),
          ContextMenuButtonType.lookUp => localizations.lookUpButtonLabel,
          ContextMenuButtonType.searchWeb => localizations.searchWebButtonLabel,
          ContextMenuButtonType.share => localizations.shareButtonLabel,
          ContextMenuButtonType.liveTextInput =>
            localizations.scanTextButtonLabel,
          ContextMenuButtonType.custom => '',
        };
    }
  }

  @override
  State<PircTextSelectionToolbar> createState() =>
      _PircTextSelectionToolbarState();
}

class _PircTextSelectionToolbarState extends State<PircTextSelectionToolbar> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    super.dispose();
  }

  bool _handleKey(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        widget.onDismiss != null) {
      widget.onDismiss!();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final buttonItems = widget.buttonItems;
    final anchors = widget.anchors;
    final autofocusFirst = widget.autofocusFirst;
    final semanticLabel = widget.semanticLabel;
    if (buttonItems.isEmpty) return const SizedBox.shrink();
    final colors = PircColorTokens.of(context);
    final elevation = Theme.of(context).extension<PircElevationTokens>()!;
    final labels = [
      for (final item in buttonItems)
        PircTextSelectionToolbar.labelFor(context, item),
    ];
    final enabledItems = [
      for (var i = 0; i < buttonItems.length; i++)
        if (labels[i].isNotEmpty) i,
    ];
    if (enabledItems.isEmpty) return const SizedBox.shrink();

    final screen = MediaQuery.sizeOf(context);
    final topPad = MediaQuery.paddingOf(context).top;
    const screenPadding = 8.0;
    const gap = 8.0;
    final localAdjustment = Offset(screenPadding, topPad + screenPadding);
    final primary = anchors.primaryAnchor;
    final secondary = anchors.secondaryAnchor ?? primary;
    final toolbar = _ToolbarSurface(
      maxWidth: math.max(0, screen.width - screenPadding * 2),
      child: Wrap(
        spacing: 2,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final index in enabledItems)
            _ToolbarButton(
              key: ValueKey(
                'selection-item-${buttonItems[index].type.name}-$index',
              ),
              label: labels[index],
              autofocus: autofocusFirst && index == enabledItems.first,
              onPressed: buttonItems[index].onPressed == null
                  ? null
                  : () => buttonItems[index].onPressed!.call(),
            ),
        ],
      ),
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        screenPadding,
        topPad + screenPadding,
        screenPadding,
        screenPadding,
      ),
      child: CustomSingleChildLayout(
        delegate: TextSelectionToolbarLayoutDelegate(
          anchorAbove: primary - const Offset(0, gap) - localAdjustment,
          anchorBelow: secondary + const Offset(0, gap) - localAdjustment,
        ),
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          label: semanticLabel,
          child: FocusTraversalGroup(
            child: Material(
              type: MaterialType.transparency,
              child: DecoratedBox(
                key: const Key('pirc-selection-toolbar-surface'),
                decoration: BoxDecoration(
                  color: colors['surface.layer'],
                  borderRadius: BorderRadius.circular(PircRadius.lg),
                  boxShadow: elevation.float,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: toolbar,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolbarSurface extends StatelessWidget {
  const _ToolbarSurface({required this.maxWidth, required this.child});

  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: maxWidth),
    child: child,
  );
}

class _ToolbarButton extends StatefulWidget {
  const _ToolbarButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.autofocus,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool autofocus;

  @override
  State<_ToolbarButton> createState() => _ToolbarButtonState();
}

class _ToolbarButtonState extends State<_ToolbarButton> {
  bool _focused = false;
  bool _hovered = false;
  bool _pressed = false;

  void _activate() {
    if (widget.onPressed == null) return;
    widget.onPressed!();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final textStyle = Theme.of(context).textTheme.labelLarge?.copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w500,
      color: colors[widget.onPressed == null ? 'text.faint' : 'text.primary'],
    );
    final enabled = widget.onPressed != null;
    final background = _pressed
        ? colors['fill.hoverStrong']
        : _hovered
        ? colors['fill.hover']
        : Colors.transparent;
    final body = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? _activate : null,
      onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
      onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(PircRadius.sm),
          border: _focused
              ? Border.all(color: colors['accent.default'], width: 1.5)
              : null,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: PircSize.touchTargetMin,
            minHeight: PircSize.touchTargetMin,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              widthFactor: 1,
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textStyle,
              ),
            ),
          ),
        ),
      ),
    );
    final focusable = FocusableActionDetector(
      autofocus: widget.autofocus,
      enabled: enabled,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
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
      onFocusChange: (value) {
        if (mounted) setState(() => _focused = value);
      },
      onShowHoverHighlight: (value) {
        if (mounted) setState(() => _hovered = value);
      },
      child: body,
    );
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: widget.label,
      excludeSemantics: true,
      child: focusable,
    );
  }
}
