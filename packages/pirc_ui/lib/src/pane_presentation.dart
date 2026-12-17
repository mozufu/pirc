part of 'adaptive_scaffold.dart';

/// Pane presentation helpers shared by compact, portrait and wide layouts.
///
/// Kept as an extension on the scaffold state so the layout code stays
/// separate from the transition state machine while using the same library.
extension _PanePresentation on _AdaptiveScaffoldState {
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

    if (policy.isFull ||
        _phase == PircPanePhase.idle ||
        _phase == PircPanePhase.dragging) {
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
    final sideCovers =
        hasSide && (layout == PircLayout.compact || widget.sideFullPage);
    final slide = _PircPaneVisibility(
      visible: !sideCovers,
      child: _slideContent(context, layout),
    );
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
}
