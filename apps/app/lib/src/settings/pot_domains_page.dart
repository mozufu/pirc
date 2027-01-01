import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../chat/pot_form.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import 'settings_widgets.dart';

/// The domains the owner lets the shell commands of pots and their work
/// reach; read again on `pots_changed`. Kept in memory only, and dropped
/// with the last page that shows it (signing out leaves none).
final potCommandDomainsProvider = FutureProvider.autoDispose<CommandDomains>((
  ref,
) {
  watchHint(ref, 'pots_changed');
  return CommandDomainsApi(requireApi(ref)).get();
});

/// The host of a pasted address such as `https://host/path`, or of
/// `host/path`: what the app offers in its place. Null when [text] is not an
/// address, so it goes to the Gateway as typed; empty when it is an address
/// without a host.
String? hostOfAddress(String text) {
  if (!text.contains(RegExp(r'[/\\?#@]'))) return null;
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  return uri?.host ?? '';
}

/// Settings → pots → domains commands may reach: the built-in hosts of pot
/// work (read only, folded), then the owner's own entries. Removing one
/// takes effect at once, adding one when an agent next starts.
class PotDomainsPage extends ConsumerStatefulWidget {
  const PotDomainsPage({super.key});

  @override
  ConsumerState<PotDomainsPage> createState() => _PotDomainsPageState();
}

class _PotDomainsPageState extends ConsumerState<PotDomainsPage> {
  final _field = TextEditingController();
  final _focus = FocusNode();
  bool _saving = false;
  bool _conflict = false;

  /// Why the typed entry, or the last change, was refused.
  ShownError? _error;

  /// The host of a pasted address, offered in its place.
  String? _host;

