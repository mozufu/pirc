part of 'pot_image_editor.dart';

class _UiImageProvider extends ImageProvider<_UiImageProvider> {
  _UiImageProvider(this.image) : _id = ++_nextId;

  static int _nextId = 0;

  final ui.Image image;
  final int _id;

  @override
  Future<_UiImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_UiImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _UiImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(
      SynchronousFuture<ImageInfo>(ImageInfo(image: image.clone(), scale: 1)),
    );
  }

  @override
  bool operator ==(Object other) => identical(this, other);

  @override
  int get hashCode => _id.hashCode;
}

class _PotCropPainter extends CustomPainter {
  const _PotCropPainter({
    required this.image,
    required this.metrics,
    required this.shapeId,
    required this.brightness,
    required this.guideOpacity,
  });

  final ui.Image image;
  final PotCropMetrics metrics;
  final String shapeId;
  final int brightness;
  final double guideOpacity;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.drawRect(bounds, Paint()..color = potCropAreaColor);

    final mask = metrics.maskRect;
    final scale = mask.width / 100;
    final matrix = Matrix4.identity()
      ..translateByDouble(mask.left, mask.top, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
    final maskPath = PotPaths.resolve(shapeId).body.transform(matrix.storage);

    if (metrics.displayWidth > 0 && metrics.displayHeight > 0) {
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        metrics.imageRect,
        Paint()
          ..filterQuality = FilterQuality.high
          ..isAntiAlias = true
          ..colorFilter = potCropBrightnessFilter(brightness),
      );
    }

    final outside = Path.combine(
      PathOperation.difference,
      Path()..addRect(bounds),
      maskPath,
    );
    canvas.drawPath(outside, Paint()..color = potCropOverlayColor);

    if (guideOpacity > 0) {
      canvas.save();
      canvas.clipPath(maskPath);
      final linePaint = Paint()
        ..color = Color.fromRGBO(255, 255, 255, 0.55 * guideOpacity)
        ..strokeWidth = 1
        ..style = PaintingStyle.stroke;
      final x1 = mask.left + mask.width / 3;
      final x2 = mask.left + mask.width * 2 / 3;
      final y1 = mask.top + mask.height / 3;
      final y2 = mask.top + mask.height * 2 / 3;
      canvas.drawLine(Offset(x1, mask.top), Offset(x1, mask.bottom), linePaint);
      canvas.drawLine(Offset(x2, mask.top), Offset(x2, mask.bottom), linePaint);
      canvas.drawLine(Offset(mask.left, y1), Offset(mask.right, y1), linePaint);
      canvas.drawLine(Offset(mask.left, y2), Offset(mask.right, y2), linePaint);
      canvas.restore();
    }

    canvas.drawPath(
      maskPath,
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PotCropPainter oldDelegate) =>
      !identical(oldDelegate.image, image) ||
      oldDelegate.metrics != metrics ||
      oldDelegate.shapeId != shapeId ||
      oldDelegate.brightness != brightness ||
      oldDelegate.guideOpacity != guideOpacity;
}

