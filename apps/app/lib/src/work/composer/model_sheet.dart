import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../chat/pot_form.dart' show providerLabel;
import '../../antigravity.dart';
import '../../chatgpt_plan.dart';
import '../../claude_code.dart';
import '../../installed_program.dart';
import '../../connection/data.dart';
import '../../connection/hints.dart';

/// The models the Gateway serves with its default model. Read again on every
/// (re)connect, since an updated Gateway serves another list, and after the
/// providers are changed in Settings.
final modelCatalogProvider = FutureProvider<ModelCatalog>((ref) {
  watchHint(ref, 'directory_changed');
  return ModelsApi(requireApi(ref)).catalog();
});

/// The models the Gateway serves.
final modelsProvider = FutureProvider<List<ModelInfo>>(
  (ref) async => (await ref.watch(modelCatalogProvider.future)).models,
);

/// What a chosen model is checked against: null until the list has been read
/// and after a read of it failed, when nothing is said about any model.
T? readModels<T>(AsyncValue<T> models) => models.hasError ? null : models.value;

/// "Unavailable: claude-opus-5", or "Not connected: gpt-5.5" when nothing of
/// its provider is served.
String goneModelLabel(AppLocalizations l10n, ModelGone gone, String model) =>
    gone == ModelGone.providerOff
    ? l10n.modelNotConnected(model)
    : l10n.modelNoLongerAvailable(model);

/// Why [models] of [provider] are gone, and what to do about it. It names
/// them: a page can have several, and a narrow row cuts a name off.
String goneModelNote(
  AppLocalizations l10n,
  ModelGone gone,
  String provider,
  Iterable<String> models,
) {
  final names = models.toSet().join(l10n.potListSeparator);
  return switch (gone) {
    ModelGone.signInRemoved => l10n.modelSignInRemoved(names),
    ModelGone.dropped => l10n.modelDropped(names),
    ModelGone.providerOff => l10n.modelProviderOff(
      providerLabel(l10n, provider),
      names,
    ),
  };
}

/// One note for each reason models are gone, naming all it applies to.
List<String> goneModelNotes(
  AppLocalizations l10n,
  Iterable<({ModelGone why, String provider, String model})> gone,
) {
  final reasons = <(ModelGone, String), List<String>>{};
  for (final (:why, :provider, :model) in gone) {
    // Only a missing provider is named, so only it tells two notes apart.
    final named = why == ModelGone.providerOff
        ? providerLabel(l10n, provider)
        : '';
    reasons.putIfAbsent((why, named), () => []).add(model);
  }
  return [
    for (final MapEntry(key: (why, provider), value: models) in reasons.entries)
      goneModelNote(l10n, why, provider, models),
  ];
}

/// Thinking levels in order.
const thinkingOrder = [
  'off',
  'minimal',
  'low',
  'medium',
  'high',
  'xhigh',
  'max',
];

/// The thinking levels [model] accepts, lowest first (the settled M7 rule).
List<String> thinkingLevelsFor(ModelInfo? model) => [
  for (final level in thinkingOrder)
    if (level != 'off' && (model?.thinkingLevels.contains(level) ?? false))
      level,
];

/// [current] fitted to [levels]: the level itself when it is accepted, else
/// the nearest lower one, else the lowest. `off` means no thinking, so it
/// takes the first accepted level (as the pot forms do).
String fitThinkingToLevels(String current, List<String> levels) {
  final known = [
    for (final level in thinkingOrder)
      if (level != 'off' && levels.contains(level)) level,
  ];
  if (known.isEmpty) return 'off';
  if (known.contains(current)) return current;
  final rank = thinkingOrder.indexOf(current == 'off' ? 'medium' : current);
  String? best;
  for (final level in known) {
    if (thinkingOrder.indexOf(level) <= rank) best = level;
  }
  return best ?? known.first;
}

String thinkingLabel(AppLocalizations l10n, String? level) => switch (level) {
  'off' => l10n.thinkingOff,
  'minimal' => l10n.thinkingMinimal,
  'low' => l10n.thinkingLow,
  'medium' => l10n.thinkingMedium,
  'high' => l10n.thinkingHigh,
  'xhigh' => l10n.thinkingXhigh,
  'max' => l10n.thinkingMax,
  _ => l10n.thinkingDefault,
};

/// The current model of [models] by provider and ID.
ModelInfo? currentModel(List<ModelInfo> models, String? provider, String? id) {
  for (final model in models) {
    if (model.id == id && (provider == null || model.provider == provider)) {
      return model;
    }
  }
  return null;
}

/// C option 3: two rows, "Model" and "Thinking", each opening its list. A
/// model without thinking disables the Thinking row.
///
/// [programNode] is the node of a new Work conversation: the list then ends
/// with the "Claude Code" and "Antigravity" groups when that node may run
/// them. No other picker passes it. Neither has a thinking row.
Future<void> showModelSheet(
  BuildContext context, {
  required String? provider,
  required String? modelId,
  required String? thinking,
  required ValueChanged<ModelInfo> onModel,
  required ValueChanged<String> onThinking,
  String? programNode,
}) => showPircSheet<void>(
  context,
  showCloseButton: false,
  maxHeightRatio: 0.8,
  contentPadding: const EdgeInsets.only(bottom: PircSpacing.stackSm),
  builder: (context) => _ModelSheet(
    provider: provider,
    modelId: modelId,
    thinking: thinking,
    onModel: onModel,
    onThinking: onThinking,
    programNode: programNode,
  ),
);

