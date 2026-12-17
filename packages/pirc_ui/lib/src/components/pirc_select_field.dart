import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'pirc_select_sheet.dart';
import 'select_menu_overlay.dart';
import 'select_option_row.dart';

/// How a [PircSelectField] looks and where it is placed.
enum PircSelectFieldVariant {
  /// A filled `surface.subtle` field, 52 high, for forms and dialogs.
  form,

  /// A compact value + Lucide arrow trigger for a settings row's trailing.
  settings,

  /// The 36 high `fill.hover` pill used by the composer and compact tools.
  pill,
}

/// How the options of a select field are presented.
enum PircSelectPresentation {
  /// A menu anchored to the trigger, except on a narrow window with a long
  /// list, which uses [PircSelectSheet].
  auto,

  /// Always an anchored menu.
  menu,

  /// Always the long-list selection sheet.
  sheet,
}

/// The shared typed single-select field.
///
/// [T] types the option values. For a nullable/empty option, use a nullable
/// type (`PircSelectField<String?>`) and an option with `value: null`:
/// choosing it calls [onChanged] with null. Cancelling (Esc, Back, tapping
/// outside, close) never calls [onChanged]. A null [value] with no matching
/// null option shows [hint].
///
/// The field manages its own focus node unless [focusNode] is given, opens
/// an anchored menu (or [PircSelectSheet] for a narrow long list), positions
/// it from the trigger, restores focus to the trigger after close, and
/// follows [PircMotionPolicy].
class PircSelectField<T> extends StatefulWidget {
  const PircSelectField({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.label,
    this.hint = '',
    this.variant = PircSelectFieldVariant.form,
    this.presentation = PircSelectPresentation.auto,
    this.enabled = true,
    this.semanticLabel,
    this.focusNode,
    this.autofocus = false,
    this.title,
    this.closeLabel,
    this.barrierLabel,
    this.helperText,
    this.errorText,
    this.narrowLongListThreshold = 8,
    this.minMenuWidth = 200,
    this.maxMenuWidth = 420,
    this.menuMaxHeight = 336,
  });

  final List<PircSelectOption<T>> options;
  final T? value;

  /// Called only when an option is selected, including a null/empty option.
  final ValueChanged<T>? onChanged;
  final String? label;

  /// Placeholder shown when no option matches [value]. It is supplied by the
  /// app (localized); there is no framework default string.
  final String hint;
  final PircSelectFieldVariant variant;
  final PircSelectPresentation presentation;
  final bool enabled;

  /// Screen-reader name; defaults to [label] (or the displayed value).
  final String? semanticLabel;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Sheet title; defaults to [label].
  final String? title;

  /// Close button label; null derives the localized
  /// [MaterialLocalizations.closeButtonTooltip].
  final String? closeLabel;

  /// Screen-reader label for dismissing the anchored menu; defaults to the
  /// shared fallback.
  final String? barrierLabel;

  /// Helper/error text below a form-variant trigger.
  final String? helperText;
  final String? errorText;
  final int narrowLongListThreshold;
  final double minMenuWidth;
  final double maxMenuWidth;
  final double menuMaxHeight;

  @override
  State<PircSelectField<T>> createState() => _PircSelectFieldState<T>();
}

class _PircSelectFieldState<T> extends State<PircSelectField<T>> {
  static const double _pillHeight =
      PircSize.touchTargetMin - PircSpacing.stackSm;
  FocusNode? _internalFocus;
  final _anchorKey = GlobalKey();
  Rect? _lastAnchor;
  bool _opening = false;
  bool _hover = false;
  bool _pressed = false;
  bool _focusHighlight = false;

  FocusNode get _focusNode =>
      widget.focusNode ??
      (_internalFocus ??= FocusNode(debugLabel: 'pirc-select-field'));

  bool get _enabled => widget.enabled && widget.onChanged != null;

