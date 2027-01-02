//! The words of an activity summary (P101). The row keeps the English
//! sentence, which older apps show, and beside it a key with its values, which
//! the app words in its own language. Every writer names a [`Text`], so no row
//! is written without both.
//!
//! The app's tests read the keys and value names from the `texts!` block below.
//! A value holds names, numbers, codes and words a user or a pot wrote; it is
//! never translated. `code` and `reason` are the code and sentence of a refusal.

use serde_json::{Map, Value, json};

use super::activity::MAX_SUMMARY;

macro_rules! texts {
    ($($key:literal => $variant:ident { $($field:ident: $type:ty),* },)*) => {
        /// What one activity row says.
        // "deleted" is in rows from before the trash (`trash.rs`), and its
        // words stay known.
        #[allow(dead_code)]
        #[derive(Clone, Debug)]
        pub enum Text {
            $($variant { $($field: $type),* },)*
            /// A row of a test, with no words of its own.
            #[cfg(test)]
            Plain(String),
        }

        impl Text {
            /// `{"key": …, "args": {…}}`, as the row stores it.
            pub fn words(&self) -> Option<Value> {
                let (key, args): (&str, Vec<(&str, Value)>) = match self {
                    $(Self::$variant { $($field),* } => {
                        ($key, vec![$((stringify!($field), json!($field))),*])
                    })*
                    #[cfg(test)]
                    Self::Plain(_) => return None,
                };
                let args: Map<String, Value> = args
                    .into_iter()
                    .map(|(name, value)| (name.to_owned(), clipped(value)))
                    .collect();
                Some(json!({ "key": key, "args": args }))
            }
        }
    };
}

texts! {
    "created" => Created { name: String },
    "updated" => Updated { sections: Vec<String> },
    "paused" => Paused { name: String },
    "resumed" => Resumed { name: String },
    "restored" => Restored { name: String },
    "archived" => Archived { name: String },
    "deleted" => Deleted { name: String },
    "model_requested" => ModelRequested { model: String, title: String },
    "model_allowed" => ModelAllowed { model: String, title: String },
    "model_denied" => ModelDenied { model: String, title: String },
    "reviews_every" => ReviewsEvery { name: String, seconds: i64, reason: String },
    "reviews_off" => ReviewsOff { name: String, reason: String },
    "thinking_set" => ThinkingSet { name: String, level: String, reason: String },
    "reminder_set" => ReminderSet { name: String, at: i64, note: String },
    "reminder_missed" => ReminderMissed { note: String },
    "model_fallback" => ModelFallback { name: String, from: String, to: String, reason: String },
    "review_started" => ReviewStarted {},
    "budget_used" => BudgetUsed { scope: String, unit: String },
    "budget_asked_money" => BudgetAskedMoney { micros: u64 },
    "budget_asked_tokens" => BudgetAskedTokens { tokens: u64 },
    "budget_denied" => BudgetDenied {},
    "budget_granted_money" => BudgetGrantedMoney { micros: u64 },
    "budget_granted_tokens" => BudgetGrantedTokens { tokens: u64 },
    "budget_granted_nothing" => BudgetGrantedNothing {},
    "root_suspended_ceiling" => RootSuspendedCeiling {},
    "root_suspended_wakes" => RootSuspendedWakes { limit: i64, count: i64 },
    "root_suspended_messages" => RootSuspendedMessages { limit: i64, count: i64 },
    "root_suspended_repeat" => RootSuspendedRepeat { count: i64, action: String, target: String },
    "root_suspended_pair" => RootSuspendedPair { pots: Vec<String>, wakes: i64, messages: i64 },
    "root_resumed" => RootResumed {},
    "root_stopped" => RootStopped { count: usize },
    "told_user" => ToldUser { preview: String },
    "handover_proposed" => HandoverProposed { count: usize, to: String },
    "handed_over" => HandedOver { count: usize, to: String },
    "message_to_pot" => MessageToPot { name: String, preview: String },
    "message_in_group" => MessageInGroup { group: String, preview: String },
    "message_to_user" => MessageToUser { preview: String },
    "reply_not_posted" => ReplyNotPosted {},
    "work_opened" => WorkOpened { title: String, model: String },
    "work_instruction" => WorkInstruction { title: String, preview: String },
    "effect_asks" => EffectAsks { op: String, class: String, target: String, session: String, reason: String },
    "effect_allowed_once" => EffectAllowedOnce { op: String, target: String },
    "effect_allowed_for" => EffectAllowedFor { minutes: i64, op: String, target: String },
    "effect_denied" => EffectDenied { op: String, target: String },
    "allowed_by_grant" => AllowedByGrant { op: String, target: String },
    "allowed_by_approval" => AllowedByApproval { op: String, target: String },
    "trust_reset" => TrustReset {},
    "outside_wake" => OutsideWake { source: String },
    "outside_tool" => OutsideTool { tool: String },
    "outside_unanswered" => OutsideUnanswered { tool: String },
    "outside_work_result" => OutsideWorkResult { title: String },
    "outside_confirmed_note" => OutsideConfirmedNote {},
    "outside_note" => OutsideNote {},
    "outside_event" => OutsideEvent {},
    "outside_link_dropped" => OutsideLinkDropped {},
    "outside_restart" => OutsideRestart {},
    "outside_reconnect" => OutsideReconnect {},
    "instruction_not_run" => InstructionNotRun { title: String, code: String, reason: String },
    "tool_refused" => ToolRefused { tool: String, code: String, reason: String },
    "tool_unanswered_work" => ToolUnansweredWork { tool: String },
    "tool_unanswered_pot" => ToolUnansweredPot { tool: String },
    "open_work_refused" => OpenWorkRefused { workspace: String, code: String, reason: String },
    "instruction_refused" => InstructionRefused { title: String, code: String, reason: String },
    "message_refused" => MessageRefused { code: String, reason: String },
    "message_to_pot_refused" => MessageToPotRefused { name: String, code: String, reason: String },
    "pot_not_woken" => PotNotWoken { name: String, code: String, reason: String },
    "mention_not_delivered" => MentionNotDelivered { name: String, code: String, reason: String },
    "message_not_delivered" => MessageNotDelivered { name: String, code: String, reason: String },
    "handover_refused" => HandoverRefused { code: String, reason: String },
    "take_work_refused" => TakeWorkRefused { workspace: String, code: String, reason: String },
    "action_refused" => ActionRefused { what: String, code: String, reason: String },
    "tool_use_refused" => ToolUseRefused { tool: String, code: String, reason: String },
    "event_read_refused" => EventReadRefused { code: String, reason: String },
    "event_note_refused" => EventNoteRefused { code: String, reason: String },
    "budget_request_refused" => BudgetRequestRefused { code: String, reason: String },
    "pirc_updated" => PircUpdated { version: String, from: String },
    "pirc_returned" => PircReturned { version: String, from: String },
    "update_undone" => UpdateUndone { version: String, to: String },
    "moved_to_trash" => MovedToTrash { what: String, id: String, name: String, device: String },
    "brought_back" => BroughtBack { what: String, id: String, name: String, device: String },
    "removed_for_good" => RemovedForGood { what: String, id: String, device: String },
    "removed_by_time" => RemovedByTime { what: String, id: String },
}

