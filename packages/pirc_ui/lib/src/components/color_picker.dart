import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../free_color.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'buttons.dart';
import 'pirc_sheet.dart';
import 'selectable.dart';

/// The words of [showPircColorPicker], in the app's language.
@immutable
class PircColorPickerLabels {
  const PircColorPickerLabels({
    required this.title,
    required this.area,
    required this.areaValue,
    required this.hue,
    required this.code,
    required this.codeError,
    required this.cancel,
    required this.done,
  });

  final String title;

  /// The field of saturation (across) and brightness (up and down).
  final String area;

  /// What a screen reader says of it: both, 0 to 100.
  final String Function(int saturation, int brightness) areaValue;
  final String hue;
  final String code;
  final String codeError;
  final String cancel;
  final String done;
}

/// The multicoloured field after the given colours.
const Gradient pircAnyColorGradient = SweepGradient(
  colors: [
    Color(0xFFE5675F),
    Color(0xFFE3C14D),
    Color(0xFF63BE77),
    Color(0xFF4FB9C9),
    Color(0xFF5D7FDB),
    Color(0xFFB466CF),
    Color(0xFFE5675F),
  ],
);

/// Lets the user pick any colour, or type or paste its code (P100): a field of
/// saturation and brightness, a hue bar and the code, with [preview] drawn in
/// the colour. Null when it is left without Done.
Future<Color?> showPircColorPicker(
  BuildContext context, {
  required Color initial,
  required PircColorPickerLabels labels,
  required Widget Function(BuildContext context, Color color) preview,
}) => showPircSheet<Color>(
  context,
  title: labels.title,
  semanticLabel: labels.title,
  builder: (context) =>
      PircColorPicker(initial: initial, labels: labels, preview: preview),
);

/// The contents of [showPircColorPicker]; Done and Cancel pop the route.
class PircColorPicker extends StatefulWidget {
  const PircColorPicker({
    super.key,
    required this.initial,
    required this.labels,
    required this.preview,
  });

  final Color initial;
  final PircColorPickerLabels labels;
  final Widget Function(BuildContext context, Color color) preview;

  @override
  State<PircColorPicker> createState() => _PircColorPickerState();
}

class _PircColorPickerState extends State<PircColorPicker> {
  /// Kept as hue, saturation and brightness: a grey has no hue of its own, and
  /// the bar must not jump when the field passes one.
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final _code = TextEditingController(text: pircColorCode(widget.initial));

  /// The code as typed is not a colour.
  bool _wrong = false;

  Color get _color => _hsv.toColor();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _set(HSVColor hsv) => setState(() {
    _hsv = hsv;
    _wrong = false;
    _code.text = pircColorCode(_color);
  });

  void _typed(String text) => setState(() {
    final color = parsePircColor(text);
    _wrong = color == null;
    if (color == null) return;
    final next = HSVColor.fromColor(color);
    _hsv = next.saturation == 0 ? next.withHue(_hsv.hue) : next;
  });

