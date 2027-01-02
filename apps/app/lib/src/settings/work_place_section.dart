import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import '../work/host_folders.dart';
import '../work/new_conversation/standalone.dart';
import 'settings_widgets.dart';

final _placeProvider = FutureProvider.autoDispose.family<WorkPlace, String>(
  (ref, nodeId) => DirectoryApi(requireApi(ref)).workPlace(nodeId),
);

/// Where each host makes the folders of standalone Work (P90). Nothing is
/// shown while no host has such Work.
class WorkPlaceSection extends ConsumerWidget {
  const WorkPlaceSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hosts = ref.watch(standaloneChoicesProvider);
    if (hosts.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Column(
      key: const ValueKey('work-place-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.workPlaceTitle),
        GroupedList(
          children: [
            for (final host in hosts)
              _HostRow(nodeId: host.workspace.nodeId, offline: host.offline),
          ],
        ),
        GroupNote(l10n.workPlaceNote),
      ],
    );
  }
}

class _HostRow extends ConsumerWidget {
  const _HostRow({required this.nodeId, required this.offline});

  final String nodeId;
  final bool offline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final key = ValueKey('work-place-$nodeId');
    if (offline) {
      return GroupedRow(
        key: key,
        title: nodeId,
        subtitle: l10n.workPlaceOffline,
        enabled: false,
      );
    }
    final colors = PircColorTokens.of(context);
    final place = ref.watch(_placeProvider(nodeId));
    final shown = place.value;
    if (shown == null) {
      final failed = place.hasError && !place.isLoading;
      return GroupedRow(
        key: key,
        title: nodeId,
        subtitle: failed ? '${l10n.listFailed} ${l10n.retry}' : null,
        trailing: failed
            ? null
            : const PircProgress(size: PircProgressSize.inline),
        onTap: failed ? () => ref.invalidate(_placeProvider(nodeId)) : null,
      );
    }
    return GroupedRow(
      key: key,
      title: nodeId,
      subtitle: shown.missing ? null : shown.display,
      wrapSubtitle: true,
      subtitleWidget: shown.missing
          ? Text(
              '${shown.display}\n${l10n.workPlaceMissing}',
              style: TextStyle(color: colors['text.warning']),
            )
          : null,
      trailing: const SettingsChevron(),
      onTap: () async {
        final changed = await showPircDialog<bool>(
          form: true,
          context: context,
          builder: (_) => _PlaceDialog(nodeId: nodeId, place: shown),
        );
        if (changed ?? false) ref.invalidate(_placeProvider(nodeId));
      },
    );
  }
}

class _PlaceDialog extends ConsumerStatefulWidget {
  const _PlaceDialog({required this.nodeId, required this.place});

  final String nodeId;
  final WorkPlace place;

  @override
  ConsumerState<_PlaceDialog> createState() => _PlaceDialogState();
}

class _PlaceDialogState extends ConsumerState<_PlaceDialog> {
  late final _path = TextEditingController(text: widget.place.display);
  ShownError? _error;
  bool _busy = false;

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final path = _path.text.trim();
    try {
      await DirectoryApi(ref.read(apiProvider)!).setWorkPlace(
        widget.nodeId,
        path == widget.place.usualDisplay ? null : path,
      );
      if (!mounted) return;
      PircHaptics.light(context);
      Navigator.pop(context, true);
    } on PircException catch (error) {
      if (!mounted) return;
      PircHaptics.light(context);
      setState(() => _error = ShownError.of(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final path = _path.text.trim();
    final usual = widget.place.usualDisplay;
    return PircFormDialog(
      key: const ValueKey('work-place-form'),
      title: l10n.workPlaceFolder(widget.nodeId),
      cancelLabel: l10n.cancel,
      saveLabel: l10n.save,
      cancelKey: const ValueKey('work-place-cancel'),
      saveKey: const ValueKey('work-place-save'),
      onCancel: () => Navigator.pop(context),
      onSave: path.isEmpty || path == widget.place.display || _busy
          ? null
          : _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackMd,
        children: [
          HostPathField(
            fieldKey: const ValueKey('work-place-path'),
            controller: _path,
            nodeId: widget.nodeId,
            label: l10n.envFolderPath,
            forProject: true,
            onChanged: () => setState(() {}),
          ),
          if (path != usual)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const ValueKey('work-place-usual'),
                onPressed: () => setState(() => _path.text = usual),
                child: Text(l10n.workPlaceUsual(usual)),
              ),
            ),
          Text(
            l10n.workPlaceNote,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors['text.muted']),
          ),
          if (_error case final error?)
            Semantics(
              liveRegion: true,
              child: Text(
                error.text,
                key: const ValueKey('work-place-error'),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors['status.danger']),
              ),
            ),
          ...requestIdLines(_error?.requestId),
        ],
      ),
    );
  }
}
