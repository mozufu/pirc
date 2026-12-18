import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';

import '../tokens.g.dart';
import 'pot_eyes.dart';
import 'pot_state.dart';

/// The 13 short expressions from `docs/design/data/pot-avatar.json`.
const Set<String> potExpressions = <String>{
  'question',
  'puzzled',
  'exclaim',
  'dizzy',
  'bean',
  'happy',
  'wink',
  'heart',
  'star',
  'sleep',
  'strain',
  'sweat',
  'meh',
};

/// Returns a whitelisted expression, or null for an unknown/empty value.
String? sanitizePotExpression(String? value) {
  if (value == null || !potExpressions.contains(value)) return null;
  return value;
}

/// The static identity surface never shows live state or expressions.
PotMood resolvePotMood({
  required PotPresentation presentation,
  required PotSurface surface,
}) => surface == PotSurface.history ? PotMood.idle : presentation.mood;

/// Resolves the single visible badge for a pot.
///
/// The creature uses eyes and expressions and never stacks a badge. History is
/// static identity. Solid color and image modes show the explicit badge chosen
/// by the scoped state resolver (at most one, already in priority order); the
/// group host badge is visible only in groups.
PotBadge? resolvePotBadge({
  required PotPresentation presentation,
  required PotSurface surface,
  required PotMode mode,
}) {
  if (mode == PotMode.creature || surface == PotSurface.history) return null;
  final badge = presentation.badge;
  if (badge == null) return null;
  if (badge == PotBadge.lead && surface != PotSurface.group) return null;
  return badge;
}

/// Linear point-by-point interpolation between two 12-point eye outlines.
List<Offset> lerpPotEyePoints(List<Offset> a, List<Offset> b, double t) {
  final count = math.min(a.length, b.length);
  if (a.length != b.length) {
    return t < 0.5 ? List<Offset>.of(a) : List<Offset>.of(b);
  }
  return List<Offset>.generate(
    count,
    (i) => Offset.lerp(a[i], b[i], t.clamp(0.0, 1.0))!,
    growable: false,
  );
}

/// A per-eye scale and rotation around the eye's own bounding-box center.
@immutable
class PotEyePose {
  const PotEyePose({this.scaleX = 1, this.scaleY = 1, this.rotation = 0});

  final double scaleX;
  final double scaleY;

  /// Rotation in radians.
  final double rotation;

  static const identity = PotEyePose();

  @override
  String toString() =>
      'PotEyePose(scaleX: $scaleX, scaleY: $scaleY, rotation: $rotation)';
}

/// A local transform for one body part around its pivot from the geometry.
@immutable
class PotPartPose {
  const PotPartPose({this.translation = Offset.zero, this.rotation = 0});

  /// Translation in 100-grid units.
  final Offset translation;

  /// Rotation in radians around the part's pivot.
  final double rotation;

  static const identity = PotPartPose();

  @override
  String toString() =>
      'PotPartPose(translation: $translation, rotation: $rotation)';
}

/// The complete pure pose at a given elapsed time.
@immutable
class PotPose {
  const PotPose({
    required this.mood,
    required this.expression,
    required this.badge,
    required this.leftForm,
    required this.rightForm,
    required this.leftEyePoints,
    required this.rightEyePoints,
    required this.eyeGroupOffset,
    required this.eyeGroupScale,
    required this.leftEye,
    required this.rightEye,
    required this.bodyOffset,
    required this.bodyScaleX,
    required this.bodyScaleY,
    required this.bodyRotation,
    required this.bodySkewX,
    required this.bodyOriginBottom,
    required this.partPoses,
    required this.spiralOpacity,
    required this.spiralScale,
    required this.spiralLeftRotation,
    required this.spiralRightRotation,
    required this.grayscale,
    required this.opacity,
    required this.quiet,
    required this.animated,
    required this.stateSeconds,
    required this.loopSeconds,
    required this.expressionSeconds,
  });

  /// Effective display mood (idle on the static history surface).
  final PotMood mood;

  /// Resolved whitelisted short expression, or null.
  final String? expression;

  /// The resolved visible badge for solid/image modes; null for creature.
  final PotBadge? badge;

  final String leftForm;
  final String rightForm;

  /// Current morphed raw 12-point outlines in the 100-grid.
  final List<Offset> leftEyePoints;
  final List<Offset> rightEyePoints;

  /// Eye-group translation in local grid units and uniform scale around the
  /// combined eye bounding-box center.
  final Offset eyeGroupOffset;
  final double eyeGroupScale;

  final PotEyePose leftEye;
  final PotEyePose rightEye;

  /// Body-group transform. Translation is in grid units; rotation and skew are
  /// radians.
  final Offset bodyOffset;
  final double bodyScaleX;
  final double bodyScaleY;
  final double bodyRotation;
  final double bodySkewX;
  final bool bodyOriginBottom;

  /// One local pose per shape part, in [PircPotShape.parts] order.
  final List<PotPartPose> partPoses;

  /// Dizzy spiral overlay state.
  final double spiralOpacity;
  final double spiralScale;
  final double spiralLeftRotation;
  final double spiralRightRotation;

  /// Cannot-work state: grayscale and 50 % opacity unless history.
  final bool grayscale;
  final double opacity;

  /// Lists use the quiet version (only breathing and staggered blinking).
  final bool quiet;

  /// Whether full motion is enabled for this driver.
  final bool animated;

  final double stateSeconds;
  final double loopSeconds;
  final double expressionSeconds;
}

class _GroupValue {
  const _GroupValue(this.offset, this.scale);
  final Offset offset;
  final double scale;
}

class _BodyValue {
  const _BodyValue({
    this.offset = Offset.zero,
    this.scaleX = 1,
    this.scaleY = 1,
    this.rotation = 0,
    this.skewX = 0,
  });
  final Offset offset;
  final double scaleX;
  final double scaleY;
  final double rotation;
  final double skewX;

  static const identity = _BodyValue();
}

