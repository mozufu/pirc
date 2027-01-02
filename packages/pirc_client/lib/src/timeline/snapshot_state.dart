/// A `GET /api/sessions/:id/snapshot` reply as [SessionState]; a port of the
/// web's `snapshotFromRaw`/`fromSnapshot` through `core/timeline/Events.kt`.
library;

import '../json.dart';
import '../known_text.dart';
import '../models/run_checks.dart';
import '../models/session.dart';
import 'events.dart'
    show approvalModes, notSentMessages, queueItems, thinkingLevels;
import 'pi_messages.dart';
import 'types.dart';

/// A chat's active delegations; malformed items are dropped, as on the web.
List<ChatDelegation> chatDelegations(Object? raw) => [
  for (final item in array(raw) ?? const [])
    if (str(field(item, 'id')) case final id?)
      if (str(field(item, 'targetSessionId')) case final target?)
        if (str(field(item, 'status')) case final status?
            when status == 'running' || status == 'waiting_input')
          ChatDelegation(
            id: id,
            title: str(field(item, 'title')) ?? '',
            workspace: str(field(item, 'workspace')) ?? '',
            status: status,
            dispatch: str(field(item, 'dispatch')) == 'auto'
                ? 'auto'
                : 'approved',
            targetSessionId: target,
          ),
];

RelayedFrom? _relayedFrom(Object? raw) {
  final sessionId = str(field(raw, 'sessionId'));
  if (sessionId == null) return null;
  return RelayedFrom(
    sessionId: sessionId,
    sessionName: str(field(raw, 'sessionName')) ?? '',
    workspace: str(field(raw, 'workspace')) ?? '',
    delegationId: str(field(raw, 'delegationId')) ?? '',
  );
}

/// One interaction as a snapshot or a pot's question card lists it.
Interaction interactionFromJson(Object? raw) {
  final request = field(raw, 'request');
  final kind = str(field(raw, 'kind'));
  final id = text(field(raw, 'id')) ?? '';
  final runnerEpoch = text(field(raw, 'runnerEpoch')) ?? 'undefined';
  final toolCallId = str(field(request, 'toolCallId'));
  final title = text(field(request, 'title')) ?? 'The agent needs your input';
  final description = text(field(request, 'message'));
  // The time left by the Gateway's clock wins: this device's may be off.
  final left = number(field(raw, 'expiresInMs'));
  final expiresAt = left == null
      ? number(field(raw, 'expiresAt'))
      : DateTime.now().millisecondsSinceEpoch + left;
  final rawStatus = text(field(raw, 'status'));
  final status = rawStatus ?? 'pending';
  final answeredBy = str(field(raw, 'answeredBy'));
  final resolvedAt = number(field(raw, 'resolvedAt'));
  final relayed = _relayedFrom(field(request, 'relayed'));
  final contextTrust = str(field(raw, 'contextTrust'));
  Interaction build({
    String kind = 'input',
    List<InteractionOption> options = const [],
    bool multiple = false,
    String? placeholder,
    String? initialValue,
    String? confirmLabel,
    String? cancelLabel,
    Map<String, Object?>? modelChoice,
    UserRequestChoice? userRequestChoice,
    Map<String, Object?>? proposal,
  }) => Interaction(
    id: id,
    runnerEpoch: runnerEpoch,
    toolCallId: toolCallId,
    kind: kind,
    title: title,
    description: description,
    expiresAt: expiresAt,
    status: status,
    statusKnown: rawStatus != null,
    confirmed: field(raw, 'confirmed') is bool
        ? field(raw, 'confirmed') as bool
        : null,
    answeredBy: answeredBy,
    resolvedAt: resolvedAt,
    relayed: relayed,
    options: options,
    multiple: multiple,
    placeholder: placeholder,
    initialValue: initialValue,
    confirmLabel: confirmLabel,
    cancelLabel: cancelLabel,
    modelChoice: modelChoice,
    userRequestChoice: userRequestChoice,
    contextTrust: contextTrust,
    proposal: proposal,
  );

  switch (kind) {
    case 'select':
      final descriptions = array(field(request, 'optionDescriptions'));
      final options = array(field(request, 'options')) ?? const [];
      return build(
        kind: 'select',
        multiple: truthy(field(request, 'multiple')),
        options: [
          for (final (index, option) in options.indexed)
            InteractionOption(
              text(option) ?? '',
              text(option) ?? '',
              descriptions != null &&
                      index < descriptions.length &&
                      truthy(descriptions[index])
                  ? text(descriptions[index])
                  : null,
              // Only the last option is the agent's "Other".
              index == options.length - 1 && text(option) == askOtherLabel,
            ),
        ],
      );
    case 'confirm':
      final choice = field(request, 'userRequestChoice');
      final choiceLabel = str(field(choice, 'label'));
      return build(
        kind: 'confirm',
        confirmLabel: text(field(request, 'confirmLabel')),
        cancelLabel: text(field(request, 'cancelLabel')),
        modelChoice: object(field(request, 'modelChoice')),
        proposal: object(field(request, 'proposal')),
        userRequestChoice: choiceLabel == null
            ? null
            : UserRequestChoice(choiceLabel, field(choice, 'checked') == true),
      );
    case 'editor':
      return build(
        kind: 'editor',
        initialValue: text(field(request, 'prefill')) ?? '',
      );
    default:
      return build(placeholder: text(field(request, 'placeholder')));
  }
}

