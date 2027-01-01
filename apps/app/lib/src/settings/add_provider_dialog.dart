import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import 'model_choice.dart';
import 'provider_edit.dart';

/// Whether the Gateway takes [id] as a new provider's name.
bool _validId(String id) =>
    RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$').hasMatch(id) &&
    !const {
      '__proto__',
      'constructor',
      'prototype',
      'default-model',
    }.contains(id);

/// Whether the Gateway takes [url] as a base URL.
bool _validBaseUrl(String url) {
  if (url.length > 4096 || url.contains(RegExp(r'\s'))) return false;
  final parsed = Uri.tryParse(url);
  return parsed != null &&
      (parsed.scheme == 'http' || parsed.scheme == 'https') &&
      parsed.host.isNotEmpty &&
      parsed.userInfo.isEmpty &&
      parsed.query.isEmpty &&
      parsed.fragment.isEmpty;
}

/// Adds a provider from a preset in two steps: its address and API key, then
/// a choice of the models the address lists. It saves the provider itself, so
/// that a refusal is shown beside the choices.
class AddProviderDialog extends ConsumerStatefulWidget {
  const AddProviderDialog({super.key, required this.taken});

  /// The names the Gateway's providers already use.
  final Set<String> taken;

  @override
  ConsumerState<AddProviderDialog> createState() => _AddProviderDialogState();
}

class _AddProviderDialogState extends ConsumerState<AddProviderDialog> {
  List<Map<String, Object?>>? _presets;
  Map<String, Object?>? _preset;
  final _baseUrl = TextEditingController();
  final _key = TextEditingController();
  final _id = TextEditingController();
  final _choice = ModelChoice();
  bool _noEndEvent = false;
  final _noticeKey = GlobalKey();

  /// Whether the choice of models is shown, rather than the connection.
  bool _choosing = false;

  /// The models the address lists, in the Gateway's order.
  List<Map<String, Object?>>? _models;

  /// The address lists more than [_models].
  bool _more = false;

  /// Counts discoveries and changes of preset or address. A reply for an
  /// earlier one is not of this form.
  int _form = 0;
  bool _finding = false;
  bool _saving = false;

  /// The name of a save whose answer was lost, until the providers are read.
  String? _unknown;
  bool _checking = false;
  ShownError? _error;

  String get _address => _baseUrl.text.trim();
  String get _name => _id.text.trim();

  @override
  void initState() {
    super.initState();
    _loadPresets();
  }

  Future<void> _loadPresets() async {
    try {
      final presets = await ProvidersApi(ref.read(apiProvider)!).presets();
      if (mounted) setState(() => _presets = presets);
    } on PircException catch (error) {
      if (mounted) _fail(error, error.message);
    }
  }

  @override
  void dispose() {
    _baseUrl.dispose();
    _key.dispose();
    _id.dispose();
    _choice.dispose();
    super.dispose();
  }

  /// The connection as the Gateway takes it, to list models and to save.
  Map<String, Object?> get _connection => {
    'api': _preset!['api'],
    'baseUrl': _address,
    // A preset is named for its built-in catalog. The Gateway refuses the name
    // of one without, which the local servers are.
    if (_preset!['catalog'] == true) 'preset': _preset!['id'],
    if (_offersNoEndEvent && _noEndEvent) 'noEndEvent': true,
    // A local server has no key field, so a key typed for another provider
    // does not go to it.
    if (_preset!['keyless'] != true && _key.text.isNotEmpty)
      'apiKey': _key.text,
  };

  /// A preset of a known service always ends its replies.
  bool get _offersNoEndEvent =>
      _preset != null &&
      _preset!['catalog'] != true &&
      (ref
              .read(connectionProvider)
              .connection
              ?.capabilities
              .supportsProviderNoEndEvent ??
          false);

  /// A known service's prices are in the built-in catalog.
  bool get _offersPrices =>
      _preset != null &&
      _preset!['catalog'] != true &&
      (ref
              .read(connectionProvider)
              .connection
              ?.capabilities
              .supportsProviderModelPrices ??
          false);

