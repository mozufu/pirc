import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import '../work/composer/model_sheet.dart' show goneModelNote;
import 'model_choice.dart';
import 'provider_edit.dart';

/// Changes which models the provider [id] offers. It lists what the provider's
/// address serves, with the saved models chosen and first, and saves the
/// choice in that order: a saved model stays where it is, and new ones follow.
class EditModelsDialog extends ConsumerStatefulWidget {
  const EditModelsDialog({
    super.key,
    required this.id,
    required this.name,
    required this.row,
  });

  final String id;
  final String name;

  /// The provider as the providers list showed it when this was opened.
  final Map row;

  @override
  ConsumerState<EditModelsDialog> createState() => _EditModelsDialogState();
}

class _EditModelsDialogState extends ConsumerState<EditModelsDialog> {
  final _choice = ModelChoice();
  final _noticeKey = GlobalKey();

  /// The provider the choices are made of.
  late Map _row;

  /// The models the address lists; null until it has answered, and after it
  /// failed to.
  List<Map<String, Object?>>? _listed;

  /// The address lists more than [_listed].
  bool _more = false;

  /// Why the address could not be listed.
  ShownError? _listError;

  /// What the user set the switch to; null while it is as saved.
  bool? _noEndEvent;

  /// Counts discoveries. A reply for an earlier address is not of this form.
  int _form = 0;
  bool _finding = false;
  bool _saving = false;

  /// The models of a save whose answer was lost, until the providers are read.
  List<String>? _unknown;
  bool _checking = false;

  /// The provider is gone, or no longer one this app changes.
  bool _gone = false;
  ShownError? _error;

  @override
  void initState() {
    super.initState();
    _row = widget.row;
    _list();
    _choice.chosen.addAll(_savedIds);
    _find();
  }

  @override
  void dispose() {
    _choice.dispose();
    super.dispose();
  }

  /// A known service always ends its replies.
  bool get _offersNoEndEvent =>
      _row['preset'] == null &&
      (ref
              .read(connectionProvider)
              .connection
              ?.capabilities
              .supportsProviderNoEndEvent ??
          false);

  /// A known service's prices are in the built-in catalog.
  bool get _offersPrices =>
      _row['preset'] == null &&
      (ref
              .read(connectionProvider)
              .connection
              ?.capabilities
              .supportsProviderModelPrices ??
          false);

  /// Whether a chosen model's price was set to other than the saved one.
  bool get _repriced {
    final saved = {for (final m in _saved) '${m['id']}': m['cost'] as Map?};
    return _choice.prices.entries.any(
      (price) =>
          _choice.chosen.contains(price.key) &&
          !mapEquals(price.value, saved[price.key]),
    );
  }

  bool get _savedNoEndEvent => _row['noEndEvent'] == true;

  List<Map> get _saved => (_row['models'] as List? ?? const []).cast<Map>();

  List<String> get _savedIds => [for (final m in _saved) '${m['id']}'];

  /// Lists the saved models in their order, then the others the address has.
  void _list() {
    final saved = _savedIds.toSet();
    _choice.show([
      for (final m in _saved) editableModel(m),
      for (final m in _listed ?? const <Map<String, Object?>>[])
        if (saved.add('${m['id']}')) m,
    ]);
  }

  /// The saved models the address answered without.
  Set<String> get _unlisted {
    final listed = _listed;
    if (listed == null) return const {};
    return _savedIds.toSet().difference({for (final m in listed) '${m['id']}'});
  }

  Future<void> _find() async {
    final form = ++_form;
    setState(() {
      _finding = true;
      _listError = null;
    });
    try {
      final found = await ProvidersApi(ref.read(apiProvider)!).discover({
        ...listedConnection(_row),
        // The Gateway uses the key it saved, for the saved address alone.
        'backendId': widget.id,
      });
      if (!mounted || form != _form) return;
      setState(() {
        _finding = false;
        _listed = found.models;
        _more = found.more;
        _list();
      });
    } on PircException catch (error) {
      if (!mounted || form != _form) return;
      if (ref.read(connectionProvider.notifier).report(error)) {
        Navigator.pop(context);
        return;
      }
      setState(() {
        _finding = false;
        _listError = ShownError.of(error);
      });
    }
  }

  static String _connectionOf(Map row) => jsonEncode(listedConnection(row));

  /// What a save of [row] would replace.
  static String _print(Map row) => jsonEncode(providerEdit(row));

  /// Takes [latest], the provider as another client has left it. The models the
  /// user added and removed stay added and removed. True when its address has
  /// changed and has to be listed again.
  bool _adopt(Map latest) {
    final before = _savedIds.toSet();
    final removed = before.difference(_choice.chosen);
    final added = _choice.chosen.difference(before);
    final moved = _connectionOf(latest) != _connectionOf(_row);
    _row = latest;
    // Another address lists other models.
    if (moved) _listed = null;
    _list();
    final here = {for (final m in _choice.models) '${m['id']}'};
    _choice.chosen
      ..clear()
      ..addAll(_savedIds.where((id) => !removed.contains(id)))
      ..addAll(added.where(here.contains));
    return moved;
  }

