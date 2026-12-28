import 'package:flutter/widgets.dart';

/// Releases the painters a diagram's layout holds, when a new layout takes
/// its place or the diagram goes.
class ReleaseTextPainters extends StatefulWidget {
  const ReleaseTextPainters({
    super.key,
    required this.painters,
    required this.child,
  });
  final List<TextPainter> painters;
  final Widget child;

  @override
  State<ReleaseTextPainters> createState() => _ReleaseTextPaintersState();
}

class _ReleaseTextPaintersState extends State<ReleaseTextPainters> {
  @override
  void didUpdateWidget(ReleaseTextPainters old) {
    super.didUpdateWidget(old);
    final kept = Set<TextPainter>.identity()..addAll(widget.painters);
    for (final painter in old.painters) {
      if (!kept.contains(painter)) painter.dispose();
    }
  }

  @override
  void dispose() {
    for (final painter in widget.painters) {
      painter.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
