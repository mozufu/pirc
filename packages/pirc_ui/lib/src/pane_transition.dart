part of 'adaptive_scaffold.dart';

/// Which way the active pane transition is moving.
///
/// `forward` moves toward the open content; `back` moves toward the list or
/// the previous content destination. [PircPaneController.progress] always
/// advances from 0 to 1 along this direction.
enum PircPaneDirection { forward, back }

/// Where a pane transition currently is.
enum PircPanePhase {
  /// No transition is running and a gesture is not in progress.
  idle,

  /// Entering or pushing content (forward).
  forward,

  /// Leaving or popping content (back).
  back,

  /// A back gesture or predictive-back event is moving the pane; progress is
  /// controlled by the caller.
  dragging,

  /// A back gesture ended below its threshold and is returning to the
  /// current content.
  cancelling,
}

/// Endpoint roles for a visible avatar rectangle (plan F §6.1).
///
/// A [PircPaneAnchor] carries the same pot identity across the list, the
/// conversation header and the profile screen. An avatar flight can read the
/// current global rectangle for any visible role from
/// [PircPaneController.anchorRect].
enum PircPaneAnchorRole {
  /// The pot avatar in a list row.
  list,

  /// The pot avatar in a conversation header.
  header,

  /// The pot avatar on the profile screen.
  profile,

  /// The pot avatar or preview in the appearance editor.
  appearance,
}

/// Stable keys for pane transition widgets used by tests and host screens.
abstract final class PircPaneKeys {
  /// The scrim painted over the page below the entering content.
  static const scrim = ValueKey('pane-scrim');

  /// The single avatar flight overlay drawn between visible pane anchors.
  static const flight = ValueKey('pane-flight');
}

/// Lets a host app drive the pane back transition from predictive-back
/// platform events and read its progress and avatar anchors.
///
/// The app owns this controller: create one, pass it to
/// [AdaptiveScaffold.paneController], and dispose it when the app is done.
/// The scaffold attaches while it is mounted. Listeners are notified whenever
/// [progress], [direction] or [phase] changes.
class PircPaneController extends ChangeNotifier {
  _PircPaneHost? _host;
  PircPaneDirection _direction = PircPaneDirection.forward;
  PircPanePhase _phase = PircPanePhase.idle;
  double _progress = 1;

  /// Current transition progress from 0 to 1 along [direction].
  ///
  /// On an enter or push this runs 0 → 1; on a back gesture, exit or
  /// predictive back it runs 0 → 1 as the content leaves. When [phase] is
  /// [PircPanePhase.cancelling] it runs back toward 0.
  double get progress => _progress;

  /// Direction of the current (or last completed) transition.
  ///
  /// For avatar movement between existing endpoint anchors, interpolate from
  /// the source role ([PircPaneAnchorRole.list] when entering) to the
  /// destination role ([PircPaneAnchorRole.header] or
  /// [PircPaneAnchorRole.profile]) at [progress]; on a back transition the
  /// endpoints are reversed, and [isCancelling] asks for retraction to the
  /// source. [anchorRect] returns the currently visible endpoint rectangles.
  PircPaneDirection get direction => _direction;

  /// Current transition phase.
  PircPanePhase get phase => _phase;

  /// Whether the pane is settled.
  bool get isIdle => _phase == PircPanePhase.idle;

  /// Whether a predictive-back or finger back gesture currently controls
  /// the pane.
  bool get isBackGestureActive => _phase == PircPanePhase.dragging;

  /// Whether a cancelled back gesture is returning to the current content.
  bool get isCancelling => _phase == PircPanePhase.cancelling;

  /// Begins a predictive-back takeover at the current content.
  ///
  /// Returns false when the scaffold is detached, cannot go back, has no open
  /// content, or is already handling a back gesture/commit. On success the
  /// pane enters [PircPanePhase.dragging] at [progress] 0 and the app may feed
  /// per-frame progress through [updateBack]. Does not change navigation.
  ///
  /// A lazy [AdaptiveScaffold.backPreview] is built here when the back
  /// destination is not the list, and is adopted on a matching commit.
  bool beginBack() => _host?.paneBeginBack() ?? false;

