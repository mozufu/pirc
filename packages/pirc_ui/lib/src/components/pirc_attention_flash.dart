import 'package:flutter/widgets.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'feedback_motion_visibility.dart';

/// F §5.10 needs-attention feedback: blends `accent.soft` over [color] once
/// when [active] changes from false to true, then returns to [color].
///
/// Full motion flashes up over [PircMotion.attentionFlash] (250 ms) and down
/// over [PircMotion.attentionFade] (600 ms). Reduced motion uses one 150 ms
/// linear pulse; motion off shows the rest background immediately. An item
/// already [active] on first build, recreated by a filter or refresh, keeps
/// the rest background so history, filters and reconnect never replay the
/// flash. Only a false -> true change on the same mounted item plays it, once.
///
/// The flash is purely visual: it takes no ticker while at rest, stops and
/// settles at the rest background while hidden, off-screen or backgrounded,
/// and never triggers haptics.
class PircAttentionFlash extends StatefulWidget {
  const PircAttentionFlash({
    super.key,
    required this.child,
    this.active = false,
    this.color,
    this.backgroundKey = defaultBackgroundKey,
  });

  /// Default key on the [ColoredBox] that paints the rest/flash background.
  static const defaultBackgroundKey = Key('pirc-attention-flash-background');

  final Widget child;

  /// Whether the item currently needs the user's attention. Only a false ->
  /// true change after mount plays one flash.
  final bool active;

  /// The rest background behind [child], such as a selected row fill. Null is
  /// transparent.
  final Color? color;

  /// Key on the background [ColoredBox], for tests and capture harnesses.
  final Key? backgroundKey;

  @override
  State<PircAttentionFlash> createState() => _PircAttentionFlashState();
}

class _PircAttentionFlashState extends State<PircAttentionFlash>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: PircMotion.attentionFlash + PircMotion.attentionFade,
    animationBehavior: AnimationBehavior.preserve,
  )..addListener(_onTick);

  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  bool _tickerEnabled = true;
  bool _appActive = true;
  bool _visibilityCheckScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appActive = lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextPolicy = PircMotionPolicy.of(context);
    final nextTicker = TickerMode.valuesOf(context).enabled;
    final changed = nextPolicy != _policy || nextTicker != _tickerEnabled;
    _policy = nextPolicy;
    _tickerEnabled = nextTicker;
    if (changed && _controller.isAnimating) _settle();
  }

  @override
  void didUpdateWidget(covariant PircAttentionFlash oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    if (widget.active) {
      _trigger();
    } else {
      _settle();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (active == _appActive) return;
    _appActive = active;
    if (!active) _settle();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  bool get _canAnimate =>
      !_policy.isOff &&
      _tickerEnabled &&
      _appActive &&
      feedbackMotionIsVisible(context);

  void _trigger() {
    if (!mounted) return;
    if (!_canAnimate) {
      _settle();
      return;
    }
    _controller.stop();
    _controller.duration = _policy.isFull
        ? PircMotion.attentionFlash + PircMotion.attentionFade
        : PircMotion.fast;
    _controller.forward(from: 0);
  }

  void _onTick() {
    if (!_controller.isAnimating) return;
    if (!_canAnimate) {
      _settle();
      return;
    }
    if (_visibilityCheckScheduled) return;
    _visibilityCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityCheckScheduled = false;
      if (!mounted || !_controller.isAnimating) return;
      if (!_canAnimate) _settle();
    });
  }

  void _settle() {
    if (_controller.isAnimating) _controller.stop();
    if (_controller.value != 0) _controller.value = 0;
  }

  /// How much of `accent.soft` to blend in at controller progress [t].
  double _amountAt(double t) {
    if (_policy.isOff) return 0;
    final progress = t.clamp(0.0, 1.0);
    if (_policy.isReduced) {
      // 150 ms linear pulse: fade in to the peak, then back to rest.
      return 1 - (2 * progress - 1).abs();
    }
    final total = PircMotion.attentionFlash + PircMotion.attentionFade;
    final elapsed = progress * total.inMicroseconds;
    final up = PircMotion.attentionFlash.inMicroseconds;
    if (elapsed <= up) {
      final local = up == 0 ? 1.0 : elapsed / up;
      return PircMotion.standardCurve.transform(local).clamp(0.0, 1.0);
    }
    final down = PircMotion.attentionFade.inMicroseconds;
    final local = down == 0 ? 1.0 : (elapsed - up) / down;
    return (1 - PircMotion.standardCurve.transform(local)).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final base = widget.color ?? const Color(0x00000000);
    final accent = colors['accent.soft'];
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final amount = _amountAt(_controller.value);
        final background = amount <= 0
            ? base
            : Color.alphaBlend(
                accent.withValues(alpha: accent.a * amount),
                base,
              );
        return ColoredBox(
          key: widget.backgroundKey,
          color: background,
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
