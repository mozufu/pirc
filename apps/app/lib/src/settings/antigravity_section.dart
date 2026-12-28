import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../antigravity.dart';
import '../claude_code.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import '../platform/links.dart';
import '../platform/web_page.dart';

/// Google's additional terms for Antigravity.
final antigravityTermsAddress = Uri.parse('https://antigravity.google/terms');

/// "Run Antigravity" and each node's state, beside Claude Code's at the end of
/// the model providers page. It is switched on only after the user accepts a
/// notice about their account. Nothing is shown for a Gateway without the
/// feature.
class AntigravitySection extends ConsumerStatefulWidget {
  const AntigravitySection({super.key});

  @override
  ConsumerState<AntigravitySection> createState() => _AntigravitySectionState();
}

class _AntigravitySectionState extends ConsumerState<AntigravitySection> {
  /// The position being saved.
  bool? _saving;
  ShownError? _failure;
  bool _failureUnknown = false;

  /// The terms' address, when no browser could open it.
  bool _showAddress = false;

  Future<void> _change(bool enabled) async {
    if (enabled) {
      final accepted = await showPircSheet<bool>(
        context,
        title: AppLocalizations.of(context).antigravityRiskTitle,
        useRootNavigator: true,
        builder: (context) => const _Notice(),
      );
      if (accepted != true || !mounted) return;
    }
    await _save(enabled);
  }

  Future<void> _save(bool enabled) async {
    final api = ref.read(apiProvider);
    if (api == null || _saving != null) return;
    setState(() {
      _saving = enabled;
      _failure = null;
    });
    try {
      await AntigravityApi(api).setEnabled(enabled);
    } on PircException catch (error) {
      if (!mounted) return;
      if (!ref.read(connectionProvider.notifier).report(error) && mounted) {
        final l10n = AppLocalizations.of(context);
        setState(() {
          _failureUnknown = error is TransportException;
          _failure = switchSaveFailure(l10n, error);
        });
      }
    }
    if (!mounted) return;
    // What the Gateway has now, whatever happened to the request.
    ref.invalidate(antigravitySwitchProvider);
    try {
      await ref.read(antigravitySwitchProvider.future);
    } catch (_) {
      // The group says that it could not be read.
    }
    if (mounted) setState(() => _saving = null);
  }

  Future<void> _openTerms() async {
    final page = ref.read(webPageProvider);
    if (ref.read(isWebProvider) && page != null) {
      page.open(antigravityTermsAddress);
      return;
    }
    final links = ref.read(appLinksProvider);
    if (links != null) {
      try {
        await links.openBrowser(antigravityTermsAddress);
        return;
      } on Exception {
        // No browser: show the address with a copy action.
      }
    }
    if (mounted) setState(() => _showAddress = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(antigravitySupportedProvider)) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final saved = ref.watch(antigravitySwitchProvider);
    final online =
        ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    final failed = saved.hasError && !saved.isLoading;
    final current = saved.value;
    final value = _saving ?? current?.enabled;
    // The Gateway asks for a notice this app does not have.
    final otherNotice =
        current != null &&
        !current.enabled &&
        current.noticeVersion != antigravityNoticeVersion;
    return Column(
      key: const ValueKey('antigravity-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const GroupLabel(antigravityName),
        GroupedList(
          children: [
            GroupedSwitchRow(
              key: const ValueKey('antigravity-switch'),
              title: l10n.antigravityRun,
              subtitle: l10n.antigravityRunNote,
              wrapSubtitle: true,
              value: value ?? false,
              onChanged:
                  online &&
                      _saving == null &&
                      !failed &&
                      value != null &&
                      !otherNotice
                  ? _change
                  : null,
            ),
            GroupedRow(
              key: const ValueKey('antigravity-terms'),
              title: l10n.antigravityTerms,
              trailing: Icon(
                LucideIcons.externalLink,
                size: PircSize.iconRow,
                color: colors['text.muted'],
              ),
              onTap: _openTerms,
            ),
          ],
        ),
        if (otherNotice) GroupNote(l10n.antigravityUpdateApp),
        if (_showAddress)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('antigravity-terms-address'),
              tone: PircInlineNoticeTone.info,
              text: '${l10n.updatesOpenAddress}\n$antigravityTermsAddress',
              actionLabel: l10n.copy,
              onAction: () => Clipboard.setData(
                ClipboardData(text: '$antigravityTermsAddress'),
              ).ignore(),
            ),
          ),
        if (failed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('antigravity-load-failed'),
              text: l10n.claudeCodeSwitchLoadFailed,
              actionLabel: l10n.retry,
              onAction: online
                  ? () => ref.invalidate(antigravitySwitchProvider)
                  : null,
            ),
          ),
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('antigravity-save-error'),
              tone: _failureUnknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.text,
              reference: requestReference(context, _failure!.requestId),
            ),
          ),
        // A node is asked only once the owner has switched it on: the
        // question runs the program there.
        if (current?.enabled == true) const _Nodes(),
      ],
    );
  }
}

