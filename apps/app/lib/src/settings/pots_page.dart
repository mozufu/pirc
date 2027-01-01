import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../chat/chat_data.dart';
import '../chat/chat_list_screen.dart';
import '../chat/handover_parts.dart';
import '../chat/pot_conversation_screen.dart';
import '../chat/pot_form.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import '../format.dart';
import '../leave_guard.dart';
import '../work/composer/model_sheet.dart';
import '../work/work_data.dart';
import 'pot_domains_page.dart';
import 'settings_widgets.dart';

/// The owner's limits for all pots; read again on `pots_changed` (the
/// Gateway sends it when they change).
final potLimitsProvider = FutureProvider<PotSettings>((ref) {
  watchHint(ref, 'pots_changed');
  return PotsApi(requireApi(ref)).settings();
});

/// Every pot in full, archived ones included (models, budgets and the
/// revision Restore sends); read again on `pots_changed`.
final potListProvider = FutureProvider<List<Pot>>((ref) {
  watchHint(ref, 'pots_changed');
  return PotsApi(requireApi(ref)).list();
});

/// The model that writes the digest pots read web pages through (one for
/// all pots, with its own revision); read again on `pots_changed`.
final readerModelProvider = FutureProvider<ReaderModelSetting>((ref) {
  watchHint(ref, 'pots_changed');
  return ReaderModelApi(requireApi(ref)).get();
});

/// What all pots used in the owner-wide windows (`GET /api/usage`, the
/// `pot` actor rows): this month's money and today's tokens.
@immutable
class PotTotals {
  const PotTotals({
    this.billedMicros = 0,
    this.subscriptionMicros = 0,
    this.tokensToday = 0,
  });

  /// Money billed by API keys this month.
  final int billedMicros;

  /// Subscription use this month at API prices (an estimate).
  final int subscriptionMicros;
  final int tokensToday;

  /// This month's money as the owner-wide cap counts it: subscription use
  /// only with "show API-equivalent price" (P20).
  int moneyMicros({required bool countSubscription}) =>
      billedMicros + (countSubscription ? subscriptionMicros : 0);
}

/// Two reads, because a report's actor rows cover its whole range: the
/// 1st of this month to today, and today. Without `tz` the Gateway uses
/// its own zone, as its budget windows do. Read again on `pots_changed`.
final potTotalsProvider = FutureProvider<PotTotals>((ref) async {
  watchHint(ref, 'pots_changed');
  final usage = UsageApi(requireApi(ref));
  final now = ref.watch(clockProvider)();
  final month = await usage.usage(from: DateTime(now.year, now.month), to: now);
  final today = await usage.usage(from: now, to: now);
  Iterable<UsageRow> pots(UsageReport report) =>
      report.byActor.where((row) => row.actorKind == 'pot');
  return PotTotals(
    billedMicros: pots(month).fold(0, (sum, row) => sum + row.billedMicros),
    subscriptionMicros: pots(
      month,
    ).fold(0, (sum, row) => sum + row.subscriptionApiEquivalentMicros),
    tokensToday: pots(today).fold(0, (sum, row) => sum + row.tokens.total),
  );
});

/// The settings row of pots (E22): how many there are and this month's
/// money of all of them against the owner-wide cap; null until known.
String? potsSettingsSummary(AppLocalizations l10n, WidgetRef ref) {
  final pots = ref.watch(potsProvider).value;
  if (pots == null) return null;
  final count = l10n.settingsPotsCount(
    pots.where((pot) => pot.state != 'archived').length,
  );
  final limits = ref.watch(potLimitsProvider).value;
  final totals = ref.watch(potTotalsProvider).value;
  if (limits == null || totals == null) return count;
  final used = dollars(
    totals.moneyMicros(countSubscription: limits.countSubscriptionMoney),
  );
  final month = limits.capMoneyMonthMicros > 0
      ? l10n.settingsPotsMonth(used, dollars(limits.capMoneyMonthMicros))
      : l10n.settingsPotsMonthNoCap(used);
  return '$count · $month';
}