/// Pure state, transform and eye-morph controller for one pot avatar.
///
/// [PotFrameDriver] is a [ChangeNotifier] passed to `PotPainter` as its
/// `repaint` listenable. `seek` receives monotonic elapsed time since creation.
/// The widget layer only needs to tick when [needsTicker] is true, or schedule
/// one wake-up after [nextWake] while it is false.
class PotFrameDriver extends ChangeNotifier {
  PotFrameDriver() {
    _leftTarget = _targetPoints(_leftForm, left: true);
    _rightTarget = _targetPoints(_rightForm, left: false);
    _leftFrom = _leftTarget;
    _rightFrom = _rightTarget;
  }

  static const int _morphMs = 320;

  PotPresentation _presentation = const PotPresentation();
  PotSurface _surface = PotSurface.dm;
  PotMode _mode = PotMode.creature;
  String _shapeId = 'blob';
  double _diameter = 48;
  int _phaseSeed = 0;
  Duration _elapsed = Duration.zero;
  bool _motion = true;
  bool _naturalIdle = true;
  bool _configured = false;

  PotMood _mood = PotMood.idle;
  String? _expression;
  PotBadge? _badge;
  bool _quiet = false;

  Duration _stateStart = Duration.zero;
  Duration _loopStart = Duration.zero;
  Duration _expressionStart = Duration.zero;

  String _leftForm = 'base';
  String _rightForm = 'base';
  late List<Offset> _leftTarget;
  late List<Offset> _rightTarget;
  late List<Offset> _leftFrom;
  late List<Offset> _rightFrom;
  bool _morphing = false;
  Duration _morphStart = Duration.zero;

  Offset _groupFromOffset = Offset.zero;
  double _groupFromScale = 1;
  bool _groupTransition = false;
  Duration _groupTransitionStart = Duration.zero;

  /// The last elapsed time passed to [seek].
  Duration get elapsed => _elapsed;

  PotPresentation get presentation => _presentation;
  PotSurface get surface => _surface;
  PotMode get mode => _mode;
  String get shapeId => _shapeId;
  double get diameter => _diameter;
  int get phaseSeed => _phaseSeed;
  bool get motion => _motion;
  bool get naturalIdle => _naturalIdle;

  /// Resolved effective display mood.
  PotMood get mood => _mood;

  /// Resolved whitelisted expression, or null.
  String? get expression => _expression;

  /// Resolved visible badge for this mode and surface.
  PotBadge? get badge => _badge;

  bool get _animated => _motion && _presentation.animate;

  /// Whether animation is enabled (motion preference and presentation flag).
  bool get isAnimated => _animated;

  /// Resolves the new presentation, shape, diameter, clock phase and motion
  /// preferences. Calling update with the same state keeps running animations
  /// continuous. A changed mood, expression, surface or shape retargets eyes
  /// from their currently visible interpolated points without a jump.
  void update({
    required PotPresentation presentation,
    required PotSurface surface,
    required String shapeId,
    required double diameter,
    required int phaseSeed,
    required bool motion,
    required bool naturalIdle,
    PotMode mode = PotMode.creature,
  }) {
    final now = _elapsed;
    final wasConfigured = _configured;

    final oldMood = _mood;
    final oldExpression = _expression;
    final oldSurface = _surface;
    final oldShapeId = _shapeId;
    final oldMode = _mode;
    final oldQuiet = _quiet;
    final oldPhaseSeed = _phaseSeed;
    final oldDiameter = _diameter;
    final oldNaturalIdle = _naturalIdle;
    final oldAnimated = _animated;
    final oldPresentation = _presentation;
    final oldMotion = _motion;

    List<Offset>? oldLeft;
    List<Offset>? oldRight;
    _GroupValue? oldGroup;
    if (wasConfigured) {
      oldLeft = _currentEyePoints(left: true, now: now);
      oldRight = _currentEyePoints(left: false, now: now);
      oldGroup = _currentGroup(now);
    }

    _presentation = presentation;
    _surface = surface;
    _shapeId = shapeId;
    _diameter = diameter;
    _phaseSeed = phaseSeed;
    _motion = motion;
    _naturalIdle = naturalIdle;
    _mode = mode;
    _configured = true;

    final newMood = resolvePotMood(
      presentation: presentation,
      surface: surface,
    );
    final newExpression = _resolveExpression(presentation, surface, mode);
    final newBadge = resolvePotBadge(
      presentation: presentation,
      surface: surface,
      mode: mode,
    );
    final newQuiet = surface == PotSurface.list;
    final newAnimated = _animated;

    final stateChanged =
        !wasConfigured ||
        newMood != oldMood ||
        surface != oldSurface ||
        shapeId != oldShapeId ||
        mode != oldMode ||
        newQuiet != oldQuiet ||
        newAnimated != oldAnimated ||
        phaseSeed != oldPhaseSeed;
    final moodChanged =
        !wasConfigured ||
        newMood != oldMood ||
        shapeId != oldShapeId ||
        mode != oldMode;
    final expressionChanged = !wasConfigured || newExpression != oldExpression;
    final poseChanged = stateChanged || expressionChanged;

    _mood = newMood;
    _expression = newExpression;
    _badge = newBadge;
    _quiet = newQuiet;
    if (moodChanged) _stateStart = now;
    if (expressionChanged) _expressionStart = now;
    if (stateChanged || expressionChanged) _loopStart = now;
    if (naturalIdle != oldNaturalIdle && newMood == PotMood.idle) {
      _loopStart = now;
    }

    final forms = _formsFor(_mood, _expression);
    final leftForm = forms[0];
    final rightForm = forms[1];
    final targetLeft = _targetPoints(leftForm, left: true);
    final targetRight = _targetPoints(rightForm, left: false);

    final allowsTransitions = _allowsStateTransitions(
      mood: _mood,
      expression: _expression,
      surface: _surface,
      mode: _mode,
      quiet: _quiet,
      animated: _animated,
    );

    final formsChanged = leftForm != _leftForm || rightForm != _rightForm;
    if (!wasConfigured) {
      _leftForm = leftForm;
      _rightForm = rightForm;
      _leftTarget = targetLeft;
      _rightTarget = targetRight;
      _leftFrom = targetLeft;
      _rightFrom = targetRight;
      _morphing = false;
      _morphStart = now;
      _groupTransition = false;
    } else if (formsChanged) {
      if (allowsTransitions) {
        _leftFrom = oldLeft ?? _currentEyePoints(left: true, now: now);
        _rightFrom = oldRight ?? _currentEyePoints(left: false, now: now);
        _leftTarget = targetLeft;
        _rightTarget = targetRight;
        _leftForm = leftForm;
        _rightForm = rightForm;
        _morphing = true;
        _morphStart = now;
      } else {
        _leftForm = leftForm;
        _rightForm = rightForm;
        _leftTarget = targetLeft;
        _rightTarget = targetRight;
        _leftFrom = targetLeft;
        _rightFrom = targetRight;
        _morphing = false;
        _morphStart = now;
      }
    } else if (!allowsTransitions && _morphing) {
      _leftFrom = _leftTarget;
      _rightFrom = _rightTarget;
      _morphing = false;
    }

    if (poseChanged) {
      if (wasConfigured &&
          allowsTransitions &&
          !_groupHasAnimation() &&
          oldGroup != null) {
        final target = _staticEyeGroup(_mood, _expression);
        if ((target.offset - oldGroup.offset).distance > 1e-6 ||
            (target.scale - oldGroup.scale).abs() > 1e-6) {
          _groupFromOffset = oldGroup.offset;
          _groupFromScale = oldGroup.scale;
          _groupTransition = true;
          _groupTransitionStart = now;
        } else {
          _groupTransition = false;
        }
      } else {
        _groupTransition = false;
      }
    }

    final changed =
        !wasConfigured ||
        presentation.mood != oldPresentation.mood ||
        presentation.badge != oldPresentation.badge ||
        presentation.expression != oldPresentation.expression ||
        presentation.animate != oldPresentation.animate ||
        surface != oldSurface ||
        shapeId != oldShapeId ||
        diameter != oldDiameter ||
        phaseSeed != oldPhaseSeed ||
        motion != oldMotion ||
        naturalIdle != oldNaturalIdle ||
        mode != oldMode;
    if (changed) notifyListeners();
  }

