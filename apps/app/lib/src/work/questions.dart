import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../diagnostics/shown_error.dart';
import '../installed_program.dart';
import '../known_text.dart';
import '../proposal_words.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../conversation_card_layout.dart';
import '../format.dart';
import 'client_names.dart';
import 'session_controller.dart';

@immutable
class QuestionsState {
  const QuestionsState({
    this.sending = const {},
    this.answers = const {},
    this.ended = const {},
    this.errors = const {},
  });

  final Set<String> sending;

  /// This device's answer in one line, until the snapshot reports the end.
  final Map<String, String> answers;

  /// Questions that left an older snapshot without an end status: the one
  /// neutral fallback, used only when the backend does not say.
  final Map<String, Interaction> ended;
  final Map<String, ShownError> errors;
}

final questionsProvider = NotifierProvider.autoDispose
    .family<QuestionsController, QuestionsState, String>(
      QuestionsController.new,
    );

/// Questions shown as cards in a pot's chat: the thread says which wait and
/// how they ended, so the session is never opened.
final potQuestionsProvider = NotifierProvider.autoDispose
    .family<QuestionsController, QuestionsState, String>(
      _ThreadQuestionsController.new,
    );

class _ThreadQuestionsController extends QuestionsController {
  _ThreadQuestionsController(super.sessionId);

  @override
  QuestionsState build() => const QuestionsState();

  @override
  void reload() =>
      ref.read(hintRevisionsProvider.notifier).bump('threads_changed');
}

/// Answers questions with
/// `POST /api/sessions/:id/interactions/:interactionId/answer`: any device may
/// answer without control, and the node keeps the first answer. Snapshots
/// carry how each question ended, so nothing is guessed from disappearance.
class QuestionsController extends Notifier<QuestionsState> {
  QuestionsController(this.sessionId);
  final String sessionId;

  final _pending = <String, Interaction>{};

  @override
  QuestionsState build() {
    final provider = sessionControllerProvider(sessionId);
    _pending
      ..clear()
      ..addAll({
        for (final i in ref.read(provider).state?.interactions ?? const [])
          if (i.status == 'pending') i.id: i,
      });
    final interactions = ref.read(provider).state?.interactions ?? const [];
    _resolveNames(interactions);
    ref.listen(
      provider.select((view) => view.state?.interactions),
      (_, next) => _seen(next ?? const []),
    );
    return const QuestionsState();
  }

  void _seen(List<Interaction> interactions) {
    final current = {
      for (final i in interactions)
        if (i.status == 'pending') i.id: i,
    };
    final ended = Map.of(state.ended);
    for (final MapEntry(:key, :value) in _pending.entries) {
      // A snapshot from an older Gateway says no status: only then fall back
      // to a neutral "ended" line when the question disappears.
      if (!current.containsKey(key) && !value.statusKnown) {
        ended[key] = value;
      }
    }
    ended.removeWhere((id, _) => current.containsKey(id));
    _pending
      ..clear()
      ..addAll(current);
    _resolveNames(interactions);
    if (!mapEquals(ended, state.ended)) {
      state = QuestionsState(
        sending: state.sending,
        answers: state.answers,
        ended: ended,
        errors: state.errors,
      );
    }
  }

  /// The names of answering clients come from the cached client list.
  void _resolveNames(List<Interaction> interactions) {
    final me = ref.read(clientIdProvider);
    for (final i in interactions) {
      if (i.answeredBy case final by? when by != me) {
        unawaited(ref.read(clientNamesProvider.notifier).resolve(by));
      }
    }
  }

  /// Reads how a question ended again, after another device got there first.
  void reload() => unawaited(
    ref.read(sessionControllerProvider(sessionId).notifier).reload(),
  );

