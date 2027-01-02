// What an activity row says, in the app's language (P101). The Gateway sends
// a key and its values beside the English sentence (`activity_text.rs`); rows
// stored before it did have the sentence alone, which is recognised here. A
// key or a sentence the app does not know shows as sent.

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:pirc_client/pirc_client.dart';

import '../../l10n/app_localizations.dart';
import '../error_words.dart';
import '../format.dart';
import '../known_text.dart';

/// The row's summary for display.
String activitySummary(BuildContext context, ActivityEntry entry) {
  final l10n = AppLocalizations.of(context);
  var words = entry.words;
  // A stored English sentence reads best as it is.
  if (words == null && l10n.localeName != 'en') {
    words = storedActivityText(entry.kind, entry.summary);
  }
  if (words == null) return entry.summary;
  return activityWords(
        l10n,
        words.key,
        words.args,
        time: (millis) => clockTime(context, millis),
      ) ??
      entry.summary;
}

/// The words of [key] with its [args]; null for a key this app does not know.
/// [time] writes a moment (epoch ms).
String? activityWords(
  AppLocalizations l10n,
  String key,
  Map<String, Object?> args, {
  required String Function(int millis) time,
}) {
  String s(String name) => '${args[name] ?? ''}';
  int n(String name) => switch (args[name]) {
    final num value => value.toInt(),
    _ => 0,
  };
  List<String> list(String name) => [
    for (final item in args[name] as List? ?? const []) '$item',
  ];
  String count(String name) =>
      NumberFormat.decimalPattern(l10n.localeName).format(n(name));
  String join(List<String> items) =>
      items.join(l10n.localeName.startsWith('zh') ? '、' : ', ');
  String because(String text) => s('reason').isEmpty
      ? text
      : l10n.activitySayWithReason(text, s('reason'));
  // A refusal: its code and its sentence, both sent.
  String why() => _why(l10n, s('code'), s('reason'));

  return switch (key) {
    'created' => l10n.activitySayCreated(s('name')),
    'updated' => l10n.activitySayUpdated(
      join([for (final section in list('sections')) _section(l10n, section)]),
    ),
    'paused' => l10n.activitySayPaused(s('name')),
    'resumed' => l10n.activitySayResumed(s('name')),
    'restored' => l10n.activitySayRestored(s('name')),
    'archived' => l10n.activitySayArchived(s('name')),
    'deleted' => l10n.activitySayDeleted(s('name')),
    'model_requested' => l10n.activitySayModelRequested(s('model'), s('title')),
    'model_allowed' => l10n.activitySayModelAllowed(s('model'), s('title')),
    'model_denied' => l10n.activitySayModelDenied(s('model'), s('title')),
    'reviews_every' => because(
      l10n.activitySayReviewsEvery(s('name'), _duration(l10n, n('seconds'))),
    ),
    'reviews_off' => because(l10n.activitySayReviewsOff(s('name'))),
    'thinking_set' => because(
      l10n.activitySayThinkingSet(s('name'), _thinking(l10n, s('level'))),
    ),
    'reminder_set' => l10n.activitySayReminderSet(
      s('name'),
      time(n('at')),
      s('note'),
    ),
    'reminder_missed' => l10n.activitySayReminderMissed(s('note')),
    'model_fallback' => because(
      l10n.activitySayModelFallback(s('name'), s('from'), s('to')),
    ),
    'review_started' => l10n.activitySayReviewStarted,
    'budget_used' => switch ((s('scope'), s('unit'))) {
      ('pot', 'money') => l10n.activitySayBudgetPotMoney,
      ('pot', _) => l10n.activitySayBudgetPotTokens,
      (_, 'money') => l10n.activitySayBudgetOwnerMoney,
      _ => l10n.activitySayBudgetOwnerTokens,
    },
    'budget_asked_money' => l10n.activitySayBudgetAskedMoney(usd(n('micros'))),
    'budget_asked_tokens' => l10n.activitySayBudgetAskedTokens(count('tokens')),
    'budget_denied' => l10n.activitySayBudgetDenied,
    'budget_granted_money' => l10n.activitySayBudgetGrantedMoney(
      usd(n('micros')),
    ),
    'budget_granted_tokens' => l10n.activitySayBudgetGrantedTokens(
      count('tokens'),
    ),
    'budget_granted_nothing' => l10n.activitySayBudgetGrantedNothing,
    'root_suspended_ceiling' => l10n.activitySayRootSuspended(
      l10n.activitySayRootCeiling,
    ),
    'root_suspended_wakes' => l10n.activitySayRootSuspended(
      l10n.activitySayRootWakes(n('count'), n('limit')),
    ),
    'root_suspended_messages' => l10n.activitySayRootSuspended(
      l10n.activitySayRootMessages(n('count'), n('limit')),
    ),
    'root_suspended_repeat' => l10n.activitySayRootSuspended(
      l10n.activitySayRootRepeat(n('count'), s('action'), s('target')),
    ),
    'root_suspended_pair' => l10n.activitySayRootSuspended(
      l10n.activitySayRootPair(join(list('pots')), n('wakes'), n('messages')),
    ),
    'root_resumed' => l10n.activitySayRootResumed,
    'root_stopped' => l10n.activitySayRootStopped(n('count')),
    'told_user' => l10n.activitySayToldUser(s('preview')),
    'handover_proposed' =>
      s('to').isEmpty
          ? l10n.activitySayHandoverProposedYou(n('count'))
          : l10n.activitySayHandoverProposed(n('count'), s('to')),
    'handed_over' =>
      s('to').isEmpty
          ? l10n.activitySayHandedOverYou(n('count'))
          : l10n.activitySayHandedOver(n('count'), s('to')),
    'message_to_pot' => l10n.activitySayMessageToPot(s('name'), s('preview')),
    'message_in_group' => l10n.activitySayMessageInGroup(
      s('group'),
      s('preview'),
    ),
    'message_to_user' => l10n.activitySayMessageToUser(s('preview')),
    'reply_not_posted' => l10n.activitySayReplyNotPosted,
    'work_opened' => l10n.activitySayWorkOpened(s('title'), s('model')),
    'work_instruction' => l10n.activitySayWorkInstruction(
      s('title'),
      s('preview'),
    ),
    'effect_asks' => () {
      var text = l10n.activitySayEffectAsks(
        s('op'),
        s('target'),
        _effectClass(l10n, s('class')),
      );
      if (s('session').isNotEmpty) {
        text = l10n.activitySayEffectInSession(text, s('session'));
      }
      return s('reason').isEmpty
          ? text
          : l10n.activitySayEffectBecause(text, s('reason'));
    }(),
    'effect_allowed_once' => l10n.activitySayEffectAllowedOnce(
      s('op'),
      s('target'),
    ),
    'effect_allowed_for' => l10n.activitySayEffectAllowedFor(
      s('op'),
      s('target'),
      n('minutes'),
    ),
    'effect_denied' => l10n.activitySayEffectDenied(s('op'), s('target')),
    'allowed_by_grant' => l10n.activitySayAllowedByGrant(s('op'), s('target')),
    'allowed_by_approval' => l10n.activitySayAllowedByApproval(
      s('op'),
      s('target'),
    ),
    'trust_reset' => l10n.activitySayTrustReset,
    'outside_wake' => l10n.activitySayOutside(
      l10n.activitySayOutsideWake(_wake(l10n, s('source'))),
    ),
    'outside_tool' => l10n.activitySayOutside(
      l10n.activitySayOutsideTool(s('tool')),
    ),
    'outside_unanswered' => l10n.activitySayOutside(
      l10n.activitySayOutsideUnanswered(s('tool')),
    ),
    'outside_work_result' => l10n.activitySayOutside(
      l10n.activitySayOutsideWorkResult(s('title')),
    ),
    'outside_confirmed_note' => l10n.activitySayOutside(
      l10n.activitySayOutsideConfirmedNote,
    ),
    'outside_note' => l10n.activitySayOutside(l10n.activitySayOutsideNote),
    'outside_event' => l10n.activitySayOutside(l10n.activitySayOutsideEvent),
    'outside_link_dropped' => l10n.activitySayOutside(
      l10n.activitySayOutsideLinkDropped,
    ),
    'outside_restart' => l10n.activitySayOutside(
      l10n.activitySayOutsideRestart,
    ),
    'outside_reconnect' => l10n.activitySayOutside(
      l10n.activitySayOutsideReconnect,
    ),
    'instruction_not_run' => l10n.activitySayInstructionNotRun(
      s('title'),
      why(),
    ),
    'tool_refused' => l10n.activitySayToolRefused(s('tool'), why()),
    'tool_unanswered_work' => l10n.activitySayToolUnansweredWork(s('tool')),
    'tool_unanswered_pot' => l10n.activitySayToolUnansweredPot(s('tool')),
    'open_work_refused' => l10n.activitySayOpenWorkRefused(
      s('workspace'),
      why(),
    ),
    'instruction_refused' => l10n.activitySayInstructionRefused(
      s('title'),
      why(),
    ),
    'message_refused' => l10n.activitySayMessageRefused(why()),
    'message_to_pot_refused' => l10n.activitySayMessageToPotRefused(
      s('name'),
      why(),
    ),
    'pot_not_woken' => l10n.activitySayPotNotWoken(s('name'), why()),
    'mention_not_delivered' => l10n.activitySayMentionNotDelivered(
      s('name'),
      why(),
    ),
    'message_not_delivered' => l10n.activitySayMessageNotDelivered(
      s('name'),
      why(),
    ),
    'handover_refused' => l10n.activitySayHandoverRefused(why()),
    'take_work_refused' => l10n.activitySayTakeWorkRefused(
      s('workspace'),
      why(),
    ),
    'action_refused' => l10n.activitySayActionRefused(
      _what(l10n, s('what')),
      why(),
    ),
    'tool_use_refused' => l10n.activitySayToolUseRefused(s('tool'), why()),
    'event_read_refused' => l10n.activitySayEventReadRefused(why()),
    'event_note_refused' => l10n.activitySayEventNoteRefused(why()),
    'budget_request_refused' => l10n.activitySayBudgetRequestRefused(why()),
    'pirc_updated' => l10n.activitySayPircUpdated(s('version'), s('from')),
    'pirc_returned' => l10n.activitySayPircReturned(s('version'), s('from')),
    'update_undone' => l10n.activitySayUpdateUndone(s('version'), s('to')),
    'moved_to_trash' => l10n.activitySayMovedToTrash(s('what'), s('name')),
    'brought_back' => l10n.activitySayBroughtBack(s('what'), s('name')),
    'removed_for_good' => l10n.activitySayRemovedForGood(s('what')),
    'removed_by_time' => l10n.activitySayRemovedByTime(s('what')),
    _ => null,
  };
}

