import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';

/// One option shown by a [PircSelectField], [PircSelectFormField],
/// [PircSelectSheet] or [PircActionMenu].
///
/// [value] is typed; a nullable `T` (for example `String?`) lets an option
/// represent "empty" while still being distinguishable from cancelling.
@immutable
class PircSelectOption<T> {
  const PircSelectOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
    this.leading,
    this.enabled = true,
    this.danger = false,
    this.dividerBefore = false,
    this.semanticLabel,
  });

  final T value;
  final String label;

  /// A second, wrapping line (the current model's provider, a note, …).
  final String? subtitle;

  /// A Lucide icon before the label.
  final IconData? icon;

  /// A custom leading widget (an avatar or swatch); replaces [icon].
  final Widget? leading;
  final bool enabled;
  final bool danger;

  /// Draws a hairline divider before this row; ignored on the first row.
  final bool dividerBefore;
  final String? semanticLabel;
}

/// The result of a select or action menu: choosing the empty/null option is
/// [PircSelected]; cancelling (Esc, Back, tap outside, close) is
/// [PircCancelled].
sealed class PircSelectResult<T> {
  const PircSelectResult();

  bool get isSelected => this is PircSelected<T>;
  bool get isCancelled => this is PircCancelled<T>;
}

/// An option was chosen. When `T` is nullable, [value] may be null.
final class PircSelected<T> extends PircSelectResult<T> {
  const PircSelected(this.value);
  final T value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PircSelected<T> && other.value == value;

  @override
  int get hashCode => Object.hash(PircSelected<T>, value);

  @override
  String toString() => 'PircSelected<$T>($value)';
}

/// The menu or sheet was dismissed without choosing an option.
final class PircCancelled<T> extends PircSelectResult<T> {
  const PircCancelled();

  @override
  bool operator ==(Object other) => other is PircCancelled<T>;

  @override
  int get hashCode => runtimeType.hashCode;

  @override
  String toString() => 'PircCancelled<$T>()';
}

/// A shared hairline divider between option rows.
class PircMenuDivider extends StatelessWidget {
  const PircMenuDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: PircSpacing.stackXs),
      child: SizedBox(
        height: PircSize.strokeBorder,
        child: ColoredBox(color: colors['line.hairline']),
      ),
    );
  }
}

/// The reusable option/action row.
///
/// It is used by the dropdown menu, the long-list selection sheet and the
/// action menu, and can be used directly in a pirc-styled sheet. It has:
/// - a 48-high minimum touch target with wrapping label and subtitle;
/// - an inset, rounded hover/press fill (never a full-width Material ripple);
/// - a 1.5 px inner accent focus ring for keyboard focus;
/// - a Lucide check on the right when [selected], or, with [checked] set, a
///   checkbox on the left that reads as checked or not;
/// - [danger] text in `status.danger` and the shared disabled opacity;
/// - button/selected/enabled/group semantics.
///
/// Keyboard activation (Enter/Space) invokes [onTap] once. Arrow-key
/// traversal between sibling rows is owned by the containing menu/sheet.
class PircOptionRow extends StatefulWidget {
  const PircOptionRow({
    super.key,
    required this.label,
    this.subtitle,
    this.icon,
    this.leading,
    this.selected = false,
    this.danger = false,
    this.enabled = true,
    this.onTap,
    this.focusNode,
    this.autofocus = false,
    this.showCheck = true,
    this.semanticLabel,
    this.selectionGroup = false,
    this.checked,
    this.onFocusChange,
  });

  final String label;
  final String? subtitle;
  final IconData? icon;
  final Widget? leading;
  final bool selected;
  final bool danger;
  final bool enabled;
  final VoidCallback? onTap;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool showCheck;
  final String? semanticLabel;

  /// Marks the row as part of a mutually exclusive single-select group.
  final bool selectionGroup;

  /// Makes the row one choice of many: the row draws the themed checkbox,
  /// replacing [leading], [icon] and the check mark, and is announced as a
  /// checkbox in this state. [onTap] toggles it.
  final bool? checked;
  final ValueChanged<bool>? onFocusChange;

  @override
  State<PircOptionRow> createState() => _PircOptionRowState();
}

class _PircOptionRowState extends State<PircOptionRow> {
  FocusNode? _internalFocus;
  bool _pressed = false;
  bool _showHoverHighlight = false;
  bool _showFocusHighlight = false;

