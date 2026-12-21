part of 'bubble.dart';

/// The body of a [Bubble] inside a [BubbleReading] scope: folded preview,
/// selection and whole-message actions, and optional grapheme-cluster reveal.
class _BubbleReadingBody extends StatefulWidget {
  const _BubbleReadingBody({
    super.key,
    required this.text,
    required this.style,
    required this.meta,
    this.onSelectingChanged,
  });

  final Object text;
  final TextStyle style;
  final String? meta;
  final ValueChanged<bool>? onSelectingChanged;

  @override
  State<_BubbleReadingBody> createState() => _BubbleReadingBodyState();
}

class _BubbleReadingBodyState extends State<_BubbleReadingBody> {
  static final _revealTick = Duration(
    milliseconds: PircMotion.streamTail.inMilliseconds ~/ 3,
  );

  // Measurement cache: content, width, font, scale and viewport baseline.
  Object? _cachedText;
  double? _cachedWidth;
  double? _cachedViewportHeight;
  TextScaler? _cachedScaler;
  TextStyle? _cachedStyle;
  TextStyle? _cachedSpacingOverride;
  TextDirection? _cachedDirection;
  Locale? _cachedLocale;
  TextAlign? _cachedAlign;
  TextWidthBasis? _cachedBasis;
  TextHeightBehavior? _cachedHeightBehavior;
  _BubbleFoldLayout? _fold;

  // Reveal state. Already-received text is revealed by grapheme cluster
  // batches; range getters keep it idempotent across dependency rebuilds.
  Timer? _revealTimer;
  String? _revealSource;
  _BubbleFoldLayout? _revealCountFold;
  bool _revealHasCounts = false;
  int _revealShown = 0;
  int _revealTotal = 0;
  int _revealPreview = 0;
  int _revealLimit = 0;
  int _revealBatch = 2;
  bool _revealActive = false;
  bool _revealConsumed = false;
  bool _hasSelection = false;
  bool _selecting = false;
  bool _selectionMade = false;
  bool _menuOpen = false;
  final _selectionKey = GlobalKey<SelectionAreaState>(
    debugLabel: 'bubble-selection',
  );

  // Fold motion choice. Only a transition between collapsed and expanded
  // decides whether the height change is short or spans a viewport.
  bool? _lastExpanded;
  bool _crossScreenFold = false;

  @override
  void dispose() {
    _cancelRevealTimer();
    super.dispose();
  }

  void _cancelRevealTimer() {
    _revealTimer?.cancel();
    _revealTimer = null;
  }

  void _ensureRevealTimer() {
    _revealTimer ??= Timer.periodic(_revealTick, (_) => _onRevealTick());
  }

  void _onRevealTick() {
    if (!mounted) {
      _cancelRevealTimer();
      return;
    }
    // Selection and its long-press menu take priority; changes wait until the
    // reader dismisses the selection.
    if (_hasSelection || _menuOpen) return;
    final limit = _revealLimit;
    final next = math.min(limit, _revealShown + _revealBatch);
    if (next >= limit) {
      _cancelRevealTimer();
      setState(() {
        _revealShown = _revealTotal;
        _revealActive = false;
        _revealConsumed = true;
      });
    } else {
      setState(() => _revealShown = next);
    }
  }

  int _revealBatchSize(int limit) => math.max(2, (limit / 30).ceil());

  void _computeRevealCounts(_BubbleFoldLayout fold) {
    final counts = _bubbleGraphemeCounts(fold.plainText, fold.previewCut);
    _revealTotal = counts.total;
    _revealPreview = fold.overflows ? counts.preview : counts.total;
    _revealCountFold = fold;
    _revealHasCounts = true;
  }

