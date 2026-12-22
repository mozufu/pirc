import 'dart:ui' show FlutterView, Size;

import 'package:flutter/widgets.dart';

/// Tracks the IME inset across the lifetime of a reverse message list.
///
/// The tracker stores the [FlutterView] once in didChangeDependencies and
/// reads its live insets and physical size without subscribing to MediaQuery,
/// so keyboard animation frames do not rebuild the rows. [initialize] records
/// the inset and size before the first layout; [compensate] returns the
/// anchored offset when this layout is an IME-driven viewport change.
class ImeAnchorTracker {
  ImeAnchorTracker({this.onAdjusted});

  /// Called after a layout compensates for an IME viewport change.
  final VoidCallback? onAdjusted;

  FlutterView? _view;
  double? _inset;
  Size? _size;

  void initialize(FlutterView view) {
    _view = view;
    _inset ??= _currentInset();
    _size ??= _currentSize();
  }

  ({double insetDelta, bool resized})? _observe() {
    final currentInset = _currentInset();
    final currentSize = _currentSize();
    final previousInset = _inset;
    final previousSize = _size;
    _inset = currentInset;
    _size = currentSize;
    if (previousInset == null || previousSize == null) return null;
    return (
      insetDelta: currentInset - previousInset,
      resized: currentSize != previousSize,
    );
  }

  /// Returns the adjusted offset for a reverse list whose viewport changed
  /// because the IME inset is opening or closing, or null to keep the normal
  /// physics result.
  ///
  /// The inset is always observed so the baseline follows every layout, even
  /// when the change is skipped (resize, user scroll, active growth or
  /// already at the bottom).
  double? compensate({
    required double oldPixels,
    required double newPixels,
    required double oldViewportDimension,
    required double newViewportDimension,
    required double oldMinScrollExtent,
    required double oldMaxScrollExtent,
    required double newMinScrollExtent,
    required double newMaxScrollExtent,
    required bool isScrolling,
    required double velocity,
  }) {
    final observed = _observe();
    if (observed == null || observed.insetDelta == 0 || observed.resized) {
      return null;
    }
    if (isScrolling || velocity != 0) return null;
    if ((oldPixels - newPixels).abs() > 1e-6) return null;
    final viewportDelta = newViewportDimension - oldViewportDimension;
    // The bottom navigation bar and safe area can briefly give the list
    // more space as the IME rises, and less as it closes. Follow the actual
    // viewport change in either direction on every IME frame.
    if (viewportDelta == 0) return null;
    if (oldPixels <= _imeAwayFromBottom ||
        oldPixels < oldMinScrollExtent ||
        oldPixels > oldMaxScrollExtent) {
      return null;
    }
    return (newPixels - viewportDelta)
        .clamp(newMinScrollExtent, newMaxScrollExtent)
        .toDouble();
  }

  /// Advances the inset snapshot without changing the scroll offset.
  void observeLayout() => _observe();

  void recordCompensation(double delta) {
    if (delta == 0) return;
    onAdjusted?.call();
  }

  static const _imeAwayFromBottom = 48.0;

  Size _currentSize() {
    final view = _view;
    if (view == null) return Size.zero;
    final ratio = view.devicePixelRatio;
    return ratio <= 0 ? view.physicalSize : view.physicalSize / ratio;
  }

  double _currentInset() {
    final view = _view;
    if (view == null) return 0;
    final ratio = view.devicePixelRatio;
    return ratio <= 0 ? 0 : view.viewInsets.bottom / ratio;
  }
}

/// Keeps a reverse message list's visible anchor steady while the keyboard
/// opens or closes by compensating its scroll offset for the viewport delta.
///
/// The compensation is scoped to a viewport change during an IME inset
/// change, only while reading away from the bottom. Content
/// growth, rotation, overscroll and user-driven scrolling keep the normal
/// physics.
class ImeAnchorScrollPhysics extends ScrollPhysics {
  const ImeAnchorScrollPhysics({required this.tracker, super.parent});

  final ImeAnchorTracker tracker;