class _ModelSheet extends ConsumerStatefulWidget {
  const _ModelSheet({
    required this.provider,
    required this.modelId,
    required this.thinking,
    required this.onModel,
    required this.onThinking,
    this.programNode,
  });

  final String? programNode;
  final String? provider;
  final String? modelId;
  final String? thinking;
  final ValueChanged<ModelInfo> onModel;
  final ValueChanged<String> onThinking;

  @override
  ConsumerState<_ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends ConsumerState<_ModelSheet> {
  String? _open;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final models = ref.watch(modelsProvider);
    final list = models.value ?? const <ModelInfo>[];
    // Without a choice the Gateway's default model answers.
    final fallback = ref.watch(modelCatalogProvider).value?.defaultModel;
    final current = widget.modelId == null
        ? currentModel(list, fallback?.provider, fallback?.id)
        : currentModel(list, widget.provider, widget.modelId);
    final levels = thinkingLevelsFor(current);
    final thinkingEnabled = levels.isNotEmpty;
    final modelId = widget.modelId;
    final provider = widget.provider;
    final gone = modelGone(provider, modelId, readModels(models));
    final program = installedProgramName(provider, modelId);
    final answering = modelId != null
        ? provider ?? current?.provider
        : fallback?.provider;
    final node = widget.programNode;
    final offered = node != null && ref.watch(claudeCodeOfferedProvider(node));
    final antigravity =
        node != null && ref.watch(antigravityOfferedProvider(node));
    Widget check(bool on) => on
        ? Icon(LucideIcons.check, color: colors['accent.default'])
        : const SizedBox(width: 24);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: Text(l10n.modelRow),
          subtitle: Text(
            program ??
                (gone != null && modelId != null
                    ? goneModelLabel(l10n, gone, modelId)
                    : modelId == null
                    ? l10n.modelDefault
                    : current?.name ?? modelId),
          ),
          trailing: Icon(
            _open == 'model' ? LucideIcons.chevronUp : LucideIcons.chevronDown,
          ),
          onTap: () =>
              setState(() => _open = _open == 'model' ? null : 'model'),
        ),
        if (gone != null && provider != null && modelId != null)
          GroupNote(
            goneModelNote(l10n, gone, provider, [modelId]),
            error: true,
            // In line with the sheet's rows rather than a grouped list.
            padding: const EdgeInsets.fromLTRB(16, 0, 24, 8),
          ),
        if (gone == null && answering == chatGptPlanProvider)
          const ChatGptPlanNote(padding: EdgeInsets.fromLTRB(16, 0, 12, 0)),
        if (_open == 'model') ...[
          if (models.isLoading && list.isEmpty)
            Center(
              child: PircProgress(
                size: PircProgressSize.block,
                semanticLabel: l10n.potModelsLoading,
              ),
            )
          else
            for (final model in list)
              ListTile(
                contentPadding: const EdgeInsets.only(left: 32, right: 16),
                title: Text(model.name),
                subtitle: Text(providerLabel(l10n, model.provider)),
                trailing: check(modelId != null && identical(model, current)),
                onTap: () {
                  Navigator.pop(context);
                  widget.onModel(model);
                },
              ),
          if (offered) ...[
            const GroupLabel(claudeCodeName),
            ListTile(
              key: const ValueKey('claude-code-model'),
              contentPadding: const EdgeInsets.only(left: 32, right: 16),
              title: Text(l10n.claudeCodeOwnModel),
              subtitle: Text(l10n.claudeCodeRunsOn(node)),
              trailing: check(program == claudeCodeName),
              onTap: () {
                Navigator.pop(context);
                widget.onModel(claudeCodeModelInfo);
              },
            ),
          ],
          if (antigravity) ...[
            const GroupLabel(antigravityName),
            ListTile(
              key: const ValueKey('antigravity-model'),
              contentPadding: const EdgeInsets.only(left: 32, right: 16),
              title: Text(l10n.claudeCodeOwnModel),
              subtitle: Text(l10n.claudeCodeRunsOn(node)),
              trailing: check(program == antigravityName),
              onTap: () {
                Navigator.pop(context);
                widget.onModel(antigravityModelInfo);
              },
            ),
          ],
        ],
        if (program == null)
          ListTile(
            enabled: thinkingEnabled,
            title: Text(l10n.thinkingRow),
            subtitle: Text(
              thinkingEnabled
                  ? thinkingLabel(l10n, widget.thinking)
                  : l10n.thinkingUnsupported,
            ),
            trailing: Icon(
              _open == 'thinking'
                  ? LucideIcons.chevronUp
                  : LucideIcons.chevronDown,
            ),
            onTap: () =>
                setState(() => _open = _open == 'thinking' ? null : 'thinking'),
          ),
        if (program == null && _open == 'thinking' && thinkingEnabled)
          for (final level in levels)
            ListTile(
              contentPadding: const EdgeInsets.only(left: 32, right: 16),
              title: Text(thinkingLabel(l10n, level)),
              trailing: check(level == widget.thinking),
              onTap: () {
                Navigator.pop(context);
                widget.onThinking(level);
              },
            ),
      ],
    );
  }
}
