import 'package:flutter/widgets.dart';
import 'package:pirc_client/pirc_client.dart';

import '../l10n/app_localizations.dart';
import 'format.dart';

/// A session's name for display: the placeholder in the app's words.
String sessionTitle(AppLocalizations l10n, String name) =>
    name == placeholderSessionName ? l10n.sessionUntitled : name;

/// A question's title for display: the agent's approval titles and Claude
/// Code's new-session question in the app's words, anything else as sent. In
/// a Claude Code conversation ([claudeCode]) an approval does not name the
/// pirc modes it has no part in.
String questionTitle(
  AppLocalizations l10n,
  String title, {
  bool claudeCode = false,
}) => switch (title) {
  autoModeApprovalTitle =>
    claudeCode ? l10n.claudeCodeAllowDangerTitle : l10n.approvalAutoModeTitle,
  readOnlyApprovalTitle =>
    claudeCode ? l10n.claudeCodeAllowTitle : l10n.approvalReadOnlyTitle,
  claudeCodeNewSessionTitle => l10n.claudeCodeNewSessionTitle,
  _ => title,
};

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
/// Claude Code's fixed reasons are shown in the app's words, the command and
/// any other reason (the classifier's) as sent. Claude Code's new-session
/// question has a fixed message. Anything else, or a message under another
/// title, is shown as sent.
String questionMessage(AppLocalizations l10n, String title, String message) {
  if (title == claudeCodeNewSessionTitle &&
      message == claudeCodeNewSessionMessage) {
    return l10n.claudeCodeNewSessionMessage;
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
  return reason;
}

/// What goes between two of the app's sentences: Chinese takes no space.
String sentenceGap(AppLocalizations l10n) =>
    l10n.localeName.startsWith('zh') ? '' : ' ';

/// A notice or failure of a Claude Code run for display: the fixed ones in
/// the app's words, with what varies in them; anything else as sent.
String claudeCodeText(BuildContext context, String text) {
  final l10n = AppLocalizations.of(context);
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