  String? _resolveExpression(
    PotPresentation presentation,
    PotSurface surface,
    PotMode mode,
  ) {
    if (surface == PotSurface.history ||
        surface == PotSurface.list ||
        mode != PotMode.creature) {
      return null;
    }
    return sanitizePotExpression(presentation.expression);
  }

  List<String> _formsFor(PotMood mood, String? expression) {
    if (expression != null) {
      final expressionForms = PircPotGeometry.expressionToEyes[expression];
      if (expressionForms != null) return expressionForms;
    }
    return PircPotGeometry.moodToEyes[mood.name] ??
        const <String>['base', 'base'];
  }

  static List<Offset> _targetPoints(String form, {required bool left}) =>
      PotEyes.points(form, left: left);

  /// Advances the driver's elapsed clock. Time is monotonic since creation;
  /// seeking to the same or earlier time does nothing.
  void seek(Duration elapsed) {
    if (elapsed <= Duration.zero || elapsed <= _elapsed) return;
    _elapsed = elapsed;
    notifyListeners();
  }

  /// Whether the widget should keep a ticker running right now.
  bool get needsTicker => _timingAt(_elapsed).ticker;

  /// Relative delay until the next sparse animation window when [needsTicker]
  /// is false. Null when nothing will animate without a state update.
  Duration? get nextWake => _timingAt(_elapsed).wake;

  /// Current eye points for one side (morphed raw 12-point outline).
  List<Offset> eyePoints({required bool left}) =>
      _currentEyePoints(left: left, now: _elapsed);

  /// The pose at the current elapsed time.
  PotPose get pose => _poseAt(_elapsed);

  // ---------------------------------------------------------------------------
  // Pose evaluation
  // ---------------------------------------------------------------------------

  PotPose _poseAt(Duration now) {
    final creature = _mode == PotMode.creature;
    final history = _surface == PotSurface.history;
    final staticIdentity = history || !creature;
    final leftPoints = _currentEyePoints(left: true, now: now);
    final rightPoints = _currentEyePoints(left: false, now: now);
    final group = staticIdentity
        ? const _GroupValue(Offset.zero, 1)
        : _currentGroup(now);
    final eyes = staticIdentity
        ? const (PotEyePose.identity, PotEyePose.identity)
        : _currentEyeTransforms(now);
    final body = staticIdentity ? _BodyValue.identity : _currentBody(now);
    final parts = staticIdentity ? _identityParts() : _currentParts(now);
    final grayscale = _mood == PotMood.off && !history;
    final spiral = staticIdentity ? (0.0, 0.0, 0.0, 0.0) : _spiralState(now);

    return PotPose(
      mood: _mood,
      expression: _expression,
      badge: _badge,
      leftForm: _leftForm,
      rightForm: _rightForm,
      leftEyePoints: leftPoints,
      rightEyePoints: rightPoints,
      eyeGroupOffset: group.offset,
      eyeGroupScale: group.scale,
      leftEye: eyes.$1,
      rightEye: eyes.$2,
      bodyOffset: body.offset,
      bodyScaleX: body.scaleX,
      bodyScaleY: body.scaleY,
      bodyRotation: body.rotation,
      bodySkewX: body.skewX,
      bodyOriginBottom: _shapeId == 'slime' || _shapeId == 'pudding',
      partPoses: parts,
      spiralOpacity: spiral.$1,
      spiralScale: spiral.$2,
      spiralLeftRotation: spiral.$3,
      spiralRightRotation: spiral.$4,
      grayscale: grayscale,
      opacity: grayscale ? PircPot.offOpacity : 1,
      quiet: _quiet,
      animated: _animated,
      stateSeconds: _msSince(now, _stateStart) / 1000.0,
      loopSeconds: _msSince(now, _loopStart) / 1000.0,
      expressionSeconds: _expression == null
          ? 0
          : _msSince(now, _expressionStart) / 1000.0,
    );
  }

