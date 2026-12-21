import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'progress.dart';
import 'result_indicator.dart';

/// `e-work` / F §5.6: a work conversation inside a pot conversation.
///
/// With [WorkCard.animateIn] true the card unfolds from height 0 with a fade
/// over [PircMotion.enter] (300 ms). Under reduced motion the final height is
/// kept and only a 150 ms linear fade runs; with motion off or animateIn false
/// it appears at once. The [status] mark is
/// the shared [ResultIndicator]: a running [ProgressRing], neutral or an
/// error/abort/waiting/unknown symbol. The result text and [detail] update
/// in place and never wait for the indicator: a new [detail] floats up 8 and
/// fades in over 300 ms.
///
/// Each work and round keeps its own widget identity. A status that goes from
/// an open state ([ResultStatus.running], [ResultStatus.stopping],
/// [ResultStatus.needsInput]) to a terminal one keeps the same indicator so
/// [ProgressRing] can finish its lap; a later open state starts a new round
/// with a new indicator key. The parent should still key the card itself by
/// work ID so two works never share state.
class WorkCard extends StatefulWidget {
  const WorkCard({
    super.key,
    required this.title,
    required this.status,
    this.identity,
    this.meta,
    this.statusLabel,
    this.statusColor,
    this.detail,
    this.detailColor,
    this.onTap,
    this.actionLabel,
    this.onAction,
    this.actionBusy = false,
    this.animateIn = true,
  });

  final String title;

  /// The work identity (its work ID). Together with the local round counter
  /// it keys the [ResultIndicator]: the same work keeps the key across
  /// running to completed within one round, and gets a new key for a new
  /// round.
  final Object? identity;

  /// Who coordinates the work and the host, shown before the status word.
  final String? meta;

  /// The localized state word (running, waiting, failed, …). It is shown
  /// in the visual line and announced through the shared [ResultIndicator]
  /// as a live region; it is never duplicated in the card's own label.
  final String? statusLabel;
  final Color? statusColor;

  /// The current real result/working state of this work and round.
  final ResultStatus status;

  /// A result line, such as the reason a run failed. Shown in place below the
  /// subtitle; omitted when null or empty.
  final String? detail;
  final Color? detailColor;

  /// Opens the work conversation. The whole information area is one button
  /// target and one merged semantic node.
  final VoidCallback? onTap;

  /// An explicit query/re-read action, shown for an unknown result.
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Disables the query action while a read is in flight.
  final bool actionBusy;

  /// Whether the card unfolds when first mounted. New conversation content
  /// passes true; history, backfill and recycled rows pass false so they are
  /// shown at their end state without replay.
  final bool animateIn;

  @override
  State<WorkCard> createState() => _WorkCardState();
}

