import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';

/// The note above content whose HTML holds scripts: messages and results are
/// shown statically on every platform and none of their scripts run (P34).
class ScriptsNote extends StatelessWidget {
  const ScriptsNote({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: PircSpacing.stackSm),
    child: PircInlineNotice(
      tone: PircInlineNoticeTone.info,
      // It states what the content is, and rows come and go as they scroll.
      liveRegion: false,
      text: AppLocalizations.of(context).contentHoldsScripts,
    ),
  );
}
