//! Work a pot opened or instructed, as this node knows it (plans/security.md,
//! Step 3b). The Gateway marks each instruction it delivers (`pot-instruction`)
//! with the work's trust and the pot's preset; the node keeps the session as
//! a pot's work from the first one on:
//!
//! - its agent is started with [`POT_WORK_ENV`], so it asks the Gateway's
//!   gate before every tool call that is not a plain read, also after a
//!   restart of the agent or the node;
//! - its network, like a pot's own session's, stays inside the sandbox's
//!   configured domain allowlist: the `network` sandbox request is refused,
//!   and domains the session was allowed before the first instruction are
//!   withdrawn.
//!
//! The trust level only goes down here. The Gateway decides each call at the
//! level it records itself; this record never makes a call run.

use pirc_protocol::effect::{Trust, TrustPreset};
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Map, Value, json};

use crate::error::{ApiError, ApiResult};
use crate::router::{Request, Response};
use crate::services::Node;
use crate::util::now_ms;

pub use pirc_agent::effect_gate::{POT_INSTRUCTION, POT_WORK_ENV};

/// What the node keeps about a pot's work session.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PotWork {
    pub trust: Trust,
    pub preset: TrustPreset,
}

/// Record that a pot's instruction is being delivered into `session_id`,
/// with the trust and preset in its details. Missing or unknown values are
/// the most careful ones: external, and the strict preset.
pub fn record_instruction(
    conn: &Connection,
    session_id: &str,
    details: Option<&Map<String, Value>>,
) -> ApiResult<PotWork> {
    let text = |key: &str| details.and_then(|d| d.get(key)).and_then(Value::as_str);
    let trust = Trust::parse_or_external(text("trust"));
    let preset = text("trustPreset")
        .and_then(TrustPreset::parse)
        .unwrap_or(TrustPreset::Strict);
    // The pot that instructs is the work's pot, for its browser profile.
    if let Some(pot_id) = text("potId").and_then(crate::pot_browser::valid_pot_id) {
        crate::pot_browser::record_session(conn, session_id, pot_id)?;
    }
    conn.execute(
        "INSERT INTO pot_work_sessions(session_id,trust,preset,updated_at) VALUES(?1,?2,?3,?4)
         ON CONFLICT(session_id) DO UPDATE SET
           trust=CASE WHEN pot_work_sessions.trust='external' THEN 'external' ELSE excluded.trust END,
           preset=excluded.preset, updated_at=excluded.updated_at",
        params![session_id, trust.as_str(), preset.as_str(), now_ms()],
    )?;
    Ok(read(conn, session_id)?.unwrap_or(PotWork { trust, preset }))
}

/// A recovery continuation `to` of `from`: when `from` is a pot's work, so
/// is `to`, at the same trust (or lower) and preset. Returns whether it is.
pub fn inherit(conn: &Connection, from: &str, to: &str) -> ApiResult<bool> {
    crate::pot_browser::inherit(conn, from, to)?;
    let Some(work) = read(conn, from)? else {
        return Ok(false);
    };
    let mut details = Map::new();
    details.insert("trust".into(), Value::from(work.trust.as_str()));
    details.insert("trustPreset".into(), Value::from(work.preset.as_str()));
    record_instruction(conn, to, Some(&details))?;
    Ok(true)
}

