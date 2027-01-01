import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'buttons.dart';

/// A responsive form container for creation and edit forms opened in a
/// dialog route.
///
/// On a phone or a limited-height window (either extent below
/// [PircBreakpoints.portrait]), the form fills the available safe area. Its
/// Cancel / title / Save header stays fixed at the top while the fields
/// scroll in the remaining space above the keyboard. On a tablet or desktop
/// window it renders as a centred, width-limited [AlertDialog] with the same
/// fixed title/actions and a scrollable body.
///
/// [PircFormDialog.slivers] takes the body as slivers, for a long list that
/// is built as it scrolls, with a header above it that stays in view.
///
/// Focused fields are scrolled into view when focus moves or when the
/// keyboard inset/viewport changes. The caller owns the route, result and
/// validation; the widget only provides the pirc surface, spacing, keyboard
/// handling and responsive layout.
class PircFormDialog extends StatefulWidget {
  const PircFormDialog({
    super.key,
    required this.title,
    required Widget this.child,
    required this.cancelLabel,
    required this.saveLabel,
    required this.onCancel,
    required this.onSave,
    this.cancelKey,
    this.saveKey,
    this.dialogWidth = 420,
    this.contentMaxWidth = 520,
  }) : slivers = null,
       header = null,
       dialogHeight = null;

  /// A form whose body is [slivers], so that a long list in it is lazy.
  const PircFormDialog.slivers({
    super.key,
    required this.title,
    required List<Widget> this.slivers,
    required this.cancelLabel,
    required this.saveLabel,
    required this.onCancel,
    required this.onSave,
    this.cancelKey,
    this.saveKey,
    this.header,
    this.dialogHeight,
    this.dialogWidth = 420,
    this.contentMaxWidth = 520,
  }) : child = null,
       assert(header == null || dialogHeight != null);

  /// Dialog/header title, also used as the route's accessible heading.
  final String title;

  /// Form fields, normally a [Column] with cross-axis stretch and token
  /// spacing between fields.
  final Widget? child;

  /// The body of [PircFormDialog.slivers].
  final List<Widget>? slivers;

  /// What a sliver form keeps in view above its list, such as a search field.
  /// Where the body is too low to spare the room (a landscape phone, a
  /// keyboard, very large text) it scrolls with the list instead.
  final Widget? header;

  /// Holds the body of a sliver form in a tablet/desktop dialog at this
  /// height (less where the window is lower), so that the dialog does not
  /// change size while its list is filtered. Null fits the content.
  final double? dialogHeight;
  final String cancelLabel;

  /// The primary action. Null leaves it out, for a form that has reached a
  /// step with nothing to submit.
  final String? saveLabel;

  /// Called for Cancel. Null disables Cancel while a save is impossible.
  final VoidCallback? onCancel;

  /// Called for Save/Add. Null disables the primary action.
  final VoidCallback? onSave;
  final Key? cancelKey;
  final Key? saveKey;

  /// Maximum width of the form body inside a tablet/desktop dialog.
  final double dialogWidth;

  /// Maximum width of the form body on a full-screen/limited-height layout,
  /// so landscape and very wide short windows keep a readable measure.
  final double contentMaxWidth;

  /// Below this either extent the compact full-screen form is used.
  static const double compactExtent = PircBreakpoints.portrait;

  /// Whether the form fills an area of [size], like a page.
  static bool fills(Size size) =>
      size.width < compactExtent || size.height < compactExtent;

  @override
  State<PircFormDialog> createState() => _PircFormDialogState();
}

class _PircFormDialogState extends State<PircFormDialog> {
  /// The lowest body that keeps [PircFormDialog.header] above the list.
  static const double _pinnedBodyMinHeight = 320;

  final _scroll = ScrollController(debugLabel: 'pirc-form-scroll');

