import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'document_frame_stub.dart'
    if (dart.library.js_interop) 'web_document_frame.dart';

/// The frames that show HTML an agent wrote (P15): the browser's sandboxed
/// page web/sandbox.html. Null outside the Web build, which alone has them.
abstract interface class DocumentFrames {
  /// A frame not yet given its document. [label] names it to a screen reader.
  DocumentFrame create({
    required String label,
    required DocumentFrameListener listener,
  });
}

/// One frame.
abstract interface class DocumentFrame {
  /// The frame itself, filling the room it is given.
  Widget build();

  /// Hands the frame's page the document. The page takes one, once.
  void send(String html);

  /// While something of the app is over the frame, the frame takes no pointer
  /// and no focus, so that what is on top does.
  void setCovered(bool covered);

  /// Gives the document the keyboard.
  void focus();

  /// Takes the keyboard back from the document, if it has it.
  void releaseFocus();

  void dispose();
}

/// What a frame tells. The page that says it also runs the document, so none of
/// it is believed beyond what is done here with it.
abstract interface class DocumentFrameListener {
  /// The frame's page has been loaded, or the frame shows that it could not be.
  void loaded();

  /// The page is ready for its document.
  void ready();

  /// The page will not run a document here: nothing keeps it off the network.
  void refused();

  /// The document's height, a number of any kind.
  void height(double height);

  /// Tab or, not [forward], Shift+Tab took the keyboard out of the document.
  void left({required bool forward});
}

final documentFramesProvider = Provider<DocumentFrames?>(
  (ref) => browserDocumentFrames(),
);

/// Shows [html], a document an agent wrote, with its scripts running and no way
/// to the app or the network. Nothing in the app opens it: owner answer 1 of
/// plans/roadmap.md M11.
///
/// It takes the width it is given and the height of the document, at most the
/// height it is given; a taller document scrolls inside it. Give it a bounded
/// height and no scroll view around it: a wheel over the frame scrolls the
/// document, not what is around it. To end a document, take the widget away.
class DocumentFrameView extends ConsumerStatefulWidget {
  const DocumentFrameView({super.key, required this.html});

  final String html;

  /// How long the frame's page has to be loaded at all.
  static const loadLimit = Duration(seconds: 20);

  /// How long it has, once loaded, to say that it is ready. A server that does
  /// not send the page its own headers has the browser block it, and it then
  /// says nothing.
  static const answerLimit = Duration(seconds: 5);

  /// The least time between two changes of height.
  static const resizeInterval = Duration(milliseconds: 100);

  /// The least height of a frame with room for it.
  static const minHeight = 48.0;

  @override
  ConsumerState<DocumentFrameView> createState() => _DocumentFrameViewState();
}

enum _Phase { loading, shown, refused, unavailable }

