import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../settings/settings_widgets.dart';
import 'diagnostic_export.dart';
import 'diagnostic_saver.dart';
import 'diagnostics.dart';

/// Settings → About and updates → Diagnostics: saves the record of what
/// happened on this device as one file, or clears it.
class DiagnosticsGroup extends ConsumerStatefulWidget {
  const DiagnosticsGroup({super.key});

  @override
  ConsumerState<DiagnosticsGroup> createState() => _DiagnosticsGroupState();
}

class _DiagnosticsGroupState extends ConsumerState<DiagnosticsGroup> {
  var _saving = false;
  var _failed = false;

  Future<void> _export() async {
    if (_saving) return;
    final l10n = AppLocalizations.of(context);
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final export = await ref.read(diagnosticExportProvider)();
      final result = await ref.read(diagnosticSaverProvider)(
        export,
        origin: origin,
      );
      if (mounted && result.savedName != null) {
        showPircToast(context, l10n.diagnosticsSaved(result.savedName!));
      }
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clear() async {
    final l10n = AppLocalizations.of(context);
    final sure = await showPircConfirmSheet(
      context,
      title: l10n.diagnosticsClearTitle,
      message: l10n.diagnosticsClearBody,
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.diagnosticsClear,
      confirmKey: const Key('diagnostics-clear-confirm'),
      danger: true,
    );
    if (!sure || !mounted) return;
    setState(() => _failed = false);
    await ref.read(diagnosticsProvider).clear();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final record = ref.watch(diagnosticsProvider).record;
    return ValueListenableBuilder(
      valueListenable: record.hasEvents,
      builder: (context, hasEvents, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GroupLabel(l10n.diagnosticsTitle),
          if (_failed)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: PircInlineNotice(
                key: const ValueKey('diagnostics-error'),
                text: l10n.diagnosticsExportFailed,
                actionLabel: l10n.retry,
                actionKey: const ValueKey('diagnostics-retry'),
                onAction: _saving ? null : () => unawaited(_export()),
              ),
            ),
          GroupedList(
            children: [
              if (!hasEvents)
                GroupedRow(
                  key: const Key('diagnostics-empty'),
                  titleWidget: Text(
                    l10n.diagnosticsEmpty,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              GroupedRow(
                key: const Key('diagnostics-export'),
                enabled: hasEvents && !_saving,
                leading: const SettingsLeadingIcon(LucideIcons.download),
                title: l10n.diagnosticsExport,
                trailing: _saving
                    ? const PircProgress(size: PircProgressSize.inline)
                    : null,
                onTap: () => unawaited(_export()),
              ),
              GroupedRow(
                key: const Key('diagnostics-clear'),
                enabled: hasEvents && !_saving,
                leading: SettingsLeadingIcon(
                  LucideIcons.trash2,
                  color: colors['status.danger'],
                ),
                title: l10n.diagnosticsClear,
                titleColor: colors['status.danger'],
                onTap: () => unawaited(_clear()),
              ),
            ],
          ),
          SettingsNote(l10n.diagnosticsNote),
        ],
      ),
    );
  }
}