class _PotCropShapeChip extends StatelessWidget {
  const _PotCropShapeChip({
    super.key,
    required this.shapeId,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String shapeId;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final foreground = selected
        ? colors['action.onPrimary']
        : colors['text.muted'];
    return Semantics(
      label: label,
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(PircRadius.md),
          focusColor: colors['fill.hover'],
          child: SizedBox(
            height: PircSize.touchTargetMin,
            child: Center(
              child: Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected
                      ? colors['action.primary']
                      : colors['surface.subtle'],
                  borderRadius: BorderRadius.circular(PircRadius.md),
                ),
                child: SizedBox.square(
                  dimension: 22,
                  child: CustomPaint(
                    painter: _PotCropShapeGlyphPainter(
                      shapeId: shapeId,
                      color: foreground,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PotCropShapeGlyphPainter extends CustomPainter {
  const _PotCropShapeGlyphPainter({required this.shapeId, required this.color});

  final String shapeId;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    if (side <= 0) return;
    final scale = side / 100;
    final matrix = Matrix4.identity()..scaleByDouble(scale, scale, 1, 1);
    final path = PotPaths.resolve(shapeId).body.transform(matrix.storage);
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _PotCropShapeGlyphPainter oldDelegate) =>
      oldDelegate.shapeId != shapeId || oldDelegate.color != color;
}

class _PotCropTrackShape extends SliderTrackShape with BaseSliderTrackShape {
  const _PotCropTrackShape({required this.centered});

  final bool centered;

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
    if (sliderTheme.trackHeight == null || sliderTheme.trackHeight! <= 0) {
      return;
    }
    final active = ColorTween(
      begin: sliderTheme.disabledActiveTrackColor,
      end: sliderTheme.activeTrackColor,
    ).evaluate(enableAnimation)!;
    final inactive = ColorTween(
      begin: sliderTheme.disabledInactiveTrackColor,
      end: sliderTheme.inactiveTrackColor,
    ).evaluate(enableAnimation)!;
    final trackRect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final radius = Radius.circular(trackRect.height / 2);
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(trackRect, radius),
      Paint()..color = inactive,
    );
    final double start;
    final double end;
    if (centered) {
      final middle = trackRect.left + trackRect.width / 2;
      start = math.min(middle, thumbCenter.dx);
      end = math.max(middle, thumbCenter.dx);
    } else {
      final isLtr = textDirection == TextDirection.ltr;
      start = isLtr ? trackRect.left : thumbCenter.dx;
      end = isLtr ? thumbCenter.dx : trackRect.right;
    }
    if (end > start) {
      context.canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(start, trackRect.top, end, trackRect.bottom),
          radius,
        ),
        Paint()..color = active,
      );
    }
  }
}

class _PotCropPillButton extends StatelessWidget {
  const _PotCropPillButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: colors['surface.subtle'],
        foregroundColor: colors['text.secondary'],
        disabledBackgroundColor: colors['surface.subtle'].withValues(
          alpha: 0.5,
        ),
        disabledForegroundColor: colors['text.faint'],
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: const StadiumBorder(),
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: 14,
          height: 20 / 14,
          fontWeight: FontWeight.w500,
        ),
      ),
      child: Text(label),
    );
  }
}

class _PotCropPreview extends StatelessWidget {
  const _PotCropPreview({
    super.key,
    required this.previewKey,
    required this.caption,
    required this.diameter,
    required this.badge,
    required this.dark,
    required this.shapeId,
    required this.provider,
  });

  final Key previewKey;
  final String caption;
  final double diameter;
  final bool badge;
  final bool dark;
  final String shapeId;
  final ImageProvider? provider;

  @override
  Widget build(BuildContext context) {
    Widget content(BuildContext context) {
      final colors = PircColorTokens.of(context);
      final background = colors['surface.page'];
      return Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: dark ? background : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            PircPotAvatar(
              key: previewKey,
              name: '',
              statusLabel: '',
              color: colors['surface.subtle'],
              diameter: diameter,
              surface: PotSurface.profile,
              shapeId: shapeId,
              seed: 1,
              mode: PotMode.image,
              presentation: PotPresentation(
                badge: badge ? PotBadge.typing : null,
                animate: false,
              ),
              naturalIdle: false,
              background: background,
              image: provider,
              showInitial: false,
              excludeSemantics: true,
            ),
            Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: TextStyle(
                fontSize: 12,
                height: 16 / 12,
                color: colors['text.muted'],
                fontFeatures: [ui.FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
    }

    if (!dark) return content(context);
    final base = Theme.of(context);
    return Theme(
      data: PircTheme.of(
        Brightness.dark,
        fontFamilyFallback:
            base.textTheme.bodyMedium?.fontFamilyFallback ?? const [],
      ),
      child: Builder(builder: content),
    );
  }
}
