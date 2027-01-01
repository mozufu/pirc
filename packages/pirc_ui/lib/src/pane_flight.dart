part of 'adaptive_scaffold.dart';

/// Which transition owns an avatar flight.
enum _PaneFlightKind {
  /// A content pane push, pop or back gesture.
  transition,

  /// A side pane opening over the content.
  sideOpen,

  /// A side pane closing back to the content.
  sideClose,

  /// A rightward drag dismissing the side panel, following the finger.
  sideDrag,
}

/// A visible avatar anchor captured before a pane transition starts.
class _PaneAnchorSnapshot {
  const _PaneAnchorSnapshot({
    required this.potId,
    required this.role,
    required this.rect,
    required this.anchor,
  });

  final String potId;
  final PircPaneAnchorRole role;
  final Rect rect;
  final _PircPaneAnchorState anchor;
}

/// A transition waiting for its destination endpoint to be laid out.
class _PendingPaneFlight {
  const _PendingPaneFlight({
    required this.id,
    required this.direction,
    required this.sources,
    required this.layout,
    required this.hostSize,
    required this.kind,
  });

  final int id;
  final PircPaneDirection direction;
  final List<_PaneAnchorSnapshot> sources;
  final PircLayout layout;
  final Size hostSize;
  final _PaneFlightKind kind;
}

/// The resolved flight overlay between two visible rectangles.
class _ActivePaneFlight {
  _ActivePaneFlight({
    required this.potId,
    required this.sourceRole,
    required this.destinationRole,
    required this.sourceRect,
    required this.destinationRect,
    required this.shuttle,
    required this.kind,
    required this.layout,
    required this.hostSize,
    required this.trackSource,
    required this.trackDestination,
    required this.followsPane,
    required this.followsSide,
  });

  final String potId;
  final PircPaneAnchorRole sourceRole;
  final PircPaneAnchorRole destinationRole;
  final Rect sourceRect;
  final Rect destinationRect;
  final Widget shuttle;
  final _PaneFlightKind kind;
  final PircLayout layout;
  final Size hostSize;

  /// Whether the endpoint was still mounted when the flight resolved and
  /// must keep a visible anchor while the overlay is drawn. A source removed
  /// by the navigation itself (a full-page side becoming another content
  /// page) keeps its captured rectangle instead.
  final bool trackSource;
  final bool trackDestination;

  /// Whether the overlay follows pane progress directly (finger drag and its
  /// cancel animation) instead of the separate flight animation.
  bool followsPane;

  /// Whether the overlay follows side panel drag progress directly.
  bool followsSide;

  Rect rectAt(double progress) {
    final t = progress.clamp(0.0, 1.0).toDouble();
    return Rect.lerp(sourceRect, destinationRect, t)!;
  }

  bool hides(String potId, PircPaneAnchorRole role) =>
      potId == this.potId && (role == sourceRole || role == destinationRole);
}

extension _PaneFlightState on _AdaptiveScaffoldState {
  bool _canStartPaneFlight() =>
      mounted &&
      widget.avatarMovement &&
      !_flightSuppressed &&
      _currentPolicy.isFull &&
      !_isWide &&
      (_currentLayout == PircLayout.compact ||
          _currentLayout == PircLayout.portrait);

  int _sourceRoleRank(PircPaneAnchorRole role) => switch (role) {
    PircPaneAnchorRole.appearance => 0,
    PircPaneAnchorRole.profile => 1,
    PircPaneAnchorRole.header => 2,
    PircPaneAnchorRole.list => 3,
  };