/// Settings → pots (E23): the totals of all pots against the owner-wide
/// caps, the caps, what happens when they are used up, how long activity
/// is kept and "show API-equivalent price" (each saved with the settings
/// revision), the reader model (with its own revision), then the pots
/// (each opens its settings, E24) and the
/// archived pots (each opens its old conversation read-only, with
/// Restore).
class PotsSettingsPage extends ConsumerStatefulWidget {
  const PotsSettingsPage({super.key});

  @override
  ConsumerState<PotsSettingsPage> createState() => _PotsSettingsPageState();
}

class _PotsSettingsPageState extends ConsumerState<PotsSettingsPage> {
  bool _saving = false;
  ShownError? _error;
  ShownError? _restoreError;
  final _restoring = <String>{};
  bool _readerSaving = false;
  bool _readerConflict = false;
  ShownError? _readerError;

  Future<void> _setApiEquivalent(PotSettings limits, bool value) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await PotsApi(
        api,
      ).updateSettings(limits.copyWith(countSubscriptionMoney: value));
    } on PircException catch (error) {
      _error = ShownError.of(
        error,
        error is ApiError && error.status == 409
            ? l10n.potsSettingsConflict
            : error.message,
      );
    }
    ref.invalidate(potLimitsProvider);
    if (mounted) setState(() => _saving = false);
  }

  /// Opens the reader model choices and saves the one picked with the
  /// setting's revision. A 409 reads the setting again and says so.
  Future<void> _pickReader(
    ReaderModelSetting setting,
    List<ModelInfo> models,
  ) async {
    final picked = await _showReaderSheet(context, setting, models);
    if (picked == null || !mounted) return;
    final current = setting.readerModel;
    final next = picked.model;
    if (current?.provider == next?.provider && current?.model == next?.model) {
      return;
    }
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _readerSaving = true;
      _readerConflict = false;
      _readerError = null;
    });
    try {
      await ReaderModelApi(api).set(next, revision: setting.revision);
    } on PircException catch (error) {
      if (error is ApiError && error.status == 409) {
        _readerConflict = true;
      } else {
        _readerError = ShownError.of(error);
      }
    }
    ref.invalidate(readerModelProvider);
    if (mounted) setState(() => _readerSaving = false);
  }

  /// The entry to the domains commands may reach, on a Gateway that keeps
  /// them.
  List<Widget> _commandDomains(AppLocalizations l10n) {
    final offered = ref.watch(
      knownCapabilitiesProvider.select(
        (capabilities) => capabilities?.supportsPotCommandDomains ?? false,
      ),
    );
    if (!offered) return const [];
    final value = ref.watch(potCommandDomainsProvider);
    final count = value.value?.domains.length;
    return [
      GroupLabel(l10n.potDomainsGroup),
      GroupedList(
        children: [
          _ValueRow(
            key: const ValueKey('pots-command-domains'),
            title: l10n.potDomainsTitle,
            value: count == null
                ? value.hasError
                      ? l10n.potsReaderModelFailed
                      : ''
                : count == 0
                ? l10n.potDomainsRowNone
                : l10n.potDomainsRowCount(count),
            onTap: () => context.push('/settings/pots/domains'),
          ),
        ],
      ),
    ];
  }

  Future<void> _restore(Pot pot) async {
    final l10n = AppLocalizations.of(context);
    final yes = await showPircConfirmSheet(
      context,
      title: l10n.potsRestoreTitle(pot.name),
      message: l10n.potsRestoreBody(pot.name),
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.potsRestoreConfirm,
      confirmKey: const ValueKey('pots-restore-confirm'),
    );
    final api = ref.read(apiProvider);
    if (!yes || api == null || !mounted) return;
    setState(() {
      _restoring.add(pot.id);
      _restoreError = null;
    });
    try {
      await PotsApi(api).restore(pot.id, revision: pot.revision);
    } on PircException catch (error) {
      _restoreError = ShownError.of(
        error,
        error is ApiError && error.status == 409
            ? l10n.potsRestoreConflict(pot.name)
            : error.message,
      );
    }
    ref.invalidate(potListProvider);
    ref.invalidate(potsProvider);
    if (mounted) setState(() => _restoring.remove(pot.id));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final limitsValue = ref.watch(potLimitsProvider);
    final listValue = ref.watch(potListProvider);
    final limits = limitsValue.value;
    final list = listValue.value;
    final readerValue = ref.watch(readerModelProvider);
    final reader = readerValue.value;
    final modelsValue = ref.watch(modelsProvider);
    final models = modelsValue.value ?? const <ModelInfo>[];
    final readerChoice = reader?.readerModel;
    final readerGone = modelGone(
      readerChoice?.provider,
      readerChoice?.model,
      readModels(modelsValue),
    );
    final actions = [
      IconButton(
        key: const ValueKey('pots-new'),
        tooltip: l10n.newPotTitle,
        onPressed: () => context.go(chatLocation(newPotKey)),
        icon: const Icon(LucideIcons.userPlus, size: PircSize.iconBar),
      ),
    ];
    SettingsPage page(List<Widget> children) => SettingsPage(
      key: const ValueKey('pots-settings'),
      title: l10n.settingsPots,
      subtitle: l10n.potsPageSubtitle,
      actions: actions,
      listKey: const ValueKey('pots-settings-scroll'),
      children: children,
    );

    if (limits == null || list == null) {
      final failed = limitsValue.hasError || listValue.hasError;
      return page([
        if (failed)
          SettingsErrorState(
            message: l10n.listFailed,
            requestId: shownRequestId(limitsValue.error ?? listValue.error),
            retryLabel: l10n.retry,
            onRetry: () {
              ref.invalidate(potLimitsProvider);
              ref.invalidate(potListProvider);
            },
          )
        else
          const SettingsLoading(),
      ]);
    }

    final active = [
      for (final pot in list)
        if (pot.state != 'archived') pot,
    ];
    final archived = [
      for (final pot in list)
        if (pot.state == 'archived') pot,
    ];
    return page([
      GroupLabel(l10n.potsTotals),
      _Totals(limits: limits),
      const SizedBox(height: 8),
      GroupedList(
        children: [
          _ValueRow(
            key: const ValueKey('pots-caps'),
            title: l10n.potsCaps,
            value: capsText(context, limits),
            onTap: () => _showLimitsSheet(
              context,
              title: l10n.potsCaps,
              builder: (start) => _CapsSheet(start: start),
            ),
          ),
          _ValueRow(
            key: const ValueKey('pots-exhausted'),
            title: l10n.potsExhausted,
            value: limits.onExhausted == 'pause_all'
                ? l10n.potsExhaustedPause
                : l10n.potsExhaustedAsk,
            onTap: () => _showLimitsSheet(
              context,
              title: l10n.potsExhausted,
              builder: (start) => _ExhaustedSheet(start: start),
            ),
          ),
          _ValueRow(
            key: const ValueKey('pots-retention'),
            title: l10n.potsRetention,
            value: l10n.potsRetentionDays(limits.activityRetentionDays),
            onTap: () => _showLimitsSheet(
              context,
              title: l10n.potsRetention,
              builder: (start) => _RetentionSheet(start: start),
            ),
          ),
          GroupedSwitchRow(
            key: const ValueKey('pots-api-equivalent'),
            title: l10n.potsApiEquivalent,
            subtitle: l10n.potsApiEquivalentDetail,
            wrapSubtitle: true,
            value: limits.countSubscriptionMoney,
            onChanged: _saving
                ? null
                : (value) => _setApiEquivalent(limits, value),
          ),
        ],
      ),
      if (_error != null)
        GroupNote(
          _error!.text,
          reference: requestReference(context, _error!.requestId),
          error: true,
          key: const ValueKey('pots-error'),
        ),
      GroupNote(
        active.any((pot) => pot.permissions.noLimits)
            ? l10n.potsCapsNoteNone
            : l10n.potsCapsNote,
      ),
      GroupLabel(l10n.potsReaderGroup),
      GroupedList(
        children: [
          _ValueRow(
            key: const ValueKey('pots-reader-model'),
            title: l10n.potsReaderModel,
            value: _readerText(l10n, models, readerGone, readerValue),
            onTap: _readerSaving
                ? null
                : reader != null
                ? () => _pickReader(reader, models)
                : readerValue.hasError
                ? () => ref.invalidate(readerModelProvider)
                : null,
          ),
        ],
      ),
      if (readerChoice != null && readerGone != null)
        GroupNote(
          goneModelNote(l10n, readerGone, readerChoice.provider, [
            readerChoice.model,
          ]),
          error: true,
        ),
      if (_readerConflict)
        GroupNote(
          l10n.potsReaderModelConflict,
          key: const ValueKey('pots-reader-conflict'),
        ),
      if (_readerError != null)
        GroupNote(
          _readerError!.text,
          reference: requestReference(context, _readerError!.requestId),
          error: true,
          key: const ValueKey('pots-reader-error'),
        ),
      GroupNote(l10n.potsReaderModelNote),
      ..._commandDomains(l10n),
      GroupLabel(l10n.settingsPotsCount(active.length)),
      if (active.isEmpty)
        GroupNote(l10n.potsNone)
      else
        GroupedList(
          children: [
            for (final pot in active)
              GroupedRow(
                key: ValueKey('pots-row-${pot.id}'),
                leading: PotAvatar(
                  pot: _summary(pot),
                  size: AvatarSize.md,
                  withStatus: true,
                  ring: colors['surface.grouped'],
                ),
                titleWidget: _NameLine(name: pot.name, intro: pot.work.intro),
                subtitle: _potLine(context, ref, pot),
                trailing: const SettingsChevron(),
                onTap: () => context.go(potSettingsLocation(pot.id)),
              ),
          ],
        ),
      if (archived.isNotEmpty) ...[
        GroupLabel(l10n.potsArchived),
        GroupedList(
          children: [
            for (final pot in archived)
              GroupedRow(
                key: ValueKey('pots-archived-${pot.id}'),
                leading: PotAvatar(pot: _summary(pot), size: AvatarSize.md),
                title: pot.name,
                subtitle: pot.updatedAt > 0
                    ? l10n.potsArchivedOn(
                        DateFormat.Md(
                          Localizations.localeOf(context).toLanguageTag(),
                        ).format(
                          DateTime.fromMillisecondsSinceEpoch(pot.updatedAt),
                        ),
                      )
                    : l10n.potsArchived,
                trailingActs: true,
                trailing: FilledButton(
                  key: ValueKey('pots-restore-${pot.id}'),
                  style: plainButtonStyle(context).copyWith(
                    minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
                    padding: const WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 14),
                    ),
                    textStyle: WidgetStatePropertyAll(
                      Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontSize: PircType.buttonSmall.size,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  onPressed: _restoring.contains(pot.id)
                      ? null
                      : () => _restore(pot),
                  child: Text(l10n.potsRestore),
                ),
                onTap: () => context.go(chatLocation(potChatKey(pot.id))),
              ),
          ],
        ),
        if (_restoreError != null)
          GroupNote(
            _restoreError!.text,
            reference: requestReference(context, _restoreError!.requestId),
            error: true,
            key: const ValueKey('pots-restore-error'),
          ),
      ],
    ]);
  }
}

