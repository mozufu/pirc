part of 'time_picker.dart';

class _PeriodToggle extends StatelessWidget {
  const _PeriodToggle({
    required this.selected,
    required this.onSelected,
    required this.labels,
  });

  final DayPeriod selected;
  final ValueChanged<DayPeriod> onSelected;
  final (String, String) labels;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final style = Theme.of(context).textTheme.labelLarge?.copyWith(
      fontSize: PircType.segment.size,
      fontWeight: FontWeight.w500,
    );
    Widget item(DayPeriod period, String label, Key key) {
      final isSelected = selected == period;
      return _PircPressable(
        key: key,
        onTap: () => onSelected(period),
        selected: isSelected,
        semanticLabel: label,
        excludeSemantics: true,
        button: true,
        checked: isSelected,
        inMutuallyExclusiveGroup: true,
        borderRadius: BorderRadius.circular(PircRadius.sm),
        selectedBackground: colors['accent.default'],
        constraints: const BoxConstraints(minWidth: 60, minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Text(
          label,
          style: style?.copyWith(
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: colors[isSelected ? 'accent.on' : 'text.muted'],
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors['fill.hover'],
        borderRadius: BorderRadius.circular(PircRadius.md),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            item(DayPeriod.am, labels.$1, const Key('time-picker-period-am')),
            item(DayPeriod.pm, labels.$2, const Key('time-picker-period-pm')),
          ],
        ),
      ),
    );
  }
}

class _TimeInputField extends StatelessWidget {
  const _TimeInputField({
    required this.fieldKey,
    required this.label,
    required this.controller,
    required this.focusNode,
    required this.hasError,
    required this.textInputAction,
    required this.onChanged,
    required this.onSubmitted,
    required this.onTap,
    required this.textTheme,
    required this.colors,
  });

  final Key fieldKey;
  final String label;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool hasError;
  final TextInputAction textInputAction;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onTap;
  final TextTheme textTheme;
  final PircColorTokens colors;

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(PircRadius.md),
      borderSide: BorderSide.none,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(
            start: PircSpacing.stackXs,
            bottom: PircSpacing.stackXs,
          ),
          child: Text(
            label,
            style: textTheme.labelSmall?.copyWith(color: colors['text.muted']),
          ),
        ),
        TextField(
          contextMenuBuilder: pircTextMenu,
          key: fieldKey,
          controller: controller,
          focusNode: focusNode,
          keyboardType: TextInputType.number,
          textInputAction: textInputAction,
          textAlign: TextAlign.center,
          maxLength: 2,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(2),
          ],
          style: textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: colors['text.primary'],
          ),
          cursorColor: colors['accent.default'],
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          onTap: onTap,
          decoration: InputDecoration(
            counterText: '',
            filled: true,
            fillColor: colors['surface.subtle'],
            contentPadding: const EdgeInsets.symmetric(
              horizontal: PircSpacing.stackSm,
              vertical: PircSpacing.stackMd,
            ),
            border: border,
            enabledBorder: hasError
                ? border.copyWith(
                    borderSide: BorderSide(
                      color: colors['status.danger'],
                      width: 1.5,
                    ),
                  )
                : border,
            focusedBorder: border.copyWith(
              borderSide: BorderSide(
                color: colors[hasError ? 'status.danger' : 'accent.default'],
                width: 1.5,
              ),
            ),
            errorBorder: border.copyWith(
              borderSide: BorderSide(
                color: colors['status.danger'],
                width: 1.5,
              ),
            ),
            focusedErrorBorder: border.copyWith(
              borderSide: BorderSide(
                color: colors['status.danger'],
                width: 1.5,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A pressable surface with hover, press, focus ring and semantics states in
/// the pirc vocabulary. Used by the time picker controls.
class _PircPressable extends StatefulWidget {
  const _PircPressable({
    super.key,
    required this.child,
    this.onTap,
    this.focusNode,
    this.selected = false,
    this.semanticLabel,
    this.excludeSemantics = false,
    this.button = true,
    this.checked,
    this.inMutuallyExclusiveGroup = false,
    this.borderRadius,
    this.selectedBackground,
    this.constraints,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final VoidCallback? onTap;
  final FocusNode? focusNode;
  final bool selected;
  final String? semanticLabel;
  final bool excludeSemantics;
  final bool button;
  final bool? checked;
  final bool inMutuallyExclusiveGroup;
  final BorderRadiusGeometry? borderRadius;
  final Color? selectedBackground;
  final BoxConstraints? constraints;
  final EdgeInsetsGeometry padding;

  @override
  State<_PircPressable> createState() => _PircPressableState();
}

class _PircPressableState extends State<_PircPressable> {
  bool _focused = false;
  bool _hovered = false;
  bool _pressed = false;

  void _activate() {
    if (widget.onTap == null) return;
    widget.onTap!();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final radius = widget.borderRadius ?? BorderRadius.circular(PircRadius.md);
    final background = widget.selected
        ? (widget.selectedBackground ?? colors['accent.soft'])
        : _pressed
        ? colors['fill.hoverStrong']
        : _hovered
        ? colors['fill.hover']
        : Colors.transparent;
    final body = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap != null ? _activate : null,
      onTapDown: widget.onTap != null
          ? (_) => setState(() => _pressed = true)
          : null,
      onTapUp: widget.onTap != null
          ? (_) => setState(() => _pressed = false)
          : null,
      onTapCancel: widget.onTap != null
          ? () => setState(() => _pressed = false)
          : null,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: radius,
          border: _focused
              ? Border.all(color: colors['accent.default'], width: 1.5)
              : null,
        ),
        child: ConstrainedBox(
          constraints:
              widget.constraints ??
              const BoxConstraints(
                minWidth: PircSize.touchTargetMin,
                minHeight: PircSize.touchTargetMin,
              ),
          child: Padding(
            padding: widget.padding,
            child: Center(widthFactor: 1, heightFactor: 1, child: widget.child),
          ),
        ),
      ),
    );
    final focusable = FocusableActionDetector(
      focusNode: widget.focusNode,
      enabled: widget.onTap != null,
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
      button: widget.button,
      enabled: widget.onTap != null,
      selected: widget.button && widget.checked == null
          ? widget.selected
          : null,
      checked: widget.checked,
      inMutuallyExclusiveGroup: widget.inMutuallyExclusiveGroup,
      label: widget.semanticLabel,
      excludeSemantics: widget.excludeSemantics,
      child: focusable,
    );
  }
}
