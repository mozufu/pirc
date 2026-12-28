import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';

/// One chip of [FilterChips].
class FilterChipItem<T> {
  const FilterChipItem(
    this.value,
    this.label, {
    this.count,
    this.leading,
    this.key,
  });

  final T value;
  final String label;

  /// Shown after the label in `text.warning` when positive.
  final int? count;

  /// Optional content before the label, such as a pot's avatar.
  final Widget? leading;

  /// The key of the chip's [Material] surface.
  final Key? key;
}

/// Full-round filter chips (`e-f`): 34 high, `fill.hover`, the selected one
/// `action.primary`; label 14, count 12/600 in `text.warning`; they scroll
/// sideways. A chip is touched over the whole height of the strip.
///
/// Color changes, including the count, share the 150 ms `fast` transition
/// (a linear fade under reduced motion, instant when motion is off). Each
/// chip's label width is measured on its first layout (and again when its
/// label, count, direction or text scale changes), so selecting another chip
/// never moves its neighbours while preserving the rest geometry. With
/// [revealSelected], an off-screen selected chip is scrolled into view with
/// `standard` / `ease` (`jumpTo` under reduced motion and when motion is off).
class FilterChips<T> extends StatefulWidget {
  const FilterChips({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
    this.padding = const EdgeInsets.fromLTRB(
      PircSpacing.gutterPhone,
      0,
      PircSpacing.gutterPhone,
      10,
    ),
    this.height = PircSize.touchTargetMin,
    this.chipHeight,
    this.revealSelected = false,
  });

  final List<FilterChipItem<T>> items;
  final T selected;
  final ValueChanged<T> onSelected;
  final EdgeInsets padding;

  /// The height of the horizontal strip, including [padding].
  final double height;

  /// A fixed chip height; by default 34 high without leading content and 36
  /// high with it.
  final double? chipHeight;

  /// Scroll the selected chip into view when it changes or the list loads.
  final bool revealSelected;

  @override
  State<FilterChips<T>> createState() => _FilterChipsState<T>();
}