  /// [id], numbered if a provider already has it.
  String _freeId(String id) {
    var free = id;
    for (var n = 2; widget.taken.contains(free); n++) {
      free = '$id-$n';
    }
    return free;
  }

  void _discardModels() {
    _form++;
    _models = null;
    _more = false;
    _choice.clear();
    _choosing = false;
    _finding = false;
    _error = null;
  }

  void _selectPreset(Map<String, Object?> preset) {
    final previous = _preset;
    if (identical(previous, preset)) return;
    setState(() {
      // A name the user typed stays.
      if (previous == null
          ? _name.isEmpty
          : _name.isEmpty || _name == _freeId('${previous['id']}')) {
        _id.text = _freeId('${preset['id'] ?? ''}');
      }
      // A key belongs to the provider it was typed for.
      if (previous != null) _key.clear();
      _noEndEvent = false;
      _preset = preset;
      _baseUrl.text = '${preset['baseUrl'] ?? ''}';
      _discardModels();
    });
  }

  /// Shows [message] at the top of the form, unless [error] ends the session,
  /// which closes the dialog.
  void _fail(PircException error, String message) {
    if (ref.read(connectionProvider.notifier).report(error)) {
      Navigator.pop(context);
      return;
    }
    setState(() => _error = ShownError.of(error, message));
    _revealNotice();
  }