/// [next] with the IDs its finished replies have in [shown]. A reply that was
/// opened while it was being written has a provisional ID there, and its own
/// in the history; the page knows it by the first, for what is unfolded and
/// where the reader is.
SessionState keepShownIds(List<Message> shown, SessionState next) {
  final known = {for (final message in next.messages) message.id};
  final before = [
    for (final message in shown)
      if (message.role == 'assistant' &&
          message.content.trim().isNotEmpty &&
          !known.contains(message.id))
        message,
  ];
  if (before.isEmpty) return next;
  final had = {for (final message in shown) message.id};
  return next.copyWith(
    messages: [
      for (final message in next.messages)
        if (message.role == 'assistant' &&
            !message.isPartial &&
            !had.contains(message.id))
          message.copyWith(id: _takeShown(before, message)?.id)
        else
          message,
    ],
  );
}

Message? _takeShown(List<Message> before, Message message) {
  final index = before.indexWhere(
    (it) => it.isPartial
        ? message.content.startsWith(it.content)
        : message.content == it.content,
  );
  return index < 0 ? null : before.removeAt(index);
}

/// A `GET /api/sessions/:id/snapshot` reply (decoded JSON) as client state.
SessionState snapshotState(Object? raw, {Now now = systemNow}) {
  final sessionJson = field(raw, 'session');
  if (sessionJson == null) {
    throw const FormatException('snapshot without a session');
  }
  final session = Session.fromJson(sessionJson);
  final partial = piPartialMessage(field(raw, 'partialMessage'), now: now);
  final notices = [
    for (final (index, item)
        in (array(field(raw, 'notifications')) ?? const [])
            .where((it) => str(field(it, 'method')) == 'notify')
            .indexed)
      piNotification(item, index: index, now: now),
  ];
  final messages = interleave(
    piHistory(
      array(field(raw, 'history')) ?? const [],
      now: now,
      running: array(field(raw, 'operations')) ?? const [],
    ),
    notices,
  );
  final run = field(raw, 'run');
  final watermark = field(raw, 'watermark');
  final agent = field(raw, 'agent');
  final model = field(agent, 'model');
  final sandbox = field(raw, 'sandbox');
  final queue = field(raw, 'queue');
  return SessionState(
    session: session,
    runnerStatus: text(field(sessionJson, 'runnerState')) ?? 'stopped',
    run: run == null
        ? null
        : RunState(
            id: text(field(run, 'id')),
            status: text(field(run, 'status')) ?? 'undefined',
            startedAt: truthy(field(run, 'startedAt'))
                ? at(field(run, 'startedAt'), now)
                : null,
            endedAt: truthy(field(run, 'endedAt'))
                ? at(field(run, 'endedAt'), now)
                : null,
            failureReason: text(field(run, 'failureReason')),
            verification: field(run, 'verification') is Map
                ? CheckRound.fromJson(field(run, 'verification'))
                : null,
          ),
    // A snapshot taken mid-stream carries the live partial separately.
    messages: partial != null
        ? [...messages.where((it) => it.id != partial.id), partial]
        : messages,
    interactions: [
      for (final item in array(field(raw, 'interactions')) ?? const [])
        interactionFromJson(item),
    ],
    delegations: chatDelegations(field(raw, 'delegations')),
    queue: queueItems(field(queue, 'steering'), field(queue, 'followUp')),
    notSent: notSentMessages(field(raw, 'notSent')),
    cursor:
        '${text(field(watermark, 'epoch')) ?? '0'}:'
        '${text(field(watermark, 'sequence')) ?? '0'}',
    runnerEpoch:
        text(field(watermark, 'epoch')) ??
        text(field(sessionJson, 'runnerEpoch')) ??
        '0',
    selectedModelId: truthy(field(model, 'id'))
        ? text(field(model, 'id'))
        : null,
    selectedModelProvider: truthy(field(model, 'provider'))
        ? text(field(model, 'provider'))
        : null,
    thinkingLevel: _oneOf(str(field(agent, 'thinkingLevel')), thinkingLevels),
    approvalMode: _oneOf(str(field(agent, 'approvalMode')), approvalModes),
    defaultApprovalMode: _oneOf(
      str(field(agent, 'defaultApprovalMode')),
      approvalModes,
    ),
    widgets: {
      for (final MapEntry(:key, :value)
          in (object(field(raw, 'widgets')) ?? const {}).entries)
        key: [
          for (final line in array(value) ?? const []) text(line) ?? 'null',
        ],
    },
    statuses: {
      for (final MapEntry(:key, :value)
          in (object(field(raw, 'statuses')) ?? const {}).entries)
        key: text(value) ?? 'null',
    },
    sandbox: truthy(sandbox) && field(sandbox, 'active') is bool
        ? SandboxStatus(
            field(sandbox, 'active')! as bool,
            str(field(sandbox, 'reason')),
          )
        : null,
  );
}

String? _oneOf(String? value, Set<String> allowed) =>
    value != null && allowed.contains(value) ? value : null;