  List<Offset> _currentEyePoints({required bool left, required Duration now}) {
    final from = left ? _leftFrom : _rightFrom;
    final target = left ? _leftTarget : _rightTarget;
    if (!_morphing) return target;
    final t = (_msSince(now, _morphStart) / _morphMs).clamp(0.0, 1.0);
    if (t >= 1) return target;
    final eased = PircMotion.eyeMorphCurve.transform(t);
    return lerpPotEyePoints(from, target, eased);
  }

  bool _allowsStateTransitions({
    required PotMood mood,
    required String? expression,
    required PotSurface surface,
    required PotMode mode,
    required bool quiet,
    required bool animated,
  }) {
    if (!animated || mode != PotMode.creature) return false;
    if (mood == PotMood.paused || mood == PotMood.off) return false;
    if (surface == PotSurface.history || quiet) return false;
    if (surface == PotSurface.group &&
        mood == PotMood.idle &&
        expression == null) {
      return false;
    }
    return true;
  }

  ({Offset offset, double scale}) _staticEyeGroup(
    PotMood mood,
    String? expression,
  ) {
    if (expression != null) {
      final config = PircPotGeometry.expressions[expression];
      return (offset: config?.eyesOffset ?? Offset.zero, scale: 1);
    }
    return switch (mood) {
      PotMood.received => (offset: const Offset(0, -3), scale: 1.14),
      PotMood.thinking => (offset: const Offset(-5, -3), scale: 1.0),
      PotMood.working => (offset: const Offset(0, 3), scale: 1.0),
      PotMood.waiting => (offset: const Offset(0, -7), scale: 1.0),
      PotMood.paused => (offset: const Offset(0, 2), scale: 1.0),
      PotMood.off => (offset: const Offset(0, 3), scale: 1.0),
      _ => (offset: Offset.zero, scale: 1.0),
    };
  }

  bool _groupHasAnimation() {
    if (!_animated ||
        _mode != PotMode.creature ||
        _surface == PotSurface.history ||
        _expression != null ||
        _quiet) {
      return false;
    }
    return _mood == PotMood.received || _mood == PotMood.thinking;
  }

  _GroupValue _currentGroup(Duration now) {
    if (_groupHasAnimation()) {
      if (_mood == PotMood.thinking) {
        final ms = _msSince(now, _loopStart);
        final period = PircMotion.think.inMilliseconds.toDouble();
        final p = _positiveMod(ms, period) / period;
        final offset = _offsetTrack(
          const <double>[0, .20, .26, .45, .51, .70, .76, .94, 1],
          const <Offset>[
            Offset(-5, -3),
            Offset(-5, -3),
            Offset(5, -4),
            Offset(5, -4),
            Offset(4, 3),
            Offset(4, 3),
            Offset(-4, 2),
            Offset(-4, 2),
            Offset(-5, -3),
          ],
          p,
          PircMotion.standardCurve,
        );
        return _GroupValue(offset, 1);
      }
      // Received: 450 ms spring, 0 % original -> 60 % up 4 scale 1.2 ->
      // 100 % up 3 scale 1.14, held at the end.
      final ms = _msSince(now, _stateStart);
      const reactMs = 450.0;
      if (ms < 270) {
        final u = PircMotion.springCurve.transform((ms / 270).clamp(0.0, 1.0));
        return _GroupValue(Offset(0, -4 * u), 1 + .2 * u);
      }
      if (ms < reactMs) {
        final u = PircMotion.springCurve.transform(
          ((ms - 270) / 180).clamp(0.0, 1.0),
        );
        return _GroupValue(Offset(0, -4 + u), 1.2 - .06 * u);
      }
      return const _GroupValue(Offset(0, -3), 1.14);
    }

    final target = _staticEyeGroup(_mood, _expression);
    if (_groupTransition) {
      final ms = _msSince(now, _groupTransitionStart);
      if (ms < _morphMs) {
        final u = PircMotion.eyeMorphCurve.transform(
          (ms / _morphMs).clamp(0.0, 1.0),
        );
        return _GroupValue(
          Offset.lerp(_groupFromOffset, target.offset, u)!,
          _groupFromScale + (target.scale - _groupFromScale) * u,
        );
      }
    }
    return _GroupValue(target.offset, target.scale);
  }

  (PotEyePose, PotEyePose) _currentEyeTransforms(Duration now) {
    // Expressions replace the state's eye transforms and loops.
    if (_expression != null) {
      if (!_animated) return (PotEyePose.identity, PotEyePose.identity);
      final ms = _msSince(now, _expressionStart);
      switch (_expression!) {
        case 'bean':
          final s = _blinkScale(
            ms,
            periodMs: 3000,
            delayMs: 0,
            baseScale: 1,
            keyframes: const <double>[0, .93, .96, 1],
            values: const <double>[1, 1, .08, 1],
            curve: Curves.ease,
          );
          return (PotEyePose(scaleY: s), PotEyePose(scaleY: s));
        case 'heart':
          final p = _positiveMod(ms, 900) / 900.0;
          final s = _track(
            const <double>[0, .4, 1],
            const <double>[1, 1.22, 1],
            p,
            PircMotion.springCurve,
          );
          return (
            PotEyePose(scaleX: s, scaleY: s),
            PotEyePose(scaleX: s, scaleY: s),
          );
        case 'star':
          PotEyePose star(int delayMs) {
            final local = ms - delayMs;
            if (local < 0) return PotEyePose.identity;
            final p = _positiveMod(local.toDouble(), 1600) / 1600.0;
            final s = _track(
              const <double>[0, .5, 1],
              const <double>[1, .7, 1],
              p,
              PircMotion.standardCurve,
            );
            final degrees = _track(
              const <double>[0, .5, 1],
              const <double>[0, 45, 0],
              p,
              PircMotion.standardCurve,
            );
            return PotEyePose(
              scaleX: s,
              scaleY: s,
              rotation: degrees * math.pi / 180,
            );
          }
          return (star(0), star(200));
        default:
          return (PotEyePose.identity, PotEyePose.identity);
      }
    }

    if (!_animated || !_canAnimateStateLoops()) {
      final base = _staticEyeScaleY(_mood, _quiet);
      return (PotEyePose(scaleY: base), PotEyePose(scaleY: base));
    }

    switch (_mood) {
      case PotMood.idle:
        if (!_naturalIdle) {
          return (PotEyePose.identity, PotEyePose.identity);
        }
        final s = _idleBlinkScale(now);
        return (PotEyePose(scaleY: s), PotEyePose(scaleY: s));
      case PotMood.working:
        final s = _workingBlinkScale(now);
        return (PotEyePose(scaleY: s), PotEyePose(scaleY: s));
      case PotMood.thinking:
        return (const PotEyePose(scaleY: .78), const PotEyePose(scaleY: .78));
      case PotMood.replying:
        if (_quiet) {
          return (const PotEyePose(scaleY: .55), const PotEyePose(scaleY: .55));
        }
        return (_talkScale(now, 0), _talkScale(now, 90));
      default:
        return (PotEyePose.identity, PotEyePose.identity);
    }
  }

