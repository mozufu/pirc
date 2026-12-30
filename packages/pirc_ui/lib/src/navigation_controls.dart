part of 'adaptive_scaffold.dart';

/// Shapes of the tab icons on Lucide's 24-unit grid. The icon font has strokes
/// only, so a selected tab paints one of the bodies under its icon.
abstract final class PircTabGlyph {
  /// A plain briefcase: Lucide's has two straps, which crowd it at this size.
  static Path briefcase() => work()
    ..moveTo(16, 6)
    ..lineTo(16, 4)
    ..arcToPoint(
      const Offset(14, 2),
      radius: const Radius.circular(2),
      clockwise: false,
    )
    ..lineTo(10, 2)
    ..arcToPoint(
      const Offset(8, 4),
      radius: const Radius.circular(2),
      clockwise: false,
    )
    ..lineTo(8, 6);

  /// `message-circle`.
  static Path chat() => Path.combine(
    PathOperation.union,
    Path()..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 10)),
    Path()
      ..addPolygon(const [Offset(3, 15), Offset(2, 22), Offset(9, 21)], true),
  );

  /// `briefcase`, without its handle.
  static Path work() =>
      Path()..addRRect(RRect.fromLTRBR(2, 6, 22, 20, const Radius.circular(2)));

  /// `clock`.
  static Path activity() =>
      Path()
        ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 10));

  /// `calendar`.
  static Path calendar() =>
      Path()..addRRect(RRect.fromLTRBR(3, 3, 21, 21, const Radius.circular(2)));
}

/// How strongly a selected icon's body is tinted with the icon's own color.
const double _tabFillOpacity = 0.16;

class _TabGlyphPainter extends CustomPainter {
  const _TabGlyphPainter({
    required this.outline,
    required this.fill,
    required this.color,
    required this.fillOpacity,
  });

