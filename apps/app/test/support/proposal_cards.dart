/// The three kinds of proposal cards as the Gateway sends them: the English
/// sentences and the same values as data.
library;

import 'harness.dart';
import 'session_fixture.dart';

const memoryMessage =
    'Current memory (u1a2):\nLives in Kyoto and takes the early train.\n\n'
    'Proposed memory:\nLives in Tokyo.\n\n'
    'Your words:\n“I moved to Tokyo last week”\n\n'
    'Your decision is saved immediately. The assistant will see it on its '
    'next turn. USER applies to new chats and coding sessions on every node.';

const memoryProposal = <String, Object?>{
  'code': 'memory_change',
  'values': {
    'action': 'replace',
    'current': {
      'id': 'u1a2',
      'content': 'Lives in Kyoto and takes the early train.',
    },
    'proposed': 'Lives in Tokyo.',
    'quote': 'I moved to Tokyo last week',
  },
};

const calendarMessage =
    'Proposed event: Quarterly planning\n\n'
    'Current event:\n'
    'When: 2026-10-21T09:00 → 2026-10-21T10:00 (Asia/Taipei)\n'
    'Location: Room 1\n\n'
    'After approval:\n'
    'When: 2026-10-22T14:00 → 2026-10-22T15:30 (Asia/Taipei)\n'
    'Repeats: {"count":6,"frequency":"weekly","interval":2,"weekdays":[1,4]}\n'
    'Reminders: 10, 60 minutes before\n'
    'Location: The large meeting room on the third floor, east wing\n'
    'Description: Bring the numbers from last quarter and the draft of the '
    'next plan.\n\n'
    'Edit scope: this and following occurrences';

const calendarProposal = <String, Object?>{
  'code': 'calendar_change',
  'values': {
    'operation': 'update',
    'title': 'Quarterly planning',
    'scope': 'following',
    'current': {
      'start': '2026-10-21T09:00',
      'end': '2026-10-21T10:00',
      'timezone': 'Asia/Taipei',
      'allDay': false,
      'location': 'Room 1',
    },
    'after': {
      'start': '2026-10-22T14:00',
      'end': '2026-10-22T15:30',
      'timezone': 'Asia/Taipei',
      'allDay': false,
      'recurrence': {
        'frequency': 'weekly',
        'interval': 2,
        'weekdays': [1, 4],
        'count': 6,
      },
      'reminderMinutes': [10, 60],
      'location': 'The large meeting room on the third floor, east wing',
      'description':
          'Bring the numbers from last quarter and the draft of the next plan.',
    },
  },
};

const scheduleMessage =
    'Morning check\n\nWhere: notes on laptop (a new session each run)\n'
    'When: cron "0 9 * * 1-5" (Asia/Taipei); next 2026-10-22 09:00 '
    '(Asia/Taipei)\nModel: anthropic/claude-opus, thinking high\n'
    'Notifications: only when it needs you\n\n'
    'Read the dashboard of last night and tell me what failed, with the first '
    'error of each job.';

const scheduleProposal = <String, Object?>{
  'code': 'schedule_change',
  'values': {
    'operation': 'create',
    'title': 'Morning check',
    'workspace': {'name': 'notes', 'host': 'laptop'},
    'when': {'cron': '0 9 * * 1-5', 'timezone': 'Asia/Taipei'},
    'next': '2026-10-22 09:00',
    'model': {'name': 'anthropic/claude-opus', 'thinking': 'high'},
    'notify': 'needs_you',
    'prompt':
        'Read the dashboard of last night and tell me what failed, with the '
        'first error of each job.',
  },
};

/// kind: title, English message, data, buttons.
const proposalCards = {
  'memory': (
    'Replace USER memory?',
    memoryMessage,
    memoryProposal,
    'Approve',
    'Reject',
  ),
  'calendar': (
    'Save these event changes?',
    calendarMessage,
    calendarProposal,
    'Save',
    "Don't",
  ),
  'schedule': (
    'Schedule this task?',
    scheduleMessage,
    scheduleProposal,
    'Schedule',
    "Don't",
  ),
};

/// A Gateway whose one session waits on the card of [kind]; [proposal] is
/// what the card carries beside its English, null for an older Gateway.
({FakeGateway gateway, String id}) proposalSession(
  String kind, {
  Object? proposal,
  bool withData = true,
}) {
  final (title, message, data, confirm, cancel) = proposalCards[kind]!;
  final session = FixtureSession('joined-mid-stream.json');
  session.snapshot['interactions'] = [
    {
      'id': kind,
      'kind': 'confirm',
      'runnerEpoch': 0,
      'status': 'pending',
      'request': {
        'title': title,
        'message': message,
        'confirmLabel': confirm,
        'cancelLabel': cancel,
        if (withData) 'proposal': proposal ?? data,
      },
    },
  ];
  return (gateway: session.install(), id: session.id);
}