/// The notice about the user's account. "Turn on" works once its box is
/// ticked.
class _Notice extends StatefulWidget {
  const _Notice();

  @override
  State<_Notice> createState() => _NoticeState();
}

class _NoticeState extends State<_Notice> {
  bool _accepted = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PircConfirmSheet(
      key: const ValueKey('antigravity-risk'),
      message: l10n.antigravityRisk,
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.antigravityTurnOn,
      confirmKey: const ValueKey('antigravity-turn-on'),
      onCancel: () => Navigator.of(context).pop(false),
      onConfirm: _accepted ? () => Navigator.of(context).pop(true) : null,
      child: MergeSemantics(
        child: InkWell(
          key: const ValueKey('antigravity-accept'),
          onTap: () => setState(() => _accepted = !_accepted),
          borderRadius: BorderRadius.circular(PircRadius.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Checkbox(
                  value: _accepted,
                  onChanged: (value) =>
                      setState(() => _accepted = value ?? false),
                ),
                Expanded(child: Text(l10n.antigravityAccept)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One row per work node with its state and "Check again", then how to sign in
/// on the nodes that are not ready.
class _Nodes extends ConsumerWidget {
  const _Nodes();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final listing = ref.watch(nodesProvider).value;
    if (listing == null) return const SizedBox.shrink();
    final nodes = [
      for (final node in listing)
        if (node.role != 'chat') node,
    ]..sort((a, b) => a.id.compareTo(b.id));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.hosts),
        if (nodes.isEmpty)
          GroupNote(l10n.noHosts)
        else ...[
          GroupedList(
            children: [
              for (final node in nodes)
                _NodeRow(
                  key: ValueKey('antigravity-node-${node.id}'),
                  node: node,
                ),
            ],
          ),
          for (final node in nodes)
            if (node.online)
              _SignIn(
                key: ValueKey('antigravity-sign-in-${node.id}'),
                nodeId: node.id,
              ),
        ],
      ],
    );
  }
}

class _NodeRow extends ConsumerWidget {
  const _NodeRow({super.key, required this.node});

  final NodeInfo node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // An offline node is not asked: it could only answer that it is offline.
    final status = node.online
        ? ref.watch(antigravityNodeProvider(node.id))
        : null;
    final line = switch (status) {
      null => l10n.claudeCodeNodeOffline,
      AsyncValue(isLoading: true) => l10n.claudeCodeChecking,
      AsyncValue(:final error?) => claudeCodeFailureText(l10n, error),
      AsyncValue(:final value?) => [
        antigravityStateText(l10n, value),
        ?value.version,
      ].join(' · '),
      _ => l10n.claudeCodeChecking,
    };
    return GroupedRow(
      title: node.id,
      subtitle: line,
      wrapSubtitle: true,
      trailing: TextButton(
        key: ValueKey('antigravity-check-${node.id}'),
        onPressed: status == null || status.isLoading
            ? null
            : () => ref.invalidate(antigravityNodeProvider(node.id)),
        child: Text(l10n.claudeCodeCheckAgain),
      ),
    );
  }
}

/// The node's sign-in command, to copy, while it is not ready for want of one.
class _SignIn extends ConsumerWidget {
  const _SignIn({super.key, required this.nodeId});

  final String nodeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final status = ref.watch(antigravityNodeProvider(nodeId));
    final value = status.value;
    final command = value?.signInCommand;
    if (status.isLoading || command == null || value!.ready) {
      return const SizedBox.shrink();
    }
    final account = value.account;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: PircInlineNotice(
        tone: PircInlineNoticeTone.info,
        text:
            '${account == null ? l10n.antigravitySignInOn(nodeId) : l10n.antigravitySignInAs(nodeId, account)}\n$command',
        actionLabel: l10n.copy,
        onAction: () =>
            Clipboard.setData(ClipboardData(text: command)).ignore(),
      ),
    );
  }
}
