import '../l10n/app_localizations.dart';
import 'antigravity.dart';
import 'claude_code.dart';

/// The Gateway's and the Node's refusals: the code they send, and for a code
/// that stands for many refusals the sentence, which holds the value too.
/// `error_words_test.dart` fails when a code has no words.
String errorWords(AppLocalizations l10n, String code, String message) {
  // In English the server's sentence says it best, except where the app has
  // to fit its own buttons.
  if (l10n.localeName == 'en') {
    return code == 'budget_unlimited'
        ? l10n.errorByCode(code, message)
        : message;
  }
  for (final (pattern, words) in valuedReasons) {
    final match = RegExp('^(?:$pattern)\$').firstMatch(message);
    if (match != null) return words(l10n, match[1]!);
  }
  for (final (reason, pattern) in refusalReasons) {
    if (RegExp('^(?:$pattern)\$').hasMatch(message)) {
      return l10n.errorByReason(reason, message);
    }
  }
  // Why a node is not ready is in the sentence, which these know.
  final unready = switch (code) {
    'antigravity_node_unready' => antigravityRefusalText(l10n, message),
    'claude_code_node_unready' => claudeCodeRefusalText(l10n, message),
    _ => null,
  };
  if (unready != null) return unready;
  final words = l10n.errorByCode(code, message);
  // A code for many refusals says too little alone: the sentence stays.
  return _broad.contains(code) && words != message
      ? l10n.errorWithSentence(words, message)
      : words;
}

/// The codes that do not say which refusal it was.
const _broad = {
  'browser_error',
  'conflict',
  'forbidden',
  'internal_error',
  'invalid_input',
  'invalid_transition',
  'limit_reached',
  'node_error',
  'not_found',
  'runner_unavailable',
};

/// The sentences that hold a value.
final valuedReasons = <(String, String Function(AppLocalizations, String))>[
  (
    r'The project config is invalid: ([\s\S]*)',
    (l10n, value) => l10n.errorProjectConfig(value),
  ),
  (
    r'A picture is at most (\d+) px on either side',
    (l10n, value) => l10n.errorPictureSize(value),
  ),
  (
    r'A prompt holds at most (\d+) characters',
    (l10n, value) => l10n.errorPromptLong(value),
  ),
  (
    r'The endpoint rejected the API key \(HTTP (\d+)\).*',
    (l10n, value) => l10n.errorEndpointKey(value),
  ),
  (
    r'The endpoint returned HTTP (\d+) when listing models.',
    (l10n, value) => l10n.errorEndpointStatus(value),
  ),
  (
    r'At most (\d+) devices can be paired; revoke one first',
    (l10n, value) => l10n.errorDevicesMax(value),
  ),
  (
    r'Workspace limit reached: this node accepts at most (\d+) workspaces[\s\S]*',
    (l10n, value) => l10n.errorProjectsMax(value),
  ),
  (r'At most (\d+) schedules', (l10n, value) => l10n.errorSchedulesMax(value)),
  (
    r'(\d+) proposals are already waiting.*',
    (l10n, value) => l10n.errorMemoryProposals(value),
  ),
  (
    r'You already run (\d+) works at once',
    (l10n, value) => l10n.errorWorksMax(value),
  ),
  (
    r"The pot's memory would be over its budget of (\d+) characters",
    (l10n, value) => l10n.errorMemoryBudget(value),
  ),
  (
    r"(\d+) schedule proposals already wait for the user's approval",
    (l10n, value) => l10n.errorScheduleProposals(value),
  ),
];

