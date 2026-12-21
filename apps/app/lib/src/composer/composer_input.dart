import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../work/composer/attachments.dart';

/// The most lines a composer field grows to before scrolling internally.
const composerMaxLines = 6;

/// Whether this platform has a desktop hardware keyboard: Enter sends and
/// Shift+Enter inserts a newline. Touch keyboards keep Enter as a newline and
/// send with the button.
bool get composerDesktopKeyboard => switch (defaultTargetPlatform) {
  TargetPlatform.macOS ||
  TargetPlatform.windows ||
  TargetPlatform.linux => true,
  _ => false,
};

bool _isComposing(TextEditingValue value) =>
    value.composing.isValid && !value.composing.isCollapsed;

/// A [TextEditingController] that keeps an IME composition restored from a
/// remembered draft while the field is remounted and regains focus.
///
/// Flutter's [EditableText] clears composing whenever a field loses focus,
/// which would otherwise drop a composition during a column change, a panel
/// change or a return to the same conversation. Any real text, selection or
/// composing update ends the preserved state and behaves normally.
class ComposerTextEditingController extends TextEditingController {
  ComposerTextEditingController.fromValue(TextEditingValue? value)
    : this._(value, value != null && _isComposing(value));

  // ignore: use_super_parameters
  ComposerTextEditingController._(TextEditingValue? value, this._preserving)
    : super.fromValue(value);

  bool _preserving;

  @override
  set value(TextEditingValue newValue) {
    if (_preserving) {
      final current = super.value;
      if (newValue.composing == TextRange.empty &&
          newValue.text == current.text &&
          newValue.selection == current.selection) {
        return;
      }
      _preserving = false;
    }
    super.value = newValue;
  }
}

/// Composer-owned layers (such as the group mention popover) that system Back
/// closes before it closes the page underneath.
abstract final class ComposerOverlays {
  static final _handlers = <Object, bool Function()>{};

  static void register(Object owner, bool Function() dismiss) {
    _handlers.remove(owner);
    _handlers[owner] = dismiss;
  }

  static void unregister(Object owner) => _handlers.remove(owner);

  /// Closes the topmost active layer, returning whether one consumed Back.
  static bool dismissTop() {
    for (final owner in _handlers.keys.toList().reversed) {
      final dismiss = _handlers[owner];
      if (dismiss != null && dismiss()) return true;
    }
    return false;
  }
}

class _ComposerSubmitIntent extends Intent {
  const _ComposerSubmitIntent();
}

/// A multi-line composer field that grows with its content over `standard`
/// (250 ms), capped at six lines or one third of the available height.
///
/// Past the cap the field scrolls internally. The same field keeps the
/// desktop Enter-to-send / Shift+Enter-newline shortcuts and leaves Enter to
/// the input method while a composition is active.
class ComposerField extends StatefulWidget {
  const ComposerField({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.decoration,
    this.enabled = true,
    this.style,
    this.onChanged,
    this.onSubmit,
    this.onEditingComplete,
    this.contextMenuBuilder,
    this.contentInsertionConfiguration,
    this.textInputAction,
  });

  /// The key on the inner [TextField], keeping existing widget tests and
  /// finders stable.
  final Key fieldKey;
  final TextEditingController controller;
  final InputDecoration decoration;
  final bool enabled;
  final TextStyle? style;
  final ValueChanged<String>? onChanged;

  /// Desktop Enter without Shift. Called even when the action is currently
  /// unavailable so Enter never turns into an accidental newline on desktop.
  final VoidCallback? onSubmit;
  final VoidCallback? onEditingComplete;
  final EditableTextContextMenuBuilder? contextMenuBuilder;
  final ContentInsertionConfiguration? contentInsertionConfiguration;
  final TextInputAction? textInputAction;

  @override
  State<ComposerField> createState() => _ComposerFieldState();
}

class _ComposerFieldState extends State<ComposerField> {
  final _scroll = ScrollController();
  bool _composing = false;

  @override
  void initState() {
    super.initState();
    _composing = _isComposing(widget.controller.value);
    widget.controller.addListener(_onValueChanged);
  }