  /// Sends [answer]; [summary] is the one line this device's card shows.
  Future<void> answer(
    Interaction interaction,
    Map<String, Object?> answer,
    String summary,
  ) async {
    final api = ref.read(apiProvider);
    if (api == null) return;
    state = QuestionsState(
      sending: {...state.sending, interaction.id},
      answers: state.answers,
      ended: state.ended,
      errors: {...state.errors}..remove(interaction.id),
    );
    ShownError? error;
    var stale = false;
    try {
      await api.post(
        '/api/sessions/${Uri.encodeComponent(sessionId)}/interactions/'
        '${Uri.encodeComponent(interaction.id)}/answer',
        {'clientId': ref.read(clientIdProvider), 'answer': answer},
      );
    } on ApiError catch (e) {
      if (e.code == 'stale_interaction') {
        // Another device answered first, or the runner restarted. The fresh
        // snapshot says how it really ended; that is not an error.
        stale = true;
        reload();
      } else {
        ref.read(connectionProvider.notifier).report(e);
        error = ShownError.of(e);
      }
    } on PircException catch (e) {
      // A fatal error (pairing gone, app too old) is handled app-wide; the
      // question still did not get its answer.
      ref.read(connectionProvider.notifier).report(e);
      error = ShownError.of(e);
    }
    state = QuestionsState(
      sending: {...state.sending}..remove(interaction.id),
      answers: error == null && !stale
          ? {...state.answers, interaction.id: summary}
          : state.answers,
      ended: state.ended,
      errors: error == null
          ? state.errors
          : {...state.errors, interaction.id: error},
    );
  }
}

/// A pot's question in its chat: the same card as in Work while it waits,
/// then how it ended.
class PotQuestionView extends ConsumerWidget {
  const PotQuestionView({
    super.key,
    required this.sessionId,
    required this.interaction,
    this.waiting = false,
  });

  final String sessionId;
  final Interaction interaction;
  final bool waiting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(
      potQuestionsProvider(
        sessionId,
      ).select((state) => state.answers[interaction.id]),
    );
    if (interaction.status == 'pending' && summary == null) {
      return QuestionCard(
        key: ValueKey('q-${interaction.id}'),
        sessionId: sessionId,
        interaction: interaction,
        inThread: true,
        waiting: waiting,
      );
    }
    if (interaction.answeredBy case final by?
        when by != ref.read(clientIdProvider)) {
      Future.microtask(
        () => ref.read(clientNamesProvider.notifier).resolve(by),
      );
    }
    return ConversationCardFrame(
      child: _ResolvedLine(
        interaction: interaction,
        summary: summary,
        external: false,
      ),
    );
  }
}

/// The question cards below the last message: pending ones, then how each
/// ended as the backend reports it.
List<Widget> questionCards(String sessionId) => [
  _QuestionList(sessionId: sessionId),
];

class _QuestionList extends ConsumerWidget {
  const _QuestionList({required this.sessionId});
  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final interactions =
        ref.watch(
          sessionControllerProvider(
            sessionId,
          ).select((view) => view.state?.interactions),
        ) ??
        const <Interaction>[];
    final questions = ref.watch(questionsProvider(sessionId));
    final external = ref.watch(
      sessionControllerProvider(
        sessionId,
      ).select((view) => installedProgramOf(view.state) != null),
    );
    final cards = <Widget>[];
    final resolved = <Widget>[];
    for (final interaction in interactions) {
      if (interaction.status == 'pending') {
        final summary = questions.answers[interaction.id];
        if (summary != null) {
          resolved.add(
            _ResolvedLine(
              interaction: interaction,
              summary: summary,
              external: external,
            ),
          );
        } else {
          cards.add(
            QuestionCard(
              key: ValueKey('q-${interaction.id}'),
              sessionId: sessionId,
              interaction: interaction,
            ),
          );
        }
      } else {
        resolved.add(
          _ResolvedLine(
            interaction: interaction,
            summary: questions.answers[interaction.id],
            external: external,
          ),
        );
      }
    }
    for (final interaction in questions.ended.values) {
      if (!interactions.any((it) => it.id == interaction.id)) {
        resolved.add(
          _ResolvedLine(interaction: interaction, external: external),
        );
      }
    }
    if (cards.isEmpty && resolved.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [...cards, ...resolved],
    );
  }
}

