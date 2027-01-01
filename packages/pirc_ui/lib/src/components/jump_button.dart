import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'chat_row.dart';

/// `c-jump`: the round button with an arrow over a conversation that is
/// scrolled up. It leads back to the newest message and carries the number of
/// messages that arrived meanwhile. With a [notice], something that waits for
/// the user, it is a pill with those words.
///
/// It fades in and grows a little over [PircMotion.fast]; reduced motion only
/// fades, and with motion off it is simply there.
class PircJumpButton extends StatefulWidget {
  const PircJumpButton({
    super.key,
    required this.visible,
    this.count = 0,
    this.notice,
    required this.label,
    required this.onPressed,
  });

  final bool visible;

  /// New messages below; none are drawn for 0.
  final int count;
  final String? notice;

  /// What a screen reader says for the round button.
  final String label;
  final VoidCallback onPressed;

  /// The size of the round button. What is pressed is a little larger.
  static const diameter = 40.0;

  @override
  State<PircJumpButton> createState() => _PircJumpButtonState();
}

class _PircJumpButtonState extends State<PircJumpButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(
    vsync: this,
    duration: PircMotion.fast,
    animationBehavior: AnimationBehavior.preserve,
  );
  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  Curve _curve = PircMotion.ease;
  bool _moves = true;
  bool _tickerEnabled = true;
  bool _started = false;

  /// What it shows, kept while it fades away.
  late int _count = widget.count;
  late String? _notice = widget.notice;
  late String _label = widget.label;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final previous = _policy;
    _policy = PircMotionPolicy.of(context);
    final ticker = TickerMode.valuesOf(context).enabled;
    final changed = _policy != previous || ticker != _tickerEnabled;
    _tickerEnabled = ticker;
    if (!_started) {
      _started = true;
      if (widget.visible) _toTarget();
    } else if (changed) {
      _finish();
    }
  }

  @override
  void didUpdateWidget(PircJumpButton old) {
    super.didUpdateWidget(old);
    if (widget.visible) {
      _count = widget.count;
      _notice = widget.notice;
      _label = widget.label;
    }
    if (widget.visible != old.visible) _toTarget();
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  double get _target => widget.visible ? 1 : 0;

  void _toTarget() {
    _moves = _policy.moves;
    _curve = _policy.transitionCurve(PircMotion.ease);
    final duration = _policy.transition(PircMotion.fast);
    if (_policy.isOff || !_tickerEnabled || duration == Duration.zero) {
      _in.stop();
      _in.value = _target;
      return;
    }
    _in.animateTo(_target, duration: duration, curve: Curves.linear);
  }

  /// The preference or the visibility of the page changed on the way: reduced
  /// motion keeps a linear fade, anything else is at its end.
  void _finish() {
    if (_policy.isOff || !_tickerEnabled) {
      _in.stop();
      _in.value = _target;
      return;
    }
    if (!_in.isAnimating) return;
    final current = _curve.transform(_in.value.clamp(0.0, 1.0));
    _moves = false;
    _curve = Curves.linear;
    _in.stop();
    _in.value = current.clamp(0.0, 1.0);
    _in.animateTo(
      _target,
      duration: _policy.fadeDuration,
      curve: Curves.linear,
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _in,
    builder: (context, _) {
      final raw = _in.value.clamp(0.0, 1.0);
      if (!widget.visible && raw <= 0) return const SizedBox.shrink();
      final progress = _curve.transform(raw).clamp(0.0, 1.0);
      return IgnorePointer(
        ignoring: !widget.visible,
        child: ExcludeSemantics(
          excluding: !widget.visible,
          child: Opacity(
            key: const ValueKey('jump-opacity'),
            opacity: _policy.isOff ? 1.0 : progress,
            child: Transform.scale(
              key: const ValueKey('jump-scale'),
              scale: _policy.moves && _moves
                  ? PircMotion.pressScale +
                        (1 - PircMotion.pressScale) * progress
                  : 1.0,
              child: _button(context),
            ),
          ),
        ),
      );
    },
  );

  Widget _button(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final elevation = Theme.of(context).extension<PircElevationTokens>();
    final notice = _notice;
    final ink = colors[notice == null ? 'text.primary' : 'text.warning'];
    final arrow = Icon(
      LucideIcons.arrowDown,
      size: notice == null ? PircSize.iconRow : PircSize.iconInline,
      color: ink,
    );
    return Semantics(
      button: true,
      label: notice ?? _label,
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('jump-button'),
          onTap: widget.onPressed,
          customBorder: const StadiumBorder(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: PircSize.touchTargetMin,
              minWidth: PircSize.touchTargetMin,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors['surface.layer'],
                      borderRadius: BorderRadius.circular(PircRadius.pill),
                      boxShadow: elevation?.overlayFloat,
                    ),
                    child: notice == null
                        ? SizedBox.square(
                            dimension: PircJumpButton.diameter,
                            child: Center(child: arrow),
                          )
                        : ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 36),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  arrow,
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      notice,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w500,
                                            color: ink,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                  ),
                  if (notice == null && _count > 0)
                    PositionedDirectional(
                      start: PircJumpButton.diameter - 16,
                      top: -6,
                      child: ChatBadgePill(
                        ChatBadge.unread(_count > 99 ? '99+' : '$_count'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