class _WorkCardState extends State<WorkCard> with TickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(vsync: this);
  late final AnimationController _result = AnimationController(
    vsync: this,
    value: _hasDetail(widget.detail) ? 1 : 0,
  );

  PircMotionPolicy _policy = const PircMotionPolicy(PircMotionLevel.full);
  Curve _revealCurve = PircMotion.enterCurve;
  Curve _resultCurve = PircMotion.enterCurve;
  bool _started = false;
  int _round = 0;

  static bool _hasDetail(String? detail) =>
      detail != null && detail.trim().isNotEmpty;

  static bool _isOpen(ResultStatus status) => switch (status) {
    ResultStatus.running ||
    ResultStatus.stopping ||
    ResultStatus.needsInput => true,
    _ => false,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = PircMotionPolicy.of(context);
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final first = !_started;
    _policy = next;
    if (next.isOff || !tickerEnabled || !widget.animateIn) {
      _reveal.stop();
      _reveal.value = 1;
      _started = true;
      _result.stop();
      _result.value = _hasDetail(widget.detail) ? 1 : 0;
      return;
    }
    if (first) {
      _started = true;
      _revealCurve = next.transitionCurve(PircMotion.enterCurve);
      _reveal.duration = next.transition(PircMotion.enter);
      _reveal.forward(from: 0);
    } else if (!next.moves && _reveal.isAnimating) {
      _revealCurve = Curves.linear;
      _reveal.animateTo(1, duration: next.fadeDuration, curve: Curves.linear);
    }
    if (!next.moves && _result.isAnimating) {
      _resultCurve = Curves.linear;
      _result.animateTo(1, duration: next.fadeDuration, curve: Curves.linear);
    }
  }

  void _startResultReveal(PircMotionPolicy policy) {
    if (policy.isOff) {
      _result.stop();
      _result.value = 1;
      return;
    }
    _resultCurve = policy.transitionCurve(PircMotion.enterCurve);
    _result.duration = policy.transition(PircMotion.enter);
    _result.forward(from: 0);
  }

  @override
  void didUpdateWidget(WorkCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.identity != widget.identity) {
      _round = 0;
      _result.stop();
      _result.value = _hasDetail(widget.detail) ? 1 : 0;
    }
    final wasOpen = _isOpen(oldWidget.status);
    final nowOpen = _isOpen(widget.status);
    if (!wasOpen && nowOpen) {
      // A previous round ended (or was unknown) and this work is running
      // again: a fresh indicator and a fresh result slot, never the old check.
      _round++;
      _result.stop();
      _result.value = 0;
    }
    final hadDetail = _hasDetail(oldWidget.detail);
    final hasDetail = _hasDetail(widget.detail);
    if (!hasDetail) {
      if (hadDetail) {
        _result.stop();
        _result.value = 0;
      }
    } else if (!hadDetail) {
      if (_policy.isOff) {
        _result.stop();
        _result.value = 1;
      } else {
        _startResultReveal(_policy);
      }
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    _result.dispose();
    super.dispose();
  }

  String get _semanticsLabel {
    return [
      widget.title.trim(),
      (widget.meta ?? '').trim(),
      if (_hasDetail(widget.detail)) widget.detail!.trim(),
    ].where((part) => part.isNotEmpty).join(', ');
  }

  bool get _hasSubtitle =>
      (widget.meta ?? '').trim().isNotEmpty ||
      (widget.statusLabel ?? '').trim().isNotEmpty;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([_reveal, _result]),
    builder: (context, _) => _buildCard(context),
  );

  Widget _buildCard(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final policy = _policy;
    final revealT = _revealCurve
        .transform(_reveal.value.clamp(0.0, 1.0))
        .clamp(0.0, 1.0);
    final heightFactor = policy.moves ? revealT : 1.0;
    final contentOpacity = policy.isOff ? 1.0 : revealT;
    final label = _semanticsLabel;

    final info = Padding(
      padding: EdgeInsets.fromLTRB(
        14,
        12,
        14,
        widget.actionLabel != null && widget.onAction != null ? 4 : 12,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: ResultIndicator(
                  key: ValueKey(
                    'work-card-result-${widget.identity ?? ''}-$_round',
                  ),
                  status: widget.status,
                  size: ProgressRingSize.inline,
                  semanticLabel: (widget.statusLabel ?? '').trim().isEmpty
                      ? null
                      : widget.statusLabel!.trim(),
                  liveRegion: true,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ExcludeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    widget.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: PircType.titleTile.size,
                      height: 20 / PircType.titleTile.size,
                      fontWeight: FontWeight.w600,
                      color: colors['text.primary'],
                    ),
                  ),
                  if (_hasSubtitle) _subtitle(colors),
                  if (_hasDetail(widget.detail)) _resultLine(colors, policy),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    final infoWithSemantics = widget.onTap == null
        ? Semantics(container: true, label: label, child: info)
        : Semantics(
            container: true,
            button: true,
            label: label,
            onTap: widget.onTap,
            child: InkWell(
              excludeFromSemantics: true,
              onTap: widget.onTap,
              child: info,
            ),
          );

    final action = widget.actionLabel != null && widget.onAction != null
        ? Padding(
            padding: const EdgeInsets.fromLTRB(50, 0, 8, 6),
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: widget.actionBusy ? null : widget.onAction,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, PircSize.touchTargetMin),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontSize: PircType.secondary.size,
                    height: 18 / PircType.secondary.size,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                icon: widget.actionBusy
                    ? const SizedBox.square(
                        dimension: PircSize.progressInline,
                        child: PircProgress(size: PircProgressSize.inline),
                      )
                    : const Icon(LucideIcons.refreshCw, size: 16),
                label: Text(widget.actionLabel!),
              ),
            ),
          )
        : null;

    final card = Material(
      color: colors['surface.page'],
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: colors['line.default'],
          width: PircSize.strokeBorder,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [infoWithSemantics, ?action],
      ),
    );

    final bounded = Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: card,
      ),
    );

    return ClipRect(
      child: Align(
        alignment: Alignment.topLeft,
        heightFactor: heightFactor,
        child: Opacity(
          opacity: contentOpacity,
          alwaysIncludeSemantics: true,
          child: bounded,
        ),
      ),
    );
  }

  Widget _subtitle(PircColorTokens colors) {
    final meta = (widget.meta ?? '').trim();
    final status = (widget.statusLabel ?? '').trim();
    final spans = <InlineSpan>[
      if (meta.isNotEmpty) TextSpan(text: meta),
      if (status.isNotEmpty) ...[
        if (meta.isNotEmpty) const TextSpan(text: ' · '),
        TextSpan(
          text: status,
          style: widget.statusColor == null
              ? null
              : TextStyle(color: widget.statusColor),
        ),
      ],
    ];
    return Text.rich(
      TextSpan(children: spans),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: PircType.secondary.size,
        height: 18 / PircType.secondary.size,
        color: colors['text.muted'],
      ),
    );
  }

  Widget _resultLine(PircColorTokens colors, PircMotionPolicy policy) {
    final t = _resultCurve
        .transform(_result.value.clamp(0.0, 1.0))
        .clamp(0.0, 1.0);
    final heightFactor = policy.moves ? t : 1.0;
    final opacity = policy.isOff ? 1.0 : t;
    return ClipRect(
      child: Align(
        alignment: Alignment.topLeft,
        heightFactor: heightFactor,
        child: Opacity(
          opacity: opacity,
          alwaysIncludeSemantics: true,
          child: Transform.translate(
            offset: Offset(0, policy.moves ? 8 * (1 - t) : 0),
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                widget.detail!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: PircType.secondary.size,
                  height: 18 / PircType.secondary.size,
                  color: widget.detailColor ?? colors['text.secondary'],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
