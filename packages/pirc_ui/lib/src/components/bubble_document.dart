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

/// How a [BubbleDocument] reaches the bubble it is in. There is one only
/// where the bubble has a menu; elsewhere the body brings its own.
class BubbleDocumentHost extends InheritedWidget {
  const BubbleDocumentHost._(this._state, {required super.child});

  final _BubbleState _state;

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
