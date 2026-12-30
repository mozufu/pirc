//! A finished or undone update leaves one entry in each user's Activity
//! (P101). The Gateway writes it from what the updater says about the last
//! plan, which is usually the new Gateway after the update.

use pirc_release_info::Timestamp;
use pirc_update_plan::socket::PlanView;
use pirc_update_plan::{Action, Plan, State as PlanState};
use rusqlite::{Connection, params};

use super::holding::NEWS_SECONDS;
use crate::app::App;
use crate::pots::activity_text::Text;
use crate::util::new_id;

/// What a row's `outcome` says.
pub fn text(outcome: &str, version: String, other: String) -> Text {
    match outcome {
        "updated" => Text::PircUpdated {
            version,
            from: other,
        },
        "returned" => Text::PircReturned {
            version,
            from: other,
        },
        _ => Text::UpdateUndone { version, to: other },
    }
}

/// The outcome of a plan that ended, with what runs since and the version it
/// left or did not keep; `None` for a plan that changed nothing.
fn ended(last: &PlanView) -> Option<(Plan, &'static str, String, String)> {
    let done = match last.state {
        PlanState::Done => true,
        PlanState::RolledBack => false,
        _ => return None,
    };
    let plan = Plan::from_value(last.plan.clone()).ok()?;
    let (from, to) = (plan.from_version.clone(), plan.to_version.clone());
    let (outcome, version, other) = match (done, plan.action) {
        (true, Action::Update) => ("updated", to, from),
        (true, Action::Rollback) => ("returned", to, from),
        (false, _) => ("undone", from, to),
    };
    Some((plan, outcome, version, other))
}

/// Writes the entry of the last plan, once for each user: asked again, also
/// by a later Gateway, it writes nothing. A plan that ended long ago is no
/// news.
pub fn record(app: &App, last: Option<&PlanView>, now: i64) {
    let Some(last) = last else { return };
    let Ok(at) = Timestamp::parse(&last.updated_at) else {
        return;
    };
    if now - at.unix() > NEWS_SECONDS {
        return;
    }
    let Some((plan, outcome, version, other)) = ended(last) else {
        return;
    };
    for user in &app.config.auth.allowed_users {
        let inserted = insert(
            &app.db.lock(),
            user,
            &plan.id,
            at.unix() * 1000,
            outcome,
            &version,
            &other,
        );
        match inserted {
            Ok(true) => app.activity_changed(user),
            Ok(false) => {}
            // Tried again at the next look.
            Err(error) => crate::log::warn_event(
                "update_activity_failed",
                format!("cannot record an update in Activity: {error}"),
            )
            .emit(),
        }
    }
}

fn insert(
    conn: &Connection,
    owner: &str,
    plan: &str,
    at: i64,
    outcome: &str,
    version: &str,
    other: &str,
) -> rusqlite::Result<bool> {
    let inserted = conn.execute(
        "INSERT OR IGNORE INTO update_activity(id,owner_user,plan_id,at,outcome,version,other_version)
         VALUES(?1,?2,?3,?4,?5,?6,?7)",
        params![new_id("act"), owner, plan, at, outcome, version, other],
    )?;
    Ok(inserted == 1)
}
