// The price the user gives a model of their own endpoint.
import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';

/// The rates of a price, as the Gateway names them.
const _rates = ['input', 'output', 'cacheRead', 'cacheWrite'];

/// The largest rate the Gateway takes, in US dollars per million tokens.
const _largestRate = 1000000;

/// What the price dialog saved: [cost] is null when the price was removed.
typedef ModelPrice = ({Map<String, Object?>? cost});

/// [rate] without the zeros a whole number carries.
String _shown(Object? rate) {
  final value = (rate as num?)?.toDouble();
  if (value == null) return '';
  return value == value.truncateToDouble()
      ? value.toStringAsFixed(0)
      : '$value';
}

/// The line under a priced model.
String modelPriceNote(AppLocalizations l10n, Map cost) =>
    l10n.providersPriceNote(_shown(cost['input']), _shown(cost['output']));

/// Asks for the four rates of the model named [model]. Input and output go
/// together; all left empty removes the price.
class ModelPriceDialog extends StatefulWidget {
  const ModelPriceDialog({super.key, required this.model, this.cost});

  final String model;

  /// The price as it is.
  final Map? cost;

  @override
  State<ModelPriceDialog> createState() => _ModelPriceDialogState();
}

class _ModelPriceDialogState extends State<ModelPriceDialog> {
  late final _fields = {
    for (final rate in _rates)
      rate: TextEditingController(text: _shown(widget.cost?[rate])),
  };

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  String _text(String rate) => _fields[rate]!.text.trim();

  double? _value(String rate) {
    final value = double.tryParse(_text(rate));
    return value != null && value >= 0 && value <= _largestRate ? value : null;
  }

  bool get _empty => _rates.every((rate) => _text(rate).isEmpty);

  bool get _valid =>
      _empty ||
      (_value('input') != null &&
          _value('output') != null &&
          _rates.every((rate) => _text(rate).isEmpty || _value(rate) != null));

  void _save() {
    final input = _value('input');
    Navigator.pop<ModelPrice>(context, (
      cost: _empty
          ? null
          : {
              'input': input,
              'output': _value('output'),
              // A cached token never counts for less than it may cost. A
              // write without a rate is charged as input.
              'cacheRead': _value('cacheRead') ?? input,
              'cacheWrite': _value('cacheWrite') ?? 0,
            },
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final labels = {
      'input': l10n.providersPriceInput,
      'output': l10n.providersPriceOutput,
      'cacheRead': l10n.providersPriceCacheRead,
      'cacheWrite': l10n.providersPriceCacheWrite,
    };
    return PircFormDialog(
      key: const ValueKey('model-price'),
      title: l10n.providersPrice,
      cancelLabel: l10n.cancel,
      saveLabel: l10n.save,
      onCancel: () => Navigator.pop(context),
      onSave: _valid ? _save : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackMd,
        children: [
          Text(
            '${widget.model}\n${l10n.providersPriceHint}',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors['text.muted']),
          ),
          for (final rate in _rates)
            TextField(
              key: ValueKey('model-price-$rate'),
              controller: _fields[rate],
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              autocorrect: false,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: labels[rate],
                errorText: _text(rate).isEmpty || _value(rate) != null
                    ? null
                    : l10n.providersPriceInvalid,
              ),
            ),
        ],
      ),
    );
  }
}
