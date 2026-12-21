import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/app_localizations.dart';
import 'platform/files.dart';

/// Share the original message or result, independent of the visible preview.
Future<void> shareMessage(
  BuildContext context,
  WidgetRef ref,
  String text, {
  String? subject,
}) async {
  final files = ref.read(filesPlatformProvider);
  try {
    if (files != null) {
      await files.shareText(text, subject: subject);
    } else {
      await SharePlus.instance.share(ShareParams(text: text, subject: subject));
    }
  } on Exception {
    if (!context.mounted) return;
    final l10n = AppLocalizations.of(context);
    final retry = await showPircSheet<bool>(
      context,
      title: l10n.shareFailed,
      builder: (sheet) => TextButton(
        onPressed: () => Navigator.pop(sheet, true),
        child: Text(l10n.retry),
      ),
    );
    if (retry == true && context.mounted) {
      await shareMessage(context, ref, text, subject: subject);
    }
  }
}

Future<void> copyMessage(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  showPircToast(context, AppLocalizations.of(context).copied);
}
