import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../haptics.dart';
import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'inline_notice.dart';

/// `c-gl`: a group's title, `label.section` 32 from the edge.
class GroupLabel extends StatelessWidget {
  const GroupLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      PircSpacing.gutterGroupedText,
      22,
      PircSpacing.gutterGroupedText,
      6,
    ),
    child: Text(text, style: Theme.of(context).textTheme.labelMedium),
  );
}

/// `c-gn`: a note under a group, 12.5/18 muted (or `status.danger` for
/// an [error]).
class GroupNote extends StatelessWidget {
  const GroupNote(
    this.text, {
    super.key,
    this.error = false,
    this.textAlign,
    this.reference,
    this.padding = const EdgeInsets.fromLTRB(
      PircSpacing.gutterGroupedText,
      8,
      PircSpacing.gutterGroupedText,
      0,
    ),
  });

  final String text;
  final bool error;
  final TextAlign? textAlign;
  final EdgeInsetsGeometry padding;

  /// A [PircReferenceText] below the note, such as a failed request's ID.
  final String? reference;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final note = Text(
      text,
      textAlign: textAlign,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: error ? colors['status.danger'] : colors['text.muted'],
      ),
    );
    return Padding(
      padding: padding,
      child: switch (reference) {
        null => note,
        final reference => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            note,
            PircReferenceText(reference, textAlign: textAlign),
          ],
        ),
      },
    );
  }
}

/// `c-group`: rows on `surface.layer`, radius 16, 16 from the edges, with
/// a hairline between rows from the text start (16).
class GroupedList extends StatelessWidget {
  const GroupedList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: PircSpacing.gutterPhone),
      child: Material(
        color: colors['surface.layer'],
        borderRadius: BorderRadius.circular(PircRadius.lg),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, child) in children.indexed) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.only(left: PircSpacing.gutterPhone),
                  child: Container(height: 1, color: colors['line.hairline']),
                ),
              child,
            ],
          ],
        ),
      ),
    );
  }
}

