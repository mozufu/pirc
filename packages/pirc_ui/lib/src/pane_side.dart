part of 'adaptive_scaffold.dart';

/// Where the side pane presentation currently is.
enum _SidePhase {
  /// No side pane is mounted.
  hidden,

  /// The side pane is opening toward its visible position.
  entering,

  /// The side pane is settled at its visible position.
  open,

  /// The side pane is closing toward hidden.
  closing,

  /// A dismiss drag fell below its threshold and is returning to open.
  cancelling,

  /// A rightward drag on the portrait panel is controlling its progress.
  dragging,
}

/// Stable keys for the side pane presentation used by tests and hosts.
abstract final class PircSideKeys {
  /// The scrim painted over the page and tab rail while the portrait panel is
  /// open.
  static const scrim = ValueKey('side-scrim');

  /// The pointer barrier for the portrait panel, covering the page and rail.
  static const barrier = ValueKey('side-barrier');

  /// The decorated surface of the portrait 440 panel.
  static const panel = ValueKey('side-panel');
}

extension _PaneSideState on _AdaptiveScaffoldState {
  bool _isFullPageSide(PircLayout layout) =>
      layout == PircLayout.compact ||
      (layout == PircLayout.portrait && widget.sideFullPage);

  bool get _sideMounted =>
      _sideWidget != null && _sidePhase != _SidePhase.hidden;

  bool get _sidePanelActive =>
      _currentLayout == PircLayout.portrait &&
      !widget.sideFullPage &&
      _sideMounted;

  bool get _sideInteractive =>
      _sideMounted &&
      (_sidePhase == _SidePhase.open || _sidePhase == _SidePhase.entering);

  void _onSideWidgetUpdated(Widget? oldSide, Widget? newSide) {
    final had = oldSide != null;
    final has = newSide != null;
    if (!had && !has) return;
    if (has) {
      final changed =
          oldSide != null &&
          _paneIdentityOf(oldSide) != _paneIdentityOf(newSide);
      _sideWidget = newSide;
      if (!had) {
        _openSide();
      } else if (_sidePhase == _SidePhase.dragging && changed) {
        // A new side target replaced the one the finger started on; the drag
        // must not dismiss the new target on release.
        _markStaleSideGesture();
      } else if (_sidePhase == _SidePhase.closing && changed) {
        // The target changed while the pane was closing; converge on the new
        // target instead of finishing the old dismiss.
        _openSide();
      }
      return;
    }
    if (_sidePhase == _SidePhase.dragging) {
      // A route change (for example system Back) took over the pane while the
      // finger was still down; finish its exit once and ignore the release.
      _sideDragStale = false;
      _sideDragCommitted = false;
      _detachSideGestureGuard();
      _forgetSideGestureFocus();
    }
    _closeSide();
  }

  void _openSide() {
    final wasHidden = _sidePhase == _SidePhase.hidden || _sideProgress <= 1e-9;
    if (wasHidden) _rememberSideReturnFocus();
    if (_sidePhase == _SidePhase.open && _sideProgress >= 1 - 1e-9) {
      _sideRebuild();
      return;
    }
    _sidePhase = _SidePhase.entering;
    _sideDragCommitted = false;
    _sideDragStale = false;
    if (_currentPolicy.isOff) {
      _settleSideOpen();
      return;
    }
    _beginSideAnimationTo(1);
  }

  void _settleSideOpen() {
    _sideAnim.stop();
    _sideAnim.value = 1;
    _sideProgress = 1;
    _sideAnimationTarget = null;
    _sidePhase = _SidePhase.open;
    _sideDragCommitted = false;
    _sideDragStale = false;
    _sideGestureLayout = null;
    _sideGestureWidth = 0;
    _sideGestureHostWidth = 0;
    _sideGestureTarget = null;
    _detachSideGestureGuard();
    _sideRebuild();
  }

