import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import '../format.dart';
import '../plain_text.dart';
import 'management_access.dart';
import 'pair_phone_panel.dart';
import 'settings_widgets.dart';

/// Paired devices and the revocations a node has not applied yet, read with
/// the `devices:read` grant and again on `devices_changed`.
final devicesProvider = FutureProvider.autoDispose<DevicesOverview>((ref) {
  watchHint(ref, 'devices_changed');
  final access = ref.watch(managementAccessProvider);
  if (!access.covers('devices:read')) return const DevicesOverview(devices: []);
  return DevicesApi(requireApi(ref)).overview();
});

/// Asks for management access and shows where to approve it, on the grouped
/// settings surface used by the rest of Settings.
class AccessCard extends ConsumerWidget {
  const AccessCard({
    super.key,
    required this.capabilities,
    required this.reason,
    this.title,
    this.icon,
  });

  final List<String> capabilities;
  final String reason;
  final String? title;
  final IconData? icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final access = ref.watch(managementAccessProvider);
    final actions = ref.read(managementAccessProvider.notifier);
    // Several cards may ask for different access: each shows its own request.
    final mine =
        access.capabilities.length == capabilities.length &&
        access.capabilities.every(capabilities.contains);
    final waiting = mine && access.phase == AccessPhase.waiting;
    final iconData = icon;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.gutterPhone,
        PircSpacing.stackLg,
        PircSpacing.gutterPhone,
        0,
      ),
      child: Material(
        color: colors['surface.layer'],
        borderRadius: BorderRadius.circular(PircRadius.lg),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(PircSpacing.stackLg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: PircSpacing.stackMd,
                children: [
                  if (iconData != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(
                        iconData,
                        size: PircSize.iconRow,
                        color: colors['text.secondary'],
                      ),
                    ),
                  Expanded(
                    child: Text(
                      title ?? l10n.accessNeeded,
                      style: text.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: PircSpacing.stackXs),
              Text(reason, style: text.bodySmall),
              if (waiting && access.address != null) ...[
                const SizedBox(height: PircSpacing.stackMd),
                Text(l10n.accessOpenInBrowser, style: text.bodySmall),
                const SizedBox(height: PircSpacing.stackXs),
                SelectableText(
                  access.address.toString(),
                  key: const Key('access-address'),
                  style: text.bodyMedium,
                ),
                if (access.expiresAt != null)
                  Text(
                    l10n.accessRequestExpires(
                      clockTime(
                        context,
                        access.expiresAt!.millisecondsSinceEpoch,
                        now: ref.read(clockProvider)(),
                      ),
                    ),
                    style: text.bodySmall,
                  ),
              ],
              if (mine && access.phase == AccessPhase.denied)
                Text(l10n.accessDenied, style: text.bodySmall),
              if (mine && access.phase == AccessPhase.expired)
                Text(l10n.accessExpired, style: text.bodySmall),
              if (mine && access.error != null) ...[
                Text(access.error!.text, style: text.bodySmall),
                ...requestIdLines(access.error!.requestId),
              ],
              const SizedBox(height: PircSpacing.stackMd),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: PircSpacing.stackSm,
                  runSpacing: PircSpacing.stackSm,
                  children: [
                    if (waiting) ...[
                      OutlinedButton.icon(
                        onPressed: () => Clipboard.setData(
                          ClipboardData(text: access.address.toString()),
                        ),
                        icon: const Icon(LucideIcons.copy, size: 16),
                        label: Text(l10n.copy),
                      ),
                      TextButton(
                        onPressed: actions.cancel,
                        child: Text(l10n.cancel),
                      ),
                    ] else
                      FilledButton(
                        onPressed: access.phase == AccessPhase.requesting
                            ? null
                            : () => actions.request(capabilities),
                        child: Text(l10n.accessAsk),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Settings → Devices: list (`devices:read`), revoke (`devices:revoke`) and
/// "Pair a new device" (`devices:pair`), which shows the link and its QR
/// code one time, with the new device's lifetime. On Web the browser is the
/// owner's session ([AccessState.browser]): no grant is asked for, and the
/// link is made for the origin the page is served from. The link holds the
/// device token: it lives only in the dialog that shows it and is never
/// stored or logged. The Web page also shows how a phone pairs with a browser
/// ([PairPhonePanel]).
class DevicesPage extends ConsumerStatefulWidget {
  const DevicesPage({super.key});

  @override
  ConsumerState<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends ConsumerState<DevicesPage> {
  String? _failure;
  bool _failureUnknown = false;
  VoidCallback? _failureRetry;
  bool _busy = false;
  bool _checking = false;

  bool get _blocked => _busy || _checking || _failureUnknown;

  void _fail(String message, {bool unknown = false, VoidCallback? retry}) {
    if (!mounted) return;
    setState(() {
      _failure = message;
      _failureUnknown = unknown;
      _failureRetry = retry;
    });
  }

  void _clearFailure() {
    if (!mounted || _failure == null) return;
    setState(() {
      _failure = null;
      _failureUnknown = false;
      _failureRetry = null;
    });
  }

  /// Only reads the devices again; never repeats the failed request. The
  /// warning and disabled actions stay until a read succeeds.
  Future<void> _checkDevices() async {
    if (!mounted || _checking || _busy) return;
    setState(() => _checking = true);
    ref.invalidate(devicesProvider);
    try {
      await ref.read(devicesProvider.future);
      if (!mounted) return;
      setState(() {
        _failure = null;
        _failureUnknown = false;
        _failureRetry = null;
      });
    } catch (_) {
      // Keep the unknown outcome and Check status available for another read.
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final access = ref.watch(managementAccessProvider);
    final devices = ref.watch(devicesProvider);
    final children = <Widget>[];
    void gap() => children.add(const SizedBox(height: PircSpacing.stackLg));
    if (_failure != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: PircInlineNotice(
            key: const ValueKey('devices-error'),
            tone: _failureUnknown
                ? PircInlineNoticeTone.warning
                : PircInlineNoticeTone.danger,
            text: _failure!,
            actionLabel: _failureUnknown
                ? l10n.checkStatus
                : _failureRetry != null
                ? l10n.retry
                : null,
            actionKey: const ValueKey('devices-error-action'),
            onAction: _failureUnknown
                ? (_checking || _busy ? null : _checkDevices)
                : (_blocked ? null : _failureRetry),
          ),
        ),
      );
    }
    if (!access.covers('devices:read')) {
      children.add(
        AccessCard(
          capabilities: const ['devices:read', 'devices:revoke'],
          reason: l10n.accessDevicesReason,
          title: l10n.capabilityDevicesRead,
          icon: LucideIcons.smartphone,
        ),
      );
    } else {
      switch (devices) {
        case AsyncValue(:final value?):
          final rows = <Widget>[
            for (final device in value.devices)
              SettingsControlRow(
                leading: const SettingsLeadingIcon(LucideIcons.smartphone),
                title: device.name,
                subtitle: l10n.deviceLastUsed(
                  listTime(
                    context,
                    device.lastUsedAt,
                    now: ref.read(clockProvider)(),
                  ),
                ),
                wrapSubtitle: true,
                control: access.covers('devices:revoke')
                    ? TextButton(
                        onPressed: _blocked ? null : () => _revoke(device),
                        child: Text(l10n.deviceRevoke),
                      )
                    : null,
              ),
            for (final pending in value.pendingRevocations)
              GroupedRow(
                key: ValueKey('pending-${pending.deviceId}-${pending.nodeId}'),
                leading: const SettingsLeadingIcon(LucideIcons.clock),
                title: _pendingText(context, ref, pending),
                subtitle: l10n.devicePendingRevocationHint,
                wrapTitle: true,
                wrapSubtitle: true,
              ),
            if (!access.covers('devices:revoke'))
              GroupedRow(
                leading: const SettingsLeadingIcon(LucideIcons.lock),
                title: l10n.deviceRevokeNeedsAccess,
                wrapTitle: true,
              ),
          ];
          if (rows.isNotEmpty) {
            gap();
            children.add(GroupedList(children: rows));
          }
        case AsyncValue(:final error?):
          children.add(
            SettingsErrorState(
              message: l10n.listFailed,
              detail: '$error',
              requestId: shownRequestId(error),
              retryLabel: l10n.retry,
              onRetry: () => ref.invalidate(devicesProvider),
            ),
          );
        default:
          children.add(const SettingsLoading());
      }
    }
    // On Web a phone pairs from the panel (v2). The one-time link below it
    // (v1) stays until M11 removes it, and says how it differs.
    final web = ref.watch(isWebProvider);
    if (web) children.add(const PairPhonePanel());
    if (access.covers('devices:pair')) {
      gap();
      children.add(
        GroupedList(
          children: [
            GroupedRow(
              leading: SettingsLeadingIcon(
                web ? LucideIcons.link : LucideIcons.qrCode,
              ),
              title: l10n.devicePair,
              wrapTitle: true,
              subtitle: web ? l10n.devicePhoneLinkHint : null,
              wrapSubtitle: true,
              onTap: _blocked ? null : _pair,
            ),
          ],
        ),
      );
    } else {
      children.add(
        AccessCard(
          capabilities: const ['devices:pair', 'devices:read'],
          reason: l10n.accessPairReason,
          title: l10n.capabilityDevicesPair,
          icon: LucideIcons.qrCode,
        ),
      );
    }
    return SettingsPage(title: l10n.settingsDevices, children: children);
  }

  /// One line naming the removed device, the node that has not ended its
  /// terminals yet and since when; without the name when the Gateway no
  /// longer has it.
  String _pendingText(
    BuildContext context,
    WidgetRef ref,
    PendingRevocation pending,
  ) {
    final l10n = AppLocalizations.of(context);
    final time = listTime(
      context,
      pending.since,
      now: ref.read(clockProvider)(),
    );
    final name = pending.label;
    return name == null
        ? l10n.devicePendingRevocationUnnamed(pending.nodeId, time)
        : l10n.devicePendingRevocation(name, pending.nodeId, time);
  }

  Future<void> _revoke(DeviceSummary device) async {
    if (!mounted || _blocked) return;
    setState(() => _busy = true);
    try {
      final l10n = AppLocalizations.of(context);
      final sure = await showPircConfirmSheet(
        context,
        title: l10n.deviceRevokeTitle(device.name),
        message: l10n.deviceRevokeBody,
        cancelLabel: l10n.cancel,
        confirmLabel: l10n.deviceRevoke,
        danger: true,
      );
      if (!sure || !mounted) return;
      _clearFailure();
      await DevicesApi(ref.read(apiProvider)!).revoke(device.id);
      if (!mounted) return;
      ref.invalidate(devicesProvider);
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) return;
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final unknown = error is TransportException;
      _fail(
        unknown ? l10n.deviceRevokeUnknown : l10n.deviceRevokeFailed,
        unknown: unknown,
        retry: unknown ? null : () => _revoke(device),
      );
      ref.invalidate(devicesProvider);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pair() async {
    if (!mounted || _blocked) return;
    setState(() => _busy = true);
    try {
      final l10n = AppLocalizations.of(context);
      final name = await showDialog<String>(
        context: context,
        builder: (context) => _NameDialog(title: l10n.devicePair),
      );
      if (name == null || name.isEmpty || !mounted) return;
      _clearFailure();
      final (device, token) = await DevicesApi(
        ref.read(apiProvider)!,
      ).pair(name);
      if (!mounted) return;
      // The Gateway's origin: the app's own on Web (the page's address can
      // carry a path, a query or a fragment), the paired one on a native app.
      final gateway = ref.read(connectionProvider).connection!.gateway;
      final link = Uri(
        scheme: 'pirc',
        host: 'pair',
        queryParameters: {'url': gateway.origin, 'token': token},
      ).toString();
      ref.invalidate(devicesProvider);
      if (!mounted) return;
      final expiresAt = device.expiresAt;
      final expires = expiresAt > 0
          ? l10n.deviceExpires(
              clockTime(context, expiresAt, now: ref.read(clockProvider)()),
            )
          : null;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: Text(l10n.devicePaired(device.name)),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.devicePairOnce),
                const SizedBox(height: 12),
                ColoredBox(
                  color: Colors.white,
                  child: QrImageView(
                    data: link,
                    size: 220,
                    semanticsLabel: l10n.pairLinkQr,
                  ),
                ),
                const SizedBox(height: 12),
                // Flutter Web gives a screen reader nothing of a selectable
                // text until it is pressed, so the link is named here.
                Semantics(
                  container: true,
                  label: link,
                  excludeSemantics: true,
                  child: SelectableText(link, key: const Key('pair-link')),
                ),
                if (expires != null) Text(expires),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Clipboard.setData(ClipboardData(text: link)),
              child: Text(l10n.copy),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.done),
            ),
          ],
        ),
      );
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) return;
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final unknown = error is TransportException;
      _fail(
        unknown ? l10n.devicePairUnknown : l10n.devicePairFailed,
        unknown: unknown,
        retry: unknown ? null : _pair,
      );
      ref.invalidate(devicesProvider);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title});
  final String title;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const Key('device-name'),
        controller: _name,
        autofocus: true,
        maxLength: 100,
        decoration: InputDecoration(labelText: l10n.deviceName),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _name.text.trim()),
          child: Text(l10n.devicePairAction),
        ),
      ],
    );
  }
}