/// One ended question: the normal answered line for this device's answer,
/// otherwise how and where it ended.
class _ResolvedLine extends ConsumerWidget {
  const _ResolvedLine({
    required this.interaction,
    this.summary,
    required this.external,
  });
  final Interaction interaction;
  final String? summary;
  final bool external;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme.bodySmall;
    final by = interaction.answeredBy;
    final name = by == null ? null : ref.watch(clientNamesProvider)[by]?.name;
    final mine = by != null && by == ref.read(clientIdProvider);
    final combined =
        summary != null || (mine && interaction.status == 'answered');
    final time = interaction.resolvedAt;
    final title = questionTitle(l10n, interaction.title, external: external);
    final watcher = by == null ? null : ref.read(clockProvider)();
    final String status;
    final IconData icon;
    final Color color;
    if (summary != null) {
      status = '$title · $summary';
      icon = LucideIcons.check;
      color = colors['status.success'];
    } else {
      switch (interaction.status) {
        case 'answered' when mine:
          status = '$title · ${l10n.questionAnswered}';
          icon = LucideIcons.check;
          color = colors['status.success'];
        case 'answered':
          final who = name == null || name.isEmpty ? l10n.anotherDevice : name;
          status = switch (interaction.confirmed) {
            true => l10n.approvedOn(who),
            false => l10n.declinedOn(who),
            null when time != null && time > 0 => l10n.answeredOn(
              who,
              clockTime(context, time, now: watcher),
            ),
            null => l10n.answeredOnName(who),
          };
          icon = LucideIcons.monitorSmartphone;
          color = colors['text.muted'];
        case 'cancelled':
          status = l10n.questionWithdrawn;
          icon = LucideIcons.x;
          color = colors['text.muted'];
        case 'expired':
          status = l10n.questionExpired;
          icon = LucideIcons.clock;
          color = colors['text.muted'];
        case 'stale':
          status = l10n.questionStale;
          icon = LucideIcons.refreshCw;
          color = colors['text.muted'];
        default:
          status = l10n.questionEnded(title);
          icon = LucideIcons.circleHelp;
          color = colors['text.muted'];
      }
    }
    return Padding(
      padding: const EdgeInsets.only(top: PircSpacing.stackXs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: PircSpacing.stackXs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!combined)
                  Text(
                    title,
                    style: text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                Text(
                  status,
                  style: text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// `c-int`: a question from the agent. Any device may answer; states are
/// waiting, sending and expired (no buttons). Kinds: select, confirm, input,
/// editor.
class QuestionCard extends ConsumerStatefulWidget {
  const QuestionCard({
    super.key,
    required this.sessionId,
    required this.interaction,
    this.inThread = false,
    this.waiting = false,
  });

  final String sessionId;
  final Interaction interaction;

  /// A pot's question in its chat ([potQuestionsProvider]).
  final bool inThread;

  /// The conversation shows its saved page: the answer waits for the
  /// Gateway's.
  final bool waiting;

  @override
  ConsumerState<QuestionCard> createState() => _QuestionCardState();
}

class _QuestionCardState extends ConsumerState<QuestionCard> {
  final _picked = <String>{};
  late final _text = TextEditingController(
    text: widget.interaction.initialValue ?? '',
  );
  Timer? _expiry;

  Interaction get _q => widget.interaction;

  NotifierProvider<QuestionsController, QuestionsState> get _questions =>
      (widget.inThread ? potQuestionsProvider : questionsProvider)(
        widget.sessionId,
      );

  @override
  void initState() {
    super.initState();
    _armExpiry();
  }

  void _armExpiry() {
    final at = _q.expiresAt;
    if (at == null) return;
    final left = at - ref.read(clockProvider)().millisecondsSinceEpoch;
    if (left > 0) {
      _expiry = Timer(Duration(milliseconds: left), () {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _text.dispose();
    super.dispose();
  }

  bool get _expired {
    final at = _q.expiresAt;
    return at != null && at <= ref.read(clockProvider)().millisecondsSinceEpoch;
  }

  void _send(Map<String, Object?> answer, String summary) =>
      _sendAsync(answer, summary);

  Future<void> _sendAsync(Map<String, Object?> answer, String summary) async {
    await ref.read(_questions.notifier).answer(_q, answer, summary);
    if (!mounted) return;
    // Cancelling, skipping or answering "No" is not a successful
    // confirmation. The server's refusal or the accepted answer is.
    if (answer['cancelled'] == true || answer['confirmed'] == false) return;
    final state = ref.read(_questions);
    if (state.answers[_q.id] == summary || state.errors[_q.id] != null) {
      PircHaptics.light(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final questions = ref.watch(_questions);
    final sending = questions.sending.contains(_q.id);
    final expired = _expired;
    final enabled = !sending && !expired && !widget.waiting;
    final error = questions.errors[_q.id];
    final external =
        !widget.inThread &&
        ref.watch(
          sessionControllerProvider(
            widget.sessionId,
          ).select((view) => installedProgramOf(view.state) != null),
        );

    Widget body;
    Map<String, Object?>? answer;
    String summary = '';
    switch (_q.kind) {
      case 'select':
        body = Column(
          spacing: PircSpacing.stackSm,
          children: [
            for (final option in _q.options)
              _Option(
                label: optionLabel(l10n, option),
                description: option.description,
                selected: _picked.contains(option.value),
                multiple: _q.multiple,
                enabled: enabled,
                onTap: () => setState(() {
                  if (_q.multiple) {
                    _picked.contains(option.value)
                        ? _picked.remove(option.value)
                        : _picked.add(option.value);
                  } else {
                    _picked
                      ..clear()
                      ..add(option.value);
                  }
                }),
              ),
          ],
        );
        if (_picked.isNotEmpty) {
          final values = [
            for (final option in _q.options)
              if (_picked.contains(option.value)) option.value,
          ];
          answer = _q.multiple
              ? {'value': values.join(', '), 'values': values}
              : {'value': values.single};
          summary = [
            for (final option in _q.options)
              if (_picked.contains(option.value)) optionLabel(l10n, option),
          ].join(', ');
        }
      case 'confirm':
        body = const SizedBox.shrink();
      default:
        body = TextField(
          contextMenuBuilder: pircTextMenu,
          key: Key('answer-${_q.id}'),
          controller: _text,
          enabled: enabled,
          minLines: _q.kind == 'editor' ? 4 : 1,
          maxLines: _q.kind == 'editor' ? 12 : 4,
          style: _q.kind == 'editor'
              ? PircType.monoCode.style(color: colors['text.primary'])
              : null,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: inputPlaceholder(l10n, _q.placeholder),
            filled: true,
            fillColor: colors['fill.hover'],
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(PircRadius.md),
              borderSide: BorderSide.none,
            ),
          ),
        );
        if (_text.text.trim().isNotEmpty) {
          answer = {'value': _text.text};
          summary = _text.text.trim().split('\n').first;
        }
    }

    final String? notice;
    TextStyle? noticeStyle;
    if (expired) {
      notice = l10n.questionExpired;
      noticeStyle = text.bodySmall;
    } else if (widget.waiting) {
      notice = l10n.savedStateWaiting;
      noticeStyle = text.bodySmall;
    } else if (_q.expiresAt != null) {
      notice = l10n.expiresAt(
        clockTime(context, _q.expiresAt!, now: ref.read(clockProvider)()),
      );
      noticeStyle = text.bodySmall?.copyWith(color: colors['text.warning']);
    } else {
      notice = null;
    }
    final actions = <Widget>[];
    final labels = <String>[];
    if (!expired && _q.kind == 'confirm') {
      final cancelLabel = switch (_q.cancelLabel) {
        final label? => buttonLabel(l10n, _q.title, label),
        null => l10n.no,
      };
      final confirmLabel = switch (_q.confirmLabel) {
        final label? => buttonLabel(l10n, _q.title, label),
        null => l10n.yes,
      };
      actions.addAll([
        OutlinedButton(
          onPressed: enabled
              ? () => _send({'confirmed': false}, cancelLabel)
              : null,
          child: Text(cancelLabel),
        ),
        FilledButton(
          onPressed: enabled
              ? () => _send({'confirmed': true}, confirmLabel)
              : null,
          child: Text(confirmLabel),
        ),
      ]);
      labels.addAll([cancelLabel, confirmLabel]);
    } else if (!expired) {
      actions.addAll([
        TextButton(
          onPressed: enabled
              ? () => _send({'cancelled': true}, l10n.questionSkipped)
              : null,
          child: Text(l10n.skip),
        ),
        FilledButton(
          key: Key('send-answer-${_q.id}'),
          onPressed: enabled && answer != null
              ? () => _send(answer!, summary)
              : null,
          child: sending
              ? PircProgress(
                  size: PircProgressSize.inline,
                  semanticLabel: l10n.send,
                )
              : Text(l10n.send),
        ),
      ]);
      labels.addAll([l10n.skip, l10n.send]);
    }

    final hasBody = _q.kind != 'confirm';
    return ConversationCardFrame(
      child: Opacity(
        opacity: expired ? 0.6 : 1,
        child: Container(
          key: ValueKey('question-card-surface-${_q.id}'),
          padding: const EdgeInsets.all(PircSpacing.stackLg),
          decoration: BoxDecoration(
            color: colors['surface.layer'],
            borderRadius: BorderRadius.circular(PircRadius.lg),
            boxShadow: Theme.of(context).extension<PircElevationTokens>()?.card,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: colors['accent.soft'],
                    child: Icon(
                      LucideIcons.circleHelp,
                      size: 18,
                      color: colors['accent.default'],
                    ),
                  ),
                  const SizedBox(width: PircSpacing.stackMd),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          questionTitle(l10n, _q.title, external: external),
                          style: text.titleMedium,
                        ),
                        if (_q.description?.isNotEmpty ?? false)
                          Text(
                            proposalMessage(
                                  l10n,
                                  Localizations.localeOf(
                                    context,
                                  ).toLanguageTag(),
                                  _q.proposal,
                                ) ??
                                questionMessage(
                                  l10n,
                                  _q.title,
                                  _q.description!,
                                ),
                            style: text.bodySmall,
                          ),
                        // A pot's proposal from a context that has read
                        // outside content (P42): a neutral note.
                        if (_q.contextTrust == 'external')
                          Padding(
                            key: const ValueKey('question-external'),
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              l10n.trustExternalNote,
                              style: text.bodySmall?.copyWith(
                                color: colors['text.secondary'],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (hasBody) ...[
                const SizedBox(height: PircSpacing.stackMd),
                body,
              ],
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: PircSpacing.stackXs),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        error.text,
                        style: text.bodySmall?.copyWith(
                          color: colors['status.danger'],
                        ),
                      ),
                      ...requestIdLines(error.requestId),
                    ],
                  ),
                ),
              const SizedBox(height: PircSpacing.stackSm),
              _QuestionFooter(
                notice: notice,
                noticeStyle: noticeStyle,
                actions: actions,
                actionLabels: labels,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The question footer: the expiry notice and the actions on one row while
/// they fit, otherwise the notice above a trailing action group. The action
/// group always stays at the bottom trailing edge.
class _QuestionFooter extends StatelessWidget {
  const _QuestionFooter({
    required this.notice,
    required this.noticeStyle,
    required this.actions,
    required this.actionLabels,
  });

  final String? notice;
  final TextStyle? noticeStyle;
  final List<Widget> actions;
  final List<String> actionLabels;

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    double measure(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      return painter.width;
    }

    final labelStyle = Theme.of(context).textTheme.labelLarge;
    var actionWidth = 0.0;
    for (final label in actionLabels) {
      final textWidth = measure(label, labelStyle);
      final buttonWidth = (textWidth + 36) > PircSize.touchTargetMin
          ? textWidth + 36
          : PircSize.touchTargetMin;
      actionWidth += buttonWidth;
    }
    if (actionLabels.length > 1) {
      actionWidth += PircSpacing.stackSm * (actionLabels.length - 1);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final noticeWidth = notice == null
            ? 0.0
            : measure(notice!, noticeStyle);
        final fits =
            actionWidth <= constraints.maxWidth &&
            (notice == null ||
                noticeWidth + PircSpacing.stackMd + actionWidth <=
                    constraints.maxWidth);
        if (fits) {
          return Row(
            children: [
              if (notice != null) ...[
                Expanded(child: Text(notice!, style: noticeStyle)),
                const SizedBox(width: PircSpacing.stackMd),
              ] else
                const Spacer(),
              for (final (index, action) in actions.indexed) ...[
                if (index > 0) const SizedBox(width: PircSpacing.stackSm),
                action,
              ],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: PircSpacing.stackSm,
          children: [
            if (notice != null) Text(notice!, style: noticeStyle),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: PircSpacing.stackSm,
              runSpacing: PircSpacing.stackSm,
              children: actions,
            ),
          ],
        );
      },
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.label,
    required this.selected,
    required this.multiple,
    required this.enabled,
    required this.onTap,
    this.description,
  });

  final String label;
  final String? description;
  final bool selected;
  final bool multiple;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return MergeSemantics(
      child: Semantics(
        checked: selected,
        inMutuallyExclusiveGroup: !multiple,
        child: _surface(context, colors),
      ),
    );
  }

  Widget _surface(BuildContext context, PircColorTokens colors) {
    return Material(
      color: selected ? colors['accent.soft'] : colors['fill.hover'],
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PircRadius.md),
        side: selected
            ? BorderSide(color: colors['accent.default'])
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(PircRadius.md),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(
                  multiple
                      ? (selected
                            ? LucideIcons.squareCheck
                            : LucideIcons.square)
                      : (selected ? LucideIcons.circleDot : LucideIcons.circle),
                  size: 18,
                  color: selected
                      ? colors['accent.default']
                      : colors['text.faint'],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label),
                      if (description != null)
                        Text(
                          description!,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The approval modes a conversation offers. A conversation that runs an
/// installed program ([external]) has "Ask" (`read-only`, its default) and
/// full access only.
List<String> approvalModes({required bool external}) => [
  'read-only',
  if (!external) 'auto',
  'full-access',
];

/// The mode in force when [mode] is not set.
String effectiveApprovalMode(String? mode, {required bool external}) =>
    mode ?? (external ? 'read-only' : 'auto');

String approvalModeLabel(
  AppLocalizations l10n,
  String mode, {
  required bool external,
}) => switch (mode) {
  'read-only' => external ? l10n.approvalAsk : l10n.approvalReadOnly,
  'full-access' => l10n.approvalFullAccess,
  _ => l10n.approvalAuto,
};

/// Asks before full access is allowed.
Future<bool> confirmFullAccess(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return showPircConfirmSheet(
    context,
    title: l10n.approvalFullAccess,
    message: l10n.approvalFullAccessWarning,
    cancelLabel: l10n.cancel,
    confirmLabel: l10n.approvalFullAccessConfirm,
    danger: true,
  );
}

/// The approval mode control (`set_approval_mode`): read only, auto, full
/// access. Full access asks first.
class ApprovalModeButton extends ConsumerStatefulWidget {
  const ApprovalModeButton({
    super.key,
    required this.mode,
    required this.enabled,
    required this.onSelected,
    this.onOpenChanged,
    this.external = false,
  });

  /// A Claude Code conversation has "Ask" (`read-only`, its default) and full
  /// access only.
  final bool external;
  final String? mode;
  final bool enabled;
  final ValueChanged<String> onSelected;

  /// True while the menu or the full-access confirmation sheet is open, so
  /// the composer around the button can stay expanded.
  final ValueChanged<bool>? onOpenChanged;

  @override
  ConsumerState<ApprovalModeButton> createState() => _ApprovalModeButtonState();
}

class _ApprovalModeButtonState extends ConsumerState<ApprovalModeButton> {
  bool _menuOpen = false;
  bool _confirming = false;

  void _syncOpen() {
    widget.onOpenChanged?.call(_menuOpen || _confirming);
  }

  Future<void> _selected(String next) async {
    if (next == widget.mode) return;
    if (next == 'full-access') {
      _confirming = true;
      _syncOpen();
      final bool sure;
      try {
        sure = await confirmFullAccess(context);
      } finally {
        _confirming = false;
        _syncOpen();
      }
      if (!sure || !mounted) return;
    }
    widget.onSelected(next);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final mode = effectiveApprovalMode(widget.mode, external: widget.external);
    return PircActionMenu<String>(
      tooltip: l10n.approvalMode,
      enabled: widget.enabled,
      icon: mode == 'full-access'
          ? LucideIcons.shieldOff
          : mode == 'read-only'
          ? LucideIcons.shieldCheck
          : LucideIcons.shield,
      value: mode,
      selectionGroup: true,
      onOpenChanged: (open) {
        _menuOpen = open;
        _syncOpen();
      },
      onSelected: _selected,
      items: [
        for (final value in approvalModes(external: widget.external))
          PircSelectOption(
            value: value,
            label: approvalModeLabel(l10n, value, external: widget.external),
          ),
      ],
    );
  }
}
