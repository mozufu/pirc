import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../motion.dart';
import '../theme.dart';
import 'pot_badge.dart';
import 'pot_painter.dart';
import 'pot_pose.dart';
import 'pot_state.dart';

/// A pot avatar drawn by [PotPainter].
///
/// The widget owns at most one on-demand [Ticker] and the wake-up timer used
/// for sparse motion such as an idle blink. Both stop completely while the
/// avatar is off-screen (including a cached scroll child), in a hidden branch
/// or while the app is in the background. History avatars, static
/// presentations, reduced motion and fully off motion never tick or wake and
/// do not attach scroll listeners or run visibility walks.
///
/// The painter paints outside the body's silhouette for the merged stacked
/// outline and the badge anchored on the shape. Nothing in this widget clips
/// the paint bounds.
class PircPotAvatar extends StatefulWidget {
  const PircPotAvatar({
    super.key,
    required this.name,
    required this.statusLabel,
    required this.color,
    required this.diameter,
    required this.surface,
    this.shapeId = 'blob',
    this.seed = 1,
    this.phaseSeed,
    this.mode = PotMode.creature,
    this.presentation = const PotPresentation(),
    this.naturalIdle = true,
    this.background,
    this.ring = false,
    this.image,
    this.showInitial = true,
    this.excludeSemantics = false,
  });

  final String name;
  final String statusLabel;
  final Color color;
  final double diameter;
  final PotSurface surface;
  final String shapeId;
  final int seed;
  final int? phaseSeed;
  final PotMode mode;
  final PotPresentation presentation;
  final bool naturalIdle;
  final Color? background;
  final bool ring;
  final ImageProvider? image;
  final bool showInitial;
  final bool excludeSemantics;

  @override
  State<PircPotAvatar> createState() => _PircPotAvatarState();
}