class _FilterChipsState<T> extends State<FilterChips<T>> {
  final _scroll = ScrollController(debugLabel: 'filter chips');
  final _labelWidths = <T, ({String signature, double width})>{};
  int? _scheduledEpoch;
  int _revealEpoch = 0;
  int _revealPasses = 0;
  bool _revealAnimating = false;
  bool _programmaticJump = false;
  bool _manualScroll = false;
  double? _lastWidth;
  String? _lastGeometry;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
    if (widget.revealSelected) _scheduleReveal();
  }

  /// A font that loaded after the labels were measured, such as the Web's
  /// Chinese one, changes their widths.
  void _fontsChanged() {
    setState(_labelWidths.clear);
    if (widget.revealSelected && !_manualScroll) _restartReveal();
  }

  @override
  void didUpdateWidget(covariant FilterChips<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.revealSelected) return;
    final keysChanged =
        oldWidget.items.length != widget.items.length ||
        [
          for (var i = 0; i < oldWidget.items.length; i++)
            if (i >= widget.items.length ||
                oldWidget.items[i].value != widget.items[i].value)
              i,
        ].isNotEmpty;
    if (oldWidget.selected != widget.selected ||
        keysChanged ||
        !oldWidget.revealSelected) {
      _manualScroll = false;
      _restartReveal();
    }
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _restartReveal() {
    _revealEpoch++;
    _revealPasses = 0;
    _scheduleReveal();
  }

  void _scheduleReveal() {
    final epoch = _revealEpoch;
    if (_scheduledEpoch == epoch) return;
    _scheduledEpoch = epoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scheduledEpoch == epoch) _scheduledEpoch = null;
      if (!mounted || !widget.revealSelected || !_scroll.hasClients) return;
      if (epoch != _revealEpoch || _manualScroll) return;
      _stopRevealAnimation();
      _reveal(epoch);
    });
  }

  void _stopRevealAnimation() {
    if (!_revealAnimating) return;
    _revealAnimating = false;
    if (!_scroll.hasClients) return;
    _programmaticJump = true;
    try {
      _scroll.jumpTo(_scroll.position.pixels);
    } finally {
      _programmaticJump = false;
    }
  }

  bool _onScrollNotification(ScrollNotification notification) {
    final dragged =
        (notification is ScrollStartNotification &&
            notification.dragDetails != null) ||
        (notification is ScrollUpdateNotification &&
            notification.dragDetails != null);
    final manualUpdate =
        notification is ScrollUpdateNotification &&
        notification.dragDetails == null &&
        !_revealAnimating &&
        !_programmaticJump;
    if (!dragged && !manualUpdate) return false;
    _revealAnimating = false;
    if (!_manualScroll) {
      _manualScroll = true;
      _revealEpoch++;
      _revealPasses = 0;
    }
    return false;
  }

  /// Scrolls the selected chip into view with `standard` / `ease` (or jumps
  /// under reduced motion and when motion is off). Chip widths are measured
  /// with the same text painter as the labels, so a chip beyond the lazily
  /// built part of the row is found too. A visible chip keeps the current
  /// offset; manual scrolling cancels the reveal and stays respected.
  void _reveal(int epoch) {
    if (_manualScroll || epoch != _revealEpoch) return;
    final index = widget.items.indexWhere(
      (item) => item.value == widget.selected,
    );
    if (index < 0) return;
    final position = _scroll.position;
    final widths = [
      for (final item in widget.items)
        _chipTotalWidth(
          context,
          item,
          _labelWidth(context, item, selected: item.value == widget.selected),
        ),
    ];
    final left =
        widget.padding.left +
        widths.take(index).fold<double>(0, (sum, width) => sum + width + 6);
    final right = left + widths[index];
    final viewport = position.viewportDimension;
    final pixels = position.pixels;
    double? target;
    if (left < pixels) {
      target = left.clamp(0.0, position.maxScrollExtent);
    } else if (right > pixels + viewport) {
      target = (right - viewport).clamp(0.0, position.maxScrollExtent);
    }
    if (target == null || (target - pixels).abs() < 1) {
      _revealPasses = 0;
      return;
    }
    if (_revealPasses >= 6) {
      _revealPasses = 0;
      return;
    }
    _revealPasses++;
    final policy = PircMotionPolicy.of(context);
    if (policy.moves) {
      _revealAnimating = true;
      _scroll
          .animateTo(
            target,
            duration: PircMotion.standard,
            curve: PircMotion.ease,
          )
          .whenComplete(() {
            if (epoch != _revealEpoch) return;
            _revealAnimating = false;
            if (!_manualScroll) _continueReveal(epoch);
          });
    } else {
      _programmaticJump = true;
      try {
        _scroll.jumpTo(target);
      } finally {
        _programmaticJump = false;
      }
      if (epoch == _revealEpoch && !_manualScroll) _continueReveal(epoch);
    }
  }

  /// A lazily built horizontal list estimates its extent from the children
  /// already laid out. After a scroll reveals more items, check the selected
  /// chip once more so it ends up fully in view.
  void _continueReveal(int epoch) {
    if (!mounted || epoch != _revealEpoch || _manualScroll) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.revealSelected || !_scroll.hasClients) return;
      if (epoch != _revealEpoch || _manualScroll) return;
      _reveal(epoch);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  String _layoutSignature(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return [
      Directionality.maybeOf(context)?.name ?? '',
      scaler.scale(PircType.bodySmall.size),
      scaler.scale(PircType.captionSmall.size),
      for (final item in widget.items)
        '${item.label}\u0000${item.count ?? 0}\u0000${item.leading != null}',
    ].join('\u0001');
  }

  String _labelSignature(BuildContext context, FilterChipItem<T> item) {
    final scaler = MediaQuery.textScalerOf(context);
    return '${item.label}|${item.count ?? 0}|'
        '${Directionality.of(context).name}|'
        '${scaler.scale(PircType.bodySmall.size)}';
  }

  /// Locks a chip's label width to its first laid-out selection state so
  /// selecting it later does not change the row's geometry. A change of text,
  /// count, direction or scale measures it again.
  double _labelWidth(
    BuildContext context,
    FilterChipItem<T> item, {
    required bool selected,
  }) {
    final signature = _labelSignature(context, item);
    final cached = _labelWidths[item.value];
    if (cached != null && cached.signature == signature) return cached.width;
    final width = _textWidth(
      context,
      item.label,
      _labelStyle(weight: selected ? FontWeight.w500 : FontWeight.w400),
    );
    _labelWidths[item.value] = (signature: signature, width: width);
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final geometry = _layoutSignature(context);
    if (_lastGeometry != null &&
        _lastGeometry != geometry &&
        widget.revealSelected &&
        !_manualScroll) {
      _restartReveal();
    }
    _lastGeometry = geometry;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth ? constraints.maxWidth : null;
        if (width != null &&
            _lastWidth != null &&
            (width - _lastWidth!).abs() > 0.5) {
          if (widget.revealSelected && !_manualScroll) _restartReveal();
        }
        if (width != null) _lastWidth = width;
        return SizedBox(
          height: widget.height,
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScrollNotification,
            // A strip wider than its place is dragged with a mouse too.
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
              child: ListView.separated(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                // The vertical padding belongs to the chips, so that a chip
                // can be touched there too.
                padding: EdgeInsets.only(
                  left: widget.padding.left,
                  right: widget.padding.right,
                ),
                itemCount: widget.items.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (context, index) {
                  final item = widget.items[index];
                  final on = item.value == widget.selected;
                  final labelWidth = _labelWidth(context, item, selected: on);
                  return GestureDetector(
                    key: ValueKey<Object?>(item.value),
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: () => widget.onSelected(item.value),
                    child: Padding(
                      padding: EdgeInsets.only(
                        top: widget.padding.top,
                        bottom: widget.padding.bottom,
                      ),
                      child: Center(
                        child: _AnimatedFilterChip(
                          item: item,
                          selected: on,
                          colors: colors,
                          labelWidth: labelWidth,
                          chipHeight: widget.chipHeight,
                          onTap: () => widget.onSelected(item.value),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

TextStyle _labelStyle({required FontWeight weight}) => TextStyle(
  fontSize: PircType.bodySmall.size,
  height: 20 / PircType.bodySmall.size,
  fontWeight: weight,
);

TextStyle _countStyle({required Color color}) => TextStyle(
  fontSize: PircType.captionSmall.size,
  height: 20 / PircType.captionSmall.size,
  fontWeight: FontWeight.w600,
  color: color,
);

double _textWidth(BuildContext context, String text, TextStyle style) {
  final effective = DefaultTextStyle.of(context).style.merge(style);
  final painter = TextPainter(
    text: TextSpan(text: text, style: effective),
    textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

double _chipTotalWidth<T>(
  BuildContext context,
  FilterChipItem<T> item,
  double labelWidth,
) {
  final count = (item.count ?? 0) > 0
      ? 6 +
            _textWidth(
              context,
              '${item.count}',
              _countStyle(color: Colors.transparent),
            )
      : 0.0;
  if (item.leading != null) {
    return 4 + 28 + 6 + labelWidth + count + 12;
  }
  return 14 + labelWidth + count + 14;
}

class _AnimatedFilterChip<T> extends StatefulWidget {
  const _AnimatedFilterChip({
    super.key,
    required this.item,
    required this.selected,
    required this.colors,
    required this.labelWidth,
    required this.onTap,
    this.chipHeight,
  });

  final FilterChipItem<T> item;
  final bool selected;
  final PircColorTokens colors;
  final double labelWidth;
  final VoidCallback onTap;
  final double? chipHeight;

  @override
  State<_AnimatedFilterChip<T>> createState() => _AnimatedFilterChipState<T>();
}

class _AnimatedFilterChipState<T> extends State<_AnimatedFilterChip<T>>
    with SingleTickerProviderStateMixin {
  late final AnimationController _selection = AnimationController(
    vsync: this,
    value: widget.selected ? 1 : 0,
    animationBehavior: AnimationBehavior.preserve,
  );
  PircMotionPolicy? _policy;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    if (policy == _policy) return;
    _policy = policy;
    if (policy.isOff) {
      _selection.stop();
      _selection.value = widget.selected ? 1 : 0;
    } else if (!_selection.isAnimating) {
      final target = widget.selected ? 1.0 : 0.0;
      if (_selection.value != target) _animateTo(target);
    }
  }

  @override
  void didUpdateWidget(covariant _AnimatedFilterChip<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected) return;
    final target = widget.selected ? 1.0 : 0.0;
    final policy = _policy;
    if (policy == null || policy.isOff) {
      _selection.stop();
      _selection.value = target;
      return;
    }
    _animateTo(target);
  }

  void _animateTo(double target) {
    final policy = _policy!;
    if (_selection.value == target) return;
    _selection.animateTo(
      target,
      duration: policy.transition(PircMotion.fast),
      curve: policy.transitionCurve(PircMotion.ease),
    );
  }

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final colors = widget.colors;
    final count = item.count ?? 0;
    final height = widget.chipHeight ?? (item.leading == null ? 34.0 : 36.0);
    return AnimatedBuilder(
      animation: _selection,
      builder: (context, _) {
        final t = _selection.value.clamp(0.0, 1.0);
        final background = Color.lerp(
          colors['fill.hover'],
          colors['action.primary'],
          t,
        )!;
        final foreground = Color.lerp(
          colors['text.secondary'],
          colors['action.onPrimary'],
          t,
        )!;
        final countColor = Color.lerp(
          colors['text.warning'],
          colors['action.onPrimary'],
          t,
        )!;
        final weight = widget.selected ? FontWeight.w500 : FontWeight.w400;
        return Semantics(
          selected: widget.selected,
          button: true,
          child: Material(
            key: item.key,
            color: background,
            shape: const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: widget.onTap,
              child: Container(
                height: height,
                padding: item.leading == null
                    ? const EdgeInsets.symmetric(horizontal: 14)
                    : const EdgeInsets.fromLTRB(4, 0, 12, 0),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    ?item.leading,
                    SizedBox(
                      width: widget.labelWidth,
                      height: PircType.bodySmall.lineHeight,
                      child: OverflowBox(
                        alignment: Alignment.centerLeft,
                        maxWidth: double.infinity,
                        maxHeight: double.infinity,
                        child: Text(
                          item.label,
                          maxLines: 1,
                          softWrap: false,
                          style: _labelStyle(
                            weight: weight,
                          ).copyWith(color: foreground),
                        ),
                      ),
                    ),
                    if (count > 0)
                      Text('$count', style: _countStyle(color: countColor)),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The kinds of [StateDot].
enum DotState { running, waiting, done, failed, idle }

/// A 7 px state dot (`state-dot`). Always shown next to text.
class StateDot extends StatelessWidget {
  const StateDot(this.state, {super.key});

  final DotState state;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final color = switch (state) {
      DotState.running => colors['accent.default'],
      DotState.waiting => colors['status.warning'],
      DotState.done => colors['status.success'],
      DotState.failed => colors['status.danger'],
      DotState.idle => colors['text.faint'],
    };
    final hollow = state == DotState.idle;
    return Container(
      width: PircSize.stateDot,
      height: PircSize.stateDot,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: hollow ? null : color,
        border: hollow ? Border.all(color: color, width: 1.5) : null,
      ),
    );
  }
}

/// The compact "Needs you" mark at the end of a row: an outlined alert icon
/// in `text.warning`, with [label] as its tooltip and accessible name.
class NeedsYouIcon extends StatelessWidget {
  const NeedsYouIcon(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Icon(
        LucideIcons.circleAlert,
        size: PircSize.iconInline,
        color: colors['text.warning'],
        semanticLabel: label,
      ),
    );
  }
}