  bool _canAnimateStateLoops() {
    if (!_animated ||
        _mode != PotMode.creature ||
        _surface == PotSurface.history) {
      return false;
    }
    if (_surface == PotSurface.group && _mood == PotMood.idle) return false;
    return true;
  }

  double _staticEyeScaleY(PotMood mood, bool quiet) {
    return switch (mood) {
      PotMood.thinking => .78,
      PotMood.working => .82,
      PotMood.replying => .55,
      _ => 1.0,
    };
  }

  double _idleBlinkScale(Duration now) {
    final period = _idleBlinkPeriodMs();
    final delay = _idleBlinkDelayMs(period);
    final elapsed = _msSince(now, _loopStart);
    if (elapsed < delay) return 1;
    final since = elapsed - delay;
    final cycle = (since / period).floor();
    final p = (since - cycle * period) / period;
    var value = _track(
      const <double>[0, .93, .96, 1],
      const <double>[1, 1, .08, 1],
      p,
      Curves.ease,
    );
    if (_hasDoubleBlink && cycle >= 1 && p < .03) {
      final dip = _track(
        const <double>[0, .015, .03],
        const <double>[1, .08, 1],
        p,
        Curves.ease,
      );
      value = math.min(value, dip);
    }
    return value;
  }

  double _workingBlinkScale(Duration now) {
    final period = PircMotion.blinkWorking.inMilliseconds.toDouble();
    final delay = _seedUnit(_phaseSeed, 13) * period;
    final ms = _msSince(now, _loopStart);
    return _blinkScale(
      ms,
      periodMs: period,
      delayMs: delay,
      baseScale: .82,
      keyframes: const <double>[0, .93, .96, 1],
      values: const <double>[.82, .82, .08, .82],
      curve: Curves.ease,
    );
  }

  double _blinkScale(
    double ms, {
    required double periodMs,
    required double delayMs,
    required double baseScale,
    required List<double> keyframes,
    required List<double> values,
    required Curve curve,
  }) {
    if (ms < delayMs) return baseScale;
    final p = _positiveMod(ms - delayMs, periodMs) / periodMs;
    return _track(keyframes, values, p, curve);
  }

  PotEyePose _talkScale(Duration now, int delayMs) {
    final ms = _msSince(now, _loopStart) - delayMs;
    if (ms < 0) return PotEyePose.identity;
    final p = _positiveMod(ms, 900) / 900.0;
    final s = _track(
      const <double>[0, .5, 1],
      const <double>[1, .55, 1],
      p,
      Curves.easeInOut,
    );
    return PotEyePose(scaleY: s);
  }

  double _idleBlinkPeriodMs() {
    if (_phaseSeed == 0) return PircMotion.blink.inMilliseconds.toDouble();
    return 4000 + 5000 * _seedUnit(_phaseSeed, 11);
  }

  double _idleBlinkDelayMs(double period) {
    if (_phaseSeed == 0) return 0;
    return _seedUnit(_phaseSeed, 12) * period * .5;
  }

  bool get _hasDoubleBlink =>
      _phaseSeed != 0 &&
      _seedUnit(_phaseSeed, 21) < PircMotion.doubleBlinkChance;

  (double, double, double, double) _spiralState(Duration now) {
    if (_expression != 'dizzy') {
      return (0, 0, 0, 0);
    }
    if (!_animated) {
      return (1, 1, 0, 0);
    }
    final ms = _msSince(now, _expressionStart);
    final opacity = (ms / 120).clamp(0.0, 1.0);
    final scale = ms >= 320
        ? 1.0
        : .2 +
              .8 * PircMotion.springCurve.transform((ms / 320).clamp(0.0, 1.0));
    final rotation = ms / 1100 * math.pi * 2;
    return (opacity, scale, rotation, rotation);
  }

  _BodyValue _currentBody(Duration now) {
    if (_mode != PotMode.creature || _surface == PotSurface.history) {
      return _BodyValue.identity;
    }
    if (_expression != null) {
      return _expressionBody(now);
    }
    if (_animated) {
      final received = _currentReceivedBody(now);
      if (received != null) return received;
    }
    switch (_mood) {
      case PotMood.idle:
        if (!_animated) return _BodyValue.identity;
        return _idleSpecialBody(now);
      case PotMood.replying:
        if (!_animated || _quiet) return _BodyValue.identity;
        final ms = _msSince(now, _loopStart);
        final p = _positiveMod(ms, 900) / 900.0;
        final y = _track(
          const <double>[0, .5, 1],
          const <double>[0, -2, 0],
          p,
          Curves.easeInOut,
        );
        return _BodyValue(offset: Offset(0, y));
      case PotMood.working:
        if (!_animated) return _BodyValue.identity;
        final ms = _msSince(now, _loopStart);
        final period = PircMotion.breathe.inMilliseconds.toDouble();
        final p = _positiveMod(ms, period) / period;
        final u = _track(
          const <double>[0, .5, 1],
          const <double>[0, 1, 0],
          p,
          Curves.easeInOut,
        );
        return _BodyValue(scaleX: 1 + .045 * u, scaleY: 1 + .035 * u);
      case PotMood.waiting:
        if (!_animated || _quiet) return _BodyValue.identity;
        final ms = _msSince(now, _loopStart);
        final period = PircMotion.nudge.inMilliseconds.toDouble();
        final p = _positiveMod(ms, period) / period;
        final y = _track(
          const <double>[0, .80, .86, .92, 1],
          const <double>[0, 0, -3, 0, 0],
          p,
          Curves.easeInOut,
        );
        return _BodyValue(offset: Offset(0, y));
      default:
        return _BodyValue.identity;
    }
  }