/// Who did what an entry about a deletion tells: the user, or pirc once the
/// time in the trash was over.
String deletionActor(AppLocalizations l10n, ActivityEntry entry) =>
    entry.words?.key == 'removed_by_time' ? 'pirc' : l10n.chatAuthorYou;

/// The device it was done on; null for a browser and for one that is gone.
String? deletionDevice(AppLocalizations l10n, ActivityEntry entry) =>
    switch (entry.words?.args['device']) {
      final String device when device.isNotEmpty => l10n.activityOnDevice(
        device,
      ),
      _ => null,
    };

/// The causes the Gateway gives in words of their own, which its error codes
/// do not tell apart.
final activityRefusalCauses = <String, String Function(AppLocalizations)>{
  'the sender is paused': (l10n) => l10n.activitySayWhySenderPaused,
  'the sender is archived': (l10n) => l10n.activitySayWhySenderArchived,
  'the receiver is archived': (l10n) => l10n.activitySayWhyReceiverArchived,
  "the sender's message rules do not allow it": (l10n) =>
      l10n.activitySayWhySenderRules,
  "the receiver's message rules do not allow it": (l10n) =>
      l10n.activitySayWhyReceiverRules,
  'the receiver is no longer in the group': (l10n) =>
      l10n.activitySayWhyReceiverLeft,
  'it was claimed already': (l10n) => l10n.activitySayWhyClaimed,
  'it was refused already': (l10n) => l10n.activitySayWhyRefused,
  'it carries no revision of the pot': (l10n) => l10n.activitySayWhyNoRevision,
  'it carries no record of the pot that sent it': (l10n) =>
      l10n.activitySayWhyNoSender,
  "the work is no longer that pot's": (l10n) => l10n.activitySayWhyWorkMoved,
  'the pot is gone': (l10n) => l10n.activitySayWhyPotGone,
  "the pot's settings changed after it was admitted": (l10n) =>
      l10n.activitySayWhySettingsChanged,
  'its model is no longer one the pot starts directly': (l10n) =>
      l10n.activitySayWhyModelNotDirect,
};

