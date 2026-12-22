import 'package:flutter/widgets.dart';

/// The widest a conversation card grows on a wide window. Cards keep their
/// message's leading edge and never center themselves in the leftover space.
const double conversationCardMaxWidth = 480;

/// Anchors a conversation card to the leading edge of its message column and
/// caps its width on wide windows while still filling narrow ones.
class ConversationCardFrame extends StatelessWidget {
  const ConversationCardFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: conversationCardMaxWidth),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}
