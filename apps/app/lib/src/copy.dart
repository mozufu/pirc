import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';

/// Copies [text] and says so, or that it did not work. Everything the app
/// copies goes through here, except a button of a message that says "Copied"
/// itself.
Future<void> copyText(BuildContext context, String text) async {
  final l10n = AppLocalizations.of(context);
  // The dialog of the button may be closed by the time the text is copied.
  final toast = PircToastScope.maybeOf(context);
  var copied = true;
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } on Exception {
    copied = false;
  }
  toast?.show(PircToastData(message: copied ? l10n.copied : l10n.copyFailed));
}
