import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../installed_program.dart';
import '../session_controller.dart';
import '../work_settings.dart';
import 'browser_panel.dart';
import 'checkpoints_panel.dart';
import 'context_panel.dart';
import 'files_panel.dart';
import 'git_panel.dart';
import 'tasks_panel.dart';
import 'terminal_panel.dart';

enum PanelSection {
  files,
  git,
  terminal,
  tasks,
  browser,
  context,
  checkpoints;

  static PanelSection? parse(String name) =>
      values.where((s) => s.name == name).firstOrNull;
}

/// The `side` value that opens [section] beside the conversation.
String panelSide(PanelSection section) => 'panel:${section.name}';

/// The work panels: five tabs, then "More" for Context and Checkpoints
/// (default F). A panel loads when it opens and again when a
/// `panel_changed` names its section.
///
/// A Claude Code conversation has no pirc tasks, browser or context to show:
/// it gets Files, Git, Terminal and Checkpoints.
class PanelContainer extends ConsumerWidget {
  const PanelContainer({
    super.key,
    required this.sessionId,
    required this.section,
    required this.onSelect,
    required this.onClose,
  });

  final String sessionId;
  final PanelSection section;
  final ValueChanged<PanelSection> onSelect;
  final VoidCallback onClose;

  static const _withoutPirc = {
    PanelSection.tasks,
    PanelSection.browser,
    PanelSection.context,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // An installed program has none of pirc's tasks, browser or context.
    final external = ref.watch(
      sessionControllerProvider(
        sessionId,
      ).select((view) => installedProgramOf(view.state) != null),
    );
    // A link to a hidden panel opens Files.
    final shown = external && _withoutPirc.contains(section)
        ? PanelSection.files
        : section;
    final checkpoints = PanelTab(
      PanelSection.checkpoints,
      LucideIcons.history,
      l10n.panelCheckpoints,
    );
    return Scaffold(
      appBar: PircTopBar.appBar(
        leading: IconButton(
          tooltip: l10n.close,
          icon: const Icon(LucideIcons.x),
          onPressed: onClose,
        ),
        title: l10n.panelsTitle,
        actions: [
          IconButton(
            key: const ValueKey('work-settings'),
            tooltip: l10n.workSettings,
            icon: const Icon(LucideIcons.settings2),
            onPressed: () => showWorkSettings(context, sessionId),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PanelTabs<PanelSection>(
            selected: shown,
            onSelected: onSelect,
            moreLabel: l10n.panelMore,
            moreIcon: LucideIcons.ellipsis,
            tabs: [
              PanelTab(PanelSection.files, LucideIcons.folder, l10n.panelFiles),
              PanelTab(PanelSection.git, LucideIcons.gitBranch, l10n.panelGit),
              PanelTab(
                PanelSection.terminal,
                LucideIcons.squareTerminal,
                l10n.panelTerminal,
              ),
              if (external)
                checkpoints
              else ...[
                PanelTab(
                  PanelSection.tasks,
                  LucideIcons.listChecks,
                  l10n.panelTasks,
                ),
                PanelTab(
                  PanelSection.browser,
                  LucideIcons.globe,
                  l10n.panelBrowser,
                ),
              ],
            ],
            more: [
              if (!external) ...[
                PanelTab(
                  PanelSection.context,
                  LucideIcons.gauge,
                  l10n.panelContext,
                ),
                checkpoints,
              ],
            ],
          ),
          Expanded(
            child: KeyedSubtree(
              key: ValueKey(shown),
              child: switch (shown) {
                PanelSection.files => FilesPanel(sessionId: sessionId),
                PanelSection.git => GitPanel(sessionId: sessionId),
                PanelSection.terminal => TerminalsPanel(sessionId: sessionId),
                PanelSection.tasks => TasksPanel(sessionId: sessionId),
                PanelSection.browser => BrowserPanel(sessionId: sessionId),
                PanelSection.context => ContextPanel(sessionId: sessionId),
                PanelSection.checkpoints => CheckpointsPanel(
                  sessionId: sessionId,
                ),
              },
            ),
          ),
        ],
      ),
    );
  }
}
