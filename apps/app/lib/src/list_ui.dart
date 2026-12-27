import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'diagnostics/shown_error.dart';

/// Which rows a static loading skeleton outlines.
enum PircListSkeletonKind { chat, work, activity }

/// A static first-load skeleton for the list screens. It never shimmers or
/// tickers; its blocks use `surface.subtle` and it reads as one loading label.
class PircListSkeleton extends StatelessWidget {
  const PircListSkeleton({super.key, required this.kind, this.rows = 8});

  final PircListSkeletonKind kind;
  final int rows;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Semantics(
      label: l10n.listLoading,
      liveRegion: true,
      child: ExcludeSemantics(
        child: ListView.builder(
          key: ValueKey('list-skeleton-${kind.name}'),
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.only(top: 4),
          itemCount: rows,
          itemBuilder: (context, index) =>
              PircSkeletonRow(kind: kind, index: index),
        ),
      ),
    );
  }
}

/// One static placeholder row of [PircListSkeleton].
class PircSkeletonRow extends StatelessWidget {
  const PircSkeletonRow({super.key, required this.kind, this.index = 0});

  final PircListSkeletonKind kind;
  final int index;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final block = colors['surface.subtle'];
    Widget bar(double? width, double height, {double radius = 6}) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: block,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
    Widget circle(double size) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: block, shape: BoxShape.circle),
    );
    return switch (kind) {
      PircListSkeletonKind.chat => SizedBox(
        height: 72,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            spacing: 12,
            children: [
              circle(48),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          flex: index.isEven ? 5 : 4,
                          child: bar(null, 14),
                        ),
                        const SizedBox(width: 32),
                        bar(28, 10),
                      ],
                    ),
                    FractionallySizedBox(
                      widthFactor: index.isEven ? 0.78 : 0.62,
                      child: bar(null, 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      PircListSkeletonKind.work => SizedBox(
        height: 64,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    FractionallySizedBox(
                      widthFactor: index.isEven ? 0.56 : 0.42,
                      child: bar(null, 14),
                    ),
                    FractionallySizedBox(
                      widthFactor: index.isEven ? 0.36 : 0.48,
                      child: bar(null, 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 32),
              bar(30, 10),
            ],
          ),
        ),
      ),
      PircListSkeletonKind.activity => SizedBox(
        height: 84,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              circle(28),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          flex: index.isEven ? 5 : 4,
                          child: bar(null, 13),
                        ),
                        const SizedBox(width: 24),
                        bar(28, 10),
                      ],
                    ),
                    Row(
                      spacing: 6,
                      children: [
                        bar(46, 20, radius: 999),
                        Expanded(
                          flex: index.isEven ? 6 : 4,
                          child: bar(null, 12),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    };
  }
}

/// A loading spinner that appears only when [delay] has elapsed. A shorter
/// load shows no spinner at all; motion policy is read by [PircProgress].
class PircDelayedProgress extends StatefulWidget {
  const PircDelayedProgress({
    super.key,
    this.size = PircProgressSize.block,
    this.delay = PircThresholds.loadingDelay,
    this.semanticLabel,
  });

  final PircProgressSize size;
  final Duration delay;
  final String? semanticLabel;

  @override
  State<PircDelayedProgress> createState() => _PircDelayedProgressState();
}

class _PircDelayedProgressState extends State<PircDelayedProgress> {
  Timer? _timer;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.delay, () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    return PircProgress(
      key: const ValueKey('delayed-progress'),
      size: widget.size,
      semanticLabel:
          widget.semanticLabel ?? AppLocalizations.of(context).listLoading,
    );
  }
}

/// Fades between list states (skeleton, loading, empty, error, content) with
/// `fast` / 150 ms: `fast` ease in full motion, a linear fade under reduced
/// motion, and an immediate swap when motion is off. The child is keyed by
/// [stateKey], never by item content, so filtering inside content does not
/// remount the list.
class PircListStateSwitcher extends StatelessWidget {
  const PircListStateSwitcher({
    super.key,
    required this.stateKey,
    required this.child,
  });

  final String stateKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    return AnimatedSwitcher(
      duration: policy.fadeDuration,
      reverseDuration: policy.fadeDuration,
      switchInCurve: policy.fadeCurve,
      switchOutCurve: policy.fadeCurve,
      transitionBuilder: (child, animation) =>
          _ListStateTransition(animation: animation, child: child),
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        alignment: Alignment.topCenter,
        children: [...previous, ?current],
      ),
      child: KeyedSubtree(key: ValueKey('list-state:$stateKey'), child: child),
    );
  }
}

