import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_render/pirc_render.dart';

import '../l10n/app_localizations.dart';
import 'message_search.dart';

/// Keep the header and the list connected only for this open conversation.
final conversationSearchProvider = Provider.autoDispose
    .family<MessageSearchController, String>((ref, key) {
      final controller = MessageSearchController();
      ref.onDispose(controller.dispose);
      return controller;
    });

String _potText(String body) => NativeMarkdown.visibleText(body, chat: true);

class ConversationSearchButton extends StatelessWidget {
  const ConversationSearchButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: AppLocalizations.of(context).searchMessages,
    onPressed: onPressed,
    icon: const Icon(LucideIcons.search, size: 20),
  );
}

class ThreadSearch extends ConsumerWidget {
  const ThreadSearch({
    super.key,
    required this.chatKey,
    this.viewpoint,
    required this.messages,
    required this.child,
  });

  final String chatKey;
  final String? viewpoint;
  final List<ThreadMessage> messages;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => MessageSearchScope(
    controller: ref.watch(
      conversationSearchProvider(
        viewpoint == null ? 'chat:$chatKey' : 'pov:$viewpoint:$chatKey',
      ),
    ),
    chatKey: chatKey,
    messages: [for (final m in messages) (id: m.id, text: m.body)],
    textOf: {
      for (final m in messages)
        if (m.fromPot) m.id: _potText,
    },
    child: child,
  );
}