  @override
  void dispose() {
    _internalFocus?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant PircSelectField<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled) {
      _opening = false;
    }
  }

  Rect _currentAnchor() {
    if (!mounted) return _lastAnchor ?? Rect.zero;
    final current = pircAnchorRectInOverlay(context, _anchorKey);
    if (current != null) return _lastAnchor = current;
    return _lastAnchor ?? Rect.zero;
  }

  bool _canSelect(T value) {
    if (!mounted || !_enabled) return false;
    final option = widget.options.where((o) => o.value == value).firstOrNull;
    return option != null && option.enabled;
  }

  Future<void> _open() async {
    if (!_enabled || _opening) return;
    setState(() => _opening = true);
    final useSheet =
        widget.presentation == PircSelectPresentation.sheet ||
        (widget.presentation == PircSelectPresentation.auto &&
            pircShouldUseSelectionSheet(
              context,
              count: widget.options.length,
              longListAsSheet: true,
              narrowLongListThreshold: widget.narrowLongListThreshold,
            ));
    final result = useSheet
        ? await showPircSelectSheet<T>(
            context,
            options: widget.options,
            value: widget.value,
            title: widget.title ?? widget.label,
            closeLabel: widget.closeLabel,
            barrierLabel: widget.barrierLabel,
            semanticLabel: widget.semanticLabel,
            canSelect: _canSelect,
          )
        : await showPircAnchoredMenu<T>(
            context,
            options: widget.options,
            value: widget.value,
            anchorRect: _currentAnchor,
            semanticLabel: widget.semanticLabel,
            barrierLabel: widget.barrierLabel,
            matchAnchorWidth: true,
            minWidth: widget.minMenuWidth,
            maxWidth: widget.maxMenuWidth,
            maxHeight: widget.menuMaxHeight,
            selectionGroup: true,
            canSelect: _canSelect,
          );
    if (!mounted) return;
    setState(() => _opening = false);
    if (_enabled) _focusNode.requestFocus();
    if (result case PircSelected<T>(:final value)) {
      if (_canSelect(value)) widget.onChanged?.call(value);
    }
  }

  Color _blend(Color base, Color overlay) =>
      overlay.a == 0 ? base : Color.alphaBlend(overlay, base);

  Widget _trigger(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final policy = PircMotionPolicy.of(context);
    final selected = widget.options
        .where((option) => option.value == widget.value)
        .firstOrNull;
    final display = selected?.label ?? widget.hint;
    final hasValue = selected != null;
    final error = widget.errorText;
    final hasError = error != null;
    final showError = hasError && error.isNotEmpty;
    final active = _opening || _focusHighlight;
    final focusColor = colors['accent.default'];
    final errorColor = colors['status.danger'];
    final borderColor = active
        ? focusColor
        : hasError
        ? errorColor
        : Colors.transparent;
    final arrow = Icon(
      _opening ? LucideIcons.chevronUp : LucideIcons.chevronDown,
      size: PircSize.iconInline,
      color: _enabled
          ? (_opening
                ? colors['accent.default']
                : _hover || active
                ? colors['text.primary']
                : colors['text.muted'])
          : colors['text.faint'],
    );

    final Widget visual;
    switch (widget.variant) {
      case PircSelectFieldVariant.form:
        final base = colors['surface.subtle'];
        final background = _pressed
            ? _blend(base, colors['fill.hoverStrong'])
            : _hover
            ? _blend(base, colors['fill.hover'])
            : base;
        visual = Container(
          padding: const EdgeInsets.symmetric(
            horizontal: PircSpacing.fieldPaddingInline,
            vertical: PircSpacing.fieldPaddingBlock,
          ),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(PircRadius.md),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(PircRadius.md),
            border: Border.all(color: borderColor, width: PircSize.strokeFocus),
          ),
          child: Row(
            spacing: PircSpacing.stackSm,
            children: [
              if (widget.label != null)
                Expanded(
                  flex: 4,
                  child: Text(
                    widget.label!,
                    softWrap: true,
                    style: text.bodySmall?.copyWith(
                      color: hasError && !active
                          ? colors['status.danger']
                          : colors['text.muted'],
                    ),
                  ),
                ),
              Expanded(
                flex: widget.label == null ? 1 : 6,
                child: Text(
                  display,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: widget.label == null
                      ? TextAlign.left
                      : TextAlign.right,
                  style: text.bodyMedium?.copyWith(
                    color: hasValue
                        ? colors['text.primary']
                        : colors['text.muted'],
                  ),
                ),
              ),
              arrow,
            ],
          ),
        );
        break;
      case PircSelectFieldVariant.settings:
        final background = _pressed
            ? colors['fill.hoverStrong']
            : _hover || _focusHighlight
            ? colors['fill.hover']
            : Colors.transparent;
        visual = Container(
          constraints: const BoxConstraints(
            minHeight: PircSize.touchTargetMin,
            minWidth: PircSize.touchTargetMin,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: PircSpacing.stackSm,
            vertical: 10,
          ),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(PircRadius.md),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(PircRadius.md),
            border: Border.all(color: borderColor, width: PircSize.strokeFocus),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: PircSpacing.stackSm,
            children: [
              if (widget.label != null)
                Flexible(
                  child: Text(
                    widget.label!,
                    softWrap: true,
                    style: text.bodySmall?.copyWith(
                      color: hasError && !active
                          ? colors['status.danger']
                          : colors['text.muted'],
                    ),
                  ),
                ),
              Flexible(
                child: Text(
                  display,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: text.bodyMedium?.copyWith(
                    color: hasValue
                        ? colors['text.primary']
                        : colors['text.muted'],
                  ),
                ),
              ),
              arrow,
            ],
          ),
        );
        break;
      case PircSelectFieldVariant.pill:
        final background = _pressed
            ? colors['fill.hoverStrong']
            : _hover || _focusHighlight
            ? colors['fill.hoverStrong']
            : colors['fill.hover'];
        visual = ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: PircSize.touchTargetMin,
            minWidth: PircSize.touchTargetMin,
          ),
          child: Align(
            alignment: Alignment.center,
            widthFactor: 1,
            heightFactor: 1,
            child: AnimatedContainer(
              duration: policy.fadeDuration,
              curve: policy.fadeCurve,
              height: _pillHeight,
              padding: const EdgeInsets.only(left: 12, right: 10),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(PircRadius.pill),
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(PircRadius.pill),
                border: Border.all(
                  color: borderColor,
                  width: PircSize.strokeFocus,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  if (widget.label != null) ...[
                    Flexible(
                      child: Text(
                        widget.label!,
                        softWrap: false,
                        style: text.bodySmall?.copyWith(
                          color: colors['text.muted'],
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                  ],
                  Flexible(
                    child: Text(
                      display,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: hasValue
                            ? colors['text.secondary']
                            : colors['text.muted'],
                      ),
                    ),
                  ),
                  arrow,
                ],
              ),
            ),
          ),
        );
        break;
    }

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
        label:
            widget.semanticLabel ??
            widget.label ??
            (display.isEmpty ? null : display),
        value:
            (widget.semanticLabel ?? widget.label) != null && display.isNotEmpty
            ? display
            : null,
        onTap: _enabled ? _open : null,
        excludeSemantics: true,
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

    final helper = widget.helperText;
    final showHelper = !hasError && helper != null && helper.isNotEmpty;
    Widget result = interactive;
    if (widget.variant == PircSelectFieldVariant.form &&
        (showError || showHelper)) {
      result = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          interactive,
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 6, 2, 0),
            child: Semantics(
              liveRegion: hasError,
              child: Text(
                showError ? error : helper!,
                softWrap: true,
                style: text.labelSmall?.copyWith(
                  color: hasError
                      ? colors['status.danger']
                      : colors['text.muted'],
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (!_enabled) {
      result = Opacity(opacity: PircGeometry.disabledOpacity, child: result);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) => _trigger(context);
}

/// A [FormField] wrapper around [PircSelectField].
///
/// Supports Flutter form validation ([validator], [autovalidateMode],
/// `FormState.validate()`), an automatic required check and hint
/// ([isRequired], [requiredMessage], [requiredHint]), [initialValue],
/// helper/error text and disabled state. Choosing the nullable/empty option
/// calls [onChanged] with null and updates the form value; cancelling leaves
/// the value untouched and never calls [onChanged].
class PircSelectFormField<T> extends StatelessWidget {
  const PircSelectFormField({
    super.key,
    required this.options,
    this.initialValue,
    required this.onChanged,
    this.label,
    this.hint = '',
    this.validator,
    this.autovalidateMode = AutovalidateMode.disabled,
    this.forceErrorText,
    this.helperText,
    this.isRequired = false,
    this.requiredMessage,
    this.requiredHint,
    this.enabled = true,
    this.focusNode,
    this.autofocus = false,
    this.variant = PircSelectFieldVariant.form,
    this.presentation = PircSelectPresentation.auto,
    this.title,
    this.closeLabel,
    this.barrierLabel,
    this.semanticLabel,
    this.narrowLongListThreshold = 8,
    this.minMenuWidth = 200,
    this.maxMenuWidth = 420,
    this.menuMaxHeight = 336,
  });

  final List<PircSelectOption<T>> options;
  final T? initialValue;
  final ValueChanged<T>? onChanged;
  final String? label;
  final String hint;
  final FormFieldValidator<T>? validator;
  final AutovalidateMode autovalidateMode;
  final String? forceErrorText;
  final String? helperText;
  final bool isRequired;

  /// Localized validation message for the built-in required check. No
  /// English fallback is used; supply it (or [requiredHint]) from the app.
  final String? requiredMessage;

  /// Localized helper hint shown while [isRequired] is true and there is no
  /// error.
  final String? requiredHint;
  final bool enabled;
  final FocusNode? focusNode;
  final bool autofocus;
  final PircSelectFieldVariant variant;
  final PircSelectPresentation presentation;
  final String? title;
  final String? closeLabel;
  final String? barrierLabel;
  final String? semanticLabel;
  final int narrowLongListThreshold;
  final double minMenuWidth;
  final double maxMenuWidth;
  final double menuMaxHeight;

  @override
  Widget build(BuildContext context) {
    final effectiveEnabled = enabled && onChanged != null;
    final requiredText = requiredMessage ?? requiredHint ?? '';
    final effectiveValidator =
        validator ??
        (isRequired ? (T? value) => value == null ? requiredText : null : null);
    return FormField<T>(
      initialValue: initialValue,
      validator: effectiveValidator,
      autovalidateMode: autovalidateMode,
      forceErrorText: forceErrorText,
      enabled: effectiveEnabled,
      builder: (field) {
        final error = forceErrorText ?? field.errorText;
        final helper = error != null
            ? null
            : helperText ?? (isRequired ? requiredHint : null);
        return PircSelectField<T>(
          options: options,
          value: field.value,
          onChanged: effectiveEnabled
              ? (picked) {
                  field.didChange(picked);
                  onChanged!(picked);
                }
              : null,
          label: label,
          hint: hint,
          variant: variant,
          presentation: presentation,
          enabled: effectiveEnabled,
          semanticLabel: semanticLabel,
          focusNode: focusNode,
          autofocus: autofocus,
          title: title,
          closeLabel: closeLabel,
          barrierLabel: barrierLabel,
          helperText: helper,
          errorText: error,
          narrowLongListThreshold: narrowLongListThreshold,
          minMenuWidth: minMenuWidth,
          maxMenuWidth: maxMenuWidth,
          menuMaxHeight: menuMaxHeight,
        );
      },
    );
  }
}
