part of 'time_picker.dart';

@immutable
class _DialGeometry {
  const _DialGeometry(this.theta, this.ring);

  /// Clockwise angle from the top, in radians.
  final double theta;

  /// 1 on the outer ring, 0 on the inner 24-hour ring.
  final double ring;

  static _DialGeometry lerp(_DialGeometry a, _DialGeometry b, double t) =>
      _DialGeometry(
        a.theta + (b.theta - a.theta) * t,
        a.ring + (b.ring - a.ring) * t,
      );
}

class _DialGeometryTween extends Tween<_DialGeometry> {
  _DialGeometryTween({super.begin, super.end});

  @override
  _DialGeometry lerp(double t) =>
      _DialGeometry.lerp(begin ?? end!, end ?? begin!, t);
}

class _DialLabel {
  const _DialLabel({
    required this.value,
    required this.text,
    required this.fraction,
    required this.inner,
  });

  final int value;
  final String text;
  final double fraction;
  final bool inner;
}

/// Single source of dial geometry for hit testing, selection positioning and
/// painting.
@immutable
class _DialMetrics {
  const _DialMetrics(this.dimension);

  static const double nominalDimension = 240;
  static const double _discRadius = 116;
  static const double _outerRadius = 94;
  static const double _innerRadius = 66;
  static const double _selectedRadius = 18;
  static const double _handWidth = 2;
  static const double _centerRadius = 3.5;
  static const double _focusWidth = 2;

  final double dimension;

  double get scale => dimension / nominalDimension;
  Offset get center => Offset(dimension / 2, dimension / 2);
  double get discRadius => _discRadius * scale;
  double get outerRadius => _outerRadius * scale;
  double get innerRadius => _innerRadius * scale;
  double get ringThreshold => (outerRadius + innerRadius) / 2;
  double get selectedNodeRadius => _selectedRadius * scale;
  double get handWidth => _handWidth * scale;
  double get centerRadius => (_centerRadius * scale).clamp(2.0, 5.0);
  double get focusWidth => _focusWidth * scale;

  double radiusForRing(double ring) =>
      innerRadius + (outerRadius - innerRadius) * ring;

  Offset pointAt(double theta, double radius) =>
      center + Offset(math.sin(theta), -math.cos(theta)) * radius;

  Offset pointForFraction(double fraction, {required bool inner}) =>
      pointAt(fraction * 2 * math.pi, inner ? innerRadius : outerRadius);
}

class _PircDial extends StatefulWidget {
  const _PircDial({
    super.key,
    required this.dimension,
    required this.selectedTime,
    required this.selectingHour,
    required this.use24,
    required this.localizations,
    required this.focusNode,
    required this.semanticLabel,
    required this.semanticValue,
    required this.increasedValue,
    required this.decreasedValue,
    required this.onIncrease,
    required this.onDecrease,
    required this.onChanged,
    required this.onHourSelected,
    required this.textStyle,
  });

  final double dimension;
  final TimeOfDay selectedTime;
  final bool selectingHour;
  final bool use24;
  final MaterialLocalizations localizations;
  final FocusNode focusNode;
  final String semanticLabel;
  final String semanticValue;
  final String increasedValue;
  final String decreasedValue;
  final VoidCallback onIncrease;
  final VoidCallback onDecrease;
  final ValueChanged<TimeOfDay> onChanged;
  final VoidCallback onHourSelected;
  final TextStyle textStyle;

  @override
  State<_PircDial> createState() => _PircDialState();
}

class _PircDialState extends State<_PircDial> {
  bool _dragging = false;
  bool _focused = false;

  _DialGeometry _geometryFor(TimeOfDay time) {
    if (widget.selectingHour) {
      if (widget.use24) {
        final fraction = (time.hour % 12) / 12;
        return _DialGeometry(fraction * 2 * math.pi, time.hour >= 12 ? 0 : 1);
      }
      final hourOfPeriod = time.hourOfPeriod;
      final fraction = (hourOfPeriod % 12) / 12;
      return _DialGeometry(fraction * 2 * math.pi, 1);
    }
    final fraction = time.minute / TimeOfDay.minutesPerHour;
    return _DialGeometry(fraction * 2 * math.pi, 1);
  }

