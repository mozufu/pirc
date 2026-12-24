import 'dart:async';
import 'dart:math' as math;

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
import 'claude_code_section.dart';
import 'devices_page.dart' show AccessCard;
import 'management_access.dart';
import '../work/composer/model_sheet.dart'
    show goneModelLabel, goneModelNote, modelCatalogProvider;
import 'settings_widgets.dart';

/// The providers snapshot; read only with the `providers` grant.
final providersProvider = FutureProvider.autoDispose<Map<String, Object?>?>((
  ref,
) {
  if (!ref.watch(managementAccessProvider).covers('providers')) {
    return Future.value(null);
  }
  return ProvidersApi(requireApi(ref)).snapshot();
});

/// The model fields of the providers list that an edit accepts.
const _editableModelFields = [
  'id',
  'name',
  'contextWindow',
  'maxTokens',
  'reasoning',
  'input',
];

/// [m], a model as discovery or the providers list gives it, with the fields an
/// edit accepts.
Map<String, Object?> _editableModel(Map m) => {
  for (final field in _editableModelFields) field: ?m[field],
};

/// What the Gateway gives a model that states no limits.
const _defaultContextWindow = 200000;
const _defaultMaxTokens = 32000;

/// The largest output limit a provider accepts.
const _largestMaxTokens = 10000000;

/// A discovered model as a new provider saves it. A session sets the output
/// limit aside from the context window, and some models list one as large as
/// the window, which would leave no room for the request.
Map<String, Object?> _newModel(Map m) {
  final model = _editableModel(m);
  final window =
      (model['contextWindow'] as num?)?.toInt() ?? _defaultContextWindow;
  final output = (model['maxTokens'] as num?)?.toInt() ?? _defaultMaxTokens;
  if (output > window ~/ 2 || output > _largestMaxTokens) {
    model['maxTokens'] = math.max(1, math.min(_defaultMaxTokens, window ~/ 4));
  }
  return model;
}

/// The edit that replaces the key of [p], a row of the providers list. An
/// edit states the whole provider, so the rest goes back as listed; the list's
/// other fields, which the Gateway derives, are refused.
Map<String, Object?> _replaceKeyEdit(Map p, String key) => {
  'api': p['api'],
  'baseUrl': p['baseUrl'],
  'preset': ?p['preset'],
  // The list says false for a provider saved without it.
  if (p['opencodeGo'] == true) 'opencodeGo': true,
  'models': [
    for (final m in (p['models'] as List).cast<Map>()) _editableModel(m),
  ],
  'apiKey': key,
};

/// Model providers and the default model (`/api/providers*`,
/// `/api/provider-auth/*`). A paired app needs the `providers` grant.
class ProvidersPage extends ConsumerStatefulWidget {
  const ProvidersPage({super.key});

  @override
  ConsumerState<ProvidersPage> createState() => _ProvidersPageState();
}

class _ProvidersPageState extends ConsumerState<ProvidersPage> {
  String? _failure;
  bool _failureUnknown = false;
  bool _busy = false;
  bool _checking = false;

  bool get _blocked => _busy || _checking || _failureUnknown;