  void _revealNotice() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final notice = _noticeKey.currentContext;
      if (notice != null) Scrollable.ensureVisible(notice);
    });
  }

  Future<void> _find() async {
    final form = ++_form;
    setState(() {
      _finding = true;
      _error = null;
    });
    try {
      final found = await ProvidersApi(
        ref.read(apiProvider)!,
      ).discover(_connection);
      if (!mounted || form != _form) return;
      // Nothing on the next step takes the typing the fields had.
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() {
        _finding = false;
        _more = found.more;
        _take(found.models);
      });
    } on PircException catch (error) {
      if (!mounted || form != _form) return;
      setState(() => _finding = false);
      _fail(error, error.message);
    }
  }

  /// Shows [models] to choose from. Choices made for this connection before
  /// stay. Otherwise all are chosen, or, where there are more than a provider
  /// can hold, the preset's default model alone. An address that does not list
  /// it has no default to go by, so nothing is chosen for the user.
  void _take(List<Map<String, Object?>> models) {
    _models = models;
    _choice.search.clear();
    _choice.show(models);
    _choosing = models.isNotEmpty;
    if (_choice.chosen.isNotEmpty) return;
    if (models.length <= maxProviderModels) {
      _choice.chosen.addAll(_choice.shown);
    } else {
      // A preset's catalog lists its default model first.
      final catalog = _preset!['models'] as List?;
      final preferred = (catalog?.firstOrNull as Map?)?['id'];
      if (_choice.shown.contains(preferred)) _choice.chosen.add('$preferred');
    }
  }

  /// Whether the connection is one the Gateway may take.
  bool get _canFind =>
      _preset != null &&
      _validId(_name) &&
      !widget.taken.contains(_name) &&
      _validBaseUrl(_address) &&
      !_finding;

  bool get _canSave =>
      _choice.chosen.isNotEmpty &&
      _choice.chosen.length <= maxProviderModels &&
      !_saving &&
      _unknown == null;

  Future<void> _save() async {
    final name = _name;
    final body = {
      ..._connection,
      'id': name,
      'models': [
        for (final m in _models!)
          if (_choice.chosen.contains('${m['id']}'))
            _choice.priced(newModel(m)),
      ],
    };
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ProvidersApi(ref.read(apiProvider)!).add(body);
      if (mounted) Navigator.pop(context, ProviderDialogOutcome.saved);
    } on TransportException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) {
        Navigator.pop(context);
        return;
      }
      setState(() {
        _saving = false;
        _unknown = name;
      });
      _revealNotice();
    } on PircException catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      _fail(
        error,
        AppLocalizations.of(context).providersNotSaved(error.message),
      );
    }
  }

  /// Reads the providers to learn what became of a save; never sends it again.
  Future<void> _checkSaved() async {
    setState(() => _checking = true);
    try {
      final snapshot = await ProvidersApi(ref.read(apiProvider)!).snapshot();
      if (!mounted) return;
      final saved = (snapshot['providers'] as List? ?? const []).any(
        (p) => p is Map && p['id'] == _unknown,
      );
      if (saved) {
        Navigator.pop(context, ProviderDialogOutcome.saved);
        return;
      }
      setState(() {
        _checking = false;
        _unknown = null;
        _error = ShownError(AppLocalizations.of(context).providersAddNotSaved);
      });
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) {
        Navigator.pop(context);
        return;
      }
      setState(() => _checking = false);
    }
  }

  void _cancel() => Navigator.pop(
    context,
    _unknown == null ? null : ProviderDialogOutcome.unknown,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PopScope<ProviderDialogOutcome>(
      // Back leaves the choice of models for the connection first. A save on
      // its way cannot be called back, and one whose answer was lost tells the
      // page so.
      canPop: !_saving && !_choosing && _unknown == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _saving) return;
        if (_choosing && _unknown == null) {
          _showConnection();
        } else {
          _cancel();
        }
      },
      child: _choosing ? _modelStep(l10n) : _connectionStep(l10n),
    );
  }

  void _showConnection() => setState(() => _choosing = false);

  Widget _connectionStep(AppLocalizations l10n) => PircFormDialog.slivers(
    key: const ValueKey('add-provider-connection'),
    title: l10n.providersAdd,
    cancelLabel: l10n.cancel,
    saveLabel: l10n.providersFindModels,
    onCancel: _cancel,
    onSave: _canFind ? _find : null,
    slivers: [SliverToBoxAdapter(child: _fields(l10n))],
  );

  /// The refusal of the last request, or a save whose answer was lost.
  Widget? _notice(AppLocalizations l10n) {
    final unknown = _unknown != null;
    final message = unknown ? l10n.providersAddUnknown : _error?.text;
    if (message == null) return null;
    return KeyedSubtree(
      key: _noticeKey,
      child: PircInlineNotice(
        tone: unknown
            ? PircInlineNoticeTone.warning
            : PircInlineNoticeTone.danger,
        text: message,
        reference: unknown
            ? null
            : requestReference(context, _error?.requestId),
        actionLabel: unknown ? l10n.checkStatus : null,
        actionKey: const ValueKey('add-provider-check'),
        onAction: _checking ? null : _checkSaved,
      ),
    );
  }

  Widget _fields(AppLocalizations l10n) {
    final colors = PircColorTokens.of(context);
    final presets = _presets;
    final preset = _preset;
    final url = _address;
    final name = _name;
    final notice = _notice(l10n);
    // Keyed so that a notice or a field that comes or goes leaves the others,
    // and the one being typed in, as they are.
    Widget field(String key, Widget child) => Padding(
      key: ValueKey('add-provider-$key'),
      padding: const EdgeInsets.only(bottom: PircSpacing.stackMd),
      child: child,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A floating label rises above its field.
        const SizedBox(height: PircSpacing.stackXs),
        if (notice != null) field('notice', notice),
        if (presets == null && _error == null)
          field(
            'loading',
            const Center(child: PircProgress(size: PircProgressSize.block)),
          )
        else if (presets != null)
          field(
            'preset',
            PircSelectField<Map<String, Object?>>(
              key: const Key('provider-preset'),
              value: preset,
              hint: l10n.providersPreset,
              semanticLabel: l10n.providersPreset,
              title: l10n.providersPreset,
              closeLabel: l10n.close,
              barrierLabel: l10n.close,
              options: [
                for (final p in presets)
                  PircSelectOption(value: p, label: '${p['name']}'),
              ],
              onChanged: _selectPreset,
            ),
          ),
        field(
          'id',
          TextField(
            contextMenuBuilder: pircTextMenu,
            key: const Key('provider-id'),
            controller: _id,
            autocorrect: false,
            // A refusal may have been of the name.
            onChanged: (_) => setState(() => _error = null),
            decoration: InputDecoration(
              labelText: l10n.providersId,
              errorMaxLines: 4,
              errorText: preset == null && name.isEmpty
                  ? null
                  : widget.taken.contains(name)
                  ? l10n.providersIdTaken
                  : _validId(name)
                  ? null
                  : l10n.providersIdInvalid,
            ),
          ),
        ),
        // Always in view: the key goes to this address, and a local server is
        // often not at the preset's.
        if (preset != null)
          field(
            'url',
            TextField(
              contextMenuBuilder: pircTextMenu,
              key: const Key('provider-base-url'),
              controller: _baseUrl,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(_discardModels),
              decoration: InputDecoration(
                labelText: l10n.providersBaseUrl,
                helperText: preset['keyless'] == true
                    ? l10n.providersBaseUrlLocalHint
                    : l10n.providersBaseUrlHint,
                helperMaxLines: 6,
                errorMaxLines: 6,
                errorText: _validBaseUrl(url)
                    ? null
                    : l10n.providersBaseUrlInvalid,
              ),
            ),
          ),
        if (preset?['keyless'] != true)
          field(
            'key',
            TextField(
              contextMenuBuilder: pircTextMenu,
              key: const Key('provider-api-key'),
              controller: _key,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(_discardModels),
              decoration: InputDecoration(labelText: l10n.providersApiKey),
            ),
          ),
        if (_offersNoEndEvent)
          field(
            'no-end-event',
            NoEndEventRow(
              key: const ValueKey('provider-no-end-event'),
              value: _noEndEvent,
              onChanged: (value) => setState(() {
                _noEndEvent = value;
                _discardModels();
              }),
            ),
          ),
        if (_finding)
          field(
            'finding',
            Center(
              child: PircProgress(
                size: PircProgressSize.block,
                semanticLabel: l10n.providersFindModels,
              ),
            ),
          ),
        if (_models?.isEmpty ?? false)
          field(
            'none',
            Text(
              l10n.providersNoModels,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors['text.muted']),
            ),
          ),
      ],
    );
  }

  Widget _modelStep(AppLocalizations l10n) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    void changed() => setState(() {});
    return PircFormDialog.slivers(
      key: const ValueKey('add-provider-models'),
      title: l10n.providersAdd,
      cancelLabel: l10n.cancel,
      saveLabel: l10n.save,
      onCancel: _saving ? null : _cancel,
      onSave: _canSave ? _save : null,
      dialogHeight: modelListDialogHeight,
      header: ModelChoiceHeader(
        choice: _choice,
        busy: _saving,
        saving: _saving,
        changed: changed,
        notice: _notice(l10n),
      ),
      slivers: [
        SliverToBoxAdapter(
          key: _choice.listTop,
          // Where the models were listed from, and the way back to change it.
          child: Row(
            spacing: PircSpacing.stackSm,
            children: [
              Expanded(
                child: Text(
                  '${_preset!['name']} · $_address',
                  style: text.labelSmall?.copyWith(color: colors['text.muted']),
                ),
              ),
              TextButton(
                key: const ValueKey('add-provider-change'),
                onPressed: _saving || _unknown != null ? null : _showConnection,
                child: Text(l10n.providersChangeConnection),
              ),
            ],
          ),
        ),
        if (_more)
          SliverToBoxAdapter(
            child: Text(
              l10n.providersMoreModels(_models!.length),
              style: text.labelSmall?.copyWith(color: colors['text.muted']),
            ),
          ),
        ModelChoiceList(
          choice: _choice,
          busy: _saving,
          changed: changed,
          pricing: _offersPrices,
        ),
      ],
    );
  }
}
