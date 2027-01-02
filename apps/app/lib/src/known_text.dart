import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:pirc_client/pirc_client.dart';

import '../l10n/app_localizations.dart';
import 'format.dart';

/// A session's name for display: the placeholder in the app's words.
String sessionTitle(AppLocalizations l10n, String name) =>
    name == placeholderSessionName ? l10n.sessionUntitled : name;

/// A question's title for display: the agent's approval titles and an
/// installed program's new-session question in the app's words, anything else
/// as sent. In such a conversation ([external]) an approval does not name the
/// pirc modes it has no part in.
String questionTitle(
  AppLocalizations l10n,
  String title, {
  bool external = false,
}) => switch (title) {
  autoModeApprovalTitle =>
    external ? l10n.claudeCodeAllowDangerTitle : l10n.approvalAutoModeTitle,
  readOnlyApprovalTitle =>
    external ? l10n.claudeCodeAllowTitle : l10n.approvalReadOnlyTitle,
  claudeCodeNewSessionTitle => l10n.claudeCodeNewSessionTitle,
  antigravityNewSessionTitle => l10n.antigravityNewSessionTitle,
  _ => _confirmationTitle(l10n, title) ?? title,
};

/// The title of a confirmation with fixed words, in the app's words; null for
/// any other title.
String? _confirmationTitle(AppLocalizations l10n, String title) {
  final memory = memoryProposalTitle.firstMatch(title);
  if (memory != null) {
    return switch (memory[1]!) {
      'Add' => l10n.confirmMemoryAdd,
      'Replace' => l10n.confirmMemoryReplace,
      'Remove' => l10n.confirmMemoryRemove,
      _ => l10n.confirmMemoryChange,
    };
  }
  final change = changeScheduleTitle.firstMatch(title);
  if (change != null) return l10n.confirmScheduleChange(change[1]!);
  final delete = deleteScheduleTitle.firstMatch(title);
  if (delete != null) return l10n.confirmScheduleDelete(delete[1]!);
  return switch (title) {
    createScheduleTitle => l10n.confirmScheduleCreate,
    createEventTitle => l10n.confirmEventCreate,
    updateEventTitle => l10n.confirmEventUpdate,
    deleteEventTitle => l10n.confirmEventDelete,
    reviewEventTitle => l10n.confirmEventReview,
    replaceGoalTitle => l10n.confirmGoalReplace,
    clearGoalTitle => l10n.confirmGoalClear,
    clearTodosTitle => l10n.confirmTodosClear,
    addFolderTitle => l10n.confirmFolderAdd,
    takeOverBrowserTitle => l10n.confirmBrowserTakeOver,
    _ => null,
  };
}

/// A confirmation button's label for display. Only the confirmations with
/// fixed words are translated: under any other title the label is the asker's.
String buttonLabel(AppLocalizations l10n, String title, String label) {
  if (_confirmationTitle(l10n, title) == null) return label;
  return switch (label) {
    approveButtonLabel => l10n.memoryApprove,
    rejectButtonLabel => l10n.memoryReject,
    deleteButtonLabel => l10n.delete,
    saveButtonLabel => l10n.save,
    scheduleButtonLabel => l10n.confirmScheduleButton,
    keepButtonLabel => l10n.confirmKeepButton,
    declineButtonLabel => l10n.confirmDeclineButton,
    _ => label,
  };
}

/// An option's label for display: the agent's "Other" in the app's words.
String optionLabel(AppLocalizations l10n, InteractionOption option) =>
    option.other ? l10n.questionOther : option.label;

/// A typed answer's hint for display: the agent's in the app's words.
String? inputPlaceholder(AppLocalizations l10n, String? placeholder) =>
    placeholder == askInputPlaceholder
    ? l10n.questionInputPlaceholder
    : placeholder;

