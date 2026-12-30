import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../work/composer/attachments.dart';
import 'ime_keys.dart';

/// The most lines a composer field grows to before scrolling internally.
const composerMaxLines = 6;

const _compactAttachmentHeight = 360.0;
const composerToolbarHeight = 52.0;

/// The height of an input with one line of text.
const composerRowHeight = 52.0;

/// Whether this platform has a desktop hardware keyboard: Enter sends and
/// Shift+Enter inserts a newline. Touch keyboards keep Enter as a newline and
/// send with the button.
bool get composerDesktopKeyboard => switch (defaultTargetPlatform) {
  TargetPlatform.macOS ||
  TargetPlatform.windows ||
  TargetPlatform.linux => true,
  _ => false,
};

/// The surface of every message input: one fill without a shadow. In light mode
/// a hairline outside the box separates it from a page of the same colour; in
/// dark mode the fill does.
BoxDecoration composerSurface(
  BuildContext context, {
  double radius = PircRadius.panel,
}) {
  final colors = PircColorTokens.of(context);
  return BoxDecoration(
    color: colors['surface.input'],
    borderRadius: BorderRadius.circular(radius),
    border: Theme.of(context).brightness == Brightness.light
        ? Border.all(
            color: colors['line.default'],
            strokeAlign: BorderSide.strokeAlignOutside,
          )
        : null,
  );
}

/// The size of the round Send and Stop buttons: [PircSize.composerSend] is
/// drawn, the touch target stays at its usual size.
final composerActionStyle = IconButton.styleFrom(
  fixedSize: const Size.square(PircSize.composerSend),
  minimumSize: const Size.square(PircSize.composerSend),
  iconSize: PircSize.iconRow,
);

/// The model button in the tool row: a pill as high as the Send button, which
/// grows only with larger text.
final composerChipStyle = TextButton.styleFrom(
  minimumSize: const Size(PircSize.touchTargetMin, PircSize.composerSend),
  padding: const EdgeInsets.symmetric(horizontal: PircSpacing.stackMd),
  shape: const StadiumBorder(),
);