  void _closeSide() {
    _detachSideGestureGuard();
    if (_sideWidget == null && _sidePhase == _SidePhase.hidden) return;
    if (_sidePhase == _SidePhase.closing && _sideAnimationTarget == 0) {
      if (_currentPolicy.isOff) _settleSideClosed();
      return;
    }
    _sidePhase = _SidePhase.closing;
    _sideDragCommitted = false;
    _sideDragStale = false;
    if (_currentPolicy.isOff) {
      _settleSideClosed();
      return;
    }
    _beginSideAnimationTo(0);
  }

  void _settleSideClosed() {
    _sideAnim.stop();
    _sideAnim.value = 0;
    _sideProgress = 0;
    _sideAnimationTarget = null;
    _sidePhase = _SidePhase.hidden;
    _sideWidget = null;
    _sideDragCommitted = false;
    _sideDragStale = false;
    _sideGestureLayout = null;
    _sideGestureWidth = 0;
    _sideGestureHostWidth = 0;
    _sideGestureTarget = null;
    _sideGestureFocus = null;
    _detachSideGestureGuard();
    _restoreSideReturnFocus();
    _sideRebuild();
  }

  (Duration, Curve) _sideAnimationSpec() {
    if (_sidePhase == _SidePhase.cancelling) {
      return (PircMotion.standard, PircMotion.ease);
    }
    switch (_currentLayout) {
      case PircLayout.compact:
      case PircLayout.portrait:
        return _sidePhase == _SidePhase.entering
            ? (PircMotion.pageIn, PircMotion.pageCurve)
            : (PircMotion.pageOut, PircMotion.pageCurve);
      case PircLayout.landscape:
        return (PircMotion.fast, PircMotion.ease);
      case PircLayout.desktop:
        return (PircMotion.standard, PircMotion.ease);
    }
  }

  bool _sideAtTarget(double target) => (_sideAnim.value - target).abs() < 1e-6;

  void _beginSideAnimationTo(double target) {
    _sideAnim.stop();
    _sideAnimationTarget = target;
    final policy = _currentPolicy;
    final (fullDuration, fullCurve) = _sideAnimationSpec();
    final duration = policy.transition(fullDuration);
    final curve = policy.transitionCurve(fullCurve);
    final distance = (target - _sideAnim.value).abs();
    _sideProgress = _sideAnim.value;
    // A hidden page has nobody to show the movement to, and no ticks for it.
    if (duration == Duration.zero ||
        distance < 1e-9 ||
        !TickerMode.valuesOf(context).enabled) {
      _sideProgress = target;
      _sideAnim.value = target;
      _scheduleSideZeroCompletion();
    } else {
      _sideAnim.animateTo(target, duration: duration, curve: curve);
    }
    _sideRebuild();
  }