/// The session's record, if it is a pot's work.
pub fn read(conn: &Connection, session_id: &str) -> ApiResult<Option<PotWork>> {
    let row: Option<(String, String)> = conn
        .query_row(
            "SELECT trust,preset FROM pot_work_sessions WHERE session_id=?1",
            [session_id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    Ok(row.map(|(trust, preset)| PotWork {
        trust: Trust::parse_or_external(Some(&trust)),
        preset: TrustPreset::parse(&preset).unwrap_or(TrustPreset::Strict),
    }))
}

/// Whether the session's network stays inside the sandbox's allowlist: a
/// pot's own session, or a pot's work. A failed read confines it.
pub fn network_confined(conn: &Connection, session_id: &str, mode: &pirc_protocol::Mode) -> bool {
    mode.pot || !matches!(read(conn, session_id), Ok(None))
}

/// The sandbox network a session of `mode` gets: a pot's own session's, a
/// pot work's, or the default one. A failed read is a pot work's.
pub fn network_scope(
    conn: &Connection,
    session_id: &str,
    mode: &pirc_protocol::Mode,
) -> pirc_policy::session::NetworkScope {
    use pirc_policy::session::NetworkScope;
    if mode.pot {
        NetworkScope::Pot
    } else if network_confined(conn, session_id, mode) {
        NetworkScope::PotWork
    } else {
        NetworkScope::Session
    }
}

/// The gateway tells the node that the session is a pot's work, with its
/// trust and the pot's preset (after the link registers, for works the node
/// may have no record of). From then on it is gated like one, and a running
/// agent's network is confined at once.
pub async fn record_route(node: Node, request: Request) -> ApiResult<Response> {
    let session = crate::app::claim_mutable(&node, &request)?;
    let map = crate::app::object(request.json())?;
    crate::app::strict(map, &["trust", "trustPreset"])?;
    let text = |key: &str| map.get(key).and_then(Value::as_str);
    if !text("trust").is_some_and(|trust| Trust::parse(trust).is_some())
        || text("trustPreset").and_then(TrustPreset::parse).is_none()
    {
        return Err(ApiError::invalid_input());
    }
    if crate::claude_code::runs(&session.private_session_path) {
        return Err(ApiError::new(
            409,
            "claude_code_unsupported",
            "A Claude Code conversation takes no pot's work",
        ));
    }
    record_instruction(&node.db.lock(), &session.id, Some(map))?;
    node.runners.confine_network(&session.id)?;
    Ok(Response::status(200, json!({ "recorded": true })))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::{Db, ModeId, Store};
    use serde_json::json;

    fn session(conn: &Connection, n: u32) -> String {
        if conn.find_workspace("w").unwrap().is_none() {
            conn.add_workspace("w", "node", "W", "/state/w", ModeId::new("pot").unwrap())
                .unwrap();
        }
        conn.create_session("w", &format!("/private/{n}"), "u")
            .unwrap()
            .id
    }

    #[test]
    fn a_pot_work_keeps_the_lowest_trust_and_confines_its_network() {
        let db = Db::memory();
        let conn = db.lock();
        let id = session(&conn, 1);
        let mode = pirc_protocol::mode::default_work();
        assert!(!network_confined(&conn, &id, &mode));
        let details = |trust: &str| {
            json!({ "trust": trust, "trustPreset": "standard" })
                .as_object()
                .cloned()
        };
        let work = record_instruction(&conn, &id, details("clean").as_ref()).unwrap();
        assert_eq!(work.trust, Trust::Clean);
        assert_eq!(work.preset, TrustPreset::Standard);
        assert!(network_confined(&conn, &id, &mode));
        assert_eq!(
            record_instruction(&conn, &id, details("external").as_ref())
                .unwrap()
                .trust,
            Trust::External
        );
        // Never raised again.
        assert_eq!(
            record_instruction(&conn, &id, details("clean").as_ref())
                .unwrap()
                .trust,
            Trust::External
        );
        // Unknown values are the careful ones.
        let other = session(&conn, 2);
        let work = record_instruction(&conn, &other, None).unwrap();
        assert_eq!(
            (work.trust, work.preset),
            (Trust::External, TrustPreset::Strict)
        );
        // A pot's own session is confined by its mode.
        let mut pot = mode.clone();
        pot.pot = true;
        let plain = session(&conn, 3);
        assert!(network_confined(&conn, &plain, &pot));
    }

    /// Which network a session's sandbox is prepared with: a pot's own
    /// session's, a recorded pot work's, or the default one.
    #[test]
    fn each_session_gets_its_network_scope() {
        use pirc_policy::session::NetworkScope;
        let db = Db::memory();
        let conn = db.lock();
        let mode = pirc_protocol::mode::default_work();
        let plain = session(&conn, 1);
        assert_eq!(network_scope(&conn, &plain, &mode), NetworkScope::Session);
        let work = session(&conn, 2);
        record_instruction(&conn, &work, None).unwrap();
        assert_eq!(network_scope(&conn, &work, &mode), NetworkScope::PotWork);
        let mut pot = mode.clone();
        pot.pot = true;
        assert_eq!(network_scope(&conn, &plain, &pot), NetworkScope::Pot);
    }

    /// A recovery continuation of a pot's work is one too, at its trust and
    /// preset; one of another session is not.
    #[test]
    fn a_continuation_of_a_pot_work_is_one_too() {
        let db = Db::memory();
        let conn = db.lock();
        let work = session(&conn, 1);
        let details = json!({ "trust": "external", "trustPreset": "trusted" });
        record_instruction(&conn, &work, details.as_object()).unwrap();
        let continued = session(&conn, 2);
        assert!(inherit(&conn, &work, &continued).unwrap());
        assert_eq!(
            read(&conn, &continued).unwrap(),
            Some(PotWork {
                trust: Trust::External,
                preset: TrustPreset::Trusted
            })
        );
        let plain = session(&conn, 3);
        let other = session(&conn, 4);
        assert!(!inherit(&conn, &plain, &other).unwrap());
        assert!(read(&conn, &other).unwrap().is_none());
    }

    /// The Gateway tells a registering node each pot work it hosts: the
    /// session is recorded like an instruction's, only for its owner and
    /// only with a known trust and preset.
    #[tokio::test]
    async fn the_gateway_tells_the_node_its_pot_works() {
        let (_dir, node) = crate::app::tests::workspace_test_node().await;
        let root = std::path::Path::new(node.env.get("HOME").unwrap()).join("repository");
        std::fs::create_dir(&root).unwrap();
        let id = {
            let db = node.db.lock();
            db.add_workspace(
                "repo",
                "test-node",
                "Repository",
                &root.to_string_lossy(),
                ModeId::new("directory").unwrap(),
            )
            .unwrap();
            db.create_session("repo", "/private/one", "test-user")
                .unwrap()
                .id
        };
        let call = |user: &str, body: Value| crate::router::Request {
            method: pirc_protocol::HttpMethod::Post,
            path: String::new(),
            query: Vec::new(),
            params: vec![("id".into(), id.clone())],
            user: user.into(),
            body: crate::router::Body::Json(body),
        };
        for bad in [
            json!({ "trust": "clean" }),
            json!({ "trust": "dirty", "trustPreset": "standard" }),
            json!({ "trust": "clean", "trustPreset": "lax" }),
            json!({ "trust": "clean", "trustPreset": "standard", "more": 1 }),
            json!([]),
        ] {
            let error = record_route(node.clone(), call("test-user", bad.clone()))
                .await
                .unwrap_err();
            assert_eq!(error.status, 400, "{bad}");
        }
        assert!(read(&node.db.lock(), &id).unwrap().is_none());
        let body = json!({ "trust": "external", "trustPreset": "trusted" });
        let error = record_route(node.clone(), call("someone-else", body.clone()))
            .await
            .unwrap_err();
        assert_eq!(error.status, 403);
        assert!(read(&node.db.lock(), &id).unwrap().is_none());
        // No agent runs yet: nothing to withdraw, its next start is gated.
        let response = record_route(node.clone(), call("test-user", body))
            .await
            .unwrap();
        assert_eq!(response.status, 200);
        assert_eq!(
            read(&node.db.lock(), &id).unwrap(),
            Some(PotWork {
                trust: Trust::External,
                preset: TrustPreset::Trusted
            })
        );
        // A later report never raises the level.
        record_route(
            node.clone(),
            call(
                "test-user",
                json!({ "trust": "clean", "trustPreset": "standard" }),
            ),
        )
        .await
        .unwrap();
        assert_eq!(
            read(&node.db.lock(), &id).unwrap().map(|work| work.trust),
            Some(Trust::External)
        );
    }
}