/// An approval question's message for display. The agent writes
/// `<label> (<tool>, in <place>):\n\n<text>\n\nReason: <reason>`; the frame and
/// an installed program's fixed reasons are shown in the app's words, the
/// command and any other reason (the classifier's) as sent. Its new-session
/// question has a fixed message. Anything else, or a message under another
/// title, is shown as sent.
String questionMessage(AppLocalizations l10n, String title, String message) {
  if (title == claudeCodeNewSessionTitle &&
      message == claudeCodeNewSessionMessage) {
    return l10n.claudeCodeNewSessionMessage;
  }
  if (title == antigravityNewSessionTitle &&
      message == antigravityNewSessionMessage) {
    return l10n.antigravityNewSessionMessage;
  }
  if (title == replaceGoalTitle) {
    final replace = replaceGoalMessage.firstMatch(message);
    if (replace != null) return l10n.confirmGoalReplaceMessage(replace[1]!);
  }
  if (title == clearGoalTitle && message == clearGoalMessage) {
    return l10n.confirmGoalClearMessage;
  }
  if (title == clearTodosTitle && message == clearTodosMessage) {
    return l10n.confirmTodosClearMessage;
  }
  if (title == addFolderTitle) {
    final asks = addFolderMessage.firstMatch(message);
    if (asks != null) {
      final folder = asks[2]!;
      return [
        asks[1] == null
            ? l10n.confirmFolderAddRead(folder)
            : l10n.confirmFolderAddWrite(folder),
        l10n.confirmFolderAddReason(asks[3]!),
        l10n.confirmFolderAddNote,
      ].join('\n\n');
    }
  }
  // The agent's reason stays as written; the instruction after it is fixed.
  if (title == takeOverBrowserTitle &&
      message.endsWith(takeOverBrowserInstruction)) {
    final reason = message.substring(
      0,
      message.length - takeOverBrowserInstruction.length,
    );
    return '$reason${l10n.confirmBrowserTakeOverMessage}';
  }
  if (title != autoModeApprovalTitle && title != readOnlyApprovalTitle) {
    return message;
  }
  const reasonMark = '\n\nReason: ';
  final cut = message.lastIndexOf(reasonMark);
  if (cut < 0) return message;
  final head = message.substring(0, cut);
  final reason = message.substring(cut + reasonMark.length);
  final textAt = head.indexOf('):\n\n');
  if (textAt < 0) return message;
  final header = head.substring(0, textAt);
  final text = head.substring(textAt + 4);
  final label = <String, String>{
    approvalLabelFileChange: l10n.approvalLabelFileChange,
    approvalLabelInput: l10n.approvalLabelInput,
    approvalLabelScript: l10n.approvalLabelScript,
    approvalLabelCommand: l10n.approvalLabelCommand,
    approvalLabelFileRead: l10n.approvalLabelFileRead,
    approvalLabelWebSearch: l10n.approvalLabelWebSearch,
    approvalLabelTask: l10n.approvalLabelTask,
    approvalLabelPlan: l10n.approvalLabelPlan,
  }.entries.where((e) => header.startsWith('${e.key} (')).firstOrNull;
  if (label == null) return message;
  final where = header.substring(label.key.length + 2);
  final inAt = where.indexOf(', in ');
  if (inAt < 0) return message;
  return l10n.approvalMessage(
    label.value,
    where.substring(0, inAt),
    where.substring(inAt + 5),
    text,
    _approvalReason(l10n, reason),
  );
}

String _approvalReason(AppLocalizations l10n, String reason) {
  if (reason == claudeCodeRunReason) return l10n.claudeCodeRunReason;
  if (reason.startsWith(claudeCodeChangeReason)) {
    return l10n.claudeCodeChangeReason(
      reason.substring(claudeCodeChangeReason.length),
    );
  }
  if (reason.startsWith(claudeCodeReadReason)) {
    return l10n.claudeCodeReadReason(
      reason.substring(claudeCodeReadReason.length),
    );
  }
  if (reason.startsWith(antigravityChangeReason) &&
      reason != antigravityChangeFileReason) {
    return l10n.antigravityChangeReason(
      reason.substring(antigravityChangeReason.length),
    );
  }
  return {
        antigravityRunReason: l10n.antigravityRunReason,
        antigravityChangeFileReason: l10n.antigravityChangeFileReason,
        antigravityReadReason: l10n.antigravityReadReason,
        antigravitySearchReason: l10n.antigravitySearchReason,
        antigravityTaskReason: l10n.antigravityTaskReason,
        antigravityPlanReason: l10n.antigravityPlanReason,
      }[reason] ??
      reason;
}

/// What goes between two of the app's sentences: Chinese takes no space.
String sentenceGap(AppLocalizations l10n) =>
    l10n.localeName.startsWith('zh') ? '' : ' ';

