import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'composer/composer_input.dart';

/// Shared keys for the long-draft expand action and its full editing mode.
const expandDraftButtonKey = ValueKey('expand-draft');
const expandedDraftKey = ValueKey('expanded-draft');
const expandedDraftFieldKey = ValueKey('expanded-draft-field');
const expandedDraftCloseKey = ValueKey('expanded-draft-close');
const expandedDraftDoneKey = ValueKey('expanded-draft-done');

/// How many wrapped visual lines a draft needs before the larger editing mode
/// is offered.
const expandedDraftLineThreshold = 4;

/// Counts the visual lines the draft occupies at [maxWidth] with [style],
/// [textDirection] and [textScaler]. Explicit newlines and wrapped lines both
/// count; an empty draft has no lines.
int draftVisualLineCount(
  String text, {
  required TextStyle style,
  required double maxWidth,
  required TextDirection textDirection,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  if (text.isEmpty) return 0;
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: textDirection,
    textScaler: textScaler,
  )..layout(maxWidth: maxWidth < 0 ? 0 : maxWidth);
  final lines = painter.computeLineMetrics().length;
  painter.dispose();
  return lines;
}

Widget _expandedDraftContextMenu(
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

/// Opens a larger, full-screen editing mode for a draft.
///
/// The same [controller] keeps the draft, selection, cursor and any active
/// input-method composition. Edits in the larger editor update [controller]
/// and call [onChanged] with the new text, so the composer behind it stays
/// current. System Back, the top bar back button and Escape close the editor
/// and return focus to the field that opened it.
Future<void> showExpandedDraft(
  BuildContext context, {
  required TextEditingController controller,
  required ValueChanged<String> onChanged,
}) async {
  final policy = PircMotionPolicy.of(context);
  final previousFocus = FocusManager.instance.primaryFocus;
  final initial = controller.value;
  final navigator = Navigator.of(context, rootNavigator: true);
  await navigator.push<void>(
    PageRouteBuilder<void>(
      settings: const RouteSettings(name: 'expanded-draft'),
      fullscreenDialog: true,
      transitionDuration: policy.isOff
          ? Duration.zero
          : policy.moves
          ? PircMotion.enter
          : PircMotion.fast,
      reverseTransitionDuration: policy.isOff
          ? Duration.zero
          : policy.moves
          ? PircMotion.exit
          : PircMotion.fast,
      pageBuilder: (_, _, _) => _ExpandedDraftScreen(
        source: controller,
        initial: initial,
        onChanged: onChanged,
      ),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (policy.isOff) return child;
        if (!policy.moves) {
          return FadeTransition(opacity: animation, child: child);
        }
        final curved = animation.drive(
          CurveTween(
            curve: animation.status == AnimationStatus.reverse
                ? PircMotion.exitCurve
                : PircMotion.enterCurve,
          ),
        );
        return SlideTransition(
          position: Tween(
            begin: const Offset(0, 0.04),
            end: Offset.zero,
          ).animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        );
      },
    ),
  );
  void restoreFocus() {
    if (previousFocus != null &&
        previousFocus.context != null &&
        previousFocus.canRequestFocus) {
      previousFocus.requestFocus();
    }
  }

  restoreFocus();
  WidgetsBinding.instance.addPostFrameCallback((_) => restoreFocus());
}

class _ExpandedDraftScreen extends StatefulWidget {
  const _ExpandedDraftScreen({
    required this.source,
    required this.initial,
    required this.onChanged,
  });

  final TextEditingController source;
  final TextEditingValue initial;
  final ValueChanged<String> onChanged;

  @override
  State<_ExpandedDraftScreen> createState() => _ExpandedDraftScreenState();
}

class _ExpandedDraftScreenState extends State<_ExpandedDraftScreen> {
  late final TextEditingController _working;
  final _focus = FocusNode();
  late String _lastText;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _working = ComposerTextEditingController.fromValue(widget.initial);
    _lastText = _working.text;
    _working.addListener(_onWorkingChanged);
    widget.source.addListener(_onSourceChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      _syncSource();
    });
  }

  void _syncSource() {
    if (_syncing) return;
    if (widget.source.value == _working.value) return;
    _syncing = true;
    widget.source.value = _working.value;
    _syncing = false;
  }

  void _onWorkingChanged() {
    final value = _working.value;
    _syncSource();
    if (value.text != _lastText) {
      _lastText = value.text;
      widget.onChanged(value.text);
    }
  }

  void _onSourceChanged() {
    if (_syncing) return;
    final source = widget.source.value;
    final working = _working.value;
    // A field losing focus calls clearComposing. Restore the editor's active
    // composition when the blur only cleared it on the composer behind us.
    if (source.text == working.text &&
        source.selection == working.selection &&
        source.composing != working.composing) {
      _syncSource();
    }
  }

  @override
  void dispose() {
    widget.source.removeListener(_onSourceChanged);
    _working.removeListener(_onWorkingChanged);
    _working.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _close() {
    _syncSource();
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final elevation = Theme.of(context).extension<PircElevationTokens>();
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: Scaffold(
        key: expandedDraftKey,
        backgroundColor: colors['surface.page'],
        appBar: PircTopBar.appBar(
          title: l10n.expandDraft,
          leading: KeyedSubtree(
            key: const ValueKey('expanded-draft-back'),
            child: IconButton(
              key: expandedDraftCloseKey,
              tooltip: l10n.back,
              icon: const Icon(LucideIcons.chevronLeft),
              onPressed: _close,
            ),
          ),
          actions: [
            TextButton(
              key: expandedDraftDoneKey,
              onPressed: _close,
              child: Text(l10n.done),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              PircSpacing.composerSideInset,
              PircSpacing.stackSm,
              PircSpacing.composerSideInset,
              PircSpacing.stackMd,
            ),
            child: Container(
              key: const ValueKey('expanded-draft-editor'),
              decoration: BoxDecoration(
                color: colors['surface.input'],
                borderRadius: BorderRadius.circular(PircRadius.xl),
                boxShadow: elevation?.float,
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: TextField(
                key: expandedDraftFieldKey,
                controller: _working,
                focusNode: _focus,
                autofocus: true,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                style: TextStyle(
                  fontSize: PircType.bodyReading.size,
                  height:
                      (PircType.bodyReading.lineHeight ?? 28) /
                      PircType.bodyReading.size,
                  color: colors['text.primary'],
                ),
                decoration: const InputDecoration(
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  isCollapsed: true,
                  contentPadding: EdgeInsets.zero,
                ),
                contextMenuBuilder: _expandedDraftContextMenu,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
