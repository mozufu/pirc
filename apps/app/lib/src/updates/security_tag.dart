import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';

/// Marks an advisory of kind `security` wherever one is listed. The kind is
/// said in words; how urgent it is stays with the colours around it, so
/// neither rests on the other.
class SecurityTag extends StatelessWidget {
  const SecurityTag({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Semantics(
      container: true,
      label: l10n.advisorySecuritySemantics,
      excludeSemantics: true,
      child: LogTag(l10n.advisorySecurity),
    );
  }
}
