import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../platform/links.dart';
import '../platform/web_page.dart';

const String _docsBase =
    'https://github.com/mozufu/pirc/blob/main/docs/deploy/';

/// Opens the styled pairing help sheet with concise prerequisites and three
/// public GitHub deployment documents. Links open in the platform browser or
/// Web tab; when no browser is available the sheet shows the address with a
/// copy action. The sheet never shows pairing links, tokens or secrets.
Future<void> showPairingHelp(BuildContext context) => showPircSheet<void>(
  context,
  useRootNavigator: true,
  grouped: true,
  titleBuilder: (context) => AppLocalizations.of(context).pairingHelp,
  contentPadding: const EdgeInsets.only(bottom: PircSpacing.stackXl),
  builder: (_) => const _PairingHelpSheet(),
);

class _PairingHelpSheet extends ConsumerWidget {
  const _PairingHelpSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final docs = [
      (
        key: const Key('pairing-help-device-tokens'),
        title: l10n.pairingHelpDeviceTokens,
        path: 'docs/deploy/reverse-proxy.md#device-tokens',
        url: Uri.parse('${_docsBase}reverse-proxy.md#device-tokens'),
      ),
      (
        key: const Key('pairing-help-troubleshooting'),
        title: l10n.pairingHelpTroubleshooting,
        path: 'docs/deploy/troubleshooting.md',
        url: Uri.parse('${_docsBase}troubleshooting.md'),
      ),
      (
        key: const Key('pairing-help-quickstart'),
        title: l10n.pairingHelpQuickstart,
        path: 'docs/deploy/quickstart-linux.md',
        url: Uri.parse('${_docsBase}quickstart-linux.md'),
      ),
    ];
    return Column(
      key: const Key('pairing-help-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            PircSpacing.gutterPhone,
            PircSpacing.stackXs,
            PircSpacing.gutterPhone,
            0,
          ),
          child: Text(
            l10n.pairingHelpIntro,
            style: text.bodyMedium?.copyWith(color: colors['text.secondary']),
          ),
        ),
        const SizedBox(height: PircSpacing.stackMd),
        GroupedList(
          children: [
            for (final doc in docs)
              PircOptionRow(
                key: doc.key,
                label: doc.title,
                subtitle: doc.path,
                icon: LucideIcons.externalLink,
                showCheck: false,
                onTap: () => _openDoc(context, ref, doc.url),
              ),
          ],
        ),
      ],
    );
  }
}

Future<void> _openDoc(BuildContext context, WidgetRef ref, Uri address) async {
  final page = ref.read(webPageProvider);
  if (ref.read(isWebProvider) && page != null) {
    page.open(address);
    return;
  }
  final links = ref.read(appLinksProvider);
  if (links != null) {
    try {
      await links.openBrowser(address);
      return;
    } on Exception {
      // No browser: show the address with a copy action.
    }
  }
  if (!context.mounted) return;
  await _showCopyFallback(context, address);
}

Future<void> _showCopyFallback(BuildContext context, Uri address) =>
    showPircSheet<void>(
      context,
      useRootNavigator: true,
      grouped: true,
      titleBuilder: (context) => AppLocalizations.of(context).pairingHelp,
      contentPadding: const EdgeInsets.fromLTRB(
        PircSpacing.gutterPhone,
        PircSpacing.stackXs,
        PircSpacing.gutterPhone,
        PircSpacing.stackXl,
      ),
      builder: (_) => _CopyLinkSheet(address: address),
    );

class _CopyLinkSheet extends StatefulWidget {
  const _CopyLinkSheet({required this.address});

  final Uri address;

  @override
  State<_CopyLinkSheet> createState() => _CopyLinkSheetState();
}

class _CopyLinkSheetState extends State<_CopyLinkSheet> {
  bool _copied = false;

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.address.toString()));
    } on Exception {
      // Keep the selectable address and Copy available for a retry instead of
      // claiming success when the platform refuses the clipboard.
      if (mounted) setState(() => _copied = false);
      return;
    }
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    return Column(
      key: const Key('pairing-help-copy-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.updatesOpenAddress, style: text.bodyMedium),
        const SizedBox(height: PircSpacing.stackSm),
        Container(
          padding: const EdgeInsets.all(PircSpacing.stackMd),
          decoration: BoxDecoration(
            color: colors['surface.layer'],
            borderRadius: BorderRadius.circular(PircRadius.md),
          ),
          child: SelectableText(
            widget.address.toString(),
            key: const Key('pairing-help-address'),
            style: text.bodyMedium,
          ),
        ),
        const SizedBox(height: PircSpacing.stackLg),
        FilledButton.icon(
          key: const Key('pairing-help-copy'),
          onPressed: _copy,
          icon: Icon(_copied ? LucideIcons.check : LucideIcons.copy),
          label: Text(_copied ? l10n.copied : l10n.copy),
        ),
      ],
    );
  }
}
