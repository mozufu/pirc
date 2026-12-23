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
