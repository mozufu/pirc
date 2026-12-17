import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'motion.dart';
import 'theme.dart';
import 'tokens.g.dart';

part 'pane_transition.dart';
part 'pane_edge_gesture.dart';

/// The base content identity (no open item). Content identities never equal
/// this object because they come from widget keys or runtime types.
final Object _basePaneIdentity = Object();

/// The identity used to decide whether a content change is a real pane
/// switch. The content's own key is authoritative (including composite keys
/// used by activity destinations); an unkeyed widget falls back to its type.
Object _paneIdentityOf(Widget? content) =>
    content == null ? _basePaneIdentity : content.key ?? content.runtimeType;

class _PaneEntry {
  _PaneEntry({required this.identity, required this.widget})
    : globalKey = GlobalKey(debugLabel: 'pane content');

  final Object identity;
  final GlobalKey globalKey;
  Widget widget;
}

/// The four window layouts (plans/client.md, Design system and layouts).
/// They are chosen by available width, never by device type.
enum PircLayout {
  /// < 600: one screen and a bottom tab bar.
  compact,

  /// 600–899: tab rail and one pane; opening an item replaces the list, info
  /// slides in from the right.
  portrait,

  /// 900–1199: tab rail, list and content; the side pane replaces content.
  landscape,

  /// ≥ 1200: tab rail, list, content and an optional side pane.
  desktop;

  static PircLayout forWidth(double width) => width >= PircBreakpoints.desktop
      ? desktop
      : width >= PircBreakpoints.landscape
      ? landscape
      : width >= PircBreakpoints.portrait
      ? portrait
      : compact;

  double get railWidth => switch (this) {
    compact => 0,
    portrait || landscape => 76,
    desktop => PircSize.railWidth,
  };

  double get listWidth => switch (this) {
    landscape => 320,
    desktop => 340,
    compact || portrait => double.infinity,
  };

  /// Width of the side pane where it sits beside or over the content.
  double get sideWidth => switch (this) {
    portrait => 440,
    desktop => 400,
    compact || landscape => double.infinity,
  };
}

class PircDestination {
  const PircDestination({
    required this.icon,
    required this.label,
    this.selectedIcon,
    this.badge,
  });

  final IconData icon;
  final IconData? selectedIcon;
  final String label;

  /// Unread count shown on the tab (yellow); null or 0 hides it.
  final int? badge;
}

/// The app frame: tab bar or rail, a list pane, a content pane and an
/// optional side pane, arranged by [PircLayout].
///
/// [list], [content] and [side] keep their state when the layout changes:
/// each lives under a [GlobalKey] owned by this widget, so a resize moves the
/// subtree instead of rebuilding it, and a pane that is not visible in the
/// current layout stays mounted offstage.
///
/// Opening or closing [content] plays the shared pane transition (push with
/// the list retreating at compact and portrait widths, a local cross-fade at
/// landscape and desktop widths). The content's [Widget.key] identifies it;
/// rebuilding the same key updates it in place. A replaced content widget
/// stays mounted until its transition finishes, inert to input, focus and
/// semantics.
class AdaptiveScaffold extends StatefulWidget {
  const AdaptiveScaffold({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.list,
    this.content,
    this.side,
    this.placeholder,
    this.contentMaxWidth = 760,
    this.trailing,
    this.sideFullPage = false,
    this.onSideDismiss,
    this.canGoBack = false,
    this.onBack,
    this.backPreview,
    this.paneController,
  });

  final List<PircDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  /// The tab's list (conversations, sessions, …).
  final Widget list;

  /// The open item, if any.
  final Widget? content;

  /// Information or tools about the open item, if shown.
  final Widget? side;

  /// Shown in the content area of wide layouts when nothing is open.
  final Widget? placeholder;

  /// Reading width of the content (760 for conversations, 720 for settings).
  final double contentMaxWidth;

  /// Shown at the end of the rail (for example a settings button).
  final Widget? trailing;

  /// Rule C (panels, results, the task sheet): below 900 the side pane is a
  /// full page instead of a 440-wide panel.
  final bool sideFullPage;

  /// Closes the 440-wide information pane of the portrait layout when the
  /// user taps outside it (E spec § 9).
  final VoidCallback? onSideDismiss;

  /// Whether the app's back resolver currently has a destination to go back
  /// to for the open content. Back is performed only through [onBack].
  final bool canGoBack;

  /// Called once when a back gesture or predictive-back commit completes its
  /// gesture. The app decides where to navigate (possibly not the list).
  final VoidCallback? onBack;

  /// Optional lazy preview shown under the current content while a back
  /// gesture or predictive-back drag previews a destination that is not the
  /// list (for example a project or point of view).
  ///
  /// The builder is called only when a back gesture actually starts. The
  /// preview stays inert (no pointer, focus or semantics) until commit. When
  /// the committed [content] has the same widget key/type as the preview, its
  /// element and state are adopted instead of rebuilt. If previewing the real
  /// destination would start writes or is otherwise unsafe, return a stable
  /// inert substitute (without duplicate [GlobalKey]s); commit still goes to
  /// the real destination.
  final WidgetBuilder? backPreview;

  /// Optional app-owned controller for predictive-back progress and avatar
  /// endpoint anchors.
  final PircPaneController? paneController;

  @override
  State<AdaptiveScaffold> createState() => _AdaptiveScaffoldState();
}

