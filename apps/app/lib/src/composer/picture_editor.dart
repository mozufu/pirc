import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../chat/pot_image_crop.dart';
import '../leave_guard.dart';
import '../platform/files.dart';
import '../render_bridge.dart';
import '../route_transition.dart';
import 'picture_edit.dart';

/// Opens the picture in [bytes] to crop, turn and draw on it, starting with
/// the steps of [edit]. Null when it was left without a change.
Future<EditedPicture?> editPicture(
  BuildContext context, {
  required Uint8List bytes,
  required String mimeType,
  PictureEdit edit = PictureEdit.none,
  int maxBytes = FilesPlatform.maxFileBytes,
}) {
  // Dark in both themes, as the viewer it opens from.
  final theme = appTheme(
    Brightness.dark,
    fontFamilyFallback:
        Theme.of(context).textTheme.bodyMedium?.fontFamilyFallback ?? const [],
  );
  return pushPircPage<EditedPicture>(
    context,
    'picture-editor',
    Theme(
      data: theme,
      child: _PictureEditor(
        bytes: bytes,
        mimeType: mimeType,
        start: edit,
        maxBytes: maxBytes,
      ),
    ),
    fullscreenDialog: true,
  );
}

enum _Tool { crop, draw }

/// The colours of the lines. They belong to the picture, not to the theme.
const _lineColors = [
  Color(0xFFE5484D),
  Color(0xFFFFC53D),
  Color(0xFF30A46C),
  Color(0xFF0090FF),
  Color(0xFF111113),
  Color(0xFFFFFFFF),
];

/// The widths of the lines on the screen. On the picture a line is finer the
/// closer the picture was while it was drawn.
const _lineWidths = [3.0, 6.0, 12.0];

/// The shapes of the crop, as they stand on the screen.
const _shapes = [
  (label: '1:1', ratio: 1.0),
  (label: '4:3', ratio: 4 / 3),
  (label: '3:4', ratio: 3 / 4),
  (label: '16:9', ratio: 16 / 9),
  (label: '9:16', ratio: 9 / 16),
];

/// The space around the picture, where the corners of the crop can be held.
const _margin = 24.0;
const _handleReach = 28.0;
const _smallestFrame = 48.0;
const _smallestPart = 32.0;
const _maxZoom = 8.0;

class _PictureEditor extends StatefulWidget {
  const _PictureEditor({
    required this.bytes,
    required this.mimeType,
    required this.start,
    required this.maxBytes,
  });

  final Uint8List bytes;
  final String mimeType;
  final PictureEdit start;
  final int maxBytes;

  @override
  State<_PictureEditor> createState() => _PictureEditorState();
}