/// A fixed notice or failure of Antigravity's in the app's words; null for
/// any other text.
String? _antigravityText(AppLocalizations l10n, String text) {
  if (text == antigravityNoNewSessionError) return l10n.antigravityNoNewSession;
  if (text == antigravityEndedCommandNotice) {
    return l10n.antigravityEndedCommand;
  }
  if (text == antigravityCutOffNotice) return l10n.antigravityCutOff;
  // The node's command follows.
  if (text.startsWith(antigravitySignedOutError)) {
    return l10n.antigravitySignedOut(
      text.substring(antigravitySignedOutError.length),
    );
  }
  final refused = antigravityRefusedNotice.firstMatch(text);
  if (refused == null) return null;
  final why = switch (refused[2]!) {
    antigravityRefusedSettings => l10n.antigravityRefusedSettings,
    antigravityRefusedUnoffered => l10n.antigravityRefusedUnoffered,
    antigravityRefusedMode => l10n.antigravityRefusedMode,
    final other => other,
  };
  return l10n.antigravityRefused(refused[1]!, why);
}

/// A notice or failure of an installed program's run for display: the fixed
/// ones in the app's words, with what varies in them; anything else as sent.
String claudeCodeText(BuildContext context, String text) {
  final l10n = AppLocalizations.of(context);
  final antigravity = _antigravityText(l10n, text);
  if (antigravity != null) return antigravity;
  final key = claudeCodeKeyNotice.firstMatch(text);
  if (key != null) return l10n.claudeCodeKeyUsed(key[1]!);
  if (text == claudeCodeNoNewSessionError) return l10n.claudeCodeNoNewSession;
  final leads = {
    claudeCodeSignedOutError: l10n.claudeCodeSignedOut,
    claudeCodeBillingError: l10n.claudeCodeBilling,
    claudeCodeNoAnswerError: l10n.claudeCodeNoAnswer,
    claudeCodeRequestFailedError: l10n.claudeCodeRequestFailed,
    claudeCodeLimitReachedText: l10n.claudeCodeLimitReached,
    claudeCodeLimitCloseText: l10n.claudeCodeLimitClose,
  };
  for (final MapEntry(key: sent, value: shown) in leads.entries) {
    if (text == sent) return shown;
    if (!text.startsWith(sent)) continue;
    final rest = text.substring(sent.length);
    // When the limit resets.
    final resets = claudeCodeResets.firstMatch(rest);
    final at = resets == null ? null : DateTime.tryParse(resets[1]!);
    if (at != null) {
      final time = clockTime(context, at.millisecondsSinceEpoch);
      return [shown, l10n.claudeCodeLimitResets(time)].join(sentenceGap(l10n));
    }
    // What the program said, after the fixed sentence.
    if (rest.startsWith(' (') && rest.endsWith(')')) return '$shown$rest';
  }
  return text;
}

final _limitSentence = RegExp(
  r"(This pot's|The account's) (monthly money|daily token) limit has "
  r'(US\$\d+\.\d\d|\d+ tokens) left, too little for the next request\.',
);
const _messagesWait =
    ' Messages wait meanwhile: raise the limit, choose another model, or '
    'take them back.';