String _why(AppLocalizations l10n, String code, String reason) {
  final cause = activityRefusalCauses[reason];
  if (cause != null) return cause(l10n);
  final wake = wakeRefusal(l10n, code, reason);
  return wake != reason ? wake : errorWords(l10n, code, reason);
}

String _section(AppLocalizations l10n, String section) => switch (section) {
  'profile' => l10n.activitySaySectionProfile,
  'work' => l10n.activitySaySectionWork,
  'permissions' => l10n.activitySaySectionPermissions,
  'models' => l10n.activitySaySectionModels,
  'autonomy' => l10n.activitySaySectionAutonomy,
  'trust' => l10n.activitySaySectionTrust,
  _ => section,
};

String _duration(AppLocalizations l10n, int seconds) {
  if (seconds % 86400 == 0) return l10n.activitySayDays(seconds ~/ 86400);
  if (seconds % 3600 == 0) return l10n.activitySayHours(seconds ~/ 3600);
  return l10n.activitySayMinutes(seconds ~/ 60);
}

String _thinking(AppLocalizations l10n, String level) => switch (level) {
  'off' => l10n.thinkingOff,
  'minimal' => l10n.thinkingMinimal,
  'low' => l10n.thinkingLow,
  'medium' => l10n.thinkingMedium,
  'high' => l10n.thinkingHigh,
  'xhigh' => l10n.thinkingXhigh,
  'max' => l10n.thinkingMax,
  _ => level,
};

