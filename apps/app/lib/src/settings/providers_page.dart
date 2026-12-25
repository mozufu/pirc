import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../chat/pot_form.dart' show providerLabel;
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import '../platform/links.dart';
import '../platform/web_page.dart';
import 'add_provider_dialog.dart';
import 'antigravity_section.dart';
import 'claude_code_section.dart';
import 'compaction_percent_group.dart';
import 'devices_page.dart' show AccessCard;
import 'edit_models_dialog.dart';
import 'management_access.dart';
import 'provider_edit.dart';
import 'replace_key_dialog.dart';
import '../work/composer/model_sheet.dart'
    show goneModelLabel, goneModelNote, modelCatalogProvider;
import 'settings_widgets.dart';
import 'sign_in_dialog.dart';

/// Where a ChatGPT account's usage is shown and managed.
final chatGptUsageAddress = Uri.parse('https://chatgpt.com/settings/usage');

/// The providers snapshot; read only with the `providers` grant.
final providersProvider = FutureProvider.autoDispose<Map<String, Object?>?>((
  ref,
) {
  if (!ref.watch(managementAccessProvider).covers('providers')) {
    return Future.value(null);
  }
  return ProvidersApi(requireApi(ref)).snapshot();
});

/// Model providers and the default model (`/api/providers*`,
/// `/api/provider-auth/*`). A paired app needs the `providers` grant.
class ProvidersPage extends ConsumerStatefulWidget {
  const ProvidersPage({super.key});

  @override
  ConsumerState<ProvidersPage> createState() => _ProvidersPageState();
}

class _ProvidersPageState extends ConsumerState<ProvidersPage> {
  ShownError? _failure;
  bool _failureUnknown = false;
  bool _busy = false;
  bool _checking = false;

  /// The last sign-out was not confirmed by OpenAI.
  bool _revocationUnconfirmed = false;

  /// No browser could be opened for the usage page.
  bool _showUsageAddress = false;

  bool get _blocked => _busy || _checking || _failureUnknown;

