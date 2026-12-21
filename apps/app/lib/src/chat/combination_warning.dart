import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';

/// The capability combination warning (plans/security.md, Step 5): the
/// pot reads outside content, can reach private data, can act or send
/// outside, and acts on its own. The Gateway decides when it applies (a
/// refused save, or a pot whose combination needs confirmation); the
/// required "I understand" box enables Save or Create, which then sends
/// `confirmCombination`.
class CombinationWarning extends StatelessWidget {
  const CombinationWarning({
    super.key,
    required this.confirmed,
    required this.onChanged,
  });

  final bool confirmed;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final onChanged = this.onChanged;
    return Container(
      key: const ValueKey('combination-warning'),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      decoration: BoxDecoration(
        color: colors['status.warningSoft'],
        borderRadius: BorderRadius.circular(PircRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  LucideIcons.triangleAlert,
                  size: 16,
                  color: colors['text.warning'],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        l10n.combinationTitle,
                        style: TextStyle(
                          fontSize: PircType.bodySmall.size,
                          height: 20 / PircType.bodySmall.size,
                          fontWeight: FontWeight.w600,
                          color: colors['text.warning'],
                        ),
                      ),
                    ),
                    Text(
                      l10n.combinationBody,
                      style: TextStyle(
                        fontSize: PircType.meta.size,
                        height: 20 / PircType.meta.size,
                        color: colors['text.primary'],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          MergeSemantics(
            child: InkWell(
              key: const ValueKey('combination-confirm'),
              onTap: onChanged == null ? null : () => onChanged(!confirmed),
              borderRadius: BorderRadius.circular(PircRadius.md),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Checkbox(
                      value: confirmed,
                      onChanged: onChanged == null
                          ? null
                          : (value) => onChanged(value ?? false),
                    ),
                    Expanded(
                      child: Text(
                        l10n.combinationConfirm,
                        style: TextStyle(
                          fontSize: PircType.bodySmall.size,
                          height: 20 / PircType.bodySmall.size,
                          color: colors['text.primary'],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