  /// The provider as it is now, or null after saying why it cannot be saved
  /// over: it is gone, or it changed since the choices were made.
  Future<Map<String, Object?>?> _read(ProvidersApi api) async {
    final snapshot = await api.snapshot();
    if (!mounted) return null;
    final l10n = AppLocalizations.of(context);
    final row = editableProvider(snapshot, widget.id);
    if (row == null) {
      setState(() {
        _saving = false;
        _gone = true;
        _error = ShownError(l10n.providersGoneElsewhere);
      });
      _revealNotice();
      return null;
    }
    if (_print(row) != _print(_row)) {
      _changedElsewhere(row);
      return null;
    }
    return snapshot;
  }

  /// Shows [latest] with the user's choices on it, to check and save again.
  void _changedElsewhere(Map latest) {
    final l10n = AppLocalizations.of(context);
    var moved = false;
    setState(() {
      _saving = false;
      moved = _adopt(latest);
      _error = ShownError(l10n.providersChangedElsewhere);
    });
    if (moved) _find();
    _revealNotice();
  }

  /// The settings that name a model of [removed], with the model each names.
  Future<List<(String setting, String model)>> _inUse(
    Map<String, Object?> snapshot,
    Set<String> removed,
  ) async {
    final l10n = AppLocalizations.of(context);
    final uses = <(String, String)>[];
    final current = snapshot['defaultModel'] as Map?;
    if (current?['provider'] == widget.id && removed.contains(current?['id'])) {
      uses.add((l10n.providersDefaultModel, '${current!['id']}'));
    }
    try {
      final reader = (await ReaderModelApi(
        ref.read(apiProvider)!,
      ).get()).readerModel;
      if (reader?.provider == widget.id && removed.contains(reader?.model)) {
        uses.add((l10n.potsReaderModel, reader!.model));
      }
    } on ApiError catch (error) {
      // A Gateway from before the reader model has none to name.
      if (error.status != 404) rethrow;
    }
    return uses;
  }

  /// Says what naming a removed model will come to, and asks to save anyway.
  Future<bool> _confirm(List<(String, String)> uses) {
    final l10n = AppLocalizations.of(context);
    return showPircConfirmSheet(
      context,
      key: const ValueKey('provider-models-in-use'),
      title: l10n.providersRemoveUsedTitle,
      message: [
        l10n.providersRemoveUsedAfter,
        for (final (setting, model) in uses)
          '$setting\n'
              '${goneModelNote(l10n, ModelGone.dropped, widget.id, [model])}',
      ].join('\n\n'),
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.save,
      confirmKey: const ValueKey('provider-models-in-use-yes'),
      danger: true,
    );
  }

