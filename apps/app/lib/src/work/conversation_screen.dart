import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../conversation_search.dart';
import '../diagnostics/shown_error.dart';
import '../known_text.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../message_search.dart';
import 'session_controller.dart';
import '../composer/composer_input.dart';
import 'composer/composer.dart' show runActive;
import 'timeline.dart';
import 'work_side.dart';

/// Extra parts of the conversation that later steps add (composer, panels,
/// the From line). Kept as builders so this screen stays small.
class ConversationParts {
  const ConversationParts({
    this.bottom,
    this.banner,
    this.header,
    this.footer,
    this.tryAgain,
    this.messageBuilder,
    this.actions,
    this.onTitleTap,
  });

  /// Under the timeline (the composer).
  final Widget Function(BuildContext context, SessionView view)? bottom;

  /// Under the top bar (the pot bar, transitions).
  final Widget? Function(BuildContext context, SessionView view)? banner;

  /// Above the first message of the timeline.
  final Widget? Function(BuildContext context, SessionView view)? header;

  /// Sends a message that asks for a cut-off reply again. Null where the
  /// conversation takes no message.
  final void Function(BuildContext context, String text)? tryAgain;

  /// Below the last message (question cards).
  final List<Widget> Function(BuildContext context, SessionView view)? footer;
  final MessageBuilder? messageBuilder;

  /// Top bar actions (the panel button).
  final List<Widget> Function(BuildContext context, SessionView view)? actions;

  /// A tap on the name and environment line (the workspace sheet).
  final VoidCallback? onTitleTap;
}

/// A work conversation: top bar, the timeline and what is below it.
class ConversationScreen extends ConsumerWidget {
  const ConversationScreen({
    super.key,
    required this.sessionId,
    this.parts = const ConversationParts(),
    this.showBack = true,
  });

  final String sessionId;
  final ConversationParts parts;

  /// False at 1200 and wider, where the list stays beside the conversation.
  final bool showBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final provider = sessionControllerProvider(sessionId);
    // Streaming token updates only change messages and the cursor. Those
    // rebuild the timeline body below, not the scaffold, top bar or composer.
    ref.watch(provider.select(_conversationChrome));
    final view = ref.read(provider);
    final search = ref.watch(conversationSearchProvider('work:$sessionId'));
    final listed = ref
        .watch(sessionsProvider)
        .value
        ?.where((s) => s.id == sessionId)
        .firstOrNull;
    final session = view.state?.session ?? listed;
    final state = view.state;
    final footer = state == null || view.deleted
        ? const <Widget>[]
        : parts.footer?.call(context, view) ?? const <Widget>[];
    final Widget body;
    if (view.deleted) {
      body = _Note(
        text: l10n.sessionDeleted,
        action: OutlinedButton(
          onPressed: () => context.go(workBackLocation(context)),
          child: Text(l10n.back),
        ),
      );
    } else if (state == null) {
      body = view.error == null
          ? const Center(child: PircProgress(size: PircProgressSize.block))
          : _Note(
              text: l10n.sessionFailed,
              requestId: shownRequestId(view.error),
              action: OutlinedButton(
                onPressed: () => ref
                    .read(sessionControllerProvider(sessionId).notifier)
                    .reload(),
                child: Text(l10n.retry),
              ),
            );
    } else {
      body = _ConversationTimeline(
        sessionId: sessionId,
        search: search,
        header: parts.header?.call(context, view),
        footer: footer,
        messageBuilder: parts.messageBuilder,
        tryAgain: runActive(state) ? null : parts.tryAgain,
      );
    }
    final banner = state == null || view.deleted
        ? null
        : parts.banner?.call(context, view);
    final back = IconButton(
      tooltip: l10n.back,
      icon: const Icon(LucideIcons.chevronLeft),
      onPressed: () => context.go(workBackLocation(context)),
    );
    return Scaffold(
      appBar: composerTopBar(
        context,
        PircTopBar.appBar(
          textScaler: MediaQuery.textScalerOf(context),
          leading: showBack ? back : null,
          titleWidget: session == null
              ? null
              : InkWell(
                  key: const Key('environment-line'),
                  onTap: view.deleted ? null : parts.onTitleTap,
                  child: _Title(session: session),
                ),
          actions: state == null || view.deleted
              ? const []
              : [
                  ConversationSearchButton(onPressed: search.open),
                  ...?parts.actions?.call(context, view),
                ],
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (view.continuedOn case final name?) _ContinuedNotice(name: name),
          ?banner,
          if (view.transcriptMissing case final path?)
            _TranscriptMissingNotice(sessionId: sessionId, path: path),
          if (view.workFolderMissing case final path?)
            _WorkFolderMissingNotice(sessionId: sessionId, path: path),
          if (view.stale && !view.deleted) _Line(text: l10n.conversationStale),
          if (view.partialOutputLost) _Line(text: l10n.partialOutputLost),
          Expanded(child: body),
          if (state != null && !view.deleted)
            ?parts.bottom?.call(context, view),
        ],
      ),
    );
  }
}