  void _schedulePaneFlight(PircPaneDirection direction) {
    if (!_canStartPaneFlight()) return;
    final sources = _anchors.snapshotVisible();
    if (sources.isEmpty) return;
    final id = ++_flightToken;
    _pendingFlight = _PendingPaneFlight(
      id: id,
      direction: direction,
      sources: sources,
      layout: _currentLayout,
      hostSize: Size(_currentHostWidth, _currentHostHeight),
      kind: _PaneFlightKind.transition,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingFlight?.id != id) return;
      _resolvePendingPaneFlight();
    });
  }

  void _beginSidePanelDragFlight() {
    final hadFlight = _flight != null || _pendingFlight != null;
    if (!_canStartPaneFlight() || _phase != PircPanePhase.idle) {
      if (hadFlight) _retractPaneFlight(rebuild: false);
      return;
    }
    final sources = _anchors.snapshotVisible();
    if (hadFlight) _completePaneFlight(rebuild: false);
    if (sources.isEmpty) return;
    final id = ++_flightToken;
    _pendingFlight = _PendingPaneFlight(
      id: id,
      direction: PircPaneDirection.back,
      sources: sources,
      layout: _currentLayout,
      hostSize: Size(_currentHostWidth, _currentHostHeight),
      kind: _PaneFlightKind.sideDrag,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingFlight?.id != id) return;
      _resolvePendingPaneFlight();
    });
  }

  void _maybeScheduleSideFlight(Widget? oldSide, Widget? newSide) {
    final had = oldSide != null;
    final has = newSide != null;
    if (had == has) {
      if (oldSide != null &&
          newSide != null &&
          _paneIdentityOf(oldSide) != _paneIdentityOf(newSide) &&
          (_flight != null || _pendingFlight != null)) {
        _retractPaneFlight(rebuild: false);
      }
      return;
    }
    if (_flight != null || _pendingFlight != null) {
      final active = _flight;
      final pending = _pendingFlight;
      if (!has) {
        if (active != null &&
            (active.kind == _PaneFlightKind.sideClose ||
                (active.kind == _PaneFlightKind.sideDrag &&
                    !active.followsSide))) {
          return;
        }
        if (active == null &&
            pending != null &&
            pending.kind == _PaneFlightKind.sideClose) {
          return;
        }
      }
      _retractPaneFlight(rebuild: false);
      return;
    }
    if (!_canStartPaneFlight() || _phase != PircPanePhase.idle) return;
    final sources = _anchors.snapshotVisible();
    if (sources.isEmpty) return;
    final id = ++_flightToken;
    _pendingFlight = _PendingPaneFlight(
      id: id,
      direction: has ? PircPaneDirection.forward : PircPaneDirection.back,
      sources: sources,
      layout: _currentLayout,
      hostSize: Size(_currentHostWidth, _currentHostHeight),
      kind: has ? _PaneFlightKind.sideOpen : _PaneFlightKind.sideClose,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingFlight?.id != id) return;
      _resolvePendingPaneFlight();
    });
  }

  WidgetBuilder? _flightBuilderFor(_PircPaneAnchorState anchor) {
    final builder = anchor.widget.flightBuilder;
    if (builder != null) return builder;
    final shuttle = _defaultFlightShuttle(anchor.widget.child);
    if (shuttle == null) return null;
    return (_) => shuttle;
  }

  Widget? _defaultFlightShuttle(Widget? widget) {
    if (widget == null) return null;
    if (widget.key == null) return widget;
    // Only a childless keyed placeholder can be copied safely. Any keyed
    // visual subtree needs an explicit flightBuilder; otherwise skip the
    // flight and leave the original anchor visible.
    if (widget is SizedBox && widget.child == null) {
      return SizedBox(width: widget.width, height: widget.height);
    }
    return null;
  }

  Rect _settledDestinationRect(_PaneAnchorSnapshot destination) {
    final p = _progress.clamp(0.0, 1.0).toDouble();
    final width = _lastPaneWidth;
    final double topFraction;
    final double retreat;
    if (_phase == PircPanePhase.forward) {
      topFraction = 1 - p;
      retreat = p;
    } else if (_phase == PircPanePhase.back ||
        _phase == PircPanePhase.dragging ||
        _phase == PircPanePhase.cancelling) {
      if (_direction == PircPaneDirection.back) {
        topFraction = p;
        retreat = 1 - p;
      } else {
        topFraction = 1 - p;
        retreat = p;
      }
    } else {
      topFraction = 0;
      retreat = 0;
    }
    if (destination.role == PircPaneAnchorRole.list) {
      return destination.rect.shift(
        Offset(PircGeometry.pageRetreatRatio * retreat * width, 0),
      );
    }
    if (_direction == PircPaneDirection.forward &&
        _phase == PircPanePhase.forward) {
      return destination.rect.shift(Offset(-topFraction * width, 0));
    }
    return destination.rect.shift(
      Offset(PircGeometry.pageRetreatRatio * retreat * width, 0),
    );
  }

  Rect _settledSideDestinationRect(
    _PaneAnchorSnapshot destination,
    _PaneFlightKind kind,
  ) {
    final fullPage = _isFullPageSide(_currentLayout);
    final width = fullPage ? _lastPaneWidth : _currentLayout.sideWidth;
    final progress = _sideProgress.clamp(0.0, 1.0).toDouble();
    if (kind == _PaneFlightKind.sideOpen &&
        destination.role != PircPaneAnchorRole.list) {
      return destination.rect.shift(Offset(-(1 - progress) * width, 0));
    }
    if (kind == _PaneFlightKind.sideClose && fullPage) {
      // The page below is still coming back from under the side page.
      return destination.rect.shift(
        Offset(PircGeometry.pageRetreatRatio * progress * width, 0),
      );
    }
    return destination.rect;
  }

  void _resolvePendingPaneFlight() {
    final pending = _pendingFlight;
    _pendingFlight = null;
    if (pending == null || !mounted || !_canStartPaneFlight()) return;
    if (pending.layout != _currentLayout ||
        pending.hostSize != Size(_currentHostWidth, _currentHostHeight)) {
      return;
    }
    if (pending.kind == _PaneFlightKind.transition) {
      if (_phase == PircPanePhase.cancelling || _phase == PircPanePhase.idle) {
        return;
      }
    } else if (pending.kind == _PaneFlightKind.sideOpen) {
      if (widget.side == null ||
          (_sidePhase != _SidePhase.entering &&
              _sidePhase != _SidePhase.open)) {
        return;
      }
    } else if (pending.kind == _PaneFlightKind.sideClose) {
      if (_sidePhase != _SidePhase.closing && _sidePhase != _SidePhase.hidden) {
        return;
      }
    } else {
      if (_sidePhase != _SidePhase.dragging &&
          _sidePhase != _SidePhase.cancelling &&
          _sidePhase != _SidePhase.closing) {
        return;
      }
    }
    final direction = pending.direction;
    if (pending.kind == _PaneFlightKind.transition) {
      if (direction != _direction) return;
      if (_phase == PircPanePhase.forward &&
          direction != PircPaneDirection.forward) {
        return;
      }
      if ((_phase == PircPanePhase.back || _phase == PircPanePhase.dragging) &&
          direction != PircPaneDirection.back) {
        return;
      }
      if (_lastPaneWidth <= 0) return;
    }

    final current = _anchors.snapshotVisible();
    if (current.isEmpty) return;
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    final orderedSources = [...pending.sources]
      ..sort(
        (a, b) => _sourceRoleRank(a.role).compareTo(_sourceRoleRank(b.role)),
      );
    final orderedTargets = [...current]
      ..sort(
        (a, b) => _sourceRoleRank(a.role).compareTo(_sourceRoleRank(b.role)),
      );
    _PaneAnchorSnapshot? source;
    _PaneAnchorSnapshot? destination;
    Rect? destinationRect;
    WidgetBuilder? shuttleBuilder;
    for (final candidate in orderedSources) {
      if (candidate.potId.isEmpty) continue;
      if (!screen.overlaps(candidate.rect)) continue;
      for (final target in orderedTargets) {
        if (target.potId != candidate.potId || target.role == candidate.role) {
          continue;
        }
        final builder = _flightBuilderFor(target.anchor);
        if (builder == null) continue;
        source = candidate;
        destination = target;
        shuttleBuilder = builder;
        destinationRect = pending.kind == _PaneFlightKind.transition
            ? _settledDestinationRect(target)
            : _settledSideDestinationRect(target, pending.kind);
        break;
      }
      if (source != null) break;
    }
    if (source == null || destination == null || destinationRect == null) {
      return;
    }
    if (!screen.overlaps(destinationRect)) return;
    final sourceTracked = _anchors.rectFor(source.potId, source.role) != null;
    final shuttle = shuttleBuilder!(context);
    final sideFlight = pending.kind != _PaneFlightKind.transition;
    final followsPane =
        pending.kind == _PaneFlightKind.transition &&
        _phase == PircPanePhase.dragging;
    final followsSide =
        pending.kind == _PaneFlightKind.sideDrag &&
        (_sidePhase == _SidePhase.dragging ||
            _sidePhase == _SidePhase.cancelling);
    final sideDragProgress = (1 - _sideProgress.clamp(0.0, 1.0)).toDouble();
    if (pending.kind == _PaneFlightKind.sideDrag &&
        !followsSide &&
        sideDragProgress >= 1 - 1e-6) {
      return;
    }
    final flight = _ActivePaneFlight(
      potId: source.potId,
      sourceRole: source.role,
      destinationRole: destination.role,
      sourceRect: source.rect,
      destinationRect: destinationRect,
      shuttle: shuttle,
      kind: pending.kind,
      layout: _currentLayout,
      hostSize: Size(_currentHostWidth, _currentHostHeight),
      trackSource: sideFlight ? false : sourceTracked,
      trackDestination: true,
      followsPane: followsPane,
      followsSide: followsSide,
    );
    _flightAnim.stop();
    _flight = flight;
    if (followsPane) {
      _flightAnim.value = _progress.clamp(0.0, 1.0);
    } else if (pending.kind == _PaneFlightKind.sideDrag) {
      _flightAnim.value = sideDragProgress;
      if (!followsSide) {
        _flightAnim.animateTo(
          1,
          duration: PircMotion.flightBack,
          curve: PircMotion.ease,
        );
      }
    } else if (direction == PircPaneDirection.forward) {
      _flightAnim.value = 0;
      _flightAnim.animateTo(
        1,
        duration: PircMotion.flight,
        curve: PircMotion.enterCurve,
      );
    } else {
      _flightAnim.value = pending.kind == _PaneFlightKind.transition
          ? _progress.clamp(0.0, 1.0)
          : 0.0;
      _flightAnim.animateTo(
        1,
        duration: PircMotion.flightBack,
        curve: PircMotion.ease,
      );
    }
    _flightRebuild();
  }

  bool _flightEndpointsAlive() {
    final flight = _flight;
    if (flight == null) return false;
    if (flight.kind == _PaneFlightKind.transition) {
      // The pane transition can finish before the longer avatar flight. Its
      // source layer is then hidden or unmounted on purpose; only an endpoint
      // that disappears while the pane is still transitioning retracts the
      // overlay.
      if (_phase == PircPanePhase.idle) return true;
    }
    if (flight.trackSource &&
        _anchors.rectFor(flight.potId, flight.sourceRole) == null) {
      return false;
    }
    if (flight.trackDestination &&
        _anchors.rectFor(flight.potId, flight.destinationRole) == null) {
      return false;
    }
    return true;
  }

  void _onFlightAnimTick() {
    if (_flight == null) return;
    if (!_flightEndpointsAlive()) {
      _retractPaneFlight(
        suppressUntilIdle: _retractSuppressesNextFlight(),
        rebuild: false,
      );
      _flightRebuild();
      return;
    }
    _flightRebuild();
  }

  void _onFlightAnimStatus(AnimationStatus status) {
    if (_flight == null) return;
    if (status != AnimationStatus.completed) return;
    if (!_flightEndpointsAlive()) {
      _retractPaneFlight(suppressUntilIdle: _retractSuppressesNextFlight());
      return;
    }
    _completePaneFlight();
  }

  void _completePaneFlight({bool rebuild = true}) {
    _flightAnim.stop();
    if (_flight == null) return;
    _flight = null;
    if (rebuild) _flightRebuild();
  }

  bool _retractSuppressesNextFlight() =>
      _phase != PircPanePhase.idle ||
      (_pendingFlight != null &&
          _pendingFlight!.kind == _PaneFlightKind.transition);

  void _retractPaneFlight({
    bool suppressUntilIdle = false,
    bool rebuild = true,
  }) {
    _flightToken++;
    _pendingFlight = null;
    if (suppressUntilIdle) _flightSuppressed = true;
    if (_flight == null) return;
    _flightAnim.stop();
    _flight = null;
    if (rebuild) _flightRebuild();
  }

  void _onPaneContentChangedForFlight(Object newId) {
    if (_phase == PircPanePhase.back) {
      final expected = newId == _basePaneIdentity
          ? _active == null && _preview == null
          : _active?.identity == newId || _preview?.identity == newId;
      if (expected) return;
    }
    final hadFlight = _flight != null;
    final hadPending = _pendingFlight != null;
    if (!hadFlight && !hadPending) {
      if (_phase != PircPanePhase.idle) _flightSuppressed = true;
      return;
    }
    _retractPaneFlight(suppressUntilIdle: true, rebuild: false);
  }

  void _onFlightPolicyChange(PircMotionPolicy policy) {
    if (policy.isFull) return;
    final pendingPane =
        _pendingFlight != null &&
        _pendingFlight!.kind == _PaneFlightKind.transition;
    final paneTransition = _phase != PircPanePhase.idle || pendingPane;
    final active = _flight != null || _pendingFlight != null;
    if (active) {
      _retractPaneFlight(suppressUntilIdle: paneTransition, rebuild: false);
    } else if (_phase != PircPanePhase.idle) {
      _flightSuppressed = true;
    }
  }

  void _startFlightBackFromDrag(double fromProgress) {
    final flight = _flight;
    if (flight == null) return;
    flight.followsPane = false;
    _flightAnim.stop();
    final start = fromProgress.clamp(0.0, 1.0).toDouble();
    if (start >= 1 - 1e-6) {
      _completePaneFlight(rebuild: false);
      return;
    }
    _flightAnim.value = start;
    _flightAnim.animateTo(
      1,
      duration: PircMotion.flightBack,
      curve: PircMotion.ease,
    );
  }

  void _startSideFlightCloseFromDrag(double fromProgress) {
    final flight = _flight;
    if (flight == null || flight.kind != _PaneFlightKind.sideDrag) return;
    flight.followsSide = false;
    _flightAnim.stop();
    final start = fromProgress.clamp(0.0, 1.0).toDouble();
    if (start >= 1 - 1e-6) {
      _completePaneFlight(rebuild: false);
      return;
    }
    _flightAnim.value = start;
    _flightAnim.animateTo(
      1,
      duration: PircMotion.flightBack,
      curve: PircMotion.ease,
    );
  }

  void _checkFlightLayout(PircLayout layout, Size hostSize) {
    final pending = _pendingFlight;
    if (pending != null &&
        (pending.layout != layout || pending.hostSize != hostSize)) {
      _retractPaneFlight(
        suppressUntilIdle: pending.kind == _PaneFlightKind.transition,
        rebuild: false,
      );
    }
    final flight = _flight;
    if (flight == null) return;
    if (flight.kind == _PaneFlightKind.sideDrag &&
        flight.followsSide &&
        _sidePhase == _SidePhase.open) {
      _completePaneFlight(rebuild: false);
      return;
    }
    if (flight.layout != layout ||
        flight.hostSize != hostSize ||
        !widget.avatarMovement ||
        !_currentPolicy.isFull ||
        !_flightAllowedLayout(layout) ||
        !_flightEndpointsAlive()) {
      _retractPaneFlight(
        suppressUntilIdle:
            flight.kind == _PaneFlightKind.transition &&
            _phase != PircPanePhase.idle,
        rebuild: false,
      );
    }
  }

  bool _flightAllowedLayout(PircLayout layout) =>
      layout == PircLayout.compact || layout == PircLayout.portrait;

  double _flightRectProgress() {
    final flight = _flight;
    if (flight == null) return 0;
    if (flight.followsSide &&
        (_sidePhase == _SidePhase.dragging ||
            _sidePhase == _SidePhase.cancelling)) {
      return (1 - _sideProgress.clamp(0.0, 1.0)).toDouble();
    }
    if (flight.followsPane &&
        (_phase == PircPanePhase.dragging ||
            _phase == PircPanePhase.cancelling)) {
      return _progress.clamp(0.0, 1.0).toDouble();
    }
    return _flightAnim.value.clamp(0.0, 1.0).toDouble();
  }

  void _scheduleFlightEndpointCheck() {
    if (_flight == null || _flightEndpointCheckScheduled) return;
    final flight = _flight;
    _flightEndpointCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _flightEndpointCheckScheduled = false;
      if (!mounted || !identical(_flight, flight)) return;
      if (!_flightEndpointsAlive()) {
        _retractPaneFlight(suppressUntilIdle: _retractSuppressesNextFlight());
      }
    });
  }

  Widget? _buildPaneFlightOverlay(BuildContext layoutContext) {
    final flight = _flight;
    if (flight == null) return null;
    _scheduleFlightEndpointCheck();
    final rect = flight.rectAt(_flightRectProgress());
    var origin = Offset.zero;
    final render = layoutContext.findRenderObject();
    if (render is RenderBox && render.attached) {
      origin = render.localToGlobal(Offset.zero);
    }
    return Positioned.fromRect(
      rect: rect.shift(-origin),
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: SizedBox.expand(
            key: PircPaneKeys.flight,
            child: FittedBox(fit: BoxFit.fill, child: flight.shuttle),
          ),
        ),
      ),
    );
  }
}
