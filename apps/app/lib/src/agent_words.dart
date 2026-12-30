/// The warnings an agent raises on its own (about its configuration, its
/// hooks and a run) and why a model did not answer, in the app's words. The
/// agent and the Gateway send the English sentence;
/// what a parser, a hook or a provider said stays as sent. The answers of
/// slash commands are not here.
library;

import '../l10n/app_localizations.dart';

/// [text] in the app's words; anything else as sent.
String agentNotice(AppLocalizations l10n, String text) {
  if (l10n.localeName == 'en') return text;
  final memory = _memoryConfig.firstMatch(text);
  if (memory != null) {
    return l10n.agentMemoryConfig(
      memory[1]!.startsWith('unknown')
          ? l10n.agentMemoryUnknown
          : l10n.agentMemoryInvalid,
      memory[2]!.split('; ').map((item) => _diagnostic(l10n, item)).join('；'),
    );
  }
  for (final (pattern, words) in agentSentences) {
    final match = RegExp('^(?:$pattern)\$', dotAll: true).firstMatch(text);
    if (match == null) continue;
    return words(l10n, [
      for (var i = 1; i <= match.groupCount; i++) match[i] ?? '',
    ]);
  }
  return _modelError(l10n, text) ?? text;
}

/// Why a model did not answer: pirc's sentence in the app's words, and after
/// it what the provider said, as sent. Null for any other text.
String? _modelError(AppLocalizations l10n, String text) {
  const mark = ' Provider said: ';
  final at = text.indexOf(mark);
  final own = at < 0 ? text : text.substring(0, at);
  for (final (pattern, words) in modelSentences) {
    final match = RegExp('^(?:$pattern)\$').firstMatch(own);
    if (match == null) continue;
    final said = words(l10n, match.groupCount == 0 ? '' : match[1]!);
    return at < 0
        ? said
        : l10n.modelProviderSaid(said, text.substring(at + mark.length));
  }
  return null;
}

/// pirc's sentences for a failed model request, some with a value in them.
final modelSentences = <(String, String Function(AppLocalizations, String))>[
  (r'Model provider is overloaded\.?', (l10n, _) => l10n.modelOverloaded),
  (
    r'The model provider refused or filtered this answer\.',
    (l10n, _) => l10n.modelRefused,
  ),
  (
    r'Model provider request failed \(HTTP 402\): no balance left\.',
    (l10n, _) => l10n.modelNoBalance,
  ),
  (
    r'Model provider request failed \(HTTP 404\): the model was not found\.',
    (l10n, _) => l10n.modelNotFound,
  ),
  (
    r'Model (?:provider )?request failed \((?:HTTP|status) (\d+)\)\.?',
    (l10n, status) => l10n.modelFailedStatus(status),
  ),
  (r'Model provider request failed\.?', (l10n, _) => l10n.modelFailed),
  (
    r'Model request failed; check backend configuration or sign in again',
    (l10n, _) => l10n.modelFailedCheck,
  ),
  (
    r'Model (?:provider rate limit reached|rate limit exceeded)\.?',
    (l10n, _) => l10n.modelRateLimit,
  ),
  (r'Model request timed out\.?', (l10n, _) => l10n.modelTimedOut),
  (r'Model network request failed\.?', (l10n, _) => l10n.modelNetwork),
  (r'Model context window exceeded\.?', (l10n, _) => l10n.modelContextFull),
  (
    r"The provider's answer was not an event stream\.",
    (l10n, _) => l10n.modelNotAStream,
  ),
  (
    r"Your ChatGPT plan's usage limit is reached\. Open Manage usage to check "
        r'it: (\S+)',
    (l10n, url) => l10n.modelChatgptLimit(url),
  ),
  (
    r'Your ChatGPT sign-in ended\. Sign in again in Settings, under model '
        r'providers\.',
    (l10n, _) => l10n.modelChatgptEnded,
  ),
  (
    r'The ChatGPT sign-in could not be renewed \(network or service problem\)\. '
        r'Try again shortly\.',
    (l10n, _) => l10n.modelChatgptRenewal,
  ),
];

final _memoryConfig = RegExp(
  r'^Workspace memory configuration: (unknown fields were ignored|invalid '
  r'fields use defaults or fail closed); valid settings remain in effect\. '
  r'(.*) Fix features\.workspaceMemory in the node config\.json and restart '
  r'the agent\.$',
  dotAll: true,
);

