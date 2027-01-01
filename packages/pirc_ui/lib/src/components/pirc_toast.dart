import 'dart:async';

import 'package:flutter/material.dart';

import '../adaptive_scaffold.dart';
import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'buttons.dart';

/// Content shown by [PircToastHost].
@immutable
class PircToastData {
  const PircToastData({
    required this.message,
    this.leading,
    this.surfaceKey = const Key('pirc-toast'),
    this.motionKey = const Key('pirc-toast-motion'),
    this.messageKey = const Key('pirc-toast-text'),
    this.visibleFor = PircToast.visibleFor,
  });

  final String message;

  /// An optional leading mark, such as the pairing success avatar.
  final Widget? leading;
  final Key? surfaceKey;
  final Key? motionKey;
  final Key? messageKey;
  final Duration visibleFor;
}

/// One-shot announcements for the single [PircToastHost]. A new call replaces
/// the current toast and restarts the visibility timer.
class PircToastController extends ChangeNotifier {
  PircToastData? _current;
  int _sequence = 0;

  PircToastData? get current => _current;

  /// Increases on every [show] call, so repeating the same message still
  /// replaces the previous notice and restarts its timer.
  int get sequence => _sequence;

  void show(PircToastData data) {
    _current = data;
    _sequence++;
    notifyListeners();
  }
}

/// Makes the nearest [PircToastHost] available to the widgets below it.
class PircToastScope extends InheritedWidget {
  const PircToastScope({
    super.key,
    required this.controller,
    this.copied,
    required super.child,
  });

  final PircToastController controller;

  /// What a selection toolbar says once its Copy was used.
  final String? copied;

  static PircToastController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PircToastScope>()?.controller;

  static PircToastController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null, 'No PircToastHost above this context.');
    return controller!;
  }

  /// Says that a selected part was copied, where there is a host.
  static void tellCopied(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<PircToastScope>();
    final message = scope?.copied;
    if (message != null) {
      scope!.controller.show(PircToastData(message: message));
    }
  }

  @override
  bool updateShouldNotify(PircToastScope oldWidget) =>
      controller != oldWidget.controller || copied != oldWidget.copied;
}

/// Shows a success notice through the nearest [PircToastHost].
///
/// When there is no host (for example a single widget under test), it does
/// nothing rather than creating a duplicate local overlay.
void showPircToast(
  BuildContext context,
  String message, {
  Widget? leading,
  Key? surfaceKey,
  Key? motionKey,
  Key? messageKey,
  Duration visibleFor = PircToast.visibleFor,
}) {
  final controller = PircToastScope.maybeOf(context);
  controller?.show(
    PircToastData(
      message: message,
      leading: leading,
      surfaceKey: surfaceKey ?? const Key('pirc-toast'),
      motionKey: motionKey ?? const Key('pirc-toast-motion'),
      messageKey: messageKey ?? const Key('pirc-toast-text'),
      visibleFor: visibleFor,
    ),
  );
}

/// The ink pill success notice (`c-toast`): `text.primary` fill,
/// `surface.page` text, a pill shape and the shared overlay shadow.
class PircToast extends StatelessWidget {
  const PircToast({
    super.key,
    required this.message,
    this.leading,
    this.surfaceKey,
    this.messageKey,
  });

  /// How long a success notice stays before starting its exit.
  static const visibleFor = Duration(milliseconds: 2600);