  TimeOfDay _timeForPosition(Offset position, {required bool roundMinutes}) {
    final metrics = _DialMetrics(widget.dimension);
    final offset = position - metrics.center;
    final distance = offset.distance;
    final angle = math.atan2(offset.dx, -offset.dy);
    final fraction = ((angle / (2 * math.pi)) % 1 + 1) % 1;
    if (widget.selectingHour) {
      if (widget.use24) {
        final hour12 = (fraction * 12).round() % 12;
        final inner = distance < metrics.ringThreshold;
        return widget.selectedTime.replacing(
          hour: inner ? hour12 + 12 : hour12,
        );
      }
      final hour12 = (fraction * 12).round() % 12;
      final hourOfPeriod = hour12 == 0 ? 12 : hour12;
      final isPm = widget.selectedTime.period == DayPeriod.pm;
      final hour = hourOfPeriod == 12
          ? (isPm ? 12 : 0)
          : hourOfPeriod + (isPm ? TimeOfDay.hoursPerPeriod : 0);
      return widget.selectedTime.replacing(hour: hour);
    }
    var minute = (fraction * 60).round() % 60;
    if (roundMinutes) minute = ((minute + 2) ~/ 5) * 5 % 60;
    return widget.selectedTime.replacing(minute: minute);
  }

  void _notifyFromPosition(Offset position, {required bool roundMinutes}) {
    final next = _timeForPosition(position, roundMinutes: roundMinutes);
    if (next != widget.selectedTime) widget.onChanged(next);
  }

  void _handleTapUp(TapUpDetails details) {
    _notifyFromPosition(details.localPosition, roundMinutes: true);
    if (widget.selectingHour) widget.onHourSelected();
  }

  void _handlePanStart(DragStartDetails details) {
    setState(() => _dragging = true);
    _notifyFromPosition(details.localPosition, roundMinutes: false);
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    _notifyFromPosition(details.localPosition, roundMinutes: false);
  }

  void _handlePanEnd(DragEndDetails details) {
    setState(() => _dragging = false);
    if (widget.selectingHour) widget.onHourSelected();
  }

  void _handlePanCancel() {
    if (!_dragging) return;
    setState(() => _dragging = false);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowUp) {
      widget.onIncrease();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowDown) {
      widget.onDecrease();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  List<_DialLabel> _labels() {
    final l10n = widget.localizations;
    final labels = <_DialLabel>[];
    if (widget.selectingHour && widget.use24) {
      for (var hour = 0; hour < 24; hour++) {
        labels.add(
          _DialLabel(
            value: hour,
            text: l10n.formatHour(
              TimeOfDay(hour: hour, minute: 0),
              alwaysUse24HourFormat: true,
            ),
            fraction: (hour % 12) / 12,
            inner: hour >= 12,
          ),
        );
      }
    } else if (widget.selectingHour) {
      for (var hour = 1; hour <= 12; hour++) {
        final sample = TimeOfDay(hour: hour == 12 ? 12 : hour, minute: 0);
        labels.add(
          _DialLabel(
            value: hour == 12 ? 12 : sample.hourOfPeriod,
            text: l10n.formatHour(sample, alwaysUse24HourFormat: false),
            fraction: (hour % 12) / 12,
            inner: false,
          ),
        );
      }
    } else {
      for (var i = 0; i < 12; i++) {
        final minute = i * 5;
        labels.add(
          _DialLabel(
            value: minute,
            text: l10n.formatMinute(TimeOfDay(hour: 0, minute: minute)),
            fraction: i / 12,
            inner: false,
          ),
        );
      }
    }
    return labels;
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    final target = _geometryFor(widget.selectedTime);
    final selectedValue = widget.selectingHour
        ? (widget.use24
              ? widget.selectedTime.hour
              : widget.selectedTime.hourOfPeriod)
        : widget.selectedTime.minute;
    final selectedInner =
        widget.selectingHour && widget.use24 && widget.selectedTime.hour >= 12;
    final labels = _labels();
    final duration = _dragging ? Duration.zero : policy.snap(PircMotion.fast);
    final curve = policy.snapCurve(PircMotion.ease);
    final content = TweenAnimationBuilder<_DialGeometry>(
      tween: _DialGeometryTween(begin: target, end: target),
      duration: duration,
      curve: curve,
      builder: (context, geometry, _) => CustomPaint(
        size: Size.square(widget.dimension),
        painter: _PircDialPainter(
          labels: labels,
          selectedValue: selectedValue,
          selectedInner: selectedInner,
          geometry: geometry,
          discColor: colors['surface.subtle'],
          handColor: colors['accent.default'],
          selectedTextColor: colors['accent.on'],
          unselectedTextColor: colors['text.secondary'],
          focusColor: colors['accent.default'],
          focused: _focused,
          metrics: _DialMetrics(widget.dimension),
          textStyle: widget.textStyle,
          textScaler: MediaQuery.textScalerOf(
            context,
          ).clamp(maxScaleFactor: 1.2),
        ),
      ),
    );

    return Semantics(
      container: true,
      slider: true,
      focusable: true,
      focused: _focused,
      label: widget.semanticLabel,
      value: widget.semanticValue,
      increasedValue: widget.increasedValue,
      decreasedValue: widget.decreasedValue,
      onIncrease: widget.onIncrease,
      onDecrease: widget.onDecrease,
      child: Focus(
        focusNode: widget.focusNode,
        onFocusChange: (value) {
          if (mounted) setState(() => _focused = value);
        },
        onKeyEvent: _handleKeyEvent,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapUp: _handleTapUp,
          onPanStart: _handlePanStart,
          onPanUpdate: _handlePanUpdate,
          onPanEnd: _handlePanEnd,
          onPanCancel: _handlePanCancel,
          child: SizedBox.square(dimension: widget.dimension, child: content),
        ),
      ),
    );
  }
}

