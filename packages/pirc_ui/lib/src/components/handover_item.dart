import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'log_row.dart';

/// How well an item fits its receiver (`e-fit`).
enum HandoverFit {
  /// The receiver can do it as it is (`text.success`, ✓).
  ok,

  /// It can, with less (`text.warning`, !).
  narrowed,

  /// It cannot; the item stops (`status.danger`, ■).
  stop,

  /// Nothing to check yet, or not handed over (`text.muted`, ·).
  muted,
}

/// `e-to`: the receiver of one item: its avatar (26) and name, or "No one"
/// ([none]) without an avatar, with a small chevron.
class HandoverTarget extends StatelessWidget {
  const HandoverTarget({
    super.key,
    required this.label,
    this.avatar,
    this.none = false,
    this.onTap,
    this.color,
  });

  final String label;
  final Widget? avatar;
  final bool none;
  final VoidCallback? onTap;

  /// The fill; `fill.hover` by default ("Give everything to…" sits on the
  /// grouped page and uses `surface.layer`).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Material(
      color: color ?? colors['fill.hover'],
      shape: const StadiumBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Container(
          height: 34,
          padding: EdgeInsets.only(
            left: none || avatar == null ? 12 : 4,
            right: 10,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              if (!none) ?avatar,
              Text(
                label,
                style: TextStyle(
                  fontSize: PircType.buttonCompact.size,
                  fontWeight: FontWeight.w500,
                  color: none ? colors['text.muted'] : colors['text.primary'],
                ),
              ),
              Icon(
                LucideIcons.chevronDown,
                size: 12,
                color: colors['text.muted'],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `e-check`: a round tick (26 here): ink when on, a ring when off, in a
/// [hitSize] square (44; a row that is tapped as a whole may pass [size]).
class RoundCheck extends StatelessWidget {
  const RoundCheck({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    this.size = 26,
    this.hitSize = 44,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;
  final double size;
  final double hitSize;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Semantics(
      checked: value,
      label: semanticLabel,
      enabled: onChanged != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: SizedBox.square(
          dimension: hitSize,
          child: Center(
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: value ? colors['text.primary'] : null,
                border: value
                    ? null
                    : Border.all(color: colors['line.strong'], width: 1.5),
              ),
              child: value
                  ? Icon(
                      LucideIcons.check,
                      size: 13,
                      weight: 700,
                      color: colors['surface.page'],
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// `e-hi`: one item a pot holds, in a handover or retire screen.
///
/// The [kind] tag and [title] with a chevron that opens the [details];
/// under them the [subtitle] and either the receiver ([target], after
/// [toLabel]) or a [RoundCheck] ([checked]); then the [fit] line.
///
/// The chevron and the details share [PircMotion.standard] and the
/// standard curve. Under reduced motion and when motion is off the
/// expansion snaps to its end, and a collapsing details box immediately
/// leaves pointer, focus and semantics before it is unmounted.
class HandoverItem extends StatefulWidget {
  const HandoverItem({
    super.key,
    required this.kind,
    required this.title,
    this.subtitle,
    this.toLabel,
    this.target,
    this.checked,
    this.onChecked,
    this.checkLabel,
    this.fit,
    this.fitText,
    this.details = const [],
    this.detailsAction,
    this.expanded = false,
    this.onExpand,
    this.first = false,
  });

  final String kind;
  final String title;
  final String? subtitle;

  /// "To" before the [target].
  final String? toLabel;
  final HandoverTarget? target;

  /// Shown as a [RoundCheck] when not null (a pot's own proposal).
  final bool? checked;
  final ValueChanged<bool>? onChecked;
  final String? checkLabel;
  final HandoverFit? fit;
  final String? fitText;

  /// Shown in a box when [expanded].
  final List<String> details;

  /// A button under the [details] in their box ("Adjust ○○'s
  /// permissions…").
  final Widget? detailsAction;
  final bool expanded;
  final VoidCallback? onExpand;

  /// The first item has no hairline above.
  final bool first;

  @override
  State<HandoverItem> createState() => _HandoverItemState();
}

class _HandoverItemState extends State<HandoverItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _expansion = AnimationController(
    vsync: this,
    duration: PircMotion.standard,
    value: widget.expanded ? 1 : 0,
  )..addStatusListener(_handleStatus);

  PircMotionLevel _level = PircMotionLevel.full;
  bool _hasPolicy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    final previous = _level;
    _level = policy.level;
    final snap = policy.snap(PircMotion.standard);
    _expansion.duration = snap;
    if (!_hasPolicy) {
      _hasPolicy = true;
      _expansion.value = widget.expanded ? 1 : 0;
      return;
    }
    if (_level != previous && !policy.isFull) {
      // Reduced or off motion snaps an in-flight expansion to its end.
      _expansion.stop();
      _expansion.value = widget.expanded ? 1 : 0;
      if (mounted) setState(() {});
    }
  }

  @override
  void didUpdateWidget(HandoverItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expanded == widget.expanded) return;
    final policy = PircMotionPolicy(_level);
    final target = widget.expanded ? 1.0 : 0.0;
    if (!policy.isFull) {
      _expansion.stop();
      _expansion.value = target;
      return;
    }
    _expansion.duration = policy.snap(PircMotion.standard);
    if (widget.expanded) {
      _expansion.forward();
    } else {
      _expansion.reverse();
    }
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) setState(() {});
  }

  @override
  void dispose() {
    _expansion.removeStatusListener(_handleStatus);
    _expansion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    final curve = policy.snapCurve(PircMotion.ease);
    final meta = TextStyle(
      fontSize: PircType.caption.size,
      height: 18 / PircType.caption.size,
      color: colors['text.muted'],
    );
    final hasDetails =
        widget.details.isNotEmpty || widget.detailsAction != null;
    final showDetails =
        hasDetails &&
        (widget.expanded ||
            _expansion.status == AnimationStatus.forward ||
            _expansion.status == AnimationStatus.reverse ||
            _expansion.value > 0);
    Widget? details;
    if (showDetails) {
      final size = CurvedAnimation(parent: _expansion, curve: curve);
      details = ClipRect(
        child: SizeTransition(
          key: const ValueKey('handover-details-size'),
          sizeFactor: size,
          alignment: Alignment.topCenter,
          child: FadeTransition(
            key: const ValueKey('handover-details-fade'),
            opacity: size,
            child: ExcludeFocus(
              excluding: !widget.expanded,
              child: IgnorePointer(
                ignoring: !widget.expanded,
                child: ExcludeSemantics(
                  excluding: !widget.expanded,
                  child: Container(
                    key: const ValueKey('handover-details'),
                    width: double.infinity,
                    margin: const EdgeInsets.only(top: 10),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: colors['surface.subtle'],
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        for (final line in widget.details)
                          Text(
                            line,
                            style: TextStyle(
                              fontSize: PircType.secondary.size,
                              height: 19 / PircType.secondary.size,
                              color: colors['text.secondary'],
                            ),
                          ),
                        if (widget.detailsAction != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: widget.detailsAction,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return CustomPaint(
      painter: widget.first ? null : _Line(colors['line.hairline']),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: widget.onExpand != null,
              expanded: !hasDetails ? null : widget.expanded,
              child: InkWell(
                onTap: widget.onExpand,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: LogTag(widget.kind),
                    ),
                    Expanded(
                      child: Text(
                        widget.title,
                        style: TextStyle(
                          fontSize: PircType.row.size,
                          height: 21 / PircType.row.size,
                          fontWeight: FontWeight.w500,
                          color: colors['text.primary'],
                        ),
                      ),
                    ),
                    if (widget.onExpand != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: AnimatedBuilder(
                          animation: _expansion,
                          builder: (context, child) => Transform.rotate(
                            key: const ValueKey('handover-chevron-transform'),
                            angle: math.pi * curve.transform(
                              _expansion.value.clamp(0.0, 1.0),
                            ),
                            child: child,
                          ),
                          child: Icon(
                            LucideIcons.chevronDown,
                            size: 16,
                            color: colors['text.muted'],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (widget.subtitle != null ||
                widget.target != null ||
                widget.checked != null)
              ConstrainedBox(
                key: const Key('handover-to'),
                constraints: const BoxConstraints(minHeight: 36),
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: Text(
                          widget.subtitle ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: meta,
                        ),
                      ),
                      if (widget.target != null) ...[
                        if (widget.toLabel != null)
                          Text(widget.toLabel!, style: meta),
                        widget.target!,
                      ],
                      if (widget.checked != null)
                        SizedBox(
                          width: 26,
                          height: 26,
                          child: OverflowBox(
                            maxWidth: 44,
                            maxHeight: 44,
                            child: RoundCheck(
                              value: widget.checked!,
                              onChanged: widget.onChecked,
                              semanticLabel: widget.checkLabel,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (widget.fit != null && widget.fitText != null)
              _FitLine(widget.fit!, widget.fitText!),
            ?details,
          ],
        ),
      ),
    );
  }
}

class _FitLine extends StatelessWidget {
  const _FitLine(this.fit, this.text);
  final HandoverFit fit;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final color = switch (fit) {
      HandoverFit.ok => colors['text.success'],
      HandoverFit.narrowed => colors['text.warning'],
      HandoverFit.stop => colors['status.danger'],
      HandoverFit.muted => colors['text.muted'],
    };
    final style = TextStyle(
      fontSize: PircType.secondary.size,
      height: 19 / PircType.secondary.size,
      color: color,
    );
    final glyph = switch (fit) {
      HandoverFit.ok => '✓',
      HandoverFit.narrowed => '!',
      HandoverFit.stop => '■',
      HandoverFit.muted => '·',
    };
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          SizedBox(width: 14, child: Text(glyph, style: style)),
          Expanded(child: Text(text, style: style)),
        ],
      ),
    );
  }
}

class _Line extends CustomPainter {
  const _Line(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(
    Rect.fromLTWH(16, 0, size.width - 16, 1),
    Paint()..color = color,
  );

  @override
  bool shouldRepaint(_Line old) => old.color != color;
}

/// `e-mode`: how a pot may use a work model, as a small pill that cycles
/// ("Direct" / "Ask you"), 32 high, with a chevron.
class ModelAccess extends StatelessWidget {
  const ModelAccess({
    super.key,
    required this.label,
    required this.onTap,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      child: Material(
        color: colors['fill.hover'],
        shape: const StadiumBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Container(
            height: 32,
            padding: const EdgeInsets.only(left: 12, right: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: PircType.secondary.size,
                    fontWeight: FontWeight.w500,
                    color: colors['text.primary'],
                  ),
                ),
                Icon(
                  LucideIcons.chevronDown,
                  size: 12,
                  color: colors['text.muted'],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
