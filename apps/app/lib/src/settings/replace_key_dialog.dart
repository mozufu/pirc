import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import 'provider_edit.dart';

/// Replaces the saved API key of the provider [id]. It saves the key itself,
/// so that a refusal is shown beside what was typed.
class ReplaceKeyDialog extends ConsumerStatefulWidget {
  const ReplaceKeyDialog({super.key, required this.id, required this.name});

  final String id;
  final String name;

  @override
  ConsumerState<ReplaceKeyDialog> createState() => _ReplaceKeyDialogState();
}

class _ReplaceKeyDialogState extends ConsumerState<ReplaceKeyDialog> {
  final _key = TextEditingController();
  bool _saving = false;

  /// A key was sent and no answer came back. It cannot be checked, since the
  /// Gateway never shows a key, so the user may send it again.
  bool _unknown = false;
  ShownError? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  /// Saving no key would remove the saved one.
  bool get _canSave => _key.text.trim().isNotEmpty && !_saving;

  Future<void> _save() async {
    if (!_canSave) return;
    final l10n = AppLocalizations.of(context);
    final api = ProvidersApi(ref.read(apiProvider)!);
    final key = _key.text;
    setState(() {
      _saving = true;
      _error = null;
    });
    var sent = false;
    try {
      // The edit states the whole provider, so it is built from the provider
      // as it is now, not as it was when the menu opened.
      final row = editableProvider(await api.snapshot(), widget.id);
      if (!mounted) return;
      if (row == null) {
        setState(() {
          _saving = false;
          _error = ShownError(l10n.providersGoneElsewhere);
        });
        return;
      }
      sent = true;
      await api.edit(widget.id, providerEdit(row, apiKey: key));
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
          _unknown = true;
        } else {
          _error = ShownError.of(error, l10n.providersNotSaved(error.message));
        }
      });
    }
  }

  void _cancel() =>
      Navigator.pop(context, _unknown ? ProviderDialogOutcome.unknown : null);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final message =
        _error?.text ?? (_unknown ? l10n.providersKeyUnknown : null);
    return PopScope<ProviderDialogOutcome>(
      canPop: !_saving && !_unknown,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _cancel();
      },
      child: PircFormDialog(
        key: const ValueKey('replace-key'),
        title: l10n.providersReplaceKey,
        cancelLabel: l10n.cancel,
        saveLabel: l10n.save,
        onCancel: _saving ? null : _cancel,
        onSave: _canSave ? _save : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: PircSpacing.stackMd,
          children: [
            if (message != null)
              PircInlineNotice(
                key: const ValueKey('replace-key-notice'),
                tone: _error == null
                    ? PircInlineNoticeTone.warning
                    : PircInlineNoticeTone.danger,
                text: message,
                reference: requestReference(context, _error?.requestId),
              ),
            Text(
              widget.name,
              style: text.labelSmall?.copyWith(color: colors['text.muted']),
            ),
            TextField(
              contextMenuBuilder: pircTextMenu,
              key: const Key('replace-key-field'),
              controller: _key,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              readOnly: _saving,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(labelText: l10n.providersApiKey),
            ),
            if (_saving)
              Center(
                child: PircProgress(
                  size: PircProgressSize.block,
                  semanticLabel: l10n.save,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