  Future<void> _run(Future<Object?> Function(ProvidersApi p) action) async {
    if (!mounted || _blocked) return;
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _busy = true;
      _failure = null;
      _failureUnknown = false;
      _revocationUnconfirmed = false;
    });
    try {
      await action(ProvidersApi(api));
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) return;
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final conflict = error is ApiError && error.status == 409;
      final unknown = error is TransportException;
      setState(() {
        _failureUnknown = unknown;
        _failure = ShownError.of(
          error,
          conflict
              ? l10n.providersChanged
              : unknown
              ? l10n.providersOutcomeUnknown
              : l10n.providersActionFailed,
        );
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        ref.invalidate(providersProvider);
        ref.invalidate(modelCatalogProvider);
      }
    }
  }

  /// Shows a dialog that saves to the Gateway itself, then reads the
  /// providers again.
  Future<void> _open(WidgetBuilder dialog) async {
    final outcome = await showDialog<ProviderDialogOutcome>(
      context: context,
      builder: dialog,
    );
    if (!mounted) return;
    // Read again even after a cancel: a refusal can mean the list is behind.
    ref.invalidate(providersProvider);
    ref.invalidate(modelCatalogProvider);
    if (outcome == null) return;
    final unknown = outcome == ProviderDialogOutcome.unknown;
    setState(() {
      _failureUnknown = unknown;
      _failure = unknown
          ? ShownError(AppLocalizations.of(context).providersOutcomeUnknown)
          : null;
    });
  }

  Future<void> _addProvider(Map<String, Object?> snapshot) => _open(
    (_) => AddProviderDialog(
      taken: {
        for (final p
            in (snapshot['providers'] as List? ?? const []).cast<Map>())
          '${p['id']}',
      },
    ),
  );

  /// Only reads the providers again; never repeats the failed change. The
  /// warning and disabled writes stay until a read succeeds.
  Future<void> _checkProviders() async {
    if (!mounted || _checking || _busy) return;
    setState(() => _checking = true);
    ref.invalidate(providersProvider);
    ref.invalidate(modelCatalogProvider);
    try {
      await ref.read(providersProvider.future);
      if (!mounted) return;
      setState(() {
        _failure = null;
        _failureUnknown = false;
      });
    } catch (_) {
      // Keep the unknown outcome and Check status available for another read.
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _signOut(String providerId) => _run((api) async {
    final next = await api.remove(providerId);
    _revocationUnconfirmed = next['revocationUnconfirmed'] == true;
    return next;
  });

  Future<void> _signIn(Map o) async {
    await showDialog<void>(
      context: context,
      builder: (_) => SignInDialog(
        providerId: '${o['id']}',
        name: '${o['name']}',
        consent: o['requiresPolicyConsent'] == true,
        chatGpt: o['officialSignIn'] == true,
        registered: o['registered'] == true,
      ),
    );
    if (!mounted) return;
    ref.invalidate(providersProvider);
    ref.invalidate(modelCatalogProvider);
  }

  Future<void> _manageUsage() async {
    final page = ref.read(webPageProvider);
    if (ref.read(isWebProvider) && page != null) {
      page.open(chatGptUsageAddress);
      return;
    }
    final links = ref.read(appLinksProvider);
    if (links != null) {
      try {
        await links.openBrowser(chatGptUsageAddress);
        return;
      } on Exception {
        // No browser: show the address with a copy action.
      }
    }
    if (mounted) setState(() => _showUsageAddress = true);
  }

  /// The saved default model when the list the page shows does not have it.
  static ({String provider, String id, ModelGone why})? _goneDefault(
    Map<String, Object?> snapshot,
  ) {
    final current = snapshot['defaultModel'] as Map?;
    final provider = current?['provider'] as String?;
    final id = current?['id'] as String?;
    final why = modelGone(provider, id, [
      for (final p in (snapshot['providers'] as List? ?? const []).cast<Map>())
        for (final m in (p['models'] as List? ?? const []).cast<Map>())
          ModelInfo(
            provider: '${p['id']}',
            id: '${m['id']}',
            name: '${m['name'] ?? m['id']}',
          ),
    ]);
    if (why == null || provider == null || id == null) return null;
    return (provider: provider, id: id, why: why);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final snapshot = ref.watch(providersProvider);
    final children = switch (snapshot) {
      AsyncValue(:final error?) when error is! NotConnected => [
        SettingsErrorState(
          message: l10n.listFailed,
          detail: '$error',
          requestId: shownRequestId(error),
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(providersProvider),
        ),
      ],
      AsyncValue(:final value) when value == null && !snapshot.isLoading => [
        AccessCard(
          capabilities: const ['providers'],
          reason: l10n.accessProvidersReason,
          title: l10n.capabilityProviders,
          icon: LucideIcons.cpu,
        ),
        // Kept apart from the providers, so it needs no management access.
        const CompactionPercentGroup(),
      ],
      AsyncValue(:final value?) => [
        GroupLabel(l10n.providersDefaultModel),
        GroupedList(
          children: [
            _DefaultModel(snapshot: value, run: _run, enabled: !_blocked),
          ],
        ),
        if (_goneDefault(value) case final gone?)
          GroupNote(
            goneModelNote(l10n, gone.why, gone.provider, [gone.id]),
            error: true,
          ),
        const CompactionPercentGroup(),
        GroupLabel(l10n.providersList),
        GroupedList(
          children: [
            for (final p
                in (value['providers'] as List? ?? const []).cast<Map>())
              _providerTile(context, ref, p, l10n, _run),
            GroupedRow(
              leading: const SettingsLeadingIcon(LucideIcons.plus),
              title: l10n.providersAdd,
              onTap: _blocked ? null : () => _addProvider(value),
            ),
          ],
        ),
        GroupLabel(l10n.providersAccounts),
        for (final o
            in (value['oauthProviders'] as List? ?? const []).cast<Map>())
          if (o['legacySignIn'] == true)
            _notice(
              PircInlineNotice(
                key: const ValueKey('chatgpt-old-sign-in'),
                tone: PircInlineNoticeTone.info,
                text: l10n.providersChatGptUpgrade,
                actionLabel: l10n.providersContinueChatGpt,
                actionKey: const ValueKey('chatgpt-old-sign-in-action'),
                onAction: _blocked ? null : () => _signIn(o),
              ),
            ),
        if (_revocationUnconfirmed)
          _notice(
            PircInlineNotice(
              key: const ValueKey('chatgpt-revocation-unconfirmed'),
              tone: PircInlineNoticeTone.warning,
              text: l10n.providersChatGptRevocationUnconfirmed,
            ),
          ),
        GroupedList(
          children: [
            for (final o
                in (value['oauthProviders'] as List? ?? const [])
                    .cast<Map>()) ...[
              _accountTile(o, l10n),
              // The gateway sends the level only for an account that takes it.
              if (o['textVerbosity'] case final String level)
                _ReplyDetail(
                  providerId: '${o['providerId']}',
                  level: level,
                  run: _run,
                  enabled: !_blocked,
                ),
              if (o['officialSignIn'] == true && o['connected'] == true)
                GroupedRow(
                  key: const ValueKey('manage-usage'),
                  leading: const SettingsLeadingIcon(LucideIcons.externalLink),
                  title: l10n.providersManageUsage,
                  subtitle: l10n.providersManageUsageNote,
                  wrapSubtitle: true,
                  onTap: _manageUsage,
                ),
            ],
          ],
        ),
        if (_showUsageAddress)
          _notice(
            PircInlineNotice(
              key: const ValueKey('manage-usage-address'),
              tone: PircInlineNoticeTone.info,
              text: '${l10n.updatesOpenAddress}\n$chatGptUsageAddress',
              actionLabel: l10n.copy,
              onAction: () => Clipboard.setData(
                ClipboardData(text: '$chatGptUsageAddress'),
              ).ignore(),
            ),
          ),
        const ClaudeCodeSection(),
        const AntigravitySection(),
      ],
      AsyncValue(:final error?) => [
        SettingsErrorState(
          message: l10n.listFailed,
          detail: '$error',
          requestId: shownRequestId(error),
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(providersProvider),
        ),
      ],
      _ => [const SettingsLoading()],
    };
    return SettingsPage(
      title: l10n.settingsProviders,
      children: [
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('providers-action-error'),
              tone: _failureUnknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.text,
              reference: requestReference(context, _failure!.requestId),
              actionLabel: _failureUnknown ? l10n.checkStatus : null,
              actionKey: const ValueKey('providers-action-check'),
              onAction: _failureUnknown && !_checking && !_busy
                  ? _checkProviders
                  : null,
            ),
          ),
        ...children,
      ],
    );
  }

  Widget _providerTile(
    BuildContext context,
    WidgetRef ref,
    Map p,
    AppLocalizations l10n,
    Future<void> Function(Future<Object?> Function(ProvidersApi p)) run,
  ) {
    final id = '${p['id']}';
    // The Gateway names accounts; for the rest the name it sends is the ID.
    final sent = '${p['name'] ?? id}';
    final name = sent == id ? providerLabel(id) : sent;
    return GroupedRow(
      key: ValueKey('provider-$id'),
      leading: const SettingsLeadingIcon(LucideIcons.server),
      title: name,
      subtitle: l10n.providersRow(
        '${p['api']}',
        ((p['models'] as List?) ?? const []).length,
      ),
      wrapSubtitle: true,
      trailing: p['readOnly'] == true || p['source'] == 'oauth'
          ? null
          : PircActionMenu<String>(
              key: ValueKey('provider-actions-$id'),
              tooltip: l10n.moreActions,
              semanticLabel: l10n.moreActions,
              barrierLabel: l10n.close,
              enabled: !_blocked,
              // Room for the longest label on one line.
              minMenuWidth: 240,
              items: [
                PircSelectOption(
                  value: 'models',
                  label: l10n.providersEditModels,
                ),
                PircSelectOption(value: 'key', label: l10n.providersReplaceKey),
                PircSelectOption(
                  value: 'remove',
                  label: l10n.providersRemove,
                  danger: true,
                  dividerBefore: true,
                ),
              ],
              onSelected: (action) async {
                if (action == 'remove') {
                  final sure = await _confirmRemove(
                    context,
                    name: name,
                    id: id,
                  );
                  if (!sure || !context.mounted || _latest(id) == null) return;
                  await run((api) => api.remove(id));
                  return;
                }
                // The menu may have been open while the list was read again.
                final latest = _latest(id);
                if (latest == null) return;
                await _open(
                  (_) => action == 'models'
                      ? EditModelsDialog(id: id, name: name, row: latest)
                      : ReplaceKeyDialog(id: id, name: name),
                );
              },
            ),
    );
  }

  /// The provider [id] as it was last read, if it can still be changed.
  Map? _latest(String id) =>
      editableProvider(ref.read(providersProvider).value ?? const {}, id);

  static Widget _notice(Widget notice) =>
      Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: notice);

  Widget _accountTile(Map o, AppLocalizations l10n) {
    final id = '${o['id']}';
    final connected = o['connected'] == true;
    final chatGpt = o['officialSignIn'] == true;
    final name = '${o['name']}';
    final subtitle = switch ((chatGpt, connected)) {
      (true, true) when o['legacySignIn'] != true =>
        l10n.providersChatGptConnected,
      (_, true) => l10n.providersConnected,
      (true, false) when o['signInEnded'] == true => l10n.providersChatGptEnded,
      (true, false) => l10n.providersChatGptPlanNote,
      _ => l10n.providersNotConnected,
    };
    final action = connected
        ? TextButton(
            onPressed: _blocked ? null : () => _signOut('${o['providerId']}'),
            child: Text(l10n.providersSignOut),
          )
        : TextButton(
            onPressed: _blocked ? null : () => _signIn(o),
            child: Text(
              chatGpt ? l10n.providersContinueChatGpt : l10n.providersSignIn,
            ),
          );
    const leading = SettingsLeadingIcon(LucideIcons.keyRound);
    final row = SettingsControlRow(
      key: ValueKey('account-$id'),
      leading: leading,
      title: name,
      subtitle: subtitle,
      wrapSubtitle: true,
      control: action,
    );
    if (!chatGpt || connected) return row;
    // The longer action has its own line on a narrow card.
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 480
          ? row
          : Column(
              key: ValueKey('account-$id'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GroupedRow(
                  leading: leading,
                  title: name,
                  subtitle: subtitle,
                  wrapSubtitle: true,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    PircSpacing.gutterPhone,
                    0,
                    PircSpacing.gutterPhone,
                    PircSpacing.stackMd,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: action,
                  ),
                ),
              ],
            ),
    );
  }

  static Future<bool> _confirmRemove(
    BuildContext context, {
    required String name,
    required String id,
  }) {
    final l10n = AppLocalizations.of(context);
    return showPircConfirmSheet(
      context,
      key: const ValueKey('provider-remove-confirm'),
      title: l10n.providersRemoveTitle(name, id),
      message: l10n.providersRemoveBody,
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.providersRemove,
      confirmKey: const ValueKey('provider-remove-confirm-yes'),
      danger: true,
    );
  }
}

