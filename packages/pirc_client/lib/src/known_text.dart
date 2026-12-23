/// Fixed English text the Gateway and the agent send, which clients show in
/// their own words. The values mirror `pirc_protocol`
/// (`crates/pirc-protocol/src/lib.rs`).
library;

/// The option the agent adds after the options of every select question;
/// picking it asks for typed text.
const askOtherLabel = 'Other (type your own answer)';

/// A new session's name until its title replaces it.
const placeholderSessionName = 'New session';

/// The titles of the agent's approval questions in auto and read-only mode.
const autoModeApprovalTitle =
    'Auto mode: allow a potentially dangerous action?';
const readOnlyApprovalTitle = 'Read-only mode: allow this action?';

/// The hint of the agent's typed answer (`ask_user_question`'s input).
const askInputPlaceholder = 'Enter your answer';

/// The kinds of action an approval question names before
/// `(<tool>, in <place>):`, in `crates/pirc-agent/src/auto_mode/mod.rs`
/// (`approve`).
const approvalLabelFileChange = 'File change';
const approvalLabelInput = 'Input';
const approvalLabelScript = 'Script';
const approvalLabelCommand = 'Command';

/// A file read, which only Claude Code's approval questions name
/// (`crates/pirc-agent/src/claude_code/adapter.rs`).
const approvalLabelFileRead = 'File read';

/// The reasons of Claude Code's approval questions; the last two are followed
/// by a path.
const claudeCodeRunReason = 'Claude Code asks to run a command';
const claudeCodeChangeReason = 'Claude Code asks to change ';
const claudeCodeReadReason = 'Claude Code asks to read ';

/// The question asked before a new session replaces a lost transcript.
const claudeCodeNewSessionTitle = 'Start a new Claude Code session?';
const claudeCodeNewSessionMessage =
    'Claude Code no longer has the transcript of this conversation, so it '
    'cannot continue where it left off. The history in pirc stays, but a new '
    'session will not remember it.';

/// Claude Code's notices and failures, from
/// `crates/pirc-agent/src/claude_code/`: a run that used a key, a failure by
/// its first sentence (the program's own words may follow in parentheses),
/// and the usage limit (when it resets may follow).
final claudeCodeKeyNotice = RegExp(
  r'^This run uses an API key \((.*)\), and is billed to it rather than to a '
  r'Claude subscription\.$',
);
const claudeCodeNoNewSessionError =
    'Claude Code no longer has the transcript of this conversation, and no new '
    'session was started.';
const claudeCodeSignedOutError =
    'Claude Code is not signed in on this node, or its sign-in expired. Open a '
    'terminal on the node and sign in there.';
const claudeCodeBillingError = "Claude Code's request was refused for billing.";
const claudeCodeNoAnswerError =
    "Anthropic's service did not answer Claude Code.";
const claudeCodeRequestFailedError = "Claude Code's request failed.";
const claudeCodeLimitReachedText = "Claude Code's usage limit is reached.";
const claudeCodeLimitCloseText = 'Claude Code is close to its usage limit.';
final claudeCodeResets = RegExp(r'^ It resets at (.+)\.$');