/// The shared focusable press feedback for grouped rows and small controls.
///
/// Hover uses `fill.hover`; a pressed row uses `fill.hoverStrong`; keyboard
/// focus draws a 1.5 px inner accent ring and Enter/Space activate once.
class _Pressable extends StatefulWidget {
  const _Pressable({
    required this.child,
    this.onTap,
    this.enabled = true,
    this.focusNode,
    this.autofocus = false,
    this.baseColor = Colors.transparent,
    this.hoverColor,
    this.pressedColor,
    this.selected = false,
    this.borderRadius = BorderRadius.zero,
    this.focusBorderRadius,
    this.pressScale = 1.0,
    this.semanticLabel,
    this.semanticHint,
    this.semanticButton = true,
    this.semanticSelected,
    this.semanticChecked,
    this.semanticToggled,
    this.inMutuallyExclusiveGroup = false,
    this.excludeSemantics = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool enabled;
  final FocusNode? focusNode;
  final bool autofocus;
  final Color baseColor;
  final Color? hoverColor;
  final Color? pressedColor;
  final bool selected;
  final BorderRadius borderRadius;
  final BorderRadius? focusBorderRadius;
  final double pressScale;
  final String? semanticLabel;
  final String? semanticHint;
  final bool semanticButton;
  final bool? semanticSelected;
  final bool? semanticChecked;
  final bool? semanticToggled;
  final bool inMutuallyExclusiveGroup;
  final bool excludeSemantics;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  bool get _active => widget.enabled && widget.onTap != null;

  void _activate() {
    if (!_active) return;
    widget.onTap!.call();
  }

  void _setPressed(bool value) {
    if (!_active || _pressed == value) return;
    setState(() => _pressed = value);
  }

  void _setHovered(bool value) {
    if (!_active || _hovered == value) return;
    setState(() => _hovered = value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    final Color background;
    if (!_active) {
      background = widget.selected ? colors['fill.active'] : widget.baseColor;
    } else if (_pressed) {
      background = widget.pressedColor ?? colors['fill.hoverStrong'];
    } else if (_hovered) {
      background =
          widget.hoverColor ??
          (widget.selected ? colors['fill.active'] : colors['fill.hover']);
    } else if (widget.selected) {
      background = colors['fill.active'];
    } else {
      background = widget.baseColor;
    }
    final showFocus = _focused && _active;
    Widget content = AnimatedContainer(
      duration: policy.fadeDuration,
      curve: policy.fadeCurve,
      decoration: BoxDecoration(
        color: background,
        borderRadius: widget.borderRadius,
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: widget.focusBorderRadius ?? widget.borderRadius,
        border: Border.all(
          color: showFocus ? colors['accent.default'] : Colors.transparent,
          width: PircSize.strokeFocus,
        ),
      ),
      child: widget.child,
    );
    if (widget.pressScale != 1.0) {
      content = AnimatedScale(
        scale: _pressed && _active && policy.moves ? widget.pressScale : 1.0,
        duration: policy.fadeDuration,
        curve: policy.fadeCurve,
        child: content,
      );
    }
    final hasSemantics =
        _active ||
        widget.semanticLabel != null ||
        widget.semanticHint != null ||
        widget.semanticSelected != null ||
        widget.semanticChecked != null ||
        widget.semanticToggled != null ||
        widget.inMutuallyExclusiveGroup;
    if (!hasSemantics) {
      return Semantics(
        container: true,
        explicitChildNodes: true,
        child: content,
      );
    }
    Widget interactive = content;
    if (_active) {
      interactive = FocusableActionDetector(
        enabled: true,
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        mouseCursor: SystemMouseCursors.click,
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
        onFocusChange: (value) {
          if (_focused == value) return;
          setState(() => _focused = value);
        },
        child: MouseRegion(
          onEnter: (_) => _setHovered(true),
          onExit: (_) => _setHovered(false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: _activate,
            onTapDown: (_) => _setPressed(true),
            onTapUp: (_) => _setPressed(false),
            onTapCancel: () => _setPressed(false),
            child: content,
          ),
        ),
      );
    }
    return Semantics(
      container: true,
      label: widget.semanticLabel,
      hint: widget.semanticHint,
      button:
          widget.semanticButton && (widget.onTap != null || !widget.enabled),
      enabled: widget.enabled,
      focusable: _active,
      focused: _active && _focused,
      selected: widget.semanticSelected,
      checked: widget.semanticChecked,
      toggled: widget.semanticToggled,
      inMutuallyExclusiveGroup: widget.inMutuallyExclusiveGroup,
      onTap: _active ? _activate : null,
      excludeSemantics: widget.excludeSemantics,
      child: interactive,
    );
  }
}

/// `c-grow`: a grouped row, at least 56 high, 16 inside: [leading], the
/// title (`row`) with an optional subtitle (13/18 muted), [trailing].
class GroupedRow extends StatelessWidget {
  const GroupedRow({
    super.key,
    this.title,
    this.titleWidget,
    this.subtitle,
    this.subtitleWidget,
    this.leading,
    this.trailing,
    this.trailingActs = false,
    this.onTap,
    this.enabled = true,
    this.wrapTitle = true,
    this.wrapSubtitle = false,
    this.titleColor,
    this.semanticLabel,
    this.semanticHint,
    this.excludeSemantics = false,
    this.selected = false,
    this.showCheck = true,
    this.checked,
    this.toggled,
    this.inMutuallyExclusiveGroup = false,
    this.focusNode,
    this.autofocus = false,
  });

  final String? title;

  /// Replaces [title] (an editable field, a "＋ Add" label).
  final Widget? titleWidget;
  final String? subtitle;

  /// Replaces [subtitle] when the second line holds more than text (a
  /// progress bar, actions or wrapped content). Its text inherits
  /// `bodySmall`.
  final Widget? subtitleWidget;
  final Widget? leading;
  final Widget? trailing;

  /// Whether [trailing] is a control of its own, which a screen reader must
  /// reach beside the row instead of hearing the row's label only.
  final bool trailingActs;
  final VoidCallback? onTap;

  /// A disabled row is drawn at 45 %.
  final bool enabled;

  /// Lets the title wrap instead of ending with an ellipsis.
  final bool wrapTitle;

  /// Lets the subtitle wrap instead of ending with an ellipsis.
  final bool wrapSubtitle;
  final Color? titleColor;
  final String? semanticLabel;
  final String? semanticHint;
  final bool excludeSemantics;

  /// Selected rows use the selected fill token and read as selected; a
  /// check mark replaces an empty trailing slot when [showCheck] is true.
  final bool selected;
  final bool showCheck;

  /// A checked radio-style state; takes precedence over [selected] for
  /// semantics so mutually exclusive groups are not read twice.
  final bool? checked;

  /// A switch-style state; takes precedence over [selected] for semantics.
  final bool? toggled;
  final bool inMutuallyExclusiveGroup;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final title = this.title;
    final subtitle = this.subtitle;
    final Widget? builtTrailing =
        trailing ??
        (selected && showCheck && onTap != null
            ? Icon(
                LucideIcons.check,
                size: PircSize.iconRow,
                color: colors['accent.default'],
              )
            : null);
    final semanticSelected = checked == null && toggled == null && onTap != null
        ? selected
        : null;
    final interactiveSemantics =
        onTap != null || checked != null || toggled != null;
    final effectiveSemanticLabel =
        semanticLabel ??
        (interactiveSemantics && title != null
            ? [
                title,
                if (subtitle != null && subtitle.isNotEmpty) subtitle,
              ].join('\n')
            : null);
    // A row that says what it shows in its own label hides the rest.
    final rowSpeaks =
        excludeSemantics ||
        (effectiveSemanticLabel != null &&
            effectiveSemanticLabel != semanticLabel);
    Widget said(Widget child) => trailingActs
        ? ExcludeSemantics(excluding: rowSpeaks, child: child)
        : child;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.gutterPhone,
          vertical: 8,
        ),
        child: Row(
          spacing: 12,
          children: [
            if (leading != null) said(leading!),
            Expanded(
              child: said(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 1,
                  children: [
                    if (titleWidget != null)
                      titleWidget!
                    else if (title != null)
                      Text(
                        title,
                        maxLines: wrapTitle ? null : 1,
                        overflow: wrapTitle ? null : TextOverflow.ellipsis,
                        style: text.bodyMedium?.copyWith(color: titleColor),
                      ),
                    if (subtitleWidget != null)
                      DefaultTextStyle.merge(
                        style: text.bodySmall,
                        child: subtitleWidget!,
                      )
                    else if (subtitle != null && subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: wrapSubtitle ? null : 1,
                        overflow: wrapSubtitle ? null : TextOverflow.ellipsis,
                        style: text.bodySmall,
                      ),
                  ],
                ),
              ),
            ),
            ?builtTrailing,
          ],
        ),
      ),
    );
    Widget pressable = _Pressable(
      onTap: onTap,
      enabled: enabled,
      focusNode: focusNode,
      autofocus: autofocus,
      selected: selected,
      semanticLabel: effectiveSemanticLabel,
      semanticHint: semanticHint,
      semanticSelected: semanticSelected,
      semanticChecked: checked,
      semanticToggled: toggled,
      inMutuallyExclusiveGroup: inMutuallyExclusiveGroup,
      excludeSemantics: rowSpeaks && !trailingActs,
      focusBorderRadius: BorderRadius.circular(PircRadius.md),
      child: row,
    );
    if (!enabled) pressable = Opacity(opacity: 0.45, child: pressable);
    return pressable;
  }
}