String _effectClass(AppLocalizations l10n, String value) => switch (value) {
  'read' => l10n.effectClassRead,
  'internal' => l10n.effectClassInternal,
  'reversible_effect' => l10n.effectClassReversible,
  'irreversible_or_outbound' => l10n.effectClassIrreversible,
  'raw_page_access' => l10n.effectClassRawPage,
  _ => value,
};

String _wake(AppLocalizations l10n, String source) => switch (source) {
  'user' => l10n.activitySayWakeUser,
  'group' => l10n.activitySayWakeGroup,
  'dm' => l10n.activitySayWakeDm,
  'approval' => l10n.activitySayWakeApproval,
  'handover' => l10n.activitySayWakeHandover,
  'reminder' => l10n.activitySayWakeReminder,
  'review' => l10n.activitySayWakeReview,
  'budget' => l10n.activitySayWakeBudget,
  'event' => l10n.activitySayWakeEvent,
  _ => source,
};

String _what(AppLocalizations l10n, String what) => switch (what) {
  'set its review interval' => l10n.activitySayWhatReviewInterval,
  'set a reminder' => l10n.activitySayWhatReminder,
  'set its thinking level' => l10n.activitySayWhatThinking,
  'write a note' => l10n.activitySayWhatNote,
  'propose a schedule' => l10n.activitySayWhatSchedule,
  'propose a schedule change' => l10n.activitySayWhatScheduleChange,
  'propose a calendar create' => l10n.activitySayWhatEventCreate,
  'propose a calendar update' => l10n.activitySayWhatEventUpdate,
  'propose a calendar delete' => l10n.activitySayWhatEventDelete,
  _ => what,
};

/// A sentence stored before the Gateway sent keys: which kinds write it, its
/// pattern, the key, and the value each group holds.
typedef _Stored = (Set<String>, String, String, List<String>);

const _lifecycle = {'paused', 'resumed', 'archived', 'restored', 'deleted'};
const _refused = {'refused'};
const _answered = {'approval_answered'};
const _outside = {'context_external'};

