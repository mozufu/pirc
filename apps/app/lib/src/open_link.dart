import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'connection/storage.dart';
import 'copy.dart';
import 'platform/links.dart';
import 'platform/web_page.dart';

/// The address a link in a message opens, or null when it opens none: a whole
/// http or https address, without a user name, and not one of the Gateway.
Uri? linkAddress(String reference, {Uri? gateway, bool web = false}) {
  if (web) return publicContentAddress(reference);
  final address = Uri.tryParse(reference.trim());
  if (address == null ||
      !(address.isScheme('http') || address.isScheme('https')) ||
      address.userInfo.isNotEmpty ||
      !_plainHost.hasMatch(address.host)) {
    return null;
  }
  final host = _withoutDot(address.host);
  if (gateway != null &&
      host == _withoutDot(gateway.host) &&
      _ownPort(address) == _ownPort(gateway)) {
    return null;
  }
  return address;
}

final _plainHost = RegExp(r'^[a-z0-9.:_\-]+$', caseSensitive: false);

/// Null for the usual port of either scheme: both name the same server, as
/// for [publicContentAddress].
int? _ownPort(Uri address) => address.hasPort ? address.port : null;

String _withoutDot(String host) =>
    host.toLowerCase().replaceFirst(RegExp(r'\.+$'), '');

/// Shows the whole address of a link in a message, and opens it in the browser
/// only after the user agreed. The words of a link can name another site than
/// its address does. Anything but a web address opens nothing, as a path or a
/// script.
Future<void> askToOpenLink(BuildContext context, String reference) async {
  final text = reference.trim();
  if (!RegExp(r'^https?:', caseSensitive: false).hasMatch(text)) return;
  final container = ProviderScope.containerOf(context, listen: false);
  final page = container.read(webPageProvider);
  final address = linkAddress(
    text,
    gateway: Uri.tryParse(
      container
              .read(sharedPreferencesProvider)
              .getString(PrefKeys.gatewayUrl) ??
          '',
    ),
    web: page != null,
  );
  final l10n = AppLocalizations.of(context);
  await showPircSheet<void>(
    context,
    title: address == null ? l10n.linkRefusedTitle : l10n.linkOpenTitle,
    closeLabel: l10n.close,
    useRootNavigator: true,
    builder: (context) => _LinkSheet(
      shown: address?.toString() ?? text,
      address: address,
      open: (address) async {
        if (page != null) return page.open(address);
        final links = container.read(appLinksProvider);
        if (links == null) throw StateError('No browser');
        await links.openBrowser(address);
      },
    ),
  );
}

/// A tap on [reference] in a text. Without a pointer on it, it holds nothing
/// that needs an end.
GestureRecognizer linkTap(BuildContext context, String reference) =>
    TapGestureRecognizer()
      ..onTap = () {
        if (context.mounted) askToOpenLink(context, reference);
      };

class _LinkSheet extends StatefulWidget {
  const _LinkSheet({
    required this.shown,
    required this.address,
    required this.open,
  });

  final String shown;

  /// What opens; null when nothing does.
  final Uri? address;
  final Future<void> Function(Uri address) open;

  @override
  State<_LinkSheet> createState() => _LinkSheetState();
}

class _LinkSheetState extends State<_LinkSheet> {
  bool _failed = false;

  Future<void> _open(Uri address) async {
    try {
      // At once: a browser opens a tab only while the tap is handled.
      await widget.open(address);
      if (mounted) Navigator.of(context).pop();
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final address = widget.address;
    final note = _failed
        ? l10n.linkFailed
        : address != null && address.host.contains('xn--')
        ? l10n.linkLookalike
        : null;
    void copy() => copyText(context, widget.shown);
    return PircConfirmSheet(
      cancelLabel: address == null ? l10n.close : l10n.cancel,
      onCancel: () => Navigator.of(context).pop(),
      confirmLabel: address == null ? l10n.linkCopy : l10n.linkOpen,
      confirmKey: const ValueKey('link-open'),
      onConfirm: address == null ? copy : () => _open(address),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackSm,
        children: [
          if (address != null)
            Text(
              address.hasPort
                  ? '${address.host}:${address.port}'
                  : address.host,
              key: const ValueKey('link-host'),
              style: text.titleMedium,
            ),
          Container(
            constraints: const BoxConstraints(maxHeight: 160),
            decoration: BoxDecoration(
              color: colors['surface.subtle'],
              borderRadius: BorderRadius.circular(PircRadius.md),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(PircSpacing.stackMd),
              child: PircSelectableText(
                widget.shown,
                key: const ValueKey('link-address'),
                style: PircType.monoCode.style(color: colors['text.primary']),
              ),
            ),
          ),
          if (note != null)
            Text(
              note,
              style: text.bodySmall?.copyWith(
                color: colors[_failed ? 'status.danger' : 'text.secondary'],
              ),
            ),
          if (address != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('link-copy'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsetsDirectional.only(
                    end: PircSpacing.stackSm,
                  ),
                ),
                onPressed: copy,
                icon: const Icon(LucideIcons.copy, size: 16),
                label: Text(l10n.linkCopy),
              ),
            ),
        ],
      ),
    );
  }
}