  _BodyValue _expressionBody(Duration now) {
    final expr = _expression!;
    if (!_animated) {
      return switch (expr) {
        'question' => _BodyValue(rotation: -7 * math.pi / 180),
        'puzzled' => _BodyValue(rotation: -9 * math.pi / 180),
        'wink' => _BodyValue(rotation: 5 * math.pi / 180),
        _ => _BodyValue.identity,
      };
    }
    final ms = _msSince(now, _expressionStart);
    switch (expr) {
      case 'question':
        final p = _positiveMod(ms, 1800) / 1800.0;
        final deg = _track(
          const <double>[0, .5, 1],
          const <double>[-7, -3, -7],
          p,
          PircMotion.standardCurve,
        );
        return _BodyValue(rotation: deg * math.pi / 180);
      case 'puzzled':
        final p = _positiveMod(ms, 2400) / 2400.0;
        final deg = _track(
          const <double>[0, .5, 1],
          const <double>[-9, -5, -9],
          p,
          PircMotion.standardCurve,
        );
        return _BodyValue(rotation: deg * math.pi / 180);
      case 'exclaim':
        final p = _positiveMod(ms, 1800) / 1800.0;
        final y = _track(
          const <double>[0, .10, .30, 1],
          const <double>[0, -6, 0, 0],
          p,
          PircMotion.springCurve,
        );
        final s = _track(
          const <double>[0, .10, .30, 1],
          const <double>[0, 1, 0, 0],
          p,
          PircMotion.springCurve,
        );
        return _BodyValue(
          offset: Offset(0, y),
          scaleX: 1 + .03 * s,
          scaleY: 1 - .03 * s,
        );
      case 'dizzy':
        final p = _positiveMod(ms, 1400) / 1400.0;
        final deg = _track(
          const <double>[0, .5, 1],
          const <double>[-6, 6, -6],
          p,
          Curves.easeInOut,
        );
        return _BodyValue(rotation: deg * math.pi / 180);
      case 'happy':
        final p = _positiveMod(ms, 700) / 700.0;
        final y = _track(
          const <double>[0, .5, 1],
          const <double>[0, -2, 0],
          p,
          Curves.easeInOut,
        );
        return _BodyValue(offset: Offset(0, y));
      case 'wink':
        return _BodyValue(rotation: 5 * math.pi / 180);
      case 'sleep':
        final p = _positiveMod(ms, 3600) / 3600.0;
        final u = _track(
          const <double>[0, .5, 1],
          const <double>[0, 1, 0],
          p,
          Curves.easeInOut,
        );
        return _BodyValue(scaleX: 1 + .045 * u, scaleY: 1 + .035 * u);
      case 'strain':
        final p = _positiveMod(ms, 500) / 500.0;
        final u = _track(
          const <double>[0, .5, 1],
          const <double>[0, 1, 0],
          p,
          Curves.easeInOut,
        );
        return _BodyValue(scaleX: 1 + .05 * u, scaleY: 1 - .07 * u);
      default:
        return _BodyValue.identity;
    }
  }

  _BodyValue? _currentReceivedBody(Duration now) {
    if (_mood != PotMood.received) return null;
    final ms = _msSince(now, _stateStart);
    if (_shapeId == 'pudding') {
      if (_expression != null) return null;
      if (ms >= 600) return _BodyValue.identity;
      final p = (ms / 600).clamp(0.0, 1.0);
      final deg = _track(
        const <double>[0, .20, .45, .70, 1],
        const <double>[0, -6, 5, -2, 0],
        p,
        Curves.easeOut,
      );
      return _BodyValue(skewX: deg * math.pi / 180);
    }
    if (_quiet) return null;
    if (ms >= 450) return _BodyValue.identity;
    if (ms < 180) {
      final u = PircMotion.springCurve.transform((ms / 180).clamp(0.0, 1.0));
      return _BodyValue(
        offset: Offset(0, -5 * u),
        scaleX: 1 + .03 * u,
        scaleY: 1 - .03 * u,
      );
    }
    final u = PircMotion.springCurve.transform(
      ((ms - 180) / 270).clamp(0.0, 1.0),
    );
    return _BodyValue(
      offset: Offset(0, -5 * (1 - u)),
      scaleX: 1.03 - .03 * u,
      scaleY: .97 + .03 * u,
    );
  }

  _BodyValue _idleSpecialBody(Duration now) {
    if (!_specialIdleAllowed()) return _BodyValue.identity;
    switch (_shapeId) {
      case 'ghost':
        final p = _delayedProgress(now, 3200, 35);
        if (p == null) return _BodyValue.identity;
        final y = _track(
          const <double>[0, .5, 1],
          const <double>[0, -4, 0],
          p,
          Curves.easeInOut,
        );
        return _BodyValue(offset: Offset(0, y));
      case 'gummy':
        final p = _delayedProgress(now, 3000, 36);
        if (p == null) return _BodyValue.identity;
        final u = _track(
          const <double>[0, .5, 1],
          const <double>[0, 1, 0],
          p,
          Curves.easeInOut,
        );
        final deg = _track(
          const <double>[0, .5, 1],
          const <double>[0, 2, 0],
          p,
          Curves.easeInOut,
        );
        return _BodyValue(
          scaleX: 1 + .04 * u,
          scaleY: 1 - .04 * u,
          rotation: deg * math.pi / 180,
        );
      case 'slime':
        final p = _delayedProgress(now, 3600, 37);
        if (p == null) return _BodyValue.identity;
        final sx = _track(
          const <double>[0, .70, .80, .90, 1],
          const <double>[1, 1, 1.07, .97, 1],
          p,
          Curves.easeInOut,
        );
        final sy = _track(
          const <double>[0, .70, .80, .90, 1],
          const <double>[1, 1, .92, 1.04, 1],
          p,
          Curves.easeInOut,
        );
        return _BodyValue(scaleX: sx, scaleY: sy);
      case 'pudding':
        final p = _delayedProgress(now, 4000, 38);
        if (p == null) return _BodyValue.identity;
        final deg = _track(
          const <double>[0, .75, .80, .85, .90, .95, 1],
          const <double>[0, 0, -5, 4, -2, 1, 0],
          p,
          Curves.easeInOut,
        );
        return _BodyValue(skewX: deg * math.pi / 180);
      default:
        return _BodyValue.identity;
    }
  }

