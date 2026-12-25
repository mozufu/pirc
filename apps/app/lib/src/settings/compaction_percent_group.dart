import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import '../work/composer/model_sheet.dart' show modelCatalogProvider;
import 'settings_widgets.dart';

/// Whether the Gateway keeps the share of the context window to compact at.
final _supportedProvider = Provider<bool>(
  (ref) => ref.watch(
    knownCapabilitiesProvider.select(
      (capabilities) => capabilities?.supportsCompactionPercent ?? false,
    ),
  ),
);

/// The saved choice; null when the Gateway's answer holds none.
final compactionPointProvider = FutureProvider.autoDispose<CompactionPoint?>(
  (ref) => AgentPreferencesApi(requireApi(ref)).compactionPoint(),
);

/// The Gateway's default model, whose window the row counts tokens of; null
/// while it is not known, or when its window is not.
final _modelProvider = Provider.autoDispose<ModelInfo?>((ref) {
  final catalog = ref.watch(modelCatalogProvider).value;
  final chosen = catalog?.defaultModel;
  if (catalog == null || chosen == null) return null;
  for (final model in catalog.models) {
    if (model.provider == chosen.provider && model.id == chosen.id) {
      return (model.contextWindow ?? 0) > 0 ? model : null;
    }
  }
  return null;
});

/// Settings → Model providers, below the default model: how full a model's
/// context window gets before a conversation is compacted. One setting for
/// every conversation, node and device, kept by the Gateway; nothing is shown
/// for a Gateway without it. Until the owner moves the slider it is automatic,
/// which is another share for a model with a very large window.
///
/// A change is saved when the slider is let go (each arrow key press counts),
/// one request at a time.
class CompactionPercentGroup extends ConsumerStatefulWidget {
  const CompactionPercentGroup({super.key});

  @override
  ConsumerState<CompactionPercentGroup> createState() =>
      _CompactionPercentGroupState();
}

class _CompactionPercentGroupState
    extends ConsumerState<CompactionPercentGroup> {
  /// The value under the pointer, not yet let go.
  int? _dragged;

  /// The value let go last, until the Gateway's answer is read again.
  CompactionPoint? _wanted;
  bool _saving = false;
  ShownError? _failure;
  bool _failureUnknown = false;

  void _release(int percent) {
    final saved = ref.read(compactionPointProvider).value;
    // Back on the stop where automatic is shown, it stays automatic.
    final from = saved?.percent ?? _stop(_automaticPercent());
    if (!_saving && percent == from) {
      setState(() => _dragged = null);
    } else {
      _choose(CompactionPoint(percent));
    }
  }

  void _choose(CompactionPoint point) {
    setState(() {
      _dragged = null;
      _wanted = point;
      _failure = null;
    });
    if (!_saving) _save();
  }

  int _automaticPercent() => const CompactionPoint.automatic().percentOf(
    ref.read(_modelProvider)?.contextWindow ?? 0,
  );

  /// Saves what was let go last, then shows what the Gateway has, whatever
  /// happened to the request.
  Future<void> _save() async {
    final api = ref.read(apiProvider);
    if (api == null) {
      setState(() => _wanted = null);
      return;
    }
    setState(() => _saving = true);
    final preferences = AgentPreferencesApi(api);
    CompactionPoint? sent;
    while (_wanted != null && _wanted != sent) {
      // A value let go while another is on its way is sent after it, also
      // when the page has been left by then.
      while (_wanted != null && _wanted != sent) {
        sent = _wanted;
        try {
          await preferences.setCompactionPoint(sent!);
        } on PircException catch (error) {
          if (!mounted) return;
          _report(error);
          _wanted = sent = null;
        }
      }
      if (!mounted) return;
      ref.invalidate(compactionPointProvider);
      try {
        await ref.read(compactionPointProvider.future);
      } catch (_) {
        // The row shows that it could not be read.
      }
      if (!mounted) return;
    }
    setState(() {
      _saving = false;
      _wanted = null;
    });
  }

  void _report(PircException error) {
    if (ref.read(connectionProvider.notifier).report(error) || !mounted) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _failureUnknown = error is TransportException;
      _failure = ShownError.of(
        error,
        _failureUnknown
            ? l10n.compactionPercentUnknown
            : l10n.compactionPercentSaveFailed,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(_supportedProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final saved = ref.watch(compactionPointProvider);
    final model = ref.watch(_modelProvider);
    final online =
        ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    final dragged = _dragged;
    final shown = dragged != null
        ? CompactionPoint(dragged)
        : _wanted ?? saved.value;
    final failed = !saved.isLoading && (saved.hasError || shown == null);
    final Widget row;
    if (failed) {
      row = SettingsControlRow(
        title: l10n.compactionPercent,
        control: TextButton(
          key: const ValueKey('compaction-percent-retry'),
          onPressed: online
              ? () => ref.invalidate(compactionPointProvider)
              : null,
          child: Text(l10n.retry),
        ),
      );
    } else if (shown == null) {
      row = SettingsControlRow(
        title: l10n.compactionPercent,
        control: PircProgress(
          size: PircProgressSize.inline,
          semanticLabel: l10n.compactionPercentLoading,
        ),
      );
    } else {
      row = _SliderRow(
        point: shown,
        model: model,
        saving: _saving,
        onChanged: online
            ? (percent) => setState(() => _dragged = percent)
            : null,
        onChangeEnd: _release,
        onAutomatic: online
            ? () => _choose(const CompactionPoint.automatic())
            : null,
      );
    }
    return Column(
      key: const ValueKey('compaction-percent-group'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.compactionGroup),
        GroupedList(children: [row]),
        GroupNote(
          failed
              ? l10n.compactionPercentLoadFailed
              : online
              ? l10n.compactionPercentNote
              : l10n.compactionPercentOffline,
        ),
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              PircSpacing.gutterPhone,
              PircSpacing.stackMd,
              PircSpacing.gutterPhone,
              0,
            ),
            child: PircInlineNotice(
              key: const ValueKey('compaction-percent-error'),
              tone: _failureUnknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.text,
              reference: requestReference(context, _failure!.requestId),
            ),
          ),
      ],
    );
  }
}