PotSummary _summary(Pot pot) => PotSummary(
  id: pot.id,
  name: pot.name,
  state: pot.state,
  avatarColor: pot.profile.avatarColor,
  appearance: pot.profile.appearance,
  avatarImage: pot.profile.avatarImage,
  intro: pot.work.intro,
  status: pot.status,
);

/// "Paused · Claude Sonnet · Medium (auto) · This month $4.20 / $20".
String _potLine(BuildContext context, WidgetRef ref, Pot pot) {
  final l10n = AppLocalizations.of(context);
  final catalog = ref.watch(modelsProvider);
  final main = pot.models.main;
  final info = currentModel(
    catalog.value ?? const <ModelInfo>[],
    main.provider,
    main.model,
  );
  final gone = modelGone(main.provider, main.model, readModels(catalog));
  final model = main.model.isEmpty
      ? null
      : gone != null
      ? goneModelLabel(l10n, gone, main.model)
      : info?.name ?? main.model;
  final level = thinkingLabel(l10n, pot.models.thinking);
  // A model known to have no thinking shows no level.
  final thinks =
      info == null || info.reasoning || info.thinkingLevels.isNotEmpty;
  return [
    if (pot.state == 'paused') l10n.potPaused,
    ?model,
    if (thinks) pot.models.thinkingAuto ? l10n.potsThinkingAuto(level) : level,
    ?potBudgetLine(l10n, pot),
  ].join(' · ');
}

