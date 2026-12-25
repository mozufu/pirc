import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../claude_code.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import '../platform/links.dart';
import '../platform/web_page.dart';

/// Anthropic's terms for running Claude Code in a product.
final claudeCodeTermsAddress = Uri.parse(
  'https://www.anthropic.com/legal/commercial-terms',
);

/// "Run Claude Code" and each node's state, at the end of the model providers
/// page and apart from the providers. Nothing is shown for a Gateway without
/// the feature.
class ClaudeCodeSection extends ConsumerStatefulWidget {
  const ClaudeCodeSection({super.key});

  @override
  ConsumerState<ClaudeCodeSection> createState() => _ClaudeCodeSectionState();
}

class _ClaudeCodeSectionState extends ConsumerState<ClaudeCodeSection> {
  /// The position being saved.
  bool? _saving;
  ShownError? _failure;
  bool _failureUnknown = false;

  /// The terms' address, when no browser could open it.
  bool _showAddress = false;

  Future<void> _save(bool enabled) async {
    final api = ref.read(apiProvider);
    if (api == null || _saving != null) return;
    setState(() {
      _saving = enabled;
      _failure = null;
    });
    try {
      await ClaudeCodeApi(api).setEnabled(enabled);
    } on PircException catch (error) {
      if (!mounted) return;
      if (!ref.read(connectionProvider.notifier).report(error) && mounted) {
        final l10n = AppLocalizations.of(context);
        setState(() {
          _failureUnknown = error is TransportException;
          _failure = ShownError.of(
            error,
            _failureUnknown
                ? l10n.claudeCodeSaveUnknown
                : l10n.claudeCodeSaveFailed,
          );
        });
      }
    }
    if (!mounted) return;
    // What the Gateway has now, whatever happened to the request.
    ref.invalidate(claudeCodeEnabledProvider);
    try {
      await ref.read(claudeCodeEnabledProvider.future);
    } catch (_) {
      // The group says that it could not be read.
    }
    if (mounted) setState(() => _saving = null);
  }

  Future<void> _openTerms() async {
    final page = ref.read(webPageProvider);
    if (ref.read(isWebProvider) && page != null) {
      page.open(claudeCodeTermsAddress);
      return;
    }
    final links = ref.read(appLinksProvider);
    if (links != null) {
      try {
        await links.openBrowser(claudeCodeTermsAddress);
        return;
      } on Exception {
        // No browser: show the address with a copy action.
      }
    }
    if (mounted) setState(() => _showAddress = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(claudeCodeSupportedProvider)) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final saved = ref.watch(claudeCodeEnabledProvider);
    final online =
        ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    final failed = saved.hasError && !saved.isLoading;
    final value = _saving ?? saved.value;
    return Column(
      key: const ValueKey('claude-code-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const GroupLabel(claudeCodeName),
        GroupedList(
          children: [
            GroupedSwitchRow(
              key: const ValueKey('claude-code-switch'),
              title: l10n.claudeCodeRun,
              subtitle: l10n.claudeCodeRunNote,
              wrapSubtitle: true,
              value: value ?? false,
              onChanged: online && _saving == null && !failed && value != null
                  ? _save
                  : null,
            ),
            GroupedRow(
              key: const ValueKey('claude-code-terms'),
              title: l10n.claudeCodeTerms,
              trailing: Icon(
                LucideIcons.externalLink,
                size: PircSize.iconRow,
                color: colors['text.muted'],
              ),
              onTap: _openTerms,
            ),
          ],
        ),
        if (_showAddress)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('claude-code-terms-address'),
              tone: PircInlineNoticeTone.info,
              text: '${l10n.updatesOpenAddress}\n$claudeCodeTermsAddress',
              actionLabel: l10n.copy,
              onAction: () => Clipboard.setData(
                ClipboardData(text: '$claudeCodeTermsAddress'),
              ).ignore(),
            ),
          ),
        if (failed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('claude-code-load-failed'),
              text: l10n.claudeCodeSwitchLoadFailed,
              actionLabel: l10n.retry,
              onAction: online
                  ? () => ref.invalidate(claudeCodeEnabledProvider)
                  : null,
            ),
          ),
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('claude-code-save-error'),
              tone: _failureUnknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.text,
              reference: requestReference(context, _failure!.requestId),
            ),
          ),
        // A node is asked only once the owner has switched it on: the
        // question runs the program there.
        if (saved.value == true) const _Nodes(),
      ],
    );
  }
}

/// One row per work node with its state and "Check again".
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
        else
          GroupedList(
            children: [
              for (final node in nodes)
                _NodeRow(
                  key: ValueKey('claude-code-node-${node.id}'),
                  node: node,
                ),
            ],
          ),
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
        ? ref.watch(claudeCodeNodeProvider(node.id))
        : null;
    final line = switch (status) {
      null => l10n.claudeCodeNodeOffline,
      AsyncValue(isLoading: true) => l10n.claudeCodeChecking,
      AsyncValue(:final error?) => claudeCodeFailureText(l10n, error),
      AsyncValue(:final value?) => [
        claudeCodeStateText(l10n, value),
        ?value.version,
      ].join(' · '),
      _ => l10n.claudeCodeChecking,
    };
    return GroupedRow(
      title: node.id,
      subtitle: line,
      wrapSubtitle: true,
      trailing: TextButton(
        key: ValueKey('claude-code-check-${node.id}'),
        onPressed: status == null || status.isLoading
            ? null
            : () => ref.invalidate(claudeCodeNodeProvider(node.id)),
        child: Text(l10n.claudeCodeCheckAgain),
      ),
    );
  }
}