class _DefaultModel extends StatelessWidget {
  const _DefaultModel({
    required this.snapshot,
    required this.run,
    required this.enabled,
  });
  final Map<String, Object?> snapshot;
  final Future<void> Function(Future<Object?> Function(ProvidersApi p)) run;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final current = snapshot['defaultModel'] as Map?;
    final options = [
      for (final p in (snapshot['providers'] as List? ?? const []).cast<Map>())
        for (final m in (p['models'] as List? ?? const []).cast<Map>())
          ('${p['id']}', '${m['id']}', '${m['name'] ?? m['id']}'),
    ];
    final selected = current == null
        ? null
        : '${current['provider']}/${current['id']}';
    final gone = _ProvidersPageState._goneDefault(snapshot);
    final select = PircSelectField<String?>(
      key: const Key('default-model'),
      variant: PircSelectFieldVariant.settings,
      enabled: enabled,
      value: options.any((o) => '${o.$1}/${o.$2}' == selected)
          ? selected
          : null,
      hint: gone == null
          ? l10n.modelDefault
          : goneModelLabel(l10n, gone.why, gone.id),
      semanticLabel: l10n.providersDefaultModel,
      closeLabel: l10n.close,
      barrierLabel: l10n.close,
      title: l10n.providersDefaultModel,
      options: [
        for (final (provider, id, name) in options)
          PircSelectOption<String?>(
            value: '$provider/$id',
            label: name,
            subtitle: providerLabel(provider),
          ),
      ],
      onChanged: (value) {
        if (value == null) return;
        final slash = value.indexOf('/');
        run(
          (api) => api.setDefault(
            value.substring(0, slash),
            value.substring(slash + 1),
          ),
        );
      },
    );
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return SettingsControlRow(
      key: const ValueKey('default-model-row'),
      title: l10n.providersDefaultModel,
      control: select,
      controlFraction: scale >= 1.3 ? 0.42 : 0.48,
    );
  }
}