/// The reader model row: the chosen model, "Default (the one in use)",
/// or that no model is usable.
String _readerText(
  AppLocalizations l10n,
  List<ModelInfo> models,
  ModelGone? gone,
  AsyncValue<ReaderModelSetting> value,
) {
  final setting = value.value;
  if (setting == null) {
    return value.hasError ? l10n.potsReaderModelFailed : '–';
  }
  String name(PotModelChoice choice) =>
      currentModel(models, choice.provider, choice.model)?.name ?? choice.model;
  final effective = setting.effective;
  final chosen = setting.readerModel;
  if (chosen != null && gone != null) {
    return goneModelLabel(l10n, gone, chosen.model);
  }
  if (effective == null) return l10n.potsReaderModelNone;
  return chosen != null
      ? name(chosen)
      : l10n.potsReaderModelDefault(name(effective));
}

/// "$50 a month · 5M tokens a day", or "No limit".
String capsText(BuildContext context, PotSettings limits) {
  final l10n = AppLocalizations.of(context);
  final money = limits.capMoneyMonthMicros;
  final tokens = limits.capTokensDay;
  if (money > 0 && tokens > 0) {
    return l10n.potsCapsBoth(dollars(money), compactTokens(tokens));
  }
  if (money > 0) return l10n.potsCapsMoney(dollars(money));
  if (tokens > 0) return l10n.potsCapsTokens(compactTokens(tokens));
  return l10n.potsNoLimit;
}

