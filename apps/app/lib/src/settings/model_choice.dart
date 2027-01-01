// The searchable list of a provider's models with a checkbox each, as the
// dialogs that add and edit a provider show it.
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import 'model_price.dart';
import 'provider_edit.dart';

/// The height of the desktop dialog while it lists models.
const modelListDialogHeight = 640.0;

/// The models listed, the ones chosen and the search over them.
class ModelChoice {
  /// What the search field holds.
  final search = TextEditingController();

  /// Marks the head of the choice of models, which may or may not scroll.
  final headerAnchor = GlobalKey();

  /// Marks what comes before the list of models, to scroll the list.
  final listTop = GlobalKey();

  /// The models listed, in order.
  List<Map<String, Object?>> models = const [];

  /// What a search looks through, one for each of [models].
  List<String> _searched = const [];

  /// The IDs of the models that match the search, in order.
  List<String> shown = const [];

  /// The IDs of the models to save.
  final chosen = <String>{};

  /// The prices the user set here, by model; null for one removed.
  final prices = <String, Map<String, Object?>?>{};

  /// The price of [model], a row of [models].
  Map? priceOf(Map<String, Object?> model) {
    final id = '${model['id']}';
    return prices.containsKey(id) ? prices[id] : model['cost'] as Map?;
  }

  /// [body], what is saved for a model, with the price set here.
  Map<String, Object?> priced(Map<String, Object?> body) {
    final id = '${body['id']}';
    return prices.containsKey(id) ? {...body, 'cost': prices[id]} : body;
  }

  bool get full => chosen.length >= maxProviderModels;

  /// Lists [listed]. The search and the choices among them stay.
  void show(List<Map<String, Object?>> listed) {
    models = listed;
    _searched = [
      for (final m in listed) '${m['id']}\n${m['name'] ?? ''}'.toLowerCase(),
    ];
    chosen.retainAll({for (final m in listed) '${m['id']}'});
    _match();
  }

  void clear() {
    show(const []);
    search.clear();
    prices.clear();
  }

  void _match() {
    final wanted = search.text.trim().toLowerCase();
    shown = [
      for (var i = 0; i < models.length; i++)
        if (_searched[i].contains(wanted)) '${models[i]['id']}',
    ];
  }

  /// Shows the matches of what the search field holds.
  void filter() {
    _match();
    // The matches start right under a search that stays in view, however far
    // the list was scrolled. One that scrolls with the list is left alone.
    final list = listTop.currentContext;
    if (list == null) return;
    final header = headerAnchor.currentContext;
    if (header != null && Scrollable.maybeOf(header) == null) {
      Scrollable.of(list).position.jumpTo(0);
    }
  }

  void toggle(String id) {
    if (!chosen.remove(id) && !full) chosen.add(id);
  }

  /// Chooses the shown models in the list's order, as far as the limit.
  void chooseShown() {
    for (final id in shown) {
      if (full) break;
      chosen.add(id);
    }
  }

  void clearShown() => chosen.removeAll(shown);

  void dispose() => search.dispose();
}

/// The search, the number chosen, and select all or clear for what the search
/// shows. [busy] holds the choices as they are.
class ModelChoiceHeader extends StatelessWidget {
  const ModelChoiceHeader({
    super.key,
    required this.choice,
    required this.busy,
    required this.saving,
    required this.changed,
    this.notice,
  });

  final ModelChoice choice;
  final bool busy;

  /// Shows that a save is on its way.
  final bool saving;

  /// Called after the choices or the search change.
  final VoidCallback changed;

  /// What the last request answered, above the search.
  final Widget? notice;

