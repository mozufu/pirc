import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';

/// A list screen's top bar with one search field that moves up into the title
/// row when searching.
///
/// Collapsed: the bar shows the centered [title] and [actions]; the compact
/// search field sits below them in a 56 px slot and the [filters] follow it.
/// Searching: the same field moves up between the leading button and a Cancel
/// action over `standard` (250 ms `ease`); the title makes way (fades up over
/// `fast`), the actions fade out, and the field's body slot collapses so the
/// filters move up. Tapping Cancel clears the query, closes the keyboard and
/// calls [onSearchReset]; [onSearchStart] snapshots the list state when search
/// starts. The clear button clears only the text and also resets the list.
///
/// Motion follows [PircMotionPolicy]: under reduced motion the field snaps to
/// the title row and only the title/Cancel fade over 150 ms linear; with motion
/// off every change is immediate.
class PircSearchScaffold extends StatefulWidget {
  const PircSearchScaffold({
    super.key,
    required this.leading,
    required this.title,
    required this.actions,
    required this.hint,
    required this.query,
    required this.onQueryChanged,
    required this.onSearchStart,
    required this.onSearchReset,
    required this.top,
    required this.filters,
    required this.content,
  });

  final Widget leading;
  final Widget title;
  final List<Widget> actions;
  final String hint;
  final String query;
  final ValueChanged<String> onQueryChanged;

  /// Called when search becomes active or text is entered after a clear.
  final VoidCallback onSearchStart;

  /// Called on clear, cancel or when the query becomes empty: the screen
  /// restores the filter and scroll position saved in [onSearchStart].
  final VoidCallback onSearchReset;

  /// Banners above the search slot.
  final List<Widget> top;
  final Widget filters;
  final Widget content;

  @override
  State<PircSearchScaffold> createState() => _PircSearchScaffoldState();
}