/// `d-pstat`: this month's money and today's tokens of all pots, each
/// with a meter against its owner-wide cap (none when it is 0).
class _Totals extends ConsumerWidget {
  const _Totals({required this.limits});
  final PotSettings limits;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final totals = ref.watch(potTotalsProvider).value;
    final meta = TextStyle(
      fontSize: PircType.meta.size,
      height: 18 / PircType.meta.size,
      color: colors['text.muted'],
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget row(
      String key,
      String label,
      int? used,
      int cap,
      String Function(int) unit,
    ) {
      final usedText = used == null ? '–' : unit(used);
      final value = cap > 0
          ? '$usedText / ${unit(cap)}'
          : l10n.potsTotalNoCap(usedText);
      final labelBox = ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 64),
        child: Text(label, style: meta),
      );
      if (cap <= 0) {
        return Row(
          key: ValueKey(key),
          spacing: 8,
          children: [
            labelBox,
            Expanded(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: meta,
              ),
            ),
          ],
        );
      }
      return Row(
        key: ValueKey(key),
        spacing: 8,
        children: [
          labelBox,
          Expanded(
            child: Container(
              height: 6,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: colors['line.default'],
                borderRadius: BorderRadius.circular(3),
              ),
              child: FractionallySizedBox(
                widthFactor: ((used ?? 0) / cap).clamp(0.0, 1.0),
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors['text.primary'],
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ),
          ),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: meta,
            ),
          ),
        ],
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors['surface.layer'],
        borderRadius: BorderRadius.circular(PircRadius.lg),
      ),
      child: Column(
        spacing: 8,
        children: [
          row(
            'pots-total-month',
            l10n.potsTotalMonth,
            totals?.moneyMicros(
              countSubscription: limits.countSubscriptionMoney,
            ),
            limits.capMoneyMonthMicros,
            dollars,
          ),
          row(
            'pots-total-today',
            l10n.potsTotalToday,
            totals?.tokensToday,
            limits.capTokensDay,
            compactTokens,
          ),
        ],
      ),
    );
  }
}

/// A pot's name with its intro beside it in `c-meta`.
class _NameLine extends StatelessWidget {
  const _NameLine({required this.name, required this.intro});
  final String name;
  final String intro;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: name),
          if (intro.isNotEmpty)
            TextSpan(
              text: ' $intro',
              style: TextStyle(
                fontSize: PircType.caption.size,
                color: colors['text.muted'],
              ),
            ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: text.bodyMedium,
    );
  }
}