/// The conversation chrome changes with session presence, status, control,
/// run state, queue, widgets and metadata, but not with streaming message text
/// or the event cursor.
Object _conversationChrome(SessionView view) {
  final state = view.state;
  return (
    state != null,
    view.error,
    view.control,
    view.lease,
    view.events,
    view.partialOutputLost,
    view.transcriptMissing,
    view.workFolderMissing,
    view.stale,
    view.deleted,
    view.panels,
    view.continuedOn,
    state?.session,
    state?.runnerStatus,
    state?.run,
    state?.interactions,
    state?.queue,
    state?.runnerEpoch,
    state?.selectedModelId,
    state?.selectedModelProvider,
    state?.thinkingLevel,
    state?.approvalMode,
    state?.defaultApprovalMode,
    state?.widgets,
    state?.statuses,
    state?.sandbox,
    state?.delegations,
    state?.needsSnapshot,
  );
}

/// The timeline body follows message and interaction changes on its own, so a
/// streamed delta never rebuilds the conversation chrome around it.
class _ConversationTimeline extends ConsumerWidget {
  const _ConversationTimeline({
    required this.sessionId,
    required this.search,
    required this.header,
    required this.footer,
    required this.messageBuilder,
    required this.tryAgain,
  });

  final void Function(BuildContext context, String text)? tryAgain;

  final String sessionId;
  final MessageSearchController search;
  final Widget? header;
  final List<Widget> footer;
  final MessageBuilder? messageBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = sessionControllerProvider(sessionId);
    final messages = ref.watch(provider.select((view) => view.state?.messages));
    final interactions = ref.watch(
      provider.select((view) => view.state?.interactions),
    );
    if (messages == null || interactions == null) {
      return const SizedBox.shrink();
    }
    // Only the latest reply is asked for again.
    final latest = messages.reversed
        .where((m) => m.role == 'user' || m.role == 'assistant')
        .firstOrNull;
    final cutOff =
        latest != null &&
        latest.role == 'assistant' &&
        latest.stopReason == 'error' &&
        isInterruptedReply(latest.errorMessage);
    return MessageSearchScope(
      controller: search,
      messages: [
        for (final message in messages)
          if (message.content.isNotEmpty)
            (id: message.id, text: message.content),
      ],
      textOf: {
        for (final message in messages) message.id: NativeMarkdown.visibleText,
      },
      child: WorkTimeline(
        messages: messages,
        header: header,
        footer: [
          if (cutOff)
            if (tryAgain case final ask?)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton(
                  key: const ValueKey('turn-try-again'),
                  onPressed: () =>
                      ask(context, AppLocalizations.of(context).retry),
                  child: Text(AppLocalizations.of(context).retry),
                ),
              ),
          ...footer,
        ],
        questionWaiting: interactions.any((i) => i.status == 'pending'),
        messageBuilder: messageBuilder,
        sessionId: sessionId,
      ),
    );
  }
}

