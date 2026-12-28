//! The consents that end when a pot hands over or retires. A consent is the
//! pot's own and is never passed on (P86): the receiver asks again. These are
//! what the sheet names before the user confirms.

use rusqlite::{Connection, params};
use serde::Serialize;

use crate::{error::ApiResult, util::now_ms};

/// A consent the user gave that is still usable.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Consent {
    pub pot_id: String,
    /// Absent for leave to start work on a model.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub effect_class: Option<String>,
    /// What it covers: the target of the call, or the title of the work.
    pub target: String,
    /// The work session it is limited to.
    #[serde(skip)]
    pub session_id: Option<String>,
}

/// Every usable consent of a pot: grants that still run, and single answers
/// not used yet.
pub fn open(conn: &Connection, pot_id: &str) -> ApiResult<Vec<Consent>> {
    Ok(conn
        .prepare(
            "SELECT g.effect_class, g.target,
                    CASE g.scope_kind WHEN 'work_session' THEN g.scope_id END
             FROM effect_grants g JOIN pots p ON p.id=g.pot_id
             WHERE g.pot_id=?1 AND g.pot_revision=p.revision AND g.expires_at>?2
             UNION
             SELECT effect_class, target, session_id FROM effect_approval_states
             WHERE pot_id=?1 AND effective_state='allowed_once'
             UNION
             SELECT NULL, work_title, NULL FROM model_approval_states
             WHERE pot_id=?1 AND effective_state='allowed_once'
             ORDER BY 2, 1",
        )?
        .query_map(params![pot_id, now_ms()], |r| {
            Ok(Consent {
                pot_id: pot_id.to_owned(),
                effect_class: r.get(0)?,
                target: r.get(1)?,
                session_id: r.get(2)?,
            })
        })?
        .collect::<Result<_, _>>()?)
}