  void _syncReveal({
    required BubbleReading reading,
    required PircMotionPolicy policy,
    required _BubbleFoldLayout fold,
    required bool tickerEnabled,
  }) {
    final plain = fold.plainText;
    final raw = reading.reveal;
    final allowed = policy.allowsCharacterReveal && tickerEnabled;

    if (_revealSource != plain) {
      final grew = _revealSource != null && plain.startsWith(_revealSource!);
      final wasActive = _revealActive;
      _revealSource = plain;
      _revealHasCounts = false;
      if (!grew) {
        _cancelRevealTimer();
        _revealActive = false;
        _revealConsumed = false;
        _revealShown = 0;
      } else if (wasActive) {
        _revealConsumed = false;
      } else {
        // New text on a static or already revealed body shows directly; the
        // old prefix is never replayed.
        _cancelRevealTimer();
        _revealActive = false;
        _revealConsumed = true;
      }
    }

    if (!raw || !allowed) {
      if (_revealActive) {
        _cancelRevealTimer();
        _revealActive = false;
      }
      _revealConsumed = true;
      return;
    }

    // Never restart the same text: a false -> true flip, a completed reveal
    // and a motion policy change back to full all stay settled.
    if (_revealConsumed) {
      if (_revealActive) {
        _cancelRevealTimer();
        _revealActive = false;
      }
      return;
    }

    if (!_revealHasCounts || !identical(_revealCountFold, fold)) {
      _computeRevealCounts(fold);
    }
    final limit = (!reading.expanded && fold.overflows)
        ? _revealPreview
        : _revealTotal;
    if (_revealTotal == 0 || limit <= 0) {
      _cancelRevealTimer();
      _revealActive = false;
      _revealConsumed = true;
      _revealShown = _revealTotal;
      return;
    }

    if (_revealActive) {
      _revealLimit = limit;
      if (_revealShown >= limit) {
        _cancelRevealTimer();
        _revealActive = false;
        _revealConsumed = true;
        _revealShown = _revealTotal;
        return;
      }
      _revealBatch = _revealBatchSize(limit);
      if (!_hasSelection) _ensureRevealTimer();
      return;
    }

    final batch = _revealBatchSize(limit);
    if (_revealShown == 0) {
      _revealShown = math.min(limit, batch);
    }
    if (_revealShown >= limit) {
      _cancelRevealTimer();
      _revealActive = false;
      _revealConsumed = true;
      _revealShown = _revealTotal;
      return;
    }
    _revealActive = true;
    _revealLimit = limit;
    _revealBatch = batch;
    if (!_hasSelection) _ensureRevealTimer();
  }

  void _finishRevealFromTap() {
    if (!_revealActive) return;
    _cancelRevealTimer();
    setState(() {
      _revealActive = false;
      _revealConsumed = true;
      _revealShown = _revealTotal;
    });
  }

  void _toggleFold(BubbleReading reading) {
    _hasSelection = false;
    final wasSelecting = _selecting;
    if (wasSelecting) {
      _selectionKey.currentState?.selectableRegion.clearSelection();
    }
    if (_revealActive) {
      _cancelRevealTimer();
      setState(() {
        _revealActive = false;
        _revealConsumed = true;
        _revealShown = _revealTotal;
      });
    }
    if (wasSelecting) {
      setState(() {
        _selecting = false;
        _selectionMade = false;
      });
      widget.onSelectingChanged?.call(false);
    }
    reading.onExpandedChanged(!reading.expanded);
  }