  final String message;
  final Widget? leading;
  final Key? surfaceKey;
  final Key? messageKey;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(
      fontSize: PircType.snackbar.size,
      height: PircType.snackbar.lineHeight! / PircType.snackbar.size,
      fontWeight: pircFontWeight(PircType.snackbar.weight),
      letterSpacing: PircType.snackbar.letterSpacing,
      color: colors['surface.page'],
    );
    final elevation = Theme.of(context).extension<PircElevationTokens>();
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(PircRadius.pill),
          boxShadow: elevation?.overlayFloat,
        ),
        child: Material(
          key: surfaceKey,
          color: colors['text.primary'],
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: PircSpacing.stackLg,
              vertical: PircSpacing.stackSm,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leading != null)
                  Padding(
                    padding: const EdgeInsets.only(right: PircSpacing.stackSm),
                    child: leading,
                  ),
                Flexible(
                  child: Text(message, key: messageKey, style: style),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Displays the controller's current [PircToast] above [child], in the root
/// overlay area rather than inside a route. It ignores input, avoids the
/// bottom safe area, keyboard and compact tab bar, fades and moves up over
/// [PircMotion.fast], and exits after the notice's timer independently of
/// the animation.
class PircToastHost extends StatefulWidget {
  const PircToastHost({
    super.key,
    required this.controller,
    this.copied,
    required this.child,
  });

  final PircToastController controller;

  /// See [PircToastScope.copied].
  final String? copied;
  final Widget child;

  @override
  State<PircToastHost> createState() => _PircToastHostState();
}

class _PircToastHostState extends State<PircToastHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: PircMotion.fast,
    animationBehavior: AnimationBehavior.preserve,
  );
  Timer? _timer;
  PircToastData? _data;
  int _seenSequence = 0;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _seenSequence = widget.controller.sequence;
    widget.controller.addListener(_onToast);
    if (widget.controller.current != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _show(widget.controller.current!);
      });
    }
  }

  @override
  void didUpdateWidget(covariant PircToastHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onToast);
      widget.controller.addListener(_onToast);
      _seenSequence = widget.controller.sequence;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    if (policy.isOff && _data != null) {
      _animation.stop();
      _animation.value = _visible ? 1 : 0;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.controller.removeListener(_onToast);
    _animation.dispose();
    super.dispose();
  }

  void _onToast() {
    if (!mounted) return;
    if (widget.controller.sequence == _seenSequence) return;
    _seenSequence = widget.controller.sequence;
    final data = widget.controller.current;
    if (data != null) _show(data);
  }

  void _show(PircToastData data) {
    if (!mounted) return;
    _timer?.cancel();
    final policy = PircMotionPolicy.of(context);
    setState(() {
      _data = data;
      _visible = true;
    });
    _animation.stop();
    if (policy.isOff) {
      _animation.value = 1;
    } else {
      _animation.animateTo(
        1,
        duration: policy.moves ? PircMotion.fast : policy.fadeDuration,
        curve: policy.moves ? PircMotion.ease : Curves.linear,
      );
    }
    _timer = Timer(data.visibleFor, _hide);
  }

  void _hide() {
    if (!mounted) return;
    final policy = PircMotionPolicy.of(context);
    setState(() => _visible = false);
    _animation.stop();
    if (policy.isOff) {
      _animation.value = 0;
      setState(() => _data = null);
      return;
    }
    _animation.animateTo(
      0,
      duration: policy.moves ? PircMotion.fast : policy.fadeDuration,
      curve: policy.moves ? PircMotion.ease : Curves.linear,
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final content = Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _animation,
              builder: (context, _) {
                final toast = data;
                final value = _animation.value.clamp(0.0, 1.0);
                if (toast == null || (!_visible && value == 0)) {
                  return const SizedBox.shrink();
                }
                final policy = PircMotionPolicy.of(context);
                final media = MediaQuery.of(context);
                final offset = policy.moves ? (1 - value) * 8 : 0.0;
                // Compact layouts have a bottom NavigationBar (56) above the
                // bottom safe area; wider layouts use only the rail and must
                // not reserve a nonexistent tab bar.
                final bottomTabs =
                    PircLayout.forWidth(media.size.width) == PircLayout.compact
                    ? PircSize.tabBarHeight
                    : 0.0;
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    PircSpacing.gutterPhone,
                    0,
                    PircSpacing.gutterPhone,
                    media.padding.bottom +
                        bottomTabs +
                        media.viewInsets.bottom +
                        PircSpacing.stackLg,
                  ),
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Opacity(
                      opacity: value,
                      child: Transform.translate(
                        key: toast.motionKey,
                        offset: Offset(0, offset),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: PircSize.snackbarWidth,
                          ),
                          child: PircToast(
                            message: toast.message,
                            leading: toast.leading,
                            surfaceKey: toast.surfaceKey,
                            messageKey: toast.messageKey,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
    return PircToastScope(
      controller: widget.controller,
      copied: widget.copied,
      child: content,
    );
  }
}
