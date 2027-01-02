//! The words of a push, for an app that shows its own language (M8 step 8, S3).
//!
//! `title` and `body` stay English on the wire: the web's service worker shows
//! them as sent. A push whose title (or body) is made from a name also carries
//! `text: {key, args}`, and the Android app words it itself from these; a push
//! whose text is fixed is matched by the exact English below. The body of a
//! push for a confirmation with fixed words carries its key too, and the daily
//! summary carries the key of each title its body lists. The Android app and the
//! service worker mirror all of it (`notifications/KnownText.kt`, `web/sw.js`);
//! a key or string they do not know is shown as sent.

/// `text` of a push: which words, and the names that go into them.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PushText {
    pub key: &'static str,
    pub args: Vec<(&'static str, String)>,
    /// The summary's titles in their order, each with its words; a payload
    /// holds those its body has whole.
    pub items: Vec<(String, PushText)>,
}

impl PushText {
    pub fn new(key: &'static str, args: &[(&'static str, &str)]) -> Self {
        Self {
            key,
            args: args
                .iter()
                .map(|(name, value)| (*name, (*value).to_owned()))
                .collect(),
            items: Vec::new(),
        }
    }
}

/// `{pot}`: "<pot> asks to use a model"; the body is fixed (the model and the
/// work are the pot's request, shown on the approval card).
pub const POT_APPROVAL: &str = "potApproval";
/// `{pot}`: "<pot> needs your approval": an effect approval (the gate asks
/// before one of its actions).
pub const POT_EFFECT_APPROVAL: &str = "potEffectApproval";
/// `{pot}`: "<pot> is blocked by its budget".
pub const POT_BUDGET_BLOCKED: &str = "potBudgetBlocked";
/// `{pot}`: "<pot> has nearly used up its budget".
pub const POT_BUDGET_NEARLY: &str = "potBudgetNearly";
/// `{pot}`: "<pot> asks for more budget".
pub const POT_BUDGET_REQUEST: &str = "potBudgetRequest";
/// `{pot}`: "<pot> proposes a handover".
pub const POT_HANDOVER: &str = "potHandover";
/// `{pot}`: "<pot> replied".
pub const POT_REPLIED: &str = "potReplied";
/// `{pot}`: "<pot> opened work"; the body is fixed (the work's title is the
/// pot's, shown in the thread).
pub const POT_OPENED_WORK: &str = "potOpenedWork";
/// `{pot}`: "<pot> noticed something".
pub const POT_NOTICED: &str = "potNoticed";
/// `{percent}`, such as "80%": "<percent> of the space for files is used".
pub const FILES_NEARLY: &str = "filesNearly";
/// `{schedule}`: "<schedule> finished", "… failed", "… was missed",
/// "… is waiting for you".
pub const SCHEDULE_FINISHED: &str = "scheduleFinished";
pub const SCHEDULE_FAILED: &str = "scheduleFailed";
pub const SCHEDULE_MISSED: &str = "scheduleMissed";
pub const SCHEDULE_WAITING: &str = "scheduleWaiting";
/// `{event, when, timezone}`: "Event reminder: <event>", and "This event is
/// happening now (<when> <timezone>)." or "This event starts at <when>
/// (<timezone>).". `when` is already formatted in the event's time zone.
pub const CALENDAR_NOW: &str = "calendarNow";
pub const CALENDAR_STARTS: &str = "calendarStarts";
/// `{count}`: the daily summary's title; its body lists `items`, and `more` is
/// set when the body holds more titles than `items` words.
pub const SUMMARY: &str = "summary";
/// `{title}`: a title of the summary with no key of its own.
pub const AS_SENT: &str = "asSent";
/// The confirmations with fixed words, as the body of "<name> is waiting for
/// you": `{key}` and the English title, `{schedule}` standing for its name.
pub const CONFIRM_MEMORY_ADD: &str = "confirmMemoryAdd";
pub const CONFIRM_MEMORY_REPLACE: &str = "confirmMemoryReplace";
pub const CONFIRM_MEMORY_REMOVE: &str = "confirmMemoryRemove";
pub const CONFIRM_MEMORY_CHANGE: &str = "confirmMemoryChange";
pub const CONFIRM_EVENT_CREATE: &str = "confirmEventCreate";
pub const CONFIRM_EVENT_UPDATE: &str = "confirmEventUpdate";
pub const CONFIRM_EVENT_DELETE: &str = "confirmEventDelete";
pub const CONFIRM_EVENT_REVIEW: &str = "confirmEventReview";
pub const CONFIRM_SCHEDULE_CREATE: &str = "confirmScheduleCreate";
pub const CONFIRM_SCHEDULE_CHANGE: &str = "confirmScheduleChange";
pub const CONFIRM_SCHEDULE_DELETE: &str = "confirmScheduleDelete";
pub const CONFIRM_GOAL_REPLACE: &str = "confirmGoalReplace";
pub const CONFIRM_GOAL_CLEAR: &str = "confirmGoalClear";
pub const CONFIRM_TODOS_CLEAR: &str = "confirmTodosClear";
pub const CONFIRM_BROWSER_TAKE_OVER: &str = "confirmBrowserTakeOver";
pub const CONFIRM_CLAUDE_CODE_SESSION: &str = "confirmClaudeCodeSession";
pub const CONFIRM_ANTIGRAVITY_SESSION: &str = "confirmAntigravitySession";