const _stored = <_Stored>[
  ({'created'}, r'(.+) was created', 'created', ['name']),
  ({'updated'}, r'The user changed: (.+)', 'updated', ['sections']),
  (_lifecycle, r'The user paused (.+)', 'paused', ['name']),
  (_lifecycle, r'The user resumed (.+)', 'resumed', ['name']),
  (
    _lifecycle,
    r'The user restored (.+); it stays paused until resumed',
    'restored',
    ['name'],
  ),
  (_lifecycle, r'The user archived (.+)', 'archived', ['name']),
  (_lifecycle, r'The user deleted (.+)', 'deleted', ['name']),
  (
    {'awaiting_approval'},
    r'Asks to use (\S+) for "(.*)"',
    'model_requested',
    ['model', 'title'],
  ),
  (
    _answered,
    r'The user allowed once (\S+) for "(.*)"',
    'model_allowed',
    ['model', 'title'],
  ),
  (
    _answered,
    r'The user denied (\S+) for "(.*)"',
    'model_denied',
    ['model', 'title'],
  ),
  (
    _answered,
    r'The user allowed once (\S+) toward (.*)',
    'effect_allowed_once',
    ['op', 'target'],
  ),
  (
    _answered,
    r'The user allowed for (\d+) minutes (\S+) toward (.*)',
    'effect_allowed_for',
    ['minutes', 'op', 'target'],
  ),
  (
    _answered,
    r'The user denied (\S+) toward (.*)',
    'effect_denied',
    ['op', 'target'],
  ),
  (
    {'autonomy_changed'},
    r'(.+?) set its autonomy review interval to (\d+ (?:day|hour|minute))s?(?:: (.*))?',
    'reviews_every',
    ['name', 'seconds', 'reason'],
  ),
  (
    {'autonomy_changed'},
    r'(.+?) turned its autonomy reviews off(?:: (.*))?',
    'reviews_off',
    ['name', 'reason'],
  ),
  (
    {'thinking_adjust'},
    r'(.+?) set its thinking level to (\w+)(?:: (.*))?',
    'thinking_set',
    ['name', 'level', 'reason'],
  ),
  (
    {'reminder_set'},
    r'(.+?) set a reminder for (\d{4}-\d\d-\d\d \d\d:\d\d) UTC: (.*)',
    'reminder_set',
    ['name', 'at', 'note'],
  ),
  (
    _refused,
    r'Missed a reminder more than a day late: (.*)',
    'reminder_missed',
    ['note'],
  ),
  (
    {'fallback'},
    r'(.+?) moved from (\S+) to ([^\s:]+(?::[^\s:]+)*)(?:: (.*))?',
    'model_fallback',
    ['name', 'from', 'to', 'reason'],
  ),
  ({'review'}, r'Autonomy review started', 'review_started', []),
  (
    {'budget_exhausted'},
    r"(Its|The owner's) (money|tokens) budget exhausted (?:this month|today)",
    'budget_used',
    ['scope', 'unit'],
  ),
  (
    {'budget_request'},
    r'Asked the user for (\d+) more micro-dollars this month',
    'budget_asked_money',
    ['micros'],
  ),
  (
    {'budget_request'},
    r'Asked the user for (\d+) more tokens today',
    'budget_asked_tokens',
    ['tokens'],
  ),
  (
    {'budget_request'},
    r'The user denied the budget request',
    'budget_denied',
    [],
  ),
  (
    {'budget_request'},
    r'The user approved (\d+) more micro-dollars this month',
    'budget_granted_money',
    ['micros'],
  ),
  (
    {'budget_request'},
    r'The user approved (\d+) more tokens today',
    'budget_granted_tokens',
    ['tokens'],
  ),
  (
    {'budget_request'},
    r'The user approved no increase',
    'budget_granted_nothing',
    [],
  ),
  (
    {'loop_guard'},
    r'Suspended a causal root: the rate ceilings stayed exceeded',
    'root_suspended_ceiling',
    [],
  ),
  (
    {'loop_guard'},
    r'Suspended a causal root: (\d+) wakes without progress \((\d+) now\)',
    'root_suspended_wakes',
    ['limit', 'count'],
  ),
  (
    {'loop_guard'},
    r'Suspended a causal root: (\d+) messages without progress \((\d+) now\)',
    'root_suspended_messages',
    ['limit', 'count'],
  ),
  (
    {'loop_guard'},
    r'Suspended a causal root: the same purpose repeated (\d+) times without progress: (\S+) (.*)',
    'root_suspended_repeat',
    ['count', 'action', 'target'],
  ),
  (
    {'loop_guard'},
    r'Suspended a causal root: the pair (.+) exchanged (\d+) wakes and (\d+) messages without progress',
    'root_suspended_pair',
    ['pots', 'wakes', 'messages'],
  ),
  (
    {'loop_guard'},
    r'The user resumed a suspended causal root',
    'root_resumed',
    [],
  ),
  (
    {'loop_guard'},
    r'The user stopped a causal root, failing (\d+) queued wakes',
    'root_stopped',
    ['count'],
  ),
  (
    {'loop_guard'},
    r'Did not wake (.+?): (.*)',
    'pot_not_woken',
    ['name', 'reason'],
  ),
  ({'forwarded_to_user'}, r'Told the user: (.*)', 'told_user', ['preview']),
  ({'forwarded_to_user'}, r'To the user: (.*)', 'message_to_user', ['preview']),
  (
    {'handover_proposed'},
    r'Handover of (\d+) items to (.+) proposed',
    'handover_proposed',
    ['count', 'to'],
  ),
  (
    {'assign'},
    r'Handed (\d+) items over to (.+)',
    'handed_over',
    ['count', 'to'],
  ),
  ({'dm'}, r'Message to (.+?): (.*)', 'message_to_pot', ['name', 'preview']),
  (
    {'group_message'},
    r'In (.+?): (.*)',
    'message_in_group',
    ['group', 'preview'],
  ),
  (
    {'work_opened'},
    r'Opened "(.*)" with (\S+)',
    'work_opened',
    ['title', 'model'],
  ),
  (
    {'work_instruction'},
    r'To "(.*?)": (.*)',
    'work_instruction',
    ['title', 'preview'],
  ),
  (
    {'effect_approval'},
    r'Asks before (\S+) \((.+?)\) toward (.*?)(?: in its work session (\S+?))?(?:, because: (.*))?',
    'effect_asks',
    ['op', 'class', 'target', 'session', 'reason'],
  ),
  (
    {'effect_approval'},
    r'(\S+) toward (.*): allowed by a time-limited grant',
    'allowed_by_grant',
    ['op', 'target'],
  ),
  (
    {'effect_approval'},
    r"(\S+) toward (.*): allowed by the user's approval",
    'allowed_by_approval',
    ['op', 'target'],
  ),
  (
    {'trust_reset'},
    r'The user reset trust: a fresh context, the conversation is not remembered',
    'trust_reset',
    [],
  ),
  (_outside, r'Read outside content: a (\w+) wake', 'outside_wake', ['source']),
  (_outside, r'Read outside content: used (\S+)', 'outside_tool', ['tool']),
  (
    _outside,
    r"Read outside content: (\S+) ran without the gate's answer",
    'outside_unanswered',
    ['tool'],
  ),
  (
    _outside,
    r'Read outside content: the result of the work "(.*)"',
    'outside_work_result',
    ['title'],
  ),
  (
    _outside,
    r'Read outside content: a confirmed note written in an external context',
    'outside_confirmed_note',
    [],
  ),
  (
    _outside,
    r'Read outside content: a note written in an external context',
    'outside_note',
    [],
  ),
  (_outside, r'Read outside content: an observed event', 'outside_event', []),
  (
    _outside,
    r"Read outside content: its node's link dropped during a run",
    'outside_link_dropped',
    [],
  ),
  (
    _outside,
    r'Read outside content: the Gateway restarted while it may have been running',
    'outside_restart',
    [],
  ),
  (
    _outside,
    r'Read outside content: it was running while its node was not connected',
    'outside_reconnect',
    [],
  ),
  (
    _refused,
    r'Reply not posted: you are no longer a member of that group',
    'reply_not_posted',
    [],
  ),
  (
    _refused,
    r"(\S+) ran without the gate's answer; the work is external now",
    'tool_unanswered_work',
    ['tool'],
  ),
  (
    _refused,
    r"(\S+) ran without the gate's answer; the pot's context is external now",
    'tool_unanswered_pot',
    ['tool'],
  ),
  (
    _refused,
    r'Instruction to "(.*?)" was not run: (.*)',
    'instruction_not_run',
    ['title', 'reason'],
  ),
  (
    _refused,
    r'Opening work in (\S+) refused: (.*)',
    'open_work_refused',
    ['workspace', 'reason'],
  ),
  (
    _refused,
    r'Instruction to "(.*?)" refused: (.*)',
    'instruction_refused',
    ['title', 'reason'],
  ),
  (_refused, r'Message refused: (.*)', 'message_refused', ['reason']),
  (
    _refused,
    r'Message to (.+?) refused: (.*)',
    'message_to_pot_refused',
    ['name', 'reason'],
  ),
  (_refused, r'Did not wake (.+?): (.*)', 'pot_not_woken', ['name', 'reason']),
  (
    _refused,
    r'Mention of (.+?) not delivered: (.*)',
    'mention_not_delivered',
    ['name', 'reason'],
  ),
  (
    _refused,
    r'Message to (.+?) not delivered: (.*)',
    'message_not_delivered',
    ['name', 'reason'],
  ),
  (_refused, r'Handover refused: (.*)', 'handover_refused', ['reason']),
  (
    _refused,
    r'Could not take over work in (\S+): (.*)',
    'take_work_refused',
    ['workspace', 'reason'],
  ),
  (
    _refused,
    r'Could not read an observed event: (.*)',
    'event_read_refused',
    ['reason'],
  ),
  (
    _refused,
    r'Could not note an observation: (.*)',
    'event_note_refused',
    ['reason'],
  ),
  (
    _refused,
    r'Could not use (\S+): (.*)',
    'tool_use_refused',
    ['tool', 'reason'],
  ),
  (_refused, r'Could not (.+?): (.*)', 'action_refused', ['what', 'reason']),
  (
    _refused,
    r'Budget request refused: (.*)',
    'budget_request_refused',
    ['reason'],
  ),
  // The bare tool name comes after every "… refused" with words before it.
  (_refused, r'([\w.]+) refused: (.*)', 'tool_refused', ['tool', 'reason']),
];