class _PictureEditorState extends State<_PictureEditor>
    with SingleTickerProviderStateMixin {
  late final _history = PictureHistory(widget.start);
  ui.Image? _image;
  bool _unreadable = false;
  bool _saving = false;
  bool _failed = false;

  _Tool _tool = _Tool.crop;
  Color _color = _lineColors.first;
  double _width = _lineWidths[1];

  /// Where the picture may stand, from the last layout.
  Rect _area = Rect.zero;

  // How near the picture is while drawing.
  double _zoom = 1;
  Offset _pan = Offset.zero;

  // What the fingers do now.
  final _fingers = <int, Offset>{};
  List<Offset>? _line;
  Rect? _crop;
  _Handle? _handle;
  PicturePlace? _held;
  _Pinch? _pinch;

  /// Brings the picture from where a corner was let go to its place.
  late final AnimationController _settle;
  PicturePlace? _from;

  @override
  void initState() {
    super.initState();
    _settle = AnimationController(vsync: this);
    unawaited(_read());
  }

  Future<void> _read() async {
    try {
      final image = await readPicture(widget.bytes);
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() => _image = image);
    } on Object {
      if (mounted) setState(() => _unreadable = true);
    }
  }

  @override
  void dispose() {
    _settle.dispose();
    _image?.dispose();
    super.dispose();
  }

  PictureEdit get _edit => _history.now;
  bool get _ready => _image != null && !_saving;
  bool get _changed => _edit != widget.start;

  Rect get _whole =>
      Rect.fromLTWH(0, 0, _image!.width.toDouble(), _image!.height.toDouble());

  /// The part that is kept, also while it is being changed.
  Rect get _part => _crop ?? _edit.crop ?? _whole;

  PicturePlace _fit(Rect part) => PicturePlace.fit(
    turns: _edit.turns,
    part: part,
    area: _area,
    zoom: _tool == _Tool.draw ? _zoom : 1,
    pan: _tool == _Tool.draw ? _pan : Offset.zero,
  );

  PicturePlace get _place {
    if (_held case final held?) return held;
    final to = _fit(_part);
    final from = _from;
    if (from == null || !_settle.isAnimating) return to;
    final t = PircMotion.ease.transform(_settle.value);
    return PicturePlace(
      turns: to.turns,
      part: to.part,
      scale: ui.lerpDouble(from.scale, to.scale, t)!,
      center: Offset.lerp(from.center, to.center, t)!,
    );
  }

  void _step(PictureEdit next) {
    setState(() {
      _history.add(next);
      _failed = false;
    });
  }

  void _go(VoidCallback move) {
    if (!_ready || _fingers.isNotEmpty) return;
    setState(() {
      _settle.stop();
      _from = null;
      move();
      _pan = _boundPan(_pan, _zoom);
      _failed = false;
    });
  }

  void _pick(_Tool tool) {
    if (_fingers.isNotEmpty) return;
    setState(() {
      _settle.stop();
      _from = null;
      _tool = tool;
      _zoom = 1;
      _pan = Offset.zero;
    });
  }

  // The crop.

  /// [part] in whole pixels, or null when it is the whole picture.
  Rect? _exact(Rect part) {
    final whole = _whole;
    final exact = Rect.fromLTRB(
      part.left.roundToDouble(),
      part.top.roundToDouble(),
      part.right.roundToDouble(),
      part.bottom.roundToDouble(),
    ).intersect(whole);
    return exact == whole ? null : exact;
  }

  Rect _inside(Rect part) {
    final whole = _whole;
    return part.translate(
      -math.max(0, part.right - whole.right) + math.max(0, -part.left),
      -math.max(0, part.bottom - whole.bottom) + math.max(0, -part.top),
    );
  }

  /// [ratio] is the shape on the screen; null lets the corners go.
  void _setShape(double? ratio) {
    if (!_ready) return;
    if (ratio == null) {
      _step(_edit.cropped(_edit.crop, shape: null));
      return;
    }
    final shape = _edit.turns.isOdd ? 1 / ratio : ratio;
    final whole = _whole;
    final width = math.min(whole.width, whole.height * shape);
    final part = Rect.fromCenter(
      center: _part.center,
      width: width,
      height: width / shape,
    );
    _step(_edit.cropped(_exact(_inside(part)), shape: shape));
  }

  double? get _shapeOnScreen => switch (_edit.shape) {
    null => null,
    final shape => _edit.turns.isOdd ? 1 / shape : shape,
  };

  _Handle? _handleAt(Offset at) {
    final frame = _place.rectToSurface(_part);
    final left = (at.dx - frame.left).abs();
    final right = (at.dx - frame.right).abs();
    final top = (at.dy - frame.top).abs();
    final bottom = (at.dy - frame.bottom).abs();
    if (!frame.inflate(_handleReach).contains(at)) return null;
    final x = math.min(left, right) > _handleReach
        ? 0
        : left < right
        ? -1
        : 1;
    final y = math.min(top, bottom) > _handleReach
        ? 0
        : top < bottom
        ? -1
        : 1;
    if (x == 0 && y == 0) return null;
    // A fixed shape changes by its corners only.
    if (_edit.shape != null && (x == 0 || y == 0)) return null;
    return (
      x: x,
      y: y,
      frame: frame,
      grab: Offset(
        x == 0 ? 0 : at.dx - (x < 0 ? frame.left : frame.right),
        y == 0 ? 0 : at.dy - (y < 0 ? frame.top : frame.bottom),
      ),
    );
  }

  void _dragHandle(_Handle handle, Offset at) {
    final held = _held!;
    final frame = handle.frame;
    final bounds = held.rectToSurface(_whole);
    final smallest = math.max(_smallestFrame, _smallestPart * held.scale);
    final to = at - handle.grab;
    final ratio = _shapeOnScreen;
    final Rect next;
    if (ratio == null) {
      double low(double value, double from, double opposite) =>
          math.max(from, math.min(value, math.max(from, opposite - smallest)));
      double high(double value, double until, double opposite) => math.min(
        until,
        math.max(value, math.min(until, opposite + smallest)),
      );
      next = Rect.fromLTRB(
        handle.x < 0 ? low(to.dx, bounds.left, frame.right) : frame.left,
        handle.y < 0 ? low(to.dy, bounds.top, frame.bottom) : frame.top,
        handle.x > 0 ? high(to.dx, bounds.right, frame.left) : frame.right,
        handle.y > 0 ? high(to.dy, bounds.bottom, frame.top) : frame.bottom,
      );
    } else {
      final anchor = Offset(
        handle.x < 0 ? frame.right : frame.left,
        handle.y < 0 ? frame.bottom : frame.top,
      );
      final room = math.min(
        handle.x < 0 ? anchor.dx - bounds.left : bounds.right - anchor.dx,
        (handle.y < 0 ? anchor.dy - bounds.top : bounds.bottom - anchor.dy) *
            ratio,
      );
      final width = math
          .max(
            (to.dx - anchor.dx) * handle.x,
            (to.dy - anchor.dy) * handle.y * ratio,
          )
          .clamp(math.min(room, math.max(smallest, smallest * ratio)), room)
          .toDouble();
      next = Rect.fromPoints(
        anchor,
        anchor + Offset(width * handle.x, width / ratio * handle.y),
      );
    }
    _crop = held.rectToPicture(next).intersect(_whole);
  }

  /// Zooms and moves the picture under the frame, as in the editor of pots.
  void _pinchCrop(_Pinch pinch, Offset focal, double factor) {
    final whole = _whole;
    final from = pinch.part;
    final largest = math.min(
      whole.width / from.width,
      whole.height / from.height,
    );
    final least = math.min(largest, _smallestPart / from.shortestSide);
    final size = from.size * (1 / factor).clamp(least, largest).toDouble();
    final place = _fit(
      Rect.fromCenter(
        center: pinch.point,
        width: size.width,
        height: size.height,
      ),
    );
    final center = pinch.point * 2 - place.toPicture(focal);
    _crop = _inside(
      Rect.fromCenter(center: center, width: size.width, height: size.height),
    );
  }

  void _endCrop() {
    final crop = _crop;
    if (crop == null) return;
    final from = _place;
    final exact = _exact(crop);
    _crop = null;
    _held = null;
    _step(_edit.cropped(exact, shape: _edit.shape));
    final duration = PircMotionPolicy.of(
      context,
    ).transition(PircMotion.standard);
    if (duration == Duration.zero) return;
    final part = _part;
    _from = PicturePlace(
      turns: from.turns,
      part: part,
      scale: from.scale,
      center: from.toSurface(part.center),
    );
    _settle
      ..duration = duration
      ..forward(from: 0);
  }

  // Drawing.

  Offset _boundPan(Offset pan, double zoom) {
    if (_image == null || _area.isEmpty) return Offset.zero;
    final place = PicturePlace.fit(
      turns: _edit.turns,
      part: _edit.crop ?? _whole,
      area: _area,
      zoom: zoom,
    );
    final shown = place.rectToSurface(place.part);
    final x = math.max(0.0, (shown.width - _area.width) / 2);
    final y = math.max(0.0, (shown.height - _area.height) / 2);
    return Offset(pan.dx.clamp(-x, x), pan.dy.clamp(-y, y));
  }

  void _pinchDraw(_Pinch pinch, Offset focal, double factor) {
    final zoom = (pinch.zoom * factor).clamp(1.0, _maxZoom);
    final center = _area.center;
    _zoom = zoom;
    _pan = _boundPan(
      focal - center - (pinch.focal - center - pinch.pan) * (zoom / pinch.zoom),
      zoom,
    );
  }

  PictureLine _lineOf(List<Offset> points) => PictureLine(
    points: List.unmodifiable(points),
    color: _color,
    width: _width / _place.scale,
  );

  // Fingers, pen and mouse.

  Offset get _focal =>
      _fingers.values.reduce((a, b) => a + b) / _fingers.length.toDouble();

  double get _spread {
    if (_fingers.length < 2) return 1;
    final focal = _focal;
    return math.max(
      1,
      _fingers.values.fold(0.0, (sum, at) => sum + (at - focal).distance) /
          _fingers.length,
    );
  }

  _Pinch _startPinch(Offset focal, double spread) => (
    focal: focal,
    spread: spread,
    part: _part,
    point: _place.toPicture(focal),
    zoom: _zoom,
    pan: _pan,
  );

  void _applyPinch(_Pinch pinch, Offset focal, double factor) =>
      _tool == _Tool.crop
      ? _pinchCrop(pinch, focal, factor)
      : _pinchDraw(pinch, focal, factor);

  void _down(PointerDownEvent event) {
    if (!_ready ||
        event.kind == ui.PointerDeviceKind.mouse &&
            event.buttons != kPrimaryMouseButton) {
      return;
    }
    setState(() {
      _settle.stop();
      _from = null;
      _fingers[event.pointer] = event.localPosition;
      if (_fingers.length == 1) {
        if (_tool == _Tool.draw) {
          _line = [_place.toPicture(event.localPosition)];
          return;
        }
        _handle = _handleAt(event.localPosition);
        if (_handle != null) {
          _held = _place;
          return;
        }
      } else {
        // A second finger takes back the line the first one began.
        _line = null;
        _handle = null;
        _held = null;
      }
      _pinch = _startPinch(_focal, _spread);
    });
  }

  void _move(PointerMoveEvent event) {
    if (!_fingers.containsKey(event.pointer)) return;
    setState(() {
      _fingers[event.pointer] = event.localPosition;
      if (_line case final line?) {
        final point = _place.toPicture(event.localPosition);
        if ((point - line.last).distance * _place.scale >= 1.5) line.add(point);
      } else if (_handle case final handle?) {
        _dragHandle(handle, event.localPosition);
      } else if (_pinch case final pinch?) {
        _applyPinch(pinch, _focal, _spread / pinch.spread);
      }
    });
  }

  void _up(PointerEvent event) {
    if (_fingers.remove(event.pointer) == null) return;
    setState(() {
      if (_line case final line?) {
        _line = null;
        if (event is! PointerCancelEvent) _step(_edit.drawn(_lineOf(line)));
        return;
      }
      if (_fingers.isNotEmpty) {
        // The fingers that stay go on from here.
        if (_handle == null) _pinch = _startPinch(_focal, _spread);
        return;
      }
      _pinch = null;
      _handle = null;
      _endCrop();
      _held = null;
    });
  }

  void _wheel(PointerSignalEvent event) {
    if (!_ready || _fingers.isNotEmpty) return;
    final factor = switch (event) {
      PointerScrollEvent(:final scrollDelta) when scrollDelta.dy != 0 =>
        scrollDelta.dy < 0 ? potCropWheelStep : 1 / potCropWheelStep,
      PointerScaleEvent(:final scale) => scale,
      _ => 1.0,
    };
    if (factor == 1) return;
    setState(() {
      _applyPinch(
        _startPinch(event.localPosition, 1),
        event.localPosition,
        factor,
      );
      if (_crop case final crop?) {
        _crop = null;
        _history.add(_edit.cropped(_exact(crop), shape: _edit.shape));
      }
    });
  }

  void _padStart(PointerPanZoomStartEvent event) {
    if (!_ready || _fingers.isNotEmpty) return;
    setState(() => _pinch = _startPinch(event.localPosition, 1));
  }

  void _padMove(PointerPanZoomUpdateEvent event) {
    final pinch = _pinch;
    if (pinch == null || _fingers.isNotEmpty) return;
    setState(
      () => _applyPinch(pinch, pinch.focal + event.localPan, event.scale),
    );
  }

  void _padEnd(PointerPanZoomEndEvent event) {
    if (_pinch == null || _fingers.isNotEmpty) return;
    setState(() {
      _pinch = null;
      _endCrop();
    });
  }

  // Leaving.

  void _cancel() {
    if (!_saving) unawaited(Navigator.of(context).maybePop());
  }

  Future<void> _done() async {
    if (_saving || _fingers.isNotEmpty) return;
    final image = _image;
    if (image == null || !_changed) {
      Navigator.of(context).pop();
      return;
    }
    final edit = _edit;
    if (edit.isNone) {
      Navigator.of(context).pop<EditedPicture>((edit: edit, file: null));
      return;
    }
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final file = await renderPicture(
        image,
        edit,
        mimeType: widget.mimeType,
        maxBytes: widget.maxBytes,
      );
      if (!mounted) return;
      Navigator.of(context).pop<EditedPicture>((edit: edit, file: file));
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _failed = true;
      });
    }
  }

  void _undo() => _go(_history.undo);
  void _redo() => _go(_history.redo);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final image = _image;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: PopScope(
        canPop: !_saving,
        child: LeaveGuard(
          unsaved: _changed && !_saving,
          onSave: null,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _cancel,
              for (final (control, meta) in const [
                (true, false),
                (false, true),
              ]) ...{
                SingleActivator(
                  LogicalKeyboardKey.keyZ,
                  control: control,
                  meta: meta,
                ): _undo,
                SingleActivator(
                  LogicalKeyboardKey.keyZ,
                  control: control,
                  meta: meta,
                  shift: true,
                ): _redo,
              },
            },
            child: Focus(
              autofocus: true,
              child: Scaffold(
                key: const ValueKey('picture-editor'),
                backgroundColor: colors['surface.page'],
                body: SafeArea(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _bar(context, l10n),
                      Expanded(
                        child: _unreadable
                            ? Center(
                                child: Text(
                                  l10n.imageUnreadable,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              )
                            : image == null
                            ? Center(
                                child: PircProgress(
                                  size: PircProgressSize.inline,
                                  semanticLabel: l10n.pictureEditTitle,
                                ),
                              )
                            : _canvas(l10n, image),
                      ),
                      if (_failed)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: PircSpacing.stackMd,
                          ),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              l10n.pictureEditFailed,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors['status.danger']),
                            ),
                          ),
                        ),
                      _tools(context, l10n),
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

  Widget _bar(BuildContext context, AppLocalizations l10n) {
    return SizedBox(
      height: PircSize.topBar,
      child: Row(
        children: [
          const SizedBox(width: PircSpacing.stackXs),
          IconButton(
            key: const ValueKey('picture-cancel'),
            tooltip: l10n.cancel,
            icon: const Icon(LucideIcons.x),
            onPressed: _saving ? null : _cancel,
          ),
          Expanded(
            child: LayoutBuilder(
              // Smaller only where large text would not fit.
              builder: (context, bounds) => bounds.maxWidth < 480
                  // A phone has no room for the title.
                  ? Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: _steps(context, l10n),
                      ),
                    )
                  : Row(
                      children: [
                        const SizedBox(width: PircSpacing.stackXs),
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              l10n.pictureEditTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                        ),
                        _steps(context, l10n),
                      ],
                    ),
            ),
          ),
          const SizedBox(width: PircSpacing.stackSm),
        ],
      ),
    );
  }

  Widget _steps(BuildContext context, AppLocalizations l10n) {
    final colors = PircColorTokens.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const ValueKey('picture-undo'),
          tooltip: l10n.potLookUndo,
          icon: const Icon(LucideIcons.undo2),
          onPressed: _ready && _history.canUndo ? _undo : null,
        ),
        IconButton(
          key: const ValueKey('picture-redo'),
          tooltip: l10n.pictureRedo,
          icon: const Icon(LucideIcons.redo2),
          onPressed: _ready && _history.canRedo ? _redo : null,
        ),
        TextButton(
          key: const ValueKey('picture-reset'),
          onPressed: _ready && _edit != PictureEdit.none
              ? () => _go(() => _history.add(PictureEdit.none))
              : null,
          child: Text(l10n.potCropReset),
        ),
        const SizedBox(width: PircSpacing.stackXs),
        FilledButton(
          key: const ValueKey('picture-done'),
          onPressed: _ready ? _done : null,
          style: FilledButton.styleFrom(
            backgroundColor: colors['action.primary'],
            foregroundColor: colors['action.onPrimary'],
            disabledBackgroundColor: colors['action.primary'].withValues(
              alpha: 0.5,
            ),
            disabledForegroundColor: colors['action.onPrimary'].withValues(
              alpha: 0.5,
            ),
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            shape: const StadiumBorder(),
            textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontSize: PircType.button.size,
              height: 20 / PircType.button.size,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: _saving
              ? PircProgress(
                  size: PircProgressSize.inline,
                  color: colors['action.onPrimary'],
                  semanticLabel: l10n.done,
                )
              : Text(l10n.done),
        ),
      ],
    );
  }

  Widget _canvas(AppLocalizations l10n, ui.Image image) => ColoredBox(
    color: potCropAreaColor,
    child: LayoutBuilder(
      builder: (context, bounds) {
        _area = (Offset.zero & bounds.biggest).deflate(
          math.min(_margin, bounds.biggest.shortestSide / 4),
        );
        return Semantics(
          image: true,
          label:
              '${l10n.pictureEditTitle}, '
              '${_tool == _Tool.crop ? l10n.pictureCrop : l10n.pictureDraw}',
          child: Listener(
            key: const ValueKey('picture-canvas'),
            behavior: HitTestBehavior.opaque,
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: _up,
            onPointerCancel: _up,
            onPointerSignal: _wheel,
            onPointerPanZoomStart: _padStart,
            onPointerPanZoomUpdate: _padMove,
            onPointerPanZoomEnd: _padEnd,
            child: ClipRect(
              child: AnimatedBuilder(
                animation: _settle,
                builder: (context, _) => CustomPaint(
                  size: Size.infinite,
                  painter: _PicturePainter(
                    image: image,
                    place: _place,
                    part: _part,
                    lines: [
                      ..._edit.lines,
                      if (_line case final line?) _lineOf(line),
                    ],
                    framed: _tool == _Tool.crop,
                    edges: _edit.shape == null,
                    guides: _handle != null || _pinch != null,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _tools(BuildContext context, AppLocalizations l10n) {
    final picker = Segmented<_Tool>(
      items: [
        SegmentedItem(
          _Tool.crop,
          l10n.pictureCrop,
          key: const ValueKey('picture-tool-crop'),
        ),
        SegmentedItem(
          _Tool.draw,
          l10n.pictureDraw,
          key: const ValueKey('picture-tool-draw'),
        ),
      ],
      selected: _tool,
      onSelected: _ready ? _pick : null,
      touchMargin: 3,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: PircSpacing.stackSm),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final wide = bounds.maxWidth >= 720;
          // Both are laid out, so the picture keeps its size when the tool
          // changes.
          final options = IndexedStack(
            index: _tool.index,
            alignment: Alignment.center,
            sizing: StackFit.passthrough,
            children: [_cropOptions(l10n), _drawOptions(l10n)],
          );
          if (wide) {
            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: PircSpacing.stackMd,
              children: [
                SizedBox(width: 176, child: picker),
                Flexible(child: options),
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            spacing: PircSpacing.stackXs,
            children: [
              options,
              SizedBox(width: 240, child: picker),
            ],
          );
        },
      ),
    );
  }

  Widget _cropOptions(AppLocalizations l10n) {
    final shape = _shapeOnScreen;
    bool chosen(double? ratio) => ratio == null || shape == null
        ? ratio == shape
        : (ratio - shape).abs() < 0.001;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(width: PircSpacing.stackXs),
        IconButton(
          key: const ValueKey('picture-rotate'),
          tooltip: l10n.pictureRotate,
          icon: const Icon(LucideIcons.rotateCw),
          onPressed: _ready
              ? () => _go(() => _history.add(_edit.turned()))
              : null,
        ),
        Flexible(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
              horizontal: PircSpacing.stackSm,
            ),
            child: Row(
              spacing: PircSpacing.stackXs,
              children: [
                PillChip(
                  key: const ValueKey('picture-shape-free'),
                  label: l10n.pictureShapeFree,
                  selected: chosen(null),
                  onTap: _ready ? () => _setShape(null) : null,
                ),
                for (final shape in _shapes)
                  PillChip(
                    key: ValueKey('picture-shape-${shape.label}'),
                    label: shape.label,
                    selected: chosen(shape.ratio),
                    onTap: _ready ? () => _setShape(shape.ratio) : null,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _drawOptions(AppLocalizations l10n) {
    final colorNames = [
      l10n.pictureColorRed,
      l10n.pictureColorYellow,
      l10n.pictureColorGreen,
      l10n.pictureColorBlue,
      l10n.pictureColorBlack,
      l10n.pictureColorWhite,
    ];
    final widthNames = [
      l10n.pictureLineThin,
      l10n.pictureLineMedium,
      l10n.pictureLineThick,
    ];
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: PircSpacing.stackSm,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, color) in _lineColors.indexed)
              _Dot(
                key: ValueKey('picture-color-$i'),
                label: colorNames[i],
                color: color,
                size: 26,
                selected: color == _color,
                onTap: _ready ? () => setState(() => _color = color) : null,
              ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, width) in _lineWidths.indexed)
              _Dot(
                key: ValueKey('picture-width-$i'),
                label: widthNames[i],
                color: PircColorTokens.of(context)['text.primary'],
                size: 4 + width,
                selected: width == _width,
                onTap: _ready ? () => setState(() => _width = width) : null,
              ),
          ],
        ),
      ],
    );
  }
}

/// A side or corner of the crop that is being dragged: -1, 0 or 1 each way,
/// the frame it started from, and where it was taken hold of.
typedef _Handle = ({int x, int y, Rect frame, Offset grab});

/// Where two fingers began.
typedef _Pinch = ({
  Offset focal,
  double spread,
  Rect part,
  Offset point,
  double zoom,
  Offset pan,
});

/// A colour or a width to draw with.
class _Dot extends StatelessWidget {
  const _Dot({
    super.key,
    required this.label,
    required this.color,
    required this.size,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final double size;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: IconButton(
        tooltip: label,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(
          width: PircSize.touchTargetMin,
          height: PircSize.touchTargetMin,
        ),
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: onTap == null
            ? null
            : () {
                if (!selected) PircHaptics.light(context);
                onTap!();
              },
        icon: Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? colors['text.primary'] : Colors.transparent,
              width: 2,
            ),
          ),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              // Black and white stand out from the bar as well.
              border: Border.all(color: colors['text.muted']),
            ),
          ),
        ),
      ),
    );
  }
}