  List<PotPartPose> _identityParts() {
    final count = PircPotGeometry.shapesById[_shapeId]?.parts.length ?? 0;
    return List<PotPartPose>.filled(count, PotPartPose.identity);
  }

  List<PotPartPose> _currentParts(Duration now) {
    final shape = PircPotGeometry.shapesById[_shapeId];
    final count = shape?.parts.length ?? 0;
    if (count == 0) return const <PotPartPose>[];
    final result = List<PotPartPose>.filled(count, PotPartPose.identity);
    if (_mode != PotMode.creature || _surface == PotSurface.history) {
      return result;
    }

    // Received reactions for cat ears, sprout leaves and pudding are allowed
    // once even in the quiet list; other received motion is not.
    if (_mood == PotMood.received &&
        _expression == null &&
        _animated &&
        _diameter >= 28 &&
        (_shapeId == 'cat' || _shapeId == 'sprout')) {
      final ms = _msSince(now, _stateStart);
      double y = 0;
      if (ms < 180) {
        y = -4 * PircMotion.springCurve.transform((ms / 180).clamp(0.0, 1.0));
      } else if (ms < 450) {
        y =
            -4 *
            (1 -
                PircMotion.springCurve.transform(
                  ((ms - 180) / 270).clamp(0.0, 1.0),
                ));
      }
      final pose = PotPartPose(translation: Offset(0, y));
      return List<PotPartPose>.filled(count, pose);
    }

    if (_mood != PotMood.idle || !_specialIdleAllowed()) {
      return result;
    }

    switch (_shapeId) {
      case 'sprout':
        final p = _delayedProgress(now, 3600, 31);
        if (p == null) return result;
        final leftDeg = _track(
          const <double>[0, .5, 1],
          const <double>[0, -9, 0],
          p,
          Curves.easeInOut,
        );
        final rightDeg = _track(
          const <double>[0, .5, 1],
          const <double>[0, 9, 0],
          p,
          Curves.easeInOut,
        );
        if (count >= 1) {
          result[0] = PotPartPose(rotation: leftDeg * math.pi / 180);
        }
        if (count >= 2) {
          result[1] = PotPartPose(rotation: rightDeg * math.pi / 180);
        }
        return result;
      case 'apple':
        if (count >= 2) {
          final p = _delayedProgress(now, 3000, 33);
          if (p != null) {
            final deg = _track(
              const <double>[0, .5, 1],
              const <double>[0, 9, 0],
              p,
              Curves.easeInOut,
            );
            result[1] = PotPartPose(rotation: deg * math.pi / 180);
          }
        }
        return result;
      case 'cat':
        if (count >= 2) {
          final p = _delayedProgress(now, 4200, 34);
          if (p != null) {
            final deg = _track(
              const <double>[0, .86, .89, .92, .95, .98, 1],
              const <double>[0, 0, -16, 0, -10, 0, 0],
              p,
              Curves.ease,
            );
            result[1] = PotPartPose(rotation: deg * math.pi / 180);
          }
        }
        return result;
      default:
        return result;
    }
  }

  bool _specialIdleAllowed() {
    return _animated &&
        _naturalIdle &&
        _mode == PotMode.creature &&
        _surface != PotSurface.history &&
        _surface != PotSurface.group &&
        !_quiet &&
        _diameter >= 28;
  }

  double? _delayedProgress(Duration now, double periodMs, int channel) {
    final delay = _seedUnit(_phaseSeed, channel) * periodMs;
    final ms = _msSince(now, _loopStart) - delay;
    if (ms < 0) return null;
    return (ms % periodMs) / periodMs;
  }

  // ---------------------------------------------------------------------------
  // Ticker / wake scheduling
  // ---------------------------------------------------------------------------

  ({bool ticker, Duration? wake}) _timingAt(Duration now) {
    if (!_configured || !_animated) {
      return (ticker: false, wake: null);
    }
    if (_mode != PotMode.creature) {
      // Solid and image avatars are static except an animated typing badge.
      if (_surface != PotSurface.history && _badge == PotBadge.typing) {
        return (ticker: true, wake: null);
      }
      return (ticker: false, wake: null);
    }
    if (_surface == PotSurface.history) {
      return (ticker: false, wake: null);
    }

    if (_morphing && _msSince(now, _morphStart) < _morphMs) {
      return (ticker: true, wake: null);
    }
    if (_groupTransition && _msSince(now, _groupTransitionStart) < _morphMs) {
      return (ticker: true, wake: null);
    }

    if (_expression != null) {
      switch (_expression) {
        case 'wink':
        case 'meh':
          return (ticker: false, wake: null);
        default:
          return (ticker: true, wake: null);
      }
    }

    switch (_mood) {
      case PotMood.idle:
        if (_surface == PotSurface.group) {
          return (ticker: false, wake: null);
        }
        final blink = _naturalIdle;
        final special = _specialIdleAllowed();
        if (!blink && !special) return (ticker: false, wake: null);
        if (special &&
            (_shapeId == 'ghost' ||
                _shapeId == 'gummy' ||
                _shapeId == 'sprout' ||
                _shapeId == 'apple')) {
          return (ticker: true, wake: null);
        }
        final inBlink = blink && _inIdleBlinkWindow(now);
        final inSpecial = special && _inSparseSpecialWindow(now);
        if (inBlink || inSpecial) return (ticker: true, wake: null);
        Duration? wake;
        if (blink) {
          wake = _minWake(wake, _nextIdleBlinkStart(now));
        }
        if (special) {
          wake = _minWake(wake, _nextSparseSpecialStart(now));
        }
        return (ticker: false, wake: wake);
      case PotMood.received:
        double duration = 0;
        if (_shapeId == 'pudding') {
          duration = 600;
        } else if (!_quiet) {
          duration = 450;
        } else if ((_shapeId == 'cat' || _shapeId == 'sprout') &&
            _diameter >= 28) {
          duration = 450;
        }
        final active = duration > 0 && _msSince(now, _stateStart) < duration;
        return (ticker: active, wake: null);
      case PotMood.thinking:
      case PotMood.replying:
      case PotMood.waiting:
        return (ticker: !_quiet, wake: null);
      case PotMood.working:
        return (ticker: true, wake: null);
      case PotMood.done:
      case PotMood.paused:
      case PotMood.off:
        return (ticker: false, wake: null);
    }
  }