/// A row with its value at the end (`c-row-s` at 15) and a chevron. At a
/// narrow card or large text the value moves below the title instead of
/// being cut off.
class _ValueRow extends StatelessWidget {
  const _ValueRow({
    super.key,
    required this.title,
    required this.value,
    required this.onTap,
  });

  final String title;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final enabled = onTap != null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked = settingsRowStacks(context, constraints);
        final titleText = Text(
          title,
          maxLines: stacked ? null : 2,
          overflow: stacked ? null : TextOverflow.ellipsis,
          style: text.bodyMedium,
        );
        final valueText = Text(
          value,
          maxLines: stacked ? null : 1,
          overflow: stacked ? null : TextOverflow.ellipsis,
          textAlign: TextAlign.end,
          style: text.bodyMedium,
        );
        final content = ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: PircSpacing.gutterPhone,
              vertical: PircSpacing.stackSm,
            ),
            child: stacked
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: PircSpacing.stackXs,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: PircSpacing.stackMd,
                        children: [
                          Expanded(child: titleText),
                          const SettingsChevron(),
                        ],
                      ),
                      valueText,
                    ],
                  )
                : Row(
                    spacing: PircSpacing.stackMd,
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth * 0.45,
                        ),
                        child: titleText,
                      ),
                      Expanded(child: valueText),
                      const SettingsChevron(),
                    ],
                  ),
          ),
        );
        final pressable = PircPressable(
          onTap: onTap,
          shrinkOnPress: false,
          borderRadius: BorderRadius.zero,
          semanticLabel: '$title, $value',
          excludeSemantics: true,
          child: content,
        );
        return enabled ? pressable : Opacity(opacity: 0.45, child: pressable);
      },
    );
  }
}

Future<void> _showLimitsSheet(
  BuildContext context, {
  required String title,
  required Widget Function(PotSettings start) builder,
}) async {
  final container = ProviderScope.containerOf(context);
  final start = container.read(potLimitsProvider).value;
  if (start == null) return;
  await showPircSheet<void>(
    context,
    title: title,
    grouped: true,
    maxHeightRatio: 0.85,
    contentPadding: const EdgeInsets.only(top: PircSpacing.stackSm),
    builder: (context) => builder(start),
  );
}

/// A reader model choice: [model] is null for the default.
typedef _ReaderPick = ({PotModelChoice? model});

/// The reader model choices: the default, then every model the Gateway
/// serves; the current one is selected. Picking one closes the sheet.
Future<_ReaderPick?> _showReaderSheet(
  BuildContext context,
  ReaderModelSetting setting,
  List<ModelInfo> models,
) {
  final l10n = AppLocalizations.of(context);
  final chosen = setting.readerModel;
  return showModelChoiceSheet<_ReaderPick>(
    context,
    title: l10n.potsReaderModel,
    keyPrefix: 'reader-pick',
    models: models,
    current: chosen,
    onPicked: (context, model) => Navigator.pop(context, (
      model: PotModelChoice(provider: model.provider, model: model.id),
    )),
    leading: (context) => [
      RadioRow(
        key: const ValueKey('reader-default'),
        title: l10n.potsReaderModelUseDefault,
        subtitle: l10n.potsReaderModelUseDefaultDetail,
        selected: chosen == null,
        onTap: () => Navigator.pop(context, (model: null)),
      ),
    ],
    trailing: (context) => [
      if (models.isEmpty) GroupNote(l10n.potNoModels),
      GroupNote(l10n.potsReaderModelNote),
    ],
  );
}