/// The sentences with their own words, as the server writes them.
const refusalReasons = [
  ('message_size', r'A message is 1 byte to 32 KiB'),
  ('group_members', r'A group has 2 to 16 pots'),
  ('group_host', r'A group has a host'),
  ('group_name', r'A group name is 1 to 60 characters'),
  ('name_length', r'A name is 1 to 60 characters'),
  ('mentions_member', r'Mentions must be members of the thread'),
  ('note_length', r'A note is 1 to 2000 characters'),
  ('picture_type', r'A picture is a PNG, JPEG or WebP image'),
  ('upload_first', r'Upload the picture first'),
  ('work_title', r'A work title is 1 to 200 characters'),
  ('instruction_size', r'An instruction is 1 byte to 32 KiB'),
  (
    'outbound_url',
    r'An outbound allowlist entry is an https:// URL prefix with a host',
  ),
  ('outbound_https', r'Outbound allowlist entries start with https://'),
  ('outbound_many', r'Too many outbound allowlist entries'),
  ('models_many', r'Too many models'),
  ('responsibilities_many', r'Too many responsibilities'),
  ('scopes_many', r'Too many scopes or work locations'),
  ('peers', r'Message peers must be your other pots'),
  ('answers_only', r'A pot that only answers observes nothing'),
  (
    'observe_source',
    r'Observe scopes name a source, except calendar and schedules',
  ),
  ('work_locations_work', r'Only a pot that may start work has work locations'),
  ('work_models_work', r'Only a pot that may start work has work models'),
  ('work_locations_yours', r'Work locations must be your workspaces'),
  (
    'work_model_needed',
    r'Name a work model: none of yours starts without approval',
  ),
  ('autonomy_interval', r'The autonomy interval is 1 hour to 1 year, or off'),
  ('max_works', r'maxConcurrentWorks must be 0 to 16'),
  ('setting_range', r'A setting is out of range'),
  ('reader_model', r'The reader model is not a model this Gateway serves'),
  ('thinking_level', r'Unknown thinking level'),
  ('time_zone', r'Unknown time zone.*'),
  ('calendar_years', r'Calendar dates must be between 1900 and 2200'),
  ('calendar_range', r'Calendar range is outside supported dates'),
  ('event_end', r'End must follow start; maximum event duration is 366 days'),
  (
    'event_fields',
    r'Provide a title up to 200 characters, description up to 20000 and location up to 1000',
  ),
  ('repeat_end', r'Repeat end must not precede start'),
  ('recurrence', r'Invalid recurrence rule'),
  ('local_time', r'Invalid local date and time'),
  ('local_time_form', r'Use a local date and time \(YYYY-MM-DDTHH:mm\)'),
  ('calendar_date', r'Use a valid calendar date \(YYYY-MM-DD\)'),
  ('reminders', r'Use at most five reminders, up to 30 days before start'),
  ('cron_fields', r'cron needs 5 fields.*'),
  ('cron_invalid', r'Invalid cron .*'),
  ('cron_never', r'cron .* never fires'),
  ('at_future', r'at must be in the future'),
  ('at_past', r'.* is in the past'),
  ('prompt_required', r'prompt is required'),
  ('workspace_required', r'workspace is required'),
  ('once_or_repeat', r'Give cron \(repeating\) or at \(once\)'),
  (
    'once_time_passed',
    r'Its one-shot time has passed: give it a new time \(at\) instead',
  ),
  ('run_going', r'Its run .* is still going'),
  ('login_running', r'A login for this provider is already in progress'),
  ('backend_exists', r'Backend ID already exists'),
  ('backend_id', r'Invalid backend ID'),
  ('backend_managed', r'File-managed backends are read-only'),
  ('backend_reserved', r'File-managed backend ID is reserved'),
  ('backend_settings', r'Invalid backend settings'),
  ('backend_url', r'baseUrl: Expected a full http.*'),
  ('auth_session', r'Authorization session is no longer pending'),
  ('auth_sessions_many', r'Too many authorization sessions; try again later'),
  ('auth_input', r'Invalid authorization input'),
  ('auth_response', r'A response is required'),
  ('prompt_gone', r'Prompt is no longer pending'),
  ('model_unconfigured', r'Model is not configured'),
  ('preset_unknown', r'Unknown backend preset'),
  ('endpoint_no_list', r'This endpoint does not list its models.*'),
  ('endpoint_rate', r'The endpoint is rate limiting requests.*'),
  (
    'endpoint_unrecognized',
    r'The endpoint returned an unrecognized model list.',
  ),
  ('endpoint_large', r'The model list is too large to read.'),
  ('settings_unsaved', r'Unable to save backend settings'),
  ('preferences_unsaved', r'Unable to save the preferences'),
  ('setting_unsaved', r'Unable to save the setting'),
  ('pairing_not_pending', r'Pairing request is no longer pending'),
  ('management_not_pending', r'Management request is no longer pending'),
  (
    'management_active',
    r'This device already has an active management request',
  ),
  (
    'pairing_many',
    r'Too many pairing requests are open; try again in a few minutes',
  ),
  ('management_busy', r'Management authorization is temporarily busy'),
  ('management_many', r'Too many management requests for this device'),
  ('push_https', r'A push endpoint must use https'),
  ('quiet_hours', r'Quiet hours need a start and an end that differ'),
  (
    'chat_deleting',
    r'This chat is being deleted. Retry Delete to finish cleanup.',
  ),
  (
    'project_deleting',
    r'This project is being deleted. Retry Delete to finish cleanup.',
  ),
  ('workspace_registered', r'Workspace ID or path is already registered'),
  ('pot_handover_self', r'A pot cannot hand over to itself'),
  ('handover_nothing', r'There is nothing to hand over'),
  ('targets_held', r'Targets must name what the pot holds'),
  ('reason_length', r'A reason is at most 2000 characters'),
  ('pots_max', r'You have the most pots allowed'),
  ('threads_max', r'You have the most threads allowed'),
  ('reminders_max', r'This pot has the most reminders pending'),
  ('approvals_max', r'This pot has the most pending approvals allowed'),
  ('payload_entry', r'Upload exceeds configured limit'),
  ('request_large', r'Request body exceeds configured limit'),
];
