part of 'bubble.dart';

/// A message body the app draws itself inside a [Bubble.document], such as
/// Markdown. It brings its own fold, reveal and text selection; the bubble
/// keeps the gestures and the menu, and asks the body for what they need.
abstract interface class BubbleDocument {
  /// Switches the body to native text selection.
  void enterSelectionMode();

  /// The message menu opened or closed: a reveal waits meanwhile.
  void setMenuOpen(bool open);

  /// Copy for the code block under [globalPosition], or for each block.
  List<PircMessageCodeAction> codeActionsAt(Offset? globalPosition);

  /// Where the body is on the screen.
  Rect? get globalBounds;
}

/// One of the things a message is made of, shown below each other: a text in
/// the bubble's frame, or something that stands on its own, such as a picture.
@immutable
class BubblePart {
  const BubblePart.framed(this.child) : framed = true;
  const BubblePart.bare(this.child) : framed = false;

  final Widget child;
  final bool framed;
}

/// Where a [Bubble] stands among the messages its sender wrote in a row. Two
/// that touch have small corners between them, the name is above the first and
/// the avatar beside the last.
class BubbleRun extends InheritedWidget {
  const BubbleRun({
    super.key,
    required this.above,
    required this.below,
    required super.child,
  });

  /// Whether a message of the same row is right above, and right below.
  final bool above;
  final bool below;

  /// The gap between two messages of a row, and between the parts of one.
  static const gap = 3.0;

  static BubbleRun? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BubbleRun>();

  @override
  bool updateShouldNotify(BubbleRun oldWidget) =>
      above != oldWidget.above || below != oldWidget.below;
}

/// The corners for a [BubblePart.bare], which draws its own shape.
class BubbleCorners extends InheritedWidget {
  const BubbleCorners._({required this.radius, required super.child});

  final BorderRadius radius;

  static BorderRadius of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BubbleCorners>()?.radius ??
      const BorderRadius.all(Radius.circular(PircRadius.bubble));

  @override
  bool updateShouldNotify(BubbleCorners oldWidget) =>
      radius != oldWidget.radius;
}

/// How a [BubbleDocument] reaches the menu of its message. There is one only
/// where the message has a menu ([PircMessageMenu]); elsewhere the body brings
/// its own.
class BubbleDocumentHost extends InheritedWidget {
  const BubbleDocumentHost._(this._state, {required super.child});

  final _PircMessageMenuState _state;

  static BubbleDocumentHost? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BubbleDocumentHost>();

  void attach(BubbleDocument document) => _state._documents.add(document);

  void detach(BubbleDocument document) => _state._documents.remove(document);

  /// While the reader selects text the bubble leaves the gestures alone.
  void selectingChanged(bool selecting) =>
      _state._onSelectingChanged(selecting);

  @override
  bool updateShouldNotify(BubbleDocumentHost oldWidget) =>
      _state != oldWidget._state;
}