  Future<void> _run(Future<Object?> Function(ProvidersApi p) action) async {
    if (!mounted || _blocked) return;
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _busy = true;
      _failure = null;
      _failureUnknown = false;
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
        _failure = conflict
            ? l10n.providersChanged
            : unknown
            ? l10n.providersOutcomeUnknown
            : l10n.providersActionFailed;
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        ref.invalidate(providersProvider);
        ref.invalidate(modelCatalogProvider);
      }
    }
  }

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
        GroupLabel(l10n.providersList),
        GroupedList(
          children: [
            for (final p
                in (value['providers'] as List? ?? const []).cast<Map>())
              _providerTile(context, ref, p, l10n, _run),
            GroupedRow(
              leading: const SettingsLeadingIcon(LucideIcons.plus),
              title: l10n.providersAdd,
              onTap: _blocked
                  ? null
                  : () async {
                      final body = await showDialog<Map<String, Object?>>(
                        context: context,
                        builder: (_) => const _AddProvider(),
                      );
                      if (body != null) await _run((api) => api.add(body));
                    },
            ),
          ],
        ),
        GroupLabel(l10n.providersAccounts),
        GroupedList(
          children: [
            for (final o
                in (value['oauthProviders'] as List? ?? const [])
                    .cast<Map>()) ...[
              _accountTile(context, ref, o, l10n, _run),
              // The gateway sends the level only for an account that takes it.
              if (o['textVerbosity'] case final String level)
                _ReplyDetail(
                  providerId: '${o['providerId']}',
                  level: level,
                  run: _run,
                  enabled: !_blocked,
                ),
            ],
          ],
        ),
        const ClaudeCodeSection(),
      ],
      AsyncValue(:final error?) => [
        SettingsErrorState(
          message: l10n.listFailed,
          detail: '$error',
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
              text: _failure!,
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
              items: [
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
                  if (!sure || !context.mounted) return;
                  Map? latest;
                  final providers =
                      (ref.read(providersProvider).value?['providers'] as List?)
                          ?.cast<Map>() ??
                      const <Map>[];
                  for (final row in providers) {
                    if ('${row['id']}' == id) {
                      latest = row;
                      break;
                    }
                  }
                  if (latest == null ||
                      latest['readOnly'] == true ||
                      latest['source'] == 'oauth') {
                    return;
                  }
                  await run((api) => api.remove(id));
                } else {
                  final key = await _askKey(context);
                  if (key != null) {
                    await run((api) => api.edit(id, _replaceKeyEdit(p, key)));
                  }
                }
              },
            ),
    );
  }

  Widget _accountTile(
    BuildContext context,
    WidgetRef ref,
    Map o,
    AppLocalizations l10n,
    Future<void> Function(Future<Object?> Function(ProvidersApi p)) run,
  ) {
    final id = '${o['id']}';
    final connected = o['connected'] == true;
    final name = '${o['name']}';
    final subtitle = connected
        ? l10n.providersConnected
        : l10n.providersNotConnected;
    final action = connected
        ? TextButton(
            onPressed: _blocked
                ? null
                : () => run((api) => api.remove('${o['providerId']}')),
            child: Text(l10n.providersSignOut),
          )
        : TextButton(
            onPressed: _blocked
                ? null
                : () async {
                    await showDialog<void>(
                      context: context,
                      builder: (_) => _SignIn(
                        providerId: id,
                        name: '${o['name']}',
                        consent: o['requiresPolicyConsent'] == true,
                      ),
                    );
                    if (!mounted) return;
                    ref.invalidate(providersProvider);
                    ref.invalidate(modelCatalogProvider);
                  },
            child: Text(l10n.providersSignIn),
          );
    return SettingsControlRow(
      key: ValueKey('account-$id'),
      leading: const SettingsLeadingIcon(LucideIcons.keyRound),
      title: name,
      subtitle: subtitle,
      wrapSubtitle: true,
      control: action,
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

  static Future<T?> _providerActionDialog<T>(
    BuildContext context,
    WidgetBuilder builder,
  ) => showDialog<T>(context: context, builder: builder);

  static Future<String?> _askKey(BuildContext context) =>
      _providerActionDialog<String>(context, (_) => const _KeyDialog());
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

class _KeyDialog extends StatefulWidget {
  const _KeyDialog();

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _key = TextEditingController();

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.providersReplaceKey),
      content: TextField(
        controller: _key,
        obscureText: true,
        decoration: InputDecoration(labelText: l10n.providersApiKey),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _key.text),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

/// Adds a provider from a preset: its API key, then the models it lists.
class _AddProvider extends ConsumerStatefulWidget {
  const _AddProvider();

  @override
  ConsumerState<_AddProvider> createState() => _AddProviderState();
}

class _AddProviderState extends ConsumerState<_AddProvider> {
  List<Map<String, Object?>>? _presets;
  Map<String, Object?>? _preset;
  final _key = TextEditingController();
  final _id = TextEditingController();
  List<Map<String, Object?>>? _models;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    ProvidersApi(ref.read(apiProvider)!).presets().then(
      (presets) => mounted ? setState(() => _presets = presets) : null,
      onError: (Object e) => mounted ? setState(() => _error = '$e') : null,
    );
  }

  @override
  void dispose() {
    _key.dispose();
    _id.dispose();
    super.dispose();
  }

  Map<String, Object?> get _form => {
    'api': _preset!['api'],
    'baseUrl': _preset!['baseUrl'],
    // A preset is named for its built-in catalog. The Gateway refuses the name
    // of one without, which the local servers are.
    if (_preset!['catalog'] == true) 'preset': _preset!['id'],
    // A local server has no key field, so a key typed for another provider
    // does not go to it.
    if (_preset!['keyless'] != true && _key.text.isNotEmpty)
      'apiKey': _key.text,
  };

  Future<void> _discover() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final models = await ProvidersApi(ref.read(apiProvider)!).discover(_form);
      setState(() => _models = models);
    } on PircException catch (error) {
      setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final presets = _presets;
    return AlertDialog(
      title: Text(l10n.providersAdd),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (presets == null && _error == null)
              const Center(child: PircProgress(size: PircProgressSize.block))
            else if (presets != null)
              PircSelectField<Map<String, Object?>>(
                key: const Key('provider-preset'),
                value: _preset,
                hint: l10n.providersPreset,
                semanticLabel: l10n.providersPreset,
                title: l10n.providersPreset,
                closeLabel: l10n.close,
                barrierLabel: l10n.close,
                options: [
                  for (final p in presets)
                    PircSelectOption(value: p, label: '${p['name']}'),
                ],
                onChanged: (p) => setState(() {
                  _preset = p;
                  _models = null;
                  _id.text = '${p['id'] ?? ''}';
                }),
              ),
            TextField(
              controller: _id,
              decoration: InputDecoration(labelText: l10n.providersId),
            ),
            if (_preset?['keyless'] != true)
              TextField(
                controller: _key,
                obscureText: true,
                decoration: InputDecoration(labelText: l10n.providersApiKey),
              ),
            if (_models != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(l10n.providersModelsFound(_models!.length)),
              ),
            if (_error != null) Text(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        if (_models == null)
          FilledButton(
            onPressed: _preset == null || _busy ? null : _discover,
            child: Text(l10n.providersFindModels),
          )
        else
          FilledButton(
            onPressed: _models!.isEmpty
                ? null
                : () => Navigator.pop(context, {
                    ..._form,
                    'id': _id.text.trim(),
                    'models': [for (final m in _models!) _newModel(m)],
                  }),
            child: Text(l10n.save),
          ),
      ],
    );
  }
}