/// A value is kept no longer than the summary that holds it.
fn clipped(value: Value) -> Value {
    match value {
        Value::String(text) => match text.char_indices().nth(MAX_SUMMARY) {
            Some((cut, _)) => Value::String(text[..cut].to_owned()),
            None => Value::String(text),
        },
        value => value,
    }
}

/// `summary: reason`, when there is one.
fn with_reason(summary: String, reason: &str) -> String {
    if reason.is_empty() {
        summary
    } else {
        format!("{summary}: {reason}")
    }
}

/// `2 days`, `1 hour`, `90 minutes`; whole units only.
pub(super) fn duration(seconds: i64) -> String {
    let (count, unit) = if seconds % 86_400 == 0 {
        (seconds / 86_400, "day")
    } else if seconds % 3_600 == 0 {
        (seconds / 3_600, "hour")
    } else {
        (seconds / 60, "minute")
    };
    let plural = if count == 1 { "" } else { "s" };
    format!("{count} {unit}{plural}")
}

fn or_user(name: &str) -> &str {
    if name.is_empty() { "the user" } else { name }
}

impl Text {
    /// Why a causal root was suspended: the part of the sentence the root
    /// itself keeps.
    pub(super) fn suspension(&self) -> String {
        match self {
            Self::RootSuspendedCeiling {} => "the rate ceilings stayed exceeded".to_owned(),
            Self::RootSuspendedWakes { limit, count } => {
                format!("{limit} wakes without progress ({count} now)")
            }
            Self::RootSuspendedMessages { limit, count } => {
                format!("{limit} messages without progress ({count} now)")
            }
            Self::RootSuspendedRepeat {
                count,
                action,
                target,
            } => format!(
                "the same purpose repeated {count} times without progress: {action} {target}"
            ),
            Self::RootSuspendedPair {
                pots,
                wakes,
                messages,
            } => format!(
                "the pair {} exchanged {wakes} wakes and {messages} messages without progress",
                pots.join(" and ")
            ),
            _ => String::new(),
        }
    }