/// A sentence of the archive or delete preview, or why a handover item does
/// not fit, in the app's words; anything else as sent. Handovers stored
/// before keep the English sentence, so it is recognised when shown.
String handoverReason(AppLocalizations l10n, String text) {
  final sentences = <(String, String Function(String))>[
    (r'stays with the archived pot', (_) => l10n.retireResponsibilityStays),
    (r'is removed', (_) => l10n.retireResponsibilityRemoved),
    (r'is cancelled', (_) => l10n.retireReminderCancelled),
    (r'goes to the trash with it', (_) => l10n.retireItemToTrash),
    (r'goes on without a pot; you take it over', (_) => l10n.retireWorkGoesOn),
    (r'the group has no host', (_) => l10n.retireGroupNoHost),
    (r'Choose a new host for the group first', (_) => l10n.retireNeedsHost),
    (
      r"The user does not hold a pot's responsibilities",
      (_) => l10n.fitUserNoResponsibilities,
    ),
    (r'The reminder ends', (_) => l10n.fitReminderEnds),
    (r'A group is hosted by a pot', (_) => l10n.fitGroupNeedsPot),
    (r'(.+) may do less', (v) => l10n.fitMayDoLess(v)),
    (r'(.+) may not work there', (v) => l10n.fitMayNotWork(v)),
    (r'(.+) is not in the group', (v) => l10n.fitNotInGroup(v)),
    (
      r'(.+) had this recently; only the user can hand it back',
      (v) => l10n.fitHadRecently(v),
    ),
    (r'It changed or is gone', (_) => l10n.fitChanged),
    (
      r'(\d+) waiting messages and events are dropped',
      (v) => l10n.retireDropsWaiting(v),
    ),
    (
      r'(.+) takes no wakes and does nothing until restored',
      (v) => l10n.retireTakesNoWakes(v),
    ),
    (
      r'(.+) stops at once and goes to the trash',
      (v) => l10n.retireStopsToTrash(v),
    ),
    (
      r'Its conversation, memory, personality and settings, for (\d+) days in the trash',
      (v) => l10n.retireKeptInTrash(v),
    ),
    (
      r'Its activity and its messages in groups, with its name and look, until your retention removes them',
      (_) => l10n.retireKeepsGroupMessages,
    ),
    (
      r'Its session, memory, personality and settings are deleted',
      (_) => l10n.retireDeletesAll,
    ),
    (
      r'Its activity and its messages in threads, with its name(?: and look)?, until your retention removes them',
      (_) => l10n.retireKeepsActivity,
    ),
    (
      r'Its personality, settings and memory; restoring does not take handed-over items back',
      (_) => l10n.retireKeepsSettings,
    ),
  ];
  for (final (pattern, words) in sentences) {
    final match = RegExp('^(?:$pattern)\$').firstMatch(text);
    if (match != null) {
      return words(match.groupCount > 0 ? match[1]! : '');
    }
  }
  return text;
}

/// Why a scheduled run has no answer, in the app's words; a run's own answer
/// and anything else as sent.
String runResultText(AppLocalizations l10n, String result) {
  const notStarted = 'Could not start the run: ';
  return switch (result) {
    'The Gateway stopped while it was starting the run' =>
      l10n.runGatewayStoppedStarting,
    'The Gateway stopped before the task reached the agent' =>
      l10n.runGatewayStoppedBefore,
    'The agent stopped before it took the task' => l10n.runAgentStoppedBefore,
    'The run ended without a final answer' => l10n.runNoAnswer,
    _ when result.startsWith(notStarted) => l10n.runNotStarted(
      result.substring(notStarted.length),
    ),
    _ => result,
  };
}

/// The codes of the Gateway's notices ([NoticeCard]).
const noticeCodes = [
  'reply_stopped',
  'reply_failed',
  'pots_not_woken',
  'session_restarted',
  'budget_request_denied',
  'budget_request_approved',
  'model_approval_denied',
  'effect_denied',
];

/// A notice's code and values in the app's words; null for a code this app
/// does not know. [readOnly] is a pot's point of view, where "you" is the
/// user. [name] is the pot's present name, when it is known.
String? noticeText(
  AppLocalizations l10n,
  String code,
  Map<String, Object?> values, {
  bool readOnly = false,
  String? name,
}) {
  String value(String key) => '${values[key] ?? ''}';
  final pot = name ?? value('name');
  switch (code) {
    case 'reply_stopped':
      return readOnly
          ? l10n.noticeUserStopped(pot)
          : l10n.noticeYouStopped(pot);
    case 'reply_failed':
      return l10n.noticeReplyFailed(pot, _reason(l10n, value('reason')));
    case 'pots_not_woken':
      return [
        l10n.noticeNotAllWoken,
        for (final entry in values['pots'] as List? ?? const [])
          if (entry is Map)
            l10n.noticeNotWoken(
              '${entry['name']}',
              wakeRefusal(l10n, '${entry['code']}', '${entry['reason']}'),
            ),
      ].join('\n');
    case 'session_restarted':
      return l10n.noticeSessionRestarted;
    case 'budget_request_denied':
      return values['noLimit'] == true
          ? l10n.noticeBudgetDismissed
          : l10n.noticeBudgetDenied;
    case 'budget_request_approved':
      final micros = values['amountMicros'];
      final tokens = values['tokens'];
      if (micros is num) {
        return l10n.noticeBudgetApprovedMoney(_dollars(micros.toInt()));
      }
      if (tokens is num) {
        return l10n.noticeBudgetApprovedTokens(
          _tokenCount(l10n, '${tokens.toInt()}'),
        );
      }
      return l10n.noticeBudgetApproved;
    case 'model_approval_denied':
      return l10n.noticeModelDenied(value('title'), value('reason'));
    case 'effect_denied':
      return l10n.noticeEffectDenied(
        value('op'),
        value('target'),
        value('reason'),
      );
  }
  return null;
}