const CONFIRMATIONS: &[(&str, &str)] = &[
    (CONFIRM_MEMORY_ADD, "Add USER memory?"),
    (CONFIRM_MEMORY_REPLACE, "Replace USER memory?"),
    (CONFIRM_MEMORY_REMOVE, "Remove USER memory?"),
    (CONFIRM_MEMORY_CHANGE, "Change USER memory?"),
    (CONFIRM_EVENT_CREATE, "Create this event?"),
    (CONFIRM_EVENT_UPDATE, "Save these event changes?"),
    (CONFIRM_EVENT_DELETE, "Delete this event?"),
    (CONFIRM_EVENT_REVIEW, "Review this calendar change?"),
    (CONFIRM_SCHEDULE_CREATE, "Schedule this task?"),
    (CONFIRM_SCHEDULE_CHANGE, "Change the schedule “{schedule}”?"),
    (CONFIRM_SCHEDULE_DELETE, "Delete the schedule “{schedule}”?"),
    (CONFIRM_GOAL_REPLACE, "Replace goal"),
    (CONFIRM_GOAL_CLEAR, "Clear goal"),
    (CONFIRM_TODOS_CLEAR, "Clear todos"),
    (
        CONFIRM_BROWSER_TAKE_OVER,
        "接手瀏覽器 / Take over the browser",
    ),
    (
        CONFIRM_CLAUDE_CODE_SESSION,
        "Start a new Claude Code session?",
    ),
    (
        CONFIRM_ANTIGRAVITY_SESSION,
        "Start a new Antigravity session?",
    ),
];

/// The titles a push made from a name has, to word the summary's list. The
/// prefix comes first: an event's title may end like any other. A session and
/// a schedule that wait read alike.
const TITLES: &[(&str, &str)] = &[
    (CALENDAR_STARTS, "Event reminder: {event}"),
    (POT_APPROVAL, "{pot} asks to use a model"),
    (POT_EFFECT_APPROVAL, "{pot} needs your approval"),
    (POT_BUDGET_BLOCKED, "{pot} is blocked by its budget"),
    (POT_BUDGET_NEARLY, "{pot} has nearly used up its budget"),
    (POT_BUDGET_REQUEST, "{pot} asks for more budget"),
    (POT_HANDOVER, "{pot} proposes a handover"),
    (POT_REPLIED, "{pot} replied"),
    (POT_OPENED_WORK, "{pot} opened work"),
    (SCHEDULE_FINISHED, "{schedule} finished"),
    (SCHEDULE_FAILED, "{schedule} failed"),
    (SCHEDULE_MISSED, "{schedule} was missed"),
    (SCHEDULE_WAITING, "{schedule} is waiting for you"),
    (POT_NOTICED, "{pot} noticed something"),
    (FILES_NEARLY, "{percent} of the space for files is used"),
];