/// The values a stored sentence writes as numbers.
const _numbers = {
  'micros',
  'tokens',
  'count',
  'limit',
  'wakes',
  'messages',
  'minutes',
};

/// The keys whose reason is the pot's own words.
const _potReasons = {
  'reviews_every',
  'reviews_off',
  'thinking_set',
  'model_fallback',
  'effect_asks',
};

const _classWords = {
  'a read': 'read',
  'a change to its own state': 'internal',
  'a reversible effect': 'reversible_effect',
  'an irreversible or outbound effect': 'irreversible_or_outbound',
  'reading a web page itself': 'raw_page_access',
};

/// The key and values of a sentence stored without them; null for any other
/// sentence.
ActivityText? storedActivityText(String kind, String summary) {
  for (final (kinds, pattern, key, names) in _stored) {
    if (!kinds.contains(kind)) continue;
    final match = RegExp('^(?:$pattern)\$', dotAll: true).firstMatch(summary);
    if (match == null) continue;
    final args = <String, Object?>{};
    for (final (i, name) in names.indexed) {
      final value = match[i + 1] ?? '';
      args[name] = switch (name) {
        'sections' => value.split(', '),
        'pots' => value.split(' and '),
        'scope' => value == 'Its' ? 'pot' : 'owner',
        'class' => _classWords[value] ?? value,
        'to' => value == 'the user' ? '' : value,
        'at' => DateTime.parse('${value}Z').millisecondsSinceEpoch,
        'seconds' => _seconds(value),
        _ when _numbers.contains(name) => int.tryParse(value) ?? 0,
        _ => value,
      };
    }
    // A refusal's reason has a code beside it; a pot's own reason has none.
    if (args.containsKey('reason') && !_potReasons.contains(key)) {
      args['code'] = wakeRefusalCode('${args['reason']}') ?? '';
    }
    return ActivityText(key: key, args: args);
  }
  return null;
}

/// `2 day` as seconds.
int _seconds(String words) {
  final [count, unit] = words.split(' ');
  return int.parse(count) *
      switch (unit) {
        'day' => 86400,
        'hour' => 3600,
        _ => 60,
      };
}
