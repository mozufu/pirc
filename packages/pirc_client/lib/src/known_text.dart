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

/// The agent's other confirmations with fixed words: `/goal`, `/todos clear`
/// and the browser handover.
const replaceGoalTitle = 'Replace goal';
final replaceGoalMessage = RegExp(
  r'^Replace the [a-z_]+ goal "(.*)"\?$',
  dotAll: true,
);
const clearGoalTitle = 'Clear goal';
const clearGoalMessage = 'Remove the session goal?';
const clearTodosTitle = 'Clear todos';
const clearTodosMessage = 'Delete all current todo items?';
const takeOverBrowserTitle = '接手瀏覽器 / Take over the browser';
const takeOverBrowserInstruction =
    'Open the Browser tab in the side panel and press "Take over". When '
    'finished, press "Return control" there, or confirm here.';

/// What the node asks when an agent wants a folder of its host: whether to
/// change files too, the folder, and the agent's reason.
const addFolderTitle = 'Add this folder to the conversation?';
final addFolderMessage = RegExp(
  r'^The agent asks to read( and change)? the files in (.*?)\n\n'
  r'Reason: (.*)\n\n'
  r'It opens with your next message\. '
  r'You can remove it in the conversation at any time\.$',
  dotAll: true,
);

/// The titles of the Gateway's confirmation cards: a USER memory change, a
/// calendar change and a schedule change.
final memoryProposalTitle = RegExp(
  r'^(Add|Replace|Remove|Change) USER memory\?$',
);
const createEventTitle = 'Create this event?';
const updateEventTitle = 'Save these event changes?';
const deleteEventTitle = 'Delete this event?';
const reviewEventTitle = 'Review this calendar change?';
const createScheduleTitle = 'Schedule this task?';
final changeScheduleTitle = RegExp(
  r'^Change the schedule “(.*)”\?$',
  dotAll: true,
);
final deleteScheduleTitle = RegExp(
  r'^Delete the schedule “(.*)”\?$',
  dotAll: true,
);

/// The buttons of those cards.
const approveButtonLabel = 'Approve';
const rejectButtonLabel = 'Reject';
const deleteButtonLabel = 'Delete';
const saveButtonLabel = 'Save';
const scheduleButtonLabel = 'Schedule';
const keepButtonLabel = 'Keep it';
const declineButtonLabel = "Don't";

/// The hint of the agent's typed answer (`ask_user_question`'s input).
const askInputPlaceholder = 'Enter your answer';

/// The kinds of action an approval question names before
/// `(<tool>, in <place>):`, in `crates/pirc-agent/src/auto_mode/mod.rs`
/// (`approve`).
const approvalLabelFileChange = 'File change';
const approvalLabelInput = 'Input';
const approvalLabelScript = 'Script';
const approvalLabelCommand = 'Command';

/// A file read, which only the approval questions of installed programs name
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

/// The kinds of action only Antigravity's approval questions name
/// (`crates/pirc-agent/src/antigravity/adapter.rs`).
const approvalLabelWebSearch = 'Web search';
const approvalLabelTask = 'Background task';
const approvalLabelPlan = 'Plan';

/// The reasons of Antigravity's approval questions; the one with a trailing
/// space is followed by a path.
const antigravityRunReason = 'Antigravity asks to run a command';
const antigravityChangeReason = 'Antigravity asks to change ';
const antigravityChangeFileReason = 'Antigravity asks to change a file';
const antigravityReadReason = 'Antigravity asks to read a file';
const antigravitySearchReason = 'Antigravity asks to search the web';
const antigravityTaskReason =
    'Antigravity asks to control a command it started';
const antigravityPlanReason = 'Antigravity asks to update its plan';

/// The question asked before a new session replaces a lost one.
const antigravityNewSessionTitle = 'Start a new Antigravity session?';
const antigravityNewSessionMessage =
    'Antigravity no longer has the transcript of this conversation, so it '
    'cannot continue where it left off. The history in pirc stays, but a new '
    'session will not remember it.';

/// Antigravity's notices and failures with fixed words. The sign-in one is
/// followed by the node's command.
const antigravityNoNewSessionError =
    'Antigravity no longer has the transcript of this conversation, and no new '
    'session was started.';
const antigravitySignedOutError =
    'Antigravity is not signed in on this node, or its sign-in expired. Sign '
    'in in a terminal on the node: ';
const antigravityEndedCommandNotice =
    'pirc ended a command Antigravity left running: it keeps none between '
    'messages.';
const antigravityCutOffNotice =
    "Antigravity's answer was cut off at its limit.";

/// "pirc refused Antigravity's {name}: {why}." and its reasons.
final antigravityRefusedNotice = RegExp(
  r"^pirc refused Antigravity's (.+?): (.+)\.$",
);
const antigravityRefusedSettings =
    'it would change settings Antigravity loads without asking';
const antigravityRefusedUnoffered = 'Antigravity conversations do not offer it';
const antigravityRefusedMode = "this workspace's mode does not allow it";

/// The errors of a reply that the provider cut off: its text stays, and the
/// app offers to ask again. The first mirrors `STREAM_INTERRUPTED_MESSAGE` of
/// `crates/pirc-llm-types`, the second the ChatGPT route of `crates/pirc-llm`.
const streamInterruptedError =
    'The reply was interrupted: the connection terminated before the provider '
    'finished it.';
const chatgptEndedEarlyError =
    'The ChatGPT reply ended early (connection terminated).';

/// Whether [error], a failed reply's, says it was cut off.
bool isInterruptedReply(String? error) =>
    error != null &&
    (error.startsWith(streamInterruptedError) ||
        error.startsWith(chatgptEndedEarlyError));
