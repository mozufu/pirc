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
/// delete, live text input, …), labels custom items by their provided label
/// and wraps long rows inside the safe screen area instead of overflowing.
/// When the anchor is near the top it flips below the selection, stays above
/// the keyboard safe area and scrolls when a short window cannot show all
/// rows.
///
/// [onDismiss] handles Escape when focus is inside the toolbar (a toolbar
/// item is focused). With focus elsewhere, another layer owns the key: the
/// handler is local to the focused toolbar subtree, so stacked overlays never
/// dismiss together.
class PircTextSelectionToolbar extends StatelessWidget {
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

  /// Called when Escape is pressed while focus is inside the toolbar. The
  /// caller usually hides the selection toolbar and restores field focus.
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
        final material = Localizations.of<MaterialLocalizations>(
          context,
          MaterialLocalizations,
        );
        return switch (item.type) {
          ContextMenuButtonType.cut => localizations.cutButtonLabel,
          ContextMenuButtonType.copy => localizations.copyButtonLabel,
          ContextMenuButtonType.paste => localizations.pasteButtonLabel,
          ContextMenuButtonType.selectAll => localizations.selectAllButtonLabel,
          ContextMenuButtonType.lookUp => localizations.lookUpButtonLabel,
          ContextMenuButtonType.searchWeb => localizations.searchWebButtonLabel,
          ContextMenuButtonType.share => localizations.shareButtonLabel,
          ContextMenuButtonType.delete =>
            material?.deleteButtonTooltip ?? 'Delete',
          ContextMenuButtonType.liveTextInput =>
            material?.scanTextButtonLabel ?? 'Scan text',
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
  Widget build(BuildContext context) {
    if (buttonItems.isEmpty) return const SizedBox.shrink();
    final colors = PircColorTokens.of(context);
    final elevation = Theme.of(context).extension<PircElevationTokens>()!;
    final labels = [for (final item in buttonItems) labelFor(context, item)];
    final enabledItems = [
      for (var i = 0; i < buttonItems.length; i++)
        if (labels[i].isNotEmpty) i,
    ];
    if (enabledItems.isEmpty) return const SizedBox.shrink();

    final screen = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    const edge = 8.0;
    const gap = 8.0;
    final insets = EdgeInsets.fromLTRB(
      edge + padding.left,
      edge + padding.top,
      edge + padding.right,
      edge + math.max(padding.bottom, viewInsets.bottom),
    );
    final maxWidth = math.max(0.0, screen.width - insets.horizontal);
    final maxHeight = math.max(0.0, screen.height - insets.vertical);
    final primary = anchors.primaryAnchor;
    final secondary = anchors.secondaryAnchor ?? primary;
    final localAdjustment = Offset(insets.left, insets.top);

    final toolbar = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
      child: DecoratedBox(
        key: const Key('pirc-selection-toolbar-surface'),
        decoration: BoxDecoration(
          color: colors['surface.layer'],
          borderRadius: BorderRadius.circular(PircRadius.lg),
          boxShadow: elevation.overlayFloat,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(PircRadius.lg),
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.all(2),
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
          ),
        ),
      ),
    );

    return Padding(
      padding: insets,
      child: CustomSingleChildLayout(
        delegate: _SelectionToolbarLayoutDelegate(
          anchorAbove: primary - const Offset(0, gap) - localAdjustment,
          anchorBelow: secondary + const Offset(0, gap) - localAdjustment,
        ),
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              final dismiss = onDismiss;
              if (dismiss != null) {
                dismiss();
                return KeyEventResult.handled;
              }
            }
            return KeyEventResult.ignored;
          },
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: semanticLabel,
            child: FocusTraversalGroup(
              child: Material(type: MaterialType.transparency, child: toolbar),
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectionToolbarLayoutDelegate extends SingleChildLayoutDelegate {
  const _SelectionToolbarLayoutDelegate({
    required this.anchorAbove,
    required this.anchorBelow,
  });

  final Offset anchorAbove;
  final Offset anchorBelow;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxTop = math.max(0.0, size.height - childSize.height);
    final fitsAbove = anchorAbove.dy >= childSize.height;
    final fitsBelow = anchorBelow.dy + childSize.height <= size.height;
    final bool above;
    if (fitsAbove) {
      above = true;
    } else if (fitsBelow) {
      above = false;
    } else {
      final roomAbove = anchorAbove.dy;
      final roomBelow = size.height - anchorBelow.dy;
      above = roomAbove >= roomBelow;
    }
    final anchor = above ? anchorAbove : anchorBelow;
    final rawTop = above ? anchorAbove.dy - childSize.height : anchorBelow.dy;
    final top = rawTop.clamp(0.0, maxTop);
    final left = childSize.width >= size.width
        ? 0.0
        : TextSelectionToolbarLayoutDelegate.centerOn(
            anchor.dx,
            childSize.width,
            size.width,
          );
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(_SelectionToolbarLayoutDelegate oldDelegate) =>
      anchorAbove != oldDelegate.anchorAbove ||
      anchorBelow != oldDelegate.anchorBelow;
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
      fontSize: PircType.button.size,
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