/// The capabilities that exist only as part of a bound grant: a request for
/// one without its binding cannot be shown, so it is not offered for approval.
const _boundCapabilities = {'updates:apply', 'exports:create'};

/// The Web build's approval screen (`/?nativeManagement=<id>`): the device,
/// each capability in its own words, the pairing lifetime for
/// `devices:pair`, for a bound grant the object it is for (its kind, the
/// summary the Gateway wrote and a short fingerprint, all as plain text), and
/// Approve or Deny. The Gateway accepts these two calls only from a browser
/// identity.
class ManagementApprovalScreen extends ConsumerStatefulWidget {
  const ManagementApprovalScreen({super.key, required this.requestId});
  final String requestId;

  @override
  ConsumerState<ManagementApprovalScreen> createState() =>
      _ManagementApprovalScreenState();
}

final _approvalRequestProvider = FutureProvider.autoDispose
    .family<ManagementRequest, String>(
      (ref, id) => ManagementApi(requireApi(ref)).view(id),
    );

class _ManagementApprovalScreenState
    extends ConsumerState<ManagementApprovalScreen> {
  ManagementRequest? _decided;
  ShownError? _error;
  bool _busy = false;

  Future<void> _decide(bool approve) async {
    setState(() => _busy = true);
    try {
      final api = ManagementApi(ref.read(apiProvider)!);
      final result = approve
          ? await api.approve(widget.requestId)
          : await api.deny(widget.requestId);
      setState(() => _decided = result);
    } on PircException catch (error) {
      setState(() => _error = ShownError.of(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final request = ref.watch(_approvalRequestProvider(widget.requestId));
    String capability(String c) => switch (c) {
      'providers' => l10n.capabilityProviders,
      'devices:read' => l10n.capabilityDevicesRead,
      'devices:revoke' => l10n.capabilityDevicesRevoke,
      'devices:pair' => l10n.capabilityDevicesPair,
      'updates:apply' => l10n.capabilityUpdatesApply,
      'exports:create' => l10n.capabilityExportsCreate,
      _ => c,
    };
    String? bindingKind(ManagementBinding b) => switch (b.kind) {
      'update_plan' => l10n.approvalBoundUpdatePlan,
      'export_selection' => l10n.approvalBoundExportSelection,
      _ => null,
    };
    final Widget body = switch (request) {
      AsyncValue(:final value?) => Builder(
        builder: (context) {
          final binding = value.binding;
          // A bound capability without a readable binding, or a binding of a
          // kind this version does not know, is never approved blind.
          final unreadable =
              (binding == null &&
                  value.capabilities.any(_boundCapabilities.contains)) ||
              (binding != null && bindingKind(binding) == null);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.approvalTitle(value.deviceName),
                style: text.titleLarge,
              ),
              const SizedBox(height: 12),
              for (final c in value.capabilities)
                ListTile(
                  leading: const Icon(LucideIcons.keyRound),
                  title: Text(capability(c)),
                  subtitle: c == 'devices:pair' && value.pairingMaxDays != null
                      ? Text(
                          l10n.approvalPairingLifetime(
                            value.pairingIdleDays ?? 0,
                            value.pairingMaxDays!,
                          ),
                        )
                      : null,
                ),
              if (binding != null && !unreadable) ...[
                const SizedBox(height: 12),
                Text(bindingKind(binding)!, style: text.titleSmall),
                const SizedBox(height: 4),
                // Plain text only: no Markdown, no links, hidden and direction
                // characters as escapes. The words come from the Gateway.
                Text(
                  plainText(binding.summary),
                  key: const Key('approval-binding-summary'),
                  style: text.bodyMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  l10n.approvalBoundDigest(
                    plainText(
                      binding.digest.length > 16
                          ? binding.digest.substring(0, 16)
                          : binding.digest,
                    ),
                  ),
                  key: const Key('approval-binding-digest'),
                  style: text.bodySmall,
                ),
              ],
              const SizedBox(height: 12),
              Text(l10n.approvalGrantLifetime, style: text.bodySmall),
              if (binding != null && !unreadable)
                Text(l10n.approvalBoundOnce, style: text.bodySmall),
              const SizedBox(height: 16),
              if (unreadable)
                Text(
                  l10n.approvalBoundUnreadable,
                  key: const Key('approval-binding-unreadable'),
                  style: text.titleMedium,
                )
              else if (_decided != null)
                Text(
                  _decided!.status == 'approved'
                      ? l10n.approvalApproved
                      : l10n.approvalDenied,
                  style: text.titleMedium,
                )
              else if (value.status != 'pending')
                Text(l10n.approvalNotPending, style: text.titleMedium)
              else
                Row(
                  children: [
                    OutlinedButton(
                      onPressed: _busy ? null : () => _decide(false),
                      child: Text(l10n.approvalDeny),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      onPressed: _busy ? null : () => _decide(true),
                      child: Text(l10n.approvalApprove),
                    ),
                  ],
                ),
              if (_error != null) ...[
                Text(_error!.text, style: text.bodySmall),
                ...requestIdLines(_error!.requestId),
              ],
            ],
          );
        },
      ),
      AsyncValue(:final error?) when error is! NotConnected => Text(
        l10n.approvalMissing,
      ),
      _ => const Center(child: PircProgress(size: PircProgressSize.block)),
    };
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(PircSpacing.stackXl),
              child: body,
            ),
          ),
        ),
      ),
    );
  }
}