/// Saving one of the owner-wide settings: every field goes back with the
/// revision, built from the settings as last read, so the loop guard's
/// thresholds and the other fields are kept. A 409 reads them again, keeps
/// the edit and says so; the next save sends the new revision.
abstract class _LimitsState<T extends ConsumerStatefulWidget>
    extends ConsumerState<T> {
  PotSettings get start;

  late PotSettings _base = start;
  bool _busy = false;

  /// Saved; the sheet is on its way out.
  bool _done = false;
  bool _conflict = false;
  ShownError? _error;

  /// The settings with the edit applied, or null while it is invalid.
  PotSettings? edited(PotSettings base);

  /// Why the edit cannot be saved, if it cannot.
  String? get problem => null;

  bool get changed {
    final next = edited(_base);
    return next != null &&
        next.toJson().toString() != _base.toJson().toString();
  }

  Future<void> save() async {
    final api = ref.read(apiProvider);
    final next = edited(_base);
    if (api == null || next == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final pots = PotsApi(api);
    try {
      await pots.updateSettings(next);
      ref.invalidate(potLimitsProvider);
      _done = true;
      if (mounted) Navigator.pop(context);
    } on PircException catch (error) {
      if (error is ApiError && error.status == 409) {
        try {
          _base = await pots.settings();
        } on PircException {
          // The next save is answered 409 again and reads once more.
        }
        ref.invalidate(potLimitsProvider);
        if (mounted) {
          setState(() {
            _busy = false;
            _conflict = true;
          });
        }
        return;
      }
      if (mounted) {
        setState(() {
          _busy = false;
          _conflict = false;
          _error = ShownError.of(error);
        });
      }
    }
  }

  Widget sheet({required List<Widget> children, String? note}) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final problem = this.problem;
    return LeaveGuard(
      unsaved: !_done && (changed || problem != null),
      onSave: () async {
        if (this.problem == null && !_busy) await save();
        return _done;
      },
      child: Padding(
        padding: const EdgeInsets.only(bottom: PircSpacing.stackSm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_conflict)
              Container(
                key: const ValueKey('pots-limits-conflict'),
                margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: colors['status.warningSoft'],
                  borderRadius: BorderRadius.circular(PircRadius.md),
                ),
                child: Text(
                  l10n.potsSettingsConflict,
                  style: TextStyle(
                    fontSize: PircType.meta.size,
                    height: 20 / PircType.meta.size,
                    color: colors['text.warning'],
                  ),
                ),
              ),
            if (_error != null)
              ErrorBox(
                _error!.text,
                requestId: _error!.requestId,
                key: const ValueKey('pots-limits-error'),
              ),
            ...children,
            if (problem != null)
              GroupNote(
                problem,
                error: true,
                key: const ValueKey('pots-limits-problem'),
              ),
            if (note != null) GroupNote(note),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: FilledButton(
                key: const ValueKey('pots-limits-save'),
                style: inkButtonStyle(context),
                onPressed: _busy || !changed || problem != null ? null : save,
                child: Text(l10n.save),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dollars for a field: `50`, `12.5`, `0`.
String _plainDollars(int micros) {
  final text = (micros / 1000000).toStringAsFixed(2);
  return text.replaceFirst(RegExp(r'\.?0+$'), '');
}

/// Micro-dollars of a typed amount (an empty field is 0), or null.
int? _parseDollars(String text) {
  final clean = text.trim().replaceAll(',', '').replaceFirst(r'$', '');
  if (clean.isEmpty) return 0;
  final value = double.tryParse(clean);
  if (value == null || value < 0 || !value.isFinite) return null;
  return (value * 1000000).round();
}

/// A whole number typed with or without grouping (an empty field is 0),
/// or null.
int? _parseCount(String text) {
  final clean = text.trim().replaceAll(RegExp(r'[,\s_]'), '');
  if (clean.isEmpty) return 0;
  final value = int.tryParse(clean);
  return value == null || value < 0 ? null : value;
}

/// The owner-wide caps: money a month and tokens a day; 0 is no cap.
class _CapsSheet extends ConsumerStatefulWidget {
  const _CapsSheet({required this.start});
  final PotSettings start;

  @override
  ConsumerState<_CapsSheet> createState() => _CapsSheetState();
}

class _CapsSheetState extends _LimitsState<_CapsSheet> {
  @override
  PotSettings get start => widget.start;

  late final _money = TextEditingController(
    text: _plainDollars(start.capMoneyMonthMicros),
  );
  late final _tokens = TextEditingController(text: '${start.capTokensDay}');

  @override
  void dispose() {
    _money.dispose();
    _tokens.dispose();
    super.dispose();
  }

  @override
  PotSettings? edited(PotSettings base) {
    final money = _parseDollars(_money.text);
    final tokens = _parseCount(_tokens.text);
    if (money == null || tokens == null) return null;
    return base.copyWith(capMoneyMonthMicros: money, capTokensDay: tokens);
  }

  @override
  String? get problem {
    final l10n = AppLocalizations.of(context);
    if (_parseDollars(_money.text) == null) return l10n.potsCapsMoneyInvalid;
    if (_parseCount(_tokens.text) == null) return l10n.potsCapsTokensInvalid;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return sheet(
      note: l10n.potsCapsSheetNote,
      children: [
        GroupedList(
          children: [
            FormInputRow(
              label: l10n.potsCapsMonth,
              suffix: l10n.potsCapsUsd,
              field: TextField(
                contextMenuBuilder: pircTextMenu,
                key: const ValueKey('pots-cap-money'),
                controller: _money,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() {}),
                style: formFieldStyle(context, size: PircType.input.size),
                decoration: plainField(context, '0'),
              ),
            ),
            FormInputRow(
              label: l10n.potsCapsDay,
              suffix: l10n.potsCapsTokensUnit,
              field: TextField(
                contextMenuBuilder: pircTextMenu,
                key: const ValueKey('pots-cap-tokens'),
                controller: _tokens,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                style: formFieldStyle(context, size: PircType.input.size),
                decoration: plainField(context, '0'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// What happens when an owner-wide cap is used up.
class _ExhaustedSheet extends ConsumerStatefulWidget {
  const _ExhaustedSheet({required this.start});
  final PotSettings start;

  @override
  ConsumerState<_ExhaustedSheet> createState() => _ExhaustedSheetState();
}

class _ExhaustedSheetState extends _LimitsState<_ExhaustedSheet> {
  @override
  PotSettings get start => widget.start;

  late String _choice = start.onExhausted;

  @override
  PotSettings? edited(PotSettings base) => base.copyWith(onExhausted: _choice);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return sheet(
      children: [
        GroupedList(
          children: [
            for (final (value, title, detail) in [
              ('ask', l10n.potsExhaustedAsk, l10n.potsExhaustedAskDetail),
              (
                'pause_all',
                l10n.potsExhaustedPause,
                l10n.potsExhaustedPauseDetail,
              ),
            ])
              RadioRow(
                key: ValueKey('pots-exhausted-$value'),
                title: title,
                subtitle: detail,
                selected: _choice == value,
                onTap: () => setState(() => _choice = value),
              ),
          ],
        ),
      ],
    );
  }
}

/// How long activity is kept: 1–3650 days.
class _RetentionSheet extends ConsumerStatefulWidget {
  const _RetentionSheet({required this.start});
  final PotSettings start;

  @override
  ConsumerState<_RetentionSheet> createState() => _RetentionSheetState();
}

class _RetentionSheetState extends _LimitsState<_RetentionSheet> {
  @override
  PotSettings get start => widget.start;

  late final _days = TextEditingController(
    text: '${start.activityRetentionDays}',
  );

  @override
  void dispose() {
    _days.dispose();
    super.dispose();
  }

  int? get _value {
    final days = int.tryParse(_days.text.trim());
    return days == null || days < 1 || days > 3650 ? null : days;
  }

  @override
  PotSettings? edited(PotSettings base) {
    final days = _value;
    return days == null ? null : base.copyWith(activityRetentionDays: days);
  }

  @override
  String? get problem =>
      _value == null ? AppLocalizations.of(context).potsRetentionInvalid : null;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return sheet(
      note: l10n.potsRetentionNote,
      children: [
        GroupedList(
          children: [
            FormInputRow(
              suffix: l10n.potsRetentionUnit,
              field: TextField(
                contextMenuBuilder: pircTextMenu,
                key: const ValueKey('pots-retention-days'),
                controller: _days,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() {}),
                style: formFieldStyle(context, size: PircType.input.size),
                decoration: plainField(context, '90'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