/// A grouped preference row whose whole surface toggles one shared switch.
///
/// The row is one focusable tap target and one labelled toggle semantics
/// node; the [PircSwitch] inside it is visual only. The light haptic fires
/// once per toggle.
class GroupedSwitchRow extends StatelessWidget {
  const GroupedSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    required this.value,
    required this.onChanged,
    this.wrapSubtitle = false,
    this.semanticLabel,
    this.semanticHint,
    this.titleColor,
    this.haptic = true,
    this.switchKey,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool wrapSubtitle;
  final String? semanticLabel;
  final String? semanticHint;
  final Color? titleColor;

  /// Optional key for the visual [PircSwitch]; existing call sites keep
  /// locating and tapping it directly.
  final Key? switchKey;

  /// Whether toggling the row gives the shared light haptic immediately.
  /// A caller whose save reports success or refusal with the haptic turns
  /// this off so one action still gives exactly one.
  final bool haptic;

  void _change(BuildContext context, bool next) {
    if (haptic) PircHaptics.light(context);
    onChanged!(next);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return GroupedRow(
      title: title,
      subtitle: subtitle,
      leading: leading,
      wrapSubtitle: wrapSubtitle,
      titleColor: titleColor,
      enabled: enabled,
      showCheck: false,
      toggled: value,
      semanticLabel: semanticLabel ?? title,
      semanticHint: semanticHint ?? subtitle,
      excludeSemantics: true,
      onTap: enabled ? () => _change(context, !value) : null,
      trailing: ExcludeFocus(
        child: ExcludeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            // Absorb the row's tap when the pointer is on the switch:
            // PircSwitch handles its own tap and drag there, and this
            // prevents a second row toggle.
            onTap: enabled ? () {} : null,
            child: PircSwitch(
              key: switchKey,
              value: value,
              dimWhenDisabled: false,
              haptic: false,
              onChanged: enabled ? (next) => _change(context, next) : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// `c-switch`: 52 × 32, `line.strong` off and `accent.default` on, with a
/// 24 white knob. Null [onChanged] disables it (drawn at 50 %).
///
/// The knob follows a horizontal drag; release or tap settles it over
/// `enter` 300 ms while the track colour settles over `standard` 250 ms.
class PircSwitch extends StatefulWidget {
  const PircSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    this.dimWhenDisabled = true,
    this.haptic = true,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  /// Whether a toggle gives the shared light haptic. A shared
  /// [GroupedSwitchRow] owns the haptic for the whole row and turns this
  /// off so a drag or tap on the switch still gives exactly one.
  final bool haptic;

  /// A row with its own disabled treatment can suppress this one so the
  /// two opacities do not multiply.
  final bool dimWhenDisabled;

  @override
  State<PircSwitch> createState() => _PircSwitchState();
}

class _PircSwitchState extends State<PircSwitch> {
  double? _dragFraction;
  int? _pointerId;
  Offset _downPosition = Offset.zero;
  double _dragStartFraction = 0;
  bool _dragging = false;
  bool _focused = false;

  bool get _enabled => widget.onChanged != null;

  @override
  void didUpdateWidget(covariant PircSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled) {
      _pointerId = null;
      _dragging = false;
      _dragFraction = null;
    }
  }

  void _toggle() {
    if (!_enabled) return;
    if (widget.haptic) PircHaptics.light(context);
    widget.onChanged!(!widget.value);
  }

  void _pointerDown(PointerDownEvent event) {
    if (!_enabled || _pointerId != null) return;
    _pointerId = event.pointer;
    _downPosition = event.position;
    _dragStartFraction = widget.value ? 1.0 : 0.0;
    _dragging = false;
    _dragFraction = null;
  }

  void _pointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointerId) return;
    final delta = event.position - _downPosition;
    if (!_dragging) {
      if (delta.distance <= kTouchSlop) return;
      if (delta.dx.abs() <= delta.dy.abs()) {
        // A vertical scroll keeps the pointer without toggling the switch.
        _pointerId = null;
        return;
      }
      _dragging = true;
    }
    // Travel of the 24 px knob across the 52 px track is 20 px.
    setState(() {
      _dragFraction = (_dragStartFraction + delta.dx / 20).clamp(0.0, 1.0);
    });
  }

  void _pointerUp(PointerUpEvent event) {
    if (event.pointer != _pointerId) return;
    _pointerId = null;
    if (!_dragging) {
      _toggle();
      return;
    }
    _dragging = false;
    final target = (_dragFraction ?? _dragStartFraction) > 0.5;
    setState(() => _dragFraction = null);
    if (target != widget.value) {
      if (widget.haptic) PircHaptics.light(context);
      widget.onChanged!(target);
    }
  }

  void _pointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointerId) return;
    _pointerId = null;
    _dragging = false;
    if (_dragFraction != null) {
      setState(() => _dragFraction = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    final enabled = _enabled;
    final colors0 = colors['line.strong'];
    final colors1 = colors['accent.default'];
    final fraction = _dragFraction ?? (widget.value ? 1.0 : 0.0);
    final dragging = _dragFraction != null;
    final trackColor = dragging
        ? Color.lerp(colors0, colors1, fraction)!
        : (widget.value ? colors1 : colors0);
    final track = SizedBox(
      width: 52,
      height: 32,
      child: AnimatedContainer(
        duration: dragging
            ? Duration.zero
            : policy.transition(PircMotion.standard),
        curve: policy.transitionCurve(PircMotion.ease),
        decoration: BoxDecoration(
          color: trackColor,
          borderRadius: BorderRadius.circular(16),
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: _focused && enabled
                ? colors['accent.default']
                : Colors.transparent,
            width: PircSize.strokeFocus,
          ),
        ),
        child: Stack(
          children: [
            AnimatedPositioned(
              // Changing to reduced/off mid-flight rebuilds at the target so
              // the knob finishes immediately instead of continuing.
              key: ValueKey(policy.moves && !dragging),
              duration: dragging
                  ? Duration.zero
                  : (policy.moves ? PircMotion.enter : Duration.zero),
              curve: policy.moves ? PircMotion.enterCurve : Curves.linear,
              left: 4 + 20 * fraction,
              top: 4,
              width: 24,
              height: 24,
              child: Container(
                key: const ValueKey('pirc-switch-knob'),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x40000000),
                      blurRadius: 3,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    Widget body = track;
    if (!enabled && widget.dimWhenDisabled) {
      body = Opacity(opacity: 0.5, child: body);
    }
    final focusable = FocusableActionDetector(
      enabled: enabled,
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
            _toggle();
            return null;
          },
        ),
      },
      onFocusChange: (value) {
        if (!enabled || _focused == value) return;
        setState(() => _focused = value);
      },
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: enabled ? _pointerDown : null,
        onPointerMove: enabled ? _pointerMove : null,
        onPointerUp: enabled ? _pointerUp : null,
        onPointerCancel: enabled ? _pointerCancel : null,
        child: body,
      ),
    );
    // The switch is a small control; its focus ring remains visible without
    // shrinking the knob or changing its 52 x 32 geometry.
    return Semantics(
      container: true,
      toggled: widget.value,
      enabled: enabled,
      label: widget.semanticLabel,
      onTap: enabled ? _toggle : null,
      excludeSemantics: true,
      child: focusable,
    );
  }
}

/// One choice of a [Segmented].
@immutable
class SegmentedItem<T> {
  const SegmentedItem(this.value, this.label, {this.key});
  final T value;
  final String label;
  final Key? key;
}

/// `c-seg`: equal segments 36 high in a 3-padded track (radius 12); the
/// chosen one on a single `surface.layer` block that slides with
/// `standard` (250 ms). [strong] uses the `fill.hoverStrong` track the E
/// steps use.
class Segmented<T> extends StatefulWidget {
  const Segmented({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
    this.strong = false,
    this.semanticLabel,
    this.touchMargin = 0,
  });

  /// Clear space above and below the track that also picks a segment, for a
  /// place where the track alone is too low to touch.
  final double touchMargin;

  final List<SegmentedItem<T>> items;
  final T? selected;
  final ValueChanged<T>? onSelected;
  final bool strong;
  final String? semanticLabel;

  @override
  State<Segmented<T>> createState() => _SegmentedState<T>();
}

class _SegmentedState<T> extends State<Segmented<T>> {
  double? _lastCellWidth;
  double? _lastTotalWidth;
  int? _lastCount;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    final style = Theme.of(context).textTheme.labelLarge;
    final enabled = widget.onSelected != null;
    final items = widget.items;
    final selected = widget.selected;
    final selectedIndex = items.indexWhere((item) => item.value == selected);
    const trackPadding = 3.0;
    const spacing = 2.0;
    const horizontalPadding = 4.0;
    final textScaler = MediaQuery.textScalerOf(context);
    var maxLabelWidth = 0.0;
    for (final item in items) {
      final painter = TextPainter(
        text: TextSpan(
          text: item.label,
          style: style?.copyWith(fontSize: PircType.segment.size),
        ),
        maxLines: 1,
        textDirection: Directionality.of(context),
        textScaler: textScaler,
      )..layout();
      if (painter.width > maxLabelWidth) maxLabelWidth = painter.width;
      painter.dispose();
    }
    final naturalCellWidth = (maxLabelWidth + horizontalPadding * 2).clamp(
      44.0,
      double.infinity,
    );
    final naturalInnerWidth =
        naturalCellWidth * items.length +
        spacing * (items.length - 1).clamp(0, 1 << 30);

    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.hasBoundedWidth;
        final tight = bounded && constraints.minWidth >= constraints.maxWidth;
        final double innerWidth;
        final double cellWidth;
        if (tight) {
          innerWidth = (constraints.maxWidth - trackPadding * 2).clamp(
            0.0,
            double.infinity,
          );
          cellWidth = items.isEmpty
              ? 0.0
              : ((innerWidth - spacing * (items.length - 1)) / items.length)
                    .clamp(0.0, double.infinity);
        } else {
          final maxWidth = bounded ? constraints.maxWidth : double.infinity;
          final naturalTotal = naturalInnerWidth + trackPadding * 2;
          final total = maxWidth.isFinite && naturalTotal > maxWidth
              ? maxWidth
              : naturalTotal;
          innerWidth = (total - trackPadding * 2).clamp(0.0, double.infinity);
          cellWidth = items.isEmpty
              ? 0.0
              : ((innerWidth - spacing * (items.length - 1)) / items.length)
                    .clamp(0.0, double.infinity);
        }
        final widthChanged =
            _lastCellWidth != null &&
            (_lastCellWidth != cellWidth ||
                _lastTotalWidth != innerWidth ||
                _lastCount != items.length);
        _lastCellWidth = cellWidth;
        _lastTotalWidth = innerWidth;
        _lastCount = items.length;
        final duration = widthChanged || !policy.moves
            ? Duration.zero
            : policy.transition(PircMotion.standard);
        final curve = policy.transitionCurve(PircMotion.ease);
        Widget track = Container(
          width: innerWidth + trackPadding * 2,
          padding: const EdgeInsets.all(trackPadding),
          decoration: BoxDecoration(
            color: colors[widget.strong ? 'fill.hoverStrong' : 'fill.hover'],
            borderRadius: BorderRadius.circular(PircRadius.md),
          ),
          child: SizedBox(
            width: innerWidth,
            height: PircSize.segmentHeight,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (selectedIndex >= 0)
                  AnimatedPositioned(
                    key: const ValueKey('segmented-indicator'),
                    duration: duration,
                    curve: curve,
                    left: selectedIndex * (cellWidth + spacing),
                    top: 0,
                    width: cellWidth,
                    height: PircSize.segmentHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors['surface.layer'],
                        borderRadius: BorderRadius.circular(PircRadius.md - 2),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x14000000),
                            blurRadius: 2,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                Row(
                  spacing: spacing,
                  children: [
                    for (final item in items)
                      SizedBox(
                        width: cellWidth,
                        height: PircSize.segmentHeight,
                        child: _SegmentButton<T>(
                          key: item.key,
                          label: item.label,
                          selected: item.value == selected,
                          enabled: enabled,
                          style: style,
                          onTap: enabled
                              ? () {
                                  if (item.value != selected) {
                                    PircHaptics.light(context);
                                  }
                                  widget.onSelected!(item.value);
                                }
                              : null,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
        if (!enabled) {
          track = Opacity(opacity: 0.45, child: track);
        }
        return Semantics(
          label: widget.semanticLabel,
          container: true,
          // A touch beside a segment, on the track or its margin, picks it.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTapUp: !enabled || items.isEmpty
                ? null
                : (details) {
                    final index =
                        ((details.localPosition.dx - trackPadding) /
                                (cellWidth + spacing))
                            .floor()
                            .clamp(0, items.length - 1);
                    final value = items[index].value;
                    if (value != selected) PircHaptics.light(context);
                    widget.onSelected!(value);
                  },
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: widget.touchMargin),
              child: track,
            ),
          ),
        );
      },
    );
  }
}

class _SegmentButton<T> extends StatelessWidget {
  const _SegmentButton({
    super.key,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.style,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final TextStyle? style;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return _Pressable(
      onTap: onTap,
      enabled: enabled,
      selected: false,
      hoverColor: colors['fill.hover'],
      pressedColor: colors['fill.hoverStrong'],
      borderRadius: BorderRadius.circular(PircRadius.md - 2),
      pressScale: PircMotion.pressScale,
      semanticLabel: label,
      semanticButton: true,
      semanticChecked: selected,
      inMutuallyExclusiveGroup: true,
      excludeSemantics: true,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            style: style?.copyWith(
              fontSize: PircType.segment.size,
              color: colors[selected ? 'text.primary' : 'text.muted'],
            ),
          ),
        ),
      ),
    );
  }
}