String _dollars(int micros) => 'US\$${(micros / 1000000).toStringAsFixed(2)}';

/// Why a run failed, for display: a limit's sentence in the app's words,
/// anything else as sent.
String _reason(AppLocalizations l10n, String reason) =>
    _limitNotice(l10n, reason);

/// Why a pot was not woken.
String wakeRefusal(AppLocalizations l10n, String code, String reason) {
  final number = RegExp(r'\((\d+)\)').firstMatch(reason)?[1] ?? '';
  return switch (code) {
    'wake_depth' => l10n.noticeWakeDepth(number),
    'wake_fanout' => l10n.noticeWakeFanout(number),
    'root_stopped' => l10n.noticeRootStopped,
    'pot_archived' => l10n.noticePotArchived,
    _ => reason,
  };
}

/// A refused wake: by its code, else by its sentence, else the sentence with
/// the budget limits it names in the app's words.
String wakeRefusalText(AppLocalizations l10n, String? code, String reason) {
  final known =
      code ??
      _wakeSentences.entries
          .where((entry) => entry.value.hasMatch(reason))
          .firstOrNull
          ?.key;
  final words = known == null ? reason : wakeRefusal(l10n, known, reason);
  return words == reason ? _limitNotice(l10n, reason) : words;
}

/// The wake refusals' sentences, to their codes.
final _wakeSentences = {
  'wake_depth': RegExp(r'^The causal root reached its depth limit \(\d+\)$'),
  'wake_fanout': RegExp(r"fan-out limit \(\d+\)$"),
  'root_stopped': RegExp(r'^This causal root was stopped'),
  'pot_archived': RegExp(r'^The pot is archived$'),
};

/// The code of a wake refusal's sentence, for text stored without it; null
/// for any other sentence.
String? wakeRefusalCode(String reason) => _wakeSentences.entries
    .where((entry) => entry.value.hasMatch(reason))
    .firstOrNull
    ?.key;

/// A value the Gateway quoted as a JSON string, as it was.
String _unquoted(String text) {
  try {
    final value = jsonDecode(text);
    return value is String ? value : text;
  } on FormatException {
    return text;
  }
}

/// A notice's English sentence, as messages stored before [NoticeCard] hold
/// it (and as a list's preview shows it), in the app's words; null for any
/// other text.
String? _storedNotice(AppLocalizations l10n, String text, bool readOnly) {
  String? say(String code, [Map<String, Object?> values = const {}]) =>
      noticeText(l10n, code, values, readOnly: readOnly);
  RegExpMatch? match(String pattern) =>
      RegExp(pattern, dotAll: true).firstMatch(text);

  var found = match(r"^You stopped (.+)'s reply\.$");
  if (found != null) return say('reply_stopped', {'name': found[1]});
  found = match(r'^(.+?) could not answer this message: (.*)$');
  if (found != null) {
    return say('reply_failed', {'name': found[1], 'reason': found[2]});
  }
  // A list shows the first line alone.
  const notWoken = 'Not everything here was woken.';
  if (text == notWoken) return l10n.noticeNotAllWoken;
  if (text.startsWith('$notWoken\n\n')) {
    final pots = [
      for (final line in text.substring(notWoken.length + 2).split('\n'))
        if (RegExp(r'^(.+?) was not woken: (.*)$').firstMatch(line)
            case final match?)
          {
            'name': match[1],
            'reason': match[2],
            'code': wakeRefusalCode(match[2]!),
          },
    ];
    return say('pots_not_woken', {'pots': pots});
  }
  if (text.startsWith("The pot's earlier session is gone, ")) {
    return say('session_restarted');
  }
  if (text == 'Budget request denied.') return say('budget_request_denied');
  found = match(
    r'^Budget request approved: (?:(\d+) more micro-dollars this month|'
    r'(\d+) more tokens today|no increase)\.$',
  );
  if (found != null) {
    return say('budget_request_approved', {
      'amountMicros': int.tryParse(found[1] ?? ''),
      'tokens': int.tryParse(found[2] ?? ''),
    });
  }
  found = match(
    r'^Model approval denied for the work titled (".*"), reason (".*")$',
  );
  if (found != null) {
    return say('model_approval_denied', {
      'title': _unquoted(found[1]!),
      'reason': _unquoted(found[2]!),
    });
  }
  found = match(r'^Denied (\S+) toward the target (".*"), reason (".*")$');
  if (found != null) {
    return say('effect_denied', {
      'op': found[1],
      'target': _unquoted(found[2]!),
      'reason': _unquoted(found[3]!),
    });
  }
  return _cardLine(l10n, text);
}

