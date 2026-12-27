import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../../l10n/app_localizations.dart';

/// Asks before control is taken from a device that just used it. The confirm
/// button names what goes on afterwards, sending by default.
Future<bool> confirmTakeover(
  BuildContext context,
  String name, {
  String? confirmLabel,
}) {
  final l10n = AppLocalizations.of(context);
  return showPircConfirmSheet(
    context,
    title: l10n.takeoverConfirm(name.isEmpty ? l10n.anotherDevice : name),
    cancelLabel: l10n.cancel,
    confirmLabel: confirmLabel ?? l10n.send,
    confirmKey: const Key('send-anyway'),
  );
}