  void _filter() {
    choice.filter();
    changed();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final search = choice.search;
    final chosen = choice.chosen;
    final total = choice.models.length;
    final searching = search.text.trim().isNotEmpty;
    final full = choice.full;
    final tooMany = total > maxProviderModels;
    final atLimit = tooMany && full;
    final note = chosen.isEmpty
        ? l10n.providersModelChooseOne
        : !tooMany
        ? null
        : full
        ? l10n.providersModelsAtLimit(maxProviderModels)
        : l10n.providersModelsUpTo(maxProviderModels);
    final shownChosen = choice.shown.where(chosen.contains).length;
    final above = notice;
    return Padding(
      key: choice.headerAnchor,
      padding: const EdgeInsets.only(bottom: PircSpacing.stackXs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (above != null)
            Padding(
              key: const ValueKey('provider-models-notice'),
              padding: const EdgeInsets.only(bottom: PircSpacing.stackSm),
              child: above,
            ),
          TextField(
            contextMenuBuilder: pircTextMenu,
            key: const Key('provider-model-search'),
            controller: search,
            onChanged: (_) => _filter(),
            textInputAction: TextInputAction.search,
            style: pircSearchTextStyle,
            decoration:
                pircCompactSearchDecoration(
                  context,
                  hint: l10n.providersModelSearch,
                ).copyWith(
                  suffixIcon: search.text.isEmpty
                      ? null
                      : IconButton(
                          key: const ValueKey('provider-model-search-clear'),
                          tooltip: l10n.searchClear,
                          onPressed: () {
                            search.clear();
                            _filter();
                          },
                          icon: Icon(
                            LucideIcons.x,
                            size: PircSize.iconRow,
                            color: colors['text.muted'],
                          ),
                        ),
                ),
          ),
          const SizedBox(height: PircSpacing.stackXs),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: PircSpacing.stackSm,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: PircSpacing.stackSm,
                children: [
                  Flexible(
                    child: Text(
                      l10n.providersModelsChosen(chosen.length, total),
                      style: text.bodySmall,
                    ),
                  ),
                  if (saving) const PircProgress(),
                ],
              ),
              Wrap(
                children: [
                  TextButton(
                    key: const ValueKey('provider-models-select'),
                    onPressed:
                        busy || full || shownChosen == choice.shown.length
                        ? null
                        : () {
                            choice.chooseShown();
                            changed();
                          },
                    child: Text(
                      searching
                          ? l10n.providersSelectShown
                          : l10n.providersSelectAll,
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('provider-models-clear'),
                    onPressed: busy || shownChosen == 0
                        ? null
                        : () {
                            choice.clearShown();
                            changed();
                          },
                    child: Text(
                      searching
                          ? l10n.providersClearShown
                          : l10n.providersClearAll,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (note != null)
            Semantics(
              liveRegion: atLimit,
              child: Text(
                note,
                key: const ValueKey('provider-models-note'),
                style: text.labelSmall?.copyWith(
                  color: colors[atLimit ? 'text.warning' : 'text.muted'],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The rows of the models that match the search, a sliver. [busy] holds the
/// choices as they are.
class ModelChoiceList extends StatelessWidget {
  const ModelChoiceList({
    super.key,
    required this.choice,
    required this.busy,
    required this.changed,
    this.noteFor,
    this.pricing = false,
  });

  final ModelChoice choice;
  final bool busy;
  final VoidCallback changed;

  /// What to say of a model below its name, beside its ID.
  final String? Function(String id)? noteFor;

  /// Whether a chosen model can be given a price.
  final bool pricing;

  Future<void> _price(BuildContext context, Map<String, Object?> model) async {
    final id = '${model['id']}';
    final price = await showPircSheet<ModelPrice>(
      context,
      title: AppLocalizations.of(context).providersPrice,
      useRootNavigator: true,
      builder: (_) => ModelPriceDialog(
        model: '${model['name'] ?? id}',
        cost: choice.priceOf(model),
      ),
    );
    if (price == null) return;
    choice.prices[id] = price.cost;
    changed();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    if (choice.shown.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: PircSpacing.stackLg),
          child: choice.models.isEmpty
              ? null
              : Text(
                  l10n.providersNoModelMatch,
                  textAlign: TextAlign.center,
                  style: text.bodySmall?.copyWith(color: colors['text.muted']),
                ),
        ),
      );
    }
    final byId = {for (final m in choice.models) '${m['id']}': m};
    final full = choice.full;
    return SliverList.builder(
      itemCount: choice.shown.length,
      itemBuilder: (context, index) {
        final id = choice.shown[index];
        final name = '${byId[id]!['name'] ?? id}';
        final chosen = choice.chosen.contains(id);
        final note = noteFor?.call(id);
        final cost = pricing && chosen ? choice.priceOf(byId[id]!) : null;
        final below = [
          if (name != id) id,
          ?note,
          if (cost != null) modelPriceNote(l10n, cost),
        ].join(' · ');
        final row = PircOptionRow(
          key: ValueKey('provider-model-$id'),
          label: name,
          subtitle: below.isEmpty ? null : below,
          checked: chosen,
          enabled: !busy && (chosen || !full),
          onTap: () {
            choice.toggle(id);
            changed();
          },
        );
        if (!pricing) return row;
        return Row(
          key: ValueKey('provider-model-row-$id'),
          children: [
            Expanded(child: row),
            // The room stays, so that choosing a model moves nothing.
            Visibility(
              visible: chosen,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: IconButton(
                key: ValueKey('provider-model-price-$id'),
                tooltip: l10n.providersPriceSet(name),
                onPressed: busy ? null : () => _price(context, byId[id]!),
                icon: Icon(
                  LucideIcons.tag,
                  size: PircSize.iconRow,
                  color: colors[cost == null ? 'text.muted' : 'text.primary'],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Says that a server never sends a reply's end signal. Shown only for an
/// address the user gave, on a Gateway that takes it.
class NoEndEventRow extends StatelessWidget {
  const NoEndEventRow({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    return Material(
      color: colors['surface.layer'],
      borderRadius: BorderRadius.circular(PircRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: GroupedSwitchRow(
        title: l10n.providersNoEndEvent,
        subtitle: l10n.providersNoEndEventDetail,
        wrapSubtitle: true,
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}