/// The key and name of `title` by the first of `patterns` it has the shape of.
fn matched(patterns: &[(&'static str, &'static str)], title: &str) -> Option<PushText> {
    patterns.iter().find_map(|&(key, pattern)| {
        let Some((before, rest)) = pattern.split_once('{') else {
            return (title == pattern).then(|| PushText::new(key, &[]));
        };
        let (name, after) = rest.split_once('}')?;
        let value = title.strip_prefix(before)?.strip_suffix(after)?;
        (!value.is_empty()).then(|| PushText::new(key, &[(name, value)]))
    })
}

/// The words of a confirmation with fixed words, by its title.
pub fn confirmation_text(title: &str) -> Option<PushText> {
    matched(CONFIRMATIONS, title)
}

/// The words of a push's title, as the summary lists it.
pub fn title_text(title: &str) -> PushText {
    // The fixed titles are matched by their English.
    matched(TITLES, title)
        .filter(|_| title != NOTICED_TITLE)
        .unwrap_or_else(|| PushText::new(AS_SENT, &[("title", title)]))
}

/// Fixed titles and bodies.
pub const QUESTION_BODY: &str = "It needs your answer to go on.";
pub const BUDGET_BLOCKED_BODY: &str =
    "A budget limit is used up. Open the thread to review its limits.";
pub const BUDGET_NEARLY_BODY: &str =
    "A budget limit is nearly used up. Open the thread to review its limits.";
pub const BUDGET_REQUEST_BODY: &str = "Open it to approve or deny.";
pub const HANDOVER_BODY: &str = "Open the thread to review it.";
pub const APPROVAL_BODY: &str = "Open it to review the model and the work it asks for.";
pub const OPENED_WORK_BODY: &str = "Open the thread to see it.";
pub const EFFECT_APPROVAL_BODY: &str = "Review the exact action it wants to take.";
pub const REPLIED_BODY: &str = "Open the thread to read it.";
pub const NOTICED_TITLE: &str = "A pot noticed something";
pub const NOTICED_BODY: &str = "Open it to read what it noticed.";
pub const SCHEDULE_MISSED_BODY: &str = "Allow it to run it now, or dismiss it.";
pub const SCHEDULE_WAITING_BODY: &str = "The scheduled run needs your answer to go on.";
pub const SCHEDULE_RESULT_BODY: &str = "Scheduled run: open it to read the result.";
pub const UPDATE_UNDONE_TITLE: &str = "An update was undone";
pub const UPDATE_UNDONE_BODY: &str =
    "pirc runs the version it had before. Open About and updates for details.";
pub const FILES_NEARLY_BODY: &str =
    "Nothing is removed by itself. Delete files you no longer need, or allow more space.";
pub const TEST_TITLE: &str = "pirc notifications work";
pub const TEST_BODY: &str = "Scheduled runs and anything waiting for you will show up here.";

#[cfg(test)]
mod tests {
    use super::*;

    fn worded(key: &'static str, name: &'static str, value: &str) -> PushText {
        PushText::new(key, &[(name, value)])
    }

    #[test]
    fn a_confirmation_is_worded_by_its_title() {
        for &(key, english) in CONFIRMATIONS {
            let title = english.replace("{schedule}", "Water “the” plants");
            let text = confirmation_text(&title).unwrap();
            assert_eq!(text.key, key, "{title}");
        }
        assert_eq!(
            confirmation_text("Change the schedule “Water”?"),
            Some(worded(CONFIRM_SCHEDULE_CHANGE, "schedule", "Water"))
        );
        assert_eq!(confirmation_text("Deploy to production?"), None);
    }

    #[test]
    fn a_summary_title_is_worded_by_its_shape() {
        for &(key, pattern) in TITLES {
            let name = &pattern[pattern.find('{').unwrap() + 1..pattern.find('}').unwrap()];
            let title = pattern.replace(&format!("{{{name}}}"), "Butler");
            let text = title_text(&title);
            assert_eq!((text.key, text.args[0].1.as_str()), (key, "Butler"));
        }
        assert_eq!(
            title_text("Event reminder: Report finished"),
            worded(CALENDAR_STARTS, "event", "Report finished")
        );
        for title in [NOTICED_TITLE, UPDATE_UNDONE_TITLE, "Something else"] {
            assert_eq!(title_text(title), worded(AS_SENT, "title", title));
        }
    }
}