class _PicturePainter extends CustomPainter {
  _PicturePainter({
    required this.image,
    required this.place,
    required this.part,
    required this.lines,
    required this.framed,
    required this.edges,
    required this.guides,
  });

  final ui.Image image;
  final PicturePlace place;
  final Rect part;
  final List<PictureLine> lines;

  /// The crop is being chosen: its frame, and the rest of the picture behind
  /// it. Otherwise only what is kept shows.
  final bool framed;

  /// The sides can be dragged too.
  final bool edges;
  final bool guides;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = place.rectToSurface(part);
    if (!framed) {
      canvas
        ..save()
        ..clipRect(frame);
      place.paint(canvas, image, lines);
      canvas.restore();
      return;
    }
    place.paint(canvas, image, lines);
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRect(frame),
      Paint()..color = potCropOverlayColor,
    );
    const white = Color(0xFFFFFFFF);
    if (guides) {
      final thin = Paint()
        ..color = white.withValues(alpha: 0.5)
        ..strokeWidth = 1;
      for (final third in const [1 / 3, 2 / 3]) {
        final x = frame.left + frame.width * third;
        final y = frame.top + frame.height * third;
        canvas
          ..drawLine(Offset(x, frame.top), Offset(x, frame.bottom), thin)
          ..drawLine(Offset(frame.left, y), Offset(frame.right, y), thin);
      }
    }
    canvas.drawRect(
      frame,
      Paint()
        ..color = white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    final thick = Paint()
      ..color = white
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    final arm = math.min(20.0, frame.shortestSide / 3);
    for (final (corner, x, y) in [
      (frame.topLeft, 1.0, 1.0),
      (frame.topRight, -1.0, 1.0),
      (frame.bottomLeft, 1.0, -1.0),
      (frame.bottomRight, -1.0, -1.0),
    ]) {
      canvas
        ..drawLine(corner, corner + Offset(arm * x, 0), thick)
        ..drawLine(corner, corner + Offset(0, arm * y), thick);
    }
    if (!edges) return;
    for (final middle in [frame.topCenter, frame.bottomCenter]) {
      canvas.drawLine(
        middle - Offset(arm / 2, 0),
        middle + Offset(arm / 2, 0),
        thick,
      );
    }
    for (final middle in [frame.centerLeft, frame.centerRight]) {
      canvas.drawLine(
        middle - Offset(0, arm / 2),
        middle + Offset(0, arm / 2),
        thick,
      );
    }
  }

  // The lines may have grown in place.
  @override
  bool shouldRepaint(_PicturePainter old) => true;
}
