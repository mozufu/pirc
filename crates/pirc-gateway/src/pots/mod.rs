//! Multiple named pots (plans/pots.md). Built in the steps of roadmap M4.

pub mod activity;
pub mod activity_text;
pub mod api;
pub mod appearance;
pub mod approvals;
pub mod autonomy;
pub mod browser_profiles;
pub mod budget;
pub mod cleanup;
pub mod combination;
pub mod command_domains;
pub mod consents;
pub mod creations;
pub mod delivery;
pub mod effects;
pub mod gate;
pub mod guard;
pub mod handover;
pub mod instruction_claim;
mod listing;

/// `images::require_owned` and `images::release`, re-exported for threads.
fn images_owned(conn: &rusqlite::Connection, owner: &str, id: &str) -> crate::error::ApiResult<()> {
    crate::images::require_owned(conn, owner, id)
}

fn images_release(conn: &rusqlite::Connection, id: Option<&str>) -> crate::error::ApiResult<()> {
    crate::images::release(conn, id)
}
pub mod memory;
pub mod missed;
pub mod notify;
pub mod observe;
pub mod ops;
pub mod questions;
pub mod quote;
pub mod replies;
pub mod retire;
pub mod roots;
pub mod runtime;
pub mod store;
pub mod threads;
pub mod tombstone;
pub mod tool_gate;
pub mod trust;
pub mod view;
pub mod work;

pub use runtime::release_held;

#[cfg(test)]
pub(crate) mod tests;