  void _done() {
    if (_wrong) return;
    // The code, when one was typed: the field's own numbers may round.
    Navigator.of(context).pop(parsePircColor(_code.text) ?? _color);
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final labels = widget.labels;
    final color = parsePircColor(_code.text) ?? _color;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.gutterPhone,
        0,
        PircSpacing.gutterPhone,
        PircSpacing.stackLg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ColorArea(
            key: const ValueKey('color-area'),
            hsv: _hsv,
            label: labels.area,
            valueOf: labels.areaValue,
            onChanged: _set,
          ),
          const SizedBox(height: PircSpacing.stackSm),
          Semantics(
            label: labels.hue,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 14,
                trackShape: const _HueTrackShape(),
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: PircSize.sliderThumbRadius,
                  elevation: 2,
                  pressedElevation: 4,
                ),
                thumbColor: HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor(),
                showValueIndicator: ShowValueIndicator.never,
              ),
              child: Slider(
                key: const ValueKey('color-hue'),
                value: _hsv.hue.clamp(0, 359),
                max: 359,
                semanticFormatterCallback: (value) => '${value.round()}°',
                onChanged: (hue) => _set(_hsv.withHue(hue)),
              ),
            ),
          ),
          const SizedBox(height: PircSpacing.stackSm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: PircSpacing.stackLg,
            children: [
              ExcludeSemantics(child: widget.preview(context, color)),
              Expanded(
                child: TextField(
                  key: const ValueKey('color-code'),
                  controller: _code,
                  contextMenuBuilder: pircTextMenu,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  onChanged: _typed,
                  onSubmitted: (_) => _done(),
                  decoration: InputDecoration(
                    labelText: labels.code,
                    errorText: _wrong ? labels.codeError : null,
                    errorMaxLines: 3,
                  ),
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: colors['text.primary'],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: PircSpacing.stackLg),
          Row(
            spacing: PircSpacing.stackSm,
            children: [
              Expanded(
                child: FilledButton(
                  key: const ValueKey('color-cancel'),
                  style: plainButtonStyle(context),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(labels.cancel),
                ),
              ),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('color-done'),
                  style: inkButtonStyle(context),
                  onPressed: _wrong ? null : _done,
                  child: Text(labels.done),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Saturation from left to right and brightness from the bottom up, for one
/// hue. A finger, a pointer or the arrow keys move it.
class _ColorArea extends StatefulWidget {
  const _ColorArea({
    super.key,
    required this.hsv,
    required this.label,
    required this.valueOf,
    required this.onChanged,
  });

  final HSVColor hsv;
  final String label;
  final String Function(int saturation, int brightness) valueOf;
  final ValueChanged<HSVColor> onChanged;

  @override
  State<_ColorArea> createState() => _ColorAreaState();
}

class _ColorAreaState extends State<_ColorArea> {
  static const double _height = 200;
  static const double _step = 0.02;

  bool _focused = false;

  void _at(Offset position, Size size) => widget.onChanged(
    widget.hsv
        .withSaturation((position.dx / size.width).clamp(0.0, 1.0))
        .withValue((1 - position.dy / size.height).clamp(0.0, 1.0)),
  );

  HSVColor _moved(double saturation, double value) => widget.hsv
      .withSaturation((widget.hsv.saturation + saturation).clamp(0.0, 1.0))
      .withValue((widget.hsv.value + value).clamp(0.0, 1.0));

  void _move(double saturation, double value) =>
      widget.onChanged(_moved(saturation, value));

  String _said(HSVColor hsv) =>
      widget.valueOf((hsv.saturation * 100).round(), (hsv.value * 100).round());

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final (double, double)? by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => (-_step, 0),
      LogicalKeyboardKey.arrowRight => (_step, 0),
      LogicalKeyboardKey.arrowUp => (0, _step),
      LogicalKeyboardKey.arrowDown => (0, -_step),
      _ => null,
    };
    if (by == null) return KeyEventResult.ignored;
    _move(by.$1, by.$2);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Semantics(
      label: widget.label,
      value: _said(widget.hsv),
      increasedValue: _said(_moved(0, 0.1)),
      decreasedValue: _said(_moved(0, -0.1)),
      slider: true,
      onIncrease: () => _move(0, 0.1),
      onDecrease: () => _move(0, -0.1),
      child: Focus(
        onKeyEvent: _key,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, _height);
            return RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: {
                _DragAtOnce: GestureRecognizerFactoryWithHandlers<_DragAtOnce>(
                  _DragAtOnce.new,
                  (drag) => drag
                    ..onDown = ((details) => _at(details.localPosition, size))
                    ..onUpdate = (details) => _at(details.localPosition, size),
                ),
              },
              child: CustomPaint(
                size: size,
                painter: _ColorAreaPainter(
                  hsv: widget.hsv,
                  line: colors['line.default'],
                  focus: _focused ? colors['accent.default'] : null,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Takes the pointer as it goes down, before the sheet around the field can
/// scroll or be dragged away with it.
class _DragAtOnce extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _ColorAreaPainter extends CustomPainter {
  const _ColorAreaPainter({
    required this.hsv,
    required this.line,
    required this.focus,
  });

  final HSVColor hsv;
  final Color line;
  final Color? focus;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(
      bounds,
      const Radius.circular(PircRadius.md),
    );
    canvas
      ..save()
      ..clipRRect(shape)
      ..drawRect(
        bounds,
        Paint()
          ..shader = LinearGradient(
            colors: [
              const Color(0xFFFFFFFF),
              HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor(),
            ],
          ).createShader(bounds),
      )
      ..drawRect(
        bounds,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x00000000), Color(0xFF000000)],
          ).createShader(bounds),
      )
      ..restore()
      ..drawRRect(
        shape.deflate(focus == null ? 0.5 : 1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = focus == null
              ? PircSize.strokeBorder
              : PircSize.strokeFocus
          ..color = focus ?? line,
      );

    // The mark stays whole at the edges.
    const radius = PircSize.sliderThumbRadius;
    final at = Offset(
      (hsv.saturation * size.width).clamp(radius, size.width - radius),
      ((1 - hsv.value) * size.height).clamp(radius, size.height - radius),
    );
    canvas
      ..drawCircle(at, radius, Paint()..color = const Color(0x33000000))
      ..drawCircle(at, radius - 1, Paint()..color = const Color(0xFFFFFFFF))
      ..drawCircle(at, radius - 4, Paint()..color = hsv.toColor());
  }

  @override
  bool shouldRepaint(_ColorAreaPainter old) =>
      old.hsv != hsv || old.line != line || old.focus != focus;
}

/// The hue bar: every hue from one end to the other.
class _HueTrackShape extends SliderTrackShape with BaseSliderTrackShape {
  const _HueTrackShape();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final hues = [
      for (var hue = 0; hue <= 360; hue += 60)
        HSVColor.fromAHSV(1, hue % 360, 1, 1).toColor(),
    ];
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.inflate(PircSize.strokeBorder),
        Radius.circular(rect.height),
      ),
      Paint()
        ..shader = LinearGradient(
          colors: textDirection == TextDirection.rtl
              ? hues.reversed.toList()
              : hues,
        ).createShader(rect),
    );
  }
}