/// A thread's newest line as a list previews it: a Gateway notice or question
/// card in the app's words, anyone else's as written.
String previewLine(
  AppLocalizations l10n,
  String authorKind,
  String line, {
  bool readOnly = false,
}) => authorKind == 'system'
    ? questionTitle(l10n, systemNotice(l10n, line, readOnly: readOnly))
    : line;

/// The line the Gateway writes with a card, which a list previews and a work
/// card shows above itself.
String? _cardLine(AppLocalizations l10n, String text) {
  RegExpMatch? match(String pattern) =>
      RegExp(pattern, dotAll: true).firstMatch(text);
  var found = match(r'^Opened "(.*)" in (.+)\.$');
  if (found != null) return l10n.noticeWorkOpened(found[1]!, found[2]!);
  found = match(r'^Proposes handing over (\d+) items\.$');
  if (found != null) return l10n.noticeHandover(found[1]!);
  found = match(r'^Asks to use (.+?) for "(.*)"\.(?:\n\nReason: (.*))?$');
  if (found != null) {
    return _withReason(
      l10n,
      l10n.noticeAsksModel(found[1]!, found[2]!),
      found[3],
    );
  }
  found = match(
    r'^Budget request: (?:(\d+) more micro-dollars this month|'
    r'(\d+) more tokens today)\.(?:\n\nReason: (.*))?$',
  );
  if (found != null) {
    final line = found[1] != null
        ? l10n.noticeAsksMoney(_dollars(int.parse(found[1]!)))
        : l10n.noticeAsksTokens(_tokenCount(l10n, found[2]!));
    return _withReason(l10n, line, found[3]);
  }
  if (text.startsWith('Loop guard: I suspended this causal root')) {
    return l10n.noticeLoopGuard;
  }
  return null;
}

String _withReason(AppLocalizations l10n, String line, String? reason) =>
    reason == null ? line : '$line\n${l10n.noticeReason(reason)}';

/// A system message for display: the Gateway's sentences in the app's words,
/// anything else as sent. [readOnly] as for [noticeText].
String systemNotice(
  AppLocalizations l10n,
  String text, {
  bool readOnly = false,
}) {
  final stored = _storedNotice(l10n, text, readOnly);
  if (stored != null) return stored;
  final near = _nearlySentence.firstMatch(text);
  if (near != null) {
    final left = near[2]!;
    return near[1] == 'monthly money'
        ? l10n.limitPotMoneyNearly(left)
        : l10n.limitPotTokensNearly(_tokenCount(l10n, left));
  }
  final unpriced = _unpricedSentence.firstMatch(text);
  if (unpriced != null) {
    return l10n.limitUnpriced(_tokenCount(l10n, unpriced[1]!));
  }
  return _limitNotice(l10n, text);
}

/// The number `12000 tokens` starts with, grouped as the language does.
String _tokenCount(AppLocalizations l10n, String text) =>
    NumberFormat.decimalPattern(
      l10n.localeName,
    ).format(int.parse(text.split(' ').first));

final _unpricedSentence = RegExp(
  r'^No price is known for this model, so the money limit cannot count it\. '
  r'A daily limit of (\d+) tokens was set; change it in this pot.s settings\.$',
);

final _nearlySentence = RegExp(
  r"^This pot's (monthly money|daily token) limit is nearly used up: "
  r'(US\$\d+\.\d\d|\d+ tokens) left\.$',
);

String _limitNotice(AppLocalizations l10n, String text) => text
    .replaceAll(_messagesWait, l10n.limitMessagesWait)
    .replaceAllMapped(_limitSentence, (match) {
      final account = match[1] == "The account's";
      final left = match[3]!;
      if (match[2] == 'monthly money') {
        return account
            ? l10n.limitAccountMoney(left)
            : l10n.limitPotMoney(left);
      }
      final tokens = _tokenCount(l10n, left);
      return account
          ? l10n.limitAccountTokens(tokens)
          : l10n.limitPotTokens(tokens);
    });