  FocusNode get _focusNode =>
      widget.focusNode ??
      (_internalFocus ??= FocusNode(debugLabel: 'pirc-option'));

  bool get _active => widget.enabled && widget.onTap != null;

  @override
  void dispose() {
    _internalFocus?.dispose();
    super.dispose();
  }

  void _activate() {
    if (!_active) return;
    widget.onTap!.call();
  }

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final policy = PircMotionPolicy.of(context);
    final enabled = _active;
    final danger = widget.danger;
    final foreground = danger
        ? colors['status.danger']
        : colors['text.primary'];
    final secondary = danger
        ? colors['status.danger']
        : colors['text.secondary'];
    final background = !enabled
        ? Colors.transparent
        : _pressed
        ? colors['fill.hoverStrong']
        : (_showHoverHighlight || _showFocusHighlight)
        ? colors['fill.hover']
        : Colors.transparent;
    final focusRing = _showFocusHighlight && enabled;
    final semanticText =
        widget.semanticLabel ??
        (widget.subtitle == null || widget.subtitle!.isEmpty
            ? widget.label
            : '${widget.label}, ${widget.subtitle}');
    Widget content = ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: PircSize.touchTargetPreferred,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.stackMd,
          vertical: PircSpacing.stackSm,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: PircSpacing.stackMd,
          children: [
            if (widget.checked != null)
              // The row is the control: the box only shows the state.
              SizedBox.square(
                dimension: PircSize.iconRow,
                child: ExcludeFocus(
                  child: IgnorePointer(
                    child: Checkbox(
                      value: widget.checked,
                      onChanged: enabled ? (_) {} : null,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
              )
            else if (widget.leading != null)
              widget.leading!
            else if (widget.icon != null)
              Icon(
                widget.icon,
                size: PircSize.iconRow,
                color: danger
                    ? colors['status.danger']
                    : colors['text.secondary'],
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  Text(
                    widget.label,
                    softWrap: true,
                    style: text.bodyMedium?.copyWith(color: foreground),
                  ),
                  if (widget.subtitle != null && widget.subtitle!.isNotEmpty)
                    Text(
                      widget.subtitle!,
                      softWrap: true,
                      style: text.bodySmall?.copyWith(color: secondary),
                    ),
                ],
              ),
            ),
            if (widget.showCheck && widget.checked == null)
              SizedBox(
                width: PircSize.iconRow,
                height: PircSize.iconRow,
                child: widget.selected
                    ? Icon(
                        LucideIcons.check,
                        size: PircSize.iconRow,
                        color: danger
                            ? colors['status.danger']
                            : colors['accent.default'],
                      )
                    : null,
              ),
          ],
        ),
      ),
    );

    Widget row = AnimatedContainer(
      duration: policy.fadeDuration,
      curve: policy.fadeCurve,
      constraints: const BoxConstraints(
        minHeight: PircSize.touchTargetPreferred,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(PircRadius.md),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(PircRadius.md),
        border: Border.all(
          color: focusRing ? colors['accent.default'] : Colors.transparent,
          width: PircSize.strokeFocus,
        ),
      ),
      child: content,
    );

    if (!enabled) {
      row = Opacity(opacity: PircGeometry.disabledOpacity, child: row);
    }

    row = FocusableActionDetector(
      enabled: enabled,
      focusNode: _focusNode,
      autofocus: widget.autofocus,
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
      onShowFocusHighlight: (value) {
        if (_showFocusHighlight == value) return;
        setState(() => _showFocusHighlight = value);
      },
      onShowHoverHighlight: (value) {
        if (_showHoverHighlight == value) return;
        setState(() => _showHoverHighlight = value);
      },
      onFocusChange: widget.onFocusChange,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: enabled ? _activate : null,
        onTapDown: enabled ? (_) => _setPressed(true) : null,
        onTapUp: enabled ? (_) => _setPressed(false) : null,
        onTapCancel: enabled ? () => _setPressed(false) : null,
        child: row,
      ),
    );

    return Semantics(
      container: true,
      button: widget.checked == null,
      checked: widget.checked,
      enabled: enabled,
      selected: widget.selected || widget.selectionGroup
          ? widget.selected
          : null,
      inMutuallyExclusiveGroup: widget.selectionGroup,
      label: semanticText,
      onTap: enabled ? _activate : null,
      excludeSemantics: true,
      child: row,
    );
  }
}
