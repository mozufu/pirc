part of 'adaptive_scaffold.dart';

/// One destination in the bottom bar or the rail. Selection is shown only by
/// the icon and label color (with a heavier label in the bottom bar); the
/// selected icon bounces 1 -> 1.14 -> 1 over [PircMotion.tabIcon] and both
/// colors cross-fade over [PircMotion.standard]. The label keeps its slot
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

/// Visible space between the icon and its label. The icon slot is the icon's
/// own square, so this gap is the optical distance in the bottom bar and rail.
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
      _colorFrom = _colorTo = target;
      _colorAnim.value = 1;
      return;
    }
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
          child: SizedBox(
            width: widget.iconSlotWidth,
            height: widget.iconSlotHeight,
            child: Center(
              child: IconTheme.merge(
                data: IconThemeData(size: PircSize.iconBar, color: color),
                child: PircTabBadge(
                  count: count,
                  iconSize: PircSize.iconBar,
                  badgeSize: _tabBadgeSize,
                  child: Transform.scale(
                    key: ValueKey('tab-icon-bounce-$label'),
                    scale: bounce,
                    alignment: Alignment.center,
                    child: Icon(icon),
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
                              iconSlotHeight: PircSize.iconBar,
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