/// A provider account sign-in: open the address, answer the prompts, and
/// wait until it succeeds, fails or expires.
class _SignIn extends ConsumerStatefulWidget {
  const _SignIn({
    required this.providerId,
    required this.name,
    required this.consent,
  });

  final String providerId;
  final String name;
  final bool consent;

  @override
  ConsumerState<_SignIn> createState() => _SignInState();
}

class _SignInState extends ConsumerState<_SignIn> {
  Map<String, Object?>? _session;
  Timer? _poll;
  String? _error;
  final _answer = TextEditingController();
  bool _agreed = false;

  ProvidersApi get _api => ProvidersApi(ref.read(apiProvider)!);
  bool get _pending => _session?['status'] == 'pending';

  Future<void> _start() async {
    try {
      final session = await _api.signIn(
        widget.providerId,
        policyConsent: _agreed,
      );
      setState(() => _session = session);
      _poll = Timer.periodic(const Duration(seconds: 1), (_) async {
        try {
          final next = await _api.signInStatus('${_session!['id']}');
          if (!mounted) return;
          setState(() => _session = next);
          if (next['status'] != 'pending') _poll?.cancel();
        } on PircException {
          // Try again on the next tick.
        }
      });
    } on PircException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    if (_pending) _api.cancelSignIn('${_session!['id']}').ignore();
    _answer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final session = _session;
    final auth = session?['auth'] as Map?;
    final prompts = (session?['prompts'] as List? ?? const []).cast<Map>();
    return AlertDialog(
      title: Text(l10n.providersSignInTo(widget.name)),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (session == null && widget.consent)
              CheckboxListTile(
                value: _agreed,
                onChanged: (v) => setState(() => _agreed = v ?? false),
                title: Text(l10n.providersConsent),
              ),
            if (auth != null) ...[
              Text(l10n.providersOpenAddress),
              SelectableText('${auth['url']}'),
              if (auth['userCode'] != null)
                SelectableText(
                  '${auth['userCode']}',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              TextButton.icon(
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: '${auth['url']}')),
                icon: const Icon(LucideIcons.copy, size: 16),
                label: Text(l10n.copy),
              ),
            ],
            for (final prompt in prompts) ...[
              Text('${prompt['message']}'),
              TextField(
                controller: _answer,
                decoration: InputDecoration(
                  hintText: '${prompt['placeholder'] ?? ''}',
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () async {
                    try {
                      final next = await _api.answerSignIn(
                        '${session!['id']}',
                        '${prompt['id']}',
                        _answer.text,
                      );
                      setState(() => _session = next);
                      _answer.clear();
                    } on PircException catch (error) {
                      setState(() => _error = error.message);
                    }
                  },
                  child: Text(l10n.send),
                ),
              ),
            ],
            if (session != null && !_pending)
              Text(switch (session['status']) {
                'succeeded' => l10n.providersSignedIn,
                _ => '${session['error'] ?? session['status']}',
              }),
            if (_error != null) Text(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(session == null || _pending ? l10n.cancel : l10n.done),
        ),
        if (session == null)
          FilledButton(
            onPressed: widget.consent && !_agreed ? null : _start,
            child: Text(l10n.providersSignIn),
          ),
      ],
    );
  }
}
