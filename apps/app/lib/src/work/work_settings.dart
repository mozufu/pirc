import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../installed_program.dart';
import 'composer/composer_controller.dart';
import 'questions.dart';
import 'session_controller.dart';
import 'work_conversation.dart';
import 'work_data.dart';

/// The settings of one Work conversation, which outlast its messages: how
/// much the agent may do without asking.
Future<void> showWorkSettings(BuildContext context, String sessionId) =>
    showPircSheet<void>(
      context,
      title: AppLocalizations.of(context).workSettings,
      grouped: true,
      contentPadding: const EdgeInsets.only(bottom: PircSpacing.stackLg),
      builder: (_) => _WorkSettings(sessionId: sessionId),
    );

class _WorkSettings extends ConsumerWidget {
  const _WorkSettings({required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final view = ref.watch(sessionControllerProvider(sessionId));
    final state = view.state;
    if (state == null) {
      return const Padding(
        padding: EdgeInsets.all(PircSpacing.stackLg),
        child: Center(child: PircProgress(size: PircProgressSize.block)),
      );
    }
    final works = ref.watch(potWorksProvider);
    final enabled = approvalModeChangeable(
      view,
      worksLoading: works.isLoading && !works.hasValue,
      coordinated:
          ref.watch(potWorkOfSessionProvider(sessionId))?.open ?? false,
    );
    // Watched, so the composer state lasts while the sheet writes to it.
    final refused = ref.watch(
      composerProvider(sessionId).select((s) => s.error != null),
    );
    final external = installedProgramOf(state) != null;
    final current = effectiveApprovalMode(
      state.approvalMode,
      external: external,
    );
    Future<void> select(String mode) async {
      if (mode == current) return;
      if (mode == 'full-access') {
        if (!await confirmFullAccess(context) || !context.mounted) return;
      }
      unawaited(
        ref.read(composerProvider(sessionId).notifier).setApprovalMode(mode),
      );
    }

    String explanation(String mode) => switch (mode) {
      'read-only' =>
        external ? l10n.approvalAskDetail : l10n.approvalReadOnlyDetail,
      'full-access' => l10n.approvalFullAccessDetail,
      _ => l10n.approvalAutoDetail,
    };
    return Column(
      key: const ValueKey('work-settings-sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.approvalMode),
        GroupedList(
          children: [
            for (final mode in approvalModes(external: external))
              GroupedRow(
                key: ValueKey('work-approval-$mode'),
                title: approvalModeLabel(l10n, mode, external: external),
                subtitle: explanation(mode),
                wrapSubtitle: true,
                selected: current == mode,
                inMutuallyExclusiveGroup: true,
                enabled: enabled,
                onTap: () => select(mode),
              ),
          ],
        ),
        if (!enabled) GroupNote(l10n.workSettingsLocked),
        if (refused) GroupNote(l10n.commandRejected),
      ],
    );
  }
}