  @override
  ImeAnchorScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      ImeAnchorScrollPhysics(tracker: tracker, parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final base = super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
    final adjusted = tracker.compensate(
      oldPixels: oldPosition.pixels,
      newPixels: newPosition.pixels,
      oldViewportDimension: oldPosition.viewportDimension,
      newViewportDimension: newPosition.viewportDimension,
      oldMinScrollExtent: oldPosition.minScrollExtent,
      oldMaxScrollExtent: oldPosition.maxScrollExtent,
      newMinScrollExtent: newPosition.minScrollExtent,
      newMaxScrollExtent: newPosition.maxScrollExtent,
      isScrolling: isScrolling,
      velocity: velocity,
    );
    if (adjusted == null) return base;
    tracker.recordCompensation(adjusted - base);
    return adjusted;
  }
}

/// A controller whose position also compensates across the position
/// replacement Flutter performs when inherited dependencies change (for
/// example when the shell toggles its keyboard-open scope).
class ImeAnchorScrollController extends ScrollController {
  ImeAnchorScrollController({
    required this.tracker,
    super.keepScrollOffset,
    super.debugLabel,
  });

  final ImeAnchorTracker tracker;

  /// Shifts the offset by content that grew below a reader without canceling
  /// an active drag. Uses the list's own anchor correction, not a jump.
  void adjustForContentGrowth(double delta) {
    if (delta == 0) return;
    for (final position in positions) {
      if (position is _ImeAnchorScrollPosition) {
        position.adjustForContentGrowth(delta);
      }
    }
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _ImeAnchorScrollPosition(
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    oldPosition: oldPosition,
    debugLabel: debugLabel,
    tracker: tracker,
  );
}

class _ImeAnchorScrollPosition extends ScrollPositionWithSingleContext {
  _ImeAnchorScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
    required this.tracker,
  });

  final ImeAnchorTracker tracker;
  double? _priorViewportDimension;

  void adjustForContentGrowth(double delta) {
    if (delta == 0 || !hasPixels) return;
    final target = (pixels + delta)
        .clamp(minScrollExtent, maxScrollExtent)
        .toDouble();
    if ((target - pixels).abs() <= 0.01) return;
    if (activity is DragScrollActivity) {
      final oldPixels = pixels;
      forcePixels(target);
      didUpdateScrollPositionBy(pixels - oldPixels);
      return;
    }
    jumpTo(target);
  }

  @override
  bool applyViewportDimension(double viewportDimension) {
    _priorViewportDimension = hasViewportDimension
        ? this.viewportDimension
        : null;
    return super.applyViewportDimension(viewportDimension);
  }

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final priorViewport = _priorViewportDimension;
    _priorViewportDimension = null;
    if (haveDimensions) {
      return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
    }
    // A replaced position starts without dimensions, so the superclass
    // skips the physics adjustment on this first layout. Apply the same
    // keyboard compensation to the absorbed metrics and report that the
    // viewport must lay out again with the corrected offset.
    final oldPixels = hasPixels ? pixels : 0.0;
    double? adjusted;
    if (priorViewport != null &&
        hasPixels &&
        hasContentDimensions &&
        hasViewportDimension) {
      adjusted = tracker.compensate(
        oldPixels: oldPixels,
        newPixels: oldPixels,
        oldViewportDimension: priorViewport,
        newViewportDimension: viewportDimension,
        oldMinScrollExtent: this.minScrollExtent,
        oldMaxScrollExtent: this.maxScrollExtent,
        newMinScrollExtent: minScrollExtent,
        newMaxScrollExtent: maxScrollExtent,
        isScrolling: isScrollingNotifier.value,
        velocity: 0,
      );
    } else {
      // Still observe the inset so the next layout's baseline is current.
      tracker.observeLayout();
    }
    final accepted = super.applyContentDimensions(
      minScrollExtent,
      maxScrollExtent,
    );
    if (adjusted == null || adjusted == pixels) return accepted;
    final delta = adjusted - oldPixels;
    if (delta != 0) {
      tracker.recordCompensation(delta);
      correctPixels(adjusted);
      return false;
    }
    return accepted;
  }
}