  /// Sets how far a back gesture has moved, from 0 (content at rest) to 1
  /// (content fully backed out). For direct predictive-back events no local
  /// threshold is applied; call [commitBack] or [cancelBack] when the system
  /// decides.
  void updateBack(double progress) {
    _host?.paneUpdateBack(progress);
  }

  /// Cancels a running back gesture and returns to the open content without
  /// invoking [AdaptiveScaffold.onBack].
  void cancelBack() {
    _host?.paneCancelBack();
  }

  /// Commits a running back gesture from any progress (no threshold), calls
  /// [AdaptiveScaffold.onBack] once, and finishes the exit. Repeated calls
  /// during the same gesture are ignored.
  void commitBack() {
    _host?.paneCommitBack();
  }

  /// The current global rectangle (logical pixels) of the visible anchor
  /// identified by [potId] and [role], or null when no such anchor is mounted
  /// and painted.
  ///
  /// Wire existing avatars with [PircPaneAnchor] using the same [potId] and
  /// [PircPaneAnchorRole.list], [PircPaneAnchorRole.header] or
  /// [PircPaneAnchorRole.profile] or [PircPaneAnchorRole.appearance].
  /// Hidden/offstage panes, fully occluded full-page overlays, hidden tabs and
  /// completely off-screen anchors return null; a visible back-preview
  /// destination is included so its endpoint rect can be used before commit.
  Rect? anchorRect({required String potId, required PircPaneAnchorRole role}) =>
      _host?.paneAnchorRect(potId, role);

  void _attach(_PircPaneHost? host) {
    _host = host;
  }

  void _sync({
    required PircPaneDirection direction,
    required PircPanePhase phase,
    required double progress,
  }) {
    if (_direction == direction && _phase == phase && _progress == progress) {
      return;
    }
    _direction = direction;
    _phase = phase;
    _progress = progress;
    notifyListeners();
  }
}

abstract interface class _PircPaneHost {
  bool paneBeginBack();
  void paneUpdateBack(double progress);
  void paneCancelBack();
  void paneCommitBack();
  Rect? paneAnchorRect(String potId, PircPaneAnchorRole role);
}

/// Marks a visible avatar endpoint for [PircPaneController.anchorRect] and
/// the avatar flight overlay.
///
/// Wrap the existing avatar widget with the pot's [potId] and the endpoint's
/// [role]. The anchor adds no layout of its own; the rect comes from the
/// child's render box. Only anchors under a painted, visible pane layer are
/// returned, in global logical pixels.
///
/// During a pane transition with avatar movement on, the source and
/// destination anchors for the flying pot hide their own image and semantics
/// while the scaffold paints one flight copy. The flight shuttle follows the
/// destination state. Supply [flightBuilder] when the child cannot be reused
/// as a separate shuttle (for example when it carries a key); an unkeyed
/// child is used directly, and a keyed childless `SizedBox` is cloned as a
/// simple placeholder. Other keyed children skip the flight.
class PircPaneAnchor extends StatefulWidget {
  const PircPaneAnchor({
    super.key,
    required this.potId,
    required this.role,
    required this.child,
    this.flightBuilder,
  });

  final String potId;
  final PircPaneAnchorRole role;
  final Widget child;

  /// Builds the shuttle painted while this endpoint is part of an avatar
  /// flight. Null reuses an unkeyed [child], or clones a keyed childless
  /// `SizedBox` as a simple placeholder.
  final WidgetBuilder? flightBuilder;

  @override
  State<PircPaneAnchor> createState() => _PircPaneAnchorState();
}

class _PircPaneAnchorState extends State<PircPaneAnchor> {
  _PircPaneAnchorRegistry? _registry;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = context
        .dependOnInheritedWidgetOfExactType<_PircPaneAnchorScope>();
    if (scope?.registry != _registry) {
      _registry?.remove(this);
      _registry = scope?.registry;
      _registry?.add(this);
    }
  }

  @override
  void dispose() {
    _registry?.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final flight = context
        .dependOnInheritedWidgetOfExactType<_PircPaneFlightScope>()
        ?.flight;
    final hidden = flight?.hides(widget.potId, widget.role) ?? false;
    return ExcludeSemantics(
      excluding: hidden,
      child: Opacity(opacity: hidden ? 0 : 1, child: widget.child),
    );
  }
}