class _PircDialPainter extends CustomPainter {
  const _PircDialPainter({
    required this.labels,
    required this.selectedValue,
    required this.selectedInner,
    required this.geometry,
    required this.discColor,
    required this.handColor,
    required this.selectedTextColor,
    required this.unselectedTextColor,
    required this.focusColor,
    required this.focused,
    required this.metrics,
    required this.textStyle,
    required this.textScaler,
  });

  final List<_DialLabel> labels;
  final int selectedValue;
  final bool selectedInner;
  final _DialGeometry geometry;
  final Color discColor;
  final Color handColor;
  final Color selectedTextColor;
  final Color unselectedTextColor;
  final Color focusColor;
  final bool focused;
  final _DialMetrics metrics;
  final TextStyle textStyle;
  final TextScaler textScaler;

  @override
  void paint(Canvas canvas, Size size) {
    final center = metrics.center;
    canvas.drawCircle(center, metrics.discRadius, Paint()..color = discColor);
    if (focused) {
      canvas.drawCircle(
        center,
        metrics.discRadius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = metrics.focusWidth
          ..color = focusColor,
      );
    }

    final selectedPoint = metrics.pointAt(
      geometry.theta,
      metrics.radiusForRing(geometry.ring),
    );
    canvas.drawLine(
      center,
      selectedPoint,
      Paint()
        ..color = handColor
        ..strokeWidth = metrics.handWidth
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(center, metrics.centerRadius, Paint()..color = handColor);
    canvas.drawCircle(
      selectedPoint,
      metrics.selectedNodeRadius,
      Paint()..color = handColor,
    );

    for (final label in labels) {
      final isSelected =
          label.value == selectedValue && label.inner == selectedInner;
      final point = metrics.pointForFraction(
        label.fraction,
        inner: label.inner,
      );
      final style = textStyle.copyWith(
        color: isSelected ? selectedTextColor : unselectedTextColor,
        fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
      );
      final painter = TextPainter(
        text: TextSpan(text: label.text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      painter.paint(
        canvas,
        point - Offset(painter.width / 2, painter.height / 2),
      );
      painter.dispose();
    }
  }

  @override
  bool shouldRepaint(_PircDialPainter oldDelegate) => true;
}