  void _scheduleSideZeroCompletion() {
    if (_sideCompletionScheduled) return;
    _sideCompletionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sideCompletionScheduled = false;
      if (!mounted) return;
      if (_sidePhase == _SidePhase.hidden ||
          _sidePhase == _SidePhase.open ||
          _sidePhase == _SidePhase.dragging) {
        return;
      }
      final target = _sideAnimationTarget;
      if (target == null || !_sideAtTarget(target)) return;
      _sideAnimationTarget = null;
      _completeSideTransition();
    });
  }

  void _scheduleSideCompletionFrom(double target) {
    _sideAnimationTarget = target;
    _scheduleSideZeroCompletion();
  }

  void _onSideAnimTick() {
    if (_sidePhase == _SidePhase.hidden ||
        _sidePhase == _SidePhase.open ||
        _sidePhase == _SidePhase.dragging) {
      return;
    }
    if (_sideAnim.value != _sideProgress) {
      _sideProgress = _sideAnim.value;
      _sideRebuild();
    }
    final target = _sideAnimationTarget;
    if (target != null && !_sideAnim.isAnimating && _sideAtTarget(target)) {
      _sideAnimationTarget = null;
      _completeSideTransition();
    }
  }

  void _onSideAnimStatus(AnimationStatus status) {
    final target = _sideAnimationTarget;
    if (target == null ||
        _sidePhase == _SidePhase.hidden ||
        _sidePhase == _SidePhase.open ||
        _sidePhase == _SidePhase.dragging) {
      return;
    }
    if (_sideAnim.isAnimating || !_sideAtTarget(target)) return;
    _sideAnimationTarget = null;
    _completeSideTransition();
  }

  void _applySideMotionChange(PircMotionPolicy policy) {
    if (_sidePhase == _SidePhase.hidden ||
        _sidePhase == _SidePhase.open ||
        _sidePhase == _SidePhase.dragging) {
      _sideRebuild();
      return;
    }
    final target = _sideAnimationTarget;
    if (target == null) return;
    if (policy.isOff) {
      _sideAnim.stop();
      _sideAnim.value = target;
      _sideProgress = target;
      _sideAnimationTarget = null;
      _scheduleSideCompletionFrom(target);
      _sideRebuild();
      return;
    }
    if (_sideAnim.isAnimating) {
      final (fullDuration, fullCurve) = _sideAnimationSpec();
      final duration = policy.transition(fullDuration);
      final curve = policy.transitionCurve(fullCurve);
      final distance = (target - _sideAnim.value).abs();
      if (distance < 1e-9 || duration == Duration.zero) {
        _sideAnim.stop();
        _sideAnim.value = target;
        _sideProgress = target;
        _scheduleSideCompletionFrom(target);
        _sideRebuild();
      } else {
        _sideAnim.animateTo(target, duration: duration, curve: curve);
      }
    }
    _sideRebuild();
  }

  void _completeSideTransition() {
    if (_sidePhase == _SidePhase.hidden ||
        _sidePhase == _SidePhase.open ||
        _sidePhase == _SidePhase.dragging) {
      return;
    }
    final target = _sideAnimationTarget;
    if (target != null && !_sideAtTarget(target)) return;
    final was = _sidePhase;
    _sideAnimationTarget = null;
    _detachSideGestureGuard();
    if (was == _SidePhase.entering || was == _SidePhase.cancelling) {
      if (widget.side != null) {
        _sidePhase = _SidePhase.open;
        _sideProgress = 1;
        _sideAnim.value = 1;
      } else {
        _sidePhase = _SidePhase.closing;
        _sideProgress = _sideAnim.value.clamp(0.0, 1.0);
        _beginSideAnimationTo(0);
        return;
      }
    } else if (was == _SidePhase.closing) {
      if (widget.side == null) {
        _sidePhase = _SidePhase.hidden;
        _sideProgress = 0;
        _sideAnim.value = 0;
        _sideWidget = null;
        _sideGestureFocus = null;
        _restoreSideReturnFocus();
      } else {
        // The host kept the side open after a dismiss request (for example a
        // route update that changed its mind); return to the visible state.
        _sideWidget = widget.side;
        _sidePhase = _SidePhase.entering;
        _sideProgress = _sideAnim.value.clamp(0.0, 1.0);
        _beginSideAnimationTo(1);
        return;
      }
    }
    if (was == _SidePhase.cancelling) {
      _restoreSideGestureFocus();
    } else if (was == _SidePhase.closing) {
      _forgetSideGestureFocus();
    }
    _sideDragCommitted = false;
    _sideDragStale = false;
    _sideGestureLayout = null;
    _sideGestureWidth = 0;
    _sideGestureHostWidth = 0;
    _sideGestureTarget = null;
    _sideRebuild();
  }

  void _rememberSideReturnFocus() {
    if (_currentLayout != PircLayout.portrait || widget.sideFullPage) return;
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null ||
        focused is FocusScopeNode ||
        focused.context == null) {
      return;
    }
    _sideReturnFocus = focused;
  }

  void _restoreSideReturnFocus() {
    final focused = _sideReturnFocus;
    _sideReturnFocus = null;
    if (focused == null || focused.context == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || focused.context == null) return;
      if (FocusManager.instance.primaryFocus != focused) {
        focused.requestFocus();
      }
    });
  }

  void _rememberSideGestureFocus() {
    final focused = FocusManager.instance.primaryFocus;
    _sideGestureFocus =
        focused == null || focused is FocusScopeNode || focused.context == null
        ? null
        : focused;
  }

  void _restoreSideGestureFocus() {
    final focused = _sideGestureFocus;
    _sideGestureFocus = null;
    if (focused == null || focused.context == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || focused.context == null) return;
      if (FocusManager.instance.primaryFocus != focused) {
        focused.requestFocus();
      }
    });
  }

  void _forgetSideGestureFocus() {
    _sideGestureFocus = null;
  }

  bool _sideEditableFocused() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    return focusContext != null &&
        focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _sideDismissGateAllows() {
    if (!_sideRouteActive || _sideKeyboardOpen || _sideEditableFocused()) {
      return false;
    }
    final gate = widget.canDismissSide;
    if (gate != null && !gate()) return false;
    return true;
  }

  bool _sideGestureLive() {
    if (_sidePhase != _SidePhase.dragging ||
        _sideDragCommitted ||
        _sideDragStale) {
      return false;
    }
    if (_currentLayout != PircLayout.portrait || widget.sideFullPage) {
      return false;
    }
    if (widget.side == null || widget.onSideDismiss == null) return false;
    if (_sideGestureTarget != _paneIdentityOf(widget.side!)) return false;
    if (_sideGestureLayout != _currentLayout ||
        _sideGestureWidth != _currentLayout.sideWidth ||
        _sideGestureHostWidth != _currentHostWidth) {
      return false;
    }
    return _sideDismissGateAllows();
  }

  bool _canStartSideDismiss() {
    if (_currentLayout != PircLayout.portrait || widget.sideFullPage) {
      return false;
    }
    if (widget.side == null || widget.onSideDismiss == null) return false;
    if (_sidePhase != _SidePhase.open || _sideProgress < 1 - 1e-9) {
      return false;
    }
    return _sideDismissGateAllows();
  }

  void _attachSideGestureGuard() {
    if (_sideFocusGuardAttached) return;
    FocusManager.instance.addListener(_onSideGestureFocusChanged);
    _sideFocusGuardAttached = true;
  }

  void _detachSideGestureGuard() {
    if (!_sideFocusGuardAttached) return;
    FocusManager.instance.removeListener(_onSideGestureFocusChanged);
    _sideFocusGuardAttached = false;
  }

  void _onSideGestureFocusChanged() {
    if (_sidePhase != _SidePhase.dragging ||
        _sideDragCommitted ||
        _sideDragStale) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_sidePhase != _SidePhase.dragging ||
          _sideDragCommitted ||
          _sideDragStale) {
        return;
      }
      if (!_sideGestureLive()) _markStaleSideGesture();
    });
  }

  void _scheduleSideGestureGateCheck() {
    if (_sidePhase != _SidePhase.dragging ||
        _sideDragCommitted ||
        _sideDragStale ||
        _sideGateCheckScheduled) {
      return;
    }
    _sideGateCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sideGateCheckScheduled = false;
      if (!mounted) return;
      if (_sidePhase != _SidePhase.dragging ||
          _sideDragCommitted ||
          _sideDragStale) {
        return;
      }
      if (!_sideGestureLive()) _markStaleSideGesture();
    });
  }

  void _checkSideGestureInternalState() {
    if (_sidePhase == _SidePhase.dragging &&
        !_sideDragCommitted &&
        !_sideDragStale &&
        (!_sideRouteActive || _sideKeyboardOpen || _sideEditableFocused())) {
      _markStaleSideGesture();
    }
  }

  bool _beginSideDismiss() {
    if (!_canStartSideDismiss()) return false;
    _beginSidePanelDragFlight();
    _sideAnim.stop();
    _sidePhase = _SidePhase.dragging;
    _sideProgress = 1;
    _sideAnim.value = 1;
    _sideAnimationTarget = null;
    _sideDragCommitted = false;
    _sideDragStale = false;
    _sideGestureLayout = _currentLayout;
    _sideGestureWidth = _currentLayout.sideWidth;
    _sideGestureHostWidth = _currentHostWidth;
    _sideGestureTarget = _paneIdentityOf(widget.side!);
    _rememberSideGestureFocus();
    _attachSideGestureGuard();
    _sideRebuild();
    return true;
  }

  void _updateSideDismiss(double displacementFraction) {
    if (_sidePhase != _SidePhase.dragging ||
        _sideDragCommitted ||
        _sideDragStale) {
      return;
    }
    if (!_sideGestureLive()) {
      _markStaleSideGesture();
      return;
    }
    final progress = (1 - displacementFraction).clamp(0.0, 1.0).toDouble();
    if ((progress - _sideProgress).abs() < 1e-9) return;
    _sideProgress = progress;
    _sideAnim.value = progress;
    _sideRebuild();
  }

  void _endSideDismiss(double velocity) {
    if (_sidePhase != _SidePhase.dragging || _sideDragCommitted) return;
    if (_sideDragStale || !_sideGestureLive()) {
      _cancelSideDismiss();
      return;
    }
    final displaced = 1 - _sideProgress;
    if (displaced > PircThresholds.gestureCommit ||
        velocity > PircThresholds.gestureFling) {
      _commitSideDismiss();
    } else {
      _cancelSideDismiss();
    }
  }

  void _cancelSideDismiss() {
    if (_sidePhase != _SidePhase.dragging &&
        _sidePhase != _SidePhase.cancelling) {
      return;
    }
    _detachSideGestureGuard();
    _sidePhase = _SidePhase.cancelling;
    _sideDragCommitted = false;
    _sideDragStale = false;
    if (_currentPolicy.isOff) {
      _settleSideOpen();
      _restoreSideGestureFocus();
      return;
    }
    _beginSideAnimationTo(1);
  }

  void _cancelSideDismissGesture() {
    if (_sidePhase == _SidePhase.dragging && !_sideDragCommitted) {
      _cancelSideDismiss();
    }
  }

  void _requestSideDismiss() {
    if (widget.onSideDismiss == null) return;
    if (_sidePhase != _SidePhase.open && _sidePhase != _SidePhase.entering) {
      return;
    }
    if (_currentLayout != PircLayout.portrait ||
        widget.sideFullPage ||
        widget.side == null) {
      return;
    }
    if (!_sideDismissGateAllows()) return;
    _commitSideDismiss();
  }

  void _commitSideDismiss() {
    if (_sidePhase == _SidePhase.closing || _sidePhase == _SidePhase.hidden) {
      return;
    }
    final callback = widget.onSideDismiss;
    if (callback == null) {
      if (_sidePhase == _SidePhase.dragging) _cancelSideDismiss();
      return;
    }
    if (widget.side == null || !_sideDismissGateAllows()) {
      if (_sidePhase == _SidePhase.dragging) _cancelSideDismiss();
      return;
    }
    _detachSideGestureGuard();
    _sidePhase = _SidePhase.closing;
    _sideDragCommitted = true;
    _sideDragStale = false;
    _startSideFlightCloseFromDrag(1 - _sideProgress.clamp(0.0, 1.0));
    if (_currentPolicy.isOff) {
      _sideAnim.stop();
      _sideAnim.value = 0;
      _sideProgress = 0;
      _sideAnimationTarget = 0;
      _scheduleSideZeroCompletion();
      _sideRebuild();
    } else {
      _beginSideAnimationTo(0);
    }
    callback();
  }

  void _markStaleSideGesture() {
    if (_sidePhase != _SidePhase.dragging || _sideDragCommitted) return;
    if (_sideDragStale) return;
    _sideDragStale = true;
    _detachSideGestureGuard();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_sidePhase == _SidePhase.dragging && !_sideDragCommitted) {
        _cancelSideDismiss();
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _checkSideGestureLayout(PircLayout layout) {
    if (_sidePhase == _SidePhase.dragging &&
        !_sideDragCommitted &&
        (_sideGestureLayout != layout ||
            _sideGestureWidth != layout.sideWidth ||
            _sideGestureHostWidth != _currentHostWidth)) {
      _markStaleSideGesture();
    }
  }

  // ---------------------------------------------------------------------------
  // Presentation.

  Widget _sidePaneBase({
    Widget? child,
    required bool visible,
    required bool interactive,
  }) {
    final content = KeyedSubtree(
      key: _sideKey,
      child: child ?? const SizedBox.shrink(),
    );
    return _PircPaneVisibility(
      visible: visible,
      child: Offstage(
        offstage: !visible,
        child: TickerMode(
          enabled: visible && interactive,
          child: ExcludeSemantics(
            excluding: !interactive,
            child: ExcludeFocus(
              excluding: !interactive,
              child: IgnorePointer(ignoring: !interactive, child: content),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHiddenSideLayer() =>
      _sidePaneBase(child: _sideWidget, visible: false, interactive: false);

  Widget _buildFullPageSideLayer(PircLayout layout) {
    final visible = _isFullPageSide(layout) && _sideMounted;
    final progress = _sideProgress.clamp(0.0, 1.0);
    final moves = _currentPolicy.moves;
    return FractionalTranslation(
      translation: Offset(visible && moves ? 1 - progress : 0, 0),
      child: Opacity(
        opacity: visible && !moves ? progress : 1,
        child: _sidePaneBase(
          child: _sideWidget,
          visible: visible,
          interactive: visible && _sideInteractive,
        ),
      ),
    );
  }

  Widget _buildPortraitBody(
    BuildContext context,
    PircLayout layout,
    Widget divider,
  ) {
    final fullPage = _isFullPageSide(layout);
    final shell = Row(
      children: [
        _Rail(
          width: layout.railWidth,
          destinations: widget.destinations,
          selectedIndex: widget.selectedIndex,
          onSelected: widget.onDestinationSelected,
          trailing: widget.trailing,
        ),
        divider,
        Expanded(child: _buildSlideBody(context, layout)),
      ],
    );
    if (fullPage) return shell;
    final panelActive = _sidePanelActive;
    final background = panelActive
        ? ExcludeSemantics(
            excluding: true,
            child: ExcludeFocus(
              excluding: true,
              child: IgnorePointer(
                ignoring: true,
                child: TickerMode(enabled: false, child: shell),
              ),
            ),
          )
        : shell;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: background),
        if (panelActive)
          Positioned.fill(child: _buildPortraitSidePanel(context, layout))
        else
          Positioned.fill(child: _buildHiddenSideLayer()),
      ],
    );
  }

  Widget _buildPortraitSidePanel(BuildContext context, PircLayout layout) {
    final colors = PircColorTokens.of(context);
    final policy = _currentPolicy;
    final width = layout.sideWidth;
    final progress = _sideProgress.clamp(0.0, 1.0);
    final dragging = _sidePhase == _SidePhase.dragging;
    final fadeOnly = !policy.moves && !dragging;
    final offsetFraction = fadeOnly ? 0.0 : 1 - progress;
    final panelOpacity = fadeOnly ? progress : 1.0;
    final scrimToken = colors['scrim'];
    final scrimColor = scrimToken.withValues(alpha: scrimToken.a * progress);
    final active = _sideMounted;
    final interactive = _sideInteractive;
    final barrierDismiss =
        widget.onSideDismiss != null &&
        (_sidePhase == _SidePhase.open || _sidePhase == _SidePhase.entering);
    final overlay = Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: GestureDetector(
            key: PircSideKeys.barrier,
            behavior: HitTestBehavior.opaque,
            onTap: barrierDismiss ? _requestSideDismiss : null,
            child: ColoredBox(key: PircSideKeys.scrim, color: scrimColor),
          ),
        ),
        Positioned(
          top: 0,
          right: 0,
          bottom: 0,
          width: width,
          child: FractionalTranslation(
            translation: Offset(offsetFraction, 0),
            child: Opacity(
              opacity: panelOpacity.clamp(0.0, 1.0),
              child: DecoratedBox(
                key: PircSideKeys.panel,
                decoration: BoxDecoration(
                  color: colors['surface.layer'],
                  boxShadow:
                      Theme.of(
                        context,
                      ).extension<PircElevationTokens>()?.float ??
                      const [],
                ),
                child: _sidePaneBase(
                  child: _sideWidget,
                  visible: active,
                  interactive: interactive,
                ),
              ),
            ),
          ),
        ),
      ],
    );
    return _PircSideDismissDetector(
      paneWidth: width,
      isEnabled: _canStartSideDismiss,
      onBegin: _beginSideDismiss,
      onUpdate: _updateSideDismiss,
      onEnd: _endSideDismiss,
      onCancel: _cancelSideDismissGesture,
      child: overlay,
    );
  }

  Widget _buildLandscapeArea(BuildContext context, PircLayout layout) {
    final active = _sideMounted;
    final progress = active ? _sideProgress.clamp(0.0, 1.0) : 0.0;
    final contentOpacity = active ? 1 - progress : 1.0;
    final contentPainted = active ? progress < 1 : true;
    final contentInteractive = !active;
    final content = Positioned.fill(
      child: Offstage(
        offstage: !contentPainted,
        child: TickerMode(
          enabled: contentPainted && contentInteractive,
          child: ExcludeSemantics(
            excluding: !contentInteractive,
            child: ExcludeFocus(
              excluding: !contentInteractive,
              child: IgnorePointer(
                ignoring: !contentInteractive,
                child: _PircPaneVisibility(
                  visible: contentPainted,
                  child: _crossfadeContent(
                    context,
                    layout,
                    areaVisible: contentPainted,
                    opacity: contentOpacity.clamp(0.0, 1.0),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final side = Positioned.fill(
      child: Opacity(
        opacity: active ? progress : 0.0,
        child: _sidePaneBase(
          child: _sideWidget,
          visible: active,
          interactive: _sideInteractive,
        ),
      ),
    );
    return Stack(fit: StackFit.expand, children: [content, side]);
  }

  Widget _buildDesktopBody(
    BuildContext context,
    PircLayout layout,
    Widget divider,
  ) {
    final active = _sideMounted;
    final policy = _currentPolicy;
    final progress = active ? _sideProgress.clamp(0.0, 1.0) : 0.0;
    final double slotProgress;
    final double sideOpacity;
    if (policy.isFull) {
      slotProgress = progress;
      sideOpacity = 1;
    } else if (policy.isReduced) {
      // Reduced motion keeps the pane at its final width and fades it; the
      // slot collapses once the pane is gone.
      slotProgress = active ? 1.0 : 0.0;
      sideOpacity = progress;
    } else {
      slotProgress = progress;
      sideOpacity = progress > 0 ? 1.0 : 0.0;
    }
    final dividerWidth = slotProgress;
    final sideSlot = SizedBox(
      width: layout.sideWidth * slotProgress,
      height: double.infinity,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          minWidth: layout.sideWidth,
          maxWidth: layout.sideWidth,
          child: Opacity(
            opacity: sideOpacity.clamp(0.0, 1.0),
            child: _sidePaneBase(
              child: _sideWidget,
              visible: active,
              interactive: _sideInteractive,
            ),
          ),
        ),
      ),
    );
    return Row(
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
        Expanded(child: _crossfadeContent(context, layout, areaVisible: true)),
        if (dividerWidth > 0) SizedBox(width: dividerWidth, child: divider),
        sideSlot,
      ],
    );
  }
}

/// Wraps the portrait panel overlay in a translucent rightward drag detector.
/// It never adds an opaque layer, so taps, panel children, vertical scrolling,
/// text selection and horizontal child scrolling keep their own gestures.
class _PircSideDismissDetector extends StatefulWidget {
  const _PircSideDismissDetector({
    required this.paneWidth,
    required this.isEnabled,
    required this.onBegin,
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
    required this.child,
  });

  final double paneWidth;
  final bool Function() isEnabled;
  final bool Function() onBegin;
  final ValueChanged<double> onUpdate;
  final ValueChanged<double> onEnd;
  final VoidCallback onCancel;
  final Widget child;

  @override
  State<_PircSideDismissDetector> createState() =>
      _PircSideDismissDetectorState();
}

class _PircSideDismissDetectorState extends State<_PircSideDismissDetector> {
  Offset _downLocal = Offset.zero;
  bool _active = false;
  bool _thresholdHaptic = false;

  void _handleDown(DragDownDetails details) {
    _downLocal = details.localPosition;
    _active = false;
    _thresholdHaptic = false;
  }

  void _handleStart(DragStartDetails details) {
    if (!widget.onBegin()) {
      _active = false;
      return;
    }
    _active = true;
    _thresholdHaptic = false;
    _report(details.localPosition);
  }

  void _handleUpdate(DragUpdateDetails details) {
    if (!_active) return;
    _report(details.localPosition);
  }

  void _handleEnd(DragEndDetails details) {
    if (!_active) return;
    _active = false;
    widget.onEnd(details.primaryVelocity ?? 0);
  }

  void _handleCancel() {
    if (!_active) return;
    _active = false;
    widget.onCancel();
  }

  void _report(Offset localPosition) {
    final width = widget.paneWidth;
    if (width <= 0) return;
    final displacement = (localPosition.dx - _downLocal.dx) / width;
    if (!_thresholdHaptic && displacement > PircThresholds.gestureCommit) {
      _thresholdHaptic = true;
      PircHaptics.light(context);
    }
    widget.onUpdate(displacement);
  }

  @override
  Widget build(BuildContext context) {
    final gestureSettings = MediaQuery.maybeGestureSettingsOf(context);
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        _SideDismissDragRecognizer:
            GestureRecognizerFactoryWithHandlers<_SideDismissDragRecognizer>(
              () => _SideDismissDragRecognizer(debugOwner: this),
              (recognizer) {
                recognizer
                  ..isEnabled = widget.isEnabled
                  ..dragStartBehavior = DragStartBehavior.start
                  ..gestureSettings = gestureSettings
                  ..onDown = _handleDown
                  ..onStart = _handleStart
                  ..onUpdate = _handleUpdate
                  ..onEnd = (details) {
                    if (recognizer._cancelledByPointerCancel) {
                      _handleCancel();
                    } else {
                      _handleEnd(details);
                    }
                  }
                  ..onCancel = _handleCancel;
              },
            ),
      },
      child: widget.child,
    );
  }
}

class _SideDismissDragRecognizer extends HorizontalDragGestureRecognizer {
  _SideDismissDragRecognizer({super.debugOwner});

  bool Function() isEnabled = _alwaysEnabled;
  static bool _alwaysEnabled() => true;
  bool _cancelledByPointerCancel = false;

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerCancelEvent) {
      _cancelledByPointerCancel = true;
      try {
        super.handleEvent(event);
      } finally {
        _cancelledByPointerCancel = false;
      }
      return;
    }
    super.handleEvent(event);
  }

  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) => false;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (!isEnabled()) return false;
    return super.isPointerAllowed(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    if (globalDistanceMoved <= 0) return false;
    return super.hasSufficientGlobalDistanceToAccept(
      pointerDeviceKind,
      deviceTouchSlop,
    );
  }
}
