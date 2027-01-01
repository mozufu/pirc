import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/data.dart';
import '../connection/pairing_widgets.dart';
import '../diagnostics/shown_error.dart';
import '../format.dart';

const double _approvalCodeLetterSpacing = 4;

/// How often the page brings its "asked … ago" up to date.
const Duration _approvalAgeInterval = Duration(seconds: 15);

/// A request as the Gateway showed it, its times placed on this device's
/// clock when it was read, so that later rebuilds do not move them.
typedef _Shown = ({
  PairingApproval approval,
  DateTime endsAt,
  DateTime? askedAt,
});

_Shown _shown(PairingApproval approval, DateTime now) {
  final created = approval.createdAt;
  return (
    approval: approval,
    endsAt: now.add(
      Duration(milliseconds: approval.expiresAt - approval.serverNow),
    ),
    askedAt: created == null
        ? null
        : now.subtract(Duration(milliseconds: approval.serverNow - created)),
  );
}

final _pairingApprovalProvider = FutureProvider.autoDispose
    .family<_Shown, String>((ref, id) async {
      final clock = ref.watch(clockProvider);
      final approval = await PairingApi(requireApi(ref)).view(id);
      return _shown(approval, clock());
    });

/// The Web build's pairing v2 approval page (`/?pair=<id>`, plans/roadmap.md
/// M8 step 2; served from M11): the device name, its platform, when and from
/// where it asked, how long the device stays paired, and Approve or Deny.
/// The time and the address are absent from an older Gateway; the address is
/// unknown when the proxy does not tell it. After Approve it shows the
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
  _Shown? _decided;
  ShownError? _error;
  bool _busy = false;
  late final Timer _age;

  @override
  void initState() {
    super.initState();
    _age = Timer.periodic(_approvalAgeInterval, (_) => setState(() {}));
  }

  @override
  void dispose() {
    _age.cancel();
    super.dispose();
  }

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
        setState(() => _decided = _shown(result, ref.read(clockProvider)()));
      }
    } on ApiError catch (error) {
      if (!mounted) return;
      if (error.status == 409 || error.status == 404) {
        // Decided elsewhere or gone: show what the Gateway says now.
        ref.invalidate(_pairingApprovalProvider(widget.requestId));
      } else {
        setState(() => _error = ShownError.of(error));
      }
      PircHaptics.light(context);
    } on PircException catch (error) {
      if (mounted) {
        setState(() => _error = ShownError.of(error));
        PircHaptics.light(context);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _code(BuildContext context, _Shown approved) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final code = approved.approval.code ?? '';
    // Two groups of three are easier to read and to type.
    final groups = code.length == 6
        ? [code.substring(0, 3), code.substring(3)]
        : [code];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.pairApprovalCodeTitle, style: text.titleMedium),
        const SizedBox(height: PircSpacing.stackMd),
        PairingCard(
          // Flutter Web gives a screen reader nothing of a selectable text
          // until it is pressed, so the code is named here, digit by digit.
          child: Semantics(
            container: true,
            label: groups.map((group) => group.split('').join(' ')).join(', '),
            excludeSemantics: true,
            child: PircSelectableText(
              groups.join(' '),
              key: const Key('pairing-approval-code'),
              style: text.displayMedium?.copyWith(
                color: colors['text.primary'],
                fontFeatures: const [FontFeature.tabularFigures()],
                letterSpacing: _approvalCodeLetterSpacing,
              ),
            ),
          ),
        ),
        const SizedBox(height: PircSpacing.stackSm),
        Text(
          l10n.pairApprovalCodeNote(
            clockTime(
              context,
              approved.endsAt.millisecondsSinceEpoch,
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
    _Shown read,
  ) {
    final value = read.approval;
    final decided = _decided;
    final Widget decision;
    if (decided != null && decided.approval.status == 'approved') {
      decision = _code(context, decided);
    } else if (decided == null &&
        value.status == 'approved' &&
        (value.code ?? '').isNotEmpty) {
      // Approved by this user, reloaded: the Gateway gives the code again
      // while the app can still claim, so the approver can finish.
      decision = _code(context, read);
    } else if (decided != null) {
      decision = Text(l10n.pairApprovalDenied, style: text.titleMedium);
    } else if (value.replaced) {
      decision = Text(l10n.pairApprovalReplaced, style: text.titleMedium);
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
    Icon leading(IconData icon) =>
        Icon(icon, size: PircSize.iconRow, color: leadingColor);
    final divider = Divider(
      height: 1,
      indent: PircSpacing.gutterPhone,
      color: colors['line.hairline'],
    );
    final askedAt = read.askedAt;
    final address = value.sourceAddress;
    final now = ref.read(clockProvider)();
    final minutes = askedAt == null ? 0 : now.difference(askedAt).inMinutes;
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
              MergeSemantics(
                child: GroupedRow(
                  leading: leading(LucideIcons.smartphone),
                  titleWidget: Text(value.deviceName, style: text.bodyMedium),
                  subtitle:
                      '${l10n.pairApprovalNameNote}\n'
                      '${l10n.pairApprovalPlatform(value.platform)}',
                  wrapSubtitle: true,
                ),
              ),
              // An older Gateway tells neither when nor from where.
              if (askedAt != null) ...[
                divider,
                MergeSemantics(
                  child: GroupedRow(
                    key: const Key('pairing-approval-asked'),
                    leading: leading(LucideIcons.history),
                    title: minutes < 1
                        ? l10n.pairApprovalAskedNow
                        : l10n.pairApprovalAskedMinutes(minutes),
                    subtitle: l10n.pairApprovalAskedAt(
                      clockTime(
                        context,
                        askedAt.millisecondsSinceEpoch,
                        now: now,
                      ),
                    ),
                    wrapSubtitle: true,
                  ),
                ),
                divider,
                MergeSemantics(
                  child: GroupedRow(
                    key: const Key('pairing-approval-source'),
                    leading: leading(LucideIcons.network),
                    title: address == null
                        ? l10n.pairApprovalSourceUnknown
                        : l10n.pairApprovalSource(address),
                    subtitle: address == null
                        ? l10n.pairApprovalSourceUnknownNote
                        : null,
                    wrapSubtitle: true,
                  ),
                ),
              ],
              if (value.maxDays != null) ...[
                divider,
                GroupedRow(
                  leading: leading(LucideIcons.clock),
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
            text: _error!.text,
            reference: requestReference(context, _error!.requestId),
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