  @override
  void dispose() {
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _clearRefusal() {
    if (_error == null && _host == null && !_conflict) return;
    setState(() {
      _error = null;
      _host = null;
      _conflict = false;
    });
  }

  void _add(CommandDomains list) {
    final l10n = AppLocalizations.of(context);
    final entry = _field.text.trim();
    if (entry.isEmpty) {
      _focus.requestFocus();
      return;
    }
    final host = hostOfAddress(entry);
    if (host != null) {
      setState(() {
        _error = ShownError(l10n.potDomainsUrl);
        _host = host.isEmpty ? null : host;
        _conflict = false;
      });
      return;
    }
    _save(list, [...list.domains, entry], added: true);
  }

  Future<void> _save(
    CommandDomains list,
    List<String> domains, {
    bool added = false,
  }) async {
    final api = ref.read(apiProvider);
    if (api == null || _saving) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _saving = true;
      _conflict = false;
      _error = null;
      _host = null;
    });
    var conflict = false;
    ShownError? error;
    try {
      await CommandDomainsApi(api).set(domains, revision: list.revision);
      // What was typed stays on a refusal, so that it can be corrected.
      if (added && mounted) _field.clear();
    } on PircException catch (failure) {
      if (failure is ApiError && failure.code == 'revision_conflict') {
        conflict = true;
      } else {
        error = ShownError.of(failure, _refusal(l10n, failure, list.maximum));
      }
    }
    if (!mounted) return;
    // The next change needs the new revision: stay busy until it is read.
    ref.invalidate(potCommandDomainsProvider);
    try {
      await ref.read(potCommandDomainsProvider.future);
    } catch (_) {
      // The page keeps the list it had; the next change conflicts if the
      // Gateway moved on.
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _conflict = conflict;
      _error = error;
    });
  }

  String _refusal(AppLocalizations l10n, PircException failure, int maximum) =>
      switch (failure is ApiError ? failure.code : null) {
        'domain_url' => l10n.potDomainsUrl,
        'domain_port' => l10n.potDomainsPort,
        'domain_address' => l10n.potDomainsAddress,
        'domain_local' => l10n.potDomainsLocal,
        'domain_single_label' => l10n.potDomainsSingleLabel,
        'domain_wildcard' => l10n.potDomainsWildcard,
        'domain_invalid' => l10n.potDomainsInvalid,
        'domain_duplicate' => l10n.potDomainsDuplicate,
        'domain_limit' => l10n.potDomainsFull(maximum),
        _ => failure.message,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(potCommandDomainsProvider);
    final online =
        ref.watch(appConnectionStateProvider) != AppConnectionState.offline;
    final list = value.value;

    SettingsPage page(List<Widget> children) => SettingsPage(
      key: const ValueKey('pot-domains'),
      title: l10n.potDomainsTitle,
      subtitle: l10n.potDomainsSubtitle,
      listKey: const ValueKey('pot-domains-scroll'),
      children: children,
    );

    if (list == null) {
      return page([
        if (value.hasError)
          SettingsErrorState(
            message: l10n.listFailed,
            requestId: shownRequestId(value.error),
            retryLabel: l10n.retry,
            onRetry: () => ref.invalidate(potCommandDomainsProvider),
          )
        else
          const SettingsLoading(),
      ]);
    }

    final editable = online && !_saving;
    final full = list.maximum > 0 && list.domains.length >= list.maximum;
    return page([
      if (!online)
        GroupNote(
          l10n.potDomainsOffline,
          key: const ValueKey('pot-domains-offline'),
        ),
      ..._builtIn(l10n, list),
      GroupLabel(l10n.potDomainsAdded),
      GroupedList(
        children: [
          if (list.domains.isEmpty)
            GroupedRow(
              key: const ValueKey('pot-domains-empty'),
              subtitle: l10n.potDomainsEmpty,
            ),
          for (final domain in list.domains)
            GroupedRow(
              key: ValueKey('pot-domain-$domain'),
              title: domain,
              trailing: IconButton(
                key: ValueKey('pot-domain-remove-$domain'),
                tooltip: l10n.potDomainsRemove(domain),
                icon: const Icon(LucideIcons.x, size: 18),
                onPressed: editable
                    ? () => _save(list, [
                        for (final other in list.domains)
                          if (other != domain) other,
                      ])
                    : null,
              ),
            ),
          if (!full) ...[
            FormInputRow(
              field: TextField(
                contextMenuBuilder: pircTextMenu,
                key: const ValueKey('pot-domains-field'),
                controller: _field,
                focusNode: _focus,
                enabled: online,
                readOnly: _saving,
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
                onSubmitted: editable ? (_) => _add(list) : null,
                onChanged: (_) => _clearRefusal(),
                style: formFieldStyle(context, size: PircType.input.size),
                decoration: plainField(context, l10n.potDomainsHint),
              ),
            ),
            if (_host case final host?) _useHost(l10n, host),
            FormAddRow(
              key: const ValueKey('pot-domains-add'),
              label: _saving ? l10n.potDomainsSaving : l10n.potDomainsAdd,
              onTap: editable ? () => _add(list) : null,
            ),
          ],
        ],
      ),
      if (_error != null)
        Semantics(
          liveRegion: true,
          child: GroupNote(
            _error!.text,
            reference: requestReference(context, _error!.requestId),
            error: true,
            key: const ValueKey('pot-domains-error'),
          ),
        ),
      if (_conflict)
        Semantics(
          liveRegion: true,
          child: GroupNote(
            l10n.potDomainsConflict,
            key: const ValueKey('pot-domains-conflict'),
          ),
        ),
      if (full)
        GroupNote(
          l10n.potDomainsFull(list.maximum),
          key: const ValueKey('pot-domains-full'),
        ),
      for (final node in list.nodes)
        GroupNote(
          switch (node.state) {
            CommandDomainNodeState.offline => l10n.potDomainsNodeOffline(
              node.id,
            ),
            CommandDomainNodeState.outdated => l10n.potDomainsNodeOutdated(
              node.id,
            ),
            CommandDomainNodeState.unconfirmed =>
              l10n.potDomainsNodeUnconfirmed(node.id),
          },
          // Being offline is normal; the other two need a look.
          error: node.state != CommandDomainNodeState.offline,
          key: ValueKey('pot-domains-node-${node.id}'),
        ),
      GroupNote(l10n.potDomainsFormNote),
      GroupNote(l10n.potDomainsWhenNote),
      GroupNote(l10n.potDomainsSendNote),
      GroupNote(l10n.potDomainsMachineNote),
      GroupNote(l10n.potDomainsReadNote),
    ]);
  }

  /// The host of a pasted address, offered in its place: an action row
  /// like the one that adds.
  Widget _useHost(AppLocalizations l10n, String host) {
    final color = PircColorTokens.of(context)['accent.pressed'];
    return GroupedRow(
      key: const ValueKey('pot-domains-use-host'),
      onTap: () {
        _field.text = host;
        _clearRefusal();
        _focus.requestFocus();
      },
      titleWidget: Text(
        l10n.potDomainsUseHost(host),
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color),
      ),
    );
  }

  /// The built-in hosts, folded: a row that opens the list in place.
  List<Widget> _builtIn(AppLocalizations l10n, CommandDomains list) {
    final text = Theme.of(context).textTheme;
    return [
      GroupLabel(l10n.potDomainsBuiltIn),
      GroupedList(
        children: [
          PircExpansionTile(
            key: const ValueKey('pot-domains-built-in'),
            minTileHeight: 56,
            title: Text(
              l10n.potDomainsBuiltInCount(list.builtIn.length),
              style: text.bodyMedium,
            ),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final host in list.builtIn)
                Padding(
                  key: ValueKey('pot-domains-built-in-$host'),
                  padding: const EdgeInsets.symmetric(
                    vertical: PircSpacing.stackXs,
                  ),
                  child: Text(host, style: text.bodySmall),
                ),
            ],
          ),
        ],
      ),
      GroupNote(l10n.potDomainsBuiltInNote),
    ];
  }
}