class _AdaptiveScaffoldState extends State<AdaptiveScaffold>
    with SingleTickerProviderStateMixin
    implements _PircPaneHost {
  final _listKey = GlobalKey(debugLabel: 'list pane');
  final _sideKey = GlobalKey(debugLabel: 'side pane');
  final _anchors = _PircPaneAnchorRegistry();

  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: PircMotion.enter,
    value: 1,
  );

  PircMotionPolicy? _policy;
  PircPaneDirection _direction = PircPaneDirection.forward;
  PircPanePhase _phase = PircPanePhase.idle;
  double _progress = 1;
  double? _animationTarget;
  bool _completionScheduled = false;

  _PaneEntry? _active;
  _PaneEntry? _outgoing;
  _PaneEntry? _preview;
  Object _contentId = _basePaneIdentity;
  final List<Object> _history = <Object>[];
  PircLayout _currentLayout = PircLayout.compact;

  bool _backCommitted = false;
  bool _gestureDriven = false;
  bool _staleBackGesture = false;
  FocusNode? _gestureFocus;
  double? _gesturePaneWidth;
  PircLayout? _gestureLayout;
  double _lastPaneWidth = 0;

  bool get _isWide =>
      _currentLayout == PircLayout.landscape ||
      _currentLayout == PircLayout.desktop;

  @override
  void initState() {
    super.initState();
    final content = widget.content;
    _contentId = _paneIdentityOf(content);
    if (content != null) {
      _active = _PaneEntry(identity: _contentId, widget: content);
      _history.add(_contentId);
    }
    _direction = PircPaneDirection.forward;
    _phase = PircPanePhase.idle;
    _progress = 1;
    _anim.value = 1;
    _anim.addListener(_onAnimTick);
    _anim.addStatusListener(_onAnimStatus);
    _attachController(widget.paneController);
    _publish();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    final previous = _policy;
    _policy = policy;
    if (previous != null && previous != policy) {
      _applyMotionChange(policy);
    }
  }

  @override
  void didUpdateWidget(AdaptiveScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.paneController != widget.paneController) {
      oldWidget.paneController?._attach(null);
      _attachController(widget.paneController);
      _publish();
    }
    if (_phase == PircPanePhase.dragging &&
        !_backCommitted &&
        (!widget.canGoBack || widget.onBack == null)) {
      _markStaleBackGesture();
    }
    final oldId = _contentId;
    final content = widget.content;
    final newId = _paneIdentityOf(content);
    if (newId == oldId) {
      _updateEntryWidget(oldId, content);
      return;
    }
    _contentId = newId;
    switch (_phase) {
      case PircPanePhase.idle:
        _handleIdleContentChange(oldId, newId, content);
      case PircPanePhase.forward:
        _handleForwardContentChange(oldId, newId, content);
      case PircPanePhase.back:
      case PircPanePhase.dragging:
      case PircPanePhase.cancelling:
        _handleBackContentChange(oldId, newId, content);
    }
    _maybeCompleteInstant();
  }

  @override
  void dispose() {
    _anim.removeListener(_onAnimTick);
    _anim.removeStatusListener(_onAnimStatus);
    _anim.dispose();
    widget.paneController?._attach(null);
    super.dispose();
  }

  void _attachController(PircPaneController? controller) {
    if (controller == null) return;
    controller._attach(this);
    controller._sync(direction: _direction, phase: _phase, progress: _progress);
  }

  PircMotionPolicy get _currentPolicy =>
      _policy ?? PircMotionPolicy.resolve(systemReduced: false);

  void _updateEntryWidget(Object identity, Widget? content) {
    if (content == null) return;
    if (_active != null && _active!.identity == identity) {
      _active!.widget = content;
    }
    if (_outgoing != null && _outgoing!.identity == identity) {
      _outgoing!.widget = content;
    }
  }

  void _publish() {
    widget.paneController?._sync(
      direction: _direction,
      phase: _phase,
      progress: _progress,
    );
  }

  // ---------------------------------------------------------------------------
  // Back gesture / predictive hook.

  @override
  bool paneBeginBack() => _beginBackGesture();

  @override
  void paneUpdateBack(double progress) => _updateBackGesture(progress);

  @override
  void paneCancelBack() => _cancelBackGesture();

  @override
  void paneCommitBack() => _commitBackGesture();

  @override
  Rect? paneAnchorRect(String potId, PircPaneAnchorRole role) =>
      _anchors.rectFor(potId, role);

  bool _canStartEdgeBack() =>
      mounted &&
      _phase == PircPanePhase.idle &&
      _active != null &&
      widget.canGoBack &&
      widget.onBack != null;

  bool _beginBackGesture() {
    if (!widget.canGoBack || widget.onBack == null) return false;
    if (_phase == PircPanePhase.dragging) return false;
    if (_phase == PircPanePhase.idle) {
      final source = _active;
      if (source == null) return false;
      _outgoing = source;
      _active = null;
      _preview = null;
      _backCommitted = false;
      _gestureDriven = true;
      _staleBackGesture = false;
      _gesturePaneWidth = _lastPaneWidth;
      _gestureLayout = _currentLayout;
      _rememberGestureFocus();
      _direction = PircPaneDirection.back;
      _phase = PircPanePhase.dragging;
      _progress = 0;
      _anim.stop();
      _anim.value = 0;
      _buildBackPreviewIfNeeded();
      _publish();
      if (mounted) setState(() {});
      return true;
    }
    if (_phase == PircPanePhase.forward) {
      final source = _active;
      if (source == null) return false;
      final previous = _outgoing;
      final topFraction = 1 - _progress.clamp(0.0, 1.0);
      _anim.stop();
      _backCommitted = false;
      _gestureDriven = true;
      _staleBackGesture = false;
      _gesturePaneWidth = _lastPaneWidth;
      _gestureLayout = _currentLayout;
      _rememberGestureFocus();
      if (previous != null) {
        _outgoing = source;
        _active = previous;
        _preview = null;
      } else {
        _outgoing = source;
        _active = null;
        _preview = null;
      }
      _direction = PircPaneDirection.back;
      _phase = PircPanePhase.dragging;
      _progress = topFraction;
      _anim.value = _progress;
      if (_active == null) _buildBackPreviewIfNeeded();
      _publish();
      if (mounted) setState(() {});
      return true;
    }
    return false;
  }

  void _buildBackPreviewIfNeeded() {
    final builder = widget.backPreview;
    if (builder == null) return;
    final preview = builder(context);
    _preview = _PaneEntry(identity: _paneIdentityOf(preview), widget: preview);
  }

  void _updateBackGesture(double progress) {
    if (_phase != PircPanePhase.dragging ||
        _backCommitted ||
        _staleBackGesture) {
      return;
    }
    final clamped = progress.clamp(0.0, 1.0).toDouble();
    if ((clamped - _progress).abs() < 1e-9) return;
    _direction = PircPaneDirection.back;
    _phase = PircPanePhase.dragging;
    _anim.stop();
    _anim.value = clamped;
    _progress = clamped;
    _publish();
    if (mounted) setState(() {});
  }

  void _cancelBackGesture() {
    if (_phase != PircPanePhase.dragging || _backCommitted) return;
    _direction = PircPaneDirection.back;
    _progress = _progress.clamp(0.0, 1.0);
    if (_progress <= 1e-9 || _currentPolicy.isOff) {
      _completeCancelNow();
      return;
    }
    _phase = PircPanePhase.cancelling;
    _anim.stop();
    _anim.value = _progress;
    _publish();
    _beginAnimationTo(0);
    if (mounted) setState(() {});
  }

  void _completeCancelNow() {
    if (_outgoing != null) _active = _outgoing;
    _outgoing = null;
    _preview = null;
    _phase = PircPanePhase.idle;
    _direction = PircPaneDirection.forward;
    _progress = 1;
    _anim.stop();
    _anim.value = 1;
    _animationTarget = null;
    _backCommitted = false;
    _gestureDriven = false;
    _staleBackGesture = false;
    _gesturePaneWidth = null;
    _gestureLayout = null;
    _publish();
    if (mounted) setState(() {});
    _restoreGestureFocus();
  }

  void _commitBackGesture() {
    if (_phase != PircPanePhase.dragging ||
        _backCommitted ||
        _staleBackGesture) {
      return;
    }
    final onBack = widget.onBack;
    if (onBack == null || !widget.canGoBack) {
      _cancelBackGesture();
      return;
    }
    _backCommitted = true;
    _direction = PircPaneDirection.back;
    _phase = PircPanePhase.back;
    _progress = _progress.clamp(0.0, 1.0);
    _anim.stop();
    _anim.value = _progress;
    _publish();
    _beginAnimationTo(1);
    if (mounted) setState(() {});
    onBack();
  }

  // ---------------------------------------------------------------------------
  // Transition state machine.

  void _onAnimTick() {
    if (_phase == PircPanePhase.idle || _phase == PircPanePhase.dragging) {
      return;
    }
    if (_anim.value != _progress) {
      _progress = _anim.value;
      _publish();
      if (mounted) setState(() {});
    }
    final target = _animationTarget;
    if (target != null && !_anim.isAnimating && _atTarget(target)) {
      _animationTarget = null;
      _completeTransition();
    }
  }

  void _onAnimStatus(AnimationStatus status) {
    final target = _animationTarget;
    if (target == null ||
        _phase == PircPanePhase.idle ||
        _phase == PircPanePhase.dragging) {
      return;
    }
    if (_anim.isAnimating || !_atTarget(target)) return;
    _animationTarget = null;
    _completeTransition();
  }

  bool _atTarget(double target) => (_anim.value - target).abs() < 1e-6;

  (Duration, Curve) _animationSpec() {
    if (_phase == PircPanePhase.cancelling) {
      return (PircMotion.standard, PircMotion.ease);
    }
    if (_isWide && _phase != PircPanePhase.idle) {
      return (PircMotion.fast, PircMotion.ease);
    }
    if (_phase == PircPanePhase.back) {
      return (PircMotion.exit, PircMotion.exitCurve);
    }
    return (PircMotion.enter, PircMotion.enterCurve);
  }

  void _beginAnimationTo(double target) {
    _anim.stop();
    _animationTarget = target;
    final policy = _currentPolicy;
    final (fullDuration, fullCurve) = _animationSpec();
    final duration = policy.transition(fullDuration);
    final curve = policy.transitionCurve(fullCurve);
    final distance = (target - _anim.value).abs();
    _progress = _anim.value;
    if (duration == Duration.zero || distance < 1e-9) {
      _anim.value = target;
      _progress = target;
      _publish();
      _scheduleZeroCompletion();
    } else {
      _anim.animateTo(target, duration: duration, curve: curve);
      _publish();
    }
    if (mounted) setState(() {});
  }

  void _scheduleZeroCompletion() {
    if (_completionScheduled) return;
    _completionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _completionScheduled = false;
      if (!mounted) return;
      if (_phase == PircPanePhase.idle || _phase == PircPanePhase.dragging) {
        return;
      }
      final target = _animationTarget;
      if (target == null || !_atTarget(target)) return;
      _animationTarget = null;
      _completeTransition();
    });
  }

  void _maybeCompleteInstant() {
    final target = _animationTarget;
    if (target == null ||
        _phase == PircPanePhase.idle ||
        _phase == PircPanePhase.dragging) {
      return;
    }
    if (!_anim.isAnimating && _atTarget(target)) {
      _animationTarget = null;
      _completeTransition(rebuild: false);
    }
  }

  void _applyMotionChange(PircMotionPolicy policy) {
    if (_phase == PircPanePhase.idle || _phase == PircPanePhase.dragging) {
      // The build triggered by the dependency change uses the new policy for
      // a finger-driven gesture and for settled layouts.
      if (mounted) setState(() {});
      return;
    }
    final target = _animationTarget;
    if (target == null) return;
    if (policy.isOff) {
      _anim.stop();
      _anim.value = target;
      _progress = target;
      _animationTarget = null;
      _publish();
      _scheduleZeroCompletionFrom(target);
      if (mounted) setState(() {});
      return;
    }
    if (_anim.isAnimating) {
      final (fullDuration, fullCurve) = _animationSpec();
      final duration = policy.transition(fullDuration);
      final curve = policy.transitionCurve(fullCurve);
      final distance = (target - _anim.value).abs();
      if (distance < 1e-9 || duration == Duration.zero) {
        _anim.stop();
        _anim.value = target;
        _progress = target;
        _publish();
        _scheduleZeroCompletionFrom(target);
        if (mounted) setState(() {});
      } else {
        _anim.animateTo(target, duration: duration, curve: curve);
      }
    }
    if (mounted) setState(() {});
  }

  void _scheduleZeroCompletionFrom(double target) {
    _animationTarget = target;
    _scheduleZeroCompletion();
  }

  void _completeTransition({bool rebuild = true}) {
    if (_phase == PircPanePhase.idle || _phase == PircPanePhase.dragging) {
      return;
    }
    final target = _animationTarget;
    if (target != null && !_atTarget(target)) return;
    final wasPhase = _phase;
    _animationTarget = null;
    if (wasPhase == PircPanePhase.forward) {
      _outgoing = null;
      _preview = null;
      _phase = PircPanePhase.idle;
      _direction = PircPaneDirection.forward;
      _progress = 1;
    } else if (wasPhase == PircPanePhase.back) {
      final source = _outgoing;
      final currentId = _paneIdentityOf(widget.content);
      if (source != null && currentId == source.identity) {
        // The app's back callback did not move away from the source; keep the
        // current content instead of losing it behind the list.
        _active = source;
        _outgoing = null;
        _preview = null;
        _phase = PircPanePhase.idle;
        _direction = PircPaneDirection.forward;
        _progress = 1;
      } else {
        _outgoing = null;
        _preview = null;
        _phase = PircPanePhase.idle;
        _direction = PircPaneDirection.back;
        _progress = 1;
        _recordBackDestination(currentId);
      }
    } else if (wasPhase == PircPanePhase.cancelling) {
      if (_outgoing != null) _active = _outgoing;
      _outgoing = null;
      _preview = null;
      _phase = PircPanePhase.idle;
      _direction = PircPaneDirection.forward;
      _progress = 1;
    }
    _backCommitted = false;
    _gestureDriven = false;
    _staleBackGesture = false;
    _gesturePaneWidth = null;
    _gestureLayout = null;
    _anim.value = 1;
    _publish();
    if (rebuild && mounted) setState(() {});
    if (wasPhase == PircPanePhase.cancelling) {
      _restoreGestureFocus();
    } else {
      _forgetGestureFocus();
    }
  }

  void _historyPush(Object id) {
    if (id == _basePaneIdentity) return;
    if (_history.isNotEmpty && _history.last == id) return;
    _history.add(id);
  }

  void _recordBackDestination(Object id) {
    if (id == _basePaneIdentity) {
      _history.clear();
      return;
    }
    if (_history.isNotEmpty) {
      final index = _history.lastIndexOf(id);
      if (index >= 0) {
        _history.removeRange(index + 1, _history.length);
        return;
      }
      _history.removeLast();
    }
    _history.add(id);
  }

  void _settleOffIdle(_PaneEntry? active, Object destinationId) {
    _active = active;
    _outgoing = null;
    _preview = null;
    _phase = PircPanePhase.idle;
    _progress = 1;
    _anim.stop();
    _anim.value = 1;
    _animationTarget = null;
    _publish();
  }

  void _handleIdleContentChange(Object oldId, Object newId, Widget? content) {
    final oldActive = _active;
    final hasOldContent = oldActive != null;
    if (!hasOldContent && newId == _basePaneIdentity) return;
    final isBack =
        hasOldContent &&
        (newId == _basePaneIdentity ||
            (_history.length >= 2 && _history[_history.length - 2] == newId));
    final policy = _currentPolicy;
    if (isBack) {
      final source = oldActive;
      if (policy.isOff) {
        _settleOffIdle(
          content == null ? null : _PaneEntry(identity: newId, widget: content),
          newId,
        );
        _direction = PircPaneDirection.back;
        _recordBackDestination(newId);
        _publish();
        return;
      }
      _outgoing = source;
      if (content == null) {
        _active = null;
      } else if (_preview != null && _preview!.identity == newId) {
        _active = _preview;
        _preview = null;
        _active!.widget = content;
      } else {
        _active = _PaneEntry(identity: newId, widget: content);
      }
      _direction = PircPaneDirection.back;
      _phase = PircPanePhase.back;
      _progress = 0;
      _backCommitted = false;
      _gestureDriven = false;
      _anim.stop();
      _anim.value = 0;
      _publish();
      _beginAnimationTo(1);
      return;
    }
    if (newId == _basePaneIdentity || content == null) return;
    if (policy.isOff) {
      final entry = _PaneEntry(identity: newId, widget: content);
      _settleOffIdle(entry, newId);
      _direction = PircPaneDirection.forward;
      _historyPush(newId);
      _publish();
      return;
    }
    _outgoing = oldActive;
    _active = _PaneEntry(identity: newId, widget: content);
    _preview = null;
    _historyPush(newId);
    _direction = PircPaneDirection.forward;
    _phase = PircPanePhase.forward;
    _progress = 0;
    _backCommitted = false;
    _gestureDriven = false;
    _anim.stop();
    _anim.value = 0;
    _publish();
    _beginAnimationTo(1);
  }

  void _handleForwardContentChange(
    Object oldId,
    Object newId,
    Widget? content,
  ) {
    final source = _active;
    final previous = _outgoing;
    final topFraction = 1 - _progress.clamp(0.0, 1.0);
    if (newId == _basePaneIdentity) {
      // Reverse an enter into a close: keep the entering content as it exits
      // and reveal the list from its current position.
      _outgoing = source;
      _active = null;
      _direction = PircPaneDirection.back;
      _phase = PircPanePhase.back;
      _progress = topFraction;
      _anim.stop();
      _anim.value = _progress;
      _backCommitted = false;
      _publish();
      if (_currentPolicy.isOff) {
        _settleOffIdle(null, _basePaneIdentity);
        _direction = PircPaneDirection.back;
        _recordBackDestination(_basePaneIdentity);
        _publish();
      } else {
        _beginAnimationTo(1);
      }
      return;
    }
    if (previous != null && newId == previous.identity) {
      // A→B→A while B is entering: B becomes the exiting source and A returns
      // as the destination below it, keeping both elements.
      _outgoing = source;
      _active = previous;
      if (content != null) _active!.widget = content;
      _direction = PircPaneDirection.back;
      _phase = PircPanePhase.back;
      _progress = topFraction;
      _anim.stop();
      _anim.value = _progress;
      _backCommitted = false;
      _publish();
      if (_currentPolicy.isOff) {
        _settleOffIdle(_active, newId);
        _direction = PircPaneDirection.back;
        _recordBackDestination(newId);
        _publish();
      } else {
        _beginAnimationTo(1);
      }
      return;
    }
    if (content == null) return;
    // A different new target while pushing: converge on the latest content.
    if (_history.isNotEmpty &&
        source != null &&
        _history.last == source.identity) {
      _history.removeLast();
    }
    _active = _PaneEntry(identity: newId, widget: content);
    _historyPush(newId);
    _direction = PircPaneDirection.forward;
    _phase = PircPanePhase.forward;
    _progress = 1 - topFraction;
    _anim.stop();
    _anim.value = _progress;
    _publish();
    if (_currentPolicy.isOff) {
      _settleOffIdle(_active, newId);
      _direction = PircPaneDirection.forward;
      _publish();
    } else {
      _beginAnimationTo(1);
    }
  }

  void _handleBackContentChange(Object oldId, Object newId, Widget? content) {
    if (_phase == PircPanePhase.cancelling) {
      // A cancel is short; restore the source and treat the new content as a
      // fresh change from the settled state.
      if (_outgoing != null) _active = _outgoing;
      _outgoing = null;
      _preview = null;
      _phase = PircPanePhase.idle;
      _direction = PircPaneDirection.forward;
      _progress = 1;
      _anim.stop();
      _anim.value = 1;
      _animationTarget = null;
      _frameIdleThenChange(oldId, newId, content);
      return;
    }
    final source = _outgoing;
    if (_phase == PircPanePhase.dragging && !_backCommitted) {
      if (source != null && newId == source.identity) {
        _updateEntryWidget(newId, content);
        return;
      }
      // The host changed content during a drag; end the drag back at the
      // source and process the new content as a fresh pane change.
      if (source != null) _active = source;
      _outgoing = null;
      _preview = null;
      _phase = PircPanePhase.idle;
      _direction = PircPaneDirection.forward;
      _progress = 1;
      _anim.stop();
      _anim.value = 1;
      _animationTarget = null;
      _frameIdleThenChange(oldId, newId, content);
      return;
    }
    if (source != null && newId == source.identity) {
      if (_phase == PircPanePhase.back && content != null) {
        final destination = _active;
        final topFraction = _direction == PircPaneDirection.back
            ? _progress.clamp(0.0, 1.0)
            : 1 - _progress.clamp(0.0, 1.0);
        _active = source;
        _active!.widget = content;
        _outgoing = destination;
        _preview = null;
        _direction = PircPaneDirection.forward;
        _phase = PircPanePhase.forward;
        _progress = (1 - topFraction).clamp(0.0, 1.0);
        _anim.stop();
        _anim.value = _progress;
        _backCommitted = false;
        _historyPush(newId);
        _publish();
        if (_currentPolicy.isOff) {
          _settleOffIdle(_active, newId);
          _direction = PircPaneDirection.forward;
          _publish();
        } else {
          _beginAnimationTo(1);
        }
      } else {
        _updateEntryWidget(newId, content);
      }
      return;
    }
    final currentDestination = _active;
    if (newId == _basePaneIdentity || content == null) {
      _active = null;
      _preview = null;
      _publish();
      return;
    }
    if (currentDestination != null && currentDestination.identity == newId) {
      currentDestination.widget = content;
      if (_preview != null && _preview!.identity != newId) _preview = null;
      _publish();
      return;
    }
    if (_preview != null && _preview!.identity == newId) {
      _active = _preview;
      _preview = null;
      _active!.widget = content;
      _publish();
      return;
    }
    _active = _PaneEntry(identity: newId, widget: content);
    _preview = null;
    _publish();
  }

  void _frameIdleThenChange(Object oldId, Object newId, Widget? content) {
    _publish();
    // The old content is the current widget.content only if it is still the
    // oldId; restore its latest widget before applying the new change.
    _contentId = oldId;
    _handleIdleContentChange(oldId, newId, content);
    _contentId = newId;
  }

  // ---------------------------------------------------------------------------
  // Rendering helpers.

  Widget _contentEntryView({
    required _PaneEntry entry,
    required PircLayout layout,
    required double translateFraction,
    required double opacity,
    required bool visible,
    required bool interactive,
    required bool tickerEnabled,
  }) {
    final wide = layout == PircLayout.landscape || layout == PircLayout.desktop;
    final constrained = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: wide ? widget.contentMaxWidth : double.infinity,
        ),
        child: KeyedSubtree(key: entry.globalKey, child: entry.widget),
      ),
    );
    final content = ExcludeSemantics(
      excluding: !interactive,
      child: ExcludeFocus(
        excluding: !interactive,
        child: IgnorePointer(
          ignoring: !interactive,
          child: TickerMode(
            enabled: visible && tickerEnabled,
            child: FractionalTranslation(
              translation: Offset(translateFraction, 0),
              child: Opacity(
                opacity: opacity.clamp(0.0, 1.0),
                child: constrained,
              ),
            ),
          ),
        ),
      ),
    );
    return _PircPaneVisibility(visible: visible, child: content);
  }

  Widget _placeholderView(
    PircLayout layout, {
    required double opacity,
    required bool interactive,
    required bool visible,
  }) {
    final wide = layout == PircLayout.landscape || layout == PircLayout.desktop;
    final base = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: wide ? widget.contentMaxWidth : double.infinity,
        ),
        child: widget.placeholder ?? const SizedBox.expand(),
      ),
    );
    final content = ExcludeSemantics(
      excluding: !interactive,
      child: ExcludeFocus(
        excluding: !interactive,
        child: IgnorePointer(
          ignoring: !interactive,
          child: TickerMode(
            enabled: visible && interactive,
            child: Opacity(opacity: opacity.clamp(0.0, 1.0), child: base),
          ),
        ),
      ),
    );
    return _PircPaneVisibility(visible: visible, child: content);
  }

  Widget _listLayer({
    required bool visible,
    required bool interactive,
    required double translateFraction,
    required double opacity,
    required bool tickerEnabled,
  }) {
    final content = ExcludeSemantics(
      excluding: !interactive,
      child: ExcludeFocus(
        excluding: !interactive,
        child: IgnorePointer(
          ignoring: !interactive,
          child: TickerMode(
            enabled: visible && tickerEnabled,
            child: Offstage(
              offstage: !visible,
              child: FractionalTranslation(
                translation: Offset(translateFraction, 0),
                child: Opacity(
                  opacity: opacity.clamp(0.0, 1.0),
                  child: KeyedSubtree(key: _listKey, child: widget.list),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return _PircPaneVisibility(visible: visible, child: content);
  }

  /// The pane below the open content: the previous content page during a
  /// push or a preview destination during a back gesture.
  _PaneEntry? _belowEntry() {
    switch (_phase) {
      case PircPanePhase.idle:
        return null;
      case PircPanePhase.forward:
        return _outgoing;
      case PircPanePhase.back:
      case PircPanePhase.dragging:
      case PircPanePhase.cancelling:
        return _active ?? _preview;
    }
  }

  /// The top content pane (the active item or the exiting back source).
  _PaneEntry? _topEntry() {
    switch (_phase) {
      case PircPanePhase.idle:
        return _active;
      case PircPanePhase.forward:
        return _active;
      case PircPanePhase.back:
      case PircPanePhase.dragging:
      case PircPanePhase.cancelling:
        return _outgoing;
    }
  }

  Color _scrimColor(PircColorTokens colors, double amount) {
    final token = colors['scrim.push'];
    return token.withValues(alpha: token.a * amount.clamp(0.0, 1.0));
  }

  Widget _slideStack(BuildContext context, PircLayout layout) {
    final policy = _currentPolicy;
    final colors = PircColorTokens.of(context);
    final topEntry = _topEntry();
    final belowEntry = _belowEntry();
    final double topFraction;
    switch (_phase) {
      case PircPanePhase.idle:
        topFraction = _active != null ? 0.0 : 1.0;
      case PircPanePhase.forward:
        topFraction = 1 - _progress.clamp(0.0, 1.0);
      case PircPanePhase.back:
      case PircPanePhase.dragging:
      case PircPanePhase.cancelling:
        topFraction = _direction == PircPaneDirection.back
            ? _progress.clamp(0.0, 1.0)
            : 1 - _progress.clamp(0.0, 1.0);
    }
    final retreat = (1 - topFraction).clamp(0.0, 1.0);

    if (policy.isFull || _phase == PircPanePhase.idle || _gestureDriven) {
      final bool listHidden;
      if (_phase == PircPanePhase.idle) {
        listHidden = _active != null;
      } else if (_phase == PircPanePhase.forward) {
        if (belowEntry != null) {
          listHidden = true;
        } else if (_progress == 0) {
          // Keep the list offstage on the exact starting frame of an enter so
          // the old content-presence finder contract holds.
          listHidden = true;
        } else {
          listHidden = false;
        }
      } else {
        listHidden = belowEntry != null;
      }
      final listVisible = !listHidden;
      final listInteractive = _phase == PircPanePhase.idle && _active == null;
      final topInteractive =
          _phase == PircPanePhase.idle || _phase == PircPanePhase.forward;
      final scrimAmount = policy.isFull ? retreat : 0.0;
      return Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: _listLayer(
              visible: listVisible,
              interactive: listInteractive,
              translateFraction: -0.26 * retreat,
              opacity: 1,
              tickerEnabled: listInteractive,
            ),
          ),
          if (belowEntry != null)
            Positioned.fill(
              child: _contentEntryView(
                entry: belowEntry,
                layout: layout,
                translateFraction: -0.26 * retreat,
                opacity: 1,
                visible: true,
                interactive: false,
                tickerEnabled: false,
              ),
            ),
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                key: PircPaneKeys.scrim,
                color: _scrimColor(colors, scrimAmount),
              ),
            ),
          ),
          if (topEntry != null)
            Positioned.fill(
              child: _contentEntryView(
                entry: topEntry,
                layout: layout,
                translateFraction: topFraction,
                opacity: 1,
                visible: true,
                interactive: topInteractive,
                tickerEnabled: topInteractive,
              ),
            ),
        ],
      );
    }

    // Reduced motion and off: a fade without offsets, retreat or page push.
    final effective = policy.isOff ? 0.0 : _progress.clamp(0.0, 1.0);
    double listOpacity = 0;
    double belowOpacity = 0;
    double topOpacity = 0;
    bool listHidden = false;
    if (_phase == PircPanePhase.idle) {
      if (_active != null) {
        topOpacity = 1;
        listHidden = true;
      } else {
        listOpacity = 1;
      }
    } else if (_phase == PircPanePhase.forward) {
      topOpacity = effective;
      if (belowEntry != null) {
        belowOpacity = 1 - effective;
        listHidden = true;
      } else {
        listOpacity = 1 - effective;
        if (_progress == 0) listHidden = true;
      }
    } else {
      topOpacity = 1 - effective;
      if (belowEntry != null) {
        belowOpacity = effective;
        listHidden = true;
      } else {
        listOpacity = effective;
      }
    }
    final listInteractive = _phase == PircPanePhase.idle && _active == null;
    final topInteractive = _phase == PircPanePhase.forward;
    final scrimAmount = policy.isOff
        ? (_phase == PircPanePhase.idle && _active != null ? 1.0 : 0.0)
        : retreat;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: _listLayer(
            visible: !listHidden,
            interactive: listInteractive,
            translateFraction: 0,
            opacity: listOpacity,
            tickerEnabled: listInteractive,
          ),
        ),
        if (belowEntry != null)
          Positioned.fill(
            child: _contentEntryView(
              entry: belowEntry,
              layout: layout,
              translateFraction: 0,
              opacity: belowOpacity,
              visible: belowOpacity > 0,
              interactive: false,
              tickerEnabled: false,
            ),
          ),
        Positioned.fill(
          child: IgnorePointer(
            child: ColoredBox(
              key: PircPaneKeys.scrim,
              color: _scrimColor(colors, scrimAmount),
            ),
          ),
        ),
        if (topEntry != null)
          Positioned.fill(
            child: _contentEntryView(
              entry: topEntry,
              layout: layout,
              translateFraction: 0,
              opacity: topOpacity,
              visible: topOpacity > 0,
              interactive: _phase == PircPanePhase.idle
                  ? _active != null
                  : topInteractive,
              tickerEnabled: _phase == PircPanePhase.idle
                  ? _active != null
                  : topInteractive,
            ),
          ),
      ],
    );
  }

  Widget _crossfadeContent(
    BuildContext context,
    PircLayout layout, {
    required bool areaVisible,
  }) {
    final policy = _currentPolicy;
    _PaneEntry? sourceEntry;
    _PaneEntry? destEntry;
    var sourceIsBase = false;
    var destIsBase = false;
    var sourceOpacity = 1.0;
    var destOpacity = 0.0;
    var sourceInteractive = false;
    var destInteractive = false;

    if (_phase == PircPanePhase.idle) {
      if (_active != null) {
        sourceEntry = _active;
      } else {
        sourceIsBase = true;
      }
      sourceInteractive = true;
    } else {
      final topEntry = _topEntry();
      final belowEntry = _belowEntry();
      if (_phase == PircPanePhase.forward) {
        sourceEntry = belowEntry;
        sourceIsBase = belowEntry == null;
        destEntry = topEntry;
        destIsBase = topEntry == null;
        destInteractive = true;
      } else {
        sourceEntry = topEntry;
        sourceIsBase = topEntry == null;
        destEntry = belowEntry;
        destIsBase = belowEntry == null;
      }
      final fade = policy.isOff ? 0.0 : _progress.clamp(0.0, 1.0);
      sourceOpacity = 1 - fade;
      destOpacity = fade;
    }

    final children = <Widget>[];
    if (sourceEntry != null || sourceIsBase) {
      final layer = sourceEntry != null
          ? _contentEntryView(
              entry: sourceEntry,
              layout: layout,
              translateFraction: 0,
              opacity: sourceOpacity,
              visible: areaVisible && sourceOpacity > 0,
              interactive: areaVisible && sourceInteractive,
              tickerEnabled: sourceInteractive,
            )
          : _placeholderView(
              layout,
              opacity: sourceOpacity,
              interactive: areaVisible && sourceInteractive,
              visible: areaVisible && sourceOpacity > 0,
            );
      children.add(Positioned.fill(child: layer));
    }
    if (destEntry != null || destIsBase) {
      final layer = destEntry != null
          ? _contentEntryView(
              entry: destEntry,
              layout: layout,
              translateFraction: 0,
              opacity: destOpacity,
              visible: areaVisible && destOpacity > 0,
              interactive: areaVisible && destInteractive,
              tickerEnabled: destInteractive,
            )
          : _placeholderView(
              layout,
              opacity: destOpacity,
              interactive: areaVisible && destInteractive,
              visible: areaVisible && destOpacity > 0,
            );
      children.add(Positioned.fill(child: layer));
    }
    return Stack(fit: StackFit.expand, children: children);
  }

  Widget _visibilityGate({required bool visible, required Widget child}) =>
      Offstage(
        offstage: !visible,
        child: TickerMode(
          enabled: visible,
          child: ExcludeSemantics(
            excluding: !visible,
            child: ExcludeFocus(
              excluding: !visible,
              child: IgnorePointer(ignoring: !visible, child: child),
            ),
          ),
        ),
      );

  bool _canStartEdgePointerBack() {
    if (!_canStartEdgeBack()) return false;
    // The keyboard owns Back first (plan P1-1). Text fields and scrollables
    // still win their own gesture arena inside the edge region.
    if (MediaQuery.viewInsetsOf(context).bottom > 0) return false;
    return true;
  }

  void _markStaleBackGesture() {
    if (_phase != PircPanePhase.dragging || _backCommitted) return;
    if (_staleBackGesture) return;
    _staleBackGesture = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_phase == PircPanePhase.dragging && !_backCommitted) {
        _cancelBackGesture();
      }
    });
  }

  void _rememberGestureFocus() {
    final focused = FocusManager.instance.primaryFocus;
    _gestureFocus = focused is FocusScopeNode || focused?.context == null
        ? null
        : focused;
  }

  void _restoreGestureFocus() {
    final focused = _gestureFocus;
    _gestureFocus = null;
    if (focused == null || focused.context == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || focused.context == null) return;
      if (FocusManager.instance.primaryFocus != focused) {
        focused.requestFocus();
      }
    });
  }

  void _forgetGestureFocus() {
    _gestureFocus = null;
  }

  bool _beginEdgeBack() => _canStartEdgePointerBack() && _beginBackGesture();

  void _updateEdgeBack(double progress) => _updateBackGesture(progress);

  void _endEdgeBack(double velocity) {
    if (_phase != PircPanePhase.dragging ||
        _backCommitted ||
        _staleBackGesture) {
      if (_phase == PircPanePhase.dragging && !_backCommitted) {
        _cancelBackGesture();
      }
      return;
    }
    if (_progress >= 0.4 || velocity > 700) {
      _commitBackGesture();
    } else {
      _cancelBackGesture();
    }
  }

  void _cancelEdgeBack() {
    if (_phase == PircPanePhase.dragging && !_backCommitted) {
      _cancelBackGesture();
    }
  }

  Widget _slideContent(BuildContext context, PircLayout layout) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        _lastPaneWidth = width;
        if (_phase == PircPanePhase.dragging &&
            !_backCommitted &&
            _gesturePaneWidth != null &&
            (_gesturePaneWidth != width || _gestureLayout != layout)) {
          _markStaleBackGesture();
        }
        final stack = _slideStack(context, layout);
        final canDrag =
            widget.side == null &&
            widget.canGoBack &&
            widget.onBack != null &&
            widget.content != null;
        if (!canDrag) return stack;
        return _PircEdgeBackDetector(
          paneWidth: width,
          isEnabled: _canStartEdgePointerBack,
          onBegin: _beginEdgeBack,
          onUpdate: _updateEdgeBack,
          onEnd: _endEdgeBack,
          onCancel: _cancelEdgeBack,
          child: stack,
        );
      },
    );
  }

  Widget _buildSlideBody(
    BuildContext context,
    PircLayout layout,
    Widget side,
    bool hasSide,
  ) {
    final colors = PircColorTokens.of(context);
    final slide = _slideContent(context, layout);
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: slide),
        if (layout == PircLayout.compact || widget.sideFullPage)
          _paneWithVisibility(_sideKey, side, visible: hasSide)
        else ...[
          if (hasSide && widget.onSideDismiss != null)
            Positioned.fill(
              child: GestureDetector(
                key: const ValueKey('side-barrier'),
                behavior: HitTestBehavior.opaque,
                onTap: widget.onSideDismiss,
              ),
            ),
          Positioned(
            top: 0,
            right: 0,
            bottom: 0,
            width: layout.sideWidth,
            child: _paneWithVisibility(
              _sideKey,
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors['surface.layer'],
                  boxShadow:
                      Theme.of(
                        context,
                      ).extension<PircElevationTokens>()?.float ??
                      const [],
                ),
                child: side,
              ),
              visible: hasSide,
            ),
          ),
        ],
      ],
    );
  }

  Widget _paneWithVisibility(
    GlobalKey key,
    Widget child, {
    bool visible = true,
  }) => _PircPaneVisibility(
    visible: visible,
    child: _pane(key, child, visible: visible),
  );

  Widget _pane(GlobalKey key, Widget child, {bool visible = true}) => Offstage(
    offstage: !visible,
    child: TickerMode(
      enabled: visible,
      child: KeyedSubtree(key: key, child: child),
    ),
  );

  Widget _badged(PircDestination destination, IconData icon) {
    final count = destination.badge ?? 0;
    final child = Icon(icon);
    if (count <= 0) return child;
    return Badge(label: Text(count > 99 ? '99+' : '$count'), child: child);
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    if (_policy == null || _policy != policy) {
      // didChangeDependencies handles running transitions; keep the build
      // path in sync for the first build.
      final previous = _policy;
      _policy = policy;
      if (previous != null && previous != policy) {
        _applyMotionChange(policy);
      }
    }
    return _PircPaneAnchorScope(
      registry: _anchors,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final layout = PircLayout.forWidth(constraints.maxWidth);
          _currentLayout = layout;
          final colors = PircColorTokens.of(context);
          final divider = VerticalDivider(
            width: 1,
            thickness: 1,
            color: colors['line.hairline'],
          );
          final hasSide = widget.side != null;
          final side = widget.side ?? const SizedBox.shrink();

          Widget body;
          switch (layout) {
            case PircLayout.compact:
            case PircLayout.portrait:
              body = _buildSlideBody(context, layout, side, hasSide);
            case PircLayout.landscape:
              final areaVisible = !hasSide;
              body = Row(
                children: [
                  SizedBox(
                    width: layout.listWidth,
                    child: _listLayer(
                      visible: true,
                      interactive: true,
                      translateFraction: 0,
                      opacity: 1,
                      tickerEnabled: true,
                    ),
                  ),
                  divider,
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned.fill(
                          child: _visibilityGate(
                            visible: areaVisible,
                            child: _crossfadeContent(
                              context,
                              layout,
                              areaVisible: areaVisible,
                            ),
                          ),
                        ),
                        _paneWithVisibility(_sideKey, side, visible: hasSide),
                      ],
                    ),
                  ),
                ],
              );
            case PircLayout.desktop:
              body = Row(
                children: [
                  SizedBox(
                    width: layout.listWidth,
                    child: _listLayer(
                      visible: true,
                      interactive: true,
                      translateFraction: 0,
                      opacity: 1,
                      tickerEnabled: true,
                    ),
                  ),
                  divider,
                  Expanded(
                    child: _crossfadeContent(
                      context,
                      layout,
                      areaVisible: true,
                    ),
                  ),
                  if (hasSide) divider,
                  SizedBox(
                    width: hasSide ? layout.sideWidth : 0,
                    child: _paneWithVisibility(
                      _sideKey,
                      side,
                      visible: hasSide,
                    ),
                  ),
                ],
              );
          }

          if (layout == PircLayout.compact) {
            return Scaffold(
              body: SafeArea(bottom: false, child: body),
              bottomNavigationBar: NavigationBar(
                selectedIndex: widget.selectedIndex,
                onDestinationSelected: widget.onDestinationSelected,
                destinations: [
                  for (final d in widget.destinations)
                    NavigationDestination(
                      icon: _badged(d, d.icon),
                      selectedIcon: _badged(d, d.selectedIcon ?? d.icon),
                      label: d.label,
                    ),
                ],
              ),
            );
          }
          return Scaffold(
            body: SafeArea(
              child: Row(
                children: [
                  _Rail(
                    width: layout.railWidth,
                    destinations: widget.destinations,
                    selectedIndex: widget.selectedIndex,
                    onSelected: widget.onDestinationSelected,
                    trailing: widget.trailing,
                    badged: _badged,
                  ),
                  divider,
                  Expanded(child: body),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The tab rail: a fixed-width column of icon-and-label buttons.
class _Rail extends StatelessWidget {
  const _Rail({
    required this.width,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.badged,
    this.trailing,
  });

  final double width;
  final List<PircDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Widget Function(PircDestination, IconData) badged;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final label = Theme.of(context).textTheme.labelSmall;
    return Material(
      color: colors['surface.sidebar'],
      child: SizedBox(
        width: width,
        child: Column(
          children: [
            const SizedBox(height: PircSpacing.stackSm),
            for (final (index, destination) in destinations.indexed)
              Semantics(
                selected: index == selectedIndex,
                button: true,
                child: InkWell(
                  onTap: () => onSelected(index),
                  child: SizedBox(
                    width: width,
                    height: 64,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 48,
                          height: 32,
                          decoration: BoxDecoration(
                            color: index == selectedIndex
                                ? colors['accent.soft']
                                : null,
                            borderRadius: BorderRadius.circular(
                              PircRadius.pill,
                            ),
                          ),
                          child: IconTheme.merge(
                            data: IconThemeData(
                              size: PircSize.iconBar,
                              color: index == selectedIndex
                                  ? colors['accent.onSoft']
                                  : colors['text.muted'],
                            ),
                            child: badged(
                              destination,
                              index == selectedIndex
                                  ? destination.selectedIcon ?? destination.icon
                                  : destination.icon,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          destination.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: label?.copyWith(
                            color: index == selectedIndex
                                ? colors['accent.onSoft']
                                : colors['text.muted'],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const Spacer(),
            ?trailing,
          ],
        ),
      ),
    );
  }
}
