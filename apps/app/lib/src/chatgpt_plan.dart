import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'connection/connection.dart';
import 'connection/storage.dart';
import 'platform/links.dart';
import 'platform/web_page.dart';

/// The provider whose requests use the owner's ChatGPT plan.
const chatGptPlanProvider = 'oauth:openai-codex';

/// Where a ChatGPT account's usage is shown and managed.
final chatGptUsageAddress = Uri.parse('https://chatgpt.com/settings/usage');

/// Opens the ChatGPT usage page; false when there is no browser to open it.
Future<bool> openChatGptUsage(WidgetRef ref) async {
  final page = ref.read(webPageProvider);
  if (ref.read(isWebProvider) && page != null) {
    page.open(chatGptUsageAddress);
    return true;
  }
  final links = ref.read(appLinksProvider);
  if (links == null) return false;
  try {
    await links.openBrowser(chatGptUsageAddress);
    return true;
  } on Exception {
    return false;
  }
}

/// The usage page's address with a copy action, for a device without a
/// browser to open it.
class ChatGptUsageAddress extends StatelessWidget {
  const ChatGptUsageAddress({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PircInlineNotice(
      tone: PircInlineNoticeTone.info,
      text: '${l10n.updatesOpenAddress}\n$chatGptUsageAddress',
      actionLabel: l10n.copy,
      onAction: () => Clipboard.setData(
        ClipboardData(text: '$chatGptUsageAddress'),
      ).ignore(),
    );
  }
}

/// "Using ChatGPT plan" with "Manage usage", beside a chosen model of
/// [chatGptPlanProvider].
class ChatGptPlanNote extends ConsumerStatefulWidget {
  const ChatGptPlanNote({super.key, required this.padding});

  final EdgeInsetsGeometry padding;

  @override
  ConsumerState<ChatGptPlanNote> createState() => _ChatGptPlanNoteState();
}

class _ChatGptPlanNoteState extends ConsumerState<ChatGptPlanNote> {
  bool _showAddress = false;

  Future<void> _manage() async {
    final opened = await openChatGptUsage(ref);
    if (mounted && !opened) setState(() => _showAddress = true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.chatGptPlanUsing,
                  style: text.labelSmall?.copyWith(color: colors['text.muted']),
                ),
              ),
              TextButton(
                key: const ValueKey('chatgpt-plan-manage'),
                onPressed: _manage,
                child: Text(l10n.providersManageUsage),
              ),
            ],
          ),
          if (_showAddress) const ChatGptUsageAddress(),
        ],
      ),
    );
  }
}

/// Explains once on this device, after its first ChatGPT sign-in, whose usage
/// the requests take. True when the usage page was asked for.
Future<bool> explainChatGptPlanOnce(BuildContext context, WidgetRef ref) async {
  final prefs = ref.read(sharedPreferencesProvider);
  if (prefs.getBool(PrefKeys.chatGptPlanExplained) == true) return false;
  final l10n = AppLocalizations.of(context);
  final manage = await showPircSheet<bool>(
    context,
    title: l10n.chatGptPlanIntroTitle,
    useRootNavigator: true,
    builder: (context) => PircConfirmSheet(
      key: const ValueKey('chatgpt-plan-intro'),
      message: l10n.chatGptPlanIntro,
      cancelLabel: l10n.providersManageUsage,
      confirmLabel: l10n.chatGptPlanGotIt,
      onCancel: () => Navigator.of(context).pop(true),
      onConfirm: () => Navigator.of(context).pop(false),
    ),
  );
  await prefs.setBool(PrefKeys.chatGptPlanExplained, true);
  return manage ?? false;
}
