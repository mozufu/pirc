import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context).shareFailed)),
    );
  }
}
