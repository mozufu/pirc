import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/data.dart';
import '../connection/pairing_widgets.dart';
import '../format.dart';

const double _approvalCodeLetterSpacing = 4;

final _pairingApprovalProvider = FutureProvider.autoDispose
    .family<PairingApproval, String>(
      (ref, id) => PairingApi(requireApi(ref)).view(id),
    );

/// The Web build's pairing v2 approval page (`/?pair=<id>`, plans/roadmap.md
/// M8 step 2; served from M11): the device name, its platform, how long the
/// device stays paired, and Approve or Deny. After Approve it shows the
/// 6-digit code to type in the app; on a reload it shows it again while the
/// Gateway still gives it (only to the user who approved, while the app can
/// claim). The Gateway accepts these calls only from a browser identity.
class PairingApprovalScreen extends ConsumerStatefulWidget {
  const PairingApprovalScreen({super.key, required this.requestId});
  final String requestId;

  @override
  ConsumerState<PairingApprovalScreen> createState() =>
      _PairingApprovalScreenState();
}

class _PairingApprovalScreenState extends ConsumerState<PairingApprovalScreen> {
  PairingApproval? _decided;
  String? _error;
  bool _busy = false;

  Future<void> _decide(bool approve) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final pairing = PairingApi(api);
      final result = approve
          ? await pairing.approve(widget.requestId)
          : await pairing.deny(widget.requestId);
      if (mounted) {
        PircHaptics.light(context);
        setState(() => _decided = result);
      }
    } on ApiError catch (error) {
      if (!mounted) return;
      if (error.status == 409 || error.status == 404) {
        // Decided elsewhere or gone: show what the Gateway says now.
        ref.invalidate(_pairingApprovalProvider(widget.requestId));
      } else {
        setState(() => _error = error.message);
      }
      PircHaptics.light(context);
    } on PircException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
        PircHaptics.light(context);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _code(BuildContext context, PairingApproval approved) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final code = approved.code ?? '';
    final expires = ref
        .read(clockProvider)()
        .add(Duration(milliseconds: approved.expiresAt - approved.serverNow));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.pairApprovalCodeTitle, style: text.titleMedium),
        const SizedBox(height: PircSpacing.stackMd),
        PairingCard(
          child: SelectableText(
            // Two groups of three, read aloud more easily.
            code.length == 6
                ? '${code.substring(0, 3)} ${code.substring(3)}'
                : code,
            key: const Key('pairing-approval-code'),
            style: text.displayMedium?.copyWith(
              color: colors['text.primary'],
              fontFeatures: const [FontFeature.tabularFigures()],
              letterSpacing: _approvalCodeLetterSpacing,
            ),
          ),
        ),
        const SizedBox(height: PircSpacing.stackSm),
        Text(
          l10n.pairApprovalCodeNote(
            clockTime(
              context,
              expires.millisecondsSinceEpoch,
              now: ref.read(clockProvider)(),
            ),
          ),
          style: text.bodySmall,
        ),
      ],
    );
  }

  Widget _content(
    BuildContext context,
    AppLocalizations l10n,
    TextTheme text,
    PircColorTokens colors,
    PairingApproval value,
  ) {
    final decided = _decided;
    final Widget decision;
    if (decided != null && decided.status == 'approved') {
      decision = _code(context, decided);
    } else if (decided == null &&
        value.status == 'approved' &&
        (value.code ?? '').isNotEmpty) {
      // Approved by this user, reloaded: the Gateway gives the code again
      // while the app can still claim, so the approver can finish.
      decision = _code(context, value);
    } else if (decided != null) {
      decision = Text(l10n.pairApprovalDenied, style: text.titleMedium);
    } else if (value.status == 'expired') {
      decision = Text(l10n.pairApprovalExpired, style: text.titleMedium);
    } else if (value.status != 'pending') {
      decision = Text(l10n.pairApprovalDecided, style: text.titleMedium);
    } else {
      decision = PairingActions(
        expandSecondary: true,
        secondary: OutlinedButton(
          key: const Key('pairing-approval-deny'),
          onPressed: _busy ? null : () => _decide(false),
          child: Text(l10n.approvalDeny),
        ),
        primary: FilledButton(
          key: const Key('pairing-approval-approve'),
          onPressed: _busy ? null : () => _decide(true),
          child: Text(l10n.approvalApprove),
        ),
      );
    }
    final leadingColor = colors['text.secondary'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.pairApprovalTitle(value.deviceName),
            style: text.headlineSmall,
          ),
        ),
        const SizedBox(height: PircSpacing.stackLg),
        PairingCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GroupedRow(
                leading: Icon(
                  LucideIcons.smartphone,
                  size: PircSize.iconRow,
                  color: leadingColor,
                ),
                titleWidget: Text(value.deviceName, style: text.bodyMedium),
                subtitle: l10n.pairApprovalPlatform(value.platform),
                wrapSubtitle: true,
              ),
              if (value.maxDays != null) ...[
                Divider(
                  height: 1,
                  indent: PircSpacing.gutterPhone,
                  color: colors['line.hairline'],
                ),
                GroupedRow(
                  leading: Icon(
                    LucideIcons.clock,
                    size: PircSize.iconRow,
                    color: leadingColor,
                  ),
                  titleWidget: Text(
                    l10n.approvalPairingLifetime(
                      value.idleDays ?? 0,
                      value.maxDays!,
                    ),
                    style: text.bodyMedium,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: PircSpacing.stackMd),
        Text(l10n.pairApprovalNote, style: text.bodySmall),
        if (_error != null) ...[
          const SizedBox(height: PircSpacing.stackMd),
          PairingFeedback(
            tone: PairingFeedbackTone.danger,
            icon: LucideIcons.circleX,
            text: _error!,
          ),
        ],
        const SizedBox(height: PircSpacing.stackLg),
        decision,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final request = ref.watch(_pairingApprovalProvider(widget.requestId));
    final Widget body = switch (request) {
      AsyncValue(:final value?) => _content(context, l10n, text, colors, value),
      AsyncValue(:final error?) when error is! NotConnected => Text(
        l10n.approvalMissing,
        style: text.bodyMedium,
      ),
      _ => const Padding(
        padding: EdgeInsets.symmetric(vertical: PircSpacing.stackXl),
        child: Center(child: PircProgress(size: PircProgressSize.block)),
      ),
    };
    return PairingPage(children: [body]);
  }
}