/// A button of a one-line input row, in the middle of the line. In a field of
/// several lines it stays in the middle of the last one.
class ComposerRowAction extends StatelessWidget {
  const ComposerRowAction({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: composerRowHeight,
    child: Center(widthFactor: 1, child: child),
  );
}

bool _isComposing(TextEditingValue value) =>
    value.composing.isValid && !value.composing.isCollapsed;

/// Window space above the IME, even if a scaffold consumed the inset.
double composerAvailableHeight(BuildContext context) {
  final media = MediaQuery.of(context);
  final view = View.of(context);
  final ratio = view.devicePixelRatio;
  final rawHeight = ratio > 0
      ? view.physicalSize.height / ratio
      : media.size.height;
  final rawKeyboard = ratio > 0
      ? view.viewInsets.bottom / ratio
      : media.viewInsets.bottom;
  final keyboard = math.max(rawKeyboard, media.viewInsets.bottom);
  return math.max(
    0.0,
    rawHeight - keyboard - media.padding.top - media.padding.bottom,
  );
}

/// [value] without its first [length] characters, which were sent: what was
/// typed after them, with the cursor where it was in that rest.
TextEditingValue withoutSentText(TextEditingValue value, int length) {
  int moved(int offset) => offset < 0 ? offset : math.max(0, offset - length);
  final rest = value.text.substring(length);
  return TextEditingValue(
    text: rest,
    selection: TextSelection(
      baseOffset: moved(value.selection.baseOffset),
      extentOffset: moved(value.selection.extentOffset),
    ),
    composing: value.composing.start >= length
        ? TextRange(
            start: value.composing.start - length,
            end: value.composing.end - length,
          )
        : TextRange.empty,
  );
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

Widget _pircComposerContextMenu(
  BuildContext context,
  EditableTextState editable,
) {
  void dismiss() {
    editable.hideToolbar();
    editable.widget.focusNode.requestFocus();
  }

  return PircTextSelectionToolbar(
    anchors: editable.contextMenuAnchors,
    buttonItems: editable.contextMenuButtonItems,
    onDismiss: dismiss,
  );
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
    this.hasAttachments = false,
    this.focusNode,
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
  final bool hasAttachments;
  final FocusNode? focusNode;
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

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  double _maxHeight(BuildContext context, InputDecoration decoration) {
    final media = MediaQuery.of(context);
    final textStyle = widget.style ?? Theme.of(context).textTheme.bodyLarge;
    final fontSize = textStyle?.fontSize ?? PircType.composer.size;
    final heightFactor = textStyle?.height ?? 1.2;
    final lineHeight = media.textScaler.scale(fontSize) * heightFactor;
    final padding = decoration.contentPadding;
    final verticalPadding = padding == null
        ? 0.0
        : padding.resolve(Directionality.of(context)).vertical;
    final available = composerAvailableHeight(context);
    final lineCap = lineHeight * composerMaxLines + verticalPadding;
    // A short landscape window shares the remaining height with the
    // app bar, a single attachment strip and the Work action row.
    final heightCap = widget.hasAttachments
        ? math.min(
            available / 3,
            available -
                PircSize.topBar -
                kMinInteractiveDimension -
                composerToolbarHeight -
                PircSpacing.stackMd,
          )
        : available / 3;
    return math.max(lineHeight + verticalPadding, math.min(lineCap, heightCap));
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    final decoration =
        widget.hasAttachments &&
            composerAvailableHeight(context) < _compactAttachmentHeight
        ? widget.decoration.copyWith(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 4,
            ),
            isDense: true,
          )
        : widget.decoration;
    final field = TextField(
      key: widget.fieldKey,
      controller: widget.controller,
      focusNode: widget.focusNode,
      scrollController: _scroll,
      enabled: widget.enabled,
      minLines: 1,
      maxLines: null,
      onChanged: widget.onChanged,
      onEditingComplete: widget.onEditingComplete,
      contextMenuBuilder: widget.contextMenuBuilder ?? _pircComposerContextMenu,
      contentInsertionConfiguration: widget.contentInsertionConfiguration,
      textInputAction: widget.textInputAction,
      style: widget.style,
      decoration: decoration,
    );
    // Keep the same Shortcuts/Actions ancestry around the field at all times.
    // Toggling it when composition starts or ends would remount EditableText
    // and drop focus; the action checks the live controller value instead.
    final child = Shortcuts(
      shortcuts: composerDesktopKeyboard
          ? const {
              SingleActivator(LogicalKeyboardKey.enter):
                  _ComposerSubmitIntent(),
              SingleActivator(LogicalKeyboardKey.numpadEnter):
                  _ComposerSubmitIntent(),
            }
          : const <ShortcutActivator, Intent>{},
      child: Actions(
        actions: {
          _ComposerSubmitIntent: CallbackAction<_ComposerSubmitIntent>(
            onInvoke: (_) {
              if (!_isComposing(widget.controller.value)) {
                widget.onSubmit?.call();
              }
              return null;
            },
          ),
        },
        child: ImeKeyGuard(child: field),
      ),
    );
    // Constrain the transition too: after rotation the previous field height
    // can exceed the space above the keyboard even for a single frame.
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: _maxHeight(context, decoration)),
      child: policy.isOff
          ? child
          : AnimatedSize(
              duration: policy.transition(PircMotion.standard),
              curve: policy.transitionCurve(PircMotion.ease),
              alignment: Alignment.topCenter,
              clipBehavior: Clip.hardEdge,
              child: child,
            ),
    );
  }
}

/// The attachment row shared by the work composer and a new conversation.
///
/// Adding or removing an attachment changes the row's height over `standard`
/// in place; the remaining chips reflow into the gap immediately. One or two
/// chips keep their natural height. With more chips, the row is capped so the
/// field and send button remain on screen with the keyboard open and scroll
/// internally instead.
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

  double _maxHeight(BuildContext context) {
    final available = composerAvailableHeight(context);
    // Leave room for the field, toolbar and composer margins.
    return math.max(0.0, math.min(available / 3, available - 126));
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    Widget chip(PendingAttachment attachment) => InputChip(
      key: ValueKey('attachment-${attachment.id}'),
      label: Text(
        attachment.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onDeleted: () => onDeleted(attachment.id),
    );
    // In a short window even two chips can wrap and displace the field.
    // Use one scrollable strip instead of clipping the delete targets.
    if (attachments.isNotEmpty &&
        composerAvailableHeight(context) < _compactAttachmentHeight) {
      return LayoutBuilder(
        builder: (context, bounds) => SingleChildScrollView(
          key: const ValueKey('composer-attachment-strip'),
          scrollDirection: Axis.horizontal,
          primary: false,
          padding: const EdgeInsets.symmetric(horizontal: PircSpacing.stackMd),
          child: Row(
            spacing: 6,
            children: [
              for (final attachment in attachments)
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: bounds.maxWidth * .8),
                  child: chip(attachment),
                ),
            ],
          ),
        ),
      );
    }
    final wrap = Padding(
      padding: padding,
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [for (final attachment in attachments) chip(attachment)],
      ),
    );
    final content = attachments.isEmpty
        ? const SizedBox(width: double.infinity, height: 0)
        : attachments.length <= 2
        ? wrap
        : ConstrainedBox(
            constraints: BoxConstraints(maxHeight: _maxHeight(context)),
            child: SingleChildScrollView(
              key: const ValueKey('composer-attachment-scroll'),
              primary: false,
              child: wrap,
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
