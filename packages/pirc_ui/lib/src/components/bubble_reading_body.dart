part of 'bubble.dart';

/// The body of a [Bubble] inside a [BubbleReading] scope: folded preview,
/// selection and whole-message actions.
class _BubbleReadingBody extends StatefulWidget {
  const _BubbleReadingBody({
    required this.text,
    required this.style,
    required this.meta,
  });

  final Object text;
  final TextStyle style;
  final String? meta;

  @override
  State<_BubbleReadingBody> createState() => _BubbleReadingBodyState();
}

class _BubbleReadingBodyState extends State<_BubbleReadingBody>
    implements BubbleDocument {
  BubbleDocumentHost? _host;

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

  bool _selecting = false;
  bool _selectionMade = false;
  final _selectionKey = GlobalKey<SelectionAreaState>(
    debugLabel: 'bubble-selection',
  );

  // Fold motion choice. Only a transition between collapsed and expanded
  // decides whether the height change is short or spans a viewport.
  bool? _lastExpanded;
  bool _crossScreenFold = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final host = BubbleDocumentHost.maybeOf(context);
    if (!identical(host, _host)) {
      _host?.detach(this);
      _host = host?..attach(this);
    }
  }

  @override
  void dispose() {
    _host?.detach(this);
    super.dispose();
  }

  @override
  void setMenuOpen(bool open) {}

  @override
  List<PircMessageCodeAction> codeActionsAt(Offset? globalPosition) => const [];

  @override
  Rect? get globalBounds {
    final box = context.findRenderObject();
    return box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
  }

  void _toggleFold(BubbleReading reading) {
    final wasSelecting = _selecting;
    if (wasSelecting) {
      _selectionKey.currentState?.selectableRegion.clearSelection();
    }
    if (wasSelecting) {
      setState(() {
        _selecting = false;
        _selectionMade = false;
      });
      _host?.selectingChanged(false);
    }
    reading.onExpandedChanged(!reading.expanded);
  }

  @override
  void enterSelectionMode() {
    setState(() {
      _selecting = true;
      _selectionMade = false;
    });
    _host?.selectingChanged(true);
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

  void _onSelectionChanged(SelectedContent? content) {
    final selected = content != null && content.plainText.trim().isNotEmpty;
    if (selected && _selecting) _selectionMade = true;
    if (!selected && _selecting && _selectionMade) {
      _selectionMade = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_selecting) return;
        setState(() => _selecting = false);
        _host?.selectingChanged(false);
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

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 100000.0;
        final fold = _foldFor(context, reading, width);
        reading.onPreviewMeasured?.call(fold.overflows);
        final expanded = reading.expanded;
        if (_lastExpanded == null) {
          _lastExpanded = expanded;
          _crossScreenFold = false;
        } else if (_lastExpanded != expanded) {
          _lastExpanded = expanded;
          _crossScreenFold = _isCrossScreenFold(fold, reading.viewportHeight);
        }

        final collapsedPreview = fold.overflows && !expanded;
        final text = collapsedPreview
            ? _sliceBubbleText(widget.text, 0, fold.previewCut, fold.plainText)
            : widget.text;
        final textWidget = text is InlineSpan
            ? Text.rich(text, style: widget.style)
            : Text('$text', style: widget.style);
        final selectable = _selecting
            ? SelectionArea(
                key: _selectionKey,
                onSelectionChanged: _onSelectionChanged,
                contextMenuBuilder: (menuContext, state) =>
                    _buildSelectionMenu(menuContext, state, reading),
                child: textWidget,
              )
            : textWidget;

        Widget body = selectable;
        if (fold.overflows) {
          body = PircMessageFold(
            overflows: true,
            expanded: expanded,
            expandLabel: reading.expandLabel,
            collapseLabel: reading.collapseLabel,
            onToggle: () => _toggleFold(reading),
            fade: !_selecting,
            child: selectable,
          );
          if (policy.isFull && !_crossScreenFold) {
            body = AnimatedSize(
              alignment: Alignment.topLeft,
              duration: PircMotion.standard,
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