  bool get _canSave {
    final chosen = _choice.chosen;
    return chosen.isNotEmpty &&
        chosen.length <= maxProviderModels &&
        // An edit that changes nothing would still stop requests in flight.
        (chosen.length != _saved.length ||
            !chosen.containsAll(_savedIds) ||
            (_noEndEvent ?? _savedNoEndEvent) != _savedNoEndEvent ||
            _repriced) &&
        !_saving &&
        !_gone &&
        _unknown == null;
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final api = ProvidersApi(ref.read(apiProvider)!);
    final saved = {for (final m in _saved) '${m['id']}': m};
    final chosen = _choice.chosen;
    final ids = <String>[];
    final models = <Map<String, Object?>>[];
    for (final m in _choice.models) {
      final id = '${m['id']}';
      if (!chosen.contains(id)) continue;
      ids.add(id);
      final model = saved.containsKey(id) ? editableModel(m) : newModel(m);
      models.add(_choice.priced(model));
    }
    final removed = saved.keys.toSet().difference(chosen);
    setState(() {
      _saving = true;
      _error = null;
    });
    var sent = false;
    try {
      var snapshot = await _read(api);
      if (snapshot == null || !mounted) return;
      if (removed.isNotEmpty) {
        final uses = await _inUse(snapshot, removed);
        if (!mounted) return;
        if (uses.isNotEmpty) {
          // Nothing is on its way while the question is open.
          setState(() => _saving = false);
          if (!await _confirm(uses) || !mounted) return;
          setState(() => _saving = true);
          // The question may have been open a while.
          snapshot = await _read(api);
          if (snapshot == null || !mounted) return;
        }
      }
      final edit = {
        ...providerEdit(_row, models: models),
        'noEndEvent': ?_noEndEvent,
      };
      sent = true;
      await api.edit(widget.id, edit);
      if (mounted) Navigator.pop(context, ProviderDialogOutcome.saved);
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) {
        Navigator.pop(context);
        return;
      }
      setState(() {
        _saving = false;
        if (sent && error is TransportException) {
          _unknown = ids;
        } else {
          _error = ShownError.of(error, l10n.providersNotSaved(error.message));
        }
      });
      _revealNotice();
    }
  }

  /// Reads the providers to learn what became of a save; never sends it again.
  Future<void> _checkSaved() async {
    final l10n = AppLocalizations.of(context);
    setState(() => _checking = true);
    try {
      final snapshot = await ProvidersApi(ref.read(apiProvider)!).snapshot();
      if (!mounted) return;
      final row = editableProvider(snapshot, widget.id);
      final now = [
        for (final m in (row?['models'] as List? ?? const []).cast<Map>())
          '${m['id']}',
      ];
      if (listEquals(now, _unknown!)) {
        Navigator.pop(context, ProviderDialogOutcome.saved);
        return;
      }
      final changed = row != null && _print(row) != _print(_row);
      setState(() {
        _checking = false;
        _unknown = null;
        if (row == null) {
          _gone = true;
          _error = ShownError(l10n.providersGoneElsewhere);
        } else if (!changed) {
          _error = ShownError(l10n.providersEditNotSaved);
        }
      });
      if (changed) _changedElsewhere(row);
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) {
        Navigator.pop(context);
        return;
      }
      setState(() => _checking = false);
    }
  }

  void _revealNotice() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final notice = _noticeKey.currentContext;
      if (notice != null) Scrollable.ensureVisible(notice);
    });
  }

  void _cancel() => Navigator.pop(
    context,
    _unknown == null ? null : ProviderDialogOutcome.unknown,
  );

  /// The refusal of the last save, or a save whose answer was lost.
  Widget? _notice(AppLocalizations l10n) {
    final unknown = _unknown != null;
    final message = unknown ? l10n.providersEditUnknown : _error?.text;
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
        actionKey: const ValueKey('edit-models-check'),
        onAction: _checking ? null : _checkSaved,
      ),
    );
  }

  /// Which provider this is, and how asking its address for models went.
  Widget _provider(AppLocalizations l10n) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final muted = text.labelSmall?.copyWith(color: colors['text.muted']);
    final listError = _listError;
    return Padding(
      padding: const EdgeInsets.only(bottom: PircSpacing.stackXs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackSm,
        children: [
          Text('${widget.name} · ${_row['baseUrl']}', style: muted),
          if (_finding)
            Row(
              spacing: PircSpacing.stackSm,
              children: [
                const PircProgress(),
                Expanded(
                  child: Text(l10n.providersListingModels, style: muted),
                ),
              ],
            ),
          if (listError != null)
            PircInlineNotice(
              key: const ValueKey('edit-models-list-error'),
              text: l10n.providersListFailed(listError.text),
              reference: requestReference(context, listError.requestId),
              actionLabel: l10n.retry,
              actionKey: const ValueKey('edit-models-retry'),
              onAction: _saving ? null : _find,
            ),
          if (_more && _listed != null)
            Text(l10n.providersMoreModels(_listed!.length), style: muted),
          if (_listed?.isEmpty ?? false)
            Text(l10n.providersNoModels, style: muted),
          if (_offersNoEndEvent)
            NoEndEventRow(
              key: const ValueKey('edit-provider-no-end-event'),
              value: _noEndEvent ?? _savedNoEndEvent,
              onChanged: _saving || _gone
                  ? null
                  : (value) => setState(() => _noEndEvent = value),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final unlisted = _unlisted;
    void changed() => setState(() {});
    final busy = _saving || _gone;
    return PopScope<ProviderDialogOutcome>(
      // A save on its way cannot be called back, and one whose answer was lost
      // tells the page so.
      canPop: !_saving && _unknown == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _cancel();
      },
      child: PircFormDialog.slivers(
        key: const ValueKey('edit-provider-models'),
        title: l10n.providersEditModels,
        cancelLabel: l10n.cancel,
        saveLabel: l10n.save,
        onCancel: _saving ? null : _cancel,
        onSave: _canSave ? _save : null,
        dialogHeight: modelListDialogHeight,
        header: ModelChoiceHeader(
          choice: _choice,
          busy: busy,
          saving: _saving,
          changed: changed,
          notice: _notice(l10n),
        ),
        slivers: [
          SliverToBoxAdapter(key: _choice.listTop, child: _provider(l10n)),
          ModelChoiceList(
            choice: _choice,
            busy: busy,
            changed: changed,
            pricing: _offersPrices,
            noteFor: (id) =>
                unlisted.contains(id) ? l10n.providersModelNotListed : null,
          ),
        ],
      ),
    );
  }
}