/// The slider's stop nearest to [percent].
int _stop(int percent) {
  const min = AgentPreferencesApi.compactionPercentMin;
  const max = AgentPreferencesApi.compactionPercentMax;
  const step = AgentPreferencesApi.compactionPercentStep;
  return min + ((percent.clamp(min, max) - min) / step).round() * step;
}

/// The title and the value over a slider with a stop for every choice, in the
/// theme's slider style, and below it what the value comes to in tokens.
class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.point,
    required this.model,
    required this.saving,
    required this.onChanged,
    required this.onChangeEnd,
    required this.onAutomatic,
  });

  final CompactionPoint point;

  /// The model to count tokens for; null when none is known.
  final ModelInfo? model;
  final bool saving;

  /// Null while the setting cannot be changed.
  final ValueChanged<int>? onChanged;
  final ValueChanged<int> onChangeEnd;
  final VoidCallback? onAutomatic;

  @override
  Widget build(BuildContext context) {
    const min = AgentPreferencesApi.compactionPercentMin;
    const max = AgentPreferencesApi.compactionPercentMax;
    const step = AgentPreferencesApi.compactionPercentStep;
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final changed = onChanged;
    final model = this.model;
    final window = model?.contextWindow;
    final automatic = point.percent == null;
    final percent = point.percentOf(window ?? 0);
    final value = !automatic
        ? l10n.compactionPercentValue(percent)
        : window == null
        ? l10n.compactionPercentAutomaticUnknown
        : l10n.compactionPercentAutomatic(percent);
    final stop = _stop(percent);
    return Padding(
      padding: const EdgeInsets.only(
        top: PircSpacing.stackMd,
        bottom: PircSpacing.stackXs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: PircSpacing.gutterPhone,
            ),
            child: Row(
              spacing: PircSpacing.stackMd,
              children: [
                // The slider carries the title and the value for a screen
                // reader.
                Expanded(
                  child: ExcludeSemantics(
                    child: Text(l10n.compactionPercent, style: text.bodyMedium),
                  ),
                ),
                if (saving)
                  Semantics(
                    container: true,
                    child: PircProgress(
                      size: PircProgressSize.inline,
                      semanticLabel: l10n.compactionPercentSaving,
                    ),
                  ),
                ExcludeSemantics(
                  child: Text(
                    value,
                    key: const ValueKey('compaction-percent-value'),
                    style: text.bodyMedium?.copyWith(
                      color: colors['text.secondary'],
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            // The thumb's ends line up with the title and the value.
            padding: const EdgeInsets.symmetric(
              horizontal:
                  PircSpacing.gutterPhone -
                  (PircSize.sliderOverlayRadius - PircSize.sliderThumbRadius),
            ),
            child: MergeSemantics(
              child: Semantics(
                label: l10n.compactionPercent,
                // No dots for the stops: the value shows them.
                child: SliderTheme(
                  data: SliderTheme.of(
                    context,
                  ).copyWith(tickMarkShape: SliderTickMarkShape.noTickMark),
                  child: Slider(
                    key: const ValueKey('compaction-percent'),
                    // Automatic can lie between two stops, and a newer Gateway
                    // may hold a value outside the range.
                    value: stop.toDouble(),
                    min: min.toDouble(),
                    max: max.toDouble(),
                    divisions: (max - min) ~/ step,
                    // No bubble while dragging: the row shows the value.
                    semanticFormatterCallback: (position) =>
                        position.round() == stop
                        ? value
                        : l10n.compactionPercentValue(position.round()),
                    onChanged: changed == null
                        ? null
                        : (value) => changed(value.round()),
                    onChangeEnd: (value) => onChangeEnd(value.round()),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: PircSpacing.gutterPhone,
            ),
            child: Text(
              model == null || window == null
                  ? l10n.compactionPercentNoModel
                  : l10n.compactionPercentTokens(
                      point.tokensOf(window),
                      model.name,
                      window,
                    ),
              key: const ValueKey('compaction-percent-tokens'),
              style: text.bodySmall?.copyWith(
                color: colors['text.secondary'],
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          if (!automatic)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: PircSpacing.stackXs,
                ),
                child: TextButton(
                  key: const ValueKey('compaction-percent-automatic'),
                  onPressed: onAutomatic,
                  child: Text(l10n.compactionPercentUseAutomatic),
                ),
              ),
            )
          else
            const SizedBox(height: PircSpacing.stackMd),
        ],
      ),
    );
  }
}
