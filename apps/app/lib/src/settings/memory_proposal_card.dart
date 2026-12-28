import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';

/// A change to the user's memory the assistant proposes: the entry as it is,
/// the text proposed and where it comes from, so that the user sees what an
/// approval does. [proposal] is one of `GET /api/memory`'s, with its
/// `target`; [chat] is the name of the conversation it was said in. A null
/// callback disables its button.
class MemoryProposalCard extends StatelessWidget {
  const MemoryProposalCard({
    super.key,
    required this.proposal,
    required this.chat,
    required this.onApprove,
    required this.onReject,
  });

  final Map<Object?, Object?> proposal;
  final String? chat;
  final VoidCallback? onApprove;
  final VoidCallback? onReject;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final target = proposal['target'] as Map?;
    final content = proposal['content'] as String?;
    final quote = proposal['quote'] as String?;
    final small = TextStyle(
      fontSize: PircType.meta.size,
      height: 20 / PircType.meta.size,
      color: colors['text.muted'],
    );
    final text = Theme.of(context).textTheme.bodyMedium;
    Widget part(String key, String label, String value) => Padding(
      key: ValueKey('memory-proposal-$key'),
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: small),
          Text(value, style: text),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.gutterPhone,
        12,
        PircSpacing.gutterPhone,
        12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(switch (proposal['action']) {
            'add' => l10n.memoryProposalAdd,
            'replace' => l10n.memoryProposalReplace,
            'remove' => l10n.memoryProposalRemove,
            final other => '$other',
          }, style: text?.copyWith(fontWeight: FontWeight.w600)),
          if (target != null)
            part('old', l10n.memoryProposalNow, '${target['content']}'),
          if (content != null && content.isNotEmpty)
            part('new', l10n.memoryProposalNew, content),
          if (quote != null && quote.isNotEmpty)
            part(
              'source',
              chat == null
                  ? l10n.memoryProposalWords
                  : l10n.memoryProposalWordsIn(chat!),
              quote,
            ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: PircSpacing.stackSm,
            runSpacing: PircSpacing.stackSm,
            children: [
              TextButton(onPressed: onReject, child: Text(l10n.memoryReject)),
              FilledButton(
                onPressed: onApprove,
                child: Text(l10n.memoryApprove),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
