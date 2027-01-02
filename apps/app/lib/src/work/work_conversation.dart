import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../installed_program.dart';
import 'composer/composer.dart';
import '../connection/connection.dart';
import '../notifications/notification_check.dart';
import 'composer/composer_controller.dart';
import 'composer/takeover.dart';
import 'conversation_screen.dart';
import 'environment/environment_controller.dart';
import 'environment/environment_ui.dart';
import 'new_conversation/standalone.dart';
import 'first_message_card.dart';
import 'panels/panel_container.dart';
import 'pot_bar.dart';
import 'questions.dart';
import 'result_reader.dart';
import 'run_result.dart';
import 'session_controller.dart';
import 'work_data.dart';
import 'work_side.dart';

/// A work conversation with everything the Work tab adds: the pot bar and
/// the From line, question cards and the composer (with the approval mode).
class WorkConversation extends ConsumerWidget {
  const WorkConversation({
    super.key,
    required this.sessionId,
    this.showBack = true,
  });

  final String sessionId;
  final bool showBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // While the pot work is open, only answers and Stop: the Gateway does
    // not refuse a user command first, so the app applies this rule. While
    // the pot works are still loading, do not enable sending on an
    // assumption; a failed optional list keeps the existing behavior.
    final works = ref.watch(potWorksProvider);
    final worksLoading = works.isLoading && !works.hasValue;
    final coordinated =
        ref.watch(potWorkOfSessionProvider(sessionId))?.open ?? false;
    // Environment switching only where the Gateway offers it; a switch under
    // way stays shown (and can be ended) after it is turned off.
    final (offered, switching) = ref.watch(
      connectionProvider.select((s) {
        final feature = s.connection?.capabilities.environmentSwitching;
        return (feature?.supported ?? false, feature?.usable ?? false);
      }),
    );
    final transitioning =
        offered &&
        ref.watch(
          environmentProvider(sessionId).select((e) => e.transitioning),
        );
    final lockedHint = transitioning
        ? l10n.composerTransitioning
        : worksLoading
        ? l10n.composerChecking
        : l10n.composerLocked;
    // Keep the result's check actions above the lazy timeline footer, keyed
    // by session and run, so scrolling the footer away and back cannot forget
    // an in-flight check again or a lost write reply.
    final resultRun = ref.watch(
      sessionControllerProvider(sessionId).select((view) {
        final run = view.state?.run;
        return (run?.id ?? '', run?.status);
      }),
    );
    final resultRunId = resultRun.$1;
    if (showsWorkRunResultStatus(resultRun.$2) && resultRunId.isNotEmpty) {
      ref.watch(
        workRunResultControllerProvider(
          WorkRunResultIdentity(sessionId: sessionId, runId: resultRunId),
        ),
      );
    }
    final workspaceId = ref.watch(
      sessionControllerProvider(
        sessionId,
      ).select((view) => view.state?.session.workspaceId),
    );
    final standalone = ref
        .watch(standaloneChoicesProvider)
        .any((choice) => choice.workspace.id == workspaceId);
    // A question checked from a notification opens its answer sheet here.
    return NotificationAnswerOpener(
      sessionId: sessionId,
      child: ConversationScreen(
        sessionId: sessionId,
        showBack: showBack,
        parts: ConversationParts(
          banner: (context, view) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PotBar(sessionId: sessionId),
              if (offered) EnvironmentBanner(sessionId: sessionId),
            ],
          ),
          header: (context, view) {
            final notices = [
              ?_programNotice(context, view.state),
              if (standalone) OwnFolderNote(sessionId: sessionId),
            ];
            return notices.isEmpty
                ? null
                : Column(mainAxisSize: MainAxisSize.min, children: notices);
          },
          // Folders are added there, also where no host can be switched to.
          onTitleTap: switching || standalone
              ? () => showWorkspaceSheet(context, ref, sessionId)
              : null,
          messageBuilder: (context, message) =>
              potInstructionEntry(context, message) ??
              potApprovalEntry(context, message) ??
              artifactEntry(sessionId)(context, message),
          tryAgain: worksLoading || coordinated || transitioning
              ? null
              : (context, text) => ref
                    .read(composerProvider(sessionId).notifier)
                    .tryAgain(
                      text,
                      confirmTakeover: (name) async =>
                          context.mounted &&
                          await confirmTakeover(context, name),
                    ),
          footer: (context, view) => [
            // Only a conversation with nothing in it can still be waiting for
            // its first message.
            if (view.state?.messages.isEmpty ?? false)
              FirstMessageCard(sessionId: sessionId),
            ...questionCards(sessionId),
            if (showsWorkRunResult(view.state?.run))
              WorkRunResult(sessionId: sessionId),
          ],
          actions: (context, view) => [
            IconButton(
              tooltip: l10n.panelsOpen,
              icon: const Icon(LucideIcons.panelRight),
              onPressed: () => context.go(
                workLocation(
                  sessionId,
                  side: panelSide(PanelSection.files),
                  context: context,
                ),
              ),
            ),
          ],
          bottom: (context, view) => SessionComposer(
            sessionId: sessionId,
            view: view,
            messagesAllowed: !worksLoading && !coordinated && !transitioning,
            approvalModeEnabled: approvalModeChangeable(
              view,
              worksLoading: worksLoading,
              coordinated: coordinated,
            ),
            lockedHint: lockedHint,
          ),
        ),
      ),
    );
  }
}

/// Whether this device may change the approval mode of [view]'s
/// conversation, in the message box and in Work settings.
bool approvalModeChangeable(
  SessionView view, {
  required bool worksLoading,
  required bool coordinated,
}) =>
    view.control == ControlState.mine &&
    !worksLoading &&
    !coordinated &&
    view.state?.run?.status != 'stopping';

/// What a conversation that runs an installed program is, said once, above
/// its first message.
Widget? _programNotice(BuildContext context, SessionState? state) {
  final node = state?.session.nodeId;
  final program = installedProgramOf(state);
  if (node == null || program == null) return null;
  final l10n = AppLocalizations.of(context);
  final claude = program == claudeCodeName;
  return Center(
    child: Text(
      claude
          ? l10n.claudeCodeNotice(node)
          : l10n.antigravityConversationNotice(node),
      key: ValueKey(claude ? 'claude-code-notice' : 'antigravity-notice'),
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: PircColorTokens.of(context)['text.muted'],
      ),
    ),
  );
}