/// The reply detail of one account, below its row.
class _ReplyDetail extends StatelessWidget {
  const _ReplyDetail({
    required this.providerId,
    required this.level,
    required this.run,
    required this.enabled,
  });
  final String providerId;
  final String level;
  final Future<void> Function(Future<Object?> Function(ProvidersApi p)) run;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final options = [
      PircSelectOption(value: 'low', label: l10n.providersReplyDetailLow),
      PircSelectOption(value: 'medium', label: l10n.providersReplyDetailMedium),
      PircSelectOption(value: 'high', label: l10n.providersReplyDetailHigh),
    ];
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return SettingsControlRow(
      key: ValueKey('reply-detail-$providerId'),
      leading: const SettingsLeadingIcon(LucideIcons.messageSquareText),
      title: l10n.providersReplyDetail,
      subtitle: l10n.providersReplyDetailNote,
      wrapSubtitle: true,
      controlFraction: scale >= 1.3 ? 0.42 : 0.48,
      control: PircSelectField<String>(
        key: ValueKey('reply-detail-select-$providerId'),
        variant: PircSelectFieldVariant.settings,
        enabled: enabled,
        value: options.any((o) => o.value == level) ? level : null,
        semanticLabel: l10n.providersReplyDetail,
        title: l10n.providersReplyDetail,
        closeLabel: l10n.close,
        barrierLabel: l10n.close,
        options: options,
        onChanged: (next) {
          if (next == level) return;
          run((api) => api.setReplyDetail(providerId, next));
        },
      ),
    );
  }
}