    /// The English sentence.
    pub fn summary(&self) -> String {
        match self {
            Self::Created { name } => format!("{name} was created"),
            Self::Updated { sections } => format!("The user changed: {}", sections.join(", ")),
            Self::Paused { name } => format!("The user paused {name}"),
            Self::Resumed { name } => format!("The user resumed {name}"),
            Self::Restored { name } => {
                format!("The user restored {name}; it stays paused until resumed")
            }
            Self::Archived { name } => format!("The user archived {name}"),
            Self::Deleted { name } => format!("The user deleted {name}"),
            Self::ModelRequested { model, title } => format!("Asks to use {model} for \"{title}\""),
            Self::ModelAllowed { model, title } => {
                format!("The user allowed once {model} for \"{title}\"")
            }
            Self::ModelDenied { model, title } => {
                format!("The user denied {model} for \"{title}\"")
            }
            Self::ReviewsEvery {
                name,
                seconds,
                reason,
            } => with_reason(
                format!(
                    "{name} set its autonomy review interval to {}",
                    duration(*seconds)
                ),
                reason,
            ),
            Self::ReviewsOff { name, reason } => {
                with_reason(format!("{name} turned its autonomy reviews off"), reason)
            }
            Self::ThinkingSet {
                name,
                level,
                reason,
            } => with_reason(format!("{name} set its thinking level to {level}"), reason),
            Self::ReminderSet { name, at, note } => format!(
                "{name} set a reminder for {}: {note}",
                super::autonomy::utc(*at)
            ),
            Self::ReminderMissed { note } => {
                format!("Missed a reminder more than a day late: {note}")
            }
            Self::ModelFallback {
                name,
                from,
                to,
                reason,
            } => with_reason(format!("{name} moved from {from} to {to}"), reason),
            Self::ReviewStarted {} => "Autonomy review started".to_owned(),
            Self::BudgetUsed { scope, unit } => format!(
                "{} {unit} budget exhausted {}",
                if scope == "pot" { "Its" } else { "The owner's" },
                if unit == "money" {
                    "this month"
                } else {
                    "today"
                }
            ),
            Self::BudgetAskedMoney { micros } => {
                format!("Asked the user for {micros} more micro-dollars this month")
            }
            Self::BudgetAskedTokens { tokens } => {
                format!("Asked the user for {tokens} more tokens today")
            }
            Self::BudgetDenied {} => "The user denied the budget request".to_owned(),
            Self::BudgetGrantedMoney { micros } => {
                format!("The user approved {micros} more micro-dollars this month")
            }
            Self::BudgetGrantedTokens { tokens } => {
                format!("The user approved {tokens} more tokens today")
            }
            Self::BudgetGrantedNothing {} => "The user approved no increase".to_owned(),
            Self::RootSuspendedCeiling {}
            | Self::RootSuspendedWakes { .. }
            | Self::RootSuspendedMessages { .. }
            | Self::RootSuspendedRepeat { .. }
            | Self::RootSuspendedPair { .. } => {
                format!("Suspended a causal root: {}", self.suspension())
            }
            Self::RootResumed {} => "The user resumed a suspended causal root".to_owned(),
            Self::RootStopped { count } => {
                format!("The user stopped a causal root, failing {count} queued wakes")
            }
            Self::ToldUser { preview } => format!("Told the user: {preview}"),
            Self::HandoverProposed { count, to } => {
                format!("Handover of {count} items to {} proposed", or_user(to))
            }
            Self::HandedOver { count, to } => {
                format!("Handed {count} items over to {}", or_user(to))
            }
            Self::MessageToPot { name, preview } => format!("Message to {name}: {preview}"),
            Self::MessageInGroup { group, preview } => format!("In {group}: {preview}"),
            Self::MessageToUser { preview } => format!("To the user: {preview}"),
            Self::ReplyNotPosted {} => {
                "Reply not posted: you are no longer a member of that group".to_owned()
            }
            Self::WorkOpened { title, model } => format!("Opened \"{title}\" with {model}"),
            Self::WorkInstruction { title, preview } => format!("To \"{title}\": {preview}"),
            Self::EffectAsks {
                op,
                class,
                target,
                session,
                reason,
            } => {
                let mut text = format!(
                    "Asks before {op} ({}) toward {target}",
                    super::gate::class_words(class)
                );
                if !session.is_empty() {
                    text.push_str(&format!(" in its work session {session}"));
                }
                if !reason.is_empty() {
                    text.push_str(&format!(", because: {reason}"));
                }
                text
            }
            Self::EffectAllowedOnce { op, target } => {
                format!("The user allowed once {op} toward {target}")
            }
            Self::EffectAllowedFor {
                minutes,
                op,
                target,
            } => format!("The user allowed for {minutes} minutes {op} toward {target}"),
            Self::EffectDenied { op, target } => format!("The user denied {op} toward {target}"),
            Self::AllowedByGrant { op, target } => {
                format!("{op} toward {target}: allowed by a time-limited grant")
            }
            Self::AllowedByApproval { op, target } => {
                format!("{op} toward {target}: allowed by the user's approval")
            }
            Self::TrustReset {} => {
                "The user reset trust: a fresh context, the conversation is not remembered"
                    .to_owned()
            }
            Self::OutsideWake { source } => format!("Read outside content: a {source} wake"),
            Self::OutsideTool { tool } => format!("Read outside content: used {tool}"),
            Self::OutsideUnanswered { tool } => {
                format!("Read outside content: {tool} ran without the gate's answer")
            }
            Self::OutsideWorkResult { title } => {
                format!("Read outside content: the result of the work \"{title}\"")
            }
            Self::OutsideConfirmedNote {} => {
                "Read outside content: a confirmed note written in an external context".to_owned()
            }
            Self::OutsideNote {} => {
                "Read outside content: a note written in an external context".to_owned()
            }
            Self::OutsideEvent {} => "Read outside content: an observed event".to_owned(),
            Self::OutsideLinkDropped {} => {
                "Read outside content: its node's link dropped during a run".to_owned()
            }
            Self::OutsideRestart {} => {
                "Read outside content: the Gateway restarted while it may have been running"
                    .to_owned()
            }
            Self::OutsideReconnect {} => {
                "Read outside content: it was running while its node was not connected".to_owned()
            }
            Self::InstructionNotRun { title, reason, .. } => {
                format!("Instruction to \"{title}\" was not run: {reason}")
            }
            Self::ToolRefused { tool, reason, .. } => format!("{tool} refused: {reason}"),
            Self::ToolUnansweredWork { tool } => {
                format!("{tool} ran without the gate's answer; the work is external now")
            }
            Self::ToolUnansweredPot { tool } => {
                format!("{tool} ran without the gate's answer; the pot's context is external now")
            }
            Self::OpenWorkRefused {
                workspace, reason, ..
            } => format!("Opening work in {workspace} refused: {reason}"),
            Self::InstructionRefused { title, reason, .. } => {
                format!("Instruction to \"{title}\" refused: {reason}")
            }
            Self::MessageRefused { reason, .. } => format!("Message refused: {reason}"),
            Self::MessageToPotRefused { name, reason, .. } => {
                format!("Message to {name} refused: {reason}")
            }
            Self::PotNotWoken { name, reason, .. } => format!("Did not wake {name}: {reason}"),
            Self::MentionNotDelivered { name, reason, .. } => {
                format!("Mention of {name} not delivered: {reason}")
            }
            Self::MessageNotDelivered { name, reason, .. } => {
                format!("Message to {name} not delivered: {reason}")
            }
            Self::HandoverRefused { reason, .. } => format!("Handover refused: {reason}"),
            Self::TakeWorkRefused {
                workspace, reason, ..
            } => format!("Could not take over work in {workspace}: {reason}"),
            Self::ActionRefused { what, reason, .. } => format!("Could not {what}: {reason}"),
            Self::ToolUseRefused { tool, reason, .. } => format!("Could not use {tool}: {reason}"),
            Self::EventReadRefused { reason, .. } => {
                format!("Could not read an observed event: {reason}")
            }
            Self::EventNoteRefused { reason, .. } => {
                format!("Could not note an observation: {reason}")
            }
            Self::BudgetRequestRefused { reason, .. } => {
                format!("Budget request refused: {reason}")
            }
            Self::PircUpdated { version, from } => {
                format!("pirc was updated from {from} to {version}")
            }
            Self::PircReturned { version, from } => {
                format!("pirc went back from {from} to {version}")
            }
            Self::UpdateUndone { version, to } => {
                format!("The update to {to} was undone; pirc runs {version}")
            }
            Self::MovedToTrash { what, id, .. } => {
                format!("The user moved a {what} to the trash ({id})")
            }
            Self::BroughtBack { what, id, .. } => {
                format!("The user brought a {what} back from the trash ({id})")
            }
            Self::RemovedForGood { what, id, .. } => {
                format!("The user removed a {what} for good ({id})")
            }
            Self::RemovedByTime { what, id } => {
                format!("A {what} was removed for good after its time in the trash ({id})")
            }
            #[cfg(test)]
            Self::Plain(text) => text.clone(),
        }
    }
}
