import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'back_resolver.dart';

/// Page identity used to invalidate a predictive-back gesture when the
/// location changes. Clearing a one-time decision query (`approval`,
/// `effectApproval`, `budget`) does not count as a page change.
String backGesturePageKey(Uri location) {
  final query = Map<String, String>.of(location.queryParameters)
    ..remove('approval')
    ..remove('effectApproval')
    ..remove('budget');
  final entries = query.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final ordered = Map<String, String>.fromEntries(entries);
  return Uri(
    path: location.path,
    queryParameters: ordered.isEmpty ? null : ordered,
  ).toString();
}

/// Owns the predictive-back [WidgetsBindingObserver] for one tab branch.
///
/// The host passes [eligible] for build-time state (active visible branch,
/// compact/portrait with open content and no side/drawer/restore block) and
/// [canStart] for callback-time gates (topmost root/nearest route, focus/IME
/// and other higher layers). A gesture is accepted only when [canStart] and
/// [beginBack] both succeed; [updateBack] receives the system progress
/// directly, and [commitBack] runs once from any progress without a local
/// threshold.
///
/// If [gestureKey] changes, eligibility disappears or a gate closes after
/// acceptance, the pane is cancelled, the observer stays registered long
/// enough to swallow the gesture's commit, and no stale commit can pop the
/// next route. Hidden branches keep no observer once no gesture is active.
class BackGestureRegion extends StatefulWidget {
  const BackGestureRegion({
    super.key,
    required this.eligible,
    required this.canStart,
    required this.gestureKey,
    required this.beginBack,
    required this.updateBack,
    required this.cancelBack,
    required this.commitBack,
    required this.child,
  });

  final bool eligible;
  final bool Function() canStart;
  final Object gestureKey;
  final bool Function() beginBack;
  final ValueChanged<double> updateBack;
  final VoidCallback cancelBack;
  final VoidCallback commitBack;
  final Widget child;

  @override
  State<BackGestureRegion> createState() => _BackGestureRegionState();
}

class _BackGestureRegionState extends State<BackGestureRegion>
    with WidgetsBindingObserver {
  bool _registered = false;
  bool _visible = false;
  // The binding accepted this observer for the current gesture; it stays
  // registered until commit/cancel so the engine cannot fall back to popping
  // another route for a stale gesture.
  bool _tracked = false;
  bool _valid = false;

  @override
  void dispose() {
    if (_registered) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(BackGestureRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_tracked) return;
    if (oldWidget.gestureKey != widget.gestureKey || !widget.eligible) {
      _markStale(deferCancel: true);
    }
  }

  void _syncObserver() {
    final shouldRegister = _visible || _tracked;
    if (shouldRegister && !_registered) {
      WidgetsBinding.instance.addObserver(this);
      _registered = true;
    } else if (!shouldRegister && _registered) {
      WidgetsBinding.instance.removeObserver(this);
      _registered = false;
    }
  }

  /// Removing an observer while the binding iterates its gesture observers
  /// mutates that list; defer the unregister until the dispatch finishes.
  void _scheduleSync() {
    scheduleMicrotask(() {
      if (mounted) _syncObserver();
    });
  }

  bool _live() {
    if (!mounted || !widget.eligible) return false;
    if (!isBackRouteTopmost(context)) return false;
    return widget.canStart();
  }

  void _markStale({bool deferCancel = false}) {
    if (!_tracked || !_valid) return;
    _valid = false;
    if (deferCancel) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.cancelBack();
      });
    } else if (mounted) {
      widget.cancelBack();
    }
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (backEvent.isButtonEvent) return false;
    if (_tracked) {
      _markStale();
      _tracked = false;
      _scheduleSync();
    }
    if (!_live()) return false;
    if (!widget.beginBack()) return false;
    _tracked = true;
    _valid = true;
    _syncObserver();
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (!_tracked || !_valid) return;
    if (!_live()) {
      _markStale();
      return;
    }
    widget.updateBack(backEvent.progress);
  }

  @override
  void handleCancelBackGesture() {
    if (!_tracked) return;
    _markStale();
    _valid = false;
    _tracked = false;
    _scheduleSync();
  }

  @override
  void handleCommitBackGesture() {
    if (!_tracked) return;
    final go = _valid && _live();
    if (go) {
      _valid = false;
      _tracked = false;
      _scheduleSync();
      widget.commitBack();
      return;
    }
    _markStale();
    _tracked = false;
    _scheduleSync();
  }

  bool _branchVisible(BuildContext context) {
    if (!TickerMode.valuesOf(context).enabled) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    // Root-navigator modals are checked at gesture time in [_live], so the
    // observer stays ready when a non-opaque sheet closes without a rebuild.
    _visible = widget.eligible && _branchVisible(context);
    _syncObserver();
    if (!_visible && _tracked) _markStale(deferCancel: true);
    return widget.child;
  }
}
