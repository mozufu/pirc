//! Pushes about pots (plans/roadmap.md M8 step 0.3–0.4). Each names its
//! category and what it opens; none carries a pot's reply or other content
//! the app must read from the Gateway. A pot's name is the user's and may be
//! in a title; what a pot wrote or chose (a work's title, a reply, a note, a
//! model it asks for) is not in a title or a body.

use rusqlite::Connection;
use serde_json::json;

use crate::push::text::{self, PushText};
use crate::push::{Category, PushMessage};

fn pot_name(conn: &Connection, pot_id: &str) -> String {
    super::threads::pot_name(conn, pot_id)
}

/// A pot asks to use a model for work (E25): it needs the user. The request
/// names the provider, the model and the work, all of which the pot chose;
/// the approval card shows them, the push does not.
pub fn approval(conn: &Connection, approval: &super::approvals::Approval) -> PushMessage {
    let pot = pot_name(conn, &approval.pot_id);
    PushMessage {
        title: format!("{pot} asks to use a model"),
        body: text::APPROVAL_BODY.to_owned(),
        tag: format!("approval:{}", approval.id),
        target: json!({ "approvalId": approval.id }),
        category: Some(Category::NeedsYou),
        interaction: None,
        text: Some(PushText::new(text::POT_APPROVAL, &[("pot", &pot)])),
    }
}

/// A pot's effect waits for the user's approval card (plans/security.md,
/// Step 3). Like every push it names no content: the card shows the exact
/// action.
pub fn effect_approval(conn: &Connection, approval: &super::gate::EffectApproval) -> PushMessage {
    // The work of a deleted pot has no pot: its card names the pot it had.
    let name = match (&approval.pot_id, &approval.pot_name) {
        (Some(pot_id), _) => pot_name(conn, pot_id),
        (None, Some(name)) => name.clone(),
        (None, None) => String::new(),
    };
    effect_approval_push(&name, &approval.id, approval.pot_id.as_deref())
}

fn effect_approval_push(pot: &str, approval_id: &str, pot_id: Option<&str>) -> PushMessage {
    let mut target = json!({ "effectApprovalId": approval_id });
    if let Some(pot_id) = pot_id {
        target["potId"] = json!(pot_id);
    }
    PushMessage {
        title: format!("{pot} needs your approval"),
        body: text::EFFECT_APPROVAL_BODY.to_owned(),
        tag: format!("effect-approval:{approval_id}"),
        target,
        category: Some(Category::NeedsYou),
        interaction: None,
        text: Some(PushText::new(text::POT_EFFECT_APPROVAL, &[("pot", pot)])),
    }
}

/// One of a pot's own caps is used up: its model work waits for the user.
/// The tag and the activity key make this once per cap and window.
pub fn budget_exhausted(
    conn: &Connection,
    pot_id: &str,
    thread_id: &str,
    key: &str,
) -> PushMessage {
    let pot = pot_name(conn, pot_id);
    PushMessage {
        title: format!("{pot} is blocked by its budget"),
        body: text::BUDGET_BLOCKED_BODY.to_owned(),
        tag: format!("budget-exhausted:{pot_id}:{key}"),
        target: json!({ "potId": pot_id, "threadId": thread_id }),
        category: Some(Category::NeedsYou),
        interaction: None,
        text: Some(PushText::new(text::POT_BUDGET_BLOCKED, &[("pot", &pot)])),
    }
}

/// One of a pot's own caps is nearly used up, once per cap and window.
pub fn budget_nearly(conn: &Connection, pot_id: &str, thread_id: &str, key: &str) -> PushMessage {
    let pot = pot_name(conn, pot_id);
    PushMessage {
        title: format!("{pot} has nearly used up its budget"),
        body: text::BUDGET_NEARLY_BODY.to_owned(),
        tag: format!("budget-nearly:{pot_id}:{key}"),
        target: json!({ "potId": pot_id, "threadId": thread_id }),
        category: Some(Category::NeedsYou),
        interaction: None,
        text: Some(PushText::new(text::POT_BUDGET_NEARLY, &[("pot", &pot)])),
    }
}

/// A pot asks for more budget: it needs the user.
pub fn budget_request(conn: &Connection, request: &super::budget::BudgetRequest) -> PushMessage {
    let pot = pot_name(conn, &request.pot_id);
    PushMessage {
        title: format!("{pot} asks for more budget"),
        body: text::BUDGET_REQUEST_BODY.to_owned(),
        tag: format!("budget-request:{}", request.id),
        target: json!({ "budgetRequestId": request.id }),
        category: Some(Category::NeedsYou),
        interaction: None,
        text: Some(PushText::new(text::POT_BUDGET_REQUEST, &[("pot", &pot)])),
    }
}

/// A pot proposes a handover: it needs the user.
pub fn handover(conn: &Connection, pot_id: &str, card: &super::threads::Message) -> PushMessage {
    let pot = pot_name(conn, pot_id);
    PushMessage {
        title: format!("{pot} proposes a handover"),
        body: text::HANDOVER_BODY.to_owned(),
        tag: format!("thread-message:{}", card.id),
        target: json!({ "potId": pot_id, "threadId": card.thread_id }),
        category: Some(Category::NeedsYou),
        interaction: None,
        text: Some(PushText::new(text::POT_HANDOVER, &[("pot", &pot)])),
    }
}

/// A pot replied in a thread: done. The reply itself stays in the thread.
pub fn reply(conn: &Connection, pot_id: &str, message: &super::threads::Message) -> PushMessage {
    let pot = pot_name(conn, pot_id);
    PushMessage {
        title: format!("{pot} replied"),
        body: text::REPLIED_BODY.to_owned(),
        tag: format!("thread:{}", message.thread_id),
        target: json!({ "potId": pot_id, "threadId": message.thread_id }),
        category: Some(Category::Done),
        interaction: None,
        text: Some(PushText::new(text::POT_REPLIED, &[("pot", &pot)])),
    }
}

/// A pot opened work: progress (off by default). The work's title is the
/// pot's; it stays in the thread.
pub fn work_opened(conn: &Connection, pot_id: &str, card: &super::threads::Message) -> PushMessage {
    let pot = pot_name(conn, pot_id);
    PushMessage {
        title: format!("{pot} opened work"),
        body: text::OPENED_WORK_BODY.to_owned(),
        tag: format!("thread-message:{}", card.id),
        target: json!({ "potId": pot_id, "threadId": card.thread_id }),
        category: Some(Category::Progress),
        interaction: None,
        text: Some(PushText::new(text::POT_OPENED_WORK, &[("pot", &pot)])),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The effect approval push words its title from the pot's name, has a
    /// fixed body and opens the card; it names nothing of the action.
    #[test]
    fn an_effect_approval_push_carries_its_text() {
        let message = effect_approval_push("Butler", "eappr1", Some("p-butler"));
        assert_eq!(message.title, "Butler needs your approval");
        assert_eq!(message.body, text::EFFECT_APPROVAL_BODY);
        assert_eq!(message.tag, "effect-approval:eappr1");
        assert_eq!(
            message.target,
            json!({ "effectApprovalId": "eappr1", "potId": "p-butler" })
        );
        assert_eq!(message.category, Some(Category::NeedsYou));
        assert_eq!(
            message.text,
            Some(PushText::new("potEffectApproval", &[("pot", "Butler")]))
        );
    }
}
