import 'dart:async';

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
  if (context.mounted) {
    context.findAncestorStateOfType<_MessageCopyFeedbackState>()?.show();
  }
}

/// Local to the visible timeline, above its composer and keyboard.
class MessageCopyFeedback extends StatefulWidget {
  const MessageCopyFeedback({super.key, required this.child});
  final Widget child;

  @override
  State<MessageCopyFeedback> createState() => _MessageCopyFeedbackState();
}

class _MessageCopyFeedbackState extends State<MessageCopyFeedback> {
  Timer? _timer;

  void show() {
    _timer?.cancel();
    setState(() {
      _timer = Timer(const Duration(seconds: 2), () {
        setState(() => _timer = null);
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned(
          top: 12,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: AnimatedSwitcher(
                duration: PircMotionPolicy.of(context).fadeDuration,
                child: _timer == null
                    ? null
                    : Semantics(
                        liveRegion: true,
                        child: Material(
                          color: colors['text.primary'],
                          shape: const StadiumBorder(),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Text(
                              AppLocalizations.of(context).copied,
                              style: TextStyle(color: colors['surface.page']),
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