/// A state fade whose outgoing child can no longer be tapped, focused or
/// reached by semantics while it fades out.
class _ListStateTransition extends StatelessWidget {
  const _ListStateTransition({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final leaving = animation.status == AnimationStatus.reverse;
        return IgnorePointer(
          ignoring: leaving,
          child: ExcludeFocus(
            excluding: leaving,
            child: ExcludeSemantics(
              excluding: leaving,
              child: FadeTransition(opacity: animation, child: child!),
            ),
          ),
        );
      },
    );
  }
}

/// The shared empty-filter/list message.
class PircListEmpty extends StatelessWidget {
  const PircListEmpty(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(PircSpacing.stackXl),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ),
  );
}

/// The shared list read-failure state with one retry action.
class PircListError extends StatelessWidget {
  const PircListError({
    super.key,
    required this.onRetry,
    this.error,
    this.reason,
  });

  final VoidCallback onRetry;

  /// What the read failed with; its request ID is shown when it helps.
  final Object? error;

  /// Why, in words, under the sentence that says it failed.
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.listFailed, style: Theme.of(context).textTheme.bodySmall),
          if (reason case final reason?)
            Text(
              reason,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ...requestIdLines(shownRequestId(error)),
          const SizedBox(height: PircSpacing.stackSm),
          OutlinedButton(onPressed: onRetry, child: Text(l10n.retry)),
        ],
      ),
    );
  }
}

/// One lazily built row of [PircAnimatedList].
class PircListRow {
  const PircListRow(this.key, this.builder);

  /// Stable across refreshes and filters, so common rows keep their element.
  final String key;
  final WidgetBuilder builder;
}

enum _RowPhase { idle, enteringFilter, exitingFilter, enteringNew }

class _RowEntry {
  _RowEntry({required this.key, required this.row});

  final String key;
  PircListRow row;
  _RowPhase phase = _RowPhase.idle;
}

/// A lazily built list whose rows keep their keys across filtering and data
/// updates. Only entering/leaving rows animate:
///
/// - a filter/query change (`filterSignature`) fades and resizes entering and
///   leaving rows over `fast` (150 ms; a linear fade under reduced motion);
/// - genuinely new data rows float up 8 px and fade over `enter` (300 ms)
///   when [animateNewItems] is true;
/// - when [animateNewItems] is false (reconnect or a history backfill page),
///   new rows appear in place with no float-in.
///
/// Common rows are never wrapped in a transition while idle.
class PircAnimatedList extends StatefulWidget {
  const PircAnimatedList({
    super.key,
    required this.rows,
    required this.filterSignature,
    this.animateNewItems = true,
    this.controller,
    this.padding,
    this.physics,
    this.keyboardDismissBehavior,
    this.onBuiltRange,
  });

  final List<PircListRow> rows;
  final String filterSignature;
  final bool animateNewItems;
  final ScrollController? controller;
  final EdgeInsetsGeometry? padding;
  final ScrollPhysics? physics;
  final ScrollViewKeyboardDismissBehavior? keyboardDismissBehavior;

  /// Reports the lowest and highest row indices laid out in a frame. Used by
  /// screens that locate a deep off-screen row by index before revealing it.
  final void Function(int first, int last)? onBuiltRange;

  @override
  State<PircAnimatedList> createState() => _PircAnimatedListState();
}

class _PircAnimatedListState extends State<PircAnimatedList> {
  final _entries = <_RowEntry>[];
  Timer? _fastTimer;
  Timer? _enterTimer;
  PircMotionPolicy? _policy;
  int? _builtFirst;
  int? _builtLast;
  bool _builtRangeScheduled = false;

  @override
  void initState() {
    super.initState();
    _entries.addAll([
      for (final row in widget.rows) _RowEntry(key: row.key, row: row),
    ]);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    if (policy == _policy) return;
    final previous = _policy;
    _policy = policy;
    if (previous == null) return;
    _fastTimer?.cancel();
    _fastTimer = null;
    _enterTimer?.cancel();
    _enterTimer = null;
    if (policy.isOff) {
      // Remove every leaving row and reset entering phases in one pass.
      _entries.removeWhere((entry) => entry.phase == _RowPhase.exitingFilter);
      for (final entry in _entries) {
        entry.phase = _RowPhase.idle;
      }
      return;
    }
    // Re-time fallbacks to the new policy without restarting row widgets.
    _scheduleFastTimer();
    _scheduleEnterTimer();
  }

