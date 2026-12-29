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

/// A system message for display: the Gateway's sentence about a limit in the
/// app's words, anything else as sent.
String systemNotice(AppLocalizations l10n, String text) {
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