/// The name and the environment line: state dot, project and host.
class _Title extends ConsumerWidget {
  const _Title({required this.session});
  final Session session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final centered = MediaQuery.widthOf(context) < PircBreakpoints.portrait;
    final project = ref
        .watch(workspacesProvider)
        .value
        ?.where((w) => w.id == session.workspaceId)
        .firstOrNull;
    final hostOnline =
        session.nodeId != null &&
        (ref
                .watch(nodesProvider)
                .value
                ?.any((n) => n.id == session.nodeId && n.online) ??
            true);
    final l10n = AppLocalizations.of(context);
    final line = [
      ?(project?.standalone ?? false)
          ? l10n.workStandalone
          : project?.displayName,
      ?session.nodeId,
    ].join(' · ');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: centered
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Text(
          sessionTitle(l10n, session.name),
          style: text.titleSmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (line.isNotEmpty)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              StateDot(hostOnline ? DotState.done : DotState.idle),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  line,
                  style: text.labelSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// Another client took control: a quiet notice, not a read-only state. The
/// composer stays usable and its next send takes control back.
class _TranscriptMissingNotice extends ConsumerWidget {
  const _TranscriptMissingNotice({required this.sessionId, required this.path});
  final String sessionId;
  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final recovers = ref.watch(
      connectionProvider.select(
        (status) =>
            status.connection?.capabilities.recoversTranscripts ?? false,
      ),
    );
    return Material(
      color: colors['surface.subtle'],
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.gutterPhone,
          vertical: PircSpacing.stackSm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.transcriptMissing(path),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (recovers) ...[
              const SizedBox(height: PircSpacing.stackSm),
              OutlinedButton(
                onPressed: () async {
                  final done = await ref
                      .read(sessionControllerProvider(sessionId).notifier)
                      .continueWithoutTranscript();
                  if (!done && context.mounted) {
                    showPircToast(context, l10n.transcriptContinueFailed);
                  }
                },
                child: Text(l10n.transcriptContinue),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The folder of this standalone Work is gone. It is made again only when
/// the user says so: the work in it is lost, and the disk may come back.
class _WorkFolderMissingNotice extends ConsumerWidget {
  const _WorkFolderMissingNotice({required this.sessionId, required this.path});
  final String sessionId;
  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    return Material(
      key: const ValueKey('work-folder-missing'),
      color: colors['surface.subtle'],
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.gutterPhone,
          vertical: PircSpacing.stackSm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.workFolderMissing(path),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: PircSpacing.stackSm),
            OutlinedButton(
              onPressed: () async {
                final refused = await ref
                    .read(sessionControllerProvider(sessionId).notifier)
                    .restoreWorkFolder();
                if (refused != null && context.mounted) {
                  showPircToast(context, l10n.actionFailed(refused.message));
                }
              },
              child: Text(l10n.workFolderRestore),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContinuedNotice extends StatelessWidget {
  const _ContinuedNotice({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    return Material(
      color: colors['surface.subtle'],
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: PircSpacing.gutterPhone,
          vertical: PircSpacing.stackSm,
        ),
        child: Row(
          children: [
            Icon(
              LucideIcons.monitorSmartphone,
              size: PircSize.iconRow,
              color: colors['text.secondary'],
            ),
            const SizedBox(width: PircSpacing.stackSm),
            Expanded(
              child: Text(
                l10n.continuedOn(name),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A quiet line above the timeline.
class _Line extends StatelessWidget {
  const _Line({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(PircSpacing.stackSm),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note({required this.text, this.action, this.requestId});
  final String text;
  final Widget? action;
  final String? requestId;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(PircSpacing.stackXl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          ...requestIdLines(requestId, textAlign: TextAlign.center),
          if (action != null) ...[
            const SizedBox(height: PircSpacing.stackSm),
            action!,
          ],
        ],
      ),
    ),
  );
}