  @override
  void didUpdateWidget(covariant PircAnimatedList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.rows, widget.rows) &&
        oldWidget.filterSignature == widget.filterSignature) {
      return;
    }
    final oldEntries = List<_RowEntry>.of(_entries);
    final oldIndex = {
      for (var i = 0; i < oldEntries.length; i++) oldEntries[i].key: i,
    };
    final oldByKey = {for (final entry in oldEntries) entry.key: entry};
    final newKeys = {for (final row in widget.rows) row.key};
    final filterChanged = oldWidget.filterSignature != widget.filterSignature;
    final animateNew = widget.animateNewItems;
    final policy = _policy;
    final canAnimate = policy != null && !policy.isOff;
    var touchedFast = false;
    var touchedEnter = false;
    final result = <_RowEntry>[];
    final oldExits = <String>{};
    var oldPos = 0;

    void markTouched(_RowEntry entry) {
      if (entry.phase == _RowPhase.exitingFilter ||
          entry.phase == _RowPhase.enteringFilter) {
        touchedFast = true;
      } else if (entry.phase == _RowPhase.enteringNew) {
        touchedEnter = true;
      }
    }

    bool includeExit(_RowEntry entry) {
      if (!canAnimate) {
        entry.phase = _RowPhase.idle;
        return false;
      }
      if (entry.phase != _RowPhase.exitingFilter) {
        entry.phase = _RowPhase.exitingFilter;
        markTouched(entry);
      }
      return true;
    }

    for (final row in widget.rows) {
      final index = oldIndex[row.key];
      if (index != null) {
        if (index >= oldPos) {
          for (var i = oldPos; i < index; i++) {
            final entry = oldEntries[i];
            if (!newKeys.contains(entry.key) && oldExits.add(entry.key)) {
              if (includeExit(entry)) result.add(entry);
            }
          }
          oldPos = index + 1;
        }
        final entry = oldByKey[row.key]!;
        final wasExiting = entry.phase == _RowPhase.exitingFilter;
        entry.row = row;
        if (wasExiting) {
          entry.phase = !canAnimate
              ? _RowPhase.idle
              : filterChanged
              ? _RowPhase.enteringFilter
              : animateNew
              ? _RowPhase.enteringNew
              : _RowPhase.idle;
          markTouched(entry);
        }
        result.add(entry);
      } else {
        final entry = _RowEntry(key: row.key, row: row);
        if (canAnimate) {
          if (filterChanged) {
            entry.phase = _RowPhase.enteringFilter;
          } else if (animateNew) {
            entry.phase = _RowPhase.enteringNew;
          }
        }
        if (entry.phase != _RowPhase.idle) markTouched(entry);
        result.add(entry);
      }
    }
    for (var i = oldPos; i < oldEntries.length; i++) {
      final entry = oldEntries[i];
      if (!newKeys.contains(entry.key) && oldExits.add(entry.key)) {
        if (includeExit(entry)) result.add(entry);
      }
    }
    _entries
      ..clear()
      ..addAll(result);
    if (touchedFast) _scheduleFastTimer();
    if (touchedEnter) _scheduleEnterTimer();
  }

  @override
  void dispose() {
    _fastTimer?.cancel();
    _enterTimer?.cancel();
    super.dispose();
  }

  void _scheduleFastTimer() {
    _fastTimer?.cancel();
    _fastTimer = null;
    final policy = _policy;
    if (policy == null || policy.isOff) return;
    final active = _entries.any(
      (entry) =>
          entry.phase == _RowPhase.exitingFilter ||
          entry.phase == _RowPhase.enteringFilter,
    );
    if (!active) return;
    final duration = policy.transition(PircMotion.fast);
    if (duration <= Duration.zero) {
      _purgeFast();
      return;
    }
    _fastTimer = Timer(duration, _purgeFast);
  }

  void _scheduleEnterTimer() {
    _enterTimer?.cancel();
    _enterTimer = null;
    final policy = _policy;
    if (policy == null || policy.isOff) return;
    final active = _entries.any(
      (entry) => entry.phase == _RowPhase.enteringNew,
    );
    if (!active) return;
    final duration = policy.transition(PircMotion.enter);
    if (duration <= Duration.zero) {
      _purgeEnter();
      return;
    }
    _enterTimer = Timer(duration, _purgeEnter);
  }

  /// Settles every filter/leaving fallback in one pass: off-screen leaving
  /// rows are removed and off-screen entering rows stop animating later when
  /// they scroll into view. Visible rows finish through their own animation
  /// callbacks; both paths are idempotent.
  void _purgeFast() {
    _fastTimer = null;
    if (!mounted) return;
    var changed = false;
    final kept = <_RowEntry>[];
    for (final entry in _entries) {
      if (entry.phase == _RowPhase.exitingFilter) {
        changed = true;
        continue;
      }
      if (entry.phase == _RowPhase.enteringFilter) {
        entry.phase = _RowPhase.idle;
        changed = true;
      }
      kept.add(entry);
    }
    if (changed) {
      _entries
        ..clear()
        ..addAll(kept);
      setState(() {});
    }
    if (_entries.any(
      (entry) =>
          entry.phase == _RowPhase.exitingFilter ||
          entry.phase == _RowPhase.enteringFilter,
    )) {
      _scheduleFastTimer();
    }
  }

  /// Clears all off-screen new-row entering deadlines in one pass.
  void _purgeEnter() {
    _enterTimer = null;
    if (!mounted) return;
    var changed = false;
    for (final entry in _entries) {
      if (entry.phase == _RowPhase.enteringNew) {
        entry.phase = _RowPhase.idle;
        changed = true;
      }
    }
    if (changed) setState(() {});
    if (_entries.any((entry) => entry.phase == _RowPhase.enteringNew)) {
      _scheduleEnterTimer();
    }
  }

  void _rowExited(String key) {
    if (!mounted) return;
    final index = _entries.indexWhere((entry) => entry.key == key);
    if (index < 0 || _entries[index].phase != _RowPhase.exitingFilter) return;
    _entries.removeAt(index);
    if (!_entries.any(
      (entry) =>
          entry.phase == _RowPhase.exitingFilter ||
          entry.phase == _RowPhase.enteringFilter,
    )) {
      _fastTimer?.cancel();
      _fastTimer = null;
    }
    setState(() {});
  }

  void _rowEntered(String key) {
    if (!mounted) return;
    final index = _entries.indexWhere((entry) => entry.key == key);
    if (index < 0) return;
    final entry = _entries[index];
    if (entry.phase != _RowPhase.enteringFilter &&
        entry.phase != _RowPhase.enteringNew) {
      return;
    }
    final wasNew = entry.phase == _RowPhase.enteringNew;
    entry.phase = _RowPhase.idle;
    if (wasNew && !_entries.any((e) => e.phase == _RowPhase.enteringNew)) {
      _enterTimer?.cancel();
      _enterTimer = null;
    } else if (!wasNew &&
        !_entries.any(
          (e) =>
              e.phase == _RowPhase.exitingFilter ||
              e.phase == _RowPhase.enteringFilter,
        )) {
      _fastTimer?.cancel();
      _fastTimer = null;
    }
    setState(() {});
  }

  /// Whether [key] is mounted/kept in the current row list; for tests.
  @visibleForTesting
  int get debugRowCount => _entries.length;

  @override
  Widget build(BuildContext context) {
    final indices = {
      for (var i = 0; i < _entries.length; i++) _entries[i].key: i,
    };
    return ListView.custom(
      controller: widget.controller,
      padding: widget.padding,
      physics: widget.physics,
      keyboardDismissBehavior:
          widget.keyboardDismissBehavior ??
          ScrollViewKeyboardDismissBehavior.onDrag,
      childrenDelegate: SliverChildBuilderDelegate(
        (context, index) {
          final entry = _entries[index];
          if (widget.onBuiltRange != null) {
            if (_builtFirst == null || index < _builtFirst!) {
              _builtFirst = index;
            }
            if (_builtLast == null || index > _builtLast!) {
              _builtLast = index;
            }
            if (!_builtRangeScheduled) {
              _builtRangeScheduled = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _builtRangeScheduled = false;
                final first = _builtFirst;
                final last = _builtLast;
                _builtFirst = null;
                _builtLast = null;
                if (mounted && first != null && last != null) {
                  widget.onBuiltRange!(first, last);
                }
              });
            }
          }
          return _AnimatedEntry(
            key: ValueKey('list-entry:${entry.key}'),
            entryKey: entry.key,
            phase: entry.phase,
            onExited: () => _rowExited(entry.key),
            onEntered: () => _rowEntered(entry.key),
            child: Builder(builder: entry.row.builder),
          );
        },
        childCount: _entries.length,
        findChildIndexCallback: (key) {
          if (key is ValueKey<String> && key.value.startsWith('list-entry:')) {
            final id = key.value.substring('list-entry:'.length);
            return indices[id];
          }
          return null;
        },
      ),
    );
  }
}