/// `c-chip`: 38 high, pill, `fill.hover` with 14 `text.secondary`; on,
/// the ink fill with 500 text.
class PillChip extends StatelessWidget {
  const PillChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final enabled = onTap != null;
    final chip = _Pressable(
      onTap: onTap,
      enabled: enabled,
      baseColor: colors[selected ? 'action.primary' : 'fill.hover'],
      hoverColor: colors[selected ? 'action.primary' : 'fill.hoverStrong'],
      pressedColor: colors[selected ? 'action.primary' : 'fill.hoverStrong'],
      borderRadius: BorderRadius.circular(PircRadius.pill),
      pressScale: PircMotion.pressScale,
      semanticLabel: label,
      semanticButton: true,
      semanticSelected: selected,
      excludeSemantics: true,
      child: SizedBox(
        height: 38,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Center(
            widthFactor: 1,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontSize: PircType.bodySmall.size,
                height: 20 / PircType.bodySmall.size,
                fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                color: colors[selected ? 'action.onPrimary' : 'text.secondary'],
              ),
            ),
          ),
        ),
      ),
    );
    return enabled ? chip : Opacity(opacity: 0.45, child: chip);
  }
}

/// `d-radio`: a grouped row with an 18 radio mark (5 accent border when
/// chosen), the title and a wrapping subtitle.
class RadioRow extends StatelessWidget {
  const RadioRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return GroupedRow(
      title: title,
      subtitle: subtitle,
      wrapSubtitle: true,
      selected: selected,
      showCheck: false,
      checked: selected,
      inMutuallyExclusiveGroup: true,
      onTap: onTap,
      leading: Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: selected
              ? Border.all(color: colors['accent.default'], width: 5)
              : Border.all(color: colors['line.strong'], width: 1.5),
        ),
      ),
    );
  }
}