class _PircSearchScaffoldState extends State<PircSearchScaffold>
    with TickerProviderStateMixin {
  late final TextEditingController _controller;
  final _focus = FocusNode(debugLabel: 'list search');
  final _fieldKey = GlobalKey(debugLabel: 'moving search field');
  final _topKey = GlobalKey(debugLabel: 'search top banners');
  late final AnimationController _move;
  late final AnimationController _opacity;
  late String _lastQuery;
  late bool _searching;
  PircMotionPolicy? _policy;
  double _fieldHeight = PircSize.touchTargetMin;
  double _topHeight = 0;
  bool _measureScheduled = false;

  @override
  void initState() {
    super.initState();
    _lastQuery = widget.query;
    _controller = TextEditingController(text: widget.query);
    _searching = widget.query.trim().isNotEmpty;
    final value = _searching ? 1.0 : 0.0;
    _move = AnimationController(
      vsync: this,
      value: value,
      animationBehavior: AnimationBehavior.preserve,
    );
    _opacity = AnimationController(
      vsync: this,
      value: value,
      animationBehavior: AnimationBehavior.preserve,
    );
    _focus.addListener(_onFocusChanged);
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  /// The cancel button is measured: a font that loads late changes it.
  void _fontsChanged() {
    setState(() {});
    _scheduleMeasure();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    if (policy == _policy) return;
    final previous = _policy;
    _policy = policy;
    if (previous != null) _applyPolicy(policy);
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant PircSearchScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query && widget.query != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.query,
        selection: TextSelection.collapsed(offset: widget.query.length),
      );
      _lastQuery = widget.query;
    }
    if (widget.query.trim().isNotEmpty && !_searching) {
      _setSearching(true);
    }
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    _controller.dispose();
    _move.dispose();
    _opacity.dispose();
    super.dispose();
  }

  void _scheduleMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      final render = _fieldKey.currentContext?.findRenderObject();
      final topRender = _topKey.currentContext?.findRenderObject();
      final height = render is RenderBox && render.hasSize
          ? render.size.height
          : _fieldHeight;
      final topHeight = topRender is RenderBox && topRender.hasSize
          ? topRender.size.height
          : _topHeight;
      final fieldChanged = (height - _fieldHeight).abs() > 0.5;
      final topChanged = (topHeight - _topHeight).abs() > 0.5;
      if (fieldChanged || topChanged) {
        setState(() {
          if (fieldChanged) _fieldHeight = height;
          if (topChanged) _topHeight = topHeight;
        });
      }
    });
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (_focus.hasFocus) {
      if (!_searching) {
        widget.onSearchStart();
        _setSearching(true);
      }
    } else if (_searching && _controller.text.trim().isEmpty) {
      _setSearching(false);
    }
  }

  void _setSearching(bool value) {
    if (_searching == value) return;
    setState(() => _searching = value);
    final policy = PircMotionPolicy.of(context);
    final target = value ? 1.0 : 0.0;
    if (policy.moves) {
      _move.animateTo(
        target,
        duration: PircMotion.standard,
        curve: PircMotion.ease,
      );
    } else {
      _move.stop();
      _move.value = target;
    }
    if (policy.isOff) {
      _opacity.stop();
      _opacity.value = target;
    } else {
      _opacity.animateTo(
        target,
        duration: policy.fadeDuration,
        curve: policy.fadeCurve,
      );
    }
  }

  void _applyPolicy(PircMotionPolicy policy) {
    final target = _searching ? 1.0 : 0.0;
    if (!policy.moves) {
      _move.stop();
      _move.value = target;
    } else if (_move.value != target) {
      _move.animateTo(
        target,
        duration: PircMotion.standard,
        curve: PircMotion.ease,
      );
    }
    if (policy.isOff) {
      _opacity.stop();
      _opacity.value = target;
    } else if (_opacity.value != target || _opacity.isAnimating) {
      _opacity.animateTo(
        target,
        duration: policy.fadeDuration,
        curve: policy.fadeCurve,
      );
    }
  }

  void _onChanged(String value) {
    final wasEmpty = _lastQuery.trim().isEmpty;
    final nowEmpty = value.trim().isEmpty;
    _lastQuery = value;
    if (wasEmpty && !nowEmpty) widget.onSearchStart();
    widget.onQueryChanged(value);
    if (!wasEmpty && nowEmpty) widget.onSearchReset();
  }

  void _clear() {
    if (_controller.text.isEmpty) return;
    _controller.clear();
    _lastQuery = '';
    widget.onQueryChanged('');
    widget.onSearchReset();
    _focus.requestFocus();
  }

  void _cancel() {
    final hadText = _controller.text.isNotEmpty;
    if (hadText) {
      _controller.clear();
      _lastQuery = '';
      widget.onQueryChanged('');
    }
    widget.onSearchReset();
    _focus.unfocus();
    _setSearching(false);
  }

  TextStyle _cancelStyle(BuildContext context) =>
      pircButtonLabel(Theme.of(context).textTheme) ??
      TextStyle(
        fontSize: PircType.button.size,
        height: PircType.button.lineHeight! / PircType.button.size,
        fontWeight: FontWeight.w500,
      );

  double _cancelWidth(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final painter = TextPainter(
      text: TextSpan(text: l10n.cancel, style: _cancelStyle(context)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = math.max(PircSize.touchTargetMin, painter.width + 20);
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final cancelWidth = _cancelWidth(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final barHeight = PircTopBar.twoLineHeight(textScaler);
    final activeFieldTop = math.max(0.0, (barHeight - _fieldHeight) / 2);
    // The field keeps an even optical gap above the filter row: 8 below the
    // top bar when collapsed, and 8 between the raised field and the filters
    // while searching. The filters then leave 8 more below their own strip.
    final collapsedTop =
        topInset + barHeight + _topHeight + PircSpacing.stackSm;
    final activeTop = topInset + activeFieldTop;
    final cancelTop = topInset + (barHeight - PircSize.touchTargetMin) / 2;
    final collapsedSlot = _fieldHeight + PircSpacing.stackSm * 2;
    final activeSlot = math.max(
      0.0,
      activeFieldTop +
          _fieldHeight +
          PircSpacing.stackSm -
          barHeight -
          _topHeight,
    );
    final clearStyle = _cancelStyle(context);
    _scheduleMeasure();

    final field = KeyedSubtree(
      key: _fieldKey,
      child: TextField(
        contextMenuBuilder: pircTextMenu,
        key: const ValueKey('list-search-field'),
        controller: _controller,
        focusNode: _focus,
        onChanged: _onChanged,
        textInputAction: TextInputAction.search,
        style: pircSearchTextStyle,
        decoration: pircCompactSearchDecoration(context, hint: widget.hint)
            .copyWith(
              suffixIcon: _controller.text.isEmpty
                  ? null
                  : IconButton(
                      key: const ValueKey('search-clear'),
                      tooltip: l10n.searchClear,
                      onPressed: _clear,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: PircSize.touchTargetMin,
                        height: PircSize.touchTargetMin,
                      ),
                      icon: Icon(
                        LucideIcons.x,
                        size: PircSize.iconRow,
                        color: colors['text.muted'],
                      ),
                    ),
              suffixIconConstraints: const BoxConstraints(
                minWidth: PircSize.touchTargetMin,
                minHeight: PircSize.touchTargetMin,
              ),
            ),
      ),
    );

    final title = AnimatedBuilder(
      animation: Listenable.merge([_move, _opacity]),
      child: widget.title,
      builder: (context, child) {
        final opacity = (1 - _opacity.value).clamp(0.0, 1.0);
        final dy = policy.moves ? -8 * _move.value : 0.0;
        return Opacity(
          key: const ValueKey('search-title-opacity'),
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, dy),
            child: IgnorePointer(
              ignoring: _searching,
              child: ExcludeSemantics(excluding: _searching, child: child),
            ),
          ),
        );
      },
    );

    final actions = AnimatedBuilder(
      animation: _opacity,
      child: Row(mainAxisSize: MainAxisSize.min, children: widget.actions),
      builder: (context, child) {
        final opacity = (1 - _opacity.value).clamp(0.0, 1.0);
        return Opacity(
          key: const ValueKey('search-actions-opacity'),
          opacity: opacity,
          child: IgnorePointer(
            ignoring: _searching,
            child: ExcludeSemantics(
              excluding: _searching,
              child: ExcludeFocus(excluding: _searching, child: child!),
            ),
          ),
        );
      },
    );

    return Stack(
      children: [
        Scaffold(
          appBar: PircTopBar.appBar(
            textScaler: textScaler,
            leading: widget.leading,
            centerTitle: true,
            titleWidget: title,
            actions: [actions],
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NotificationListener<SizeChangedLayoutNotification>(
                onNotification: (_) {
                  _scheduleMeasure();
                  return false;
                },
                child: SizeChangedLayoutNotifier(
                  child: Column(
                    key: _topKey,
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: widget.top,
                  ),
                ),
              ),
              AnimatedBuilder(
                animation: _move,
                builder: (context, _) {
                  final t = _move.value.clamp(0.0, 1.0);
                  final height =
                      collapsedSlot + (activeSlot - collapsedSlot) * t;
                  return SizedBox(
                    key: const ValueKey('search-slot'),
                    height: math.max(0.0, height),
                  );
                },
              ),
              Padding(
                // The filter strip holds 4 of the 8 below the chips, as
                // part of their touch area.
                padding: const EdgeInsets.only(bottom: PircSpacing.stackXs),
                child: widget.filters,
              ),
              Expanded(child: widget.content),
            ],
          ),
        ),
        AnimatedBuilder(
          animation: _move,
          builder: (context, child) {
            final t = _move.value.clamp(0.0, 1.0);
            final left = 16 + (56 - 16) * t;
            final right = 16 + (cancelWidth + 12 - 16) * t;
            final top = collapsedTop + (activeTop - collapsedTop) * t;
            return Positioned(
              left: left,
              right: right,
              top: top,
              child: child!,
            );
          },
          child: field,
        ),
        AnimatedBuilder(
          animation: _opacity,
          builder: (context, child) {
            final opacity = _opacity.value.clamp(0.0, 1.0);
            if (!_searching && opacity == 0) return const SizedBox.shrink();
            return Positioned(
              right: 4,
              top: cancelTop,
              width: cancelWidth,
              height: PircSize.touchTargetMin,
              child: IgnorePointer(
                ignoring: !_searching,
                child: ExcludeSemantics(
                  excluding: !_searching,
                  child: ExcludeFocus(
                    excluding: !_searching,
                    child: Opacity(opacity: opacity, child: child),
                  ),
                ),
              ),
            );
          },
          child: TextButton(
            key: const ValueKey('search-cancel'),
            onPressed: _cancel,
            style: TextButton.styleFrom(
              minimumSize: const Size(
                PircSize.touchTargetMin,
                PircSize.touchTargetMin,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: clearStyle,
            ),
            child: Text(l10n.cancel, maxLines: 1, softWrap: false),
          ),
        ),
      ],
    );
  }
}