  bool _inIdleBlinkWindow(Duration now) {
    final period = _idleBlinkPeriodMs();
    final delay = _idleBlinkDelayMs(period);
    final elapsed = _msSince(now, _loopStart);
    if (elapsed < delay) return false;
    final since = elapsed - delay;
    final cycle = (since / period).floor();
    final p = (since - cycle * period) / period;
    if (p >= .93) return true;
    return _hasDoubleBlink && cycle >= 1 && p < .03;
  }

  Duration? _nextIdleBlinkStart(Duration now) {
    final period = _idleBlinkPeriodMs();
    final delay = _idleBlinkDelayMs(period);
    final elapsed = _msSince(now, _loopStart);
    if (elapsed < delay) {
      final wait = delay + .93 * period - elapsed;
      return Duration(milliseconds: math.max(1, wait.ceil()));
    }
    final since = elapsed - delay;
    final cycle = (since / period).floor();
    final p = (since - cycle * period) / period;
    if (p < .93) {
      final wait = (.93 - p) * period;
      return Duration(milliseconds: math.max(1, wait.ceil()));
    }
    // Currently in the primary blink; the secondary (if any) starts next cycle.
    final wait = (1 - p) * period + (_hasDoubleBlink ? 0 : .93 * period);
    return Duration(milliseconds: math.max(1, wait.ceil()));
  }

  ({double period, int channel, double start})? _sparseSpecial() {
    return switch (_shapeId) {
      'cat' => (period: 4200.0, channel: 34, start: .86),
      'slime' => (period: 3600.0, channel: 37, start: .70),
      'pudding' => (period: 4000.0, channel: 38, start: .75),
      _ => null,
    };
  }

  bool _inSparseSpecialWindow(Duration now) {
    final config = _sparseSpecial();
    if (config == null) return false;
    final delay = _seedUnit(_phaseSeed, config.channel) * config.period;
    final ms = _msSince(now, _loopStart) - delay;
    if (ms < 0) return false;
    final p = (ms % config.period) / config.period;
    return p >= config.start;
  }

  Duration? _nextSparseSpecialStart(Duration now) {
    final config = _sparseSpecial();
    if (config == null) return null;
    final delay = _seedUnit(_phaseSeed, config.channel) * config.period;
    final elapsed = _msSince(now, _loopStart);
    if (elapsed < delay) {
      final wait = delay + config.start * config.period - elapsed;
      return Duration(milliseconds: math.max(1, wait.ceil()));
    }
    final ms = elapsed - delay;
    final p = (ms % config.period) / config.period;
    if (p >= config.start) return null;
    final wait = (config.start - p) * config.period;
    return Duration(milliseconds: math.max(1, wait.ceil()));
  }

  Duration? _minWake(Duration? a, Duration? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a <= b ? a : b;
  }

  // ---------------------------------------------------------------------------
  // Deterministic math helpers
  // ---------------------------------------------------------------------------

  static double _msSince(Duration now, Duration start) =>
      (now - start).inMicroseconds / 1000.0;

  static double _positiveMod(double value, double modulus) {
    final result = value % modulus;
    return result < 0 ? result + modulus : result;
  }

  static double _track(
    List<double> times,
    List<double> values,
    double t,
    Curve curve,
  ) {
    if (t <= times.first) return values.first;
    if (t >= times.last) return values.last;
    for (var i = 0; i < times.length - 1; i++) {
      if (t <= times[i + 1]) {
        final span = times[i + 1] - times[i];
        final local = span <= 0 ? 1.0 : (t - times[i]) / span;
        final u = curve.transform(local.clamp(0.0, 1.0));
        return values[i] + (values[i + 1] - values[i]) * u;
      }
    }
    return values.last;
  }

  static Offset _offsetTrack(
    List<double> times,
    List<Offset> values,
    double t,
    Curve curve,
  ) {
    if (t <= times.first) return values.first;
    if (t >= times.last) return values.last;
    for (var i = 0; i < times.length - 1; i++) {
      if (t <= times[i + 1]) {
        final span = times[i + 1] - times[i];
        final local = span <= 0 ? 1.0 : (t - times[i]) / span;
        final u = curve.transform(local.clamp(0.0, 1.0));
        return Offset.lerp(values[i], values[i + 1], u)!;
      }
    }
    return values.last;
  }

  /// Deterministic per-pot phase in [0, 1). Seed 0 keeps every phase at zero
  /// so tests can use exact prototype keyframes.
  static double _seedUnit(int seed, int channel) {
    if (seed == 0) return 0.0;
    var x =
        ((seed & 0xFFFFFFFF) * 0x9E3779B1 + channel * 0x85EBCA6B + 0xC2B2AE35) &
        0xFFFFFFFF;
    x ^= x >>> 15;
    x = (x * 0x2C1B3C6D) & 0xFFFFFFFF;
    x ^= x >>> 12;
    x = (x * 0x297A2D39) & 0xFFFFFFFF;
    x ^= x >>> 15;
    return (x & 0xFFFFFF) / 0x1000000;
  }
}
