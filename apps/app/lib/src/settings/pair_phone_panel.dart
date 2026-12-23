import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';

/// Why a phone cannot use the address this page was opened at.
enum PhoneAddressProblem {
  /// The address names the computer it is read on.
  thisComputer,

  /// Plain HTTP: the phone app connects over HTTPS.
  notHttps,
}

/// What keeps a phone from using [gateway], or null. The first problem found
/// wins: an address that names this computer is wrong with HTTPS too.
PhoneAddressProblem? phoneAddressProblem(Uri gateway) {
  if (_namesThisComputer(gateway.host)) return PhoneAddressProblem.thisComputer;
  return gateway.scheme == 'https' ? null : PhoneAddressProblem.notHttps;
}

/// `localhost` and its subdomains, the loopback addresses and the unspecified
/// ones. [host] is as [Uri.host] gives it: an IPv6 address has no brackets.
bool _namesThisComputer(String host) {
  var name = host.toLowerCase();
  if (name.endsWith('.')) name = name.substring(0, name.length - 1);
  return name == 'localhost' ||
      name.endsWith('.localhost') ||
      name == '0.0.0.0' ||
      name == '::' ||
      name == '::1' ||
      // 127.0.0.0/8, written as IPv4 or mapped into IPv6.
      RegExp(r'^(::ffff:)?127(\.\d{1,3}){3}$').hasMatch(name) ||
      RegExp(r'^::ffff:7f[0-9a-f]{2}:[0-9a-f]{1,4}$').hasMatch(name);
}

const double _qrSize = 232;

/// The quiet zone inside [_qrSize]: at least four modules on every side for
/// the smallest symbol (21 modules), so for every larger one too.
const double _qrQuietZone = 32;

/// The panel width from which the code sits beside the instructions.
const double _besideWidth = 520;

/// Settings → Devices on the Web (pairing v2, plans/roadmap.md M11): a QR code
/// of the address this page is served from, which the app's scanner reads, and
/// what to do with the phone. It holds no secret and asks the Gateway nothing.
class PairPhonePanel extends ConsumerWidget {
  const PairPhonePanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final gateway = ref.watch(webOriginProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.devicePhoneTitle),
        GroupedList(
          children: [
            Padding(
              key: const Key('pair-phone'),
              padding: const EdgeInsets.all(PircSpacing.stackLg),
              child: _content(context, l10n, gateway),
            ),
          ],
        ),
      ],
    );
  }

  Widget _content(BuildContext context, AppLocalizations l10n, Uri gateway) {
    final address = gateway.origin;
    final problem = phoneAddressProblem(gateway);
    final code = Semantics(
      container: true,
      image: true,
      label: l10n.devicePhoneQr(address),
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(PircRadius.md),
        // Dark on light in both themes: scanners expect it.
        child: QrImageView(
          key: const Key('pair-phone-qr'),
          data: address,
          size: _qrSize,
          padding: const EdgeInsets.all(_qrQuietZone),
          backgroundColor: Colors.white,
          eyeStyle: const QrEyeStyle(
            eyeShape: QrEyeShape.square,
            color: Colors.black,
          ),
          dataModuleStyle: const QrDataModuleStyle(
            dataModuleShape: QrDataModuleShape.square,
            color: Colors.black,
          ),
        ),
      ),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: PircSpacing.stackMd,
      children: [
        // The words and buttons of the app's screens.
        _Steps([
          l10n.devicePhoneStepOpen(l10n.welcomeStart),
          l10n.devicePhoneStepScan(l10n.pairScan, l10n.pairV2Start),
          l10n.devicePhoneStepApprove(l10n.approvalApprove, l10n.pairV2Claim),
        ]),
        _Address(address),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: PircSpacing.stackLg,
      children: [
        if (problem != null)
          PircInlineNotice(
            key: const Key('pair-phone-problem'),
            tone: PircInlineNoticeTone.warning,
            icon: LucideIcons.triangleAlert,
            text: switch (problem) {
              PhoneAddressProblem.thisComputer => l10n.devicePhoneUnreachable(
                gateway.host,
              ),
              PhoneAddressProblem.notHttps => l10n.devicePhoneNotHttps,
            },
          ),
        LayoutBuilder(
          builder: (context, constraints) =>
              constraints.maxWidth >= _besideWidth
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: PircSpacing.stackLg,
                  children: [
                    code,
                    Expanded(child: text),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: PircSpacing.stackLg,
                  children: [
                    Center(child: code),
                    text,
                  ],
                ),
        ),
      ],
    );
  }
}

/// Numbered instructions, each read as one line with its number.
class _Steps extends StatelessWidget {
  const _Steps(this.steps);

  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final style = Theme.of(context).textTheme.bodyMedium;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: PircSpacing.stackSm,
      children: [
        for (final (i, step) in steps.indexed)
          MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: PircSpacing.stackSm,
              children: [
                Text(
                  '${i + 1}.',
                  style: style?.copyWith(
                    color: colors['text.secondary'],
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Expanded(child: Text(step, style: style)),
              ],
            ),
          ),
      ],
    );
  }
}

/// The address as text, to select or copy, for a phone that cannot scan.
class _Address extends StatelessWidget {
  const _Address(this.address);

  final String address;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: PircSpacing.stackXs,
      children: [
        Text(l10n.pairV2AddressLabel, style: text.bodySmall),
        Container(
          padding: const EdgeInsets.all(PircSpacing.stackMd),
          decoration: BoxDecoration(
            color: colors['surface.subtle'],
            borderRadius: BorderRadius.circular(PircRadius.md),
          ),
          // Flutter Web gives a screen reader nothing of a selectable text
          // until it is pressed, so the address is named here.
          child: Semantics(
            container: true,
            label: address,
            excludeSemantics: true,
            child: SelectableText(
              address,
              key: const Key('pair-phone-address'),
              style: text.bodyMedium,
            ),
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: OutlinedButton.icon(
            key: const Key('pair-phone-copy'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: address));
              if (context.mounted) showPircToast(context, l10n.copied);
            },
            icon: const Icon(LucideIcons.copy, size: PircSize.iconInline),
            label: Text(l10n.copy),
          ),
        ),
      ],
    );
  }
}
