import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import 'settings_widgets.dart';

/// Whether the Gateway keeps the share of the context window to compact at.
final _supportedProvider = Provider<bool>(
  (ref) => ref.watch(
    knownCapabilitiesProvider.select(
      (capabilities) => capabilities?.supportsCompactionPercent ?? false,
    ),
  ),
);

/// The saved share, in percent; null when the Gateway's answer holds none.
final compactionPercentProvider = FutureProvider.autoDispose<int?>(
  (ref) => AgentPreferencesApi(requireApi(ref)).compactionPercent(),
);

/// Settings → Model providers, below the default model: how full a model's
/// context window gets before a conversation is compacted. One setting for
/// every conversation, node and device, kept by the Gateway; nothing is shown
/// for a Gateway without it.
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
  int? _wanted;
  bool _saving = false;
  String? _failure;
  bool _failureUnknown = false;

  void _release(int percent) {
    final unchanged =
        !_saving && percent == ref.read(compactionPercentProvider).value;
    setState(() {
      _dragged = null;
      if (unchanged) return;
      _wanted = percent;
      _failure = null;
    });
    if (!unchanged && !_saving) _save();
  }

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
    int? sent;
    while (_wanted != null && _wanted != sent) {
      // A value let go while another is on its way is sent after it, also
      // when the page has been left by then.
      while (_wanted != null && _wanted != sent) {
        sent = _wanted;
        try {
          await preferences.setCompactionPercent(sent!);
        } on PircException catch (error) {
          if (!mounted) return;
          _report(error);
          _wanted = sent = null;
        }
      }
      if (!mounted) return;
      ref.invalidate(compactionPercentProvider);
      try {
        await ref.read(compactionPercentProvider.future);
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
      _failure = _failureUnknown
          ? l10n.compactionPercentUnknown
          : l10n.compactionPercentSaveFailed;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(_supportedProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final saved = ref.watch(compactionPercentProvider);
    final online =
        ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    final shown = _dragged ?? _wanted ?? saved.value;
    final failed = !saved.isLoading && (saved.hasError || shown == null);
    final Widget row;
    if (failed) {
      row = SettingsControlRow(
        title: l10n.compactionPercent,
        control: TextButton(
          key: const ValueKey('compaction-percent-retry'),
          onPressed: online
              ? () => ref.invalidate(compactionPercentProvider)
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
        percent: shown,
        saving: _saving,
        onChanged: online
            ? (percent) => setState(() => _dragged = percent)
            : null,
        onChangeEnd: _release,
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
              text: _failure!,
            ),
          ),
      ],
    );
  }
}

/// The title and the value over a slider with a stop for every choice, in the
/// theme's slider style.
class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.percent,
    required this.saving,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final int percent;
  final bool saving;

  /// Null while the setting cannot be changed.
  final ValueChanged<int>? onChanged;
  final ValueChanged<int> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    const min = AgentPreferencesApi.compactionPercentMin;
    const max = AgentPreferencesApi.compactionPercentMax;
    const step = AgentPreferencesApi.compactionPercentStep;
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final changed = onChanged;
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
                    l10n.compactionPercentValue(percent),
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
                child: Slider(
                  key: const ValueKey('compaction-percent'),
                  // A newer Gateway may hold a value outside the range.
                  value: percent.clamp(min, max).toDouble(),
                  min: min.toDouble(),
                  max: max.toDouble(),
                  divisions: (max - min) ~/ step,
                  // No bubble while dragging: the row shows the value.
                  semanticFormatterCallback: (value) =>
                      l10n.compactionPercentValue(value.round()),
                  onChanged: changed == null
                      ? null
                      : (value) => changed(value.round()),
                  onChangeEnd: (value) => onChangeEnd(value.round()),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