  void enterSelectionMode() {
    if (_revealActive) _finishRevealFromTap();
    setState(() {
      _selecting = true;
      _selectionMade = false;
      _hasSelection = false;
    });
    widget.onSelectingChanged?.call(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_selecting) return;
      final region = _selectionKey.currentState?.selectableRegion;
      if (region == null) return;
      region.selectAll();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_selecting) return;
        _selectionKey.currentState?.selectableRegion.selectAll(
          SelectionChangedCause.toolbar,
        );
      });
    });
  }

  void setMenuOpen(bool open) {
    if (!mounted || _menuOpen == open) return;
    setState(() => _menuOpen = open);
  }

  void _onSelectionChanged(SelectedContent? content) {
    final selected = content != null && content.plainText.trim().isNotEmpty;
    if (selected && _selecting) _selectionMade = true;
    if (selected == _hasSelection) return;
    if (selected && _revealActive) _cancelRevealTimer();
    setState(() => _hasSelection = selected);
    if (!selected && _selecting && _selectionMade) {
      _selectionMade = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_selecting) return;
        setState(() {
          _selecting = false;
          _hasSelection = false;
        });
        widget.onSelectingChanged?.call(false);
      });
    }
  }

  _BubbleFoldLayout _foldFor(
    BuildContext context,
    BubbleReading reading,
    double width,
  ) {
    final defaultTextStyle = DefaultTextStyle.of(context);
    final spacingOverride = TextStyle(
      height: MediaQuery.maybeLineHeightScaleFactorOverrideOf(context),
      letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
      wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
    );
    final effectiveStyle = _resolveBubbleStyle(
      context,
      widget.style,
      spacingOverride: spacingOverride,
    );
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final locale = Localizations.maybeLocaleOf(context);
    final align = defaultTextStyle.textAlign ?? TextAlign.start;
    final basis = defaultTextStyle.textWidthBasis;
    final heightBehavior =
        defaultTextStyle.textHeightBehavior ??
        DefaultTextHeightBehavior.maybeOf(context);

    final reusable =
        _fold != null &&
        _sameBubbleText(_cachedText, widget.text) &&
        _cachedWidth == width &&
        _cachedViewportHeight == reading.viewportHeight &&
        _cachedScaler == scaler &&
        _cachedStyle == effectiveStyle &&
        _cachedSpacingOverride == spacingOverride &&
        _cachedDirection == direction &&
        _cachedLocale == locale &&
        _cachedAlign == align &&
        _cachedBasis == basis &&
        _cachedHeightBehavior == heightBehavior;
    if (reusable) return _fold!;

    final measured = _measureBubbleFold(
      text: widget.text,
      effectiveStyle: effectiveStyle,
      spacingOverride: spacingOverride,
      width: width,
      viewportHeight: reading.viewportHeight,
      textScaler: scaler,
      textDirection: direction,
      locale: locale,
      textAlign: align,
      textWidthBasis: basis,
      textHeightBehavior: heightBehavior,
    );
    _cachedText = widget.text;
    _cachedWidth = width;
    _cachedViewportHeight = reading.viewportHeight;
    _cachedScaler = scaler;
    _cachedStyle = effectiveStyle;
    _cachedSpacingOverride = spacingOverride;
    _cachedDirection = direction;
    _cachedLocale = locale;
    _cachedAlign = align;
    _cachedBasis = basis;
    _cachedHeightBehavior = heightBehavior;
    _fold = measured;
    return measured;
  }

  bool _isCrossScreenFold(_BubbleFoldLayout fold, double viewportHeight) {
    if (!fold.overflows || !viewportHeight.isFinite || viewportHeight <= 0) {
      return false;
    }
    final delta = (fold.estimatedFullHeight - fold.previewHeight).abs();
    return delta > viewportHeight;
  }

  Widget _buildSelectionMenu(
    BuildContext context,
    SelectableRegionState state,
    BubbleReading reading,
  ) {
    return pircMessageSelectionMenu(
      context,
      state,
      onCopyWhole: reading.onCopyWhole,
      copyWholeLabel: reading.copyWholeLabel,
      shareLabel: reading.shareLabel,
      onShareWhole: reading.onShareWhole,
    );
  }

  Widget _foldButton(
    BuildContext context,
    BubbleReading reading,
    Color iconColor,
  ) {
    final label = reading.expanded
        ? reading.collapseLabel
        : reading.expandLabel;
    final icon = reading.expanded
        ? LucideIcons.chevronUp
        : LucideIcons.chevronDown;
    final colors = PircColorTokens.of(context);
    final style = pircTextButtonStyle(colors, Theme.of(context).textTheme)
        .copyWith(
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          minimumSize: const WidgetStatePropertyAll(
            Size(0, PircSize.touchTargetMin),
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          alignment: Alignment.centerLeft,
        );
    void toggle() => _toggleFold(reading);
    return Semantics(
      container: true,
      button: true,
      expanded: reading.expanded,
      label: label,
      onTap: toggle,
      excludeSemantics: true,
      child: TextButton(
        onPressed: toggle,
        style: style,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: PircSpacing.stackXs,
          children: [
            Flexible(child: Text(label)),
            Icon(icon, size: PircSize.iconInline, color: iconColor),
          ],
        ),
      ),
    );
  }

  Widget _meta(BuildContext context, Color color) {
    final meta = widget.meta;
    if (meta == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        meta,
        style: TextStyle(
          fontSize: PircType.caption.size,
          height: 18 / PircType.caption.size,
          color: color,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reading = BubbleReading.maybeOf(context);
    final colors = PircColorTokens.of(context);
    if (reading == null) {
      // Bubble only builds this body inside a reading scope; keep a safe
      // fallback if a caller mounts it directly.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          widget.text is InlineSpan
              ? Text.rich(widget.text as InlineSpan, style: widget.style)
              : Text('${widget.text}', style: widget.style),
          if (widget.meta != null) _meta(context, colors['text.muted']),
        ],
      );
    }
    final policy = PircMotionPolicy.of(context);
    final tickerEnabled = TickerMode.valuesOf(context).enabled;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 100000.0;
        final fold = _foldFor(context, reading, width);
        reading.onPreviewMeasured?.call(fold.overflows);
        _syncReveal(
          reading: reading,
          policy: policy,
          fold: fold,
          tickerEnabled: tickerEnabled,
        );

        final expanded = reading.expanded;
        if (_lastExpanded == null) {
          _lastExpanded = expanded;
          _crossScreenFold = false;
        } else if (_lastExpanded != expanded) {
          _lastExpanded = expanded;
          _hasSelection = false;
          _crossScreenFold = _isCrossScreenFold(fold, reading.viewportHeight);
        }

        final collapsedPreview = fold.overflows && !expanded;
        final revealActive = _revealActive;
        final semanticLabel = revealActive
            ? (collapsedPreview ? fold.previewText : fold.plainText)
            : null;

        Widget textWidget;
        if (!revealActive) {
          if (!collapsedPreview) {
            textWidget = widget.text is InlineSpan
                ? Text.rich(widget.text as InlineSpan, style: widget.style)
                : Text('${widget.text}', style: widget.style);
          } else {
            final sliced = _sliceBubbleText(
              widget.text,
              0,
              fold.previewCut,
              fold.plainText,
            );
            if (sliced is String) {
              textWidget = Text(sliced, style: widget.style);
            } else {
              textWidget = Text.rich(sliced as InlineSpan, style: widget.style);
            }
          }
        } else {
          final displayCut = collapsedPreview
              ? math.min(
                  fold.previewCut,
                  _graphemeCutOffset(fold.plainText, _revealShown),
                )
              : _graphemeCutOffset(fold.plainText, _revealShown);
          final sliced = _sliceBubbleText(
            widget.text,
            0,
            displayCut,
            fold.plainText,
          );
          final InlineSpan visibleSpan = sliced is InlineSpan
              ? sliced
              : TextSpan(text: sliced as String);
          final caret = WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: _BubbleRevealCaret(
              key: const ValueKey('bubble-reveal-caret'),
              color: colors['text.secondary'],
            ),
          );
          textWidget = Text.rich(
            TextSpan(children: [visibleSpan, caret]),
            style: widget.style,
          );
        }

        if (revealActive && semanticLabel != null) {
          textWidget = Semantics(
            container: true,
            label: semanticLabel,
            excludeSemantics: true,
            child: textWidget,
          );
        }

        Widget tappable = textWidget;
        if (revealActive) {
          tappable = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _hasSelection || _selecting ? null : _finishRevealFromTap,
            child: textWidget,
          );
        }
        Widget selectable = tappable;
        if (_selecting) {
          selectable = SelectionArea(
            key: _selectionKey,
            onSelectionChanged: _onSelectionChanged,
            contextMenuBuilder: (menuContext, state) =>
                _buildSelectionMenu(menuContext, state, reading),
            child: tappable,
          );
        }

        Widget body = selectable;
        if (fold.overflows) {
          body = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              selectable,
              _foldButton(context, reading, colors['text.secondary']),
            ],
          );
          if (policy.isFull && !_crossScreenFold) {
            body = AnimatedSize(
              alignment: Alignment.topLeft,
              duration: revealActive
                  ? PircMotion.streamTail
                  : PircMotion.standard,
              curve: PircMotion.ease,
              child: body,
            );
          } else if (policy.isReduced || (policy.isFull && _crossScreenFold)) {
            final curve = policy.isReduced ? Curves.linear : policy.fadeCurve;
            body = AnimatedSwitcher(
              duration: policy.fadeDuration,
              switchInCurve: curve,
              switchOutCurve: curve,
              layoutBuilder: (currentChild, _) =>
                  currentChild ?? const SizedBox.shrink(),
              child: KeyedSubtree(
                key: ValueKey('bubble-fold-$expanded'),
                child: body,
              ),
            );
          }
        } else if (revealActive && policy.isFull) {
          body = AnimatedSize(
            alignment: Alignment.topLeft,
            duration: PircMotion.streamTail,
            curve: PircMotion.ease,
            child: body,
          );
        }

        final children = <Widget>[body];
        if (widget.meta != null) {
          children.add(_meta(context, colors['text.muted']));
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: children,
        );
      },
    );
  }
}

class _BubbleRevealCaret extends StatelessWidget {
  const _BubbleRevealCaret({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(left: 1),
        child: Container(
          width: PircSize.streamCursorWidth,
          height: PircSize.streamCursorHeight,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(1),
          ),
        ),
      ),
    );
  }
}