  final Path Function()? outline;
  final Path Function()? fill;
  final Color color;
  final double fillOpacity;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    if (fill case final fill? when fillOpacity > 0) {
      canvas.drawPath(fill(), Paint()..color = _faded(color, fillOpacity));
    }
    if (outline case final outline?) {
      canvas.drawPath(
        outline(),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  bool shouldRepaint(_TabGlyphPainter old) =>
      old.outline != outline ||
      old.fill != fill ||
      old.color != color ||
      old.fillOpacity != fillOpacity;
}

/// One destination in the bottom bar or the rail. The selected one has a soft
/// accent pill behind its icon, a tinted icon and the accent color on icon and
/// label (with a heavier label in the bottom bar). The selected icon bounces
/// 1 -> 1.14 -> 1 over [PircMotion.tabIcon]; the colors and the pill
/// cross-fade over [PircMotion.standard]. The label keeps its slot
/// centered whichever badge count or text scale is shown.
class _NavigationTabItem extends StatefulWidget {
  const _NavigationTabItem({
    required this.destination,
    required this.selected,
    required this.onTap,
    required this.iconSlotWidth,
    required this.iconSlotHeight,
    required this.bottomBar,
  });

  final PircDestination destination;
  final bool selected;
  final VoidCallback onTap;
  final double iconSlotWidth;
  final double iconSlotHeight;
  final bool bottomBar;

  @override
  State<_NavigationTabItem> createState() => _NavigationTabItemState();
}

/// The tab count pill is a little smaller than the 16 px unread pill in rows,
/// so it tucks into the icon's upper trailing corner without covering it.
const double _tabBadgeSize = 14;

/// Visible space between the selected tab's pill and its label.
const double _tabIconLabelGap = 3;

class _NavigationTabItemState extends State<_NavigationTabItem>
    with TickerProviderStateMixin {
  final _iconKey = GlobalKey(debugLabel: 'tab icon ink');

  late final AnimationController _colorAnim = AnimationController(
    vsync: this,
    duration: PircMotion.standard,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final AnimationController _bounceAnim = AnimationController(
    vsync: this,
    duration: PircMotion.tabIcon,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  );

  late Color _colorFrom;
  late Color _colorTo;
  late double _pillFrom;
  late double _pillTo;
  Curve _colorCurve = PircMotion.ease;
  late PircMotionPolicy _policy;
  late PircColorTokens _colors;
  bool _initialized = false;

  Color _targetColor(bool selected, PircColorTokens colors) =>
      selected ? colors['accent.onSoft'] : colors['text.muted'];

  Color get _currentColor =>
      Color.lerp(
        _colorFrom,
        _colorTo,
        _colorCurve.transform(_colorAnim.value),
      ) ??
      _colorTo;

  /// How far the pill and the tint are shown: 0 while not selected, 1 once
  /// selected.
  double get _currentPill =>
      _pillFrom +
      (_pillTo - _pillFrom) * _colorCurve.transform(_colorAnim.value);

  double _bounceScale(double t) {
    if (t <= 0) return 1;
    if (t >= 1) return 1;
    if (t <= 0.45) {
      return 1 + 0.14 * PircMotion.springCurve.transform(t / 0.45);
    }
    final settle = PircMotion.springCurve.transform((t - 0.45) / 0.55);
    return 1.14 + (1 - 1.14) * settle;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    final colors = PircColorTokens.of(context);
    final target = _targetColor(widget.selected, colors);
    // Every change here resolves at once, or leaves a running change alone.
    if (!_initialized) _pillFrom = _pillTo = widget.selected ? 1 : 0;
    if (!_initialized) {
      _initialized = true;
      _policy = policy;
      _colors = colors;
      _colorFrom = _colorTo = target;
      _colorAnim.value = 1;
      _bounceAnim.value = 1;
      return;
    }
    final policyChanged = policy != _policy;
    _policy = policy;
    _colors = colors;
    if (policyChanged) {
      // A preference change resolves to the latest state with no replay.
      if (_colorAnim.isAnimating || _bounceAnim.isAnimating) {
        _colorAnim.stop();
        _bounceAnim.stop();
        _colorFrom = _colorTo = target;
        _colorAnim.value = 1;
        _bounceAnim.value = 1;
      } else {
        _colorFrom = _colorTo = target;
        _colorAnim.value = 1;
      }
    } else if (target != _colorTo) {
      // Theme brightness/color change: keep colors in step without replay.
      _colorAnim.stop();
      _colorFrom = _colorTo = target;
      _colorAnim.value = 1;
    }
  }

  @override
  void didUpdateWidget(_NavigationTabItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected) return;
    final target = _targetColor(widget.selected, _colors);
    _animateColor(target);
    if (!oldWidget.selected && widget.selected) {
      if (_policy.moves) {
        _bounceAnim.duration = PircMotion.tabIcon;
        _bounceAnim.forward(from: 0);
      } else {
        _bounceAnim.stop();
        _bounceAnim.value = 1;
      }
    } else {
      _bounceAnim.stop();
      _bounceAnim.value = 1;
    }
  }

  void _animateColor(Color target) {
    final current = _currentColor;
    final duration = _policy.transition(PircMotion.standard);
    final curve = _policy.transitionCurve(PircMotion.ease);
    if (duration == Duration.zero || current == target) {
      _colorAnim.stop();
      _pillFrom = _pillTo = widget.selected ? 1 : 0;
      _colorFrom = _colorTo = target;
      _colorAnim.value = 1;
      return;
    }
    _pillFrom = _currentPill;
    _pillTo = widget.selected ? 1 : 0;
    _colorFrom = current;
    _colorTo = target;
    _colorCurve = curve;
    _colorAnim.duration = duration;
    _colorAnim.forward(from: 0);
  }

  @override
  void dispose() {
    _colorAnim.dispose();
    _bounceAnim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final theme = Theme.of(context);
    final destination = widget.destination;
    final count = destination.badge ?? 0;
    final label = destination.label;

    return AnimatedBuilder(
      animation: Listenable.merge([_colorAnim, _bounceAnim]),
      builder: (context, _) {
        final color = _currentColor;
        final selected = widget.selected;
        final icon = selected
            ? destination.selectedIcon ?? destination.icon
            : destination.icon;
        final pill = _currentPill;
        final bounce = _policy.moves ? _bounceScale(_bounceAnim.value) : 1.0;
        final labelStyle = widget.bottomBar
            ? theme.navigationBarTheme.labelTextStyle
                  ?.resolve(
                    selected
                        ? const {WidgetState.selected}
                        : const <WidgetState>{},
                  )
                  ?.copyWith(color: color)
            : theme.textTheme.labelSmall?.copyWith(color: color);
        final iconSlot = KeyedSubtree(
          key: _iconKey,
          child: Container(
            key: ValueKey('tab-pill-$label'),
            width: widget.iconSlotWidth,
            height: widget.iconSlotHeight,
            decoration: BoxDecoration(
              color: _faded(colors['accent.soft'], pill),
              borderRadius: BorderRadius.circular(PircRadius.tabIndicator),
            ),
            child: Center(
              child: IconTheme.merge(
                data: IconThemeData(size: PircSize.iconBar, color: color),
                child: PircTabBadge(
                  count: count,
                  iconSize: PircSize.iconBar,
                  badgeSize: _tabBadgeSize,
                  ringColor: Color.alphaBlend(
                    _faded(colors['accent.soft'], pill),
                    widget.bottomBar
                        ? colors['surface.page']
                        : colors['surface.sidebar'],
                  ),
                  child: Transform.scale(
                    key: ValueKey('tab-icon-bounce-$label'),
                    scale: bounce,
                    alignment: Alignment.center,
                    child: CustomPaint(
                      painter: _TabGlyphPainter(
                        outline: destination.outline,
                        fill: destination.selectedFill,
                        color: color,
                        fillOpacity: pill * _tabFillOpacity,
                      ),
                      // The glyph keeps its place where strokes are drawn
                      // instead.
                      child: Icon(
                        icon,
                        color: destination.outline == null
                            ? null
                            : Colors.transparent,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final body = Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            iconSlot,
            const SizedBox(height: _tabIconLabelGap),
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: _maxTabLabelScale,
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: labelStyle,
              ),
            ),
          ],
        );
        if (widget.bottomBar) {
          return Tooltip(
            message: label,
            excludeFromSemantics: true,
            verticalOffset: 42,
            preferBelow: false,
            child: Semantics(
              button: true,
              child: _TabIconInkResponse(
                iconKey: _iconKey,
                onTap: widget.onTap,
                overlayColor: pircButtonOverlay(colors),
                customBorder: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(PircRadius.tabIndicator),
                ),
                splashFactory: NoSplash.splashFactory,
                child: SizedBox.expand(child: body),
              ),
            ),
          );
        }
        return InkWell(
          onTap: widget.onTap,
          overlayColor: pircButtonOverlay(colors),
          splashFactory: NoSplash.splashFactory,
          child: SizedBox(width: double.infinity, height: 64, child: body),
        );
      },
    );
  }
}

Color _faded(Color color, double opacity) =>
    color.withValues(alpha: color.a * opacity);

/// Press feedback limited to the icon block, matching the bottom tab design.
class _TabIconInkResponse extends InkResponse {
  const _TabIconInkResponse({
    required this.iconKey,
    super.onTap,
    super.overlayColor,
    super.customBorder,
    super.splashFactory,
    super.child,
  }) : super(containedInkWell: true, highlightColor: Colors.transparent);

  final GlobalKey iconKey;

  @override
  RectCallback? getRectCallback(RenderBox referenceBox) {
    return () {
      final box = iconKey.currentContext!.findRenderObject()! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      return referenceBox.globalToLocal(rect.topLeft) & box.size;
    };
  }
}

/// The tab rail: a fixed-width column of icon-and-label buttons.
class _Rail extends StatelessWidget {
  const _Rail({
    required this.width,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    this.trailing,
  });

  final double width;
  final List<PircDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Material(
      color: colors['surface.sidebar'],
      child: SizedBox(
        width: width,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Semantics(
                  role: SemanticsRole.tabBar,
                  explicitChildNodes: true,
                  container: true,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: PircSpacing.stackSm),
                      for (final (index, destination) in destinations.indexed)
                        MergeSemantics(
                          child: Semantics(
                            role: SemanticsRole.tab,
                            selected: index == selectedIndex,
                            button: true,
                            child: _NavigationTabItem(
                              destination: destination,
                              selected: index == selectedIndex,
                              onTap: () => onSelected(index),
                              iconSlotWidth: 48,
                              iconSlotHeight: PircSize.tabIndicatorHeight,
                              bottomBar: false,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}
