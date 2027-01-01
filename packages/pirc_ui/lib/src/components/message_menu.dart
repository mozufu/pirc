part of 'bubble.dart';

/// Gives a whole message its menu: its texts ([BubbleDocument]), the space
/// around them and the pictures between them. The texts find it through
/// [BubbleDocumentHost], so that the menu can select in the one it was opened
/// on and offer the code under it.
class PircMessageMenu extends StatefulWidget {
  const PircMessageMenu({
    super.key,
    required this.child,
    this.selectable = true,
    this.onCopyWhole,
    this.copyWholeLabel,
    this.selectTextLabel,
    this.onCopyCode,
    this.copyCodeLabel,
    this.onShareWhole,
    this.shareLabel,
    this.borderRadius,
  });

  final Widget child;

  /// Whether the message has a text to select in.
  final bool selectable;
  final VoidCallback? onCopyWhole;
  final String? copyWholeLabel;
  final String? selectTextLabel;
  final VoidCallback? onCopyCode;
  final String? copyCodeLabel;
  final VoidCallback? onShareWhole;
  final String? shareLabel;

  /// The shape of [child] to mark while the menu is open. Null when the child
  /// marks its own parts, as a [Bubble] does.
  final BorderRadius? borderRadius;

  @override
  State<PircMessageMenu> createState() => _PircMessageMenuState();
}

class _PircMessageMenuState extends State<PircMessageMenu> {
  /// Keeps the message while the gestures around it come and go.
  final _childKey = GlobalKey(debugLabel: 'message-menu-child');
  final _documents = <BubbleDocument>[];
  bool _selecting = false;

  /// Where the menu was asked for.
  Offset? _openedAt;

  /// The text the menu was opened on, or the first.
  BubbleDocument? get _document {
    final at = _openedAt;
    for (final document in _documents) {
      if (at != null && (document.globalBounds?.contains(at) ?? false)) {
        return document;
      }
    }
    return _documents.firstOrNull;
  }

  void _onSelectingChanged(bool selecting) {
    if (!mounted || _selecting == selecting) return;
    setState(() => _selecting = selecting);
  }

  @override
  Widget build(BuildContext context) {
    final onCopyCode = widget.onCopyCode;
    return PircMessageActions(
      enabled: !_selecting,
      highlightDescendant: widget.borderRadius == null,
      borderRadius: widget.borderRadius,
      onCopyWhole: widget.onCopyWhole,
      copyWholeLabel: widget.copyWholeLabel,
      onSelectText: widget.selectable
          ? () => _document?.enterSelectionMode()
          : null,
      selectTextLabel: widget.selectTextLabel,
      onShareWhole: widget.onShareWhole,
      shareLabel: widget.shareLabel,
      codeActionsBuilder: (position) {
        _openedAt = position;
        return [
          ...?_document?.codeActionsAt(position),
          if (onCopyCode != null)
            PircMessageCodeAction(
              label:
                  widget.copyCodeLabel ??
                  MaterialLocalizations.of(context).copyButtonLabel,
              onSelected: onCopyCode,
            ),
        ];
      },
      onMenuOpenChanged: (open) {
        for (final document in _documents) {
          document.setMenuOpen(open);
        }
      },
      child: KeyedSubtree(
        key: _childKey,
        child: BubbleDocumentHost._(this, child: widget.child),
      ),
    );
  }
}