/// One `field: what is wrong` of the workspace memory settings.
String _diagnostic(AppLocalizations l10n, String item) {
  final at = item.lastIndexOf(': ');
  if (at < 0) return item;
  final what = item.substring(at + 2);
  final bound = RegExp(r'^must be (at least|greater than) (.+)$');
  final found = bound.firstMatch(what);
  final words = switch (what) {
    'unknown field (ignored)' => l10n.agentFieldUnknown,
    'expected a supported option' => l10n.agentFieldOption,
    _ when found != null =>
      found[1] == 'at least'
          ? l10n.agentFieldAtLeast(found[2]!)
          : l10n.agentFieldOver(found[2]!),
    _ when what.startsWith('expected ') => l10n.agentFieldType(
      what.substring(9),
    ),
    _ => what,
  };
  return l10n.agentField(item.substring(0, at), words);
}

typedef _Words = String Function(AppLocalizations l10n, List<String> values);

/// The sentences as the agent writes them, with what varies in them.
final agentSentences = <(String, _Words)>[
  (
    r"This workspace's \.pirc/config\.json sets hooks, env, allowedPaths or "
        r'defaultModel; they were ignored because the workspace is not trusted '
        r'\(or they changed since it was trusted\)\. Review and trust them in '
        r"the workspace's Settings\.(?: The ignored defaultModel is (.+)\.)?",
    (l10n, v) => v[0].isEmpty
        ? l10n.agentProjectUntrusted
        : '${l10n.agentProjectUntrusted}${l10n.agentIgnoredModel(v[0])}',
  ),
  (
    r'features\.autoMode\.enabled is retired: set features\.autoMode\.mode to '
        r'"read-only", "auto" or "full-access" instead\. Until then enabled: '
        r'false means full-access \(no approval checks\) and enabled: true '
        r'means auto\.',
    (l10n, v) => l10n.agentAutoModeRetired,
  ),
  (
    r'features\.(\S+) is not a feature and is ignored\.',
    (l10n, v) => l10n.agentNotFeature(v[0]),
  ),
  (
    r'features\.autoMode\.(\S+) is not a setting and is ignored\.',
    (l10n, v) => l10n.agentNotSetting(v[0]),
  ),
  (
    r'features\.autoMode\.(\S+) is not valid; (read-only is used|false is '
        r'used|entries that are not text are ignored|the default is used)\.',
    (l10n, v) => l10n.agentSettingInvalid(v[0], switch (v[1]) {
      'read-only is used' => l10n.agentUsesReadOnly,
      'false is used' => l10n.agentUsesFalse,
      'the default is used' => l10n.agentUsesDefault,
      _ => l10n.agentUsesText,
    }),
  ),
  (
    r'features\.autoMode must be an object; until it is corrected the '
        r'approval mode is read-only\.',
    (l10n, v) => l10n.agentAutoModeObject,
  ),
  (
    r'features\.(\S+)\.enabled must be true or false; \S+ is off until it is '
        r'corrected\.',
    (l10n, v) => l10n.agentFeatureBool(v[0]),
  ),
  (
    r'features\.(\S+) must be an object; \S+ is off until it is corrected\.',
    (l10n, v) => l10n.agentFeatureObject(v[0]),
  ),
  (
    r'Hook matcher "(.*)" is not a valid pattern; the hook runs for every '
        r'tool until it is corrected: (.*)',
    (l10n, v) => l10n.agentHookPattern(v[0], v[1]),
  ),
  (
    r'Hook matcher "(.*)" names the retired code tool; it now applies to ptc\. '
        r'Match "ptc" instead\.',
    (l10n, v) => l10n.agentHookRetired(v[0]),
  ),
  (
    r'Hook (\S+) timed out: (.*)',
    (l10n, v) => l10n.agentHookTimeout(v[0], v[1]),
  ),
  (
    r'Hook (\S+) exited (\S+): (.*)',
    (l10n, v) => l10n.agentHookExited(v[0], v[1], v[2]),
  ),
  (
    r'Hook (\S+) failed to start: (.*)',
    (l10n, v) => l10n.agentHookStart(v[0], v[1]),
  ),
  (
    r'Handoff committed; a panel refresh failed',
    (l10n, v) => l10n.agentHandoffRefresh,
  ),
  (
    r'Compaction succeeded, but cache warm-up failed; the next turn will '
        r'continue normally\.',
    (l10n, v) => l10n.agentWarmUpFailed,
  ),
  (
    r'Tool list: (.+) ignored; ptc and ptc_docs come with any capability',
    (l10n, v) => l10n.agentToolsIgnored(v[0]),
  ),
  (
    r'Tool list: unknown or unavailable capabilities (.+) grant nothing',
    (l10n, v) => l10n.agentToolsUnknown(v[0]),
  ),
  (r'Failed to start run: (.*)', (l10n, v) => l10n.agentRunStart(v[0])),
  (r'Agent loop crashed: (.*)', (l10n, v) => l10n.agentCrashed(v[0])),
  (
    r'A background result could not be recorded: (.*)',
    (l10n, v) => l10n.agentBackgroundResult(v[0]),
  ),
  (
    r"A pot's instruction was not run: (.*)\.",
    (l10n, v) => l10n.agentInstructionNotRun(v[0]),
  ),
  (
    r'Unable to persist the context snapshot; the live inspector is still '
        r'available\.',
    (l10n, v) => l10n.agentContextNotSaved,
  ),
  (
    r'Omitted (\d+) older images? from this model request to fit the (\d+) MiB '
        r'inference limit\. Saved history is unchanged; use /compact to reduce '
        r'the conversation\.',
    (l10n, v) => l10n.agentImagesOmitted(v[0], v[1]),
  ),
  (r'Stopped after (\d+) turns', (l10n, v) => l10n.agentTurnLimit(v[0])),
  (
    r'Stopped after (\d+) turns; team work may still be pending\.',
    (l10n, v) => l10n.agentTurnLimitTeam(v[0]),
  ),
  (
    r'This allowed file operation is outside the checkpoint workspace and will '
        r'not be captured\.',
    (l10n, v) => l10n.agentCheckpointOutside,
  ),
  (
    r'The checkpoint store is full: this change cannot be undone\.',
    (l10n, v) => l10n.agentCheckpointFull,
  ),
  (
    r'The file operation finished, but its checkpoint is incomplete\. Do not '
        r'rely on it for recovery\.',
    (l10n, v) => l10n.agentCheckpointIncomplete,
  ),
  (
    r'Model (\S+) failed \((.*)\); switching to (\S+)',
    (l10n, v) => l10n.agentModelSwitched(
      v[0],
      // The sentence goes into brackets, without its full stop.
      (_modelError(l10n, v[1]) ?? v[1]).replaceFirst(RegExp(r'。$'), ''),
      v[2],
    ),
  ),
  (
    r'Invalid goal history; corrupted snapshots were skipped\.',
    (l10n, v) => l10n.agentGoalHistory,
  ),
  (
    r'Invalid todo history; corrupted snapshots were skipped\.',
    (l10n, v) => l10n.agentTodoHistory,
  ),
  (
    r'Goal paused: used all (\d+) continuation rounds\.',
    (l10n, v) => l10n.agentGoalRounds(v[0]),
  ),
  (
    r'Goal paused: the last run was interrupted or failed\.',
    (l10n, v) => l10n.agentGoalStopped,
  ),
  (r'Goal complete\.', (l10n, v) => l10n.agentGoalComplete),
  (r'Goal blocked: (.*)', (l10n, v) => l10n.agentGoalBlocked(v[0])),
  (r'Skill skipped: (.*)', (l10n, v) => l10n.agentSkillSkipped(v[0])),
  (
    r'Your USER preferences could not be refreshed: (.*); old cached preferences are withheld\.',
    (l10n, v) => l10n.agentPreferences(v[0]),
  ),
  (r'A recap is already running\.', (l10n, v) => l10n.agentRecapRunning),
  (
    r'Recap cancelled or timed out; no partial report was saved\.',
    (l10n, v) => l10n.agentRecapCancelled,
  ),
  (
    r'Recap failed; no partial report was saved\.',
    (l10n, v) => l10n.agentRecapFailed,
  ),
  (
    r'Recap days must be an integer from 1 to 90\.',
    (l10n, v) => l10n.agentRecapDays,
  ),
  (
    r'Recap focus must be at most 2000 characters\.',
    (l10n, v) => l10n.agentRecapFocus,
  ),
  (r'Background task: (.*)', (l10n, v) => l10n.agentBackgroundTask(v[0])),
];