class _PircPaneAnchorRegistry {
  final Set<_PircPaneAnchorState> _anchors = <_PircPaneAnchorState>{};

  void add(_PircPaneAnchorState anchor) => _anchors.add(anchor);

  void remove(_PircPaneAnchorState anchor) => _anchors.remove(anchor);

  Rect? _rectOf(_PircPaneAnchorState anchor) {
    if (!anchor.mounted || !_isPainted(anchor)) return null;
    final box = anchor.context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    if (box.size.width <= 0 || box.size.height <= 0) return null;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if (_isClippedOutByViewport(box, rect)) return null;
    return rect;
  }

  Rect? rectFor(String potId, PircPaneAnchorRole role) {
    for (final anchor in _anchors) {
      if (!anchor.mounted ||
          anchor.widget.potId != potId ||
          anchor.widget.role != role) {
        continue;
      }
      final rect = _rectOf(anchor);
      if (rect != null) return rect;
    }
    return null;
  }

  /// All currently painted, unclipped avatar anchors for transition start
  /// snapshots and flight destination matching.
  List<_PaneAnchorSnapshot> snapshotVisible() {
    final result = <_PaneAnchorSnapshot>[];
    for (final anchor in _anchors) {
      if (!anchor.mounted) continue;
      final rect = _rectOf(anchor);
      if (rect == null) continue;
      result.add(
        _PaneAnchorSnapshot(
          potId: anchor.widget.potId,
          role: anchor.widget.role,
          rect: rect,
          anchor: anchor,
        ),
      );
    }
    return result;
  }

  /// Scroll caches keep rows mounted outside the list's local viewport. An
  /// anchor entirely outside any enclosing scroll viewport is not visible;
  /// pane transforms during a transition are intentionally not treated as
  /// clipping so both flight endpoints remain available while off display.
  bool _isClippedOutByViewport(RenderBox box, Rect rect) {
    RenderObject? node = box;
    while (node != null) {
      if (node is RenderAbstractViewport) {
        final RenderObject viewportObject = node;
        if (viewportObject is RenderBox &&
            viewportObject.attached &&
            viewportObject.hasSize) {
          final viewport =
              viewportObject.localToGlobal(Offset.zero) & viewportObject.size;
          final visible = rect.intersect(viewport);
          if (visible.width <= 0 || visible.height <= 0) return true;
        }
      }
      node = node.parent;
    }
    return false;
  }

  bool _isPainted(_PircPaneAnchorState anchor) {
    var painted = true;
    anchor.context.visitAncestorElements((element) {
      final widget = element.widget;
      if (widget is _PircPaneVisibility && !widget.visible) {
        painted = false;
        return false;
      }
      if (widget is Offstage && widget.offstage) {
        painted = false;
        return false;
      }
      if (widget is Visibility && !widget.visible) {
        painted = false;
        return false;
      }
      return true;
    });
    return painted;
  }
}

class _PircPaneAnchorScope extends InheritedWidget {
  const _PircPaneAnchorScope({required this.registry, required super.child});

  final _PircPaneAnchorRegistry registry;

  @override
  bool updateShouldNotify(_PircPaneAnchorScope oldWidget) =>
      oldWidget.registry != registry;
}

class _PircPaneFlightScope extends InheritedWidget {
  const _PircPaneFlightScope({required this.flight, required super.child});

  final _ActivePaneFlight? flight;

  @override
  bool updateShouldNotify(_PircPaneFlightScope oldWidget) =>
      oldWidget.flight != flight;
}

class _PircPaneVisibility extends InheritedWidget {
  const _PircPaneVisibility({required this.visible, required super.child});

  final bool visible;

  @override
  bool updateShouldNotify(_PircPaneVisibility oldWidget) =>
      oldWidget.visible != visible;
}
