import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'attachment_strip.dart';
import 'ime_keys.dart';

export 'attachment_strip.dart';

/// The most lines a composer field grows to before scrolling internally.
const composerMaxLines = 6;

/// Below this height the attachment strip and the field save space.
const compactAttachmentHeight = 360.0;

/// Whether the window is too short for attachments at their full size. Larger
/// text needs the room sooner.
bool composerSavesHeight(BuildContext context) {
  final grown = MediaQuery.textScalerOf(context).scale(16) - 16;
  return composerAvailableHeight(context) <
      compactAttachmentHeight + math.max(0.0, grown) * 8;
}

const composerToolbarHeight = 52.0;

/// [bar], or nothing while the keyboard leaves too little height for the bar,
/// the attachments, one line of text and the buttons together: a phone on its
/// side with very large text. The bar is back when the keyboard is put away.
PreferredSizeWidget composerTopBar(BuildContext context, PircTopBar bar) {
  const type = PircType.composer;
  final line =
      MediaQuery.textScalerOf(context).scale(type.size) *
      type.lineHeight! /
      type.size;
  final needed =
      bar.preferredSize.height +
      attachmentShortStripHeight +
      line +
      PircSpacing.stackSm +
      composerToolbarHeight +
      PircSpacing.stackMd;
  final typing = View.of(context).viewInsets.bottom > 0;
  return typing && composerAvailableHeight(context) < needed
      ? const PreferredSize(preferredSize: Size.zero, child: SizedBox.shrink())
      : bar;
}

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

class _ComposerFieldState extends State<ComposerField>
    with WidgetsBindingObserver {
  final _scroll = ScrollController();
  final _inside = FocusNode(
    debugLabel: 'composer-field',
    canRequestFocus: false,
    skipTraversal: true,
  );
  double _keyboard = 0;

  bool get _isBlank => widget.controller.text.trim().isEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboard = View.of(context).viewInsets.bottom;
  }

  /// Android keeps the focus in a field whose keyboard was put away. With
  /// nothing written the composer is left then, and becomes one row again.
  @override
  void didChangeMetrics() {
    final before = _keyboard;
    _keyboard = View.of(context).viewInsets.bottom;
    if (before > 0 && _keyboard <= 0 && _inside.hasFocus && _isBlank) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  /// Spaces left behind would keep the hint hidden and the field high.
  void _onFocusChange(bool focused) {
    if (!focused && widget.controller.text.isNotEmpty && _isBlank) {
      widget.controller.clear();
      widget.onChanged?.call('');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _inside.dispose();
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
                (composerSavesHeight(context)
                    ? attachmentShortStripHeight
                    : attachmentTileHeight + PircSpacing.stackMd) -
                composerToolbarHeight -
                PircSpacing.stackMd,
          )
        : available / 3;
    return math.max(lineHeight + verticalPadding, math.min(lineCap, heightCap));
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    final decoration = widget.hasAttachments && composerSavesHeight(context)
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
      contextMenuBuilder: widget.contextMenuBuilder ?? pircTextMenu,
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
        child: Focus(
          focusNode: _inside,
          onFocusChange: _onFocusChange,
          child: ImeKeyGuard(child: field),
        ),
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
