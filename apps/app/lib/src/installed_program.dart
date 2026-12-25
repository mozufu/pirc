/// A Work conversation can run one of the user's own, installed programs in
/// place of pirc's agent (Claude Code, Antigravity). Such a conversation
/// offers fewer controls, and its model is fixed.
library;

import 'package:pirc_client/pirc_client.dart';

/// The name of the program a model reference chooses, or null for pirc's
/// agent.
String? installedProgramName(String? provider, String? model) {
  if (isClaudeCode(provider, model)) return claudeCodeName;
  if (isAntigravity(provider, model)) return antigravityName;
  return null;
}

/// The program a conversation runs, from its recorded model.
String? installedProgramOf(SessionState? state) =>
    installedProgramName(state?.selectedModelProvider, state?.selectedModelId);