class _AnimatedEntry extends StatefulWidget {
  const _AnimatedEntry({
    super.key,
    required this.entryKey,
    required this.phase,
    required this.onExited,
    required this.onEntered,
    required this.child,
  });

  final String entryKey;
  final _RowPhase phase;
  final VoidCallback onExited;
  final VoidCallback onEntered;
  final Widget child;

  @override
  State<_AnimatedEntry> createState() => _AnimatedEntryState();
}

class _AnimatedEntryState extends State<_AnimatedEntry>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: _startValue(widget.phase),
    animationBehavior: AnimationBehavior.preserve,
  );
  PircMotionPolicy? _policy;
  bool _started = false;
  bool _exitNotified = false;

  static double _startValue(_RowPhase phase) =>
      phase == _RowPhase.enteringFilter || phase == _RowPhase.enteringNew
      ? 0
      : 1;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status != AnimationStatus.completed) return;
      if (widget.phase == _RowPhase.exitingFilter && _controller.value == 0) {
        _notifyExit();
      } else if ((widget.phase == _RowPhase.enteringFilter ||
              widget.phase == _RowPhase.enteringNew) &&
          _controller.value == 1) {
        _notifyEntered();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    if (policy == _policy) return;
    final previous = _policy;
    _policy = policy;
    if (!_started) {
      _started = true;
      if (widget.phase != _RowPhase.idle) _run(widget.phase);
    } else if (previous != policy && widget.phase != _RowPhase.idle) {
      _run(widget.phase);
    }
  }

  @override
  void didUpdateWidget(covariant _AnimatedEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.phase == widget.phase) return;
    _exitNotified = false;
    if (widget.phase == _RowPhase.idle) {
      _controller.stop();
      _controller.value = 1;
      return;
    }
    _run(widget.phase);
  }

  void _run(_RowPhase phase) {
    final policy = _policy ?? const PircMotionPolicy(PircMotionLevel.full);
    final target =
        phase == _RowPhase.enteringFilter || phase == _RowPhase.enteringNew
        ? 1.0
        : 0.0;
    if (policy.isOff) {
      _controller.stop();
      _controller.value = target;
      if (phase == _RowPhase.exitingFilter) {
        _notifyExit();
      } else {
        _notifyEntered();
      }
      return;
    }
    final full = phase == _RowPhase.enteringNew
        ? PircMotion.enter
        : PircMotion.fast;
    final duration = policy.transition(full);
    final curve = policy.transitionCurve(
      phase == _RowPhase.enteringNew ? PircMotion.enterCurve : PircMotion.ease,
    );
    if (duration == Duration.zero) {
      _controller.stop();
      _controller.value = target;
      if (phase == _RowPhase.exitingFilter) {
        _notifyExit();
      } else {
        _notifyEntered();
      }
      return;
    }
    _controller.stop();
    _controller.animateTo(target, duration: duration, curve: curve);
  }

  void _notifyExit() {
    if (_exitNotified || !mounted) return;
    _exitNotified = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onExited();
    });
  }

  void _notifyEntered() {
    if (_exitNotified || !mounted) return;
    _exitNotified = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onEntered();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final phase = widget.phase;
        if (phase == _RowPhase.idle) return child!;
        final policy = _policy;
        final moves = policy?.moves ?? true;
        final t = _controller.value.clamp(0.0, 1.0);
        Widget result = child!;
        if (moves) {
          if (phase == _RowPhase.enteringNew) {
            result = Transform.translate(
              key: ValueKey('list-motion-offset:${widget.entryKey}'),
              offset: Offset(0, (1 - t) * PircSize.messageRiseSmall),
              child: result,
            );
          }
          result = ClipRect(
            key: ValueKey('list-motion-size:${widget.entryKey}'),
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: t,
              child: result,
            ),
          );
        }
        final opacity = Opacity(
          key: ValueKey('list-motion-opacity:${widget.entryKey}'),
          opacity: t,
          child: result,
        );
        if (phase != _RowPhase.exitingFilter) return opacity;
        return IgnorePointer(
          key: ValueKey('list-motion-ignore:${widget.entryKey}'),
          child: ExcludeFocus(child: ExcludeSemantics(child: opacity)),
        );
      },
    );
  }
}