  @override
  void didUpdateWidget(ComposerField old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_onValueChanged);
      widget.controller.addListener(_onValueChanged);
      _composing = _isComposing(widget.controller.value);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onValueChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _onValueChanged() {
    final composing = _isComposing(widget.controller.value);
    if (composing != _composing && mounted) {
      setState(() => _composing = composing);
    }
  }

  double _maxHeight(BuildContext context) {
    final media = MediaQuery.of(context);
    final textStyle = widget.style ?? Theme.of(context).textTheme.bodyLarge;
    final fontSize = textStyle?.fontSize ?? 16;
    final heightFactor = textStyle?.height ?? 1.2;
    final lineHeight = media.textScaler.scale(fontSize) * heightFactor;
    final padding = widget.decoration.contentPadding;
    final verticalPadding = padding == null
        ? 0.0
        : padding.resolve(Directionality.of(context)).vertical;
    final view = View.of(context);
    final ratio = view.devicePixelRatio;
    final rawHeight = ratio > 0
        ? view.physicalSize.height / ratio
        : media.size.height;
    final rawKeyboard = ratio > 0
        ? view.viewInsets.bottom / ratio
        : media.viewInsets.bottom;
    final keyboard = math.max(rawKeyboard, media.viewInsets.bottom);
    final available = math.max(
      0.0,
      rawHeight - keyboard - media.padding.top - media.padding.bottom,
    );
    final lineCap = lineHeight * composerMaxLines + verticalPadding;
    final heightCap = available / 3;
    return math.max(lineHeight + verticalPadding, math.min(lineCap, heightCap));
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    final field = TextField(
      key: widget.fieldKey,
      controller: widget.controller,
      scrollController: _scroll,
      enabled: widget.enabled,
      minLines: 1,
      maxLines: null,
      onChanged: widget.onChanged,
      onEditingComplete: widget.onEditingComplete,
      contextMenuBuilder: widget.contextMenuBuilder,
      contentInsertionConfiguration: widget.contentInsertionConfiguration,
      textInputAction: widget.textInputAction,
      style: widget.style,
      decoration: widget.decoration,
    );
    final desktop = composerDesktopKeyboard && !_composing;
    final submit = widget.onSubmit;
    final child = desktop && submit != null
        ? Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.enter):
                  _ComposerSubmitIntent(),
              SingleActivator(LogicalKeyboardKey.numpadEnter):
                  _ComposerSubmitIntent(),
            },
            child: Actions(
              actions: {
                _ComposerSubmitIntent: CallbackAction<_ComposerSubmitIntent>(
                  onInvoke: (_) {
                    submit();
                    return null;
                  },
                ),
              },
              child: field,
            ),
          )
        : field;
    final constrained = ConstrainedBox(
      constraints: BoxConstraints(maxHeight: _maxHeight(context)),
      child: child,
    );
    if (policy.isOff) return constrained;
    return AnimatedSize(
      duration: policy.transition(PircMotion.standard),
      curve: policy.transitionCurve(PircMotion.ease),
      alignment: Alignment.topCenter,
      clipBehavior: Clip.hardEdge,
      child: constrained,
    );
  }
}

/// The attachment row shared by the work composer and a new conversation.
///
/// Adding or removing an attachment changes the row's height over `standard`
/// in place; the remaining chips reflow into the gap immediately.
class ComposerAttachmentRow extends StatelessWidget {
  const ComposerAttachmentRow({
    super.key,
    required this.attachments,
    required this.onDeleted,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 0),
  });

  final List<PendingAttachment> attachments;
  final ValueChanged<String> onDeleted;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    final content = attachments.isEmpty
        ? const SizedBox(width: double.infinity, height: 0)
        : Padding(
            padding: padding,
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final attachment in attachments)
                  InputChip(
                    key: ValueKey('attachment-${attachment.id}'),
                    label: Text(attachment.name),
                    onDeleted: () => onDeleted(attachment.id),
                  ),
              ],
            ),
          );
    if (policy.isOff) return content;
    return AnimatedSize(
      duration: policy.transition(PircMotion.standard),
      curve: policy.transitionCurve(PircMotion.ease),
      alignment: Alignment.topCenter,
      clipBehavior: Clip.hardEdge,
      child: content,
    );
  }
}