class _PircPotAvatarState extends State<PircPotAvatar>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final PotFrameDriver _driver;
  late final Ticker _ticker;
  late final Duration _origin;

  /// Monotonic elapsed time since creation (or the app's frame epoch), paused
  /// only between frames but never reset when ticking stops and restarts.
  Duration _clock = Duration.zero;

  Timer? _wakeTimer;
  Duration? _wakeDue;
  Duration? _lastVisibilityCheck;

  PircMotionPolicy? _policy;
  bool _tickerModeEnabled = true;
  bool _appActive = true;
  bool _visible = true;
  bool _layoutReady = false;
  bool _visibilityCheckScheduled = false;
  bool _trackingActive = false;

  final Set<ScrollPosition> _scrollPositions = <ScrollPosition>{};

  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;
  ImageInfo? _imageInfo;
  ImageProvider? _imageProvider;
  ImageConfiguration? _imageConfiguration;

  @override
  void initState() {
    super.initState();
    _driver = PotFrameDriver();
    _ticker = createTicker(_onTick);
    _origin = SchedulerBinding.instance.currentFrameTimeStamp;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appActive = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _policy = PircMotionPolicy.of(context);
    _tickerModeEnabled = TickerMode.valuesOf(context).enabled;
    _resolveImage();
    _syncDriver();
    _updateMotionTracking(refreshScrollables: true);
  }

  @override
  void didUpdateWidget(covariant PircPotAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) {
      _resolveImage();
    }
    _syncDriver();
    _updateMotionTracking();
  }

  @override
  void activate() {
    super.activate();
    if (_shouldTrack) {
      _layoutReady = false;
      _updateScrollListeners();
      _scheduleVisibilityCheck();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (active == _appActive) return;
    _appActive = active;
    _updateMotionTracking();
  }

  @override
  void didChangeMetrics() {
    if (_trackingActive && _layoutReady) {
      _scheduleVisibilityCheck();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _removeScrollListeners();
    _cancelWake();
    _stopTicker();
    _ticker.dispose();
    _clearImage();
    _driver.dispose();
    super.dispose();
  }

  bool get _motionAllowed =>
      (_policy?.allowsLoops ?? false) &&
      widget.presentation.animate &&
      widget.surface != PotSurface.history;

  bool get _shouldTrack => _motionAllowed && _tickerModeEnabled && _appActive;

  bool get _canAnimate => _layoutReady && _visible && _shouldTrack;

  void _updateMotionTracking({bool refreshScrollables = false}) {
    if (!_shouldTrack) {
      if (_trackingActive) {
        _trackingActive = false;
        _removeScrollListeners();
        _stopTicker();
        _cancelWake();
      }
      _layoutReady = false;
      return;
    }
    if (!_trackingActive) {
      _trackingActive = true;
      _layoutReady = false;
      _updateScrollListeners();
      _scheduleVisibilityCheck();
      return;
    }
    if (refreshScrollables) {
      _updateScrollListeners();
    }
    if (_layoutReady) {
      _reconcile();
    } else {
      _scheduleVisibilityCheck();
    }
  }

  void _syncClockToFrame() {
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.idle) return;
    final elapsed = binding.currentFrameTimeStamp - _origin;
    if (elapsed > _clock) _clock = elapsed;
  }

  void _syncDriver() {
    _syncClockToFrame();
    // Bring the old pose up to date first, so a long-idle avatar does not
    // attach the new target to a timestamp several seconds in the past.
    _driver.seek(_clock);
    _driver.update(
      presentation: widget.presentation,
      surface: widget.surface,
      shapeId: widget.shapeId,
      diameter: widget.diameter,
      phaseSeed: widget.phaseSeed ?? widget.seed,
      motion: _motionAllowed,
      naturalIdle: widget.naturalIdle,
      mode: widget.mode,
    );
    _driver.seek(_clock);
  }

  void _startTicker() {
    if (_ticker.isActive) return;
    _lastVisibilityCheck = _clock;
    _ticker.start();
  }

  void _stopTicker() {
    if (_ticker.isActive) _ticker.stop();
  }

  void _cancelWake() {
    _wakeTimer?.cancel();
    _wakeTimer = null;
    _wakeDue = null;
  }

  void _scheduleWake() {
    _cancelWake();
    if (!_canAnimate) return;
    final wait = _driver.nextWake;
    if (wait == null) return;
    final delay = wait.isNegative ? Duration.zero : wait;
    _wakeDue = _clock + delay;
    _wakeTimer = Timer(delay, _onWake);
  }

  void _onWake() {
    final due = _wakeDue;
    _wakeTimer = null;
    _wakeDue = null;
    if (!mounted) return;
    if (!_shouldTrack) {
      _reconcile();
      return;
    }
    _syncClockToFrame();
    final visible = _computeVisible();
    if (!visible) {
      _visible = false;
      _reconcile();
      return;
    }
    _visible = true;
    if (due != null && due > _clock) _clock = due;
    _driver.seek(_clock);
    _reconcile();
  }

  void _onTick(Duration _) {
    if (!mounted) return;
    if (!_shouldTrack) {
      _reconcile();
      return;
    }
    _syncClockToFrame();
    _driver.seek(_clock);
    final last = _lastVisibilityCheck;
    if (last == null || _clock - last >= const Duration(milliseconds: 200)) {
      _lastVisibilityCheck = _clock;
      final visible = _computeVisible();
      if (!visible) {
        _visible = false;
        _reconcile();
        return;
      }
      _visible = true;
    }
    _reconcile();
  }

  void _reconcile() {
    if (!mounted) return;
    if (!_canAnimate) {
      _stopTicker();
      _cancelWake();
      return;
    }
    if (_driver.needsTicker) {
      _cancelWake();
      _startTicker();
    } else {
      _stopTicker();
      _scheduleWake();
    }
  }

  void _scheduleVisibilityCheck() {
    if (_visibilityCheckScheduled || !mounted) return;
    _visibilityCheckScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _visibilityCheckScheduled = false;
      if (!mounted || !_shouldTrack) return;
      _refreshVisibility();
    });
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      SchedulerBinding.instance.scheduleFrame();
    }
  }

  void _refreshVisibility() {
    if (!mounted || !_shouldTrack) return;
    _syncClockToFrame();
    final wasReady = _layoutReady;
    _layoutReady = true;
    _lastVisibilityCheck = _clock;
    final nextVisible = _computeVisible();
    if (nextVisible != _visible) {
      _visible = nextVisible;
      if (!_visible) {
        _stopTicker();
        _cancelWake();
        return;
      }
      _driver.seek(_clock);
      _reconcile();
      return;
    }
    if (!wasReady && _visible) {
      _reconcile();
    }
  }

  void _onLayoutProbe() {
    if (!mounted || !_shouldTrack) return;
    _scheduleVisibilityCheck();
  }

  void _onPainted() {
    if (!mounted || !_shouldTrack) return;
    if (!_visible || !_layoutReady) {
      _scheduleVisibilityCheck();
    }
  }

  bool _computeVisible() {
    if (!mounted) return false;
    final render = context.findRenderObject();
    if (render is! RenderBox || !render.attached || !render.hasSize) {
      return false;
    }
    if (render.size.isEmpty) return false;
    var hidden = false;
    context.visitAncestorElements((element) {
      final widget = element.widget;
      if (widget is Offstage && widget.offstage) {
        hidden = true;
        return false;
      }
      if (widget is Visibility && !widget.visible) {
        hidden = true;
        return false;
      }
      return true;
    });
    if (hidden) return false;
    final rect = render.localToGlobal(Offset.zero) & render.size;
    for (RenderObject? node = render; node != null; node = node.parent) {
      if (node is RenderOffstage && node.offstage) return false;
      if (node is RenderAbstractViewport) {
        final RenderObject viewportObject = node;
        if (viewportObject is RenderBox &&
            viewportObject.attached &&
            viewportObject.hasSize) {
          final viewport =
              viewportObject.localToGlobal(Offset.zero) & viewportObject.size;
          final intersection = rect.intersect(viewport);
          if (intersection.width <= 0 || intersection.height <= 0) {
            return false;
          }
        }
      }
    }
    return true;
  }

  void _updateScrollListeners() {
    if (!mounted) return;
    final next = <ScrollPosition>{};
    context.visitAncestorElements((element) {
      if (element is StatefulElement) {
        final state = element.state;
        if (state is ScrollableState) {
          try {
            next.add(state.position);
          } catch (_) {
            // The scrollable has not attached its position yet.
          }
        }
      }
      return true;
    });
    for (final position in _scrollPositions) {
      if (!next.contains(position)) {
        position.removeListener(_onScroll);
      }
    }
    for (final position in next) {
      if (!_scrollPositions.contains(position)) {
        position.addListener(_onScroll);
      }
    }
    _scrollPositions
      ..clear()
      ..addAll(next);
  }

  void _removeScrollListeners() {
    for (final position in _scrollPositions) {
      position.removeListener(_onScroll);
    }
    _scrollPositions.clear();
  }

  void _onScroll() {
    if (_trackingActive) _scheduleVisibilityCheck();
  }

  void _replaceImage(ImageInfo? info) {
    final previous = _imageInfo;
    if (identical(previous, info)) return;
    _imageInfo = info;
    if (previous != null) {
      SchedulerBinding.instance.addPostFrameCallback(
        (_) => previous.dispose(),
        debugLabel: 'PircPotAvatar.disposeImageInfo',
      );
    }
  }

  void _resolveImage() {
    final provider = widget.image;
    if (provider == null) {
      if (_imageProvider != null ||
          _imageStream != null ||
          _imageInfo != null) {
        _clearImage();
      }
      return;
    }
    final configuration = createLocalImageConfiguration(context);
    if (provider == _imageProvider &&
        configuration == _imageConfiguration &&
        _imageStream != null) {
      return;
    }
    _clearImage();
    _imageProvider = provider;
    _imageConfiguration = configuration;
    final stream = provider.resolve(configuration);
    _imageStream = stream;
    final listener = ImageStreamListener(
      (info, synchronousCall) {
        if (!mounted || !identical(_imageStream, stream)) {
          info.dispose();
          return;
        }
        final current = _imageInfo;
        if (current != null && info.isCloneOf(current)) {
          info.dispose();
          return;
        }
        _replaceImage(info);
        if (!synchronousCall) {
          setState(() {});
        }
      },
      onError: (Object exception, StackTrace? stackTrace) {
        if (!mounted || !identical(_imageStream, stream)) return;
        if (_imageInfo == null) return;
        _replaceImage(null);
        setState(() {});
      },
    );
    _imageListener = listener;
    stream.addListener(listener);
  }

  void _clearImage() {
    final stream = _imageStream;
    final listener = _imageListener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _imageStream = null;
    _imageListener = null;
    _imageProvider = null;
    _imageConfiguration = null;
    _replaceImage(null);
  }

  static String _initialOf(String name) {
    final trimmed = name.trim();
    return trimmed.isEmpty ? '' : trimmed.characters.first.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final background = widget.background ?? colors['surface.page'];
    final glyphStyle = Theme.of(context).textTheme.bodyMedium;
    final fontFamily = glyphStyle?.fontFamily;
    final fontFamilyFallback =
        glyphStyle?.fontFamilyFallback ?? const <String>[];
    final locale = Localizations.maybeLocaleOf(context);
    final label = widget.statusLabel.isEmpty
        ? widget.name
        : '${widget.name}, ${widget.statusLabel}';
    final visual = _PotPaintProbe(
      onLayout: _onLayoutProbe,
      onPaint: _onPainted,
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.diameter,
          child: CustomPaint(
            size: Size.square(widget.diameter),
            painter: PotPainter(
              driver: _driver,
              shapeId: widget.shapeId,
              seed: widget.seed,
              color: widget.color,
              background: background,
              colors: colors,
              mode: widget.mode,
              presentation: widget.presentation,
              surface: widget.surface,
              initial: widget.showInitial ? _initialOf(widget.name) : '',
              image: _imageInfo?.image,
              ring: widget.ring,
              fontFamily: fontFamily,
              fontFamilyFallback: fontFamilyFallback,
              locale: locale,
            ),
            foregroundPainter: PotBadgePainter(
              driver: _driver,
              shapeId: widget.shapeId,
              seed: widget.seed,
              diameter: widget.diameter,
              background: background,
              colors: colors,
            ),
          ),
        ),
      ),
    );
    if (widget.excludeSemantics) return visual;
    return Semantics(
      image: true,
      label: label,
      excludeSemantics: true,
      child: visual,
    );
  }
}

class _PotPaintProbe extends SingleChildRenderObjectWidget {
  const _PotPaintProbe({
    required this.onLayout,
    required this.onPaint,
    required super.child,
  });

  final VoidCallback onLayout;
  final VoidCallback onPaint;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPotPaintProbe(onLayout, onPaint);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPotPaintProbe renderObject,
  ) {
    renderObject
      ..onLayout = onLayout
      ..onPaint = onPaint;
  }
}

class _RenderPotPaintProbe extends RenderProxyBox {
  _RenderPotPaintProbe(this._onLayout, this._onPaint);

  VoidCallback _onLayout;
  VoidCallback _onPaint;

  set onLayout(VoidCallback value) {
    if (value != _onLayout) _onLayout = value;
  }

  set onPaint(VoidCallback value) {
    if (value != _onPaint) _onPaint = value;
  }

  @override
  void layout(Constraints constraints, {bool parentUsesSize = false}) {
    super.layout(constraints, parentUsesSize: parentUsesSize);
    _onLayout();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    _onPaint();
  }
}