  // Keeps the header, and a focused field in it, where it moves into the list.
  final _headerKey = GlobalKey();
  FocusNode? _lastFocus;
  double? _lastInset;
  double? _lastBodyHeight;
  bool _ensureScheduled = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_handleFocusChange);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_handleFocusChange);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    if (_lastInset != null && _lastInset != inset) {
      _scheduleEnsureVisible();
    }
    _lastInset = inset;
  }

  void _handleFocusChange() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus == _lastFocus) return;
    _lastFocus = focus;
    if (focus != null) _scheduleEnsureVisible();
  }

  void _scheduleEnsureVisible() {
    if (_ensureScheduled) return;
    _ensureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureScheduled = false;
      if (!mounted) return;
      _ensureFocusedVisible();
    });
  }

  ScrollableState? _formScrollable(BuildContext context) {
    ScrollableState? found;
    context.visitAncestorElements((element) {
      final state = element is StatefulElement ? element.state : null;
      if (state is ScrollableState && state.widget.controller == _scroll) {
        found = state;
        return false;
      }
      return true;
    });
    return found;
  }

  void _ensureFocusedVisible() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return;
    final scrollable = _formScrollable(focusContext);
    if (scrollable == null) return;
    var targetContext = focusContext;
    var target = focusContext.findRenderObject();
    // A TextField's focus render object is only the editable line; reveal
    // its whole InputDecorator so labels, helper text and errors stay above
    // the keyboard too.
    focusContext.visitAncestorElements((element) {
      if (element.widget is InputDecorator) {
        final box = element.findRenderObject();
        if (box is RenderBox && box.attached && box.hasSize) {
          target = box;
          targetContext = element;
          return false;
        }
      }
      return true;
    });
    final targetBox = target;
    final viewport = scrollable.context.findRenderObject();
    if (targetBox is! RenderBox || !targetBox.attached || !targetBox.hasSize) {
      return;
    }
    if (viewport is! RenderBox || !viewport.attached || !viewport.hasSize) {
      return;
    }
    final targetTop = targetBox.localToGlobal(Offset.zero).dy;
    final targetBottom = targetTop + targetBox.size.height;
    final viewportTop = viewport.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewport.size.height;
    const margin = PircSpacing.stackLg;
    final hiddenAbove = targetTop < viewportTop + margin;
    final hiddenBelow = targetBottom > viewportBottom - margin;
    if (!hiddenAbove && !hiddenBelow) return;
    final policy = PircMotionPolicy.of(context);
    final duration = policy.moves ? PircMotion.standard : Duration.zero;
    final curve = policy.moves ? PircMotion.ease : Curves.linear;
    final tall =
        targetBox.size.height >
        math.max(0.0, viewport.size.height - 2 * margin);
    final alignment = tall
        ? 0.0
        : hiddenBelow
        ? 0.7
        : 0.1;
    Scrollable.ensureVisible(
      targetContext,
      alignment: alignment,
      duration: duration,
      curve: curve,
    );
  }

  Widget _body({required bool fullScreen}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        if (height.isFinite) {
          if (_lastBodyHeight != null && _lastBodyHeight != height) {
            _scheduleEnsureVisible();
          }
          _lastBodyHeight = height;
        }
        if (widget.slivers case final slivers?) {
          return _sliverBody(context, slivers, height, fullScreen: fullScreen);
        }
        return SingleChildScrollView(
          key: const ValueKey<String>('pirc-form-scroll'),
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: fullScreen
              ? const EdgeInsets.fromLTRB(
                  PircSpacing.gutterPhone,
                  PircSpacing.stackLg,
                  PircSpacing.gutterPhone,
                  PircSpacing.stackXl,
                )
              // The label of an outlined first field floats above its box.
              : const EdgeInsets.only(top: PircSpacing.stackSm),
          child: fullScreen
              ? Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: widget.contentMaxWidth,
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      child: widget.child,
                    ),
                  ),
                )
              : widget.child,
        );
      },
    );
  }

  Widget _sliverBody(
    BuildContext context,
    List<Widget> slivers,
    double height, {
    required bool fullScreen,
  }) {
    final header = widget.header == null
        ? null
        : KeyedSubtree(key: _headerKey, child: widget.header!);
    final pinned =
        header != null &&
        height >= _pinnedBodyMinHeight &&
        MediaQuery.textScalerOf(context).scale(14) < 20;
    final top = fullScreen ? PircSpacing.stackLg : PircSpacing.stackSm;
    final scroll = CustomScrollView(
      key: const ValueKey<String>('pirc-form-scroll'),
      controller: _scroll,
      // A dialog of no set height fits its content. A viewport with a bounded
      // height still builds only what it shows.
      shrinkWrap: !fullScreen && widget.dialogHeight == null,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (header != null && !pinned)
          SliverPadding(
            padding: EdgeInsets.only(top: top),
            sliver: SliverToBoxAdapter(child: header),
          )
        else if (header == null)
          SliverToBoxAdapter(child: SizedBox(height: top)),
        ...slivers,
        if (fullScreen)
          const SliverToBoxAdapter(
            child: SizedBox(height: PircSpacing.stackXl),
          ),
      ],
    );
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pinned)
          Padding(
            padding: EdgeInsets.only(top: top),
            child: header,
          ),
        Flexible(child: scroll),
      ],
    );
    if (!fullScreen) return body;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: PircSpacing.gutterPhone),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.contentMaxWidth),
          child: body,
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final buttonStyle = pircTextButtonStyle(colors, text);
    return DecoratedBox(
      key: const ValueKey<String>('pirc-form-header'),
      decoration: BoxDecoration(
        color: colors['surface.page'],
        border: Border(bottom: BorderSide(color: colors['line.hairline'])),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final largeText = MediaQuery.textScalerOf(context).scale(14) >= 20;
          final stack = largeText || constraints.maxWidth < 300;
          final horizontal = stack ? PircSpacing.stackSm : 14.0;
          final minimumSize = const WidgetStatePropertyAll(
            Size(0, PircSize.touchTargetMin),
          );
          final cancel = TextButton(
            key: widget.cancelKey,
            style: buttonStyle.copyWith(
              padding: WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: horizontal),
              ),
              minimumSize: minimumSize,
            ),
            onPressed: widget.onCancel,
            child: Text(widget.cancelLabel),
          );
          final save = widget.saveLabel == null
              ? null
              : FilledButton(
                  key: widget.saveKey,
                  style: ButtonStyle(
                    padding: WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: horizontal),
                    ),
                    minimumSize: minimumSize,
                  ),
                  onPressed: widget.onSave,
                  child: Text(widget.saveLabel!),
                );
          final title = Semantics(
            header: true,
            child: Text(
              widget.title,
              key: const ValueKey<String>('pirc-form-title'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: text.titleSmall?.copyWith(color: colors['text.primary']),
            ),
          );
          return ConstrainedBox(
            constraints: const BoxConstraints(minHeight: PircSize.topBar),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: PircSpacing.stackXs,
                vertical: PircSpacing.stackXs,
              ),
              child: stack
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: PircSpacing.stackXs,
                          runSpacing: PircSpacing.stackXs,
                          children: [cancel, ?save],
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: PircSpacing.stackSm,
                            vertical: 2,
                          ),
                          child: title,
                        ),
                      ],
                    )
                  : save == null
                  // Without a second button to balance it, the title is
                  // still centred on the page.
                  ? SizedBox(
                      height: PircSize.topBar - 2 * PircSpacing.stackXs,
                      child: NavigationToolbar(
                        leading: cancel,
                        middle: title,
                        middleSpacing: PircSpacing.stackXs,
                      ),
                    )
                  : Row(
                      spacing: PircSpacing.stackXs,
                      children: [
                        cancel,
                        Expanded(child: title),
                        save,
                      ],
                    ),
            ),
          );
        },
      ),
    );
  }

  Widget _fullScreen(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      scopesRoute: true,
      child: SizedBox.expand(
        child: Material(
          key: const ValueKey<String>('pirc-form-fullscreen'),
          color: colors['surface.page'],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(context),
              Expanded(child: _body(fullScreen: true)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dialog(BuildContext context) {
    return AlertDialog(
      key: const ValueKey<String>('pirc-form-dialog'),
      title: Text(widget.title, key: const ValueKey<String>('pirc-form-title')),
      content: SizedBox(
        width: widget.dialogWidth,
        height: widget.dialogHeight,
        child: _body(fullScreen: false),
      ),
      actions: [
        TextButton(
          key: widget.cancelKey,
          onPressed: widget.onCancel,
          child: Text(widget.cancelLabel),
        ),
        if (widget.saveLabel case final label?)
          FilledButton(
            key: widget.saveKey,
            onPressed: widget.onSave,
            child: Text(label),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = PircFormDialog.fills(constraints.biggest);
        if (!compact) return _dialog(context);
        final keyboard = MediaQuery.viewInsetsOf(context).bottom;
        return Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: _fullScreen(context),
        );
      },
    );
  }
}