class _DocumentFrameViewState extends ConsumerState<DocumentFrameView>
    implements DocumentFrameListener {
  final _surface = GlobalKey();

  /// Where the frame is in the keyboard's way through the app, which knows
  /// nothing of what is in a frame.
  final _node = FocusNode(debugLabel: 'document frame');
  var _phase = _Phase.loading;
  DocumentFrame? _frame;
  var _started = false;
  var _covered = false;
  Timer? _loadTimer;
  Timer? _answerTimer;
  Timer? _resizeTimer;

  /// Tab brought the keyboard here, which the ring around the frame shows.
  var _ring = false;

  /// The keyboard is on its way past the frame, not into it.
  var _passing = false;

  /// The height the frame has, and the last one asked for since it got it.
  double? _height;
  double? _next;

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    WidgetsBinding.instance.addPostFrameCallback(_watchCover);
  }

  /// The app gets no pointer that is on the document, so one it does get is on
  /// something of its own, which the keyboard then serves: pressing the app's
  /// canvas leaves the browser's focus where it was.
  void _pointer(PointerEvent event) {
    if (event is! PointerDownEvent) return;
    _node.unfocus();
    _frame?.releaseFocus();
    _showRing(false);
  }

  void _showRing(bool ring) {
    if (mounted && ring != _ring) setState(() => _ring = ring);
  }

  /// The app's focus has come to the frame. Only Tab takes it on into the
  /// document: the framework also gives a focus back by itself, which must not
  /// take the keyboard from where the user has since put it.
  void _focusChanged(bool focused) {
    if (!focused || _passing) return;
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    if (!keys.contains(LogicalKeyboardKey.tab)) return;
    _frame?.focus();
    _showRing(true);
  }

  @override
  void left({required bool forward}) {
    if (!mounted || _phase != _Phase.shown) return;
    _showRing(false);
    // While a frame has the browser's focus the app counts as inactive, and
    // on its return the framework gives the focus back to what had it, this
    // node or an earlier one. The move waits for that, or it is undone.
    _passing = true;
    Timer.run(() {
      if (!mounted) return;
      // The framework moves on from the node that has its focus, so this one
      // takes it for a moment, which takes effect in a microtask.
      _node.requestFocus();
      scheduleMicrotask(() {
        if (!mounted) return;
        forward ? _node.nextFocus() : _node.previousFocus();
        scheduleMicrotask(() => _passing = false);
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) _start();
  }

  @override
  void didUpdateWidget(DocumentFrameView old) {
    super.didUpdateWidget(old);
    // A frame takes one document: another document, another frame.
    if (old.html != widget.html) {
      _end();
      _start();
    }
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    _end();
    _node.dispose();
    super.dispose();
  }

  void _start() {
    _started = true;
    _phase = _Phase.loading;
    _height = _next = null;
    _covered = _ring = _passing = false;
    final frames = ref.read(documentFramesProvider);
    if (frames == null) {
      _phase = _Phase.unavailable;
      return;
    }
    _frame = frames.create(
      label: AppLocalizations.of(context).documentFrameLabel,
      listener: this,
    );
    _loadTimer = Timer(
      DocumentFrameView.loadLimit,
      () => _stop(_Phase.unavailable),
    );
  }

  void _end() {
    _loadTimer?.cancel();
    _answerTimer?.cancel();
    _resizeTimer?.cancel();
    _loadTimer = _answerTimer = _resizeTimer = null;
    _frame?.dispose();
    _frame = null;
  }

  /// Gives up on the frame and says why.
  void _stop(_Phase phase) {
    if (!mounted || _phase != _Phase.loading) return;
    _end();
    setState(() => _phase = phase);
  }

  @override
  void loaded() {
    if (_phase != _Phase.loading) return;
    _answerTimer ??= Timer(
      DocumentFrameView.answerLimit,
      () => _stop(_Phase.unavailable),
    );
  }

  @override
  void ready() {
    // Said again, by a document or a reload, it gets nothing.
    if (!mounted || _phase != _Phase.loading) return;
    _loadTimer?.cancel();
    _answerTimer?.cancel();
    _frame?.send(widget.html);
    setState(() => _phase = _Phase.shown);
  }

  @override
  void refused() => _stop(_Phase.refused);

  @override
  void height(double height) {
    if (!mounted || _phase != _Phase.shown) return;
    if (!height.isFinite || height < 0) return;
    if (_resizeTimer != null) {
      _next = height;
      return;
    }
    if (height == _height) return;
    setState(() => _height = height);
    _resizeTimer = Timer(DocumentFrameView.resizeInterval, () {
      _resizeTimer = null;
      final next = _next;
      _next = null;
      if (next != null) this.height(next);
    });
  }

  /// After each frame the app draws, sees whether something of it lies over the
  /// frame: a dialog, a menu, a sheet or a message. The browser gives a pointer
  /// over the frame to the frame, whatever the app draws above it.
  void _watchCover(Duration _) {
    if (!mounted) return;
    final box = _surface.currentContext?.findRenderObject();
    if (box is RenderBox && box.attached && box.hasSize) {
      final covered = _isCovered(box);
      if (covered != _covered) {
        _covered = covered;
        _frame?.setCovered(covered);
        if (covered) _showRing(false);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback(_watchCover);
  }

  /// Whether a pointer at the middle, a corner or the middle of an edge of
  /// [box] would reach something else than [box].
  bool _isCovered(RenderBox box) {
    final view = View.of(context);
    final shown = (box.localToGlobal(Offset.zero) & box.size).intersect(
      Offset.zero & view.physicalSize / view.devicePixelRatio,
    );
    if (shown.width <= 2 || shown.height <= 2) return true;
    final inner = shown.deflate(1);
    for (final point in [
      inner.center,
      inner.topLeft,
      inner.topCenter,
      inner.topRight,
      inner.centerLeft,
      inner.centerRight,
      inner.bottomLeft,
      inner.bottomCenter,
      inner.bottomRight,
    ]) {
      final result = HitTestResult();
      WidgetsBinding.instance.hitTestInView(result, point, view.viewId);
      if (!result.path.any((entry) => identical(entry.target, box))) {
        return true;
      }
    }
    return false;
  }

  /// Words in the frame's place, as tall as they are.
  Widget _notice(Key key, PircInlineNoticeTone tone, String text) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [PircInlineNotice(key: key, tone: tone, text: text)],
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    switch (_phase) {
      case _Phase.refused:
        return _notice(
          const ValueKey('document-frame-refused'),
          PircInlineNoticeTone.info,
          l10n.documentFrameRefused,
        );
      case _Phase.unavailable:
        return _notice(
          const ValueKey('document-frame-unavailable'),
          PircInlineNoticeTone.warning,
          l10n.documentFrameUnavailable,
        );
      case _Phase.loading || _Phase.shown:
        return LayoutBuilder(
          builder: (context, constraints) {
            final window = MediaQuery.sizeOf(context);
            final room = constraints.hasBoundedHeight
                ? constraints.maxHeight
                : window.height;
            // Until the document tells its height it has all the room, so one
            // that fills its window does.
            final least = math.min(DocumentFrameView.minHeight, room);
            final height = (_height ?? room).clamp(least, room);
            return SizedBox(
              width: constraints.hasBoundedWidth
                  ? constraints.maxWidth
                  : window.width,
              height: height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Semantics(
                    container: true,
                    label: l10n.documentFrameLabel,
                    child: Focus(
                      focusNode: _node,
                      canRequestFocus: _phase == _Phase.shown,
                      // The platform view has a focus node of its own, which
                      // would be one more stop on the way past.
                      descendantsAreFocusable: false,
                      onFocusChange: _focusChanged,
                      child: Listener(
                        key: _surface,
                        behavior: HitTestBehavior.opaque,
                        child: _frame!.build(),
                      ),
                    ),
                  ),
                  if (_ring)
                    IgnorePointer(
                      child: DecoratedBox(
                        key: const ValueKey('document-frame-focus'),
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: PircColorTokens.of(
                              context,
                            )['accent.default'],
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  if (_phase == _Phase.loading)
                    Center(
                      child: PircProgress(
                        size: PircProgressSize.block,
                        semanticLabel: l10n.documentFrameLoading,
                      ),
                    ),
                ],
              ),
            );
          },
        );
    }
  }
}
