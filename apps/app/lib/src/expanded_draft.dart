import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'composer/ime_keys.dart';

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
/// [textDirection] and [textScaler], clamped to [expandedDraftLineThreshold].
/// Explicit newlines and wrapped lines both count; an empty draft has no
/// lines. Drafts with enough newlines already reach the threshold without
/// laying out text.
int draftVisualLineCount(
  String text, {
  required TextStyle style,
  required double maxWidth,
  required TextDirection textDirection,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  if (text.isEmpty) return 0;
  var newlines = 0;
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) == 0x0A) {
      newlines++;
      if (newlines >= expandedDraftLineThreshold - 1) {
        return expandedDraftLineThreshold;
      }
    }
  }
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: textDirection,
    textScaler: textScaler,
    maxLines: expandedDraftLineThreshold,
  )..layout(maxWidth: maxWidth < 0 ? 0 : maxWidth);
  final lines = painter.computeLineMetrics().length;
  painter.dispose();
  return lines > expandedDraftLineThreshold
      ? expandedDraftLineThreshold
      : lines;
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
/// The same [controller] keeps the draft, selection and cursor; a composition
/// ends where the focus leaves a field. Edits in the larger editor update [controller]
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
        sourceContext: context,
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
  if (previousFocus != null) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (previousFocus.context == null || !previousFocus.canRequestFocus) {
        return;
      }
      previousFocus.requestFocus();
    });
  }
}

TextEditingValue _ended(TextEditingValue value) =>
    value.copyWith(composing: TextRange.empty);

class _ExpandedDraftScreen extends StatefulWidget {
  const _ExpandedDraftScreen({
    required this.source,
    required this.sourceContext,
    required this.initial,
    required this.onChanged,
  });

  final TextEditingController source;
  final BuildContext sourceContext;
  final TextEditingValue initial;
  final ValueChanged<String> onChanged;

  @override
  State<_ExpandedDraftScreen> createState() => _ExpandedDraftScreenState();
}

class _ExpandedDraftScreenState extends State<_ExpandedDraftScreen> {
  late final TextEditingController _working;
  final _focus = FocusNode();
  late String _lastText;
  bool _sourceAttached = false;
  bool _sourceDetached = false;
  bool _syncing = false;
  bool _adopting = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _working = TextEditingController.fromValue(_ended(widget.initial));
    _lastText = _working.text;
    _working.addListener(_onWorkingChanged);
    _sourceAttached = widget.sourceContext.mounted && _attachSource();
    if (!_sourceAttached) _sourceDetached = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      _reconcileSource();
    });
  }

  bool _attachSource() {
    try {
      ChangeNotifier.debugAssertNotDisposed(widget.source);
      widget.source.addListener(_onSourceChanged);
      return true;
    } on FlutterError {
      return false;
    }
  }

  bool _canWriteSource() {
    if (_sourceDetached) return false;
    if (!widget.sourceContext.mounted) {
      _sourceDetached = true;
      return false;
    }
    if (_sourceAttached) {
      // ignore: invalid_use_of_protected_member
      if (!widget.source.hasListeners) {
        _sourceDetached = true;
        return false;
      }
    }
    return true;
  }

  bool _syncSource() {
    if (_syncing || _adopting || !_canWriteSource()) return false;
    // The composer's field has no focus: it must not hold a composition.
    final value = _ended(_working.value);
    if (widget.source.value == value) return true;
    _syncing = true;
    try {
      widget.source.value = value;
      return true;
    } on FlutterError {
      _sourceDetached = true;
      return false;
    } finally {
      _syncing = false;
    }
  }

  void _adoptSource(TextEditingValue value) {
    if (_working.value == value) return;
    _adopting = true;
    try {
      _lastText = value.text;
      _working.value = value;
    } finally {
      _adopting = false;
    }
  }

  void _onWorkingChanged() {
    if (_adopting) return;
    final value = _working.value;
    final textChanged = value.text != _lastText;
    if (textChanged) _lastText = value.text;
    final synced = _syncSource();
    if (textChanged && synced) widget.onChanged(value.text);
  }

  void _reconcileSource() {
    if (_syncing || _adopting || !_canWriteSource()) return;
    final source = widget.source.value;
    final working = _working.value;
    if (source == _ended(working)) return;
    // The composer behind may still hold the composition it was opened with.
    if (source.text == working.text && source.selection == working.selection) {
      _syncSource();
      return;
    }
    // A receipt, a conversation switch or another binding changed the source
    // while the editor was open. Adopt it instead of writing a stale draft.
    _adoptSource(source);
  }

  void _onSourceChanged() {
    if (_syncing || _adopting) return;
    _reconcileSource();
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
    if (_closing) return;
    _closing = true;
    _syncSource();
    if (!mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final elevation = Theme.of(context).extension<PircElevationTokens>();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: CallbackShortcuts(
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
                child: ImeKeyGuard(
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
        ),
      ),
    );
  }
}
