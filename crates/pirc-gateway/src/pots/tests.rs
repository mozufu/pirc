use super::store::*;
use crate::db::{Db, Store};
use serde_json::{Value, json};

mod admission;
mod appearance;
mod browser_profiles;
mod command_domains;
mod creations;
mod effects;
mod gate;
mod instruction_claims;
mod laundering;
mod lifecycle;
mod list_cost;
mod message_handovers;
mod observe_reads;
mod provenance;
mod quoted_text;
mod replies;
mod results;
mod self_settings;
mod session_ops;
mod thread_messages;
mod tombstones;
mod tool_gate;
mod trash;
mod trust;

pub(crate) fn input(name: &str) -> PotInput {
    serde_json::from_value(json!({
        "profile": { "name": name, "avatarColor": 2, "personality": "Calm and exact." },
        "work": { "intro": "Tests things", "description": "Runs the nightly checks.",
                  "responsibilities": [{ "title": "Nightly tests" }, { "title": "Flaky tests", "detail": "Track them" }] },
        "permissions": { "reach": "work",
            "observe": [{ "kind": "workspace", "ref": "node:repo", "lead": true }, { "kind": "calendar" }],
            "dm": { "send": "all", "receive": "selected" },
            "workLocations": [{ "workspaceId": "node:repo", "access": "write" }],
            "maxConcurrentWorks": 2, "budgetMoneyMonthMicros": 20_000_000, "budgetTokensDay": 500_000 },
        "models": { "main": { "provider": "oauth:openai-codex", "model": "claude-fable-5" },
            "fallbacks": [{ "provider": "work-openai", "model": "gpt-5" }],
            "thinking": "medium", "thinkingAuto": true,
            "workModels": [{ "provider": "oauth:openai-codex", "model": "claude-fable-5", "mode": "direct" },
                           { "provider": "oauth:openai-codex", "model": "claude-opus-5", "mode": "ask" }] }
    }))
    .unwrap()
}

pub(crate) fn new_pot(conn: &mut rusqlite::Connection, name: &str) -> String {
    create(conn, "alice", input(name)).unwrap().id
}

pub(crate) fn db_setup(conn: &rusqlite::Connection) {
    conn.sync_remote_workspaces(
        "node",
        &[(
            "repo".into(),
            "Repo".into(),
            pirc_protocol::ModeId::new("directory").unwrap(),
        )],
    )
    .unwrap();
}

fn db() -> Db {
    let db = Db::memory();
    db_setup(&db.lock());
    db
}

#[test]
fn the_length_of_answers_is_kept_by_an_app_that_does_not_know_it() {
    let db = db();
    let mut conn = db.lock();
    let mut made = input("Tester");
    made.profile.answer_length = Some(AnswerLength::Detailed);
    let pot = create(&mut conn, "alice", made).unwrap();
    assert_eq!(
        pot.input.profile.answer_length,
        Some(AnswerLength::Detailed)
    );
    let save = |conn: &mut rusqlite::Connection, revision: i64, length: serde_json::Value| {
        let mut patch = serde_json::json!({ "revision": revision, "profile": { "name": "Tess" } });
        if !length.is_null() {
            patch["profile"]["answerLength"] = length;
        }
        update(
            conn,
            "alice",
            &pot.id,
            serde_json::from_value(patch).unwrap(),
        )
        .unwrap()
    };
    let renamed = save(&mut conn, 1, serde_json::Value::Null);
    assert_eq!(renamed.input.profile.name, "Tess");
    assert_eq!(
        renamed.input.profile.answer_length,
        Some(AnswerLength::Detailed)
    );
    let changed = save(&mut conn, 2, "normal".into());
    let wire = serde_json::to_value(&changed).unwrap();
    assert_eq!(wire["profile"]["answerLength"], "normal");
    conn.execute(
        "UPDATE pot_runtime SET session_id='s-tess' WHERE pot_id=?1",
        [&pot.id],
    )
    .unwrap();
    let context = super::ops::context(&conn, "alice", "s-tess", "UTC").unwrap();
    assert_eq!(context["pot"]["answerLength"], "normal");
    let unknown = serde_json::json!({ "name": "Tess", "answerLength": "long" });
    assert!(serde_json::from_value::<super::store::Profile>(unknown).is_err());
}

#[test]
fn a_pot_is_created_with_every_section_and_reads_back_the_same() {
    let db = db();
    let mut conn = db.lock();
    let pot = create(&mut conn, "alice", input("Tester")).unwrap();
    assert_eq!(pot.state, PotState::Active);
    assert_eq!(pot.revision, 1);
    assert_eq!(pot.input.work.responsibilities.len(), 2);
    assert_eq!(pot.input.models.fallbacks[0].model, "gpt-5");
    assert_eq!(pot.input.autonomy.interval_s, Some(172_800));
    let mut expected = input("Tester");
    // The look is the first creature; the colour an older app sent is not
    // kept, and the one it reads is derived from the look.
    expected.profile.appearance = Some(super::appearance::Appearance::creature(1, "blob"));
    expected.profile.avatar_color = Some(1);
    // A pot answers briefly until the user chooses otherwise.
    expected.profile.answer_length = Some(AnswerLength::Short);
    // Scopes and models come back in a stable order.
    expected
        .permissions
        .observe
        .sort_by(|a, b| a.kind.as_str().cmp(b.kind.as_str()));
    assert_eq!(pot.input, expected);
    assert_eq!(read(&conn, "alice", &pot.id).unwrap(), pot);
    // Another owner sees nothing.
    assert_eq!(read(&conn, "bob", &pot.id).unwrap_err().status, 404);
    assert!(list(&conn, "bob").unwrap().is_empty());
    assert_eq!(list(&conn, "alice").unwrap(), vec![pot]);
}

/// A create request for `reach` with `autonomy` as given (absent when
/// `None`), the other sections valid for that reach.
fn create_body(reach: &str, autonomy: Option<Value>) -> Value {
    let mut body = serde_json::to_value(input("Default")).unwrap();
    let permissions = body["permissions"].as_object_mut().unwrap();
    permissions.insert("reach".into(), json!(reach));
    if reach != "work" {
        permissions.insert("workLocations".into(), json!([]));
        body["models"]["workModels"] = json!([]);
    }
    if reach == "answer" {
        body["permissions"]["observe"] = json!([]);
    }
    let sections = body.as_object_mut().unwrap();
    sections.remove("autonomy");
    if let Some(autonomy) = autonomy {
        sections.insert("autonomy".into(), autonomy);
    }
    body
}

#[test]
fn the_review_default_follows_the_reach_and_an_explicit_value_is_kept() {
    let db = db();
    let mut conn = db.lock();
    let mut made = |reach: &str, autonomy: Option<Value>| {
        let input: PotInput = serde_json::from_value(create_body(reach, autonomy)).unwrap();
        let pot = create(&mut conn, "alice", input).unwrap();
        let stored: Option<i64> = conn
            .query_row(
                "SELECT autonomy_interval_s FROM pot_runtime WHERE pot_id=?1",
                [&pot.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(stored, pot.input.autonomy.interval_s.map(|s| s as i64));
        pot.input.autonomy.interval_s
    };
    // Left out: a pot that only answers does not review, the others do.
    assert_eq!(made("answer", None), None);
    assert_eq!(made("observe", None), Some(172_800));
    assert_eq!(made("work", None), Some(172_800));
    // `autonomy: null` is the same as leaving it out.
    assert_eq!(made("answer", Some(Value::Null)), None);
    assert_eq!(made("work", Some(Value::Null)), Some(172_800));
    // An explicit value is kept, for every reach: review on for an answer-only
    // pot is allowed, and an explicit off stays off.
    assert_eq!(
        made("answer", Some(json!({ "intervalS": 86_400 }))),
        Some(86_400)
    );
    assert_eq!(
        made("work", Some(json!({ "intervalS": 604_800 }))),
        Some(604_800)
    );
    assert_eq!(made("work", Some(json!({ "intervalS": null }))), None);
    assert_eq!(made("observe", Some(json!({ "intervalS": null }))), None);
    assert_eq!(made("answer", Some(json!({ "intervalS": null }))), None);
}

#[test]
fn permissions_grant_nothing_beyond_their_reach_and_limits_stay_finite() {
    let db = db();
    let mut conn = db.lock();
    let mut answering = input("Answers");
    answering.permissions.reach = Reach::Answer;
    let error = create(&mut conn, "alice", answering.clone()).unwrap_err();
    assert_eq!(error.status, 400, "work locations need the work reach");
    answering.permissions.work_locations.clear();
    answering.models.work_models.clear();
    assert_eq!(
        create(&mut conn, "alice", answering.clone())
            .unwrap_err()
            .status,
        400,
        "and observing needs observe"
    );
    answering.permissions.observe.clear();
    create(&mut conn, "alice", answering).unwrap();

    // A limit may be turned off (null or absent); both only when confirmed
    // (the `no_limits` tests).
    let mut value = serde_json::to_value(input("No budget")).unwrap();
    value["permissions"]
        .as_object_mut()
        .unwrap()
        .remove("budgetTokensDay");
    let tokens_off: PotInput = serde_json::from_value(value.clone()).unwrap();
    assert_eq!(tokens_off.permissions.budget_tokens_day, None);
    assert_eq!(
        tokens_off.permissions.budget_money_month_micros,
        Some(20_000_000)
    );
    assert_eq!(
        create(&mut conn, "alice", tokens_off)
            .unwrap()
            .input
            .permissions
            .budget_tokens_day,
        None
    );
    value["permissions"]["budgetMoneyMonthMicros"] = serde_json::Value::Null;
    let both = serde_json::from_value::<PotInput>(value).unwrap();
    let refused = create(&mut conn, "alice", both).unwrap_err();
    assert_eq!((refused.status, refused.code), (409, "limits_unconfirmed"));

    let mut bad = input("Bad");
    bad.permissions.work_locations[0].workspace_id = "node:unknown".into();
    assert_eq!(create(&mut conn, "alice", bad).unwrap_err().status, 400);
    let mut bad = input("Bad");
    bad.permissions.dm.send_to = vec!["pot-of-someone-else".into()];
    assert_eq!(create(&mut conn, "alice", bad).unwrap_err().status, 400);
    let mut bad = input("Bad");
    bad.autonomy.interval_s = Some(60);
    assert_eq!(create(&mut conn, "alice", bad).unwrap_err().status, 400);
    let mut bad = input("");
    bad.profile.name = "   ".into();
    assert_eq!(create(&mut conn, "alice", bad).unwrap_err().status, 400);
}

#[test]
fn updates_replace_sections_under_a_revision_check() {
    let db = db();
    let mut conn = db.lock();
    let peer = create(&mut conn, "alice", input("Researcher")).unwrap();
    let pot = create(&mut conn, "alice", input("Tester")).unwrap();
    let mut permissions = pot.input.permissions.clone();
    permissions.dm.receive_from = vec![peer.id.clone()];
    permissions.max_concurrent_works = 4;
    let updated = update(
        &mut conn,
        "alice",
        &pot.id,
        PotPatch {
            revision: 1,
            permissions: Some(permissions),
            autonomy: Some(Autonomy { interval_s: None }),
            ..Default::default()
        },
    )
    .unwrap();
    assert_eq!(updated.revision, 2);
    assert_eq!(
        updated.input.permissions.dm.receive_from,
        vec![peer.id.clone()]
    );
    assert_eq!(updated.input.permissions.max_concurrent_works, 4);
    assert_eq!(updated.input.autonomy.interval_s, None);
    // Untouched sections stay.
    assert_eq!(updated.input.models, pot.input.models);
    // A stale revision is refused and changes nothing.
    let stale = update(
        &mut conn,
        "alice",
        &pot.id,
        PotPatch {
            revision: 1,
            ..Default::default()
        },
    )
    .unwrap_err();
    assert_eq!(stale.code, "revision_conflict");
    // A pot cannot list itself as a peer.
    let mut own = updated.input.permissions.clone();
    own.dm.send_to = vec![pot.id.clone()];
    let error = update(
        &mut conn,
        "alice",
        &pot.id,
        PotPatch {
            revision: 2,
            permissions: Some(own),
            ..Default::default()
        },
    )
    .unwrap_err();
    assert_eq!(error.status, 400);
}

#[test]
fn state_changes_follow_pause_archive_and_restore() {
    let db = db();
    let mut conn = db.lock();
    let pot = create(&mut conn, "alice", input("Tester")).unwrap();
    let paused = set_state(&mut conn, "alice", &pot.id, 1, PotState::Paused).unwrap();
    let archived = set_state(
        &mut conn,
        "alice",
        &pot.id,
        paused.revision,
        PotState::Archived,
    )
    .unwrap();
    // Archived pots are not edited, and come back paused.
    let error = update(
        &mut conn,
        "alice",
        &pot.id,
        PotPatch {
            revision: archived.revision,
            ..Default::default()
        },
    )
    .unwrap_err();
    assert_eq!(error.code, "pot_archived");
    assert_eq!(
        set_state(
            &mut conn,
            "alice",
            &pot.id,
            archived.revision,
            PotState::Active
        )
        .unwrap_err()
        .code,
        "invalid_transition"
    );
    let restored = set_state(
        &mut conn,
        "alice",
        &pot.id,
        archived.revision,
        PotState::Paused,
    )
    .unwrap();
    assert_eq!(restored.state, PotState::Paused);
}

#[test]
fn each_owner_has_a_finite_number_of_pots() {
    let db = db();
    let mut conn = db.lock();
    for n in 0..MAX_POTS {
        create(&mut conn, "alice", input(&format!("Pot {n}"))).unwrap();
    }
    assert_eq!(
        create(&mut conn, "alice", input("One more"))
            .unwrap_err()
            .code,
        "limit_reached"
    );
    create(&mut conn, "bob", input("Bob's first")).unwrap();
}

#[test]
fn settings_have_finite_defaults_and_range_checks() {
    let db = db();
    let mut conn = db.lock();
    let defaults = settings(&conn, "alice").unwrap();
    assert_eq!(defaults.cap_money_month_micros, 0);
    assert_eq!(defaults.activity_retention_days, 90);
    assert_eq!(defaults.loop_no_progress_wakes, 12);
    assert_eq!(defaults.loop_no_progress_messages, 30);
    assert_eq!(defaults.loop_pair_messages_minute, 12);
    assert_eq!(defaults.loop_pair_messages_hour, 120);
    assert_eq!(defaults.loop_root_wakes_minute, 20);
    assert!(!defaults.count_subscription_money);
    let mut next = defaults.clone();
    next.cap_money_month_micros = 50_000_000;
    next.count_subscription_money = true;
    let saved = update_settings(&mut conn, "alice", next.clone()).unwrap();
    assert_eq!(saved.revision, defaults.revision + 1);
    assert!(saved.count_subscription_money);
    // Stale and out-of-range writes are refused.
    assert_eq!(
        update_settings(&mut conn, "alice", next).unwrap_err().code,
        "revision_conflict"
    );
    let mut wild = saved.clone();
    wild.loop_depth = 1_000;
    assert_eq!(
        update_settings(&mut conn, "alice", wild)
            .unwrap_err()
            .status,
        400
    );
    // Owners are separate.
    assert_eq!(settings(&conn, "bob").unwrap().cap_money_month_micros, 0);
}

mod budget {
    use super::super::budget::{self, Answer, Decision, RequestInput, RequestState, Window};
    use super::super::threads;
    use super::*;
    use crate::util::now_ms;

    fn ask_money(amount: u64) -> RequestInput {
        RequestInput {
            amount_micros: Some(amount),
            tokens: None,
            window: Window::Month,
            reason: "The nightly work needs a longer review".into(),
        }
    }

    fn ask_tokens(tokens: u64) -> RequestInput {
        RequestInput {
            amount_micros: None,
            tokens: Some(tokens),
            window: Window::Day,
            reason: String::new(),
        }
    }

    fn answer(decision: Decision, amount: Option<u64>) -> Answer {
        Answer {
            answer: decision,
            amount,
        }
    }

    #[test]
    fn pot_pushes_name_their_target_and_category() {
        use crate::push::Category;
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let other = create(&mut conn, "alice", input("Other")).unwrap();
        let request = budget::request(&mut conn, "alice", &pot.id, ask_money(1_000_000)).unwrap();
        let pushed = super::super::notify::budget_request(&conn, &request);
        assert_eq!(pushed.target, json!({ "budgetRequestId": request.id }));
        assert_eq!(pushed.category, Some(Category::NeedsYou));
        assert_eq!(pushed.title, "Tester asks for more budget");

        let direct = threads::direct(&conn, "alice", &pot.id).unwrap();
        let dm = threads::pot_dm(&conn, "alice", &pot.id, &other.id).unwrap();
        let message = |thread: &str, author: &str| threads::Message {
            id: "m1".into(),
            thread_id: thread.into(),
            seq: 1,
            author_kind: author.into(),
            author_id: Some(pot.id.clone()),
            author_name: None,
            author_appearance: None,
            cut: false,
            body: "The secret plan".into(),
            mentions: vec![],
            all: false,
            created_at: 0,
            card: None,
            sender_trust: None,
            wake_id: None,
            handovers: vec![],
            files: vec![],
            only_files: false,
        };
        let card = message(&direct.id, "system");
        let handover = super::super::notify::handover(&conn, &pot.id, &card);
        assert_eq!(
            handover.target,
            json!({ "potId": pot.id, "threadId": direct.id })
        );
        assert_eq!(handover.category, Some(Category::NeedsYou));
        let work = super::super::notify::work_opened(&conn, &pot.id, &card);
        assert_eq!(
            work.target,
            json!({ "potId": pot.id, "threadId": direct.id })
        );
        assert_eq!(
            (work.category, work.body.as_str()),
            (
                Some(Category::Progress),
                crate::push::text::OPENED_WORK_BODY
            )
        );
        assert_eq!(
            work.text,
            Some(crate::push::text::PushText::new(
                "potOpenedWork",
                &[("pot", "Tester")]
            ))
        );

        // A pot's reply is pushed only in a thread the user reads, and
        // without its text.
        let reply = super::super::runtime::reply_push(&conn, &pot.id, &message(&direct.id, "pot"))
            .unwrap()
            .unwrap();
        assert_eq!(
            reply.target,
            json!({ "potId": pot.id, "threadId": direct.id })
        );
        assert_eq!(reply.category, Some(Category::Done));
        assert!(!reply.body.contains("secret") && !reply.title.contains("secret"));
        assert!(
            super::super::runtime::reply_push(&conn, &pot.id, &message(&dm.id, "pot"))
                .unwrap()
                .is_none(),
            "a pot DM is not the user's"
        );
        assert!(
            super::super::runtime::reply_push(&conn, &pot.id, &message(&direct.id, "system"))
                .unwrap()
                .is_none()
        );
    }

    #[test]
    fn a_budget_request_is_asked_once_answered_and_raises_only_that_window() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let request = budget::request(&mut conn, "alice", &pot.id, ask_money(1_000_000)).unwrap();
        assert_eq!(request.state, RequestState::Pending);
        assert_eq!(request.amount_micros, Some(1_000_000));
        assert_eq!(request.window, Window::Month);
        // It is a system message in the pot's direct thread.
        let thread = threads::direct(&conn, "alice", &pot.id).unwrap();
        let messages = threads::messages(&conn, "alice", &thread.id, None).unwrap();
        let last = messages.last().unwrap();
        assert_eq!(last.author_kind, "system");
        assert!(last.body.contains("Budget request"));
        assert!(last.body.contains("The nightly work needs a longer review"));
        // One open request per pot, and owners are separate.
        let error = budget::request(&mut conn, "alice", &pot.id, ask_money(5)).unwrap_err();
        assert_eq!(error.code, "budget_request_open");
        assert!(budget::list(&conn, "bob", None).unwrap().is_empty());
        assert_eq!(
            budget::answer(&mut conn, "bob", &request.id, answer(Decision::Deny, None))
                .unwrap_err()
                .status,
            404
        );
        // A denial blocks the same window until the user writes to the pot.
        let denied = budget::answer(
            &mut conn,
            "alice",
            &request.id,
            answer(Decision::Deny, None),
        )
        .unwrap();
        assert_eq!(denied.state, RequestState::Denied);
        let error = budget::request(&mut conn, "alice", &pot.id, ask_money(1_000_000)).unwrap_err();
        assert_eq!(error.code, "budget_request_denied");
        // Another window is still allowed.
        let day = budget::request(&mut conn, "alice", &pot.id, ask_tokens(5_000)).unwrap();
        assert_eq!(day.window, Window::Day);
        budget::answer(&mut conn, "alice", &day.id, answer(Decision::Deny, None)).unwrap();
        // The user's new message in the direct thread unlocks it.
        threads::post_user(
            &conn,
            "alice",
            &thread.id,
            "Go ahead",
            Vec::new(),
            false,
            "UTC",
        )
        .unwrap();
        let again = budget::request(&mut conn, "alice", &pot.id, ask_money(1_000_000)).unwrap();
        // Approve a different amount: the cap rises by exactly that, once.
        let error = budget::answer(
            &mut conn,
            "alice",
            &again.id,
            answer(Decision::ApproveAmount, None),
        )
        .unwrap_err();
        assert_eq!(error.code, "invalid_input");
        let approved = budget::answer(
            &mut conn,
            "alice",
            &again.id,
            answer(Decision::ApproveAmount, Some(250_000)),
        )
        .unwrap();
        assert_eq!(approved.state, RequestState::ApprovedAmount);
        assert_eq!(approved.approved_amount_micros, Some(250_000));
        // The pot's standing cap and revision stay; the amount counts toward
        // this month only.
        let after = read(&conn, "alice", &pot.id).unwrap();
        assert_eq!(
            after.input.permissions.budget_money_month_micros,
            Some(20_000_000)
        );
        assert_eq!(after.revision, pot.revision);
        let caps =
            budget::caps(&conn, "alice", &pot.id, &budget::windows("UTC", now_ms())).unwrap();
        assert_eq!(caps.pot_money, Some(20_000_000 + 250_000));
        let pot = after;
        // Answering twice is a conflict; every answer wakes the pot.
        assert_eq!(
            budget::answer(
                &mut conn,
                "alice",
                &again.id,
                answer(Decision::Approve, None)
            )
            .unwrap_err()
            .code,
            "already_answered"
        );
        let source: String = conn
            .query_row(
                "SELECT source FROM pot_wakes WHERE pot_id=?1 ORDER BY created_at DESC,rowid DESC LIMIT 1",
                [&pot.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(source, "budget");
        let kinds: Vec<String> = conn
            .prepare("SELECT kind FROM pot_activity WHERE pot_id=?1 ORDER BY rowid")
            .unwrap()
            .query_map([&pot.id], |r| r.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap();
        assert_eq!(
            kinds
                .iter()
                .filter(|kind| kind.as_str() == "budget_request")
                .count(),
            6
        );
    }

    #[test]
    fn an_approved_request_raises_that_pots_cap_and_clamps_at_its_own_window() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let tokens = budget::request(&mut conn, "alice", &pot.id, ask_tokens(50_000)).unwrap();
        let approved = budget::answer(
            &mut conn,
            "alice",
            &tokens.id,
            answer(Decision::Approve, None),
        )
        .unwrap();
        assert_eq!(approved.state, RequestState::Approved);
        assert_eq!(approved.approved_tokens, Some(50_000));
        // Today's cap rises; the standing caps do not, and money is untouched.
        let pot = read(&conn, "alice", &pot.id).unwrap();
        assert_eq!(pot.input.permissions.budget_tokens_day, Some(500_000));
        assert_eq!(
            pot.input.permissions.budget_money_month_micros,
            Some(20_000_000)
        );
        let caps =
            budget::caps(&conn, "alice", &pot.id, &budget::windows("UTC", now_ms())).unwrap();
        assert_eq!(caps.pot_tokens, Some(550_000));
        assert_eq!(caps.pot_money, Some(20_000_000));
        // Approving answers no longer pending.
        assert!(
            budget::list(&conn, "alice", Some(RequestState::Pending))
                .unwrap()
                .is_empty()
        );
    }

    /// One micro-dollar of the pot's spending this month, as a usage row.
    fn spend(conn: &rusqlite::Connection, pot: &str, micros: i64) {
        conn.execute(
            "INSERT INTO usage_events(at,owner_user,node_id,node_session,actor_kind,actor_id,provider,
               model,auth_kind,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,
               cost_micros,outcome)
             VALUES(?1,'alice','node','past','pot',?2,'work-anthropic','claude-fable-5','api_key',
               1,0,0,0,?3,'ok')",
            rusqlite::params![now_ms(), pot, micros],
        )
        .unwrap();
    }

    fn pot_money_cap(conn: &rusqlite::Connection, pot: &str, at: i64) -> Option<i64> {
        budget::caps(conn, "alice", pot, &budget::windows("UTC", at))
            .unwrap()
            .pot_money
    }

    fn approve(conn: &mut rusqlite::Connection, pot: &str, ask: RequestInput, amount: u64) {
        let request = budget::request(conn, "alice", pot, ask).unwrap();
        budget::answer(
            conn,
            "alice",
            &request.id,
            answer(Decision::ApproveAmount, Some(amount)),
        )
        .unwrap();
    }

    /// A pot with a 1000 micro-dollar standing cap, as the user sets it.
    fn small_pot(conn: &mut rusqlite::Connection) -> String {
        let pot = create(conn, "alice", input("Tester")).unwrap();
        let revision = pot.revision;
        let mut permissions = pot.input.permissions;
        permissions.budget_money_month_micros = Some(1_000);
        update(
            conn,
            "alice",
            &pot.id,
            PotPatch {
                revision,
                permissions: Some(permissions),
                ..Default::default()
            },
        )
        .unwrap();
        pot.id
    }

    #[test]
    fn an_approved_amount_is_spendable_within_the_window_it_was_asked_for() {
        let db = db();
        let mut conn = db.lock();
        let pot = small_pot(&mut conn);
        let windows = budget::windows("UTC", now_ms());
        spend(&conn, &pot, 1_000);
        assert_eq!(
            budget::exhaustion(&conn, "alice", &pot, &windows).unwrap(),
            Some(budget::Exhaustion {
                scope: budget::Scope::Pot,
                unit: budget::Unit::Money
            }),
            "the standing cap is used up"
        );
        approve(&mut conn, &pot, ask_money(500), 500);
        assert_eq!(
            budget::exhaustion(&conn, "alice", &pot, &windows).unwrap(),
            None
        );
        let status = budget::status(&conn, "alice", &pot, windows).unwrap();
        assert_eq!(status["money"]["capMicros"], 1_500);
        assert_eq!(status["money"]["remainingMicros"], 500);
        spend(&conn, &pot, 500);
        assert!(
            budget::exhaustion(&conn, "alice", &pot, &windows)
                .unwrap()
                .is_some(),
            "the extra is spent too"
        );
        // The pot was told the raise lasts for the window only, and the
        // user's permissions stand as they were.
        let wake: String = conn
            .query_row(
                "SELECT content FROM pot_wakes WHERE pot_id=?1 AND source='budget'",
                [&pot],
                |r| r.get(0),
            )
            .unwrap();
        assert!(wake.contains("for that window only"), "{wake}");
        let after = read(&conn, "alice", &pot).unwrap();
        assert_eq!(
            after.input.permissions.budget_money_month_micros,
            Some(1_000)
        );
    }

    #[test]
    fn an_approved_amount_is_gone_in_the_next_window() {
        let db = db();
        let mut conn = db.lock();
        let pot = small_pot(&mut conn);
        approve(&mut conn, &pot, ask_money(500), 500);
        approve(&mut conn, &pot, ask_tokens(7_000), 7_000);
        let day = 86_400_000;
        let now = now_ms();
        assert_eq!(pot_money_cap(&conn, &pot, now), Some(1_500));
        // Any later month: the standing cap again.
        for months in [1, 2, 13] {
            assert_eq!(
                pot_money_cap(&conn, &pot, now + months * 32 * day),
                Some(1_000),
                "{months} months on"
            );
        }
        // Tomorrow's tokens too, and the earlier month is not raised by
        // an approval that came later.
        let tokens = |at: i64| {
            budget::caps(&conn, "alice", &pot, &budget::windows("UTC", at))
                .unwrap()
                .pot_tokens
        };
        assert_eq!(tokens(now), Some(507_000));
        assert_eq!(tokens(now + 2 * day), Some(500_000));
        assert_eq!(pot_money_cap(&conn, &pot, now - 32 * day), Some(1_000));
        // Spending after the window ends is judged against the standing cap.
        let next_month = budget::windows("UTC", now + 32 * day);
        assert_eq!(
            budget::exhaustion(&conn, "alice", &pot, &next_month).unwrap(),
            None
        );
    }

    #[test]
    fn two_approvals_in_one_window_add_up() {
        let db = db();
        let mut conn = db.lock();
        let pot = small_pot(&mut conn);
        approve(&mut conn, &pot, ask_money(300), 300);
        approve(&mut conn, &pot, ask_money(200), 200);
        assert_eq!(pot_money_cap(&conn, &pot, now_ms()), Some(1_500));
        // A denied request adds nothing.
        let denied = budget::request(&mut conn, "alice", &pot, ask_money(900)).unwrap();
        budget::answer(&mut conn, "alice", &denied.id, answer(Decision::Deny, None)).unwrap();
        assert_eq!(pot_money_cap(&conn, &pot, now_ms()), Some(1_500));
        assert_eq!(
            pot_money_cap(&conn, &pot, now_ms() + 32 * 86_400_000),
            Some(1_000)
        );
    }

    #[test]
    fn the_users_own_edit_of_the_cap_is_permanent_and_unaffected_by_approvals() {
        let db = db();
        let mut conn = db.lock();
        let pot = small_pot(&mut conn);
        approve(&mut conn, &pot, ask_money(500), 500);
        // The user raises the standing cap: it stands next month too, and the
        // approval for this month is still counted on top of it.
        let current = read(&conn, "alice", &pot).unwrap();
        let mut permissions = current.input.permissions;
        permissions.budget_money_month_micros = Some(4_000);
        update(
            &mut conn,
            "alice",
            &pot,
            PotPatch {
                revision: current.revision,
                permissions: Some(permissions),
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(pot_money_cap(&conn, &pot, now_ms()), Some(4_500));
        assert_eq!(
            pot_money_cap(&conn, &pot, now_ms() + 32 * 86_400_000),
            Some(4_000)
        );
        // Lowering it is permanent as well.
        let current = read(&conn, "alice", &pot).unwrap();
        let mut permissions = current.input.permissions;
        permissions.budget_money_month_micros = Some(800);
        update(
            &mut conn,
            "alice",
            &pot,
            PotPatch {
                revision: current.revision,
                permissions: Some(permissions),
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(
            pot_money_cap(&conn, &pot, now_ms() + 32 * 86_400_000),
            Some(800)
        );
    }

    #[test]
    fn a_request_rejects_mismatched_amounts_and_reasons() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let cases = [
            RequestInput {
                amount_micros: Some(5),
                tokens: Some(5),
                window: Window::Month,
                reason: String::new(),
            },
            RequestInput {
                amount_micros: Some(5),
                tokens: None,
                window: Window::Day,
                reason: String::new(),
            },
            RequestInput {
                amount_micros: None,
                tokens: Some(5),
                window: Window::Month,
                reason: String::new(),
            },
            RequestInput {
                amount_micros: Some(0),
                tokens: None,
                window: Window::Month,
                reason: String::new(),
            },
        ];
        for case in cases {
            let error = budget::request(&mut conn, "alice", &pot.id, case).unwrap_err();
            assert_eq!(error.code, "invalid_input");
        }
        assert!(budget::list(&conn, "alice", None).unwrap().is_empty());
    }
}

mod exhaustion {
    use super::super::budget::{self, Exhaustion, Scope, Unit};
    use super::super::runtime::{self, NewWake, Source};
    use super::*;

    fn wake(conn: &rusqlite::Connection, pot: &str) -> String {
        runtime::enqueue(
            conn,
            "alice",
            pot,
            NewWake {
                source: Source::User,
                thread_id: None,
                causal_root: None,
                depth: 0,
                from_pot: None,
                caused_by: None,
                purpose: json!({}),
                content: "Please look at this",
                details: json!({}),
                trust: crate::pots::trust::Trust::Clean,
            },
        )
        .unwrap()
    }

    fn owner_caps(conn: &rusqlite::Connection, money: u64, tokens: u64) {
        conn.execute(
            "INSERT INTO pot_settings(owner_user,cap_money_month_micros,cap_tokens_day)
             VALUES('alice',?1,?2)
             ON CONFLICT(owner_user) DO UPDATE SET
               cap_money_month_micros=?1,cap_tokens_day=?2",
            rusqlite::params![money as i64, tokens as i64],
        )
        .unwrap();
    }

    fn watch(
        listeners: &std::sync::Arc<crate::hints::Listeners<String>>,
        owner: &str,
    ) -> (
        std::sync::Arc<std::sync::atomic::AtomicUsize>,
        crate::hints::HintGuard,
    ) {
        let hits = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let count = hits.clone();
        let guard = listeners.add(
            owner.to_owned(),
            std::sync::Arc::new(move || {
                count.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            }),
        );
        (hits, guard)
    }

    #[test]
    fn a_pot_at_its_cap_waits_and_resumes_after_a_raise() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        owner_caps(&conn, 100_000_000, 100_000_000);
        conn.execute(
            "UPDATE pot_permissions SET budget_money_month_micros=0,budget_tokens_day=0 WHERE pot_id=?1",
            [&pot.id],
        )
        .unwrap();
        let wake = wake(&conn, &pot.id);
        assert_eq!(
            runtime::claim_next(&conn, "alice", &pot.id, "UTC").unwrap(),
            None,
            "an exhausted pot's model wake waits"
        );
        // The sweep looks again, but the exhaustion is logged once per window.
        assert_eq!(
            runtime::claim_next(&conn, "alice", &pot.id, "UTC").unwrap(),
            None
        );
        let rows: i64 = conn
            .query_row(
                "SELECT count(*) FROM pot_activity WHERE kind='budget_exhausted'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(rows, 1);
        // A user-approved raise lets the queued wake through.
        conn.execute(
            "UPDATE pot_permissions SET budget_money_month_micros=1000000,budget_tokens_day=1000000 WHERE pot_id=?1",
            [&pot.id],
        )
        .unwrap();
        assert_eq!(
            runtime::claim_next(&conn, "alice", &pot.id, "UTC").unwrap(),
            Some(wake)
        );
    }

    #[test]
    fn owner_exhaustion_stops_every_pots_wakes_until_it_is_raised() {
        let db = db();
        let mut conn = db.lock();
        let first = create(&mut conn, "alice", input("First")).unwrap();
        let second = create(&mut conn, "alice", input("Second")).unwrap();
        owner_caps(&conn, 1, 100_000_000);
        conn.execute(
            "UPDATE pot_settings SET on_exhausted='pause_all' WHERE owner_user='alice'",
            [],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO usage_events(at,owner_user,node_id,node_session,actor_kind,actor_id,provider,
               model,auth_kind,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,
               cost_micros,outcome)
             VALUES(?1,'alice','node','past','pot',?2,'work-anthropic','claude-fable-5','api_key',
               1,0,0,0,5,'ok')",
            rusqlite::params![crate::util::now_ms(), first.id],
        )
        .unwrap();
        wake(&conn, &first.id);
        wake(&conn, &second.id);
        assert_eq!(
            runtime::claim_next(&conn, "alice", &first.id, "UTC").unwrap(),
            None
        );
        assert_eq!(
            runtime::claim_next(&conn, "alice", &second.id, "UTC").unwrap(),
            None,
            "an owner-wide cap stops every pot, not only the one that spent"
        );
        owner_caps(&conn, 100_000_000, 100_000_000);
        assert!(
            runtime::claim_next(&conn, "alice", &first.id, "UTC")
                .unwrap()
                .is_some()
        );
        assert!(
            runtime::claim_next(&conn, "alice", &second.id, "UTC")
                .unwrap()
                .is_some()
        );
    }

    #[test]
    fn only_a_pots_own_cap_pushes_and_only_once() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let notice = budget::note_exhausted(
            &conn,
            "alice",
            &pot.id,
            Exhaustion {
                scope: Scope::Owner,
                unit: Unit::Money,
            },
            0,
            1,
        )
        .unwrap();
        assert!(
            notice.recorded,
            "the owner's cap still gets its thread notice"
        );
        assert!(notice.push.is_none(), "it has no push of its own");
        let notice = budget::note_exhausted(
            &conn,
            "alice",
            &pot.id,
            Exhaustion {
                scope: Scope::Pot,
                unit: Unit::Tokens,
            },
            0,
            1,
        )
        .unwrap();
        assert!(notice.recorded);
        let push = notice.push.expect("a pot's own cap pushes its owner");
        assert_eq!(push.category, Some(crate::push::Category::NeedsYou));
        assert_eq!(push.title, "Tester is blocked by its budget");
        assert_eq!(
            push.body,
            "A budget limit is used up. Open the thread to review its limits."
        );
        assert!(!push.body.contains("Please look at this"));
        assert_eq!(
            push.tag,
            format!("budget-exhausted:{}:pot:tokens:1", pot.id)
        );
        let thread: String = conn
            .query_row(
                "SELECT id FROM threads
                 WHERE owner_user='alice' AND kind='direct' AND pot_a=?1",
                [&pot.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(push.target, json!({ "potId": pot.id, "threadId": thread }));
        // The same cap and window is already recorded, so it does not push.
        let again = budget::note_exhausted(
            &conn,
            "alice",
            &pot.id,
            Exhaustion {
                scope: Scope::Pot,
                unit: Unit::Tokens,
            },
            0,
            1,
        )
        .unwrap();
        assert!(!again.recorded);
        assert!(again.push.is_none());
    }

    #[test]
    fn a_failed_thread_notice_rolls_back_the_exhaustion_key() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let exhaustion = Exhaustion {
            scope: Scope::Pot,
            unit: Unit::Money,
        };
        conn.execute_batch(
            "CREATE TRIGGER fail_budget_notice BEFORE INSERT ON messages
             BEGIN SELECT RAISE(ABORT, 'notice write failed'); END;",
        )
        .unwrap();
        let error = budget::note_exhausted(&conn, "alice", &pot.id, exhaustion, 0, 1).unwrap_err();
        assert_eq!(error.status, 500);
        let count = |table: &str| -> i64 {
            conn.query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r.get(0))
                .unwrap()
        };
        let notices = |conn: &rusqlite::Connection| -> i64 {
            conn.query_row(
                "SELECT count(*) FROM pot_activity WHERE kind='budget_exhausted'",
                [],
                |r| r.get(0),
            )
            .unwrap()
        };
        assert_eq!(notices(&conn), 0, "the dedup activity rolled back");
        assert_eq!(count("threads"), 0, "the notice's thread rolled back");
        assert_eq!(count("messages"), 0);

        conn.execute_batch("DROP TRIGGER fail_budget_notice")
            .unwrap();
        let notice = budget::note_exhausted(&conn, "alice", &pot.id, exhaustion, 0, 1).unwrap();
        assert!(notice.recorded);
        assert!(notice.push.is_some());
        assert_eq!(notices(&conn), 1);
        assert_eq!(count("messages"), 1);

        // The successful record still deduplicates this cap and window.
        let again = budget::note_exhausted(&conn, "alice", &pot.id, exhaustion, 0, 1).unwrap();
        assert!(!again.recorded);
        assert!(again.push.is_none());
    }

    #[tokio::test]
    async fn a_blocked_wake_pushes_only_the_owner_through_the_real_dispatcher() {
        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        super::db_setup(&app.db.lock());
        let pot = {
            let mut conn = app.db.lock();
            let pot = create(&mut conn, "alice", input("Tester")).unwrap();
            owner_caps(&conn, 100_000_000, 100_000_000);
            conn.execute(
                "UPDATE pot_permissions
                 SET budget_money_month_micros=0,budget_tokens_day=0 WHERE pot_id=?1",
                [&pot.id],
            )
            .unwrap();
            wake(&conn, &pot.id);
            pot
        };

        let (url, service) = crate::push::tests::push_service().await;
        let alice = crate::push::tests::Subscriber::new();
        let bob = crate::push::tests::Subscriber::new();
        let push = std::sync::Arc::new(crate::push::Push::new(
            app.db.clone(),
            crate::push::generate_vapid_keys(),
            "mailto:ops@example.com".into(),
            true,
        ));
        for (owner, path, subscriber) in [("alice", "/alice", &alice), ("bob", "/bob", &bob)] {
            push.subscribe(
                owner,
                &crate::push::tests::input(
                    &format!("{url}{path}"),
                    subscriber.keys(),
                    "unifiedpush",
                    None,
                ),
                None,
            )
            .unwrap();
        }
        app.slots.set(push);
        let (alice_activity, _alice_activity_guard) = watch(&app.hints.activity, "alice");
        let (alice_threads, _alice_threads_guard) = watch(&app.hints.threads, "alice");
        let (bob_activity, _bob_activity_guard) = watch(&app.hints.activity, "bob");
        let (bob_threads, _bob_threads_guard) = watch(&app.hints.threads, "bob");
        let hits = |count: &std::sync::atomic::AtomicUsize| {
            count.load(std::sync::atomic::Ordering::Relaxed)
        };

        runtime::pump(&app, "alice", &pot.id).await.unwrap();
        for _ in 0..100 {
            if !service.lock().unwrap().received.is_empty() {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(10)).await;
        }
        assert_eq!(hits(&alice_activity), 1);
        assert_eq!(hits(&alice_threads), 1);
        assert_eq!(hits(&bob_activity), 0);
        assert_eq!(hits(&bob_threads), 0);
        let received = service.lock().unwrap().received.clone();
        assert_eq!(received.len(), 1, "only the pot's owner is pushed");
        assert_eq!(received[0].0, "/alice");
        let payload = alice.read(&received[0].2);
        assert_eq!(payload["category"], "needs_you");
        assert_eq!(payload["title"], "Tester is blocked by its budget");
        let thread: String = app
            .db
            .lock()
            .query_row(
                "SELECT id FROM threads
                 WHERE owner_user='alice' AND kind='direct' AND pot_a=?1",
                [&pot.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(
            payload["target"],
            json!({ "potId": pot.id, "threadId": thread })
        );

        // Another sweep in the same window sends nothing new.
        runtime::pump(&app, "alice", &pot.id).await.unwrap();
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        assert_eq!(service.lock().unwrap().received.len(), 1);
        assert_eq!(hits(&alice_activity), 1);
        assert_eq!(hits(&alice_threads), 1);
    }
}

mod http {
    use crate::test_support::{app_with_models, call};
    use serde_json::{Value, json};

    fn app() -> (crate::app::AppState, tempfile::TempDir) {
        let (app, dir) = app_with_models(json!({
            "oauth:openai-codex": { "api": "anthropic-messages", "baseUrl": "https://api.anthropic.com",
                "models": [{ "id": "claude-fable-5" }, { "id": "claude-opus-5" }] },
            "work-openai": { "api": "openai-responses", "baseUrl": "https://api.openai.com/v1",
                "apiKey": "k", "models": [{ "id": "gpt-5" }] }
        }));
        super::db_setup(&app.db.lock());
        (app, dir)
    }

    /// A pot that holds the capability combination (plans/security.md,
    /// Step 5), confirmed.
    fn body() -> Value {
        let mut body = serde_json::to_value(super::input("Tester")).unwrap();
        body["confirmCombination"] = json!(true);
        body
    }

    async fn create_pot(app: &crate::app::AppState) -> String {
        let (status, created) =
            call(app, "POST", "/api/pots", Some("alice"), None, Some(body())).await;
        assert_eq!(status, 201, "{created}");
        created["pot"]["id"].as_str().unwrap().to_owned()
    }

    #[tokio::test]
    async fn saving_a_pot_on_the_removed_sign_in_says_why() {
        let (app, _dir) = app();
        let mut body = body();
        body["models"]["main"]["provider"] = json!("oauth:anthropic");
        let (status, refused) =
            call(&app, "POST", "/api/pots", Some("alice"), None, Some(body)).await;
        assert_eq!(status, 400, "{refused}");
        assert_eq!(refused["error"]["code"], "unknown_model", "{refused}");
        assert_eq!(
            refused["error"]["message"],
            pirc_protocol::REMOVED_SIGN_IN_MESSAGE
        );
    }

    /// What a pot observed or worked in and that was deleted since does not
    /// block saving its other settings.
    #[tokio::test]
    async fn a_deleted_source_does_not_block_saving_the_pot() {
        use crate::db::Store;
        let (app, _dir) = app();
        let pot = create_pot(&app).await;
        let session = app
            .db
            .lock()
            .create_session("node:repo", "node://node/gone", "node", "gone", "alice")
            .unwrap()
            .id;
        let path = format!("/api/pots/{pot}");
        let save = async |edit: &dyn Fn(&mut Value)| {
            let (_, read) = call(&app, "GET", &path, Some("alice"), None, None).await;
            let mut permissions = read["pot"]["permissions"].clone();
            edit(&mut permissions);
            let body = json!({ "revision": read["pot"]["revision"], "permissions": permissions,
                "confirmCombination": true });
            call(&app, "PATCH", &path, Some("alice"), None, Some(body)).await
        };
        let observed = json!([{ "kind": "session", "ref": session }]);
        let (status, saved) = save(&|p| {
            p["observe"] = observed.clone();
        })
        .await;
        assert_eq!(status, 200, "{saved}");
        {
            let conn = app.db.lock();
            conn.begin_session_deletion(&session, "alice").unwrap();
            conn.finish_session_deletion(&session).unwrap();
        }
        let (status, saved) = save(&|p| p["maxConcurrentWorks"] = json!(3)).await;
        assert_eq!(status, 200, "{saved}");
        // The same for the folder it works in.
        app.db
            .lock()
            .execute(
                "INSERT INTO workspace_deletions(workspace_id,owner_user,status,created_at)
                 VALUES('node:repo','alice','deleted',0)",
                [],
            )
            .unwrap();
        let (status, saved) = save(&|p| p["maxConcurrentWorks"] = json!(2)).await;
        assert_eq!(status, 200, "{saved}");
        // A conversation the pot did not have is still refused.
        let (status, refused) = save(&|p| {
            p["observe"] = json!([{ "kind": "session", "ref": "nothing" }]);
        })
        .await;
        assert_eq!(status, 400, "{refused}");
    }

    #[tokio::test]
    async fn observation_notifications_are_listed_and_read_over_http() {
        let (app, _dir) = app();
        let (status, listed) = call(
            &app,
            "GET",
            "/api/observation-notifications?state=open",
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!((status, listed["notifications"].clone()), (200, json!([])));
        assert_eq!(
            call(
                &app,
                "GET",
                "/api/observation-notifications?state=all",
                Some("alice"),
                None,
                None
            )
            .await
            .0,
            400
        );
        assert_eq!(
            call(
                &app,
                "POST",
                "/api/observation-notifications/notif_x/read",
                Some("alice"),
                None,
                None
            )
            .await
            .0,
            404
        );
    }

    #[tokio::test]
    async fn causal_roots_are_read_resumed_and_stopped_by_their_owner_only() {
        let (app, _dir) = app();
        let pot = create_pot(&app).await;
        let (_, thread) = call(
            &app,
            "GET",
            &format!("/api/pots/{pot}/thread"),
            Some("alice"),
            None,
            None,
        )
        .await;
        let thread_id = thread["thread"]["id"].as_str().unwrap().to_owned();
        let (status, posted) = call(
            &app,
            "POST",
            &format!("/api/threads/{thread_id}/messages"),
            Some("alice"),
            None,
            Some(json!({ "body": "Go" })),
        )
        .await;
        assert_eq!(status, 201, "{posted}");
        let root_id: String = app
            .db
            .lock()
            .query_row(
                "SELECT id FROM causal_roots WHERE initiator_pot=?1",
                [&pot],
                |r| r.get(0),
            )
            .unwrap();
        let path = format!("/api/causal-roots/{root_id}");
        let (status, read) = call(&app, "GET", &path, Some("alice"), None, None).await;
        assert_eq!(status, 200, "{read}");
        assert_eq!(read["causalRoot"]["originKind"], "user_message");
        assert_eq!(read["causalRoot"]["state"], "active");
        assert_eq!(
            call(&app, "GET", &path, Some("bob"), None, None).await.0,
            404
        );
        // Only a suspension is resumable.
        app.db
            .lock()
            .execute(
                "UPDATE causal_roots SET state='suspended' WHERE id=?1",
                [&root_id],
            )
            .unwrap();
        let (status, resumed) = call(
            &app,
            "POST",
            &format!("{path}/resume"),
            Some("alice"),
            None,
            Some(json!({})),
        )
        .await;
        assert_eq!(status, 200, "{resumed}");
        assert_eq!(resumed["causalRoot"]["state"], "active");
        let (status, stopped) = call(
            &app,
            "POST",
            &format!("{path}/stop"),
            Some("alice"),
            None,
            Some(json!({})),
        )
        .await;
        assert_eq!(status, 200, "{stopped}");
        assert_eq!(stopped["causalRoot"]["state"], "stopped");
        let wake: String = app
            .db
            .lock()
            .query_row("SELECT state FROM pot_wakes WHERE pot_id=?1", [&pot], |r| {
                r.get(0)
            })
            .unwrap();
        assert_eq!(wake, "failed");
        assert_eq!(
            call(
                &app,
                "POST",
                &format!("{path}/resume"),
                Some("alice"),
                None,
                Some(json!({})),
            )
            .await
            .0,
            409
        );
    }

    #[tokio::test]
    async fn observe_scopes_must_be_the_owners_own() {
        let (app, _dir) = app();
        let mut pot = body();
        pot["permissions"]["observe"] = json!([{ "kind": "session", "ref": "someone-elses" }]);
        let (status, error) = call(&app, "POST", "/api/pots", Some("alice"), None, Some(pot)).await;
        assert_eq!(status, 400, "{error}");
        let mut pot = body();
        pot["permissions"]["observe"] = json!([{ "kind": "workspace", "ref": "node:hidden" }]);
        assert_ne!(
            call(&app, "POST", "/api/pots", Some("alice"), None, Some(pot))
                .await
                .0,
            201
        );
    }

    #[tokio::test]
    async fn the_owner_reads_activity_and_a_pots_view_over_http() {
        let (app, _dir) = app();
        let (_, created) = call(&app, "POST", "/api/pots", Some("alice"), None, Some(body())).await;
        let id = created["pot"]["id"].as_str().unwrap().to_owned();
        let (status, page) = call(
            &app,
            "GET",
            "/api/activity?kind=created&limit=10",
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(status, 200, "{page}");
        assert_eq!(page["activity"][0]["potName"], "Tester");
        assert_eq!(
            page["activity"][0]["counterpart"],
            json!({ "kind": "user" })
        );
        assert!(page.get("nextBefore").is_none());
        let (_, bobs) = call(&app, "GET", "/api/activity", Some("bob"), None, None).await;
        assert_eq!(bobs["activity"], json!([]));
        assert_eq!(
            call(
                &app,
                "GET",
                "/api/activity?kind=bogus",
                Some("alice"),
                None,
                None
            )
            .await
            .0,
            400
        );
        assert_eq!(
            call(
                &app,
                "GET",
                "/api/activity?as=pot",
                Some("alice"),
                None,
                None
            )
            .await
            .0,
            400
        );
        let (status, view) = call(
            &app,
            "GET",
            &format!("/api/pots/{id}/view"),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!((status, view["potId"].as_str()), (200, Some(id.as_str())));
        assert_eq!(
            call(
                &app,
                "GET",
                &format!("/api/pots/{id}/view"),
                Some("bob"),
                None,
                None
            )
            .await
            .0,
            404
        );
    }

    #[tokio::test]
    async fn the_pot_list_says_what_waits_and_what_is_left() {
        let (app, _dir) = app();
        let (_, created) = call(&app, "POST", "/api/pots", Some("alice"), None, Some(body())).await;
        let id = created["pot"]["id"].as_str().unwrap().to_owned();
        assert_eq!(
            (
                created["pot"]["status"].as_str(),
                created["pot"]["needsYou"].as_u64()
            ),
            (Some("idle"), Some(0))
        );
        assert_eq!(created["pot"]["budgetLeft"]["moneyMicros"], 20_000_000);
        assert_eq!(created["pot"]["budgetLeft"]["tokens"], 500_000);
        // A pending model approval and a proposed handover count as waiting.
        let approval = app
            .request_approval(
                "alice",
                &id,
                crate::pots::approvals::NewApproval {
                    work_title: "Fix".into(),
                    workspace_id: "node:repo".into(),
                    instruction: "Fix the build.".into(),
                    provider: "oauth:openai-codex".into(),
                    model: "claude-opus-5".into(),
                    thinking: None,
                    reason: String::new(),
                    estimate_micros: 0,
                    remaining_micros: None,
                },
            )
            .unwrap();
        let (_, listed) = call(&app, "GET", "/api/pots", Some("alice"), None, None).await;
        assert_eq!(listed["pots"][0]["needsYou"], 1);
        // Answering clears it; a paused pot is unavailable.
        crate::pots::approvals::answer(
            &mut app.db.lock(),
            "alice",
            &approval.id,
            crate::pots::approvals::Answer {
                answer: crate::pots::approvals::Decision::Deny,
                reason: None,
                instruction_digest: None,
            },
        )
        .unwrap();
        let state = crate::pots::store::read(&app.db.lock(), "alice", &id).unwrap();
        crate::pots::store::set_state(
            &mut app.db.lock(),
            "alice",
            &id,
            state.revision,
            super::PotState::Paused,
        )
        .unwrap();
        let (_, read) = call(
            &app,
            "GET",
            &format!("/api/pots/{id}"),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(read["pot"]["status"], "unavailable");
        assert_eq!(read["pot"]["needsYou"], 0);
        // A limit turned off has no budgetLeft entry.
        let mut input = body();
        input["permissions"]["budgetMoneyMonthMicros"] = json!(null);
        let (status, off) = call(&app, "POST", "/api/pots", Some("alice"), None, Some(input)).await;
        assert_eq!(status, 201, "{off}");
        assert_eq!(
            off["pot"]["permissions"]["budgetMoneyMonthMicros"],
            json!(null)
        );
        assert_eq!(off["pot"]["budgetLeft"]["moneyMicros"], json!(null));
        assert_eq!(off["pot"]["budgetLeft"]["tokens"], 500_000);
    }

    #[tokio::test]
    async fn the_owner_talks_to_a_pot_and_its_groups_over_http() {
        let (app, _dir) = app();
        let mut ids = Vec::new();
        for name in ["Tester", "Helper"] {
            let mut pot = body();
            pot["profile"]["name"] = json!(name);
            let (status, created) =
                call(&app, "POST", "/api/pots", Some("alice"), None, Some(pot)).await;
            assert_eq!(status, 201, "{created}");
            ids.push(created["pot"]["id"].as_str().unwrap().to_owned());
        }
        let (status, direct) = call(
            &app,
            "GET",
            &format!("/api/pots/{}/thread", ids[0]),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(
            (status, direct["thread"]["kind"].as_str()),
            (200, Some("direct"))
        );
        let thread = direct["thread"]["id"].as_str().unwrap().to_owned();
        let messages = format!("/api/threads/{thread}/messages");
        let (status, posted) = call(
            &app,
            "POST",
            &messages,
            Some("alice"),
            None,
            Some(json!({ "body": "Hi" })),
        )
        .await;
        assert_eq!(status, 201, "{posted}");
        assert_eq!(posted["woken"], json!([ids[0]]));
        let (_, page) = call(
            &app,
            "GET",
            &format!("{messages}?before=99"),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(page["messages"][0]["body"], "Hi");
        // Another owner sees no thread; unknown fields are refused.
        assert_eq!(
            call(&app, "GET", &messages, Some("bob"), None, None)
                .await
                .0,
            404
        );
        assert_eq!(
            call(
                &app,
                "POST",
                &messages,
                Some("alice"),
                None,
                Some(json!({ "body": "x", "as": "pot" }))
            )
            .await
            .0,
            400
        );
        let group = json!({ "name": "Pair", "hostPotId": ids[0], "memberPotIds": [ids[1]] });
        let (status, created) = call(
            &app,
            "POST",
            "/api/threads",
            Some("alice"),
            None,
            Some(group),
        )
        .await;
        assert_eq!(
            (status, created["thread"]["kind"].as_str()),
            (201, Some("group"))
        );
        let (_, listed) = call(&app, "GET", "/api/threads", Some("alice"), None, None).await;
        assert_eq!(listed["threads"].as_array().unwrap().len(), 2);
    }

    /// The capability combination (plans/security.md, Step 5): a create or
    /// a save of the reach sections that holds all three legs and acts
    /// unattended needs `confirmCombination`; the confirmation is stored
    /// with the revision and kept by saves of other sections and by pause.
    #[tokio::test]
    async fn the_capability_combination_needs_confirmation() {
        let (app, _dir) = app();
        let mut unconfirmed = body();
        unconfirmed
            .as_object_mut()
            .unwrap()
            .remove("confirmCombination");
        let (status, refused) = call(
            &app,
            "POST",
            "/api/pots",
            Some("alice"),
            None,
            Some(unconfirmed.clone()),
        )
        .await;
        assert_eq!(status, 409, "{refused}");
        assert_eq!(refused["error"]["code"], "combination_unconfirmed");
        assert_eq!(
            refused["error"]["details"]["combination"],
            json!({ "externalReading": true, "sensitiveAccess": true, "effectOrOutbound": true,
                    "unattended": true, "needsConfirmation": true, "confirmed": false })
        );
        let (_, listed) = call(&app, "GET", "/api/pots", Some("alice"), None, None).await;
        assert_eq!(listed["pots"], json!([]), "nothing was saved");
        let mut odd = body();
        odd["confirmCombination"] = json!("yes");
        assert_eq!(
            call(&app, "POST", "/api/pots", Some("alice"), None, Some(odd))
                .await
                .0,
            400
        );

        let (status, created) =
            call(&app, "POST", "/api/pots", Some("alice"), None, Some(body())).await;
        assert_eq!(status, 201, "{created}");
        assert_eq!(created["pot"]["combination"]["needsConfirmation"], true);
        assert_eq!(created["pot"]["combination"]["confirmed"], true);
        assert!(created["pot"].get("confirmCombination").is_none());
        let id = created["pot"]["id"].as_str().unwrap().to_owned();
        let path = format!("/api/pots/{id}");
        let stored = |app: &crate::app::AppState| {
            crate::pots::combination::confirmed_revision(&app.db.lock(), &id).unwrap()
        };
        assert_eq!(stored(&app), Some(1));

        // A save of another section keeps the confirmation.
        let (status, renamed) = call(
            &app,
            "PATCH",
            &path,
            Some("alice"),
            None,
            Some(json!({ "revision": 1, "profile": { "name": "Renamed", "avatarColor": 3 } })),
        )
        .await;
        assert_eq!(status, 200, "{renamed}");
        assert_eq!(renamed["pot"]["combination"]["confirmed"], true);
        // So does a pause.
        let (status, paused) = call(
            &app,
            "POST",
            &format!("{path}/pause"),
            Some("alice"),
            None,
            Some(json!({ "revision": 2 })),
        )
        .await;
        assert_eq!(status, 200, "{paused}");
        assert_eq!(paused["pot"]["combination"]["confirmed"], true);

        // A save of the reach sections asks again, and stores the new
        // revision.
        let permissions = created["pot"]["permissions"].clone();
        let (status, refused) = call(
            &app,
            "PATCH",
            &path,
            Some("alice"),
            None,
            Some(json!({ "revision": 3, "permissions": permissions })),
        )
        .await;
        assert_eq!(status, 409, "{refused}");
        assert_eq!(refused["error"]["code"], "combination_unconfirmed");
        // A stale revision is still a revision conflict.
        let (status, stale) = call(
            &app,
            "PATCH",
            &path,
            Some("alice"),
            None,
            Some(json!({ "revision": 2, "permissions": permissions })),
        )
        .await;
        assert_eq!(
            (status, stale["error"]["code"].as_str()),
            (409, Some("revision_conflict"))
        );
        let (status, saved) = call(
            &app,
            "PATCH",
            &path,
            Some("alice"),
            None,
            Some(json!({ "revision": 3, "permissions": permissions, "confirmCombination": true })),
        )
        .await;
        assert_eq!(status, 200, "{saved}");
        assert_eq!(saved["pot"]["combination"]["confirmed"], true);
        assert_eq!(stored(&app), Some(4));

        // Without observe scopes and reviews it acts only when asked: no
        // confirmation is needed, and the stored one is cleared.
        let mut quiet = permissions.clone();
        quiet["reach"] = json!("work");
        quiet["observe"] = json!([]);
        let (status, saved) = call(
            &app,
            "PATCH",
            &path,
            Some("alice"),
            None,
            Some(json!({ "revision": 4, "permissions": quiet, "autonomy": { "intervalS": null } })),
        )
        .await;
        assert_eq!(status, 200, "{saved}");
        assert_eq!(
            saved["pot"]["combination"],
            json!({ "externalReading": true, "sensitiveAccess": true, "effectOrOutbound": true,
                    "unattended": false, "needsConfirmation": false, "confirmed": false })
        );
        assert_eq!(stored(&app), None);
        // Turning reviews on again needs it again.
        let (status, refused) = call(
            &app,
            "PATCH",
            &path,
            Some("alice"),
            None,
            Some(json!({ "revision": 5, "autonomy": { "intervalS": 3600 } })),
        )
        .await;
        assert_eq!(status, 409, "{refused}");

        // A pot made without the user's confirmation (before this step)
        // reads as unconfirmed.
        let legacy =
            crate::pots::store::create(&mut app.db.lock(), "alice", super::input("Legacy"))
                .unwrap();
        let (_, read) = call(
            &app,
            "GET",
            &format!("/api/pots/{}", legacy.id),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(read["pot"]["combination"]["needsConfirmation"], true);
        assert_eq!(read["pot"]["combination"]["confirmed"], false);

        // Other refusals come before the missing confirmation: an unknown
        // message peer, an archived pot and the pot limit.
        let mut peer = unconfirmed.clone();
        peer["permissions"]["dm"]["sendTo"] = json!(["pot-nobody"]);
        let (status, error) =
            call(&app, "POST", "/api/pots", Some("alice"), None, Some(peer)).await;
        assert_eq!(
            (status, error["error"]["code"].as_str()),
            (400, Some("invalid_input")),
            "{error}"
        );
        let archived = crate::pots::store::set_state(
            &mut app.db.lock(),
            "alice",
            &legacy.id,
            legacy.revision,
            super::PotState::Archived,
        )
        .unwrap();
        let (status, error) = call(
            &app,
            "PATCH",
            &format!("/api/pots/{}", legacy.id),
            Some("alice"),
            None,
            Some(json!({ "revision": archived.revision, "permissions": permissions })),
        )
        .await;
        assert_eq!(
            (status, error["error"]["code"].as_str()),
            (409, Some("pot_archived")),
            "{error}"
        );
        let count: i64 = app
            .db
            .lock()
            .query_row("SELECT count(*) FROM pots", [], |r| r.get(0))
            .unwrap();
        for n in count..crate::pots::store::MAX_POTS {
            crate::pots::store::create(&mut app.db.lock(), "alice", super::input(&format!("P{n}")))
                .unwrap();
        }
        let (status, error) = call(
            &app,
            "POST",
            "/api/pots",
            Some("alice"),
            None,
            Some(unconfirmed),
        )
        .await;
        assert_eq!(
            (status, error["error"]["code"].as_str()),
            (409, Some("limit_reached")),
            "{error}"
        );
    }

    #[tokio::test]
    async fn the_owner_creates_reads_updates_and_pauses_a_pot() {
        let (app, _dir) = app();
        let (status, created) =
            call(&app, "POST", "/api/pots", Some("alice"), None, Some(body())).await;
        assert_eq!(status, 201, "{created}");
        let id = created["pot"]["id"].as_str().unwrap().to_owned();
        assert_eq!(created["pot"]["profile"]["name"], "Tester");
        assert_eq!(created["pot"]["permissions"]["reach"], "work");

        let (status, listed) = call(&app, "GET", "/api/pots", Some("alice"), None, None).await;
        assert_eq!((status, listed["pots"].as_array().unwrap().len()), (200, 1));
        // Another owner can neither see nor change it.
        assert_eq!(
            call(
                &app,
                "GET",
                &format!("/api/pots/{id}"),
                Some("bob"),
                None,
                None
            )
            .await
            .0,
            404
        );
        assert_eq!(
            call(
                &app,
                "POST",
                &format!("/api/pots/{id}/pause"),
                Some("bob"),
                None,
                Some(json!({"revision":1}))
            )
            .await
            .0,
            404
        );

        let (status, updated) = call(
            &app,
            "PATCH",
            &format!("/api/pots/{id}"),
            Some("alice"),
            None,
            Some(json!({ "revision": 1, "profile": { "name": "Night tester", "avatarColor": 3 } })),
        )
        .await;
        assert_eq!(status, 200, "{updated}");
        assert_eq!(updated["pot"]["profile"]["name"], "Night tester");
        assert_eq!(updated["pot"]["revision"], 2);

        let (status, paused) = call(
            &app,
            "POST",
            &format!("/api/pots/{id}/pause"),
            Some("alice"),
            None,
            Some(json!({"revision":2})),
        )
        .await;
        assert_eq!(
            (status, paused["pot"]["state"].as_str()),
            (200, Some("paused"))
        );
        let (status, resumed) = call(
            &app,
            "POST",
            &format!("/api/pots/{id}/resume"),
            Some("alice"),
            None,
            Some(json!({"revision":3})),
        )
        .await;
        assert_eq!(
            (status, resumed["pot"]["state"].as_str()),
            (200, Some("active"))
        );
    }

    #[tokio::test]
    async fn models_must_be_served_and_locations_visible() {
        let (app, _dir) = app();
        let mut unknown = body();
        unknown["models"]["fallbacks"] = json!([{ "provider": "work-openai", "model": "gpt-9" }]);
        let (status, error) = call(
            &app,
            "POST",
            "/api/pots",
            Some("alice"),
            None,
            Some(unknown),
        )
        .await;
        assert_eq!(
            (status, error["error"]["code"].as_str()),
            (400, Some("unknown_model"))
        );
        // A pot never runs on the user's Claude Code, as its own model or for
        // work it delegates.
        for field in ["fallbacks", "workModels"] {
            let mut claude = body();
            claude["models"][field] = json!([{ "provider": "claude-code", "model": "default" }]);
            let (status, error) =
                call(&app, "POST", "/api/pots", Some("alice"), None, Some(claude)).await;
            assert!(
                status == 400
                    && matches!(
                        error["error"]["code"].as_str(),
                        Some("unknown_model" | "invalid_input")
                    ),
                "{error}"
            );
        }
        // Nor on the user's Antigravity.
        for field in ["fallbacks", "workModels"] {
            let mut installed = body();
            installed["models"][field] = json!([{ "provider": "antigravity", "model": "default" }]);
            let (status, error) = call(
                &app,
                "POST",
                "/api/pots",
                Some("alice"),
                None,
                Some(installed),
            )
            .await;
            assert!(
                status == 400
                    && matches!(
                        error["error"]["code"].as_str(),
                        Some("unknown_model" | "invalid_input")
                    ),
                "{error}"
            );
        }
        let mut hidden = body();
        hidden["permissions"]["workLocations"] =
            json!([{ "workspaceId": "node:missing", "access": "read" }]);
        assert_ne!(
            call(&app, "POST", "/api/pots", Some("alice"), None, Some(hidden))
                .await
                .0,
            201
        );
        let mut extra = body();
        extra["permissions"]["unlimited"] = json!(true);
        assert_eq!(
            call(&app, "POST", "/api/pots", Some("alice"), None, Some(extra))
                .await
                .0,
            400
        );
    }

    #[tokio::test]
    async fn settings_round_trip_with_a_revision() {
        let (app, _dir) = app();
        let (status, got) =
            call(&app, "GET", "/api/pots/settings", Some("alice"), None, None).await;
        assert_eq!(status, 200);
        let mut next = got["settings"].clone();
        next["capTokensDay"] = json!(2_000_000);
        let (status, saved) = call(
            &app,
            "PATCH",
            "/api/pots/settings",
            Some("alice"),
            None,
            Some(next.clone()),
        )
        .await;
        assert_eq!(
            (status, saved["settings"]["capTokensDay"].as_i64()),
            (200, Some(2_000_000))
        );
        next["onExhausted"] = json!("spend_more");
        next["revision"] = saved["settings"]["revision"].clone();
        assert_eq!(
            call(
                &app,
                "PATCH",
                "/api/pots/settings",
                Some("alice"),
                None,
                Some(next)
            )
            .await
            .0,
            400
        );
        let (_, capabilities) =
            call(&app, "GET", "/api/capabilities", Some("alice"), None, None).await;
        assert_eq!(capabilities["features"]["pots"]["enabled"], true);
    }

    #[tokio::test]
    async fn budget_requests_are_listed_and_answered_over_http() {
        use crate::pots::budget::{self, RequestInput, Window};
        use std::sync::Arc;
        use std::sync::atomic::{AtomicBool, Ordering};

        let (app, _dir) = app();
        let pot = create_pot(&app).await;
        let fired = Arc::new(AtomicBool::new(false));
        let flag = fired.clone();
        let _hint = app.hints.budget_requests.add(
            "alice".into(),
            Arc::new(move || flag.store(true, Ordering::SeqCst)),
        );
        let request = budget::request(
            &mut app.db.lock(),
            "alice",
            &pot,
            RequestInput {
                amount_micros: Some(1_500_000),
                tokens: None,
                window: Window::Month,
                reason: "More review time".into(),
            },
        )
        .unwrap();
        // A store write alone sends no hint; the answer route does.
        assert!(!fired.swap(false, Ordering::SeqCst));
        let path = "/api/budget-requests?state=pending";
        let (status, listed) = call(&app, "GET", path, Some("alice"), None, None).await;
        assert_eq!(status, 200, "{listed}");
        assert_eq!(listed["budgetRequests"][0]["id"], request.id.as_str());
        assert_eq!(listed["budgetRequests"][0]["amountMicros"], 1_500_000);
        assert_eq!(
            call(
                &app,
                "GET",
                "/api/budget-requests?state=unknown",
                Some("alice"),
                None,
                None
            )
            .await
            .0,
            400
        );
        assert!(
            call(&app, "GET", "/api/budget-requests", Some("bob"), None, None)
                .await
                .1["budgetRequests"]
                .as_array()
                .unwrap()
                .is_empty()
        );
        let answer = format!("/api/budget-requests/{}/answer", request.id);
        assert_eq!(
            call(
                &app,
                "POST",
                &answer,
                Some("alice"),
                None,
                Some(json!({ "answer": "approve", "budget": 1 }))
            )
            .await
            .0,
            400
        );
        assert_eq!(
            call(
                &app,
                "POST",
                &answer,
                Some("alice"),
                None,
                Some(json!({ "answer": "approve_amount" }))
            )
            .await
            .0,
            400
        );
        assert_eq!(
            call(
                &app,
                "POST",
                &answer,
                Some("bob"),
                None,
                Some(json!({ "answer": "deny" }))
            )
            .await
            .0,
            404
        );
        let (status, answered) = call(
            &app,
            "POST",
            &answer,
            Some("alice"),
            None,
            Some(json!({ "answer": "approve_amount", "amount": 2_000_000 })),
        )
        .await;
        assert_eq!(status, 200, "{answered}");
        assert_eq!(answered["budgetRequest"]["state"], "approved_amount");
        assert_eq!(answered["budgetRequest"]["approvedAmountMicros"], 2_000_000);
        assert!(fired.swap(false, Ordering::SeqCst), "answer hints");
        let (_, updated) = call(
            &app,
            "GET",
            &format!("/api/pots/{pot}"),
            Some("alice"),
            None,
            None,
        )
        .await;
        // The approval is for this month only: the pot's standing cap stays.
        assert_eq!(
            updated["pot"]["permissions"]["budgetMoneyMonthMicros"],
            20_000_000
        );
        let (_, pending) = call(&app, "GET", path, Some("alice"), None, None).await;
        assert_eq!(pending["budgetRequests"], Value::Array(Vec::new()));
        // The answer is a system message in the pot's direct thread.
        let (_, thread) = call(
            &app,
            "GET",
            &format!("/api/pots/{pot}/thread"),
            Some("alice"),
            None,
            None,
        )
        .await;
        let (_, page) = call(
            &app,
            "GET",
            &format!(
                "/api/threads/{}/messages",
                thread["thread"]["id"].as_str().unwrap()
            ),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert!(page["messages"].as_array().unwrap().iter().any(|message| {
            message["body"]
                .as_str()
                .is_some_and(|body| body.contains("approved"))
        }));
    }

    /// The message a refusal carries, so a 404 from a mistyped path cannot pass.
    fn not_found(reply: (u16, Value)) -> String {
        assert_eq!(reply.0, 404, "{}", reply.1);
        reply.1["error"]["message"].as_str().unwrap().to_owned()
    }

    /// Restore, marking a thread read, retiring, the handover routes and
    /// taking work over are refused to another owner, who learns nothing
    /// and changes nothing (plans/security.md, Step 9).
    #[tokio::test]
    async fn another_owner_is_refused_at_each_pot_route() {
        let (app, _dir) = app();
        let pot = create_pot(&app).await;
        app.db
            .lock()
            .execute(
                "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,model,created_at,updated_at)
                 VALUES('w1','alice',?1,'w1','node:repo','w1','p','m',0,0)",
                [&pot],
            )
            .unwrap();
        let (_, thread) = call(
            &app,
            "GET",
            &format!("/api/pots/{pot}/thread"),
            Some("alice"),
            None,
            None,
        )
        .await;
        let thread_id = thread["thread"]["id"].as_str().unwrap().to_owned();
        let to_user = json!({"fromPotId": pot, "to": {"kind": "user"}});
        let (status, handover) = call(
            &app,
            "POST",
            "/api/handovers",
            Some("alice"),
            None,
            Some(to_user.clone()),
        )
        .await;
        assert_eq!(status, 201, "{handover}");
        let handover_id = handover["handover"]["id"].as_str().unwrap().to_owned();
        let handover_revision = handover["handover"]["revision"].clone();

        let bob = |method: &'static str, path: String, body: Option<Value>| {
            let app = app.clone();
            async move { call(&app, method, &path, Some("bob"), None, body).await }
        };
        let pot_missing = "Pot not found";
        for (method, path, body) in [
            (
                "POST",
                format!("/api/pots/{pot}/restore"),
                json!({"revision": 1}),
            ),
            (
                "POST",
                format!("/api/pots/{pot}/retire/preview"),
                json!({"mode": "delete"}),
            ),
            (
                "POST",
                format!("/api/pots/{pot}/retire"),
                json!({"mode": "delete", "revision": 1}),
            ),
            ("POST", "/api/handovers".to_owned(), to_user.clone()),
        ] {
            assert_eq!(
                not_found(bob(method, path.clone(), Some(body)).await),
                pot_missing,
                "{path}"
            );
        }
        assert_eq!(
            not_found(
                bob(
                    "POST",
                    format!("/api/threads/{thread_id}/read"),
                    Some(json!({"seq": 1}))
                )
                .await
            ),
            "Thread not found"
        );
        assert_eq!(
            not_found(bob("POST", "/api/pot-works/w1/take-over".to_owned(), None).await),
            "Work not found"
        );
        for (method, path, body) in [
            ("GET", format!("/api/handovers/{handover_id}"), None),
            (
                "POST",
                format!("/api/handovers/{handover_id}/confirm"),
                Some(json!({"revision": handover_revision})),
            ),
            ("POST", format!("/api/handovers/{handover_id}/reject"), None),
        ] {
            assert_eq!(
                not_found(bob(method, path.clone(), body).await),
                "Handover not found",
                "{path}"
            );
        }
        let (status, listed) = bob("GET", "/api/handovers".to_owned(), None).await;
        assert_eq!((status, listed["handovers"].clone()), (200, json!([])));

        // Nothing of alice's changed.
        let (_, read) = call(
            &app,
            "GET",
            &format!("/api/pots/{pot}"),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(read["pot"]["state"], "active");
        let conn = app.db.lock();
        let (work_state, handover_state, read_seq): (String, String, i64) = conn
            .query_row(
                "SELECT (SELECT state FROM pot_works WHERE id='w1'),
                        (SELECT state FROM pot_handovers WHERE id=?1),
                        (SELECT last_read_seq FROM threads WHERE id=?2)",
                [&handover_id, &thread_id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .unwrap();
        assert_eq!(
            (work_state.as_str(), handover_state.as_str(), read_seq),
            ("open", "proposed", 0)
        );
    }
}

#[test]
fn the_context_is_the_asking_sessions_pot_only() {
    let db = db();
    let mut conn = db.lock();
    let pot = create(&mut conn, "alice", input("Tester")).unwrap();
    let other = create(&mut conn, "alice", input("Researcher")).unwrap();
    conn.execute(
        "UPDATE pot_runtime SET session_id='session-of-tester' WHERE pot_id=?1",
        [&pot.id],
    )
    .unwrap();
    let context = super::ops::context(&conn, "alice", "session-of-tester", "UTC").unwrap();
    assert_eq!(context["pot"]["id"], pot.id.as_str());
    assert_eq!(context["pot"]["name"], "Tester");
    assert_eq!(context["pot"]["personality"], "Calm and exact.");
    let direct = super::threads::direct(&conn, "alice", &pot.id).unwrap();
    assert_eq!(context["directThreadId"], direct.id.as_str());
    let summary = context["pot"]["permissions"].as_str().unwrap();
    assert!(summary.contains("start work"), "{summary}");
    assert!(summary.contains("node:repo (write)"), "{summary}");
    // Another session, or another owner, is not this pot.
    assert_eq!(
        super::ops::context(&conn, "alice", "unknown", "UTC")
            .unwrap_err()
            .code,
        "not_a_pot"
    );
    assert_eq!(
        super::ops::context(&conn, "bob", "session-of-tester", "UTC")
            .unwrap_err()
            .code,
        "not_a_pot"
    );
    assert_ne!(context["pot"]["id"], other.id.as_str());
}

#[test]
fn the_pots_context_budget_uses_the_gateways_windows() {
    let db = db();
    let mut conn = db.lock();
    let pot = create(&mut conn, "alice", input("Tester")).unwrap();
    conn.execute(
        "UPDATE pot_runtime SET session_id='pot-session' WHERE pot_id=?1",
        [&pot.id],
    )
    .unwrap();
    let at = |text: &str| {
        chrono::DateTime::parse_from_rfc3339(text)
            .unwrap()
            .timestamp_millis()
    };
    // 2026-12-24 10:00 UTC is 18:00 in Taipei; its day began at 16:00 UTC
    // on the day before, so this usage is today in the Gateway's zone only.
    let now = at("2026-12-24T10:00:00Z");
    conn.execute(
        "INSERT INTO usage_events(at,owner_user,node_id,node_session,actor_kind,actor_id,
           provider,model,auth_kind,input_tokens,output_tokens,cache_read_tokens,
           cache_write_tokens,cost_micros,outcome)
         VALUES(?1,'alice','node','past','pot',?2,'work-anthropic','claude-fable-5','api_key',
           450000,0,0,0,0,'ok')",
        rusqlite::params![at("2026-12-23T16:01:00Z"), pot.id],
    )
    .unwrap();
    let context =
        super::ops::context_at(&conn, "alice", "pot-session", "Asia/Taipei", now).unwrap();
    assert_eq!(
        context["budget"],
        json!([{ "unit": "tokens", "percent": 90, "window": "day" }])
    );
}

mod runtime {
    use super::super::runtime::{self, NewWake, Source};
    use super::super::{ops, threads};
    use crate::db::Store;
    use crate::nodes::ConnectedNode;
    use crate::util::now_ms;
    use base64::{Engine as _, engine::general_purpose::STANDARD};
    use pirc_protocol::{HttpMethod, ModeId, NodeHttpRequest, NodeHttpResponse};
    use serde_json::{Value, json};
    use std::sync::{Arc, Mutex};

    /// What the fake chat node's session shows.
    #[derive(Clone, Copy, PartialEq)]
    enum Stage {
        Running,
        Answered,
        /// Over, without a final answer.
        Ended,
    }

    struct Fake {
        requests: Mutex<Vec<NodeHttpRequest>>,
        stage: Mutex<Stage>,
        refuse_delivery: Mutex<bool>,
        delivered: Mutex<Option<Value>>,
        /// What the Node answers about a wake it is asked about.
        holds: Mutex<bool>,
        /// The session is too large for one frame: only a chunked read of its
        /// snapshot is answered.
        large: Mutex<bool>,
        /// A host before the files of Chat.
        takes_no_files: Mutex<bool>,
        /// The files that arrived: what was said of each, and its content.
        files: Mutex<Vec<(Value, Vec<u8>)>>,
        /// What the pot hands over.
        gives: Mutex<Vec<u8>>,
    }

    fn chat_node() -> ConnectedNode {
        ConnectedNode {
            updater: None,
            host: None,
            id: "chat".into(),
            role: pirc_protocol::NodeRole::Chat,
            modes: vec![ModeId::new("pot").unwrap()],
            workspaces: vec![pirc_protocol::RegisteredWorkspace {
                checkpoint_private: false,
                id: "pots".into(),
                display_name: "Pots".into(),
                mode: ModeId::new("pot").unwrap(),
                roles: None,
                repo: None,
                ledger_key: None,
            }],
            connected_at: now_ms(),
            last_seen_at: now_ms(),
            added: Default::default(),
        }
    }

    fn respond(fake: &Fake, request: &NodeHttpRequest) -> NodeHttpResponse {
        let ok = |status, body: Value| NodeHttpResponse {
            status,
            body: Some(body),
        };
        match (request.method, request.url.as_str()) {
            (HttpMethod::Post, url) if url.starts_with("/api/session-creations/internal") => {
                ok(201, json!({ "session": { "id": "remote-pot" } }))
            }
            (HttpMethod::Patch, "/api/sessions/remote-pot") => ok(200, json!({})),
            (HttpMethod::Post, "/api/sessions/remote-pot/transfers") => {
                if *fake.takes_no_files.lock().unwrap() {
                    return ok(404, json!({}));
                }
                fake.files
                    .lock()
                    .unwrap()
                    .push((request.payload.clone().unwrap(), Vec::new()));
                ok(200, json!({ "transfer": { "received": 0 } }))
            }
            (HttpMethod::Put, url) if url.contains("/transfers/") => {
                let mut files = fake.files.lock().unwrap();
                let at = files.len();
                let (about, content) = files.last_mut().unwrap();
                content.extend(
                    STANDARD
                        .decode(request.body_base64.as_ref().unwrap())
                        .unwrap(),
                );
                let mut transfer = json!({ "received": content.len() });
                if about["byteSize"] == content.len() {
                    transfer["upload"] = json!({ "id": format!("upload_{at}") });
                }
                ok(200, json!({ "transfer": transfer }))
            }
            (HttpMethod::Get, url) if url.contains("/uploads/") => {
                let gives = fake.gives.lock().unwrap();
                let from: usize = url.split_once("offset=").unwrap().1.parse().unwrap();
                let to = (from + pirc_protocol::FILE_PIECE_BYTES).min(gives.len());
                ok(
                    200,
                    json!({ "name": "x", "size": gives.len(), "version": "v",
                        "offset": from, "dataBase64": STANDARD.encode(&gives[from..to]) }),
                )
            }
            (HttpMethod::Delete, "/api/sessions/remote-pot") => NodeHttpResponse {
                status: 204,
                body: None,
            },
            (HttpMethod::Post, "/api/sessions/remote-pot/deliver") => {
                if *fake.refuse_delivery.lock().unwrap() {
                    return ok(503, json!({ "error": { "message": "busy" } }));
                }
                *fake.delivered.lock().unwrap() = request.payload.clone();
                ok(202, json!({ "delivered": true }))
            }
            (HttpMethod::Get, url) if url.starts_with("/api/sessions/remote-pot/deliveries/") => {
                ok(200, json!({ "held": *fake.holds.lock().unwrap() }))
            }
            (HttpMethod::Get, url)
                if url.split('?').next() == Some("/api/sessions/remote-pot/snapshot") =>
            {
                if *fake.large.lock().unwrap()
                    && !url.ends_with(pirc_protocol::SNAPSHOT_CHUNK_QUERY)
                {
                    return ok(413, json!({ "error": { "message": "too large" } }));
                }
                let mut history = Vec::new();
                if let Some(message) = fake.delivered.lock().unwrap().clone() {
                    history.push(json!({ "role": "custom", "customType": "pot-wake",
                        "content": message["content"], "details": message["details"] }));
                }
                let stage = *fake.stage.lock().unwrap();
                let running = stage == Stage::Running;
                if !running {
                    let text = if stage == Stage::Answered {
                        "Done: all green."
                    } else {
                        ""
                    };
                    history.push(json!({ "role": "assistant",
                        "content": [{ "type": "text", "text": text }] }));
                }
                ok(
                    200,
                    json!({ "history": history, "interactions": [],
                    "run": { "status": if running { "running" } else { "succeeded" }, "createdAt": 1 } }),
                )
            }
            (HttpMethod::Post, url) if url.ends_with("/halt") => ok(200, json!({ "halted": true })),
            (HttpMethod::Post, url) if url.ends_with("/commands") => ok(202, json!({})),
            _ => panic!(
                "unexpected Node request {:?} {}",
                request.method, request.url
            ),
        }
    }

    fn setup() -> (crate::app::AppState, tempfile::TempDir, Arc<Fake>, String) {
        let (app, dir) = crate::test_support::app_with_node_tokens(
            json!({ "providers": {} }),
            r#"{"chat":"0123456789abcdef0123456789abcdef"}"#,
        );
        {
            let db = app.db.lock();
            db.sync_remote_workspaces(
                "chat",
                &[("pots".into(), "Pots".into(), ModeId::new("pot").unwrap())],
            )
            .unwrap();
            db.claim_assistant_node("chat").unwrap();
        }
        let fake = Arc::new(Fake {
            requests: Mutex::new(Vec::new()),
            stage: Mutex::new(Stage::Running),
            refuse_delivery: Mutex::new(false),
            delivered: Mutex::new(None),
            holds: Mutex::new(true),
            large: Mutex::new(false),
            takes_no_files: Mutex::new(false),
            files: Mutex::default(),
            gives: Mutex::default(),
        });
        let handler = fake.clone();
        app.nodes.set_test_node(chat_node(), move |request| {
            handler.requests.lock().unwrap().push(request.clone());
            Ok(respond(&handler, &request))
        });
        let mut input = super::input("Tester");
        input.permissions.work_locations.clear();
        input.models.work_models.clear();
        input.permissions.reach = super::Reach::Observe;
        let pot = super::create(&mut app.db.lock(), "alice", input).unwrap();
        (app, dir, fake, pot.id)
    }

    fn wake(app: &crate::app::AppState, pot: &str, text: &str) -> String {
        runtime::enqueue(
            &app.db.lock(),
            "alice",
            pot,
            NewWake {
                source: Source::User,
                thread_id: Some("thread-1"),
                causal_root: None,
                depth: 0,
                from_pot: None,
                caused_by: None,
                purpose: json!({}),
                content: text,
                details: json!({ "from": "user" }),
                trust: crate::pots::trust::Trust::Clean,
            },
        )
        .unwrap()
    }

    /// The pot's direct conversation with a message that has `files`.
    async fn message_with_files(app: &crate::app::AppState, pot: &str, files: &[(&str, &[u8])]) {
        let thread = threads::direct(&app.db.lock(), "alice", pot).unwrap().id;
        let mut ids = Vec::new();
        for (at, (name, content)) in files.iter().enumerate() {
            let id = format!("chat-file-{at}");
            crate::chat_files::tests::sent(app, &thread, &id, name, content).await;
            ids.push(id);
        }
        let body = json!({ "body": "Look", "fileIds": ids });
        let (status, answer) = crate::chat_files::tests::posted(app, &thread, body).await;
        assert_eq!(status, 201, "{answer}");
    }

    async fn delivered(app: &crate::app::AppState, fake: &Fake, pot: &str) -> Value {
        for _ in 0..50 {
            runtime::check(app, "alice", pot).await.unwrap();
            if let Some(message) = fake.delivered.lock().unwrap().clone() {
                return message;
            }
            tokio::time::sleep(std::time::Duration::from_millis(20)).await;
        }
        panic!("nothing was delivered");
    }

    #[tokio::test]
    async fn the_files_of_a_message_reach_the_pot_before_it() {
        let (app, _dir, fake, pot) = setup();
        let report = vec![7; pirc_protocol::FILE_PIECE_BYTES + 3];
        message_with_files(&app, &pot, &[("r.pdf", &report), ("p.png", b"png")]).await;
        let message = delivered(&app, &fake, &pot).await;
        assert_eq!(message["uploadIds"], json!(["upload_1", "upload_2"]));
        let content = message["content"].as_str().unwrap();
        assert!(
            content.contains("Look")
                && content.contains("- r.pdf (application/pdf, 1048579 bytes)"),
            "{content}"
        );
        let files = fake.files.lock().unwrap();
        assert_eq!(files[0].1, report);
        assert_eq!(files[1].0["transferId"], "chat-file-1");
    }

    #[tokio::test]
    async fn a_host_that_takes_no_files_still_gets_the_message() {
        let (app, _dir, fake, pot) = setup();
        *fake.takes_no_files.lock().unwrap() = true;
        message_with_files(&app, &pot, &[("r.pdf", b"report")]).await;
        let message = delivered(&app, &fake, &pot).await;
        assert!(message.get("uploadIds").is_none(), "{message}");
        let content = message["content"].as_str().unwrap();
        assert!(
            content.contains("The files could not be brought to you"),
            "{content}"
        );
    }

    /// What the pot's own session calls the Gateway with.
    fn context(app: &crate::app::AppState, pot: &str) -> crate::agent_ops::OpContext {
        let conn = app.db.lock();
        let session = super::read(&conn, "alice", pot).unwrap().session_id;
        let mut mode = pirc_protocol::mode::default_work();
        mode.pot = true;
        crate::agent_ops::OpContext {
            session: conn.get_session(&session.unwrap()).unwrap(),
            workspace: conn.get_workspace("chat:pots").unwrap(),
            mode,
            user: "alice".to_owned(),
        }
    }

    async fn say(
        app: &crate::app::AppState,
        pot: &str,
        args: Value,
    ) -> crate::error::ApiResult<Value> {
        let op = ops::parse_op("pot.message.send", &args).unwrap().unwrap();
        ops::run_op(app, &context(app, pot), op).await
    }

    /// The bodies of the pot's messages in its direct conversation.
    fn said(app: &crate::app::AppState, thread: &str) -> Vec<String> {
        threads::messages(&app.db.lock(), "alice", thread, None)
            .unwrap()
            .into_iter()
            .filter(|message| message.author_kind == "pot")
            .map(|message| message.body)
            .collect()
    }

    #[tokio::test]
    async fn the_messages_of_a_round_arrive_as_written_and_notify_once() {
        let (app, _dir, fake, pot) = setup();
        message_with_files(&app, &pot, &[]).await;
        delivered(&app, &fake, &pot).await;
        let thread = threads::direct(&app.db.lock(), "alice", &pot).unwrap().id;
        crate::push::NOTIFIED.with_borrow_mut(Vec::clear);
        // Without a target: where the pot was woken from, while it still runs.
        for body in ["The build is fixed.", "Two tests were flaky."] {
            let sent = say(&app, &pot, json!({ "body": body })).await.unwrap();
            assert_eq!(sent["message"]["threadId"], thread.as_str(), "{sent}");
        }
        assert_eq!(
            said(&app, &thread),
            ["The build is fixed.", "Two tests were flaky."]
        );
        assert!(crate::push::NOTIFIED.with_borrow(Vec::is_empty));
        *fake.stage.lock().unwrap() = Stage::Answered;
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert_eq!(
            said(&app, &thread),
            [
                "The build is fixed.",
                "Two tests were flaky.",
                "Done: all green."
            ]
        );
        assert_eq!(
            crate::push::NOTIFIED.with_borrow(Vec::clone),
            [format!("thread:{thread}")]
        );
    }

    /// A round that said everything on the way notifies with its last message;
    /// one that said nothing to the user does not.
    #[tokio::test]
    async fn a_round_without_a_final_answer_notifies_once_for_what_it_said() {
        let (app, _dir, fake, pot) = setup();
        message_with_files(&app, &pot, &[]).await;
        delivered(&app, &fake, &pot).await;
        let thread = threads::direct(&app.db.lock(), "alice", &pot).unwrap().id;
        crate::push::NOTIFIED.with_borrow_mut(Vec::clear);
        for body in ["The build is fixed.", "Two tests were flaky."] {
            say(&app, &pot, json!({ "body": body })).await.unwrap();
        }
        *fake.stage.lock().unwrap() = Stage::Ended;
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert_eq!(
            crate::push::NOTIFIED.with_borrow(Vec::clone),
            [format!("thread:{thread}")]
        );
        *fake.delivered.lock().unwrap() = None;
        *fake.stage.lock().unwrap() = Stage::Running;
        message_with_files(&app, &pot, &[]).await;
        delivered(&app, &fake, &pot).await;
        *fake.stage.lock().unwrap() = Stage::Ended;
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert_eq!(crate::push::NOTIFIED.with_borrow(Vec::len), 1);
    }

    #[tokio::test]
    async fn a_message_without_a_target_needs_a_conversation() {
        let (app, _dir, fake, pot) = setup();
        wake(&app, &pot, "Look around");
        delivered(&app, &fake, &pot).await;
        app.db
            .lock()
            .execute("UPDATE pot_wakes SET thread_id=NULL", [])
            .unwrap();
        let refused = say(&app, &pot, json!({ "body": "Hello" })).await;
        assert_eq!(refused.unwrap_err().code, "no_thread");
        // Two targets are none.
        let both = json!({ "body": "Hello", "toPot": "p", "threadId": "t" });
        assert!(ops::parse_op("pot.message.send", &both).unwrap().is_err());
    }

    #[tokio::test]
    async fn a_pot_hands_a_file_over_with_its_message() {
        let (app, _dir, fake, pot) = setup();
        message_with_files(&app, &pot, &[]).await;
        delivered(&app, &fake, &pot).await;
        let thread = threads::direct(&app.db.lock(), "alice", &pot).unwrap().id;
        let report = vec![9; pirc_protocol::FILE_PIECE_BYTES * 2 + 5];
        *fake.gives.lock().unwrap() = report.clone();
        let context = context(&app, &pot);
        let args = |upload: &str, sha256: &str| {
            json!({ "file": { "uploadId": upload, "name": "out.pdf", "sha256": sha256,
                "mimeType": "application/pdf", "byteSize": report.len() } })
        };
        let run = async |args: Value| {
            let op = ops::parse_op("pot.file.send", &args).unwrap().unwrap();
            ops::run_op(&app, &context, op).await
        };
        let sha256 = crate::util::sha256_hex(&report);
        let sent = run(args("upload_aaaa", &sha256)).await.unwrap();
        // Without a target: where the pot was woken from.
        assert_eq!(sent["message"]["threadId"], thread.as_str());
        assert_eq!(sent["message"]["files"][0]["name"], "out.pdf");
        assert_eq!(sent["message"]["onlyFiles"], true);
        let id = sent["message"]["files"][0]["id"].as_str().unwrap();
        // What the pot does to its file afterwards changes nothing.
        *fake.gives.lock().unwrap() = Vec::new();
        let path = format!("/api/threads/{thread}/files/{id}/content");
        let (status, _, body) =
            crate::test_support::raw(&app, "GET", &path, "alice", &[], Vec::new()).await;
        assert_eq!((status, body.unwrap().to_vec()), (200, report.clone()));

        // Content other than announced is not kept, and no message shows it.
        *fake.gives.lock().unwrap() = vec![1; report.len()];
        let before = threads::messages(&app.db.lock(), "alice", &thread, None)
            .unwrap()
            .len();
        assert!(run(args("upload_bbbb", &sha256)).await.is_err());
        // Nor is a file for a conversation the pot is not in.
        *fake.gives.lock().unwrap() = report.clone();
        let other = {
            let mut conn = app.db.lock();
            let mut input = super::input("Other");
            input.permissions.work_locations.clear();
            input.models.work_models.clear();
            input.permissions.reach = super::Reach::Observe;
            let other = super::create(&mut conn, "alice", input).unwrap();
            threads::direct(&conn, "alice", &other.id).unwrap().id
        };
        let mut elsewhere = args("upload_cccc", &sha256);
        elsewhere["threadId"] = json!(other);
        assert_eq!(run(elsewhere).await.unwrap_err().code, "not_a_member");
        let conn = app.db.lock();
        let after = threads::messages(&conn, "alice", &thread, None)
            .unwrap()
            .len();
        assert_eq!(before, after);
        let kept: i64 = conn
            .query_row("SELECT count(*) FROM chat_files", [], |r| r.get(0))
            .unwrap();
        assert_eq!(kept, 1);
    }

    /// While an update drains, a wake stays queued, nothing reaches the
    /// node and no attempt is counted; once the fence is lifted it goes.
    #[tokio::test]
    async fn the_update_drain_fence_keeps_wakes_queued() {
        let (app, _dir, fake, pot) = setup();
        app.db
            .lock()
            .execute(
                "INSERT INTO update_drain_fence(singleton,plan_id,since) VALUES(1,'upd_x',0)",
                [],
            )
            .unwrap();
        let first = wake(&app, &pot, "How did the nightly go?");
        runtime::check(&app, "alice", &pot).await.unwrap();
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert_eq!(
            runtime::wake(&app.db.lock(), &first).unwrap().state,
            "queued"
        );
        assert!(fake.requests.lock().unwrap().is_empty());
        app.db
            .lock()
            .execute("DELETE FROM update_drain_fence", [])
            .unwrap();
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert_eq!(
            runtime::wake(&app.db.lock(), &first).unwrap().state,
            "delivered"
        );
    }

    #[tokio::test]
    async fn a_wake_is_delivered_once_and_its_answer_becomes_the_reply() {
        let (app, _dir, fake, pot) = setup();
        let first = wake(&app, &pot, "How did the nightly go?");
        let second = wake(&app, &pot, "And the flaky one?");
        runtime::check(&app, "alice", &pot).await.unwrap();
        // The pot's session was allocated in the pots workspace and remembered.
        let pot_row = super::read(&app.db.lock(), "alice", &pot).unwrap();
        let session = pot_row
            .session_id
            .clone()
            .unwrap_or_else(|| panic!("{:?}", runtime::wake(&app.db.lock(), &first)));
        assert_eq!(
            app.db.lock().get_session(&session).unwrap().workspace_id,
            "chat:pots"
        );
        let delivered = fake.delivered.lock().unwrap().clone().unwrap();
        assert_eq!(delivered["customType"], "pot-wake");
        assert_eq!(delivered["content"], "How did the nightly go?");
        assert_eq!(delivered["details"]["wakeId"], first.as_str());
        assert_eq!(delivered["details"]["source"], "user");
        assert_eq!(delivered["details"]["origin"], "user");
        assert_eq!(
            runtime::wake(&app.db.lock(), &first).unwrap().state,
            "delivered"
        );
        // One at a time: the second waits while the first runs.
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert_eq!(
            runtime::wake(&app.db.lock(), &second).unwrap().state,
            "queued"
        );

        *fake.stage.lock().unwrap() = Stage::Answered;
        runtime::check(&app, "alice", &pot).await.unwrap();
        let done = runtime::wake(&app.db.lock(), &first).unwrap();
        assert_eq!(
            (done.state.as_str(), done.reply.as_deref()),
            ("settled", Some("Done: all green."))
        );
        // The next wake goes out right after, into the same session.
        assert_eq!(
            runtime::wake(&app.db.lock(), &second).unwrap().state,
            "delivered"
        );
        let creations: Vec<Option<Value>> = fake
            .requests
            .lock()
            .unwrap()
            .iter()
            .filter(|r| r.url.starts_with("/api/session-creations/internal"))
            .map(|r| r.payload.clone())
            .collect();
        // The pot's own session is marked as the pot's when it is created.
        assert_eq!(
            creations,
            [Some(json!({ "workspaceId": "pots", "potId": pot }))]
        );
        assert_eq!(
            super::read(&app.db.lock(), "alice", &pot)
                .unwrap()
                .session_id,
            Some(session)
        );
    }

    #[tokio::test]
    async fn a_round_of_a_session_too_large_for_one_frame_is_still_read() {
        let (app, _dir, fake, pot) = setup();
        let first = wake(&app, &pot, "How did the nightly go?");
        runtime::check(&app, "alice", &pot).await.unwrap();
        *fake.large.lock().unwrap() = true;
        *fake.stage.lock().unwrap() = Stage::Answered;
        runtime::check(&app, "alice", &pot).await.unwrap();
        let done = runtime::wake(&app.db.lock(), &first).unwrap();
        assert_eq!(
            (done.state.as_str(), done.reply.as_deref()),
            ("settled", Some("Done: all green."))
        );
    }

    /// A wake refused before the model saw it goes out again under the same
    /// id. Until the Node has written the new copy, the earlier round in the
    /// session must not settle it.
    #[tokio::test]
    async fn an_earlier_copy_of_a_wake_does_not_settle_its_new_delivery() {
        let (app, _dir, fake, pot) = setup();
        let first = wake(&app, &pot, "How did the nightly go?");
        runtime::check(&app, "alice", &pot).await.unwrap();
        let earlier = fake.delivered.lock().unwrap().clone().unwrap();
        app.db
            .lock()
            .execute(
                "UPDATE pot_wakes SET state='queued',delivered_at=NULL WHERE id=?1",
                [&first],
            )
            .unwrap();
        runtime::check(&app, "alice", &pot).await.unwrap();
        let later = fake.delivered.lock().unwrap().replace(earlier).unwrap();
        *fake.stage.lock().unwrap() = Stage::Answered;
        runtime::check(&app, "alice", &pot).await.unwrap();
        let waiting = runtime::wake(&app.db.lock(), &first).unwrap();
        assert_eq!(waiting.state, "delivered", "{waiting:?}");
        *fake.delivered.lock().unwrap() = Some(later);
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert_eq!(
            runtime::wake(&app.db.lock(), &first).unwrap().state,
            "settled"
        );
    }

    #[tokio::test]
    async fn the_gateway_assigns_wake_origins_from_routing_metadata() {
        let (app, _dir, _fake, pot) = setup();
        let conn = app.db.lock();
        for (source, from, origin) in [
            (Source::User, None, "user"),
            (Source::Group, None, "user"),
            (Source::Group, Some("other-pot"), "pot"),
            (Source::Dm, Some("other-pot"), "pot"),
            (Source::Handover, None, "pot"),
            (Source::UserHandover, None, "user"),
            (Source::Takeover, None, "system"),
            (Source::Event, None, "event"),
            (Source::Approval, None, "system"),
            (Source::Budget, None, "system"),
            (Source::Reminder, None, "self"),
            (Source::Review, None, "self"),
        ] {
            let id = runtime::enqueue(
                &conn,
                "alice",
                &pot,
                NewWake {
                    source,
                    thread_id: None,
                    causal_root: None,
                    depth: 0,
                    from_pot: from,
                    caused_by: None,
                    purpose: json!({}),
                    content: "Hello",
                    details: json!({ "origin": "unset", "keep": "metadata" }),
                    trust: crate::pots::trust::Trust::Clean,
                },
            )
            .unwrap();
            let now: String = conn
                .query_row(
                    "SELECT details_json FROM pot_wakes WHERE id=?1",
                    [id],
                    |r| r.get(0),
                )
                .unwrap();
            assert_eq!(
                serde_json::from_str::<serde_json::Value>(&now).unwrap(),
                json!({ "origin": origin, "keep": "metadata", "trust": "clean", "inputTrust": "clean" }),
                "{source:?}"
            );
        }
    }

    #[tokio::test]
    async fn a_pots_own_session_is_not_in_the_session_list() {
        let (app, _dir, _fake, pot) = setup();
        wake(&app, &pot, "Hello");
        runtime::check(&app, "alice", &pot).await.unwrap();
        let session = super::read(&app.db.lock(), "alice", &pot)
            .unwrap()
            .session_id
            .unwrap();
        let (status, listed) =
            crate::test_support::call(&app, "GET", "/api/sessions", Some("alice"), None, None)
                .await;
        assert_eq!(status, 200, "{listed}");
        assert!(
            !listed["sessions"]
                .as_array()
                .unwrap()
                .iter()
                .any(|s| s["id"] == session.as_str()),
            "{listed}"
        );
        // Nor its workspace, and nobody starts a conversation there.
        let (_, workspaces) =
            crate::test_support::call(&app, "GET", "/api/workspaces", Some("alice"), None, None)
                .await;
        assert!(
            !workspaces["workspaces"]
                .as_array()
                .unwrap()
                .iter()
                .any(|w| w["id"] == "chat:pots"),
            "{workspaces}"
        );
        let prepared = json!({ "operationId": "op-pots-1", "submission": { "workspaceId": "chat:pots",
            "message": "hi", "attachments": [] } });
        let (status, refused) = crate::test_support::call(
            &app,
            "POST",
            "/api/conversation-submissions/prepare",
            Some("alice"),
            None,
            Some(prepared),
        )
        .await;
        assert_eq!(status, 400, "{refused}");
        assert!(refused.to_string().contains("pots workspace"), "{refused}");
    }

    #[tokio::test]
    async fn a_paused_pot_gets_nothing_and_refused_sends_are_retried_then_failed() {
        let (app, _dir, fake, pot) = setup();
        let id = wake(&app, &pot, "Hello");
        super::set_state(
            &mut app.db.lock(),
            "alice",
            &pot,
            1,
            super::PotState::Paused,
        )
        .unwrap();
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert_eq!(runtime::wake(&app.db.lock(), &id).unwrap().state, "queued");
        assert!(fake.requests.lock().unwrap().is_empty());

        super::set_state(
            &mut app.db.lock(),
            "alice",
            &pot,
            2,
            super::PotState::Active,
        )
        .unwrap();
        *fake.refuse_delivery.lock().unwrap() = true;
        for attempt in 1..=3 {
            runtime::check(&app, "alice", &pot).await.unwrap();
            let state = runtime::wake(&app.db.lock(), &id).unwrap();
            assert_eq!(state.attempts, attempt);
            assert_eq!(state.state, if attempt < 3 { "queued" } else { "failed" });
        }
        assert!(fake.delivered.lock().unwrap().is_none());
    }

    #[tokio::test]
    async fn without_a_chat_node_the_wake_waits_without_using_an_attempt() {
        let (app, _dir, _fake, pot) = setup();
        app.db.lock().release_assistant_node("chat").unwrap();
        let id = wake(&app, &pot, "Hello");
        runtime::check(&app, "alice", &pot).await.unwrap();
        let state = runtime::wake(&app.db.lock(), &id).unwrap();
        assert_eq!((state.state.as_str(), state.attempts), ("queued", 0));
        assert!(state.error.unwrap().contains("no chat node"));
    }

    #[tokio::test]
    async fn an_unconfirmed_delivery_is_never_sent_again() {
        let (app, _dir, fake, pot) = setup();
        let id = wake(&app, &pot, "Hello");
        // As after a crash between claim and send: in flight, never seen.
        runtime::check(&app, "alice", &pot).await.unwrap();
        *fake.delivered.lock().unwrap() = None;
        app.db
            .lock()
            .execute(
                "UPDATE pot_wakes SET delivered_at=?2 WHERE id=?1",
                rusqlite::params![id, now_ms() - 11 * 60_000],
            )
            .unwrap();
        let sends_before = fake
            .requests
            .lock()
            .unwrap()
            .iter()
            .filter(|r| r.url.ends_with("/deliver"))
            .count();
        runtime::check(&app, "alice", &pot).await.unwrap();
        let state = runtime::wake(&app.db.lock(), &id).unwrap();
        assert_eq!(state.state, "failed");
        assert_eq!(
            state.error.as_deref(),
            Some("Delivery could not be confirmed")
        );
        let sends_after = fake
            .requests
            .lock()
            .unwrap()
            .iter()
            .filter(|r| r.url.ends_with("/deliver"))
            .count();
        assert_eq!(sends_after, sends_before);
    }

    /// A wake the Gateway was sending when it stopped is checked with the
    /// Node: one the Node never got is sent again, or ends at once if the
    /// user asked to stop it.
    #[tokio::test]
    async fn a_wake_the_node_never_got_is_sent_again_or_ends_as_stopped() {
        for stop in [false, true] {
            let (app, _dir, fake, pot) = setup();
            let first = wake(&app, &pot, "Hello");
            runtime::check(&app, "alice", &pot).await.unwrap();
            *fake.delivered.lock().unwrap() = None;
            *fake.holds.lock().unwrap() = false;
            // As the Gateway's stop left it: claimed, outcome unrecorded.
            app.db
                .lock()
                .execute(
                    "UPDATE pot_wakes SET state='delivering',delivered_at=NULL,
                       stop_state=?2 WHERE id=?1",
                    rusqlite::params![first, stop.then_some("stopping")],
                )
                .unwrap();
            runtime::check(&app, "alice", &pot).await.unwrap();
            let after = runtime::wake(&app.db.lock(), &first).unwrap();
            if stop {
                assert_eq!(after.state, "settled");
                assert!(fake.delivered.lock().unwrap().is_none());
            } else {
                assert_eq!(after.state, "delivered");
                let sent = fake.delivered.lock().unwrap().clone().unwrap();
                assert_eq!(sent["details"]["wakeId"], first.as_str());
                assert!(sent["details"].get("sessionKey").is_none());
            }
        }
    }

    /// An absent chat node is not a delivery attempt: what the user and the
    /// pot wrote waits, in order, and a message can be taken back meanwhile.
    #[tokio::test]
    async fn messages_and_reminders_wait_while_the_chat_node_is_away() {
        let (app, _dir, fake, pot) = setup();
        app.db.lock().release_assistant_node("chat").unwrap();
        app.db.lock().claim_assistant_node("chat").unwrap();
        app.nodes.drop_test_node("chat");
        let thread = crate::pots::threads::direct(&app.db.lock(), "alice", &pot)
            .unwrap()
            .id;
        let say = |text: &str| {
            crate::pots::threads::post_user(
                &app.db.lock(),
                "alice",
                &thread,
                text,
                Vec::new(),
                false,
                "UTC",
            )
            .unwrap()
            .message
            .id
        };
        say("one");
        let second = say("two");
        say("three");
        say("four");
        super::super::autonomy::create_reminder(
            &app.db.lock(),
            "alice",
            &pot,
            now_ms() + 60_000,
            "Look at the deployment",
        )
        .unwrap();
        app.db
            .lock()
            .execute("UPDATE pot_reminders SET due_at=?1", [now_ms() - 1])
            .unwrap();
        assert_eq!(
            super::super::autonomy::sweep(&app.db.lock()).unwrap().len(),
            1
        );
        // Ten minutes of the sweep looking every 30 seconds.
        for _ in 0..20 {
            runtime::check(&app, "alice", &pot).await.unwrap();
        }
        app.db
            .lock()
            .execute("UPDATE pot_wakes SET created_at=created_at-600000", [])
            .unwrap();
        let (status, listed) = crate::test_support::call(
            &app,
            "GET",
            &format!("/api/threads/{thread}/replies"),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(status, 200, "{listed}");
        let waits: Vec<&str> = listed["replies"]
            .as_array()
            .unwrap()
            .iter()
            .filter_map(|reply| reply["waiting"].as_str())
            .collect();
        assert_eq!(waits, ["host_away"; 4]);
        let (status, taken) = crate::test_support::call(
            &app,
            "POST",
            &format!("/api/threads/{thread}/messages/{second}/take-back"),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!((status, taken["removed"].as_bool()), (200, Some(true)));
        assert!(crate::pots::threads::message(&app.db.lock(), &second).is_err());

        app.nodes.set_test_node(chat_node(), {
            let handler = fake.clone();
            move |request| {
                handler.requests.lock().unwrap().push(request.clone());
                Ok(respond(&handler, &request))
            }
        });
        let mut got = Vec::new();
        // Each answer is there when the pot is next looked at, and the next
        // one goes out with it.
        *fake.stage.lock().unwrap() = Stage::Answered;
        for _ in 0..4 {
            runtime::check(&app, "alice", &pot).await.unwrap();
            let sent = fake.delivered.lock().unwrap().clone().unwrap();
            got.push(sent["content"].as_str().unwrap().to_owned());
        }
        runtime::check(&app, "alice", &pot).await.unwrap();
        for (content, said) in got.iter().zip(["one", "three", "four", "deployment"]) {
            assert!(content.contains(said), "{got:?}");
        }
        let unsettled: i64 = app
            .db
            .lock()
            .query_row(
                "SELECT count(*) FROM pot_wakes WHERE state!='settled'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(unsettled, 0);
    }

    #[tokio::test]
    async fn a_reminder_more_than_a_day_late_is_recorded_as_missed() {
        let (app, _dir, fake, pot) = setup();
        super::super::autonomy::create_reminder(
            &app.db.lock(),
            "alice",
            &pot,
            now_ms() + 60_000,
            "Water the plants",
        )
        .unwrap();
        app.db
            .lock()
            .execute(
                "UPDATE pot_reminders SET due_at=?1",
                [now_ms() - 25 * 3_600_000],
            )
            .unwrap();
        super::super::autonomy::sweep(&app.db.lock()).unwrap();
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert!(fake.delivered.lock().unwrap().is_none());
        let missed: String = app
            .db
            .lock()
            .query_row(
                "SELECT summary FROM pot_activity WHERE summary LIKE 'Missed%'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert!(missed.contains("Water the plants"), "{missed}");
    }

    /// The end of a round and the answer it posts are saved together: when
    /// the second write fails, the next look (after a restart) does both.
    #[tokio::test]
    async fn an_answer_is_not_lost_when_posting_it_fails() {
        let (app, _dir, fake, pot) = setup();
        let thread = crate::pots::threads::direct(&app.db.lock(), "alice", &pot)
            .unwrap()
            .id;
        let fail = "CREATE TEMP TRIGGER stopped BEFORE INSERT ON messages
                    BEGIN SELECT RAISE(ABORT, 'stopped'); END";
        let say = || {
            crate::pots::threads::post_user(
                &app.db.lock(),
                "alice",
                &thread,
                "Ship it",
                Vec::new(),
                false,
                "UTC",
            )
        };
        let count = |sql: &str| -> i64 { app.db.lock().query_row(sql, [], |r| r.get(0)).unwrap() };

        // The user's message is not saved without the wake it causes.
        app.db
            .lock()
            .execute_batch(
                "CREATE TEMP TRIGGER stopped BEFORE INSERT ON pot_wakes
                 BEGIN SELECT RAISE(ABORT, 'stopped'); END",
            )
            .unwrap();
        assert!(say().is_err());
        assert_eq!(count("SELECT count(*) FROM messages"), 0);
        app.db.lock().execute_batch("DROP TRIGGER stopped").unwrap();

        say().unwrap();
        runtime::check(&app, "alice", &pot).await.unwrap();
        *fake.stage.lock().unwrap() = Stage::Answered;
        app.db.lock().execute_batch(fail).unwrap();
        assert!(runtime::check(&app, "alice", &pot).await.is_err());
        app.db.lock().execute_batch("DROP TRIGGER stopped").unwrap();

        runtime::check(&app, "alice", &pot).await.unwrap();
        assert_eq!(
            count("SELECT count(*) FROM messages WHERE author_kind='pot'"),
            1
        );
        assert_eq!(
            count("SELECT count(*) FROM pot_wakes WHERE state='settled'"),
            1
        );
    }

    /// The chat node, running `act` when it gets a request whose URL
    /// contains `part`, and answering it with `answer` when one is given.
    fn on_request(
        app: &crate::app::AppState,
        fake: &Arc<Fake>,
        part: &'static str,
        answer: Option<u16>,
        act: impl Fn(&crate::db::Db) + Send + Sync + 'static,
    ) {
        let (fake, db) = (fake.clone(), app.db.clone());
        app.nodes.set_test_node(chat_node(), move |request| {
            fake.requests.lock().unwrap().push(request.clone());
            if request.method == HttpMethod::Post && request.url.contains(part) {
                act(&db);
                if let Some(status) = answer {
                    return Ok(NodeHttpResponse {
                        status,
                        body: Some(json!({ "error": { "message": "busy" } })),
                    });
                }
            }
            Ok(respond(&fake, &request))
        });
    }

    fn say_to_thread(app: &crate::app::AppState, thread: &str, all: bool) -> String {
        crate::pots::threads::post_user(
            &app.db.lock(),
            "alice",
            thread,
            "Ship it",
            Vec::new(),
            all,
            "UTC",
        )
        .unwrap()
        .message
        .id
    }

    fn delete(db: &crate::db::Db, pot: &str) {
        let revision = crate::pots::store::read(&db.lock(), "alice", pot)
            .unwrap()
            .revision;
        // A group the pot hosts gets a new host first.
        let targets = db
            .lock()
            .prepare(
                "SELECT t.id, m.pot_id FROM threads t JOIN thread_members m ON m.thread_id=t.id
                 WHERE t.host_pot_id=?1 AND m.pot_id<>?1",
            )
            .unwrap()
            .query_map([pot], |r| {
                Ok(json!({ "kind": "group_host", "ref": r.get::<_, String>(0)?,
                    "to": { "kind": "pot", "potId": r.get::<_, String>(1)? } }))
            })
            .unwrap()
            .collect::<Result<Vec<_>, _>>()
            .unwrap();
        super::super::retire::retire_for_good(
            &mut db.lock(),
            "alice",
            pot,
            super::super::retire::Retire {
                mode: super::super::retire::Mode::Delete,
                revision,
                targets: serde_json::from_value(json!(targets)).unwrap(),
            },
        )
        .unwrap();
    }

    /// A refused delivery of a message the user stopped, or whose pot was
    /// archived meanwhile, is never sent again.
    #[tokio::test]
    async fn a_stopped_or_withdrawn_wake_is_not_sent_again_after_a_refusal() {
        for (withdraw, ends, error) in [
            (
                "UPDATE pot_wakes SET stop_state='stopping' WHERE state='delivering'",
                "settled",
                None,
            ),
            (
                "UPDATE pots SET state='archived'",
                "failed",
                Some("The pot was archived"),
            ),
        ] {
            let (app, _dir, fake, pot) = setup();
            let thread = crate::pots::threads::direct(&app.db.lock(), "alice", &pot)
                .unwrap()
                .id;
            say_to_thread(&app, &thread, false);
            on_request(&app, &fake, "/deliver", Some(503), move |db| {
                db.lock().execute_batch(withdraw).unwrap();
            });
            runtime::check(&app, "alice", &pot).await.unwrap();
            app.db
                .lock()
                .execute_batch("UPDATE pots SET state='active'")
                .unwrap();
            runtime::check(&app, "alice", &pot).await.unwrap();
            let found: (String, Option<String>) = app
                .db
                .lock()
                .query_row("SELECT state,error FROM pot_wakes", [], |r| {
                    Ok((r.get(0)?, r.get(1)?))
                })
                .unwrap();
            assert_eq!((found.0.as_str(), found.1.as_deref()), (ends, error));
            let sends = fake
                .requests
                .lock()
                .unwrap()
                .iter()
                .filter(|request| request.url.ends_with("/deliver"))
                .count();
            assert_eq!(sends, 1);
        }
    }

    /// The host of a group goes while a member's message still waits: the
    /// member gets it.
    #[tokio::test]
    async fn a_waiting_member_answers_after_the_host_is_deleted() {
        let (app, _dir, fake, host) = setup();
        let mut input = super::input("Member");
        input.permissions.work_locations.clear();
        input.models.work_models.clear();
        input.permissions.reach = super::Reach::Observe;
        let member = super::create(&mut app.db.lock(), "alice", input)
            .unwrap()
            .id;
        let group = crate::pots::threads::create_group(
            &app.db.lock(),
            "alice",
            serde_json::from_value(json!({
                "name": "Team", "hostPotId": host, "memberPotIds": [member],
            }))
            .unwrap(),
        )
        .unwrap()
        .id;
        app.db
            .lock()
            .execute("UPDATE pots SET state='paused' WHERE id=?1", [&member])
            .unwrap();
        say_to_thread(&app, &group, true);
        delete(&app.db, &host);
        app.db
            .lock()
            .execute("UPDATE pots SET state='active' WHERE id=?1", [&member])
            .unwrap();
        runtime::check(&app, "alice", &member).await.unwrap();
        assert!(fake.delivered.lock().unwrap().is_some());
        *fake.stage.lock().unwrap() = Stage::Answered;
        runtime::check(&app, "alice", &member).await.unwrap();
        let answered: i64 = app
            .db
            .lock()
            .query_row(
                "SELECT count(*) FROM messages WHERE author_id=?1 AND thread_id=?2",
                rusqlite::params![member, group],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(answered, 1);
    }

    fn to_trash(db: &crate::db::Db, pot: &str) {
        let revision = crate::pots::store::read(&db.lock(), "alice", pot)
            .unwrap()
            .revision;
        super::super::retire::retire(
            &mut db.lock(),
            "alice",
            pot,
            super::super::retire::Retire {
                mode: super::super::retire::Mode::Delete,
                revision,
                targets: vec![],
            },
            None,
        )
        .unwrap();
    }

    fn pot_messages(app: &crate::app::AppState) -> i64 {
        app.db
            .lock()
            .query_row(
                "SELECT count(*) FROM messages WHERE author_kind='pot'",
                [],
                |r| r.get(0),
            )
            .unwrap()
    }

    /// A reply being written when its pot goes to the trash: its host is told
    /// to stop, and nothing of it is posted, also after the pot is back.
    #[tokio::test]
    async fn a_reply_ends_with_the_deletion_of_its_pot() {
        let (app, _dir, fake, pot) = setup();
        let thread = crate::pots::threads::direct(&app.db.lock(), "alice", &pot)
            .unwrap()
            .id;
        say_to_thread(&app, &thread, false);
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert!(fake.delivered.lock().unwrap().is_some());
        to_trash(&app.db, &pot);
        crate::trash::halt_waiting(&app).await;
        let halted = |request: &NodeHttpRequest| request.url == "/api/sessions/remote-pot/halt";
        assert!(fake.requests.lock().unwrap().iter().any(halted));
        *fake.stage.lock().unwrap() = Stage::Answered;
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert_eq!(pot_messages(&app), 0);
        let (code, _) = crate::test_support::call(
            &app,
            "POST",
            &format!("/api/trash/pot/{pot}/restore"),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(code, 200);
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert_eq!(pot_messages(&app), 0);
    }

    /// A message on its way to the host when the pot goes to the trash.
    #[tokio::test]
    async fn what_was_being_sent_to_a_deleted_pot_is_stopped_or_not_sent() {
        for (part, sends, halts) in [("/session-creations/", 0, 2), ("/deliver", 1, 2)] {
            let (app, _dir, fake, pot) = setup();
            let thread = crate::pots::threads::direct(&app.db.lock(), "alice", &pot)
                .unwrap()
                .id;
            say_to_thread(&app, &thread, false);
            let deleted = pot.clone();
            let once = std::sync::atomic::AtomicBool::new(false);
            on_request(&app, &fake, part, None, move |db| {
                if !once.swap(true, std::sync::atomic::Ordering::SeqCst) {
                    to_trash(db, &deleted);
                }
            });
            runtime::check(&app, "alice", &pot).await.unwrap();
            for _ in 0..3 {
                crate::trash::halt_waiting(&app).await;
            }
            let count = |end: &str| {
                fake.requests
                    .lock()
                    .unwrap()
                    .iter()
                    .filter(|request| request.url.ends_with(end))
                    .count()
            };
            assert_eq!(
                (count("/deliver"), count("/halt")),
                (sends, halts),
                "{part}"
            );
            let open: i64 = app
                .db
                .lock()
                .query_row(
                    "SELECT count(*) FROM pot_wakes
                     WHERE state IN ('queued','delivering','delivered')",
                    [],
                    |r| r.get(0),
                )
                .unwrap();
            assert_eq!(open, 0);
        }
    }

    /// A reply being written for a group that is deleted is stopped, and is
    /// not posted anywhere else.
    #[tokio::test]
    async fn a_reply_ends_with_the_deletion_of_its_group() {
        let (app, _dir, fake, host) = setup();
        let mut input = super::input("Member");
        input.permissions.work_locations.clear();
        input.models.work_models.clear();
        input.permissions.reach = super::Reach::Observe;
        let member = super::create(&mut app.db.lock(), "alice", input)
            .unwrap()
            .id;
        let group = crate::pots::threads::create_group(
            &app.db.lock(),
            "alice",
            serde_json::from_value(json!({
                "name": "Team", "hostPotId": host, "memberPotIds": [member],
            }))
            .unwrap(),
        )
        .unwrap()
        .id;
        say_to_thread(&app, &group, false);
        runtime::check(&app, "alice", &host).await.unwrap();
        let writing = crate::pots::threads::trash_group(
            &app.db.lock(),
            crate::trash::By {
                owner: "alice",
                device: None,
            },
            &group,
        )
        .unwrap();
        assert_eq!(writing, std::slice::from_ref(&host));
        runtime::check(&app, "alice", &host).await.unwrap();
        assert!(
            fake.requests
                .lock()
                .unwrap()
                .iter()
                .any(|r| r.url.ends_with("/commands"))
        );
        *fake.stage.lock().unwrap() = Stage::Answered;
        runtime::check(&app, "alice", &host).await.unwrap();
        assert_eq!(pot_messages(&app), 0);
    }

    fn waiting_removals(app: &crate::app::AppState) -> i64 {
        app.db
            .lock()
            .query_row("SELECT count(*) FROM pot_session_cleanups", [], |r| {
                r.get(0)
            })
            .unwrap()
    }

    /// A session of a removed pot whose chat node is away: the removal is
    /// recorded, and done once the node is back.
    #[tokio::test]
    async fn a_session_of_a_pot_deleted_while_its_node_is_away_is_removed_later() {
        let (app, _dir, fake, pot) = setup();
        let thread = crate::pots::threads::direct(&app.db.lock(), "alice", &pot)
            .unwrap()
            .id;
        say_to_thread(&app, &thread, false);
        runtime::check(&app, "alice", &pot).await.unwrap();
        let session = super::super::store::read(&app.db.lock(), "alice", &pot)
            .unwrap()
            .session_id
            .unwrap();
        app.nodes.drop_test_node("chat");
        delete(&app.db, &pot);
        super::super::api::delete_pot_session(&app, "alice", &session).await;
        let pending = || waiting_removals(&app) > 0;
        let removals = || {
            fake.requests
                .lock()
                .unwrap()
                .iter()
                .filter(|r| r.method == HttpMethod::Delete)
                .count()
        };
        assert!(pending());
        super::super::cleanup::retry(&app).await;
        assert!(pending());
        assert_eq!(removals(), 0);

        let handler = fake.clone();
        app.nodes.set_test_node(chat_node(), move |request| {
            handler.requests.lock().unwrap().push(request.clone());
            Ok(respond(&handler, &request))
        });
        super::super::cleanup::retry(&app).await;
        assert!(!pending());
        assert_eq!(removals(), 1);
        super::super::cleanup::retry(&app).await;
        assert_eq!(removals(), 1);
    }

    /// A Node taken out of the configuration can never confirm: the removal
    /// stops waiting, and the session is not recorded as removed.
    #[tokio::test]
    async fn a_removal_waiting_for_a_removed_node_is_given_up() {
        let (app, _dir, fake, pot) = setup();
        let thread = crate::pots::threads::direct(&app.db.lock(), "alice", &pot)
            .unwrap()
            .id;
        say_to_thread(&app, &thread, false);
        runtime::check(&app, "alice", &pot).await.unwrap();
        let session = super::super::store::read(&app.db.lock(), "alice", &pot)
            .unwrap()
            .session_id
            .unwrap();
        app.nodes.drop_test_node("chat");
        app.db
            .lock()
            .execute(
                "UPDATE sessions SET node_id='retired' WHERE id=?1",
                [&session],
            )
            .unwrap();
        delete(&app.db, &pot);
        super::super::cleanup::retry(&app).await;
        assert_eq!(waiting_removals(&app), 0);
        let conn = app.db.lock();
        let status: String = conn
            .query_row(
                "SELECT status FROM session_deletions WHERE session_id=?1",
                [&session],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(status, "deleting");
        assert!(
            !fake
                .requests
                .lock()
                .unwrap()
                .iter()
                .any(|r| r.method == HttpMethod::Delete)
        );
    }

    /// A pot deleted while its first session is made leaves no session.
    #[tokio::test]
    async fn a_session_made_for_a_pot_deleted_meanwhile_is_removed() {
        let (app, _dir, fake, pot) = setup();
        let thread = crate::pots::threads::direct(&app.db.lock(), "alice", &pot)
            .unwrap()
            .id;
        say_to_thread(&app, &thread, false);
        let deleted = pot.clone();
        on_request(&app, &fake, "/session-creations/", None, move |db| {
            delete(db, &deleted);
        });
        runtime::check(&app, "alice", &pot).await.unwrap();
        let requests = fake.requests.lock().unwrap();
        assert!(requests.iter().any(|request| {
            request.method == HttpMethod::Delete && request.url == "/api/sessions/remote-pot"
        }));
        assert!(!requests.iter().any(|r| r.url.ends_with("/deliver")));
        let left: i64 = app
            .db
            .lock()
            .query_row(
                "SELECT count(*) FROM sessions s WHERE NOT EXISTS(
                   SELECT 1 FROM session_deletions d WHERE d.session_id=s.id)",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(left, 0);
    }

    #[tokio::test]
    async fn wakes_carry_the_pots_model_and_thinking_only_when_they_change() {
        let (app, _dir, fake, pot) = setup();
        let first = wake(&app, &pot, "First");
        runtime::check(&app, "alice", &pot).await.unwrap();
        let delivered = fake.delivered.lock().unwrap().clone().unwrap();
        assert_eq!(delivered["model"]["provider"], "oauth:openai-codex");
        assert_eq!(delivered["model"]["id"], "claude-fable-5");
        assert_eq!(delivered["thinking"], "medium");

        // The same settings are not sent again.
        let second = wake(&app, &pot, "Second");
        *fake.stage.lock().unwrap() = Stage::Answered;
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert_eq!(
            runtime::wake(&app.db.lock(), &first).unwrap().state,
            "settled"
        );
        let delivered = fake.delivered.lock().unwrap().clone().unwrap();
        assert_eq!(delivered["details"]["wakeId"], second.as_str());
        assert_eq!(delivered.get("model"), None);
        assert_eq!(delivered.get("thinking"), None);

        // A new level is applied from the next wake.
        super::super::autonomy::set_thinking(
            &app.db.lock(),
            "alice",
            &pot,
            "high",
            "a harder task",
        )
        .unwrap();
        let third = wake(&app, &pot, "Third");
        runtime::check(&app, "alice", &pot).await.unwrap();
        let delivered = fake.delivered.lock().unwrap().clone().unwrap();
        assert_eq!(delivered["details"]["wakeId"], third.as_str());
        assert_eq!(delivered["thinking"], "high");

        // A reported fallback is temporary for that run: the next wake still
        // uses the configured primary even while active_fallback is stale.
        let main = super::super::store::ModelChoice {
            provider: "oauth:openai-codex".into(),
            model: "claude-fable-5".into(),
        };
        let fallback = super::super::store::ModelChoice {
            provider: "work-openai".into(),
            model: "gpt-5".into(),
        };
        super::super::autonomy::record_fallback(
            &app.db.lock(),
            "alice",
            &pot,
            &main,
            &fallback,
            "rate limited",
        )
        .unwrap();
        super::super::autonomy::set_thinking(
            &app.db.lock(),
            "alice",
            &pot,
            "low",
            "a simpler task",
        )
        .unwrap();
        let fourth = wake(&app, &pot, "Fourth");
        runtime::check(&app, "alice", &pot).await.unwrap();
        let delivered = fake.delivered.lock().unwrap().clone().unwrap();
        assert_eq!(delivered["details"]["wakeId"], fourth.as_str());
        assert_eq!(delivered["model"]["provider"], "oauth:openai-codex");
        assert_eq!(delivered["model"]["id"], "claude-fable-5");
        assert_eq!(delivered["thinking"], "low");
    }

    /// A pot still on the removed Claude sign-in: a message is refused with
    /// the reason, its review and reminder wait, and no other model is used,
    /// not even its fallback. A new main model lets what waited run.
    #[tokio::test]
    async fn a_pot_on_the_removed_sign_in_is_told_and_starts_nothing() {
        let (app, _dir, fake, _) = setup();
        let mut input = super::input("Retired");
        input.permissions.work_locations.clear();
        input.models.work_models.clear();
        input.permissions.reach = super::Reach::Observe;
        input.models.main.provider = "oauth:anthropic".into();
        input.models.fallbacks = vec![super::super::store::ModelChoice {
            provider: "work-openai".into(),
            model: "gpt-5".into(),
        }];
        let mut models = input.models.clone();
        let pot = super::create(&mut app.db.lock(), "alice", input)
            .unwrap()
            .id;
        // A stale fallback report must not make the removed primary usable
        // through its fallback.
        super::super::autonomy::record_fallback(
            &app.db.lock(),
            "alice",
            &pot,
            &models.main,
            &models.fallbacks[0],
            "stale fallback",
        )
        .unwrap();
        super::super::autonomy::create_reminder(
            &app.db.lock(),
            "alice",
            &pot,
            now_ms() + 60_000,
            "Check the deployment",
        )
        .unwrap();
        app.db
            .lock()
            .execute(
                "UPDATE pot_reminders SET due_at=?2 WHERE pot_id=?1",
                rusqlite::params![pot, now_ms() - 1],
            )
            .unwrap();
        let review_due = || {
            app.db
                .lock()
                .execute(
                    "UPDATE pot_runtime SET autonomy_interval_s=3600,last_engaged_at=?2,
                      next_review_at=?3 WHERE pot_id=?1",
                    rusqlite::params![pot, now_ms() - 3_600_000, now_ms() - 1],
                )
                .unwrap();
        };
        review_due();
        let swept = || {
            let models = app.models();
            super::super::autonomy::sweep_served(
                &app.db.lock(),
                Some(&models),
                &app.config.timezone,
            )
            .unwrap()
            .into_iter()
            .filter(|(_, id)| *id == pot)
            .count()
        };
        assert_eq!(swept(), 0);

        let asked = wake(&app, &pot, "Hello");
        runtime::pump(&app, "alice", &pot).await.unwrap();
        let state = runtime::wake(&app.db.lock(), &asked).unwrap();
        assert_eq!(state.state, "failed");
        assert_eq!(
            state.error.as_deref(),
            Some(pirc_protocol::REMOVED_SIGN_IN_MESSAGE)
        );
        assert!(fake.requests.lock().unwrap().is_empty());
        assert!(fake.delivered.lock().unwrap().is_none());

        // The message counted as the user's attention; the review is due again.
        review_due();
        let revision = super::read(&app.db.lock(), "alice", &pot).unwrap().revision;
        models.main = models.fallbacks.remove(0);
        super::super::store::update(
            &mut app.db.lock(),
            "alice",
            &pot,
            serde_json::from_value(json!({ "revision": revision, "models": models })).unwrap(),
        )
        .unwrap();
        assert_eq!(swept(), 2);
    }

    #[tokio::test]
    async fn a_paused_pot_takes_its_review_and_reminder_after_resume() {
        let (app, _dir, fake, pot) = setup();
        super::set_state(
            &mut app.db.lock(),
            "alice",
            &pot,
            1,
            super::PotState::Paused,
        )
        .unwrap();
        let note = "Check the deployment";
        super::super::autonomy::create_reminder(
            &app.db.lock(),
            "alice",
            &pot,
            now_ms() + 60_000,
            note,
        )
        .unwrap();
        app.db
            .lock()
            .execute(
                "UPDATE pot_reminders SET due_at=?2 WHERE pot_id=?1",
                rusqlite::params![pot, now_ms() - 1],
            )
            .unwrap();
        // A review is due as well: both wait as wakes while the pot is paused.
        app.db
            .lock()
            .execute(
                "UPDATE pot_runtime SET autonomy_interval_s=3600,last_engaged_at=?2,
                  next_review_at=?3 WHERE pot_id=?1",
                rusqlite::params![pot, now_ms() - 3_600_000, now_ms() - 1],
            )
            .unwrap();
        let woken = super::super::autonomy::sweep(&app.db.lock()).unwrap();
        assert_eq!(woken.len(), 2);
        assert!(
            woken
                .iter()
                .all(|(owner, id)| owner == "alice" && *id == pot)
        );
        let reviews: i64 = app
            .db
            .lock()
            .query_row(
                "SELECT count(*) FROM pot_wakes WHERE pot_id=?1 AND source='review'",
                [&pot],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(reviews, 1);
        runtime::check(&app, "alice", &pot).await.unwrap();
        assert!(fake.requests.lock().unwrap().is_empty());

        super::set_state(
            &mut app.db.lock(),
            "alice",
            &pot,
            2,
            super::PotState::Active,
        )
        .unwrap();
        runtime::check(&app, "alice", &pot).await.unwrap();
        let delivered = fake.delivered.lock().unwrap().clone().unwrap();
        assert_eq!(delivered["details"]["source"], "review");

        *fake.stage.lock().unwrap() = Stage::Answered;
        runtime::check(&app, "alice", &pot).await.unwrap();
        let delivered = fake.delivered.lock().unwrap().clone().unwrap();
        assert_eq!(delivered["details"]["source"], "reminder");
        assert_eq!(delivered["content"], note);
    }

    /// Deleting a pot deletes its session on the chat node, also a session
    /// that a trust reset kept readable (the Node's own tests show that its
    /// delete removes the session's browser profile). A trust reset alone
    /// deletes nothing.
    #[tokio::test]
    async fn deleting_a_pot_deletes_its_sessions_on_the_node() {
        for reset_first in [false, true] {
            let (app, _dir, fake, pot) = setup();
            wake(&app, &pot, "Hello");
            runtime::check(&app, "alice", &pot).await.unwrap();
            *fake.stage.lock().unwrap() = Stage::Answered;
            runtime::check(&app, "alice", &pot).await.unwrap();
            let session = super::read(&app.db.lock(), "alice", &pot)
                .unwrap()
                .session_id
                .unwrap();
            let deletes = || {
                fake.requests
                    .lock()
                    .unwrap()
                    .iter()
                    .filter(|request| request.method == HttpMethod::Delete)
                    .map(|request| request.url.clone())
                    .collect::<Vec<_>>()
            };
            if reset_first {
                let revision = super::read(&app.db.lock(), "alice", &pot).unwrap().revision;
                crate::pots::trust::reset(&mut app.db.lock(), "alice", &pot, revision).unwrap();
                assert!(deletes().is_empty(), "the old session stays readable");
                assert!(app.db.lock().get_session(&session).is_ok());
            }
            let revision = super::read(&app.db.lock(), "alice", &pot).unwrap().revision;
            let (code, value) = crate::test_support::call(
                &app,
                "POST",
                &format!("/api/pots/{pot}/retire"),
                Some("alice"),
                None,
                Some(json!({ "mode": "delete", "revision": revision })),
            )
            .await;
            assert_eq!(code, 200, "{value}");
            assert!(deletes().is_empty(), "it can be brought back");
            let (code, value) = crate::test_support::call(
                &app,
                "DELETE",
                &format!("/api/trash/pot/{pot}"),
                Some("alice"),
                None,
                None,
            )
            .await;
            assert_eq!((code, &value["removed"]), (200, &json!(true)));
            assert_eq!(deletes(), ["/api/sessions/remote-pot"]);
            assert!(app.db.lock().get_session(&session).is_err());
        }
    }
}

mod autonomy {
    use super::super::autonomy::{self, MAX_PENDING_REMINDERS};
    use super::super::ops::{self, Op};
    use super::super::runtime::{self, NewWake, Source};
    use super::super::store::ModelChoice;
    use super::{db, input};
    use crate::agent_ops::OpContext;
    use crate::app::AppState;
    use crate::db::Store;
    use crate::error::ApiResult;
    use crate::test_support::app_with_models;
    use crate::util::now_ms;
    use rusqlite::params;
    use serde_json::{Value, json};

    fn pot(conn: &mut rusqlite::Connection) -> String {
        super::create(conn, "alice", input("Tester")).unwrap().id
    }

    fn wakes(conn: &rusqlite::Connection, pot: &str) -> Vec<(String, String, String)> {
        conn.prepare(
            "SELECT source,content,state FROM pot_wakes WHERE pot_id=?1 ORDER BY created_at,rowid",
        )
        .unwrap()
        .query_map([pot], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap()
    }

    fn activities(conn: &rusqlite::Connection, pot: &str) -> Vec<(String, String)> {
        conn.prepare("SELECT kind,summary FROM pot_activity WHERE pot_id=?1 ORDER BY at,rowid")
            .unwrap()
            .query_map([pot], |r| Ok((r.get(0)?, r.get(1)?)))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    }

    fn review_times(conn: &rusqlite::Connection, pot: &str) -> (Option<i64>, Option<i64>) {
        conn.query_row(
            "SELECT last_engaged_at,next_review_at FROM pot_runtime WHERE pot_id=?1",
            [pot],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap()
    }

    #[test]
    fn a_due_review_wakes_the_pot_and_reschedules() {
        let db = db();
        let mut conn = db.lock();
        let pot = pot(&mut conn);
        // The first sweep starts the 2-day default; it is not due yet.
        assert!(autonomy::sweep(&conn).unwrap().is_empty());
        let (_, next) = review_times(&conn, &pot);
        assert!(next.unwrap() > now_ms());

        conn.execute(
            "UPDATE pot_runtime SET autonomy_interval_s=3600,last_engaged_at=?2,
              next_review_at=?3 WHERE pot_id=?1",
            params![pot, now_ms() - 7_200_000, now_ms() - 3_600_000],
        )
        .unwrap();
        assert_eq!(
            autonomy::sweep(&conn).unwrap(),
            vec![("alice".to_owned(), pot.clone())]
        );
        let queued = wakes(&conn, &pot);
        assert_eq!(
            (queued[0].0.as_str(), queued[0].2.as_str()),
            ("review", "queued")
        );
        assert!(
            activities(&conn, &pot)
                .iter()
                .any(|(kind, _)| kind == "review")
        );
        let (_, next) = review_times(&conn, &pot);
        assert!(next.unwrap() > now_ms());
        // One review at a time: the next sweep adds nothing.
        assert!(autonomy::sweep(&conn).unwrap().is_empty());
        assert_eq!(wakes(&conn, &pot).len(), 1);
    }

    #[test]
    fn reviews_wait_for_the_interval_and_stay_off_when_unset() {
        let db = db();
        let mut conn = db.lock();
        let pot = pot(&mut conn);
        conn.execute(
            "UPDATE pot_runtime SET autonomy_interval_s=3600,last_engaged_at=?2,
              next_review_at=?3 WHERE pot_id=?1",
            params![pot, now_ms(), now_ms() + 3_600_000],
        )
        .unwrap();
        assert!(autonomy::sweep(&conn).unwrap().is_empty());
        // Off: no schedule, no wake even long after the old one.
        conn.execute(
            "UPDATE pot_runtime SET autonomy_interval_s=NULL,next_review_at=NULL WHERE pot_id=?1",
            [&pot],
        )
        .unwrap();
        assert!(autonomy::sweep(&conn).unwrap().is_empty());
        assert!(wakes(&conn, &pot).is_empty());
    }

    #[test]
    fn a_non_review_wake_counts_as_engagement() {
        let db = db();
        let mut conn = db.lock();
        let pot = pot(&mut conn);
        conn.execute(
            "UPDATE pot_runtime SET autonomy_interval_s=3600,last_engaged_at=?2,
              next_review_at=?3 WHERE pot_id=?1",
            params![pot, now_ms() - 7_200_000, now_ms() - 3_600_000],
        )
        .unwrap();
        runtime::enqueue(
            &conn,
            "alice",
            &pot,
            NewWake {
                source: Source::User,
                thread_id: None,
                causal_root: None,
                depth: 0,
                from_pot: None,
                caused_by: None,
                purpose: json!({}),
                content: "Hello",
                details: json!({}),
                trust: crate::pots::trust::Trust::Clean,
            },
        )
        .unwrap();
        let (engaged, next) = review_times(&conn, &pot);
        assert!(engaged.unwrap() >= now_ms() - 1_000);
        assert!(next.unwrap() > now_ms() + 3_500_000);
        // A review is not engagement: it does not move the timer.
        let before = review_times(&conn, &pot);
        conn.execute(
            "UPDATE pot_wakes SET state='settled' WHERE pot_id=?1 AND source='user'",
            [&pot],
        )
        .unwrap();
        runtime::enqueue(
            &conn,
            "alice",
            &pot,
            NewWake {
                source: Source::Review,
                thread_id: None,
                causal_root: None,
                depth: 0,
                from_pot: None,
                caused_by: None,
                purpose: json!({}),
                content: "Review",
                details: json!({}),
                trust: crate::pots::trust::Trust::Clean,
            },
        )
        .unwrap();
        assert_eq!(review_times(&conn, &pot), before);
    }

    #[test]
    fn a_due_reminder_becomes_one_reminder_wake_and_limits_hold() {
        let db = db();
        let mut conn = db.lock();
        let pot = pot(&mut conn);
        let at = now_ms() + 60_000;
        let made =
            autonomy::create_reminder(&conn, "alice", &pot, at, "Check the deployment").unwrap();
        let reminder = made["id"].as_str().unwrap().to_owned();
        assert!(
            activities(&conn, &pot)
                .iter()
                .any(|(kind, summary)| kind == "reminder_set"
                    && summary.contains("Check the deployment"))
        );
        assert!(autonomy::sweep(&conn).unwrap().is_empty(), "not due yet");

        conn.execute(
            "UPDATE pot_reminders SET due_at=?2 WHERE id=?1",
            params![reminder, now_ms() - 1],
        )
        .unwrap();
        assert_eq!(
            autonomy::sweep(&conn).unwrap(),
            vec![("alice".to_owned(), pot.clone())]
        );
        let queued = wakes(&conn, &pot);
        assert_eq!(
            (queued[0].0.as_str(), queued[0].1.as_str()),
            ("reminder", "Check the deployment")
        );
        let state: String = conn
            .query_row(
                "SELECT state FROM pot_reminders WHERE id=?1",
                [&reminder],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(state, "delivered");
        assert!(autonomy::sweep(&conn).unwrap().is_empty(), "only once");

        // Invalid times.
        assert_eq!(
            autonomy::create_reminder(&conn, "alice", &pot, now_ms() - 1, "Past")
                .unwrap_err()
                .code,
            "invalid_input"
        );
        assert_eq!(
            autonomy::create_reminder(
                &conn,
                "alice",
                &pot,
                now_ms() + 366 * 86_400_000,
                "Too far",
            )
            .unwrap_err()
            .code,
            "invalid_input"
        );
        // At most 50 pending.
        for index in 0..MAX_PENDING_REMINDERS {
            autonomy::create_reminder(
                &conn,
                "alice",
                &pot,
                now_ms() + 60_000,
                &format!("Reminder {index}"),
            )
            .unwrap();
        }
        assert_eq!(
            autonomy::create_reminder(&conn, "alice", &pot, now_ms() + 60_000, "One more")
                .unwrap_err()
                .code,
            "limit_reached"
        );
    }

    fn context(app: &AppState, session: &crate::db::Session) -> OpContext {
        let mut mode = pirc_protocol::mode::default_work();
        mode.pot = true;
        OpContext {
            session: session.clone(),
            workspace: app.db.lock().get_workspace("node:repo").unwrap(),
            mode,
            user: "alice".to_owned(),
        }
    }

    async fn op(app: &AppState, context: &OpContext, name: &str, args: Value) -> ApiResult<Value> {
        let parsed = ops::parse_op(name, &args)
            .expect("a pot operation")
            .expect("valid arguments");
        ops::run_op(app, context, parsed).await
    }

    /// A pot cannot make itself unattended with a capability combination
    /// the user has not confirmed (security.md, Step 5); turning reviews
    /// off always goes through.
    #[tokio::test]
    async fn a_pot_turns_its_reviews_on_only_with_a_confirmed_combination() {
        let (app, _dir) = app_with_models(json!({}));
        super::db_setup(&app.db.lock());
        // Attended: it observes nothing and its reviews are off.
        let mut created = input("Tester");
        created.permissions.observe.clear();
        created.autonomy.interval_s = None;
        let pot = super::create(&mut app.db.lock(), "alice", created)
            .unwrap()
            .id;
        let session = app
            .db
            .lock()
            .create_session("node:repo", "node://node/s1", "node", "s1", "alice")
            .unwrap();
        app.db
            .lock()
            .execute(
                "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
                params![session.id, pot],
            )
            .unwrap();
        let context = context(&app, &session);
        let interval = |app: &AppState| {
            super::read(&app.db.lock(), "alice", &pot)
                .unwrap()
                .input
                .autonomy
                .interval_s
        };

        // Without a stored confirmation: refused, nothing changes.
        let refused = op(
            &app,
            &context,
            "pot.autonomy.set",
            json!({ "intervalS": 7200, "reason": "a deadline" }),
        )
        .await
        .unwrap_err();
        assert_eq!(
            (refused.status, refused.code),
            (409, "combination_unconfirmed")
        );
        // Its reviews are off now: the user turns them on in its settings.
        assert!(
            refused
                .message
                .contains("Ask the user to turn reviews on in your settings"),
            "{}",
            refused.message
        );
        assert_eq!(
            refused.details.unwrap()["combination"]["needsConfirmation"],
            true
        );
        assert_eq!(interval(&app), None);
        assert_eq!(
            super::read(&app.db.lock(), "alice", &pot).unwrap().revision,
            1
        );

        // Turning reviews off is always allowed.
        let off = op(
            &app,
            &context,
            "pot.autonomy.set",
            json!({ "intervalS": null, "reason": "quiet" }),
        )
        .await
        .unwrap();
        assert!(off["intervalS"].is_null());
        assert_eq!(
            super::read(&app.db.lock(), "alice", &pot).unwrap().revision,
            1
        );

        // With a stored confirmation: allowed.
        let revision = super::read(&app.db.lock(), "alice", &pot).unwrap().revision;
        crate::pots::combination::record(&app.db.lock(), &pot, revision, true).unwrap();
        let on = op(
            &app,
            &context,
            "pot.autonomy.set",
            json!({ "intervalS": 7200, "reason": "a deadline" }),
        )
        .await
        .unwrap();
        assert_eq!(on["intervalS"], 7200);
        assert_eq!(interval(&app), Some(7200));
    }

    #[tokio::test]
    async fn the_pot_operations_change_its_own_settings_and_log_them() {
        let (app, _dir) = app_with_models(json!({}));
        super::db_setup(&app.db.lock());
        let mut created = input("Tester");
        created.permissions.work_locations.clear();
        created.models.work_models.clear();
        created.permissions.reach = super::Reach::Observe;
        let pot = super::create(&mut app.db.lock(), "alice", created)
            .unwrap()
            .id;
        // The user confirmed its capability combination (security.md,
        // Step 5), so it may change its own reviews.
        crate::pots::combination::record(&app.db.lock(), &pot, 1, true).unwrap();
        let session = app
            .db
            .lock()
            .create_session("node:repo", "node://node/s1", "node", "s1", "alice")
            .unwrap();
        app.db
            .lock()
            .execute(
                "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
                params![session.id, pot],
            )
            .unwrap();
        let context = context(&app, &session);

        let saved = op(
            &app,
            &context,
            "pot.autonomy.set",
            json!({ "intervalS": 7200, "reason": "a deadline" }),
        )
        .await
        .unwrap();
        assert_eq!(saved["intervalS"], 7200);
        let read = super::read(&app.db.lock(), "alice", &pot).unwrap();
        // The pot's own setting is not a permission change: its revision stays.
        assert_eq!(
            (read.revision, read.input.autonomy.interval_s),
            (1, Some(7200))
        );
        let log = activities(&app.db.lock(), &pot);
        assert!(
            log.iter().any(|(kind, summary)| kind == "autonomy_changed"
                && summary.contains("a deadline")),
            "{log:?}"
        );
        assert_eq!(
            op(
                &app,
                &context,
                "pot.autonomy.set",
                json!({ "intervalS": 60, "reason": "too often" })
            )
            .await
            .unwrap_err()
            .code,
            "invalid_input"
        );
        let off = op(
            &app,
            &context,
            "pot.autonomy.set",
            json!({ "intervalS": null, "reason": "quiet" }),
        )
        .await
        .unwrap();
        assert!(off["intervalS"].is_null());
        assert!(off["nextReviewAt"].is_null());

        let thinking = op(
            &app,
            &context,
            "pot.thinking.set",
            json!({ "level": "high", "reason": "hard work" }),
        )
        .await
        .unwrap();
        assert_eq!(thinking["level"], "high");
        let level: String = app
            .db
            .lock()
            .query_row(
                "SELECT thinking FROM pot_runtime WHERE pot_id=?1",
                [&pot],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(level, "high");
        assert!(
            activities(&app.db.lock(), &pot)
                .iter()
                .any(|(kind, summary)| kind == "thinking_adjust" && summary.contains("hard work"))
        );
        app.db
            .lock()
            .execute(
                "UPDATE pot_runtime SET thinking_auto=0 WHERE pot_id=?1",
                [&pot],
            )
            .unwrap();
        assert_eq!(
            op(
                &app,
                &context,
                "pot.thinking.set",
                json!({ "level": "low", "reason": "try" })
            )
            .await
            .unwrap_err()
            .code,
            "thinking_fixed"
        );
        app.db
            .lock()
            .execute(
                "UPDATE pot_runtime SET thinking_auto=1 WHERE pot_id=?1",
                [&pot],
            )
            .unwrap();

        let reminder = op(
            &app,
            &context,
            "pot.reminder.create",
            json!({ "at": now_ms() + 60_000, "note": "Check the deploy" }),
        )
        .await
        .unwrap();
        assert!(reminder["id"].as_str().unwrap().starts_with("rem"));
        assert_eq!(
            op(
                &app,
                &context,
                "pot.reminder.create",
                json!({ "at": now_ms() - 1, "note": "Past" })
            )
            .await
            .unwrap_err()
            .code,
            "invalid_input"
        );

        let main = ModelChoice {
            provider: read.input.models.main.provider.clone(),
            model: read.input.models.main.model.clone(),
        };
        let fallback = ModelChoice {
            provider: read.input.models.fallbacks[0].provider.clone(),
            model: read.input.models.fallbacks[0].model.clone(),
        };
        let moved = op(
            &app,
            &context,
            "pot.fallback",
            json!({
                "from": { "provider": main.provider.clone(), "model": main.model.clone() },
                "to": { "provider": fallback.provider.clone(), "model": fallback.model.clone() },
                "reason": "rate limited"
            }),
        )
        .await
        .unwrap();
        assert_eq!(moved["activeFallback"], 1);
        assert!(
            activities(&app.db.lock(), &pot)
                .iter()
                .any(|(kind, summary)| kind == "fallback" && summary.contains("rate limited"))
        );
        // A fallback never moves backwards.
        assert_eq!(
            op(
                &app,
                &context,
                "pot.fallback",
                json!({
                    "from": { "provider": fallback.provider.clone(), "model": fallback.model.clone() },
                    "to": { "provider": main.provider.clone(), "model": main.model.clone() },
                    "reason": "back"
                })
            )
            .await
            .unwrap_err()
            .code,
            "invalid_input"
        );
        let view = ops::context(&app.db.lock(), "alice", &session.id, "UTC").unwrap();
        assert_eq!(view["models"]["main"]["model"], main.model.as_str());
        assert_eq!(view["models"]["activeFallback"], 1);
        assert_eq!(view["models"]["thinking"], "high");
        assert_eq!(view["models"]["thinkingAuto"], true);
        // Without a session mapping the asking session is no pot.
        app.db
            .lock()
            .execute(
                "UPDATE pot_runtime SET session_id=NULL WHERE pot_id=?1",
                [&pot],
            )
            .unwrap();
        assert_eq!(
            op(
                &app,
                &context,
                "pot.autonomy.set",
                json!({ "intervalS": 3600, "reason": "x" })
            )
            .await
            .unwrap_err()
            .code,
            "not_a_pot"
        );
    }

    #[test]
    fn the_operations_parse_their_arguments() {
        assert!(matches!(
            ops::parse_op(
                "pot.autonomy.set",
                &json!({ "intervalS": null, "reason": "x" })
            ),
            Some(Ok(ops::PotOp {
                op: Op::AutonomySet(_),
                ..
            }))
        ));
        assert!(matches!(
            ops::parse_op("pot.reminder.create", &json!({ "at": 1, "note": "x" })),
            Some(Ok(ops::PotOp {
                op: Op::ReminderCreate(_),
                ..
            }))
        ));
        assert!(matches!(
            ops::parse_op(
                "pot.thinking.set",
                &json!({ "level": "high", "reason": "x" })
            ),
            Some(Ok(ops::PotOp {
                op: Op::ThinkingSet(_),
                ..
            }))
        ));
        assert!(matches!(
            ops::parse_op(
                "pot.fallback",
                &json!({
                    "from": { "provider": "p", "model": "a" },
                    "to": { "provider": "p", "model": "b" }
                })
            ),
            Some(Ok(ops::PotOp {
                op: Op::Fallback(_),
                ..
            }))
        ));
        assert!(matches!(
            ops::parse_op("pot.autonomy.set", &json!({ "intervalS": 60 })),
            Some(Ok(_))
        ));
        assert!(matches!(
            ops::parse_op("pot.reminder.create", &json!({ "at": "tomorrow" })),
            Some(Err(()))
        ));
    }
}

mod threads {
    use super::super::threads::{self, GroupInput, Target};
    use super::*;

    fn pot(conn: &mut rusqlite::Connection, name: &str, send: DmRule, receive: DmRule) -> String {
        let mut input = input(name);
        input.permissions.dm.send = send;
        input.permissions.dm.receive = receive;
        create(conn, "alice", input).unwrap().id
    }

    fn queued(conn: &rusqlite::Connection, pot: &str) -> Vec<(String, String)> {
        conn.prepare("SELECT source, content FROM pot_wakes WHERE pot_id=?1 ORDER BY rowid")
            .unwrap()
            .query_map([pot], |r| Ok((r.get(0)?, r.get(1)?)))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    }

    #[test]
    fn a_direct_thread_wakes_its_pot_and_the_reply_is_posted_back() {
        let db = db();
        let mut conn = db.lock();
        let tester = pot(&mut conn, "Tester", DmRule::All, DmRule::All);
        let thread = threads::direct(&conn, "alice", &tester).unwrap();
        assert_eq!(
            threads::direct(&conn, "alice", &tester).unwrap().id,
            thread.id
        );
        assert_eq!(
            threads::direct(&conn, "bob", &tester).unwrap_err().status,
            404
        );
        let posted = threads::post_user(
            &conn,
            "alice",
            &thread.id,
            "How did it go?",
            vec![],
            false,
            "UTC",
        )
        .unwrap();
        let message = posted.message;
        assert_eq!((message.seq, message.author_kind.as_str()), (1, "user"));
        assert_eq!(posted.woken, vec![tester.clone()]);
        let wakes = queued(&conn, &tester);
        assert_eq!(wakes[0].0, "user");
        assert!(wakes[0].1.ends_with("How did it go?"), "{}", wakes[0].1);
        // @all is for groups; mentions must be members.
        assert_eq!(
            threads::post_user(&conn, "alice", &thread.id, "x", vec![], true, "UTC")
                .unwrap_err()
                .status,
            400
        );
        // The settled wake's answer becomes the pot's message.
        conn.execute(
            "UPDATE pot_wakes SET state='settled', reply='All green.' WHERE pot_id=?1",
            [&tester],
        )
        .unwrap();
        let wake: String = conn
            .query_row("SELECT id FROM pot_wakes WHERE pot_id=?1", [&tester], |r| {
                r.get(0)
            })
            .unwrap();
        let reply = threads::post_reply(&conn, &wake).unwrap().unwrap();
        assert_eq!(
            (reply.seq, reply.author_id.as_deref()),
            (2, Some(tester.as_str()))
        );
        let page = threads::messages(&conn, "alice", &thread.id, None).unwrap();
        assert_eq!(
            page.iter().map(|m| m.body.as_str()).collect::<Vec<_>>(),
            ["How did it go?", "All green."]
        );
        assert_eq!(
            threads::messages(&conn, "alice", &thread.id, Some(2))
                .unwrap()
                .len(),
            1
        );
        assert_eq!(
            threads::messages(&conn, "bob", &thread.id, None)
                .unwrap_err()
                .status,
            404
        );
    }

    /// A wake whose run failed without an answer leaves a short notice with
    /// the reason in the thread it was for; one with an answer, or without a
    /// failure, leaves none.
    #[test]
    fn a_wake_that_failed_without_an_answer_tells_the_user_in_its_thread() {
        let db = db();
        let mut conn = db.lock();
        let tester = pot(&mut conn, "Tester", DmRule::All, DmRule::All);
        let thread = threads::direct(&conn, "alice", &tester).unwrap();
        threads::post_user(&conn, "alice", &thread.id, "Hello", vec![], false, "UTC").unwrap();
        let wake: String = conn
            .query_row("SELECT id FROM pot_wakes WHERE pot_id=?1", [&tester], |r| {
                r.get(0)
            })
            .unwrap();
        let settle = |reply: Option<&str>, error: Option<&str>| {
            conn.execute(
                "UPDATE pot_wakes SET state='settled', reply=?2, error=?3 WHERE id=?1",
                rusqlite::params![wake, reply, error],
            )
            .unwrap();
        };
        // No failure: nothing to say.
        settle(Some(""), None);
        assert!(threads::post_wake_failure(&conn, &wake).unwrap().is_none());
        // A failure with an answer: the answer is the message.
        settle(Some("Half done."), Some("Agent loop crashed: x"));
        assert!(threads::post_wake_failure(&conn, &wake).unwrap().is_none());
        // A failure without one.
        settle(
            None,
            Some("Agent loop crashed: The model's context window (32000 tokens) is too small"),
        );
        let notice = threads::post_wake_failure(&conn, &wake).unwrap().unwrap();
        assert_eq!(
            (notice.author_kind.as_str(), notice.thread_id.as_str()),
            ("system", thread.id.as_str())
        );
        assert_eq!(
            notice.body,
            "Tester could not answer this message: Agent loop crashed: The model's context window (32000 tokens) is too small"
        );
        assert_eq!(
            serde_json::to_value(&notice.card).unwrap(),
            json!({ "kind": "notice", "code": "reply_failed", "potId": tester,
                "values": { "name": "Tester", "reason":
                    "Agent loop crashed: The model's context window (32000 tokens) is too small" } })
        );
        // A long reason is cut.
        settle(None, Some(&"x".repeat(1000)));
        let long = threads::post_wake_failure(&conn, &wake).unwrap().unwrap();
        assert!(
            long.body.len() < 480 && long.body.ends_with("..."),
            "{}",
            long.body
        );
        // A wake that is not settled says nothing.
        conn.execute(
            "UPDATE pot_wakes SET state='delivered' WHERE id=?1",
            [&wake],
        )
        .unwrap();
        assert!(threads::post_wake_failure(&conn, &wake).unwrap().is_none());
    }

    #[test]
    fn a_group_wakes_the_host_mentions_or_everyone() {
        let db = db();
        let mut conn = db.lock();
        let host = pot(&mut conn, "Host", DmRule::All, DmRule::All);
        let member = pot(&mut conn, "Member", DmRule::All, DmRule::All);
        let third = pot(&mut conn, "Third", DmRule::All, DmRule::Off);
        let group = threads::create_group(
            &conn,
            "alice",
            GroupInput {
                name: "Release".into(),
                avatar_color: Some(3),
                avatar_custom_color: None,
                avatar_image: None,
                host_pot_id: host.clone(),
                member_pot_ids: vec![member.clone(), third.clone()],
                project_id: None,
            },
        )
        .unwrap();
        assert_eq!(group.pots.len(), 3);
        let post = |body: &str, mentions: Vec<String>, all: bool| {
            let mut woken =
                threads::post_user(&conn, "alice", &group.id, body, mentions, all, "UTC")
                    .unwrap()
                    .woken;
            woken.sort();
            woken
        };
        assert_eq!(post("Status?", vec![], false), vec![host.clone()]);
        assert_eq!(
            post("@Member go", vec![member.clone()], false),
            vec![member.clone()]
        );
        let mut all = vec![host.clone(), member.clone(), third.clone()];
        all.sort();
        assert_eq!(post("Everyone", vec![], true), all);
        assert_eq!(queued(&conn, &host)[0].0, "group");
        // Outsiders cannot be mentioned; a group needs two pots.
        let outsider = pot(&mut conn, "Outsider", DmRule::All, DmRule::All);
        assert_eq!(
            threads::post_user(
                &conn,
                "alice",
                &group.id,
                "x",
                vec![outsider.clone()],
                false,
                "UTC",
            )
            .unwrap_err()
            .status,
            400
        );
        let lonely = GroupInput {
            name: "Solo".into(),
            avatar_color: None,
            avatar_custom_color: None,
            avatar_image: None,
            host_pot_id: host.clone(),
            member_pot_ids: vec![host.clone()],
            project_id: None,
        };
        assert_eq!(
            threads::create_group(&conn, "alice", lonely)
                .unwrap_err()
                .status,
            400
        );

        // A pot's mention wakes only members its and their DM rules allow,
        // and a pot can never address everyone.
        let posted = threads::post_pot(
            &conn,
            "alice",
            &host,
            Target::Thread(&group.id),
            "Third, Member: look",
            vec![member.clone(), third.clone()],
            None,
        )
        .unwrap();
        assert_eq!(posted.woken, vec![member.clone()]);
        let posted = threads::post_pot(
            &conn,
            "alice",
            &host,
            Target::Thread(&group.id),
            "Noted",
            vec![],
            None,
        )
        .unwrap();
        assert!(posted.woken.is_empty());
        assert_eq!(
            threads::post_pot(
                &conn,
                "alice",
                &outsider,
                Target::Thread(&group.id),
                "Hi",
                vec![],
                None
            )
            .unwrap_err()
            .code,
            "not_a_member"
        );
    }

    #[test]
    fn a_card_lands_in_the_thread_of_the_wake_being_handled() {
        let db = db();
        let mut conn = db.lock();
        let host = pot(&mut conn, "Host", DmRule::All, DmRule::All);
        let member = pot(&mut conn, "Member", DmRule::All, DmRule::All);
        let group = threads::create_group(
            &conn,
            "alice",
            GroupInput {
                name: "Release".into(),
                avatar_color: None,
                avatar_custom_color: None,
                avatar_image: None,
                host_pot_id: host.clone(),
                member_pot_ids: vec![member],
                project_id: None,
            },
        )
        .unwrap();
        let card = || threads::Card::BudgetRequest {
            request_id: "b1".into(),
        };
        // No wake in hand: the pot's direct thread.
        let quiet = threads::post_card(&conn, "alice", &host, "Budget request", card()).unwrap();
        assert_eq!(
            quiet.thread_id,
            threads::direct(&conn, "alice", &host).unwrap().id
        );
        // Handling a group message: the group.
        threads::post_user(&conn, "alice", &group.id, "Ship it", vec![], false, "UTC").unwrap();
        conn.execute(
            "UPDATE pot_wakes SET state='delivered' WHERE pot_id=?1",
            [&host],
        )
        .unwrap();
        let shown = threads::post_card(&conn, "alice", &host, "Budget request", card()).unwrap();
        assert_eq!(shown.thread_id, group.id);
        assert_eq!(
            (shown.author_kind.as_str(), shown.card.clone()),
            ("system", Some(card()))
        );
        let json = serde_json::to_value(&shown).unwrap();
        assert_eq!(
            json["card"],
            json!({ "kind": "budget_request", "requestId": "b1" })
        );
        // A card never wakes anyone.
        let queued: i64 = conn
            .query_row(
                "SELECT count(*) FROM pot_wakes WHERE state='queued'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(queued, 0);
        // Only system messages carry cards.
        assert!(
            conn.execute(
                "UPDATE messages SET card_json='{}' WHERE author_kind='user'",
                []
            )
            .is_err()
        );
    }

    #[test]
    fn unread_messages_and_the_newest_one_show_in_the_list() {
        let db = db();
        let mut conn = db.lock();
        let tester = pot(&mut conn, "Tester", DmRule::All, DmRule::All);
        let thread = threads::direct(&conn, "alice", &tester).unwrap();
        // A pot's reply is a pot message and stays unread.
        let reply = |text: &str| {
            conn.execute(
                "INSERT INTO pot_wakes(id,pot_id,owner_user,source,thread_id,content,state,reply,created_at)
                 VALUES(?1,?2,'alice','user',?3,'hi','settled',?4,0)",
                rusqlite::params![crate::util::new_id("wake"), tester, thread.id, text],
            )
            .unwrap();
            let id: String = conn
                .query_row(
                    "SELECT id FROM pot_wakes WHERE pot_id=?1 ORDER BY rowid DESC LIMIT 1",
                    [&tester],
                    |r| r.get(0),
                )
                .unwrap();
            threads::post_reply(&conn, &id).unwrap().unwrap();
        };
        reply("Done");
        let shown = threads::get(&conn, "alice", &thread.id).unwrap();
        assert_eq!(shown.unread, 1);
        assert_eq!(
            shown.last_message.as_ref().map(|m| (
                m.author_id.as_deref(),
                m.author_name.as_str(),
                m.body.as_str()
            )),
            Some((Some(tester.as_str()), "Tester", "Done"))
        );
        let listed = threads::list(&conn, "alice").unwrap();
        assert_eq!(listed[0].unread, 1);
        // The user's own message is read where it is written: the read
        // position moves to it, and what came before is read too.
        threads::post_user(&conn, "alice", &thread.id, "Hello", vec![], false, "UTC").unwrap();
        let shown = threads::get(&conn, "alice", &thread.id).unwrap();
        assert_eq!(shown.unread, 0);
        assert_eq!(
            shown.last_message.as_ref().map(|m| m.body.as_str()),
            Some("Hello")
        );
        // Reading up to the end clears it; a later reply is new again.
        threads::mark_read(&conn, "alice", &thread.id, 999).unwrap();
        assert_eq!(threads::get(&conn, "alice", &thread.id).unwrap().unread, 0);
        reply("More");
        assert_eq!(threads::get(&conn, "alice", &thread.id).unwrap().unread, 1);
        assert_eq!(
            threads::get(&conn, "bob", &thread.id).unwrap_err().status,
            404
        );
    }

    #[test]
    fn a_group_can_be_edited_and_deleted_by_its_owner() {
        let db = db();
        let mut conn = db.lock();
        let a = pot(&mut conn, "A", DmRule::All, DmRule::All);
        let b = pot(&mut conn, "B", DmRule::All, DmRule::All);
        let c = pot(&mut conn, "C", DmRule::All, DmRule::All);
        let group = threads::create_group(
            &conn,
            "alice",
            GroupInput {
                name: "Release".into(),
                avatar_color: Some(2),
                avatar_custom_color: None,
                avatar_image: None,
                host_pot_id: a.clone(),
                member_pot_ids: vec![b.clone()],
                project_id: None,
            },
        )
        .unwrap();
        let patch = |revision: i64, value: serde_json::Value| {
            let mut value = value;
            value["revision"] = json!(revision);
            serde_json::from_value::<threads::GroupPatch>(value).unwrap()
        };
        // A stale revision is refused; the host must be a member.
        assert_eq!(
            threads::update_group(
                &conn,
                "alice",
                &group.id,
                patch(group.revision + 1, json!({ "name": "X" }))
            )
            .unwrap_err()
            .code,
            "revision_conflict"
        );
        assert_eq!(
            threads::update_group(
                &conn,
                "alice",
                &group.id,
                patch(group.revision, json!({ "memberPotIds": [] }))
            )
            .unwrap_err()
            .status,
            400
        );
        let edited = threads::update_group(
            &conn,
            "alice",
            &group.id,
            patch(group.revision, json!({ "name": "Ship", "hostPotId": c, "memberPotIds": [a.clone(), b.clone(), c.clone()] })),
        )
        .unwrap();
        assert_eq!((edited.name.as_str(), edited.revision), ("Ship", 2));
        assert_eq!(edited.host_pot_id.as_deref(), Some(c.as_str()));
        assert_eq!(edited.pots.len(), 3);
        // Direct threads are not groups.
        let direct = threads::direct(&conn, "alice", &a).unwrap();
        assert_eq!(
            threads::update_group(
                &conn,
                "alice",
                &direct.id,
                patch(direct.revision, json!({ "name": "X" }))
            )
            .unwrap_err()
            .status,
            400
        );
        assert_eq!(
            threads::delete_group(&conn, "bob", &group.id)
                .unwrap_err()
                .status,
            404
        );
        threads::delete_group(&conn, "alice", &group.id).unwrap();
        assert_eq!(
            threads::get(&conn, "alice", &group.id).unwrap_err().status,
            404
        );
    }

    #[test]
    fn a_direct_thread_is_made_even_at_the_thread_limit() {
        let db = db();
        let mut conn = db.lock();
        let a = pot(&mut conn, "A", DmRule::All, DmRule::All);
        let b = pot(&mut conn, "B", DmRule::All, DmRule::All);
        for i in 0..threads::MAX_THREADS {
            conn.execute(
                "INSERT INTO threads(id,owner_user,kind,name,created_at,updated_at) VALUES(?1,'alice','group','g',0,0)",
                [format!("filler-{i}")],
            )
            .unwrap();
        }
        let group = GroupInput {
            name: "One more".into(),
            avatar_color: None,
            avatar_custom_color: None,
            avatar_image: None,
            host_pot_id: a.clone(),
            member_pot_ids: vec![b.clone()],
            project_id: None,
        };
        assert_eq!(
            threads::create_group(&conn, "alice", group)
                .unwrap_err()
                .code,
            "limit_reached"
        );
        assert_eq!(threads::direct(&conn, "alice", &a).unwrap().kind, "direct");
    }

    #[test]
    fn pot_messages_follow_both_pots_rules_and_are_read_only_to_the_user() {
        let db = db();
        let mut conn = db.lock();
        let talker = pot(&mut conn, "Talker", DmRule::All, DmRule::All);
        let open = pot(&mut conn, "Open", DmRule::All, DmRule::All);
        let closed = pot(&mut conn, "Closed", DmRule::All, DmRule::Off);
        let quiet = pot(&mut conn, "Quiet", DmRule::Off, DmRule::All);
        let send = |from: &str, to: &str| {
            threads::post_pot(
                &conn,
                "alice",
                from,
                Target::Pot(to),
                "Ping",
                vec![],
                Some("root-1"),
            )
        };
        let posted = send(&talker, &open).unwrap();
        assert_eq!(posted.woken, vec![open.clone()]);
        assert_eq!(queued(&conn, &open)[0].0, "dm");
        // The DM thread is the same both ways, and the user cannot post in it.
        let message = posted.message;
        let back = send(&open, &talker).unwrap().message;
        assert_eq!(back.thread_id, message.thread_id);
        assert_eq!(
            threads::post_user(
                &conn,
                "alice",
                &message.thread_id,
                "x",
                vec![],
                false,
                "UTC"
            )
            .unwrap_err()
            .code,
            "read_only"
        );
        assert_eq!(send(&talker, &closed).unwrap_err().code, "dm_refused");
        assert_eq!(send(&quiet, &open).unwrap_err().code, "dm_refused");
        assert_eq!(send(&talker, &talker).unwrap_err().status, 400);
        // Selected rules name the pots.
        let mut picky = input("Picky");
        picky.permissions.dm.receive = DmRule::Selected;
        picky.permissions.dm.receive_from = vec![open.clone()];
        let picky = create(&mut conn, "alice", picky).unwrap().id;
        let dm = |from: &str| {
            crate::pots::effects::check(
                &conn,
                "alice",
                from,
                &crate::pots::effects::Effect::Dm {
                    to: &picky,
                    root: None,
                },
            )
        };
        assert!(dm(&open).is_ok());
        assert_eq!(dm(&talker).unwrap_err().code, "dm_refused");
        // Every thread is listed for the user.
        assert_eq!(threads::list(&conn, "alice").unwrap().len(), 1);
        assert!(threads::list(&conn, "bob").unwrap().is_empty());
    }

    #[test]
    fn existing_dm_threads_use_current_sender_and_receiver_rules() {
        fn edit_dm(conn: &mut rusqlite::Connection, pot_id: &str, edit: impl FnOnce(&mut Dm)) {
            let pot = read(conn, "alice", pot_id).unwrap();
            let mut permissions = pot.input.permissions;
            edit(&mut permissions.dm);
            update(
                conn,
                "alice",
                pot_id,
                PotPatch {
                    revision: pot.revision,
                    permissions: Some(permissions),
                    ..Default::default()
                },
            )
            .unwrap();
        }

        #[derive(Clone, Copy, Debug)]
        enum Revoke {
            SendOff,
            ReceiveOff,
            SendPeer,
            ReceivePeer,
            SenderPaused,
            SenderArchived,
            ReceiverArchived,
        }
        for revoke in [
            Revoke::SendOff,
            Revoke::ReceiveOff,
            Revoke::SendPeer,
            Revoke::ReceivePeer,
            Revoke::SenderPaused,
            Revoke::SenderArchived,
            Revoke::ReceiverArchived,
        ] {
            let db = db();
            let mut conn = db.lock();
            let sender = pot(&mut conn, "Sender", DmRule::All, DmRule::All);
            let receiver = pot(&mut conn, "Receiver", DmRule::All, DmRule::All);
            edit_dm(&mut conn, &sender, |dm| {
                dm.send = DmRule::Selected;
                dm.send_to = vec![receiver.clone()];
            });
            edit_dm(&mut conn, &receiver, |dm| {
                dm.receive = DmRule::Selected;
                dm.receive_from = vec![sender.clone()];
            });

            let send = |conn: &rusqlite::Connection, target, body| {
                threads::post_pot(conn, "alice", &sender, target, body, vec![], None)
            };
            let first = send(&conn, Target::Pot(&receiver), "First note").unwrap();
            let thread = &first.message.thread_id;
            let next = send(&conn, Target::Thread(thread), "Follow-up").unwrap();
            assert_eq!(next.woken, std::slice::from_ref(&receiver));
            let kind: String = conn
                .query_row(
                    "SELECT kind FROM pot_activity WHERE json_extract(refs_json,'$.message')=?1",
                    [&next.message.id],
                    |row| row.get(0),
                )
                .unwrap();
            assert_eq!(kind, "dm");
            let history = threads::messages(&conn, "alice", thread, None).unwrap();
            let wakes = queued(&conn, &receiver);
            assert_eq!((history.len(), wakes.len()), (2, 2));

            let change_state = |conn: &mut rusqlite::Connection, id, state| {
                let revision = read(conn, "alice", id).unwrap().revision;
                set_state(conn, "alice", id, revision, state).unwrap();
            };
            match revoke {
                Revoke::SendOff => edit_dm(&mut conn, &sender, |dm| {
                    dm.send = DmRule::Off;
                    dm.send_to.clear();
                }),
                Revoke::ReceiveOff => edit_dm(&mut conn, &receiver, |dm| {
                    dm.receive = DmRule::Off;
                    dm.receive_from.clear();
                }),
                Revoke::SendPeer => edit_dm(&mut conn, &sender, |dm| dm.send_to.clear()),
                Revoke::ReceivePeer => edit_dm(&mut conn, &receiver, |dm| dm.receive_from.clear()),
                Revoke::SenderPaused => change_state(&mut conn, &sender, PotState::Paused),
                Revoke::SenderArchived => change_state(&mut conn, &sender, PotState::Archived),
                Revoke::ReceiverArchived => change_state(&mut conn, &receiver, PotState::Archived),
            }
            for target in [Target::Pot(&receiver), Target::Thread(thread)] {
                let error = send(&conn, target, "New note").unwrap_err();
                assert_eq!(
                    (error.status, error.code),
                    (403, "dm_refused"),
                    "{revoke:?}"
                );
            }
            assert_eq!(
                threads::messages(&conn, "alice", thread, None).unwrap(),
                history
            );
            assert_eq!(queued(&conn, &receiver), wakes);
        }
    }
}

mod approvals {
    use super::super::threads;
    use super::*;
    use crate::pots::approvals::{self, Answer, ApprovalState, Decision, NewApproval, WorkStart};
    use crate::util::sha256_hex;

    fn ask() -> NewApproval {
        NewApproval {
            work_title: "Nightly release".into(),
            workspace_id: "node:repo".into(),
            instruction: "Read the release notes.".into(),
            provider: "oauth:openai-codex".into(),
            model: "claude-opus-5".into(),
            thinking: Some("high".into()),
            reason: "The release notes need a careful read".into(),
            estimate_micros: 2_000_000,
            remaining_micros: Some(20_000_000),
        }
    }

    fn allow() -> Answer {
        Answer {
            answer: Decision::AllowOnce,
            reason: None,
            instruction_digest: Some(sha256_hex(ask().instruction)),
        }
    }

    fn deny(reason: Option<&str>) -> Answer {
        Answer {
            answer: Decision::Deny,
            reason: reason.map(str::to_owned),
            instruction_digest: None,
        }
    }

    fn start(request: &NewApproval) -> WorkStart<'_> {
        WorkStart {
            workspace_id: &request.workspace_id,
            title: &request.work_title,
            instruction: &request.instruction,
            provider: &request.provider,
            model: &request.model,
            thinking: request.thinking.as_deref(),
        }
    }

    fn consume(
        conn: &mut rusqlite::Connection,
        owner: &str,
        approval: &str,
        pot: &str,
        work: WorkStart<'_>,
    ) -> crate::error::ApiResult<()> {
        let tx = conn.transaction()?;
        approvals::consume(&tx, owner, approval, pot, work)?;
        tx.commit()?;
        Ok(())
    }

    #[test]
    fn only_ask_work_models_need_an_approval() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        // A direct work model starts immediately; it is not an approval.
        let direct = NewApproval {
            model: "claude-fable-5".into(),
            ..ask()
        };
        let error = approvals::request(&conn, "alice", &pot.id, direct).unwrap_err();
        assert_eq!((error.status, error.code), (400, "invalid_input"));
        // Models outside the pot's work models are refused the same way.
        let mut main = ask();
        main.model = "gpt-5".into();
        main.provider = "work-openai".into();
        let error = approvals::request(&conn, "alice", &pot.id, main).unwrap_err();
        assert_eq!((error.status, error.code), (400, "invalid_input"));
        let mut unknown = ask();
        unknown.model = "claude-unknown".into();
        assert_eq!(
            approvals::request(&conn, "alice", &pot.id, unknown)
                .unwrap_err()
                .status,
            400
        );
        // An archived pot asks nothing.
        set_state(&mut conn, "alice", &pot.id, 1, PotState::Archived).unwrap();
        let error = approvals::request(&conn, "alice", &pot.id, ask()).unwrap_err();
        assert_eq!((error.status, error.code), (409, "pot_archived"));
    }

    #[test]
    fn allow_once_is_consumed_by_exactly_one_start() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let first = approvals::request(&conn, "alice", &pot.id, ask()).unwrap();
        assert_eq!(first.state, ApprovalState::Pending);
        assert_eq!(first.thinking.as_deref(), Some("high"));
        assert_eq!(first.estimate_micros, 2_000_000);
        assert_eq!(first.remaining_micros, Some(20_000_000));
        let answered = approvals::answer(&mut conn, "alice", &first.id, allow()).unwrap();
        assert_eq!(answered.state, ApprovalState::AllowedOnce);
        assert!(answered.answered_at.is_some());
        consume(&mut conn, "alice", &first.id, &pot.id, start(&ask())).unwrap();
        let used = approvals::read(&conn, "alice", &first.id).unwrap();
        assert_eq!(used.state, ApprovalState::Used);
        assert!(used.used_at.is_some());
        // The one start took the allow; a second is refused and needs a new one.
        assert_eq!(
            consume(&mut conn, "alice", &first.id, &pot.id, start(&ask()))
                .unwrap_err()
                .code,
            "already_answered"
        );
        let second = approvals::request(&conn, "alice", &pot.id, ask()).unwrap();
        assert_ne!(second.id, first.id);
        assert_eq!(
            approvals::list(&conn, "alice", Some(ApprovalState::Pending)).unwrap(),
            vec![second]
        );
    }

    #[test]
    fn an_allow_is_bound_to_its_owner_pot_and_entire_start() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let other = create(&mut conn, "alice", input("Researcher")).unwrap();
        let approval = approvals::request(&conn, "alice", &pot.id, ask()).unwrap();
        approvals::answer(&mut conn, "alice", &approval.id, allow()).unwrap();
        let request = ask();
        let mut take = |owner, pot, work| consume(&mut conn, owner, &approval.id, pot, work);
        for changed in [
            WorkStart {
                workspace_id: "node:other",
                ..start(&request)
            },
            WorkStart {
                title: "Daily release",
                ..start(&request)
            },
            WorkStart {
                instruction: "Read the changelog.",
                ..start(&request)
            },
            WorkStart {
                provider: "work-openai",
                ..start(&request)
            },
            WorkStart {
                model: "claude-fable-5",
                ..start(&request)
            },
            WorkStart {
                thinking: None,
                ..start(&request)
            },
        ] {
            assert_eq!(
                take("alice", &pot.id, changed).unwrap_err().code,
                "approval_mismatch"
            );
        }
        assert_eq!(
            take("alice", &other.id, start(&request)).unwrap_err().code,
            "approval_mismatch"
        );
        assert_eq!(
            take("bob", &pot.id, start(&request)).unwrap_err().status,
            404
        );
        assert_eq!(
            approvals::read(&conn, "alice", &approval.id).unwrap().state,
            ApprovalState::AllowedOnce
        );
        consume(&mut conn, "alice", &approval.id, &pot.id, start(&request)).unwrap();
    }

    #[test]
    fn expiry_retires_pending_and_allowed_approvals() {
        for by_revision in [false, true] {
            let db = db();
            let mut conn = db.lock();
            let pot = create(&mut conn, "alice", input("Tester")).unwrap();
            let pending = approvals::request(&conn, "alice", &pot.id, ask()).unwrap();
            let allowed = approvals::request(&conn, "alice", &pot.id, ask()).unwrap();
            approvals::answer(&mut conn, "alice", &allowed.id, allow()).unwrap();
            if by_revision {
                let paused =
                    set_state(&mut conn, "alice", &pot.id, pot.revision, PotState::Paused).unwrap();
                set_state(
                    &mut conn,
                    "alice",
                    &pot.id,
                    paused.revision,
                    PotState::Active,
                )
                .unwrap();
            } else {
                conn.execute(
                    "UPDATE model_approvals SET created_at=created_at-86400000",
                    [],
                )
                .unwrap();
            }
            assert!(
                approvals::list(&conn, "alice", Some(ApprovalState::Pending))
                    .unwrap()
                    .is_empty()
            );
            assert_eq!(
                approvals::list(&conn, "alice", Some(ApprovalState::Expired))
                    .unwrap()
                    .len(),
                2
            );
            assert_eq!(
                approvals::answer(&mut conn, "alice", &pending.id, allow())
                    .unwrap_err()
                    .code,
                "approval_expired"
            );
            assert_eq!(
                consume(&mut conn, "alice", &allowed.id, &pot.id, start(&ask()))
                    .unwrap_err()
                    .code,
                "approval_expired"
            );
        }
    }

    #[test]
    fn a_denied_approval_cannot_be_consumed() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let approval = approvals::request(&conn, "alice", &pot.id, ask()).unwrap();
        approvals::answer(&mut conn, "alice", &approval.id, deny(None)).unwrap();
        assert_eq!(
            consume(&mut conn, "alice", &approval.id, &pot.id, start(&ask()))
                .unwrap_err()
                .code,
            "already_answered"
        );
        assert_eq!(
            approvals::read(&conn, "alice", &approval.id).unwrap().state,
            ApprovalState::Denied
        );
    }

    #[test]
    fn a_denial_reason_is_a_system_message_and_every_answer_wakes_the_pot() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let thread = threads::direct(&conn, "alice", &pot.id).unwrap();
        let approval = approvals::request(&conn, "alice", &pot.id, ask()).unwrap();
        approvals::answer(
            &mut conn,
            "alice",
            &approval.id,
            deny(Some("Too expensive this month")),
        )
        .unwrap();
        let page = threads::messages(&conn, "alice", &thread.id, None).unwrap();
        // The request's card comes first, pointing at the approval.
        assert_eq!(
            page[0].card,
            Some(threads::Card::ModelApproval {
                approval_id: approval.id.clone()
            })
        );
        let notice = page.last().unwrap();
        assert_eq!((notice.seq, notice.author_kind.as_str()), (2, "system"));
        assert!(
            matches!(&notice.card, Some(threads::Card::Notice { code, pot_id, values })
                if code == "model_approval_denied"
                    && pot_id.as_deref() == Some(pot.id.as_str())
                    && values["reason"] == "Too expensive this month"),
            "{:?}",
            notice.card
        );
        assert_eq!(notice.author_id, None);
        assert!(notice.body.contains("Nightly release"), "{}", notice.body);
        assert!(
            notice.body.contains("Too expensive this month"),
            "{}",
            notice.body
        );
        let wake = |conn: &rusqlite::Connection| -> (String, String, serde_json::Value) {
            let (source, content, details): (String, String, String) = conn
                .query_row(
                    "SELECT source,content,details_json FROM pot_wakes WHERE pot_id=?1
                     ORDER BY rowid DESC LIMIT 1",
                    [&pot.id],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                )
                .unwrap();
            (source, content, serde_json::from_str(&details).unwrap())
        };
        let (source, content, details) = wake(&conn);
        assert_eq!(source, "approval");
        assert!(content.contains("Nightly release"), "{content}");
        assert!(content.contains("claude-opus-5"), "{content}");
        assert!(
            content.contains("denied, reason \"Too expensive this month\""),
            "{content}"
        );
        assert_eq!(details["approvalId"], approval.id.as_str());
        assert_eq!(details["state"], "denied");
        // A plain denial and an allow also wake the pot.
        let plain = approvals::request(&conn, "alice", &pot.id, ask()).unwrap();
        approvals::answer(&mut conn, "alice", &plain.id, deny(None)).unwrap();
        assert!(wake(&conn).1.contains("denied"));
        let allowed = approvals::request(&conn, "alice", &pot.id, ask()).unwrap();
        approvals::answer(&mut conn, "alice", &allowed.id, allow()).unwrap();
        let (source, content, details) = wake(&conn);
        assert_eq!(source, "approval");
        assert!(content.contains("allowed once"), "{content}");
        assert_eq!(details["approvalId"], allowed.id.as_str());
        assert_eq!(details["state"], "allowed_once");
        // Three request cards and the one reason; answers without text add
        // no messages.
        assert_eq!(
            threads::messages(&conn, "alice", &thread.id, None)
                .unwrap()
                .len(),
            4
        );
    }

    #[test]
    fn an_approval_is_answered_once_and_only_by_its_owner() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let approval = approvals::request(&conn, "alice", &pot.id, ask()).unwrap();
        approvals::answer(&mut conn, "alice", &approval.id, deny(None)).unwrap();
        let error = approvals::answer(&mut conn, "alice", &approval.id, allow()).unwrap_err();
        assert_eq!((error.status, error.code), (409, "already_answered"));
        // Another owner can neither see nor answer it.
        assert!(approvals::list(&conn, "bob", None).unwrap().is_empty());
        assert_eq!(
            approvals::read(&conn, "bob", &approval.id)
                .unwrap_err()
                .status,
            404
        );
        assert_eq!(
            approvals::answer(&mut conn, "bob", &approval.id, allow())
                .unwrap_err()
                .status,
            404
        );
        assert_eq!(
            approvals::request(&conn, "bob", &pot.id, ask())
                .unwrap_err()
                .status,
            404
        );
        assert_eq!(
            approvals::answer(&mut conn, "alice", "appr-missing", allow())
                .unwrap_err()
                .status,
            404
        );
    }

    #[test]
    fn pending_approvals_are_capped_and_listed_newest_first() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let mut ids = Vec::new();
        for _ in 0..approvals::MAX_PENDING {
            ids.push(
                approvals::request(&conn, "alice", &pot.id, ask())
                    .unwrap()
                    .id,
            );
        }
        let error = approvals::request(&conn, "alice", &pot.id, ask()).unwrap_err();
        assert_eq!((error.status, error.code), (409, "limit_reached"));
        let pending = approvals::list(&conn, "alice", Some(ApprovalState::Pending)).unwrap();
        assert_eq!(
            pending.iter().map(|a| a.id.as_str()).collect::<Vec<_>>(),
            ids.iter().rev().map(String::as_str).collect::<Vec<_>>()
        );
        // Answering frees a slot.
        approvals::answer(&mut conn, "alice", &ids[0], deny(None)).unwrap();
        approvals::request(&conn, "alice", &pot.id, ask()).unwrap();
    }

    mod http {
        use super::*;
        use crate::test_support::{app_with_models, call};
        use serde_json::Value;
        use std::sync::Arc;
        use std::sync::atomic::{AtomicBool, Ordering};

        fn app() -> (crate::app::AppState, tempfile::TempDir) {
            let (app, dir) = app_with_models(json!({
                "oauth:openai-codex": { "api": "anthropic-messages", "baseUrl": "https://api.anthropic.com",
                    "models": [{ "id": "claude-fable-5" }, { "id": "claude-opus-5" }] },
                "work-openai": { "api": "openai-responses", "baseUrl": "https://api.openai.com/v1",
                    "apiKey": "k", "models": [{ "id": "gpt-5" }] }
            }));
            super::db_setup(&app.db.lock());
            (app, dir)
        }

        async fn create_pot(app: &crate::app::AppState) -> String {
            let mut body = serde_json::to_value(input("Tester")).unwrap();
            body["confirmCombination"] = json!(true);
            let (status, created) =
                call(app, "POST", "/api/pots", Some("alice"), None, Some(body)).await;
            assert_eq!(status, 201, "{created}");
            created["pot"]["id"].as_str().unwrap().to_owned()
        }

        #[tokio::test]
        async fn a_model_approval_pushes_its_target_and_category() {
            use crate::push::tests::{Subscriber, input, push_service};
            let (app, _dir) = app();
            let pot = create_pot(&app).await;
            app.slots.set(Arc::new(crate::push::Push::new(
                app.db.clone(),
                crate::push::generate_vapid_keys(),
                "mailto:ops@example.com".into(),
                true,
            )));
            let (url, service) = push_service().await;
            let phone = Subscriber::new();
            app.slots
                .get::<crate::push::Push>()
                .unwrap()
                .subscribe(
                    "alice",
                    &input(&format!("{url}/p"), phone.keys(), "unifiedpush", None),
                    None,
                )
                .unwrap();
            let approval = app.request_approval("alice", &pot, ask()).unwrap();
            for _ in 0..100 {
                if !service.lock().unwrap().received.is_empty() {
                    break;
                }
                tokio::time::sleep(std::time::Duration::from_millis(20)).await;
            }
            let pushed = phone.read(&service.lock().unwrap().received[0].2);
            assert_eq!(pushed["category"], "needs_you");
            assert_eq!(pushed["target"], json!({ "approvalId": approval.id }));
            assert_eq!(pushed["title"], "Tester asks to use a model");
            // The model and the work are the pot's request: the card shows
            // them, the push does not.
            assert_eq!(pushed["body"], crate::push::text::APPROVAL_BODY);
            let wire = pushed.to_string();
            assert!(!wire.contains("Nightly release") && !wire.contains("claude-opus-5"));
            assert_eq!(
                pushed["text"],
                json!({ "key": "potApproval", "args": { "pot": "Tester" } })
            );
        }

        #[tokio::test]
        async fn approvals_are_listed_and_answered_over_http() {
            let (app, _dir) = app();
            let pot = create_pot(&app).await;
            let fired = Arc::new(AtomicBool::new(false));
            let flag = fired.clone();
            let _hint = app.hints.approvals.add(
                "alice".into(),
                Arc::new(move || flag.store(true, Ordering::SeqCst)),
            );
            let approval = app.request_approval("alice", &pot, ask()).unwrap();
            assert!(fired.swap(false, Ordering::SeqCst), "request hints");
            let path = "/api/model-approvals?state=pending";
            let (status, listed) = call(&app, "GET", path, Some("alice"), None, None).await;
            assert_eq!(status, 200, "{listed}");
            assert_eq!(listed["approvals"][0]["id"], approval.id.as_str());
            assert_eq!(listed["approvals"][0]["model"], "claude-opus-5");
            assert_eq!(listed["approvals"][0]["estimateMicros"], 2_000_000);
            assert!(listed["approvals"][0].get("instruction").is_none());
            assert!(listed["approvals"][0].get("instructionDigest").is_none());
            let one = format!("/api/model-approvals/{}", approval.id);
            let (status, read) = call(&app, "GET", &one, Some("alice"), None, None).await;
            assert_eq!(
                (status, read["approval"]["id"].as_str()),
                (200, Some(approval.id.as_str()))
            );
            assert_eq!(read["approval"]["instruction"], ask().instruction);
            assert_eq!(
                read["approval"]["instructionDigest"],
                sha256_hex(ask().instruction)
            );
            assert_eq!(
                call(&app, "GET", &one, Some("bob"), None, None).await.0,
                404
            );
            assert_eq!(
                call(
                    &app,
                    "GET",
                    "/api/model-approvals?state=unknown",
                    Some("alice"),
                    None,
                    None
                )
                .await
                .0,
                400
            );
            assert!(
                call(&app, "GET", "/api/model-approvals", Some("bob"), None, None)
                    .await
                    .1["approvals"]
                    .as_array()
                    .unwrap()
                    .is_empty()
            );

            let answer = format!("/api/model-approvals/{}/answer", approval.id);
            for body in [
                json!({ "answer": "allow_once" }),
                json!({ "answer": "allow_once", "instructionDigest": "other" }),
            ] {
                let (status, error) =
                    call(&app, "POST", &answer, Some("alice"), None, Some(body)).await;
                assert_eq!(
                    (status, error["error"]["code"].as_str()),
                    (400, Some("approval_review_required"))
                );
            }
            // Unknown fields and a reason with allow_once are refused.
            assert_eq!(
                call(
                    &app,
                    "POST",
                    &answer,
                    Some("alice"),
                    None,
                    Some(json!({ "answer": "deny", "approval": "x" }))
                )
                .await
                .0,
                400
            );
            assert_eq!(
                call(
                    &app,
                    "POST",
                    &answer,
                    Some("alice"),
                    None,
                    Some(json!({ "answer": "allow_once", "reason": "why not" }))
                )
                .await
                .0,
                400
            );
            assert_eq!(
                call(
                    &app,
                    "POST",
                    &answer,
                    Some("bob"),
                    None,
                    Some(json!({ "answer": "deny" }))
                )
                .await
                .0,
                404
            );

            let (status, answered) = call(
                &app,
                "POST",
                &answer,
                Some("alice"),
                None,
                Some(json!({ "answer": "deny", "reason": "Not this month" })),
            )
            .await;
            assert_eq!(status, 200, "{answered}");
            assert_eq!(answered["approval"]["state"], "denied");
            assert_eq!(answered["approval"]["denyReason"], "Not this month");
            assert!(fired.swap(false, Ordering::SeqCst), "answer hints");
            // Answering twice is a conflict.
            let (status, error) = call(
                &app,
                "POST",
                &answer,
                Some("alice"),
                None,
                Some(json!({ "answer": "allow_once" })),
            )
            .await;
            assert_eq!(
                (status, error["error"]["code"].as_str()),
                (409, Some("already_answered"))
            );
            let (_, pending) = call(&app, "GET", path, Some("alice"), None, None).await;
            assert_eq!(pending["approvals"], Value::Array(Vec::new()));
            let (_, denied) = call(
                &app,
                "GET",
                "/api/model-approvals?state=denied",
                Some("alice"),
                None,
                None,
            )
            .await;
            assert_eq!(denied["approvals"].as_array().unwrap().len(), 1);
            // The denial reason is a system message in the pot's thread.
            let (_, thread) = call(
                &app,
                "GET",
                &format!("/api/pots/{pot}/thread"),
                Some("alice"),
                None,
                None,
            )
            .await;
            let (_, page) = call(
                &app,
                "GET",
                &format!(
                    "/api/threads/{}/messages",
                    thread["thread"]["id"].as_str().unwrap()
                ),
                Some("alice"),
                None,
                None,
            )
            .await;
            assert_eq!(page["messages"][0]["card"]["kind"], "model_approval");
            assert_eq!(page["messages"][1]["authorKind"], "system");
            assert!(
                page["messages"][1]["body"]
                    .as_str()
                    .unwrap()
                    .contains("Not this month")
            );
        }
    }
}

mod activity {
    use super::super::activity::{self, Entry, Kind};
    use super::super::threads::{self, Target};
    use super::*;

    fn rows(
        conn: &rusqlite::Connection,
        owner: &str,
    ) -> Vec<(Option<String>, String, String, String)> {
        conn.prepare("SELECT pot_id, pot_name, kind, summary FROM pot_activity WHERE owner_user=?1 ORDER BY rowid")
            .unwrap()
            .query_map([owner], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    }

    #[test]
    fn lifecycle_changes_and_pot_messages_are_logged() {
        let db = db();
        let mut conn = db.lock();
        let mut a = input("Tester");
        a.permissions.dm.receive = DmRule::All;
        let a = create(&mut conn, "alice", a).unwrap();
        let mut b = input("Helper");
        b.permissions.dm.receive = DmRule::All;
        let b = create(&mut conn, "alice", b).unwrap();
        let mut profile = a.input.profile.clone();
        profile.personality = "Warmer.".into();
        update(
            &mut conn,
            "alice",
            &a.id,
            PotPatch {
                revision: 1,
                profile: Some(profile),
                ..PotPatch::default()
            },
        )
        .unwrap();
        set_state(&mut conn, "alice", &a.id, 2, PotState::Paused).unwrap();
        set_state(&mut conn, "alice", &a.id, 3, PotState::Archived).unwrap();
        set_state(&mut conn, "alice", &a.id, 4, PotState::Paused).unwrap();
        threads::post_pot(
            &conn,
            "alice",
            &b.id,
            Target::Pot(&a.id),
            "Ping\nmore",
            vec![],
            Some("root"),
        )
        .unwrap();
        let kinds: Vec<(String, String)> = rows(&conn, "alice")
            .into_iter()
            .map(|(_, name, kind, _)| (name, kind))
            .collect();
        let expected = [
            ("Tester", "created"),
            ("Helper", "created"),
            ("Tester", "updated"),
            ("Tester", "paused"),
            ("Tester", "archived"),
            ("Tester", "restored"),
            ("Helper", "dm"),
        ];
        assert_eq!(kinds, expected.map(|(n, k)| (n.to_owned(), k.to_owned())));
        let all = rows(&conn, "alice");
        assert_eq!(all[2].3, "The user changed: profile");
        assert_eq!(all[6].3, "Message to Tester: Ping");
        let root: String = conn
            .query_row(
                "SELECT causal_root FROM pot_activity WHERE kind='dm'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(root, "root");
        assert!(rows(&conn, "bob").is_empty());
    }

    #[test]
    fn activity_is_filtered_paged_and_expires_with_the_owners_retention() {
        let db = db();
        let mut conn = db.lock();
        let a = create(&mut conn, "alice", input("Tester")).unwrap();
        let b = create(&mut conn, "alice", input("Helper")).unwrap();
        for i in 0..5 {
            activity::log(
                &conn,
                "alice",
                &a.id,
                Entry::new(
                    Kind::Review,
                    crate::pots::activity_text::Text::Plain(format!("review {i}")),
                ),
            )
            .unwrap();
        }
        let query = |q: activity::Query| activity::list(&conn, "alice", &q);
        let all = query(activity::Query::default()).unwrap();
        assert_eq!(all.activity.len(), 7);
        assert_eq!(all.activity[0].summary, "review 4", "newest first");
        assert!(all.next_before.is_none());
        let only_b = query(activity::Query {
            pot_id: Some(b.id.clone()),
            ..Default::default()
        })
        .unwrap();
        assert_eq!(only_b.activity.len(), 1);
        let created = query(activity::Query {
            kind: Some("created, dm".into()),
            ..Default::default()
        })
        .unwrap();
        assert_eq!(created.activity.len(), 2);
        assert_eq!(
            query(activity::Query {
                kind: Some("nonsense".into()),
                ..Default::default()
            })
            .unwrap_err()
            .status,
            400
        );
        assert_eq!(
            query(activity::Query {
                limit: Some(0),
                ..Default::default()
            })
            .unwrap_err()
            .status,
            400
        );
        // Pages of three walk every row once.
        let mut seen = Vec::new();
        let mut before = None;
        loop {
            let page = query(activity::Query {
                limit: Some(3),
                before: before.clone(),
                ..Default::default()
            })
            .unwrap();
            seen.extend(page.activity.iter().map(|a| a.id.clone()));
            match page.next_before {
                Some(next) => before = Some(next),
                None => break,
            }
        }
        assert_eq!(
            seen,
            all.activity
                .iter()
                .map(|a| a.id.clone())
                .collect::<Vec<_>>()
        );
        assert_eq!(
            query(activity::Query {
                before: Some("act_unknown".into()),
                ..Default::default()
            })
            .unwrap_err()
            .status,
            400
        );
        assert!(
            activity::list(&conn, "bob", &activity::Query::default())
                .unwrap()
                .activity
                .is_empty()
        );

        // Retention: the default 90 days, or the owner's own setting.
        let day = 86_400_000;
        let now = crate::util::now_ms();
        conn.execute(
            "UPDATE pot_activity SET at=?1 WHERE summary='review 0'",
            [now - 91 * day],
        )
        .unwrap();
        conn.execute(
            "UPDATE pot_activity SET at=?1 WHERE summary='review 1'",
            [now - 10 * day],
        )
        .unwrap();
        assert_eq!(activity::sweep(&conn, now).unwrap(), 1);
        let mut settings = settings(&conn, "alice").unwrap();
        settings.activity_retention_days = 7;
        update_settings(&mut conn, "alice", settings).unwrap();
        assert_eq!(activity::sweep(&conn, now).unwrap(), 1);
        let left = activity::list(&conn, "alice", &activity::Query::default()).unwrap();
        assert_eq!(left.activity.len(), 5);
    }

    #[test]
    fn a_pots_view_shows_its_threads_and_what_it_sent() {
        let db = db();
        let mut conn = db.lock();
        let mut a = input("Tester");
        a.permissions.dm.receive = DmRule::All;
        let a = create(&mut conn, "alice", a).unwrap();
        let mut b = input("Helper");
        b.permissions.dm.receive = DmRule::Off;
        let b = create(&mut conn, "alice", b).unwrap();
        let c = create(&mut conn, "alice", input("Bystander")).unwrap();
        threads::direct(&conn, "alice", &c.id).unwrap();
        for i in 0..3 {
            threads::post_pot(
                &conn,
                "alice",
                &b.id,
                Target::Pot(&a.id),
                &format!("note {i}"),
                vec![],
                None,
            )
            .unwrap();
        }
        let view = super::super::view::view(&conn, "alice", &b.id, None).unwrap();
        assert_eq!(view.threads.len(), 1, "only the threads it is in");
        assert_eq!(
            view.sent
                .iter()
                .map(|m| m.body.as_str())
                .collect::<Vec<_>>(),
            ["note 2", "note 1", "note 0"]
        );
        assert!(
            super::super::view::view(&conn, "alice", &a.id, None)
                .unwrap()
                .sent
                .is_empty()
        );
        assert_eq!(
            super::super::view::view(&conn, "bob", &b.id, None)
                .unwrap_err()
                .status,
            404
        );
        // A DM refused by the receiver's rules is refused and logged.
        assert_eq!(
            threads::post_pot(
                &conn,
                "alice",
                &a.id,
                Target::Pot(&b.id),
                "hi",
                vec![],
                None
            )
            .unwrap_err()
            .code,
            "dm_refused"
        );
        let refused = activity::list(
            &conn,
            "alice",
            &activity::Query {
                pot_id: Some(a.id.clone()),
                kind: Some("refused".into()),
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(
            refused.activity[0].summary,
            "Message to Helper refused: the receiver's message rules do not allow it"
        );
    }

    #[test]
    fn updates_of_pirc_are_merged_by_time_and_paged_with_the_pots_rows() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        conn.execute("DELETE FROM pot_activity", []).unwrap();
        // Two pot rows and two updates share a time.
        for (i, at) in [10, 20, 20, 30].into_iter().enumerate() {
            activity::log(
                &conn,
                "alice",
                &pot.id,
                Entry::new(
                    Kind::Review,
                    crate::pots::activity_text::Text::Plain(format!("pot {i}")),
                ),
            )
            .unwrap();
            conn.execute(
                "UPDATE pot_activity SET at=?1 WHERE summary=?2",
                rusqlite::params![at, format!("pot {i}")],
            )
            .unwrap();
        }
        for (plan, owner, at) in [("a", "alice", 20), ("b", "alice", 20), ("c", "bob", 25)] {
            conn.execute(
                "INSERT INTO update_activity(id,owner_user,plan_id,at,outcome,version,other_version)
                 VALUES(?1,?2,?1,?3,'updated',?1,'0')",
                rusqlite::params![plan, owner, at],
            )
            .unwrap();
        }
        let query = |q: activity::Query| activity::list(&conn, "alice", &q);
        let with_updates = |q: activity::Query| activity::Query {
            include_updates: Some("1".to_owned()),
            ..q
        };
        let named = |page: &activity::Page| -> Vec<String> {
            page.activity
                .iter()
                .map(|a| match a.kind.as_str() {
                    "update" => a.text.as_ref().unwrap()["args"]["version"]
                        .as_str()
                        .unwrap()
                        .to_owned(),
                    _ => a.summary.clone(),
                })
                .collect()
        };
        let all = ["pot 3", "b", "a", "pot 2", "pot 1", "pot 0"];
        let page = query(with_updates(activity::Query::default())).unwrap();
        assert_eq!(named(&page), all);
        // One row at a time, so every cursor is passed, from either table.
        let mut paged = Vec::new();
        let mut before = None;
        loop {
            let page = query(with_updates(activity::Query {
                before,
                limit: Some(1),
                ..Default::default()
            }))
            .unwrap();
            paged.extend(named(&page));
            before = page.next_before;
            if before.is_none() {
                break;
            }
        }
        assert_eq!(paged, all);
        let range = query(with_updates(activity::Query {
            since: Some(20),
            until: Some(30),
            ..Default::default()
        }))
        .unwrap();
        assert_eq!(named(&range), ["b", "a", "pot 2", "pot 1"]);
        let kind = |kinds: &str| activity::Query {
            kind: Some(kinds.to_owned()),
            ..Default::default()
        };
        let only = query(with_updates(kind("update"))).unwrap();
        assert_eq!(named(&only), ["b", "a"]);
        let others = query(with_updates(kind("review"))).unwrap();
        assert_eq!(others.activity.len(), 4);
        // A filter on a pot leaves them out, as does not asking.
        let of_pot = query(with_updates(activity::Query {
            pot_id: Some(pot.id.clone()),
            ..Default::default()
        }))
        .unwrap();
        assert_eq!(of_pot.activity.len(), 4);
        assert_eq!(query(activity::Query::default()).unwrap().activity.len(), 4);
        assert!(query(kind("update")).is_err());
        assert!(
            query(activity::Query {
                before: Some("a".to_owned()),
                ..Default::default()
            })
            .is_err()
        );
        assert!(
            query(activity::Query {
                include_updates: Some("true".to_owned()),
                ..Default::default()
            })
            .is_err()
        );
        // The owner's retention removes these rows too.
        activity::sweep(&conn, 91 * 86_400_000).unwrap();
        let left = query(with_updates(activity::Query::default())).unwrap();
        assert!(left.activity.is_empty());
    }

    #[test]
    fn a_row_says_its_summary_as_a_key_and_values_beside_the_english_sentence() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let note = "é".repeat(1000);
        activity::log(
            &conn,
            "alice",
            &pot.id,
            Entry::new(
                Kind::Refused,
                crate::pots::activity_text::Text::ReminderMissed { note },
            ),
        )
        .unwrap();
        let page = activity::list(&conn, "alice", &activity::Query::default()).unwrap();
        let [missed, created] = &page.activity[..] else {
            panic!("two rows: {page:?}");
        };
        let sent = serde_json::to_value(created).unwrap();
        assert_eq!(sent["summary"], "Tester was created");
        assert_eq!(
            sent["text"],
            json!({ "key": "created", "args": { "name": "Tester" } })
        );
        // A long value is cut as the summary is.
        let note = missed.text.as_ref().unwrap()["args"]["note"]
            .as_str()
            .unwrap();
        assert_eq!(note.chars().count(), activity::MAX_SUMMARY);
        // A row written before the words has its sentence only.
        conn.execute("UPDATE pot_activity SET text_json=NULL", [])
            .unwrap();
        let page = activity::list(&conn, "alice", &activity::Query::default()).unwrap();
        let sent = serde_json::to_value(&page.activity[1]).unwrap();
        assert_eq!(sent["summary"], "Tester was created");
        assert!(sent.get("text").is_none());
    }

    #[test]
    fn a_row_keeps_the_pots_name_after_it_is_gone_and_summaries_are_bounded() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        activity::log(
            &conn,
            "alice",
            &pot.id,
            Entry::new(
                Kind::Review,
                crate::pots::activity_text::Text::Plain("é".repeat(1000)),
            ),
        )
        .unwrap();
        assert_eq!(
            rows(&conn, "alice")[1].3.chars().count(),
            activity::MAX_SUMMARY
        );
        assert_eq!(
            activity::log(
                &conn,
                "alice",
                &pot.id,
                Entry::new(
                    Kind::Review,
                    crate::pots::activity_text::Text::Plain("  ".to_owned())
                )
            )
            .unwrap_err()
            .status,
            400
        );
        // Another owner's pot cannot be logged against.
        assert_eq!(
            activity::log(
                &conn,
                "bob",
                &pot.id,
                Entry::new(
                    Kind::Review,
                    crate::pots::activity_text::Text::Plain("x".to_owned())
                )
            )
            .unwrap_err()
            .status,
            404
        );
        conn.execute("DELETE FROM pots WHERE id=?1", [&pot.id])
            .unwrap();
        let left = rows(&conn, "alice");
        assert_eq!(left.len(), 2);
        assert!(
            left.iter()
                .all(|(id, name, _, _)| id.is_none() && name == "Tester")
        );
    }
}

mod work {
    use super::super::work;
    use crate::db::Store;
    use crate::nodes::ConnectedNode;
    use crate::pots::approvals::{self, Answer, Decision};
    use crate::test_support::app_with_models;
    use crate::util::now_ms;
    use pirc_protocol::{HttpMethod, ModeId, NodeHttpRequest, NodeHttpResponse};
    use serde_json::{Value, json};
    use std::sync::{Arc, Mutex};

    #[derive(Default)]
    pub(super) struct Fake {
        delivered: Mutex<Vec<Value>>,
        sessions: Mutex<u32>,
        creation_uncertain: Mutex<bool>,
        /// The bodies of the session creations the Gateway sent.
        creations: Mutex<Vec<Value>>,
        /// How the next deliveries end: "ok", "refuse" or "lose".
        delivery: Mutex<&'static str>,
        answered: Mutex<bool>,
    }

    fn node() -> ConnectedNode {
        ConnectedNode {
            updater: None,
            host: None,
            id: "node".into(),
            role: pirc_protocol::NodeRole::Node,
            modes: vec![ModeId::new("directory").unwrap()],
            workspaces: vec![pirc_protocol::RegisteredWorkspace {
                checkpoint_private: false,
                id: "repo".into(),
                display_name: "Repo".into(),
                mode: ModeId::new("directory").unwrap(),
                roles: None,
                repo: None,
                ledger_key: None,
            }],
            connected_at: now_ms(),
            last_seen_at: now_ms(),
            added: Default::default(),
        }
    }

    fn respond(
        fake: &Fake,
        request: &NodeHttpRequest,
    ) -> crate::error::ApiResult<NodeHttpResponse> {
        let ok = |status, body: Value| {
            Ok(NodeHttpResponse {
                status,
                body: Some(body),
            })
        };
        let url = request.url.as_str();
        match request.method {
            HttpMethod::Post if url == "/api/session-creations/internal" => {
                fake.creations
                    .lock()
                    .unwrap()
                    .push(request.payload.clone().unwrap_or_default());
                let mut n = fake.sessions.lock().unwrap();
                *n += 1;
                if *fake.creation_uncertain.lock().unwrap() {
                    return Err(crate::error::ApiError::new(
                        504,
                        "node_timeout",
                        "Session creation was not acknowledged",
                    ));
                }
                ok(201, json!({ "session": { "id": format!("remote-{n}") } }))
            }
            HttpMethod::Patch => ok(200, json!({})),
            HttpMethod::Post if url.ends_with("/deliver") => match *fake.delivery.lock().unwrap() {
                "refuse" => ok(409, json!({ "error": { "message": "busy" } })),
                "lose" => {
                    fake.delivered
                        .lock()
                        .unwrap()
                        .push(request.payload.clone().unwrap());
                    Err(crate::error::ApiError::new(
                        504,
                        "node_timeout",
                        "Node request timed out",
                    ))
                }
                _ => {
                    fake.delivered
                        .lock()
                        .unwrap()
                        .push(request.payload.clone().unwrap());
                    ok(202, json!({ "delivered": true }))
                }
            },
            HttpMethod::Get
                if url
                    .split('?')
                    .next()
                    .is_some_and(|path| path.ends_with("/snapshot")) =>
            {
                let mut history: Vec<Value> = fake
                    .delivered
                    .lock()
                    .unwrap()
                    .iter()
                    .map(|m| json!({ "role": "custom", "customType": m["customType"], "content": m["content"], "details": m["details"] }))
                    .collect();
                let answered = *fake.answered.lock().unwrap();
                if answered {
                    history.push(json!({ "role": "assistant", "content": [{ "type": "text", "text": "Fixed the build." }] }));
                }
                ok(
                    200,
                    json!({ "history": history, "interactions": [],
                    "run": { "status": if answered { "succeeded" } else { "running" }, "createdAt": 1 } }),
                )
            }
            _ => panic!("unexpected Node request {:?} {url}", request.method),
        }
    }

    fn setup() -> (crate::app::AppState, tempfile::TempDir, Arc<Fake>) {
        let (app, dir) = app_with_models(json!({}));
        super::db_setup(&app.db.lock());
        let fake = Arc::new(Fake::default());
        *fake.delivery.lock().unwrap() = "ok";
        let handler = fake.clone();
        app.nodes
            .set_test_node(node(), move |request| respond(&handler, &request));
        (app, dir, fake)
    }

    fn pot(app: &crate::app::AppState, edit: impl FnOnce(&mut super::PotInput)) -> String {
        let mut input = super::input("Tester");
        edit(&mut input);
        super::create(&mut app.db.lock(), "alice", input)
            .unwrap()
            .id
    }

    pub(super) fn setup_for_dispatch() -> (crate::app::AppState, tempfile::TempDir, Arc<Fake>) {
        setup()
    }

    pub(super) fn pot_for_dispatch(app: &crate::app::AppState, name: &str) -> String {
        super::create(&mut app.db.lock(), "alice", super::input(name))
            .unwrap()
            .id
    }

    impl Fake {
        pub(super) fn sessions_started(&self) -> std::sync::MutexGuard<'_, u32> {
            self.sessions.lock().unwrap()
        }

        /// The messages delivered into work sessions, oldest first.
        pub(super) fn delivered(&self) -> Vec<Value> {
            self.delivered.lock().unwrap().clone()
        }

        /// The work's run ends with an answer.
        pub(super) fn answer(&self) {
            *self.answered.lock().unwrap() = true;
        }
    }

    fn open(model: Option<&str>, approval: Option<&str>) -> work::Open {
        serde_json::from_value(json!({
            "workspaceId": "node:repo", "title": "Fix CI", "instruction": "Make the build green.",
            "provider": model.map(|_| "oauth:openai-codex"), "model": model, "approvalId": approval,
            "reason": "Hard bug",
        }))
        .unwrap()
    }

    fn activity_kinds(app: &crate::app::AppState) -> Vec<String> {
        let conn = app.db.lock();
        conn.prepare("SELECT kind FROM pot_activity ORDER BY rowid")
            .unwrap()
            .query_map([], |r| r.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    }

    #[tokio::test]
    async fn work_on_the_removed_sign_in_is_refused_rather_than_moved() {
        let (app, _dir, fake) = setup();
        let pot = pot(&app, |input| {
            input.models.work_models[0].provider = "oauth:anthropic".into();
        });
        // Naming none would take the first direct one, which is the removed
        // one; no other is taken instead.
        let error = work::open(&app, "alice", &pot, open(None, None))
            .await
            .unwrap_err();
        assert_eq!(error.message, pirc_protocol::REMOVED_SIGN_IN_MESSAGE);
        assert_eq!(*fake.sessions_started(), 0);
    }

    #[tokio::test]
    async fn a_pot_opens_work_with_a_direct_model_and_its_instruction_is_from_it() {
        let (app, _dir, fake) = setup();
        let pot = pot(&app, |_| {});
        let opened = work::open(&app, "alice", &pot, open(None, None))
            .await
            .unwrap();
        assert_eq!(opened["state"], "started");
        assert_eq!(opened["instruction"]["delivery"], "delivered");
        let delivered = fake.delivered.lock().unwrap()[0].clone();
        assert_eq!(delivered["customType"], "pot-instruction");
        // The model is not sent with the instruction: the work's agent
        // gets it from its claim, and runs the instruction only then.
        assert!(delivered.get("model").is_none() && delivered.get("thinking").is_none());
        let instruction = delivered["details"]["instructionId"].as_str().unwrap();
        assert_eq!(opened["instruction"]["instructionId"], instruction);
        let (status, claimed) = crate::agent_ops::run(
            &app,
            "node",
            "remote-1",
            "gate.instruction",
            json!({ "instructionId": instruction }),
        )
        .await;
        assert_eq!(status, 200, "{claimed}");
        assert_eq!(
            claimed["result"]["model"],
            json!({ "provider": "oauth:openai-codex", "id": "claude-fable-5" })
        );
        assert!(
            delivered["content"]
                .as_str()
                .unwrap()
                .starts_with("Instruction from Tester, a pot")
        );
        assert_eq!(delivered["details"]["potId"], pot.as_str());
        assert_eq!(delivered["details"]["origin"], "pot");
        // The Node is told whose work it is when the session is created,
        // so its browser never uses the workspace's profile (P49).
        assert_eq!(
            *fake.creations.lock().unwrap(),
            [json!({ "workspaceId": "repo", "potId": pot })]
        );
        let session = opened["work"]["sessionId"].as_str().unwrap().to_owned();
        assert_eq!(
            app.db.lock().get_session(&session).unwrap().workspace_id,
            "node:repo"
        );
        assert_eq!(
            activity_kinds(&app)[1..],
            ["work_opened", "work_instruction"]
        );
        let thread = crate::pots::threads::direct(&app.db.lock(), "alice", &pot).unwrap();
        let cards =
            crate::pots::threads::messages(&app.db.lock(), "alice", &thread.id, None).unwrap();
        let work_id = opened["work"]["id"].as_str().unwrap();
        assert_eq!(
            cards[0].card,
            Some(crate::pots::threads::Card::Work {
                work_id: work_id.to_owned(),
                session_id: session.clone(),
            })
        );
        assert_eq!(
            work::read(&app.db.lock(), "alice", work_id)
                .unwrap()
                .session_id,
            session
        );
        assert_eq!(
            work::read(&app.db.lock(), "bob", work_id)
                .unwrap_err()
                .status,
            404
        );
        // Status follows the last instruction to its answer.
        let status = work::status(&app, "alice", &pot, &session, 0)
            .await
            .unwrap();
        assert_eq!(status["run"], "working");
        *fake.answered.lock().unwrap() = true;
        let status = work::status(&app, "alice", &pot, &session, 0)
            .await
            .unwrap();
        assert_eq!(
            (status["run"].as_str(), status["answer"].as_str()),
            (Some("over"), Some("Fixed the build."))
        );
        assert_eq!(
            work::list(&app.db.lock(), "alice", Some(&pot))
                .unwrap()
                .len(),
            1
        );
        assert!(work::list(&app.db.lock(), "bob", None).unwrap().is_empty());
    }

    #[tokio::test]
    async fn an_ask_model_starts_only_after_allow_once_and_only_once() {
        let (app, _dir, fake) = setup();
        let pot = pot(&app, |_| {});
        let first = work::open(&app, "alice", &pot, open(Some("claude-opus-5"), None))
            .await
            .unwrap();
        assert_eq!(first["state"], "awaiting_approval");
        // The card says what the pot has left of its money limit.
        let remaining: Option<i64> = app
            .db
            .lock()
            .query_row("SELECT remaining_micros FROM model_approvals", [], |r| {
                r.get(0)
            })
            .unwrap();
        assert_eq!(remaining, Some(20_000_000));
        assert_eq!(*fake.sessions.lock().unwrap(), 0, "nothing started");
        let approval = first["approvalId"].as_str().unwrap().to_owned();
        // Not yet allowed: refused.
        assert_eq!(
            work::open(
                &app,
                "alice",
                &pot,
                open(Some("claude-opus-5"), Some(&approval))
            )
            .await
            .unwrap_err()
            .status,
            409
        );
        approvals::answer(
            &mut app.db.lock(),
            "alice",
            &approval,
            Answer {
                answer: Decision::AllowOnce,
                reason: None,
                instruction_digest: Some(crate::util::sha256_hex("Make the build green.")),
            },
        )
        .unwrap();
        let mut changed = open(Some("claude-opus-5"), Some(&approval));
        changed.instruction = "Check the changelog instead.".into();
        assert_eq!(
            work::open(&app, "alice", &pot, changed)
                .await
                .unwrap_err()
                .code,
            "approval_mismatch"
        );
        assert_eq!(*fake.sessions.lock().unwrap(), 0);
        let started = work::open(
            &app,
            "alice",
            &pot,
            open(Some("claude-opus-5"), Some(&approval)),
        )
        .await
        .unwrap();
        assert_eq!(started["state"], "started");
        assert!(fake.delivered.lock().unwrap()[0].get("model").is_none());
        let instruction = started["instruction"]["instructionId"].as_str().unwrap();
        let (status, claimed) = crate::agent_ops::run(
            &app,
            "node",
            "remote-1",
            "gate.instruction",
            json!({ "instructionId": instruction }),
        )
        .await;
        assert_eq!(status, 200, "{claimed}");
        assert_eq!(claimed["result"]["model"]["id"], "claude-opus-5");
        let again = work::open(
            &app,
            "alice",
            &pot,
            open(Some("claude-opus-5"), Some(&approval)),
        )
        .await
        .unwrap_err();
        assert_eq!(again.status, 409, "a second start needs a new approval");
        assert_eq!(*fake.sessions.lock().unwrap(), 1);
    }

    #[tokio::test]
    async fn an_unconfirmed_session_creation_does_not_reuse_approval() {
        let (app, _dir, fake) = setup();
        let pot = pot(&app, |_| {});
        let requested = work::open(&app, "alice", &pot, open(Some("claude-opus-5"), None))
            .await
            .unwrap();
        let id = requested["approvalId"].as_str().unwrap();
        approvals::answer(
            &mut app.db.lock(),
            "alice",
            id,
            Answer {
                answer: Decision::AllowOnce,
                reason: None,
                instruction_digest: Some(crate::util::sha256_hex("Make the build green.")),
            },
        )
        .unwrap();
        *fake.creation_uncertain.lock().unwrap() = true;
        for expected in ["node_unavailable", "already_answered"] {
            assert_eq!(
                work::open(&app, "alice", &pot, open(Some("claude-opus-5"), Some(id)))
                    .await
                    .unwrap_err()
                    .code,
                expected
            );
        }
        assert_eq!(*fake.sessions.lock().unwrap(), 1);
        assert!(fake.delivered.lock().unwrap().is_empty());
    }

    #[tokio::test]
    async fn work_stays_inside_the_pots_reach_locations_models_and_concurrency() {
        let (app, _dir, _fake) = setup();
        let reader = pot(&app, |input| {
            input.permissions.work_locations[0].access = super::Access::Read
        });
        assert_eq!(
            work::open(&app, "alice", &reader, open(None, None))
                .await
                .unwrap_err()
                .status,
            403
        );
        let tester = pot(&app, |_| {});
        let mut elsewhere = open(None, None);
        elsewhere.workspace_id = "node:other".into();
        assert_eq!(
            work::open(&app, "alice", &tester, elsewhere)
                .await
                .unwrap_err()
                .status,
            403
        );
        assert_eq!(
            work::open(&app, "alice", &tester, open(Some("gpt-5"), None))
                .await
                .unwrap_err()
                .status,
            400
        );
        // Two at once (the pot's limit), then refused.
        work::open(&app, "alice", &tester, open(None, None))
            .await
            .unwrap();
        work::open(&app, "alice", &tester, open(None, None))
            .await
            .unwrap();
        assert_eq!(
            work::open(&app, "alice", &tester, open(None, None))
                .await
                .unwrap_err()
                .code,
            "limit_reached"
        );
        // Another owner cannot use the pot.
        assert_eq!(
            work::open(&app, "bob", &tester, open(None, None))
                .await
                .unwrap_err()
                .status,
            404
        );
        super::set_state(
            &mut app.db.lock(),
            "alice",
            &tester,
            1,
            super::PotState::Paused,
        )
        .unwrap();
        app.db.lock().execute("DELETE FROM pot_works", []).unwrap();
        assert_eq!(
            work::open(&app, "alice", &tester, open(None, None))
                .await
                .unwrap_err()
                .code,
            "pot_inactive"
        );
    }

    #[tokio::test]
    async fn a_pot_without_limits_still_holds_only_its_concurrent_work() {
        let (app, _dir, _fake) = setup();
        let mut input = super::input("Tester");
        input.permissions.budget_money_month_micros = None;
        input.permissions.budget_tokens_day = None;
        let tester = super::create_checked(&mut app.db.lock(), "alice", input, None, true)
            .unwrap()
            .id;
        for _ in 0..2 {
            work::open(&app, "alice", &tester, open(None, None))
                .await
                .unwrap();
        }
        assert_eq!(
            work::open(&app, "alice", &tester, open(None, None))
                .await
                .unwrap_err()
                .code,
            "limit_reached"
        );
    }

    #[tokio::test]
    async fn work_instructions_require_current_write_access() {
        use super::{Access, PotPatch, PotState, Reach, read, set_state, update};

        #[derive(Clone, Copy, Debug)]
        enum Revocation {
            State(PotState),
            Reach,
            RemoveLocation,
            ReadOnly,
        }
        for (revocation, expected) in [
            (Revocation::State(PotState::Paused), "pot_inactive"),
            (Revocation::State(PotState::Archived), "pot_inactive"),
            (Revocation::Reach, "forbidden"),
            (Revocation::RemoveLocation, "forbidden"),
            (Revocation::ReadOnly, "forbidden"),
        ] {
            let (app, _dir, fake) = setup();
            let pot = pot(&app, |_| {});
            let opened = work::open(&app, "alice", &pot, open(None, None))
                .await
                .unwrap();
            let session = opened["work"]["sessionId"].as_str().unwrap();
            let work_id = opened["work"]["id"].as_str().unwrap();
            let sent = work::send(&app, "alice", &pot, session, "Check the result.")
                .await
                .unwrap();
            assert_eq!(sent["delivery"], "delivered");
            {
                let mut conn = app.db.lock();
                let current = read(&conn, "alice", &pot).unwrap();
                match revocation {
                    Revocation::State(state) => {
                        set_state(&mut conn, "alice", &pot, current.revision, state).unwrap();
                    }
                    change => {
                        let mut permissions = current.input.permissions;
                        let mut models = None;
                        match change {
                            Revocation::Reach => {
                                permissions.reach = Reach::Observe;
                                permissions.work_locations.clear();
                                let mut retained = current.input.models;
                                retained.work_models.clear();
                                models = Some(retained);
                            }
                            Revocation::RemoveLocation => permissions.work_locations.clear(),
                            Revocation::ReadOnly => {
                                permissions.work_locations[0].access = Access::Read;
                            }
                            Revocation::State(_) => unreachable!(),
                        }
                        update(
                            &mut conn,
                            "alice",
                            &pot,
                            PotPatch {
                                revision: current.revision,
                                permissions: Some(permissions),
                                models,
                                ..Default::default()
                            },
                        )
                        .unwrap();
                    }
                }
            }
            assert_eq!(
                work::send(&app, "alice", &pot, session, "Check again.")
                    .await
                    .unwrap_err()
                    .code,
                expected,
                "{revocation:?}"
            );
            assert_eq!(fake.delivered.lock().unwrap().len(), 2);
            let conn = app.db.lock();
            let instructions: u32 = conn
                .query_row(
                    "SELECT count(*) FROM pot_work_instructions WHERE work_id=?1",
                    [work_id],
                    |row| row.get(0),
                )
                .unwrap();
            assert_eq!(instructions, 2);
            assert_eq!(
                work::take_over(&conn, "alice", work_id).unwrap().session_id,
                session
            );
        }
    }

    #[tokio::test]
    async fn opening_work_rechecks_access_before_the_first_instruction() {
        let (app, _dir, fake) = setup();
        let pot = pot(&app, |_| {});
        let db = app.db.clone();
        let pot_id = pot.clone();
        let handler = fake.clone();
        app.nodes.set_test_node(node(), move |request| {
            let response = respond(&handler, &request);
            if request.url == "/api/session-creations/internal" {
                super::set_state(&mut db.lock(), "alice", &pot_id, 1, super::PotState::Paused)
                    .unwrap();
            }
            response
        });
        let opened = work::open(&app, "alice", &pot, open(None, None))
            .await
            .unwrap();
        assert_eq!(opened["state"], "started");
        assert_eq!(opened["instruction"]["delivery"], "refused");
        assert!(fake.delivered.lock().unwrap().is_empty());
        let work_id = opened["work"]["id"].as_str().unwrap();
        assert!(work::take_over(&app.db.lock(), "alice", work_id).is_ok());
    }

    #[tokio::test]
    async fn an_unconfirmed_instruction_is_uncertain_and_taken_over_work_refuses_more() {
        let (app, _dir, fake) = setup();
        let pot = pot(&app, |_| {});
        let opened = work::open(&app, "alice", &pot, open(None, None))
            .await
            .unwrap();
        let session = opened["work"]["sessionId"].as_str().unwrap().to_owned();
        let work_id = opened["work"]["id"].as_str().unwrap().to_owned();
        *fake.delivery.lock().unwrap() = "refuse";
        assert_eq!(
            work::send(&app, "alice", &pot, &session, "Also run lint")
                .await
                .unwrap_err()
                .code,
            "not_delivered"
        );
        *fake.delivery.lock().unwrap() = "lose";
        let unsure = work::send(&app, "alice", &pot, &session, "Also run lint")
            .await
            .unwrap();
        assert_eq!(unsure["delivery"], "uncertain");
        assert_eq!(
            fake.delivered.lock().unwrap().len(),
            2,
            "sent once, never again"
        );
        // Another pot does not coordinate it.
        let other = super::create(&mut app.db.lock(), "alice", super::input("Other"))
            .unwrap()
            .id;
        assert_eq!(
            work::send(&app, "alice", &other, &session, "x")
                .await
                .unwrap_err()
                .status,
            404
        );
        // The user takes it over: the pot is told and cannot send any more.
        assert_eq!(
            work::take_over(&app.db.lock(), "bob", &work_id)
                .unwrap_err()
                .status,
            404
        );
        let taken = work::take_over(&app.db.lock(), "alice", &work_id).unwrap();
        assert_eq!(taken.state, "taken_over");
        *fake.delivery.lock().unwrap() = "ok";
        assert_eq!(
            work::send(&app, "alice", &pot, &session, "x")
                .await
                .unwrap_err()
                .code,
            "taken_over"
        );
        let wake: String = app
            .db
            .lock()
            .query_row(
                "SELECT source FROM pot_wakes WHERE pot_id=?1",
                [&pot],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(wake, "handover");
    }
}

mod observe {
    use super::super::observe::{self, Note, SessionCondition};
    use super::super::runtime;
    use super::*;
    use rusqlite::params;

    fn setup() -> (Db, String, String, String) {
        let db = db();
        let (lead, other, session) = {
            let mut conn = db.lock();
            conn.sync_remote_workspaces(
                "node",
                &[
                    (
                        "repo".into(),
                        "Repo".into(),
                        pirc_protocol::ModeId::new("directory").unwrap(),
                    ),
                    (
                        "proj".into(),
                        "Proj".into(),
                        pirc_protocol::ModeId::new("directory").unwrap(),
                    ),
                ],
            )
            .unwrap();
            // Tester leads the workspace scope; Helper observes it without leading.
            let lead = create(&mut conn, "alice", input("Tester")).unwrap().id;
            let mut helper = input("Helper");
            helper.permissions.observe[0].lead = false;
            let other = create(&mut conn, "alice", helper).unwrap().id;
            let session = conn
                .create_session("node:repo", "node://node/r1", "node", "r1", "alice")
                .unwrap()
                .id;
            (lead, other, session)
        };
        (db, lead, other, session)
    }

    fn targets(conn: &rusqlite::Connection, event: &str) -> Vec<(String, bool)> {
        conn.prepare("SELECT pot_id, lead FROM obs_targets WHERE event_id=?1 ORDER BY pot_id")
            .unwrap()
            .query_map([event], |r| Ok((r.get(0)?, r.get(1)?)))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    }

    fn event_of(conn: &rusqlite::Connection, pot: &str) -> String {
        conn.query_row(
            "SELECT json_extract(details_json,'$.eventId') FROM pot_wakes WHERE pot_id=?1 AND source='event' ORDER BY rowid DESC",
            [pot],
            |r| r.get(0),
        )
        .unwrap()
    }

    /// A fact whose wakes could not be saved is not recorded as known.
    #[test]
    fn a_fact_is_recorded_only_with_its_wakes() {
        let (db, lead, _other, session) = setup();
        let conn = db.lock();
        let emit =
            || observe::emit_session(&conn, &session, SessionCondition::RunFinished, "1", "UTC");
        conn.execute_batch(
            "CREATE TEMP TRIGGER stopped BEFORE INSERT ON pot_wakes
             BEGIN SELECT RAISE(ABORT, 'stopped'); END",
        )
        .unwrap();
        assert!(emit().is_err());
        conn.execute_batch("DROP TRIGGER stopped").unwrap();
        assert_eq!(emit().unwrap().len(), 2);
        assert!(!event_of(&conn, &lead).is_empty());
    }

    #[tokio::test]
    async fn an_open_question_wakes_an_observer_once_across_reconnects() {
        use pirc_protocol::{HttpMethod, NodeHttpResponse, SessionActivity, SessionRun};

        let (app, _dir) = crate::test_support::app_with_env(json!({}), &[]);
        let (pot, session) = {
            let mut conn = app.db.lock();
            conn.sync_remote_workspaces(
                "node",
                &[(
                    "repo".into(),
                    "Repo".into(),
                    pirc_protocol::ModeId::new("directory").unwrap(),
                )],
            )
            .unwrap();
            let pot = create(&mut conn, "alice", input("Tester")).unwrap().id;
            conn.execute("DELETE FROM pot_observe_scopes", []).unwrap();
            conn.execute(
                "INSERT INTO pot_observe_scopes(pot_id,kind,ref,lead) VALUES(?1,'workspace','node:repo',1)",
                [&pot],
            )
            .unwrap();
            let session = conn
                .create_session("node:repo", "node://node/r1", "node", "r1", "alice")
                .unwrap()
                .id;
            (pot, session)
        };
        let connected = crate::nodes::ConnectedNode {
            updater: None,
            host: None,
            id: "node".into(),
            role: pirc_protocol::NodeRole::Node,
            modes: vec![pirc_protocol::ModeId::new("directory").unwrap()],
            workspaces: vec![],
            connected_at: crate::util::now_ms(),
            last_seen_at: crate::util::now_ms(),
            added: Default::default(),
        };
        app.nodes.set_test_node(connected, move |request| {
            assert_eq!(request.method, HttpMethod::Get);
            Ok(NodeHttpResponse {
                status: 200,
                body: Some(
                    json!({ "interactions": [{ "id": "interaction_q1", "status": "pending" }] }),
                ),
            })
        });
        observe::start(&app);
        let waits = || {
            app.on_node_activity(
                "node",
                &[SessionActivity {
                    id: "r1".into(),
                    run: Some(SessionRun::WaitingInput),
                    write_lease: None,
                }],
            );
        };
        for _ in 0..3 {
            // The link drops and the node reports the same question again.
            waits();
            tokio::time::sleep(std::time::Duration::from_millis(100)).await;
            app.on_node_disconnect("node");
        }
        let conn = app.db.lock();
        let count = |sql: &str| -> i64 { conn.query_row(sql, [], |r| r.get(0)).unwrap() };
        assert_eq!(
            count("SELECT count(*) FROM obs_events WHERE condition_key='waiting_input'"),
            1
        );
        let wakes: i64 = conn
            .query_row(
                "SELECT count(*) FROM pot_wakes WHERE pot_id=?1 AND source='event'",
                [&pot],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(wakes, 1, "one wake for {session}");
    }

    #[test]
    fn a_long_answer_is_given_in_parts_that_say_where_to_read_on() {
        let part = |length: usize, from| observe::answer_part(&"長".repeat(length), from);
        let (whole, next) = part(4000, 0);
        assert_eq!((whole.chars().count(), next), (4000, None));
        let (first, next) = part(4001, 0);
        assert_eq!((first.chars().count(), next), (4000, Some(4000)));
        let (rest, next) = part(4001, 4000);
        assert_eq!((rest.as_str(), next), ("長", None));
    }

    #[test]
    fn a_shared_notification_holds_the_notes_written_before_and_after_it() {
        let (db, lead, other, session) = setup();
        let conn = db.lock();
        observe::emit_session(&conn, &session, SessionCondition::RunFinished, "1", "UTC").unwrap();
        let event = event_of(&conn, &lead);
        let third = {
            let id = "late";
            conn.execute(
                "INSERT INTO pots (id,owner_user,name,created_at,updated_at)
                 VALUES (?1,'alice','Third',1,1)",
                [id],
            )
            .unwrap();
            conn.execute(
                "INSERT INTO obs_targets(event_id,pot_id) VALUES(?1,?2)",
                params![event, id],
            )
            .unwrap();
            id.to_owned()
        };
        let note = |pot: &str, text: &str, notify| {
            observe::note(
                &conn,
                "alice",
                pot,
                Note {
                    event_id: event.clone(),
                    note: text.into(),
                    evidence: vec![],
                    notify,
                },
            )
            .unwrap()
        };
        note(&other, "Before the lead", false);
        assert!(note(&lead, "The lead tells", true).notified);
        note(&third, "After the lead", false);
        let shown = observe::notifications(&conn, "alice", None).unwrap();
        assert_eq!(
            shown[0]
                .observations
                .iter()
                .map(|o| o.note.as_str())
                .collect::<Vec<_>>(),
            ["Before the lead", "The lead tells", "After the lead"]
        );
    }

    #[test]
    fn an_observed_fact_is_recorded_once_and_wakes_each_observer() {
        let (db, lead, other, session) = setup();
        let conn = db.lock();
        let woken =
            observe::emit_session(&conn, &session, SessionCondition::RunFinished, "1", "UTC")
                .unwrap();
        assert_eq!(woken.len(), 2);
        let event = event_of(&conn, &lead);
        assert_eq!(event_of(&conn, &other), event, "one L0 row for both");
        let mut expected = vec![(lead.clone(), true), (other.clone(), false)];
        expected.sort();
        assert_eq!(targets(&conn, &event), expected);
        // One root for the fact, initiated by the lead pot; both wakes share it.
        let roots: Vec<(String, String, String)> = conn
            .prepare(
                "SELECT w.causal_root,r.origin_kind,r.initiator_pot FROM pot_wakes w
                 JOIN causal_roots r ON r.id=w.causal_root
                 WHERE json_extract(w.details_json,'$.eventId')=?1 ORDER BY w.pot_id",
            )
            .unwrap()
            .query_map([&event], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap();
        assert_eq!(roots.len(), 2);
        assert_eq!(roots[0].0, roots[1].0);
        assert_eq!(roots[0].1, "event");
        assert_eq!(roots[0].2, lead);
        assert_eq!(roots[1].2, lead);
        // The same fact again is already known; another occurrence is new.
        assert!(
            observe::emit_session(&conn, &session, SessionCondition::RunFinished, "1", "UTC")
                .unwrap()
                .is_empty()
        );
        assert_eq!(
            observe::emit_session(&conn, &session, SessionCondition::WaitingInput, "2", "UTC")
                .unwrap()
                .len(),
            2
        );
        let events: i64 = conn
            .query_row("SELECT count(*) FROM obs_events", [], |r| r.get(0))
            .unwrap();
        assert_eq!(events, 2);
        // Each pot keeps its own note, once; a pot the event did not reach cannot note it.
        let note = |pot: &str, text: &str| {
            observe::note(
                &conn,
                "alice",
                pot,
                Note {
                    event_id: event.clone(),
                    note: text.into(),
                    evidence: vec![],
                    notify: false,
                },
            )
        };
        note(&lead, "Build broke on main").unwrap();
        note(&other, "Flaky test again").unwrap();
        assert_eq!(note(&lead, "again").unwrap_err().code, "already_noted");
        let notes: i64 = conn
            .query_row("SELECT count(*) FROM obs_observations", [], |r| r.get(0))
            .unwrap();
        assert_eq!(notes, 2, "never merged");
        drop(conn);
        let mut conn = db.lock();
        let outsider = create(&mut conn, "alice", input("Outsider")).unwrap().id;
        assert_eq!(
            observe::note(
                &conn,
                "alice",
                &outsider,
                Note {
                    event_id: event.clone(),
                    note: "x".into(),
                    evidence: vec![],
                    notify: false,
                }
            )
            .unwrap_err()
            .status,
            404
        );
        assert_eq!(
            observe::note(
                &conn,
                "bob",
                &lead,
                Note {
                    event_id: event,
                    note: "x".into(),
                    evidence: vec![],
                    notify: false,
                }
            )
            .unwrap_err()
            .status,
            404
        );
    }

    #[test]
    fn pots_never_observe_pot_sessions_their_own_work_or_beyond_their_scope() {
        let (db, lead, other, session) = setup();
        let mut conn = db.lock();
        // Work the lead coordinates reaches only the other observer.
        conn.execute(
            "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,model,created_at,updated_at)
             VALUES('w1','alice',?1,?2,'node:repo','Fix','p','m',0,0)",
            params![lead, session],
        )
        .unwrap();
        let woken =
            observe::emit_session(&conn, &session, SessionCondition::RunFinished, "1", "UTC")
                .unwrap();
        assert_eq!(woken, vec![("alice".to_owned(), other.clone())]);
        // A pot's own session reaches nobody.
        conn.execute(
            "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
            params![session, other],
        )
        .unwrap();
        assert!(
            observe::emit_session(&conn, &session, SessionCondition::RunFinished, "2", "UTC")
                .unwrap()
                .is_empty()
        );
        conn.execute("UPDATE pot_runtime SET session_id=NULL", [])
            .unwrap();
        conn.execute("DELETE FROM pot_works", []).unwrap();
        // Pots that may only answer are not reached. A paused one is, and
        // keeps what it missed until it is resumed.
        set_state(&mut conn, "alice", &lead, 1, PotState::Paused).unwrap();
        conn.execute(
            "UPDATE pot_permissions SET reach='answer' WHERE pot_id=?1",
            [&other],
        )
        .unwrap();
        let woken =
            observe::emit_session(&conn, &session, SessionCondition::RunFinished, "3", "UTC")
                .unwrap();
        assert_eq!(woken, vec![("alice".to_owned(), lead.clone())]);
        assert_eq!(
            runtime::claim_next(&conn, "alice", &lead, "UTC").unwrap(),
            None
        );
        // Another owner's session in the same workspace reaches no pot of alice's.
        set_state(&mut conn, "alice", &lead, 2, PotState::Active).unwrap();
        let bobs = conn
            .create_session("node:repo", "node://node/r2", "node", "r2", "bob")
            .unwrap()
            .id;
        assert!(
            observe::emit_session(&conn, &bobs, SessionCondition::RunFinished, "1", "UTC")
                .unwrap()
                .is_empty()
        );
    }

    #[test]
    fn schedule_runs_and_calendar_events_are_polled_once_each() {
        let db = db();
        let mut conn = db.lock();
        let mut watcher = input("Watcher");
        watcher.permissions.observe = vec![
            serde_json::from_value(json!({ "kind": "schedules", "ref": "" })).unwrap(),
            serde_json::from_value(json!({ "kind": "calendar", "lead": true })).unwrap(),
        ];
        let watcher = create(&mut conn, "alice", watcher).unwrap().id;
        let now = crate::util::now_ms();
        for (id, title) in [("sched-1", "Backup"), ("sched-2", "Report")] {
            conn.execute(
                "INSERT INTO schedules(id,owner_user,workspace_id,title,prompt,timezone,status,created_at,updated_at)
                 VALUES(?1,'alice','node:repo',?2,'p','UTC','active',0,0)",
                params![id, title],
            )
            .unwrap();
        }
        let run = |id: &str, schedule: &str, status: &str, finished: i64| {
            conn.execute(
                "INSERT INTO schedule_runs(id,schedule_id,owner_user,due_at,status,finished_at,created_at)
                 VALUES(?1,?2,'alice',0,?3,?4,0)",
                params![id, schedule, status, finished],
            )
            .unwrap();
        };
        run("run-1", "sched-1", "failed", now - 60_000);
        run("run-2", "sched-2", "completed", now - 60_000);
        run("run-3", "sched-1", "running", now - 60_000);
        run("run-old", "sched-1", "failed", now - 3_600_000);
        // A calendar event that starts in ten minutes, and one tomorrow.
        let local = |offset: i64| {
            chrono::DateTime::from_timestamp_millis(now + offset)
                .unwrap()
                .format("%Y-%m-%dT%H:%M")
                .to_string()
        };
        for (key, start) in [("soon", 10 * 60_000), ("later", 24 * 3_600_000)] {
            let spec: crate::calendar::Spec = serde_json::from_value(json!({
                "title": format!("Standup {key}"), "start": local(start), "end": local(start + 30 * 60_000),
                "timezone": "UTC",
            }))
            .unwrap();
            crate::calendar::create(&conn, "alice", key, &spec, now).unwrap();
        }
        let mut woken = observe::poll(&conn, now, "UTC").unwrap();
        woken.sort();
        let mut expected = vec![
            ("alice".to_owned(), watcher.clone()), // run-1
            ("alice".to_owned(), watcher.clone()), // run-2
            ("alice".to_owned(), watcher.clone()), // the standup
        ];
        expected.sort();
        assert_eq!(woken, expected);
        let conditions: Vec<String> = conn
            .prepare("SELECT condition_key FROM obs_events ORDER BY condition_key")
            .unwrap()
            .query_map([], |r| r.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap();
        assert_eq!(conditions, ["run_completed", "run_failed", "starting_soon"]);
        // Polling again finds nothing new.
        assert!(
            observe::poll(&conn, now + 30_000, "UTC")
                .unwrap()
                .is_empty()
        );
        let lead: bool = conn
            .query_row(
                "SELECT t.lead FROM obs_targets t JOIN obs_events e ON e.id=t.event_id WHERE e.source_kind='calendar'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert!(lead, "the calendar scope is led");

        // The notice of a run names its session, so a tap can open it.
        conn.execute(
            "UPDATE schedule_runs SET session_id='session-1' WHERE id='run-1'",
            [],
        )
        .unwrap();
        let event: String = conn
            .query_row(
                "SELECT id FROM obs_events WHERE source_ref='run-1'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        noted(&conn, &watcher, &event, "It failed.", true);
        let told = observe::notifications(&conn, "alice", None).unwrap();
        assert_eq!(told[0].session_id.as_deref(), Some("session-1"));
    }

    fn noted(
        conn: &rusqlite::Connection,
        pot: &str,
        event: &str,
        text: &str,
        notify: bool,
    ) -> observe::Noted {
        observe::note(
            conn,
            "alice",
            pot,
            Note {
                event_id: event.into(),
                note: text.into(),
                evidence: vec![],
                notify,
            },
        )
        .unwrap()
    }

    #[test]
    fn a_paused_lead_does_not_keep_the_user_from_being_told() {
        let (db, lead, other, session) = setup();
        let conn = db.lock();
        observe::emit_session(&conn, &session, SessionCondition::RunFinished, "1", "UTC").unwrap();
        let event: String = conn
            .query_row("SELECT id FROM obs_events", [], |r| r.get(0))
            .unwrap();
        conn.execute("UPDATE pots SET state='paused' WHERE id=?1", [&lead])
            .unwrap();
        let noted = observe::note(
            &conn,
            "alice",
            &other,
            Note {
                event_id: event,
                note: "It failed".into(),
                evidence: vec![],
                notify: true,
            },
        )
        .unwrap();
        assert_eq!((noted.notified, noted.lead_pot), (true, None));
    }

    #[test]
    fn a_lead_tells_the_user_once_and_other_notes_are_attached() {
        let (db, lead, other, session) = setup();
        let conn = db.lock();
        observe::emit_session(&conn, &session, SessionCondition::RunFinished, "1", "UTC").unwrap();
        let event = event_of(&conn, &lead);
        // The non-lead asks to notify: refused in favour of the lead.
        let first = noted(&conn, &other, &event, "Flaky test again", true);
        assert_eq!(
            (first.notified, first.lead_pot.as_deref()),
            (false, Some("Tester"))
        );
        assert!(first.notification_id.is_none());
        let told = noted(&conn, &lead, &event, "Build broke on main", true);
        assert!(told.notified);
        // Its push names the notification and is "done".
        let pushed =
            observe::push_message(&conn, told.notification_id.as_deref().unwrap()).unwrap();
        assert_eq!(
            pushed.target,
            json!({ "activityNotificationId": told.notification_id })
        );
        assert_eq!(pushed.category, Some(crate::push::Category::Done));
        let shown = observe::notifications(&conn, "alice", Some("open")).unwrap();
        assert_eq!(shown.len(), 1);
        assert_eq!(shown[0].issuer_pot_id.as_deref(), Some(lead.as_str()));
        // The note written before the lead told is in it too.
        assert_eq!(shown[0].observations.len(), 2);
        drop(conn);
        // A later note from a third observer is attached to the same notification.
        let mut conn = db.lock();
        let mut third = input("Third");
        third.permissions.observe[0].lead = false;
        let third = create(&mut conn, "alice", third).unwrap().id;
        conn.execute(
            "INSERT INTO obs_targets(event_id,pot_id,lead) VALUES(?1,?2,0)",
            params![event, third],
        )
        .unwrap();
        let attached = noted(&conn, &third, &event, "Saw it too", false);
        assert_eq!(attached.notification_id, told.notification_id);
        let shown = observe::notifications(&conn, "alice", None).unwrap();
        assert_eq!(shown.len(), 1, "one notification per event");
        assert_eq!(
            shown[0]
                .observations
                .iter()
                .map(|o| o.pot_name.as_str())
                .collect::<Vec<_>>(),
            ["Helper", "Tester", "Third"]
        );
        // Read, and gone from the open list; another owner sees nothing.
        observe::mark_read(&conn, "alice", &shown[0].id).unwrap();
        assert!(
            observe::notifications(&conn, "alice", Some("open"))
                .unwrap()
                .is_empty()
        );
        assert_eq!(
            observe::mark_read(&conn, "bob", &shown[0].id)
                .unwrap_err()
                .status,
            404
        );
        assert!(
            observe::notifications(&conn, "bob", None)
                .unwrap()
                .is_empty()
        );
    }

    #[test]
    fn without_a_lead_the_notes_merge_into_one_notification() {
        let (db, lead, other, session) = setup();
        let conn = db.lock();
        conn.execute("UPDATE pot_observe_scopes SET lead=0", [])
            .unwrap();
        observe::emit_session(&conn, &session, SessionCondition::WaitingInput, "1", "UTC").unwrap();
        let event = event_of(&conn, &lead);
        assert!(noted(&conn, &other, &event, "Needs an answer", true).notified);
        let second = noted(&conn, &lead, &event, "Agreed", true);
        assert!(!second.notified, "the notification exists already");
        let shown = observe::notifications(&conn, "alice", None).unwrap();
        assert_eq!((shown.len(), shown[0].issuer_pot_id.clone()), (1, None));
        assert_eq!(shown[0].observations.len(), 2);
    }

    #[test]
    fn a_project_scope_reaches_its_members_sessions() {
        let (db, lead, _other, _session) = setup();
        let mut conn = db.lock();
        let mut watcher = input("Watcher");
        watcher.permissions.observe =
            vec![serde_json::from_value(json!({ "kind": "project", "ref": "node:proj" })).unwrap()];
        let watcher = create(&mut conn, "alice", watcher).unwrap().id;
        let member = conn
            .create_session("node:proj", "node://node/r3", "node", "r3", "alice")
            .unwrap()
            .id;
        conn.execute(
            "UPDATE conversation_project_memberships SET project_workspace_id='node:proj', resolution='member'
             WHERE session_id=?1",
            [&member],
        )
        .unwrap();
        let woken =
            observe::emit_session(&conn, &member, SessionCondition::WaitingInput, "1", "UTC")
                .unwrap();
        assert_eq!(woken, vec![("alice".to_owned(), watcher)]);
        assert!(!woken.iter().any(|(_, pot)| pot == &lead));
    }
}

mod roots {
    use super::super::autonomy;
    use super::super::budget;
    use super::super::roots::{self, Origin, State};
    use super::super::runtime::{self, NewWake, Source};
    use super::*;
    use crate::usage::admission;
    use crate::util::now_ms;
    use pirc_protocol::ThinkingLevel;

    fn at(text: &str) -> i64 {
        chrono::DateTime::parse_from_rfc3339(text)
            .unwrap()
            .timestamp_millis()
    }

    /// A database with a default pot.
    fn zoned() -> (Db, String) {
        let db = db();
        let pot = {
            let mut conn = db.lock();
            create(&mut conn, "alice", input("Tester")).unwrap().id
        };
        (db, pot)
    }

    /// What `pot` has left of `unit` in the windows of `now` in `zone`.
    fn left_at(conn: &rusqlite::Connection, pot: &str, zone: &str, now: i64, unit: &str) -> i64 {
        let status = budget::status(conn, "alice", pot, budget::windows(zone, now)).unwrap();
        let key = if unit == "money" {
            "remainingMicros"
        } else {
            "remaining"
        };
        status[unit][key].as_i64().unwrap()
    }

    /// One usage row of `pot` at `at`, with `tokens` input tokens and `micros`
    /// of billed cost.
    fn spend_at(conn: &rusqlite::Connection, pot: &str, at: i64, tokens: i64, micros: i64) {
        conn.execute(
            "INSERT INTO usage_events(at,owner_user,node_id,node_session,actor_kind,actor_id,
               provider,model,auth_kind,input_tokens,output_tokens,cache_read_tokens,
               cache_write_tokens,cost_micros,outcome)
             VALUES(?1,'alice','node','past','pot',?2,'work-anthropic','claude-fable-5','api_key',
               ?3,0,0,0,?4,'ok')",
            rusqlite::params![at, pot, tokens, micros],
        )
        .unwrap();
    }

    /// One held admission reservation of `pot` in `windows`.
    fn hold_in(
        conn: &rusqlite::Connection,
        pot: &str,
        windows: budget::Windows,
        money_micros: i64,
        tokens: i64,
    ) {
        conn.execute(
            "INSERT INTO budget_reservations(id,owner_user,pot_id,node_id,node_session,
               month_start,month_end,day_start,day_end,money_micros,tokens,
               input_price,output_price,cache_read_price,cache_write_price,pricing_revision,
               state,created_at)
             VALUES('held','alice',?1,'node','remote',?2,?3,?4,?5,?6,?7,0,0,0,0,'test','held',0)",
            rusqlite::params![
                pot,
                windows.month_start,
                windows.month_end,
                windows.day_start,
                windows.day_end,
                money_micros,
                tokens,
            ],
        )
        .unwrap();
    }

    #[test]
    fn a_root_starts_with_its_origins_limits_and_no_budget_of_its_own() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let mut owner = settings(&conn, "alice").unwrap();
        owner.cap_money_month_micros = 300_000;
        owner.cap_tokens_day = 40_000;
        owner.loop_depth = 3;
        owner.loop_fanout = 2;
        update_settings(&mut conn, "alice", owner).unwrap();
        let root = roots::start(
            &conn,
            "alice",
            &pot.id,
            Origin::UserMessage,
            "message-1",
            None,
            "UTC",
        )
        .unwrap();
        assert_eq!(root.origin_kind, Origin::UserMessage);
        assert_eq!(root.origin_ref, "message-1");
        assert_eq!((root.depth_limit, root.fanout_limit), (3, 2));
        // Allowance is checked per request, not copied here.
        assert_eq!((root.budget_money_micros, root.budget_tokens), (0, 0));
        assert_eq!(root.state, State::Active);
        assert_eq!(root.initiator_pot, pot.id);
        assert_eq!(roots::read(&conn, "bob", &root.id).unwrap_err().status, 404);
    }

    #[test]
    fn what_is_left_today_follows_the_gateways_day() {
        // 10:00 UTC: Los Angeles is still on its previous UTC day, while
        // Taipei entered its day before UTC did.
        let now = at("2026-12-24T10:00:00Z");
        for (zone, local_midnight) in [
            ("America/Los_Angeles", "2026-12-24T08:00:00Z"),
            ("Asia/Taipei", "2026-12-23T16:00:00Z"),
        ] {
            let (db, pot) = zoned();
            let conn = db.lock();
            let midnight = at(local_midnight);
            spend_at(&conn, &pot, midnight, 400_000, 0);
            assert_eq!(
                left_at(&conn, &pot, zone, now, "tokens"),
                100_000,
                "{zone}: usage at local midnight counts"
            );
            conn.execute("DELETE FROM usage_events", []).unwrap();
            spend_at(&conn, &pot, midnight - 1, 400_000, 0);
            assert_eq!(
                left_at(&conn, &pot, zone, now, "tokens"),
                500_000,
                "{zone}: usage before local midnight is the previous day"
            );
        }
    }

    #[test]
    fn what_is_left_this_month_follows_the_gateways_month() {
        let now = at("2026-12-24T10:00:00Z");
        for (zone, local_month_start) in [
            ("America/Los_Angeles", "2026-12-01T08:00:00Z"),
            ("Asia/Taipei", "2026-11-30T16:00:00Z"),
        ] {
            let (db, pot) = zoned();
            let conn = db.lock();
            let start = at(local_month_start);
            spend_at(&conn, &pot, start, 1, 15_000_000);
            assert_eq!(
                left_at(&conn, &pot, zone, now, "money"),
                5_000_000,
                "{zone}: usage at local month start counts"
            );
            conn.execute("DELETE FROM usage_events", []).unwrap();
            spend_at(&conn, &pot, start - 1, 1, 15_000_000);
            assert_eq!(
                left_at(&conn, &pot, zone, now, "money"),
                20_000_000,
                "{zone}: usage before local month start is the previous month"
            );
        }
    }

    #[test]
    fn admission_reservations_count_in_the_gateways_windows() {
        let now = at("2026-12-24T10:00:00Z");
        let (db, pot) = zoned();
        let conn = db.lock();
        hold_in(
            &conn,
            &pot,
            budget::windows("Asia/Taipei", now),
            15_000_000,
            400_000,
        );
        let zone = "Asia/Taipei";
        assert_eq!(left_at(&conn, &pot, zone, now, "money"), 5_000_000);
        assert_eq!(left_at(&conn, &pot, zone, now, "tokens"), 100_000);
    }

    #[test]
    fn reviews_and_reminders_start_roots_of_their_own() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        autonomy::create_reminder(&conn, "alice", &pot.id, now_ms() + 60_000, "check").unwrap();
        conn.execute(
            "UPDATE pot_reminders SET due_at=?1 WHERE pot_id=?2",
            rusqlite::params![now_ms() - 1, pot.id],
        )
        .unwrap();
        autonomy::sweep(&conn).unwrap();
        let (root, kind): (String, String) = conn
            .query_row(
                "SELECT w.causal_root,r.origin_kind FROM pot_wakes w
                 JOIN causal_roots r ON r.id=w.causal_root
                 WHERE w.pot_id=?1 AND w.source='reminder'",
                [&pot.id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        assert_eq!(kind, "reminder");
        assert!(
            roots::read(&conn, "alice", &root)
                .unwrap()
                .origin_ref
                .starts_with("rem_")
        );
        conn.execute(
            "UPDATE pot_wakes SET state='settled' WHERE pot_id=?1 AND source='reminder'",
            [&pot.id],
        )
        .unwrap();
        conn.execute(
            "UPDATE pot_runtime SET autonomy_interval_s=3600,last_engaged_at=?1,next_review_at=?2
             WHERE pot_id=?3",
            rusqlite::params![now_ms() - 7_200_000, now_ms() - 1, pot.id],
        )
        .unwrap();
        autonomy::sweep(&conn).unwrap();
        let kind: String = conn
            .query_row(
                "SELECT r.origin_kind FROM pot_wakes w JOIN causal_roots r ON r.id=w.causal_root
                 WHERE w.pot_id=?1 AND w.source='review'",
                [&pot.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(kind, "review");
    }

    /// A chain keeps no allowance of its own: a message sent while a pot
    /// answers, a member of a group whose host has nothing left, and work
    /// resumed the next day are each admitted on the pot's allowance now.
    #[test]
    fn a_chain_never_refuses_what_the_pot_can_afford() {
        let (app, _dir) = crate::test_support::app_with_models(json!({
            "work-anthropic": { "api": "anthropic-messages", "piProvider": "anthropic",
                "baseUrl": "https://api.anthropic.com", "apiKey": "key",
                "models": [{ "id": "claude-fable-5" }] }
        }));
        let request = pirc_protocol::InferenceRequest {
            provider_name: "work-anthropic".into(),
            model_id: "claude-fable-5".into(),
            system_prompt: "x".repeat(400),
            messages: Vec::new(),
            tools: Vec::new(),
            thinking: ThinkingLevel::Off,
            session_id: "agent-chosen".into(),
            max_tokens: Some(100),
            tool_choice: None,
            purpose: Default::default(),
        };
        let one = admission::input_bound(&request) + 100;
        let pots: Vec<(String, String)> = {
            let mut conn = app.db.lock();
            conn.sync_remote_workspaces(
                "node",
                &[(
                    "repo".into(),
                    "Repo".into(),
                    pirc_protocol::ModeId::new("directory").unwrap(),
                )],
            )
            .unwrap();
            (0..6)
                .map(|n| {
                    let pot = create(&mut conn, "alice", input(&format!("P{n}"))).unwrap();
                    let remote = format!("remote-{n}");
                    let session = conn
                        .create_session(
                            "node:repo",
                            &format!("node://node/{remote}"),
                            "node",
                            &remote,
                            "alice",
                        )
                        .unwrap()
                        .id;
                    conn.execute(
                        "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
                        rusqlite::params![session, pot.id],
                    )
                    .unwrap();
                    conn.execute(
                        "UPDATE pot_permissions SET budget_tokens_day=?2 WHERE pot_id=?1",
                        rusqlite::params![pot.id, one],
                    )
                    .unwrap();
                    (pot.id, remote)
                })
                .collect()
        };
        // The host's whole allowance is held by its running request when the
        // next message starts a chain.
        let held = {
            let (host, remote) = &pots[0];
            let conn = app.db.lock();
            runtime::enqueue(&conn, "alice", host, queued("go", None)).unwrap();
            runtime::claim_next(&conn, "alice", host, "UTC").unwrap();
            drop(conn);
            admission::begin(&app, "node", remote, &request)
                .unwrap()
                .expect("a pot request")
        };
        let root = roots::start(
            &app.db.lock(),
            "alice",
            &pots[0].0,
            Origin::UserMessage,
            "m",
            None,
            "UTC",
        )
        .unwrap();
        for (pot, remote) in &pots[1..] {
            let conn = app.db.lock();
            runtime::enqueue(&conn, "alice", pot, queued("go", Some(&root.id))).unwrap();
            runtime::claim_next(&conn, "alice", pot, "UTC").unwrap();
            drop(conn);
            assert!(
                admission::begin(&app, "node", remote, &request)
                    .unwrap()
                    .is_some()
            );
        }
        // The next day: yesterday's chain, and nothing held from before.
        app.db
            .lock()
            .execute_batch(
                "UPDATE causal_roots SET created_at=created_at-90000000;
                 DELETE FROM budget_reservations; DELETE FROM root_reservations",
            )
            .unwrap();
        drop(held);
        assert!(
            admission::begin(&app, "node", &pots[1].1, &request)
                .unwrap()
                .is_some()
        );
    }

    /// A wake refused for allowance waits while its model and the limit are
    /// the same; a raise or another model lets it be tried again.
    #[test]
    fn a_refused_message_is_tried_again_after_a_raise_or_another_model() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let limit = |conn: &rusqlite::Connection, tokens: i64| {
            conn.execute(
                "UPDATE pot_permissions SET budget_tokens_day=?2 WHERE pot_id=?1",
                rusqlite::params![pot.id, tokens],
            )
            .unwrap();
        };
        limit(&conn, 1_000);
        let model = crate::pots::store::read(&conn, "alice", &pot.id)
            .unwrap()
            .input
            .models
            .main;
        let mut wake = queued("go", None);
        wake.details = json!({ "needs": {
            "provider": model.provider, "model": model.model, "money": 0, "tokens": 5_000,
        } });
        runtime::enqueue(&conn, "alice", &pot.id, wake).unwrap();
        let waits = |conn: &rusqlite::Connection| {
            runtime::short_of_budget(conn, "alice", &pot.id, "UTC", None)
                .unwrap()
                .map(|(_, left)| left)
        };
        assert_eq!(waits(&conn), Some(1_000));
        limit(&conn, 5_000);
        assert_eq!(waits(&conn), None);
        limit(&conn, 1_000);
        conn.execute(
            "UPDATE pot_models SET model='another' WHERE pot_id=?1 AND position=0",
            [&pot.id],
        )
        .unwrap();
        assert_eq!(waits(&conn), None);

        // A used-up money limit does not hold a subscription model.
        conn.execute(
            "UPDATE pot_permissions SET budget_money_month_micros=0,budget_tokens_day=NULL
             WHERE pot_id=?1",
            [&pot.id],
        )
        .unwrap();
        conn.execute(
            "UPDATE pot_models SET provider='keyed',model='priced'
             WHERE pot_id=?1 AND position=0",
            [&pot.id],
        )
        .unwrap();
        let priced: pirc_protocol::Models = serde_json::from_value(json!({ "providers": {
            "keyed": { "api": "anthropic-messages",
                "baseUrl": "https://api.anthropic.com", "apiKey": "key",
                "models": [{ "id": "priced", "cost": {
                    "input": 3, "output": 15, "cacheRead": 0, "cacheWrite": 0 } }] } } }))
        .unwrap();
        let held = |conn: &rusqlite::Connection| {
            runtime::short_of_budget(conn, "alice", &pot.id, "UTC", Some(&priced))
                .unwrap()
                .is_some()
        };
        assert!(held(&conn));
        conn.execute(
            "UPDATE pot_models SET provider='oauth:anthropic' WHERE pot_id=?1 AND position=0",
            [&pot.id],
        )
        .unwrap();
        assert!(!held(&conn));
    }

    #[test]
    fn a_refusal_names_the_limit_and_what_is_left() {
        use budget::{Scope, Unit};
        for (scope, unit, left, said) in [
            (
                Scope::Pot,
                Unit::Money,
                120_000,
                "This pot's monthly money limit has US$0.12 left",
            ),
            (
                Scope::Pot,
                Unit::Tokens,
                1_000,
                "This pot's daily token limit has 1000 tokens left",
            ),
            (
                Scope::Owner,
                Unit::Money,
                0,
                "The account's monthly money limit has US$0.00 left",
            ),
            (
                Scope::Owner,
                Unit::Tokens,
                5,
                "The account's daily token limit has 5 tokens left",
            ),
        ] {
            assert_eq!(
                budget::limit_sentence(budget::Exhaustion { scope, unit }, left),
                format!("{said}, too little for the next request.")
            );
        }
    }

    fn queued<'a>(content: &'a str, root: Option<&'a str>) -> NewWake<'a> {
        NewWake {
            source: Source::User,
            thread_id: None,
            causal_root: root,
            depth: 0,
            from_pot: None,
            caused_by: None,
            purpose: json!({}),
            content,
            details: json!({}),
            trust: crate::pots::trust::Trust::Clean,
        }
    }

    #[test]
    fn parallel_requests_cannot_overspend_a_pots_allowance() {
        let (app, _dir) = crate::test_support::app_with_models(json!({
            "work-anthropic": { "api": "anthropic-messages", "piProvider": "anthropic",
                "baseUrl": "https://api.anthropic.com", "apiKey": "key",
                "models": [{ "id": "claude-fable-5" }] }
        }));
        let (a, b) = {
            let mut conn = app.db.lock();
            conn.sync_remote_workspaces(
                "node",
                &[(
                    "repo".into(),
                    "Repo".into(),
                    pirc_protocol::ModeId::new("directory").unwrap(),
                )],
            )
            .unwrap();
            let a = create(&mut conn, "alice", input("A")).unwrap();
            let b = create(&mut conn, "alice", input("B")).unwrap();
            for (pot, remote) in [(&a, "remote-a"), (&b, "remote-b")] {
                let session = conn
                    .create_session(
                        "node:repo",
                        &format!("node://node/{remote}"),
                        "node",
                        remote,
                        "alice",
                    )
                    .unwrap()
                    .id;
                conn.execute(
                    "UPDATE pot_runtime SET session_id=?1 WHERE pot_id=?2",
                    rusqlite::params![session, pot.id],
                )
                .unwrap();
            }
            (a, b)
        };
        let root = roots::start(
            &app.db.lock(),
            "alice",
            &a.id,
            Origin::UserMessage,
            "m",
            None,
            "UTC",
        )
        .unwrap();
        // Both pots are children of the same root, each with its own wake in
        // flight (one root, two parallel sessions).
        for pot in [&a.id, &b.id] {
            runtime::enqueue(
                &app.db.lock(),
                "alice",
                pot,
                NewWake {
                    source: Source::User,
                    thread_id: None,
                    causal_root: Some(&root.id),
                    depth: 0,
                    from_pot: None,
                    caused_by: None,
                    purpose: json!({}),
                    content: "go",
                    details: json!({}),
                    trust: crate::pots::trust::Trust::Clean,
                },
            )
            .unwrap();
            assert!(
                runtime::claim_next(&app.db.lock(), "alice", pot, "UTC")
                    .unwrap()
                    .is_some()
            );
        }
        let request = pirc_protocol::InferenceRequest {
            purpose: Default::default(),
            provider_name: "work-anthropic".into(),
            model_id: "claude-fable-5".into(),
            system_prompt: "x".repeat(400),
            messages: Vec::new(),
            tools: Vec::new(),
            thinking: ThinkingLevel::Off,
            session_id: "agent-chosen".into(),
            max_tokens: Some(100),
            tool_choice: None,
        };
        let bound_tokens = admission::input_bound(&request) + 100;
        app.db
            .lock()
            .execute(
                "UPDATE pot_permissions SET budget_tokens_day=?2 WHERE pot_id=?1",
                rusqlite::params![a.id, bound_tokens + bound_tokens / 2],
            )
            .unwrap();
        let first = admission::begin(&app, "node", "remote-a", &request)
            .unwrap()
            .expect("a pot request");
        assert_eq!(first.root_id.as_deref(), Some(root.id.as_str()));
        // The other pot of the chain uses its own allowance.
        let other = admission::begin(&app, "node", "remote-b", &request)
            .unwrap()
            .expect("a pot request");
        admission::cancel(&app, Some(&other));
        let error = admission::begin(&app, "node", "remote-a", &request).unwrap_err();
        assert_eq!((error.status, error.code), (402, "budget_exhausted"));
        let details = error.details.expect("details");
        assert_eq!(details["scope"], "pot");
        assert_eq!(details["unit"], "tokens");
        // Refunding the canceled child frees the room again.
        admission::cancel(&app, Some(&first));
        assert!(
            admission::begin(&app, "node", "remote-a", &request)
                .unwrap()
                .is_some()
        );
    }
}

mod guard {
    use super::super::runtime;
    use super::super::threads::{self, Card, GroupInput, Target};
    use super::super::{guard, roots};
    use super::*;
    use rusqlite::OptionalExtension;

    fn pot(conn: &mut rusqlite::Connection, name: &str) -> String {
        let mut input = input(name);
        input.permissions.dm.send = DmRule::All;
        input.permissions.dm.receive = DmRule::All;
        create(conn, "alice", input).unwrap().id
    }

    fn group(conn: &rusqlite::Connection, host: &str, members: &[String]) -> String {
        threads::create_group(
            conn,
            "alice",
            GroupInput {
                name: "Room".into(),
                avatar_color: None,
                avatar_custom_color: None,
                avatar_image: None,
                host_pot_id: host.to_owned(),
                member_pot_ids: members.to_vec(),
                project_id: None,
            },
        )
        .unwrap()
        .id
    }

    fn settings_with(conn: &mut rusqlite::Connection, change: impl FnOnce(&mut Settings)) {
        let mut settings = settings(conn, "alice").unwrap();
        change(&mut settings);
        update_settings(conn, "alice", settings).unwrap();
    }

    fn last_root(conn: &rusqlite::Connection) -> roots::Root {
        let id: String = conn
            .query_row(
                "SELECT id FROM causal_roots WHERE owner_user='alice'
                 ORDER BY created_at DESC, rowid DESC LIMIT 1",
                [],
                |r| r.get(0),
            )
            .unwrap();
        roots::read(conn, "alice", &id).unwrap()
    }

    fn claim(conn: &rusqlite::Connection, pot: &str) -> Option<String> {
        runtime::claim_next(conn, "alice", pot, "UTC").unwrap()
    }

    /// The pot's in-flight wake is done; the next queued one may be claimed.
    fn settle(conn: &rusqlite::Connection, pot: &str) {
        conn.execute(
            "UPDATE pot_wakes SET state='settled',settled_at=?2
             WHERE pot_id=?1 AND state IN ('delivering','delivered')",
            rusqlite::params![pot, crate::util::now_ms()],
        )
        .unwrap();
    }

    fn queued_wake(conn: &rusqlite::Connection, pot: &str) -> Option<String> {
        conn.query_row(
            "SELECT id FROM pot_wakes WHERE pot_id=?1 AND state='queued'
             ORDER BY created_at, rowid LIMIT 1",
            [pot],
            |r| r.get(0),
        )
        .optional()
        .unwrap()
    }

    /// A group @all starts one root and wakes every member.
    fn start(conn: &mut rusqlite::Connection, host: &str, others: &[String]) -> String {
        let room = group(conn, host, others);
        threads::post_user(conn, "alice", &room, "Start", vec![], true, "UTC").unwrap();
        assert!(claim(conn, host).is_some());
        for other in others {
            assert!(claim(conn, other).is_some());
        }
        last_root(conn).id
    }

    #[test]
    fn a_chain_stops_at_the_depth_limit_and_says_so() {
        let db = db();
        let mut conn = db.lock();
        settings_with(&mut conn, |settings| settings.loop_depth = 2);
        let a = pot(&mut conn, "A");
        let b = pot(&mut conn, "B");
        let c = pot(&mut conn, "C");
        let d = pot(&mut conn, "D");
        let direct = threads::direct(&conn, "alice", &a).unwrap();
        threads::post_user(&conn, "alice", &direct.id, "Go", vec![], false, "UTC").unwrap();
        assert!(claim(&conn, &a).is_some());

        let ab =
            threads::post_pot(&conn, "alice", &a, Target::Pot(&b), "To B", vec![], None).unwrap();
        assert_eq!(ab.woken, vec![b.clone()]);
        assert!(ab.refused.is_empty());
        assert!(claim(&conn, &b).is_some());

        let bc =
            threads::post_pot(&conn, "alice", &b, Target::Pot(&c), "To C", vec![], None).unwrap();
        assert_eq!(bc.woken, vec![c.clone()]);
        assert!(claim(&conn, &c).is_some());

        // The third hop is past the root's depth limit: the message is stored,
        // no wake is queued, and the sender sees why in the thread.
        let cd =
            threads::post_pot(&conn, "alice", &c, Target::Pot(&d), "To D", vec![], None).unwrap();
        assert!(cd.woken.is_empty());
        assert_eq!(cd.refused.len(), 1);
        assert_eq!(cd.refused[0].code, "wake_depth");
        assert!(cd.refused[0].reason.contains("depth limit (2)"));
        assert!(queued_wake(&conn, &d).is_none());
        let page = threads::messages(&conn, "alice", &cd.message.thread_id, None).unwrap();
        assert!(page.iter().any(|m| m.body == "To D"), "stored");
        assert!(
            page.iter()
                .any(|m| m.author_kind == "system" && m.body.contains("depth limit")),
            "{page:?}"
        );
        assert!(
            page.iter().any(|m| matches!(&m.card,
                Some(threads::Card::Notice { code, values, .. })
                    if code == "pots_not_woken"
                        && values["pots"][0]["potId"] == d.as_str()
                        && values["pots"][0]["code"] == "wake_depth")),
            "{page:?}"
        );
        let logged: i64 = conn
            .query_row(
                "SELECT count(*) FROM pot_activity WHERE owner_user='alice' AND kind='loop_guard'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(logged, 1);
    }

    #[test]
    fn one_wake_cannot_exceed_the_fan_out_limit() {
        let db = db();
        let mut conn = db.lock();
        settings_with(&mut conn, |settings| settings.loop_fanout = 2);
        let a = pot(&mut conn, "A");
        let b = pot(&mut conn, "B");
        let c = pot(&mut conn, "C");
        let d = pot(&mut conn, "D");
        let room = group(&conn, &a, &[b.clone(), c.clone(), d.clone()]);
        threads::post_user(&conn, "alice", &room, "Start", vec![], true, "UTC").unwrap();
        assert!(claim(&conn, &a).is_some());

        let posted = threads::post_pot(
            &conn,
            "alice",
            &a,
            Target::Thread(&room),
            "B C D, look",
            vec![b.clone(), c.clone(), d.clone()],
            None,
        )
        .unwrap();
        assert_eq!(posted.woken.len(), 2);
        assert_eq!(posted.refused.len(), 1);
        assert_eq!(posted.refused[0].code, "wake_fanout");
        assert!(posted.refused[0].reason.contains("fan-out limit (2)"));
        let page = threads::messages(&conn, "alice", &room, None).unwrap();
        assert!(
            page.iter()
                .any(|m| m.author_kind == "system" && m.body.contains("fan-out limit"))
        );
    }

    /// A and B exchange DMs turn by turn; each turn delivers one wake.
    fn exchange(
        conn: &mut rusqlite::Connection,
        a: &str,
        b: &str,
        turns: usize,
        progress_every: Option<usize>,
    ) -> String {
        let root = start(conn, a, &[b.to_owned()]);
        let mut sender_a = true;
        for turn in 1..=turns {
            let (from, to) = if sender_a { (a, b) } else { (b, a) };
            threads::post_pot(
                conn,
                "alice",
                from,
                Target::Pot(to),
                &format!("turn {turn}"),
                vec![],
                None,
            )
            .unwrap();
            // Suspended by this turn: nothing more is delivered.
            let state: String = conn
                .query_row("SELECT state FROM causal_roots WHERE id=?1", [&root], |r| {
                    r.get(0)
                })
                .unwrap();
            if state == "suspended" {
                return root;
            }
            // Deliver the wake just queued: the previous one is done.
            settle(conn, to);
            let claimed = claim(conn, to);
            assert!(claimed.is_some(), "turn {turn}: {to} was not woken");
            if let Some(every) = progress_every
                && turn % every == 0
            {
                guard::progress(conn, &root, to, "work_run").unwrap();
            }
            sender_a = !sender_a;
        }
        root
    }

    /// [`pot`] with both of its limits off, as the user confirmed it.
    fn unlimited(conn: &mut rusqlite::Connection, name: &str) -> String {
        let mut input = input(name);
        input.permissions.dm.send = DmRule::All;
        input.permissions.dm.receive = DmRule::All;
        input.permissions.budget_money_month_micros = None;
        input.permissions.budget_tokens_day = None;
        create_checked(conn, "alice", input, None, true).unwrap().id
    }

    #[test]
    fn depth_fan_out_and_the_loop_guard_still_bound_pots_without_limits() {
        let db = db();
        let mut conn = db.lock();
        settings_with(&mut conn, |settings| {
            settings.loop_depth = 2;
            settings.loop_fanout = 2;
        });
        let names = ["A", "B", "C", "D"];
        let ids: Vec<String> = names
            .iter()
            .map(|name| unlimited(&mut conn, name))
            .collect();
        let [a, b, c, d] = [&ids[0], &ids[1], &ids[2], &ids[3]];
        let room = group(&conn, a, &ids[1..]);
        threads::post_user(&conn, "alice", &room, "Start", vec![], true, "UTC").unwrap();
        assert!(claim(&conn, a).is_some());
        let posted = threads::post_pot(
            &conn,
            "alice",
            a,
            Target::Thread(&room),
            "B C D, look",
            vec![b.clone(), c.clone(), d.clone()],
            None,
        )
        .unwrap();
        assert_eq!(posted.woken.len(), 2);
        assert_eq!(posted.refused[0].code, "wake_fanout");

        let direct = threads::direct(&conn, "alice", a).unwrap();
        conn.execute("DELETE FROM pot_wakes", []).unwrap();
        threads::post_user(&conn, "alice", &direct.id, "Go", vec![], false, "UTC").unwrap();
        assert!(claim(&conn, a).is_some());
        threads::post_pot(&conn, "alice", a, Target::Pot(b), "To B", vec![], None).unwrap();
        assert!(claim(&conn, b).is_some());
        threads::post_pot(&conn, "alice", b, Target::Pot(c), "To C", vec![], None).unwrap();
        assert!(claim(&conn, c).is_some());
        let third =
            threads::post_pot(&conn, "alice", c, Target::Pot(d), "To D", vec![], None).unwrap();
        assert!(third.woken.is_empty());
        assert_eq!(third.refused[0].code, "wake_depth");

        settings_with(&mut conn, |settings| {
            settings.loop_depth = 16;
            settings.loop_no_progress_wakes = 5;
            settings.loop_no_progress_messages = 1000;
        });
        let e = unlimited(&mut conn, "E");
        let f = unlimited(&mut conn, "F");
        let root = exchange(&mut conn, &e, &f, 5, None);
        assert_eq!(
            roots::read(&conn, "alice", &root).unwrap().state,
            roots::State::Suspended
        );
    }

    #[test]
    fn a_dm_exchange_without_progress_is_suspended_at_the_threshold() {
        let db = db();
        let mut conn = db.lock();
        settings_with(&mut conn, |settings| {
            settings.loop_depth = 16;
            settings.loop_no_progress_wakes = 5;
            settings.loop_no_progress_messages = 1000;
        });
        let a = pot(&mut conn, "A");
        let b = pot(&mut conn, "B");
        // The user's own message does not count, and every other turn reports
        // back; five turns pass the threshold with no progress.
        let root = exchange(&mut conn, &a, &b, 5, None);
        let root = roots::read(&conn, "alice", &root).unwrap();
        assert_eq!(root.state, roots::State::Suspended);
        assert!(
            root.suspend_reason
                .as_deref()
                .is_some_and(|reason| reason.contains("without progress")),
            "{:?}",
            root.suspend_reason
        );
        // One card where the root started (the group), and one activity row.
        let thread = root.thread_id.as_deref().unwrap();
        let page = threads::messages(&conn, "alice", thread, None).unwrap();
        assert!(page.iter().any(|message| {
            message.card
                == Some(Card::LoopGuard {
                    root_id: root.id.clone(),
                })
        }));
        let logged: i64 = conn
            .query_row(
                "SELECT count(*) FROM pot_activity WHERE owner_user='alice'
                   AND kind='loop_guard' AND causal_root=?1",
                [&root.id],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(logged, 1);
    }

    #[test]
    fn enough_wakes_without_progress_suspend_the_root() {
        let db = db();
        let mut conn = db.lock();
        settings_with(&mut conn, |settings| {
            settings.loop_no_progress_wakes = 5;
            settings.loop_no_progress_messages = 1000;
        });
        let host = pot(&mut conn, "Host");
        let member = pot(&mut conn, "Member");
        let room = group(&conn, &host, &[member]);
        threads::post_user(&conn, "alice", &room, "Everyone", vec![], true, "UTC").unwrap();
        let root = last_root(&conn);
        for turn in 0..5 {
            let purpose = guard::purpose("pot:x", "dm", &turn.to_string());
            guard::note_wake(&conn, &root.id, &host, None, &purpose).unwrap();
        }
        let root = roots::read(&conn, "alice", &root.id).unwrap();
        assert_eq!(root.state, roots::State::Suspended);
        assert!(
            root.suspend_reason
                .as_deref()
                .is_some_and(|reason| reason.contains("5 wakes without progress")),
            "{:?}",
            root.suspend_reason
        );
    }

    fn loop_cards(conn: &rusqlite::Connection) -> i64 {
        conn.query_row(
            "SELECT count(*) FROM pot_activity WHERE owner_user='alice' AND kind='loop_guard'",
            [],
            |r| r.get(0),
        )
        .unwrap()
    }

    #[test]
    fn a_message_to_all_of_sixteen_members_is_answered_without_a_card() {
        let db = db();
        let mut conn = db.lock();
        let host = pot(&mut conn, "Host");
        let members: Vec<String> = (0..15)
            .map(|index| pot(&mut conn, &format!("Member {index}")))
            .collect();
        let room = group(&conn, &host, &members);
        threads::post_user(&conn, "alice", &room, "Everyone", vec![], true, "UTC").unwrap();
        for member in std::iter::once(&host).chain(&members) {
            assert!(claim(&conn, member).is_some());
            threads::post_pot(
                &conn,
                "alice",
                member,
                Target::Thread(&room),
                "Here",
                vec![],
                None,
            )
            .unwrap();
            settle(&conn, member);
        }
        assert_eq!(last_root(&conn).state, roots::State::Active);
        assert_eq!(loop_cards(&conn), 0);
    }

    /// `lead` gives each of `workers` one piece of work and is still working
    /// when they report back.
    fn hand_out(conn: &mut rusqlite::Connection, lead: &str, workers: &[&str]) {
        let direct = threads::direct(conn, "alice", lead).unwrap();
        threads::post_user(conn, "alice", &direct.id, "Go", vec![], false, "UTC").unwrap();
        assert!(claim(conn, lead).is_some());
        for (piece, worker) in workers.iter().enumerate() {
            let body = format!("Piece {piece}");
            threads::post_pot(
                conn,
                "alice",
                lead,
                Target::Pot(worker),
                &body,
                vec![],
                None,
            )
            .unwrap();
        }
        for worker in workers {
            assert!(claim(conn, worker).is_some());
            let done = threads::post_pot(
                conn,
                "alice",
                worker,
                Target::Pot(lead),
                "Done",
                vec![],
                None,
            )
            .unwrap();
            assert_eq!(done.woken, [lead.to_owned()]);
            settle(conn, worker);
        }
    }

    #[test]
    fn four_reports_of_handed_out_work_do_not_stop_the_chain() {
        let db = db();
        let mut conn = db.lock();
        let lead = pot(&mut conn, "Lead");
        let worker = pot(&mut conn, "Worker");
        hand_out(&mut conn, &lead, &[worker.as_str(); 4]);
        assert_eq!(last_root(&conn).state, roots::State::Active);
        assert_eq!(loop_cards(&conn), 0);

        let workers: Vec<String> = ["B", "C", "D"]
            .iter()
            .map(|name| pot(&mut conn, name))
            .collect();
        let other = pot(&mut conn, "Other lead");
        hand_out(
            &mut conn,
            &other,
            &workers.iter().map(String::as_str).collect::<Vec<_>>(),
        );
        assert_eq!(last_root(&conn).state, roots::State::Active);
        assert_eq!(loop_cards(&conn), 0);
    }

    #[test]
    fn only_the_first_message_back_for_a_request_is_its_report() {
        let db = db();
        let mut conn = db.lock();
        let a = pot(&mut conn, "A");
        let b = pot(&mut conn, "B");
        let direct = threads::direct(&conn, "alice", &a).unwrap();
        threads::post_user(&conn, "alice", &direct.id, "Go", vec![], false, "UTC").unwrap();
        assert!(claim(&conn, &a).is_some());
        threads::post_pot(&conn, "alice", &a, Target::Pot(&b), "Do it", vec![], None).unwrap();
        assert!(claim(&conn, &b).is_some());
        let counted = |conn: &rusqlite::Connection| last_root(conn).wakes_since_progress;
        let before = counted(&conn);
        for (body, more) in [("Done", 0), ("And another thing", 1)] {
            threads::post_pot(&conn, "alice", &b, Target::Pot(&a), body, vec![], None).unwrap();
            assert_eq!(counted(&conn), before + more, "{body}");
        }
    }

    #[test]
    fn two_pots_handing_work_back_and_forth_are_stopped_with_the_default_limits() {
        let db = db();
        let mut conn = db.lock();
        settings_with(&mut conn, |settings| settings.loop_depth = 16);
        let a = pot(&mut conn, "A");
        let b = pot(&mut conn, "B");
        let root = exchange(&mut conn, &a, &b, 14, None);
        assert_eq!(
            roots::read(&conn, "alice", &root).unwrap().state,
            roots::State::Suspended
        );
    }

    #[test]
    fn wakes_in_the_roots_creation_millisecond_count_toward_suspension() {
        let db = db();
        let mut conn = db.lock();
        settings_with(&mut conn, |settings| {
            settings.loop_no_progress_wakes = 100;
            settings.loop_no_progress_messages = 1000;
        });
        let a = pot(&mut conn, "A");
        let b = pot(&mut conn, "B");
        let room = group(&conn, &a, std::slice::from_ref(&b));
        threads::post_user(&conn, "alice", &room, "Start", vec![], true, "UTC").unwrap();
        let root = last_root(&conn);
        assert_eq!(root.created_at, root.last_progress_at);
        for (pot, turn) in [(&a, "1"), (&b, "2")] {
            let purpose = guard::purpose("pot:x", "dm", turn);
            guard::note_wake(&conn, &root.id, pot, None, &purpose).unwrap();
        }
        // The root and two wakes share the creation millisecond.
        conn.execute(
            "UPDATE causal_root_events SET at=?1 WHERE root_id=?2",
            rusqlite::params![root.created_at, root.id],
        )
        .unwrap();
        assert_eq!(
            roots::read(&conn, "alice", &root.id)
                .unwrap()
                .wakes_since_progress,
            2
        );
        settings_with(&mut conn, |settings| settings.loop_no_progress_wakes = 3);
        guard::note_wake(
            &conn,
            &root.id,
            &a,
            None,
            &guard::purpose("pot:a", "dm", "creation-ms"),
        )
        .unwrap();
        let root = roots::read(&conn, "alice", &root.id).unwrap();
        assert_eq!(root.state, roots::State::Suspended);
        assert!(
            root.suspend_reason
                .as_deref()
                .is_some_and(|reason| reason.contains("3 wakes without progress (3 now)")),
            "{:?}",
            root.suspend_reason
        );
        assert_eq!(root.wakes_since_progress, 3);
    }

    #[test]
    fn progress_orders_same_millisecond_events_after_its_marker() {
        let db = db();
        let mut conn = db.lock();
        settings_with(&mut conn, |settings| {
            settings.loop_no_progress_wakes = 100;
            settings.loop_no_progress_messages = 1000;
        });
        let a = pot(&mut conn, "A");
        let b = pot(&mut conn, "B");
        let root = roots::start(
            &conn,
            "alice",
            &a,
            roots::Origin::UserMessage,
            "message-1",
            None,
            "UTC",
        )
        .unwrap();
        for index in 0..3 {
            guard::note_wake(
                &conn,
                &root.id,
                &a,
                None,
                &guard::purpose("pot:a", "dm", &format!("before:{index}")),
            )
            .unwrap();
        }
        guard::progress(&conn, &root.id, &a, "work_run").unwrap();
        for index in 0..2 {
            guard::note_wake(
                &conn,
                &root.id,
                &a,
                None,
                &guard::purpose("pot:a", "dm", &format!("after:{index}")),
            )
            .unwrap();
        }
        guard::note_message(
            &conn,
            &root.id,
            &a,
            &b,
            &guard::purpose("pot:b", "dm", "after:message"),
        )
        .unwrap();
        // The marker, the wakes before it and the wakes after it all share
        // one millisecond; only insertion order separates them.
        let marker_at: i64 = conn
            .query_row(
                "SELECT at FROM causal_root_events
                 WHERE root_id=?1 AND kind='progress' ORDER BY rowid DESC LIMIT 1",
                [&root.id],
                |r| r.get(0),
            )
            .unwrap();
        conn.execute(
            "UPDATE causal_root_events SET at=?1 WHERE root_id=?2",
            rusqlite::params![marker_at, root.id],
        )
        .unwrap();
        conn.execute(
            "UPDATE causal_roots SET created_at=?2 WHERE id=?1",
            rusqlite::params![root.id, marker_at - 1],
        )
        .unwrap();
        let root = roots::read(&conn, "alice", &root.id).unwrap();
        assert_eq!(
            (root.wakes_since_progress, root.messages_since_progress),
            (2, 1),
            "events before the marker stay out of the streak"
        );
        settings_with(&mut conn, |settings| settings.loop_no_progress_wakes = 3);
        guard::note_wake(
            &conn,
            &root.id,
            &a,
            None,
            &guard::purpose("pot:a", "dm", "after:final"),
        )
        .unwrap();
        let root = roots::read(&conn, "alice", &root.id).unwrap();
        assert_eq!(root.state, roots::State::Suspended);
        assert!(
            root.suspend_reason
                .as_deref()
                .is_some_and(|reason| reason.contains("3 wakes without progress (3 now)")),
            "{:?}",
            root.suspend_reason
        );
        assert_eq!(
            (root.wakes_since_progress, root.messages_since_progress),
            (3, 1)
        );
    }

    #[test]
    fn resume_orders_same_millisecond_events_after_its_marker() {
        let db = db();
        let mut conn = db.lock();
        settings_with(&mut conn, |settings| {
            settings.loop_no_progress_wakes = 4;
            settings.loop_no_progress_messages = 1000;
        });
        let a = pot(&mut conn, "A");
        let b = pot(&mut conn, "B");
        let root = roots::start(
            &conn,
            "alice",
            &a,
            roots::Origin::UserMessage,
            "message-1",
            None,
            "UTC",
        )
        .unwrap();
        for index in 0..4 {
            guard::note_wake(
                &conn,
                &root.id,
                &a,
                None,
                &guard::purpose("pot:a", "dm", &format!("before:{index}")),
            )
            .unwrap();
        }
        assert_eq!(
            roots::read(&conn, "alice", &root.id).unwrap().state,
            roots::State::Suspended
        );
        let resumed = roots::resume(&conn, "alice", &root.id).unwrap();
        assert_eq!(resumed.state, roots::State::Active);
        assert_eq!(
            (
                resumed.wakes_since_progress,
                resumed.messages_since_progress
            ),
            (0, 0),
            "the resume marker resets the prior streak"
        );
        let marker_at: i64 = conn
            .query_row(
                "SELECT at FROM causal_root_events
                 WHERE root_id=?1 AND kind='progress' ORDER BY rowid DESC LIMIT 1",
                [&root.id],
                |r| r.get(0),
            )
            .unwrap();
        // The prior suspension and the queued events share the resume
        // millisecond; they must stay before its marker.
        conn.execute(
            "UPDATE causal_root_events SET at=?1 WHERE root_id=?2",
            rusqlite::params![marker_at, root.id],
        )
        .unwrap();
        conn.execute(
            "UPDATE causal_roots SET created_at=?2 WHERE id=?1",
            rusqlite::params![root.id, marker_at - 1],
        )
        .unwrap();
        assert_eq!(
            roots::read(&conn, "alice", &root.id)
                .unwrap()
                .wakes_since_progress,
            0
        );
        for index in 0..2 {
            guard::note_wake(
                &conn,
                &root.id,
                &a,
                None,
                &guard::purpose("pot:a", "dm", &format!("after:{index}")),
            )
            .unwrap();
        }
        guard::note_message(
            &conn,
            &root.id,
            &a,
            &b,
            &guard::purpose("pot:b", "dm", "after:message"),
        )
        .unwrap();
        conn.execute(
            "UPDATE causal_root_events SET at=?1 WHERE root_id=?2",
            rusqlite::params![marker_at, root.id],
        )
        .unwrap();
        let root = roots::read(&conn, "alice", &root.id).unwrap();
        assert_eq!(root.state, roots::State::Active);
        assert_eq!(
            (root.wakes_since_progress, root.messages_since_progress),
            (2, 1),
            "wakes after the resume count even in its millisecond"
        );
        settings_with(&mut conn, |settings| settings.loop_no_progress_wakes = 3);
        guard::note_wake(
            &conn,
            &root.id,
            &a,
            None,
            &guard::purpose("pot:a", "dm", "after:final"),
        )
        .unwrap();
        let root = roots::read(&conn, "alice", &root.id).unwrap();
        assert_eq!(root.state, roots::State::Suspended);
        assert!(
            root.suspend_reason
                .as_deref()
                .is_some_and(|reason| reason.contains("3 wakes without progress (3 now)")),
            "{:?}",
            root.suspend_reason
        );
        assert_eq!(
            (root.wakes_since_progress, root.messages_since_progress),
            (3, 1)
        );
    }

    #[test]
    fn an_old_resume_without_a_marker_does_not_resurrect_its_streak() {
        let db = db();
        let mut conn = db.lock();
        settings_with(&mut conn, |settings| {
            settings.loop_no_progress_wakes = 100;
            settings.loop_no_progress_messages = 1000;
        });
        let a = pot(&mut conn, "A");
        let root = roots::start(
            &conn,
            "alice",
            &a,
            roots::Origin::UserMessage,
            "message-1",
            None,
            "UTC",
        )
        .unwrap();
        for index in 0..4 {
            guard::note_wake(
                &conn,
                &root.id,
                &a,
                None,
                &guard::purpose("pot:a", "dm", &format!("before:{index}")),
            )
            .unwrap();
        }
        // Simulate a resume from before resume wrote progress markers.
        conn.execute(
            "UPDATE causal_root_events SET at=1000 WHERE root_id=?1",
            [&root.id],
        )
        .unwrap();
        conn.execute(
            "UPDATE causal_roots SET created_at=900,last_progress_at=1000 WHERE id=?1",
            [&root.id],
        )
        .unwrap();
        assert_eq!(
            roots::read(&conn, "alice", &root.id)
                .unwrap()
                .wakes_since_progress,
            0,
            "the fallback boundary clears the prior streak"
        );
        settings_with(&mut conn, |settings| settings.loop_no_progress_wakes = 2);
        guard::note_wake(
            &conn,
            &root.id,
            &a,
            None,
            &guard::purpose("pot:a", "dm", "after"),
        )
        .unwrap();
        let root = roots::read(&conn, "alice", &root.id).unwrap();
        assert_eq!(
            root.state,
            roots::State::Active,
            "the four old wakes do not suspend the root again"
        );
        assert_eq!(root.wakes_since_progress, 1);
    }

    #[test]
    fn a_long_exchange_with_progress_every_few_turns_is_not_suspended() {
        let db = db();
        let mut conn = db.lock();
        settings_with(&mut conn, |settings| {
            settings.loop_depth = 16;
            settings.loop_no_progress_wakes = 10;
            settings.loop_no_progress_messages = 1000;
        });
        let a = pot(&mut conn, "A");
        let b = pot(&mut conn, "B");
        let root = exchange(&mut conn, &a, &b, 10, Some(2));
        let root = roots::read(&conn, "alice", &root).unwrap();
        assert_eq!(root.state, roots::State::Active);
        assert_eq!(root.wakes_since_progress, 0, "progress resets the streak");
    }

    #[test]
    fn a_suspended_root_wakes_nothing_until_the_user_resumes_it() {
        let db = db();
        let mut conn = db.lock();
        settings_with(&mut conn, |settings| {
            settings.loop_depth = 16;
            settings.loop_no_progress_wakes = 4;
            settings.loop_no_progress_messages = 1000;
        });
        let a = pot(&mut conn, "A");
        let b = pot(&mut conn, "B");
        let root = exchange(&mut conn, &a, &b, 3, None);
        assert_eq!(
            roots::read(&conn, "alice", &root).unwrap().state,
            roots::State::Suspended
        );
        // Another message still stores and queues, but nothing is delivered;
        // and no pot operation can lift the suspension.
        threads::post_pot(&conn, "alice", &a, Target::Pot(&b), "again", vec![], None).unwrap();
        settle(&conn, &b);
        assert!(claim(&conn, &b).is_none());
        assert!(
            crate::pots::ops::parse_op("pot.causal_root.resume", &json!({})).is_none(),
            "pots have no operation to resume a root"
        );
        assert_eq!(
            roots::read(&conn, "alice", &root).unwrap().state,
            roots::State::Suspended
        );
        // Only the user's resume does.
        let resumed = roots::resume(&conn, "alice", &root).unwrap();
        assert_eq!(resumed.state, roots::State::Active);
        assert_eq!(resumed.wakes_since_progress, 0);
        assert!(claim(&conn, &b).is_some(), "the queued wake delivers again");
    }

    #[test]
    fn stopping_a_root_fails_its_queued_wakes() {
        let db = db();
        let mut conn = db.lock();
        let a = pot(&mut conn, "A");
        let direct = threads::direct(&conn, "alice", &a).unwrap();
        threads::post_user(&conn, "alice", &direct.id, "Go", vec![], false, "UTC").unwrap();
        let root = last_root(&conn);
        let wake = queued_wake(&conn, &a).unwrap();
        let stopped = roots::stop(&conn, "alice", &root.id).unwrap();
        assert_eq!(stopped.state, roots::State::Stopped);
        let state: String = conn
            .query_row("SELECT state FROM pot_wakes WHERE id=?1", [&wake], |r| {
                r.get(0)
            })
            .unwrap();
        assert_eq!(state, "failed");
        assert!(claim(&conn, &a).is_none());
        assert_eq!(
            roots::resume(&conn, "alice", &root.id).unwrap_err().code,
            "root_stopped"
        );
    }

    #[test]
    fn a_decision_still_stands_after_its_root_was_stopped() {
        use crate::pots::approvals::{self, Answer, Decision};
        let db = db();
        let mut conn = db.lock();
        let a = create(&mut conn, "alice", input("Tester")).unwrap().id;
        let direct = threads::direct(&conn, "alice", &a).unwrap();
        threads::post_user(&conn, "alice", &direct.id, "Fix CI", vec![], false, "UTC").unwrap();
        let root = last_root(&conn);
        claim(&conn, &a).unwrap();
        let approval = approvals::request(
            &conn,
            "alice",
            &a,
            serde_json::from_value(json!({ "workTitle": "Fix", "workspaceId": "node:repo",
                "instruction": "Fix the build.",
                "provider": "oauth:openai-codex", "model": "claude-opus-5" }))
            .unwrap(),
        )
        .unwrap();
        roots::stop(&conn, "alice", &root.id).unwrap();
        let answered = approvals::answer(
            &mut conn,
            "alice",
            &approval.id,
            Answer {
                answer: Decision::AllowOnce,
                reason: None,
                instruction_digest: Some(crate::util::sha256_hex("Fix the build.")),
            },
        )
        .unwrap();
        assert_eq!(answered.state, approvals::ApprovalState::AllowedOnce);
        let wakes: i64 = conn
            .query_row(
                "SELECT count(*) FROM pot_wakes WHERE source='approval'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(wakes, 0, "the stopped root takes nothing more");
    }

    #[test]
    fn a_wake_carries_its_root_and_depth() {
        let db = db();
        let mut conn = db.lock();
        let a = pot(&mut conn, "A");
        let b = pot(&mut conn, "B");
        let root = start(&mut conn, &a, std::slice::from_ref(&b));
        let (from, depth): (String, i64) = conn
            .query_row(
                "SELECT causal_root,depth FROM pot_wakes WHERE pot_id=?1 AND state='delivering'",
                [&a],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        assert_eq!((from.as_str(), depth), (root.as_str(), 0));
        threads::post_pot(&conn, "alice", &a, Target::Pot(&b), "next", vec![], None).unwrap();
        let (child, depth): (String, i64) = conn
            .query_row(
                "SELECT causal_root,depth FROM pot_wakes WHERE pot_id=?1
                 ORDER BY created_at DESC, rowid DESC LIMIT 1",
                [&b],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        assert_eq!((child.as_str(), depth), (root.as_str(), 1));
    }
}

mod hints {
    use crate::test_support::app_with_models;
    use futures_util::StreamExt;
    use serde_json::{Value, json};
    use tokio_tungstenite::tungstenite::{Message, client::IntoClientRequest};

    async fn serve(app: crate::app::AppState) -> std::net::SocketAddr {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let router = crate::app::router(app);
        tokio::spawn(async move {
            axum::serve(
                listener,
                router.into_make_service_with_connect_info::<std::net::SocketAddr>(),
            )
            .await
            .unwrap();
        });
        address
    }

    async fn connect(
        address: std::net::SocketAddr,
        query: &str,
        user: &str,
    ) -> tokio_tungstenite::WebSocketStream<tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>>
    {
        let mut request = format!("ws://{address}/api/hints?{query}")
            .into_client_request()
            .unwrap();
        let headers = request.headers_mut();
        headers.insert("host", "a.example".parse().unwrap());
        headers.insert("origin", "https://a.example".parse().unwrap());
        headers.insert("x-pirc-user", user.parse().unwrap());
        headers.insert(crate::capabilities::HEADER, "test/2".parse().unwrap());
        tokio_tungstenite::connect_async(request).await.unwrap().0
    }

    async fn next(
        socket: &mut tokio_tungstenite::WebSocketStream<
            tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>,
        >,
    ) -> Message {
        tokio::time::timeout(std::time::Duration::from_secs(5), socket.next())
            .await
            .expect("a frame in time")
            .unwrap()
            .unwrap()
    }

    type Socket = tokio_tungstenite::WebSocketStream<
        tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>,
    >;

    /// A handshake with exactly these headers: the socket, or the HTTP status
    /// that refused the upgrade.
    async fn handshake(
        address: std::net::SocketAddr,
        path: &str,
        headers: &[(&str, &str)],
    ) -> Result<Socket, u16> {
        let mut request = format!("ws://{address}{path}")
            .into_client_request()
            .unwrap();
        for (name, value) in headers {
            request.headers_mut().insert(
                axum::http::HeaderName::from_bytes(name.as_bytes()).unwrap(),
                value.parse().unwrap(),
            );
        }
        match tokio_tungstenite::connect_async(request).await {
            Ok((socket, _)) => Ok(socket),
            Err(tokio_tungstenite::tungstenite::Error::Http(response)) => {
                Err(response.status().as_u16())
            }
            Err(error) => panic!("{error}"),
        }
    }

    #[tokio::test]
    async fn a_browser_names_its_client_in_the_query_of_every_socket() {
        let (app, _dir) = app_with_models(json!({}));
        let address = serve(app.clone()).await;
        let browser = [
            ("host", "a.example"),
            ("origin", "https://a.example"),
            ("x-pirc-user", "alice"),
        ];
        // Browsers cannot set `X-Pirc-Client` on a WebSocket: the hint socket
        // takes `client` in its query, and the event socket too (its session
        // is unknown, so it opens and closes 4404 rather than being refused
        // for its client).
        let mut hints = handshake(
            address,
            "/api/hints?directory=1&pots=1&client=pirc-app%2F2",
            &browser,
        )
        .await
        .unwrap();
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        app.pots_changed("alice");
        let Message::Text(text) = next(&mut hints).await else {
            panic!("a text frame")
        };
        assert_eq!(
            serde_json::from_str::<Value>(&text).unwrap()["type"],
            "pots_changed"
        );
        let mut events = handshake(
            address,
            "/api/events?sessionId=session_missing&client=pirc-app%2F2",
            &browser,
        )
        .await
        .unwrap();
        match next(&mut events).await {
            Message::Close(Some(frame)) => assert_eq!(u16::from(frame.code), 4404),
            other => panic!("expected a close, got {other:?}"),
        }
        // A client of another version is refused before the upgrade.
        assert_eq!(
            handshake(address, "/api/hints?pots=1&client=pirc-app%2F1", &browser)
                .await
                .err(),
            Some(426)
        );
        // A kind this Gateway does not know is one a newer app asks for: it
        // is ignored, and the socket still delivers the kinds that are known.
        let mut newer = handshake(
            address,
            "/api/hints?pots=1&someFutureKind=1&client=pirc-app%2F2",
            &browser,
        )
        .await
        .unwrap();
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        app.pots_changed("alice");
        let Message::Text(text) = next(&mut newer).await else {
            panic!("a text frame")
        };
        assert_eq!(
            serde_json::from_str::<Value>(&text).unwrap()["type"],
            "pots_changed"
        );
        // A request that names only unknown kinds asks for nothing, and a
        // malformed value for an unknown name is still refused.
        for query in [
            "someFutureKind=1",
            "pots=1&other=yes",
            "pots=1&other=1&other=1",
        ] {
            let mut refused = handshake(
                address,
                &format!("/api/hints?{query}&client=pirc-app%2F2"),
                &browser,
            )
            .await
            .unwrap();
            match next(&mut refused).await {
                Message::Close(Some(frame)) => assert_eq!(u16::from(frame.code), 4400, "{query}"),
                other => panic!("{query}: expected a close, got {other:?}"),
            }
        }
    }

    #[tokio::test]
    async fn the_thread_replies_hint_names_the_thread_and_only_the_owners() {
        let (app, _dir) = app_with_models(json!({}));
        let address = serve(app.clone()).await;
        let mut alice = connect(address, "threadReplies=1&pots=1", "alice").await;
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        app.thread_replies_changed("bob", "thread-of-bob");
        app.thread_replies_changed("alice", "thread-1");
        let Message::Text(text) = next(&mut alice).await else {
            panic!("a text frame")
        };
        assert_eq!(
            serde_json::from_str::<Value>(&text).unwrap(),
            json!({ "type": "thread_replies_changed", "threadId": "thread-1" })
        );
        // Kinds that name nothing keep their plain frame.
        app.pots_changed("alice");
        let Message::Text(text) = next(&mut alice).await else {
            panic!("a text frame")
        };
        assert_eq!(
            serde_json::from_str::<Value>(&text).unwrap(),
            json!({ "type": "pots_changed" })
        );
    }

    #[tokio::test]
    async fn the_proposals_hint_reaches_only_its_owner() {
        let (app, _dir) = app_with_models(json!({}));
        let address = serve(app.clone()).await;
        let mut alice = connect(address, "proposals=1", "alice").await;
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        app.proposals_changed("bob");
        app.pots_changed("alice");
        app.proposals_changed("alice");
        let Message::Text(text) = next(&mut alice).await else {
            panic!("a text frame")
        };
        assert_eq!(
            serde_json::from_str::<Value>(&text).unwrap(),
            json!({ "type": "proposals_changed" })
        );
    }

    #[tokio::test]
    async fn the_capabilities_list_the_hint_kinds_the_socket_takes() {
        let (app, _dir) = app_with_models(json!({}));
        let (status, capabilities) =
            crate::test_support::call(&app, "GET", "/api/capabilities", Some("alice"), None, None)
                .await;
        assert_eq!(status, 200);
        let kinds: Vec<&str> = capabilities["hintKinds"]
            .as_array()
            .expect("hintKinds")
            .iter()
            .map(|kind| kind.as_str().unwrap())
            .collect();
        assert_eq!(kinds, crate::sockets::HINT_NAMES);
        assert!(kinds.contains(&"updates") && kinds.contains(&"devices"));
    }

    #[tokio::test]
    async fn an_app_with_a_device_token_names_its_client_in_the_query() {
        let (app, _dir) = app_with_models(json!({}));
        let address = serve(app.clone()).await;
        let (_, token) = app.devices.create("alice", "Phone").unwrap();
        let bearer = format!("Bearer {token}");
        // A device token is sent without an Origin and needs none.
        let mut socket = handshake(
            address,
            "/api/hints?pots=1&client=pirc-app%2F2",
            &[("host", "a.example"), ("authorization", bearer.as_str())],
        )
        .await
        .unwrap();
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        app.pots_changed("alice");
        let Message::Text(text) = next(&mut socket).await else {
            panic!("a text frame")
        };
        assert_eq!(
            serde_json::from_str::<Value>(&text).unwrap()["type"],
            "pots_changed"
        );
    }

    #[tokio::test]
    async fn a_browser_socket_without_an_origin_is_refused_before_the_upgrade() {
        let (app, _dir) = app_with_models(json!({}));
        let address = serve(app).await;
        let without_origin = [
            ("host", "a.example"),
            ("x-pirc-user", "alice"),
            (crate::capabilities::HEADER, "test/2"),
        ];
        for path in [
            "/api/hints?pots=1",
            "/api/events?sessionId=session_missing",
            "/api/sessions/session_missing/terminals/t/stream",
            "/api/sessions/session_missing/browser/stream",
        ] {
            assert_eq!(
                handshake(address, path, &without_origin).await.err(),
                Some(403),
                "{path}"
            );
        }
        // An Origin that is not allowed is refused the same way.
        let mut foreign = without_origin.to_vec();
        foreign.push(("origin", "https://evil.example"));
        assert_eq!(
            handshake(address, "/api/hints?pots=1", &foreign)
                .await
                .err(),
            Some(403)
        );
    }

    #[tokio::test]
    async fn a_hint_socket_needs_no_session_and_hears_only_its_owner() {
        let (app, _dir) = app_with_models(json!({}));
        let address = serve(app.clone()).await;
        let mut alice = connect(address, "pots=1&threads=1&causalRoots=1&devices=1", "alice").await;
        // Give the server a moment to subscribe before the first hint.
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        app.pots_changed("bob");
        app.causal_roots_changed("bob");
        app.approvals_changed("alice");
        app.threads_changed("alice");
        app.pots_changed("alice");
        app.causal_roots_changed("alice");
        app.hints.devices.notify(&"bob".to_owned());
        app.hints.devices.notify(&"alice".to_owned());
        let mut kinds = Vec::new();
        for _ in 0..4 {
            let Message::Text(text) = next(&mut alice).await else {
                panic!("a text frame")
            };
            let frame: Value = serde_json::from_str(&text).unwrap();
            kinds.push(frame["type"].as_str().unwrap().to_owned());
        }
        assert_eq!(
            kinds,
            [
                "threads_changed",
                "pots_changed",
                "causal_roots_changed",
                "devices_changed"
            ]
        );

        // Asking for nothing, or for something malformed, closes the socket.
        for query in ["", "pots=1&sessionId=s1", "pots=yes"] {
            let mut socket = connect(address, query, "alice").await;
            match next(&mut socket).await {
                Message::Close(Some(frame)) => assert_ne!(u16::from(frame.code), 1000, "{query}"),
                other => panic!("{query}: expected a close, got {other:?}"),
            }
        }
    }
}

mod dispatch {
    use super::super::{observe, work};
    use crate::db::Store;

    /// A pot observing a conversation, and the event of a run that finished
    /// in it.
    fn observed_run(app: &crate::app::AppState, pots: &[&str]) {
        let conn = app.db.lock();
        let session = conn
            .create_session("node:repo", "node://node/o1", "node", "o1", "alice")
            .unwrap()
            .id;
        for pot in pots {
            conn.execute(
                "INSERT INTO pot_observe_scopes(pot_id,kind,ref,lead) VALUES(?1,'session',?2,0)",
                [pot, session.as_str()],
            )
            .unwrap();
        }
        observe::emit_session(
            &conn,
            &session,
            observe::SessionCondition::RunFinished,
            "1",
            "UTC",
        )
        .unwrap();
    }

    fn start(title: &str) -> work::Open {
        serde_json::from_value(serde_json::json!({
            "workspaceId": "node:repo", "title": title, "instruction": "Fix the failure.",
        }))
        .unwrap()
    }

    #[tokio::test]
    async fn a_start_that_names_no_event_still_claims_the_one_being_handled() {
        let (app, _dir, _fake) = super::work::setup_for_dispatch();
        let first = super::work::pot_for_dispatch(&app, "Tester");
        let second = super::work::pot_for_dispatch(&app, "Helper");
        observed_run(&app, &[&first, &second]);
        // Both pots are handling the event's wake.
        app.db
            .lock()
            .execute(
                "UPDATE pot_wakes SET state='delivered' WHERE source='event'",
                [],
            )
            .unwrap();
        work::open(&app, "alice", &first, start("Fix it"))
            .await
            .unwrap();
        let refused = work::open(&app, "alice", &second, start("Fix it too"))
            .await
            .unwrap_err();
        assert_eq!(refused.code, "already_handled");
    }

    #[tokio::test]
    async fn an_ended_work_no_longer_counts_against_the_limit() {
        let (app, _dir, _fake) = super::work::setup_for_dispatch();
        let pot = super::work::pot_for_dispatch(&app, "Tester");
        app.db
            .lock()
            .execute("UPDATE pot_permissions SET max_concurrent_works=1", [])
            .unwrap();
        let started = work::open(&app, "alice", &pot, start("First"))
            .await
            .unwrap();
        assert_eq!(started["state"], "started");
        let session: String = app
            .db
            .lock()
            .query_row("SELECT session_id FROM pot_works", [], |r| r.get(0))
            .unwrap();
        let refused = work::open(&app, "alice", &pot, start("Second"))
            .await
            .unwrap_err();
        assert_eq!(refused.code, "limit_reached");
        std::thread::sleep(std::time::Duration::from_millis(5));
        app.db.lock().mark_session_activity(&session).unwrap();
        work::open(&app, "alice", &pot, start("Second"))
            .await
            .unwrap();
    }

    #[tokio::test]
    async fn a_run_that_ended_while_its_node_was_away_reaches_the_observer() {
        use pirc_protocol::{SessionActivity, SessionRun};
        let (app, _dir, _fake) = super::work::setup_for_dispatch();
        let pot = super::work::pot_for_dispatch(&app, "Tester");
        let session = {
            let conn = app.db.lock();
            let session = conn
                .create_session("node:repo", "node://node/o1", "node", "o1", "alice")
                .unwrap()
                .id;
            conn.execute(
                "INSERT INTO pot_observe_scopes(pot_id,kind,ref,lead) VALUES(?1,'session',?2,0)",
                rusqlite::params![pot, session],
            )
            .unwrap();
            session
        };
        let running = [SessionActivity {
            id: "o1".into(),
            run: Some(SessionRun::Running),
            write_lease: None,
        }];
        let node = app.nodes.get("node").unwrap();
        app.on_node_register(&node);
        app.on_node_activity("node", &running);
        app.on_node_disconnect("node");
        app.on_node_register(&node);
        app.on_node_activity("node", &[]);
        let seen: Vec<String> = app
            .db
            .lock()
            .prepare("SELECT condition_key FROM obs_events WHERE source_ref=?1")
            .unwrap()
            .query_map([&session], |r| r.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap();
        assert_eq!(seen, ["run_finished"]);
    }

    #[tokio::test]
    async fn one_pot_handles_an_events_purpose_and_a_take_over_frees_it() {
        let (app, _dir, fake) = super::work::setup_for_dispatch();
        let first = super::work::pot_for_dispatch(&app, "Tester");
        let second = super::work::pot_for_dispatch(&app, "Helper");
        let event = {
            let conn = app.db.lock();
            let observed = conn
                .create_session("node:repo", "node://node/o1", "node", "o1", "alice")
                .unwrap()
                .id;
            observe::emit_session(
                &conn,
                &observed,
                observe::SessionCondition::RunFinished,
                "1",
                "UTC",
            )
            .unwrap();
            conn.query_row("SELECT id FROM obs_events", [], |r| r.get::<_, String>(0))
                .unwrap()
        };
        let open = |event: &str| -> work::Open {
            serde_json::from_value(serde_json::json!({
                "workspaceId": "node:repo", "title": "Fix it", "instruction": "Fix the failure.", "eventId": event,
            }))
            .unwrap()
        };
        let started = work::open(&app, "alice", &first, open(&event))
            .await
            .unwrap();
        assert_eq!(started["state"], "started");
        let refused = work::open(&app, "alice", &second, open(&event))
            .await
            .unwrap_err();
        assert_eq!(refused.code, "already_handled");
        assert!(refused.message.contains("Tester"), "{}", refused.message);
        // An event that did not reach the pot cannot be claimed.
        assert_eq!(
            work::open(&app, "alice", &second, open("obs_unknown"))
                .await
                .unwrap_err()
                .status,
            404
        );
        // The user takes the first work over: the purpose is free again.
        let work_id = started["work"]["id"].as_str().unwrap().to_owned();
        work::take_over(&app.db.lock(), "alice", &work_id).unwrap();
        assert_eq!(
            work::open(&app, "alice", &second, open(&event))
                .await
                .unwrap()["state"],
            "started"
        );
        assert_eq!(*fake.sessions_started(), 2);
    }
}

mod handover {
    use super::super::handover::{self, Fit, ItemKind, NewHandover, ProposedBy, To};
    use super::super::threads::{self, GroupInput};
    use super::*;
    use rusqlite::params;

    pub(super) struct World {
        pub(super) db: Db,
        pub(super) a: String,
        pub(super) b: String,
        work_here: String,
        work_elsewhere: String,
        pub(super) group: String,
    }

    pub(super) fn world() -> World {
        let db = db();
        let (a, b, work_here, work_elsewhere, group) = {
            let mut conn = db.lock();
            let a = create(&mut conn, "alice", input("Tester")).unwrap().id;
            let b = create(&mut conn, "alice", input("Helper")).unwrap().id;
            for (id, workspace) in [("w-here", "node:repo"), ("w-else", "node:other")] {
                conn.execute(
                    "INSERT INTO pot_works(id,owner_user,pot_id,session_id,workspace_id,title,provider,model,created_at,updated_at)
                     VALUES(?1,'alice',?2,?1,?3,?1,'p','m',0,0)",
                    params![id, a, workspace],
                )
                .unwrap();
            }
            conn.execute(
                "INSERT INTO pot_reminders(id,pot_id,owner_user,note,due_at,created_at) VALUES('r1',?1,'alice','Check CI',?2,0)",
                params![a, crate::util::now_ms() + 3_600_000],
            )
            .unwrap();
            let group = threads::create_group(
                &conn,
                "alice",
                GroupInput {
                    name: "Release".into(),
                    avatar_color: None,
                    avatar_custom_color: None,
                    avatar_image: None,
                    host_pot_id: a.clone(),
                    member_pot_ids: vec![b.clone()],
                    project_id: None,
                },
            )
            .unwrap()
            .id;
            (a, b, "w-here".to_owned(), "w-else".to_owned(), group)
        };
        World {
            db,
            a,
            b,
            work_here,
            work_elsewhere,
            group,
        }
    }

    fn to_pot(id: &str) -> To {
        To::Pot {
            pot_id: id.to_owned(),
        }
    }

    fn propose(
        conn: &rusqlite::Connection,
        from: &str,
        to: To,
        by: ProposedBy,
    ) -> handover::Handover {
        handover::propose(
            conn,
            "alice",
            NewHandover {
                from_pot_id: from.into(),
                to,
                items: None,
                reason: String::new(),
            },
            by,
        )
        .unwrap()
    }

    fn fit_of(h: &handover::Handover, kind: ItemKind, r#ref: &str) -> Fit {
        h.items
            .iter()
            .find(|i| i.kind == kind && (r#ref.is_empty() || i.r#ref == r#ref))
            .unwrap()
            .fit
    }

    #[test]
    fn what_fits_moves_to_the_receiver_and_the_rest_stops() {
        let w = world();
        let mut conn = w.db.lock();
        let h = propose(&conn, &w.a, to_pot(&w.b), ProposedBy::User);
        assert_eq!(
            h.items.len(),
            6,
            "two responsibilities, a reminder, two works, a group"
        );
        assert_eq!(fit_of(&h, ItemKind::Responsibility, ""), Fit::Ok);
        assert_eq!(fit_of(&h, ItemKind::Work, &w.work_here), Fit::Ok);
        assert_eq!(
            fit_of(&h, ItemKind::Work, &w.work_elsewhere),
            Fit::Stop,
            "no location there"
        );
        assert_eq!(fit_of(&h, ItemKind::GroupHost, &w.group), Fit::Ok);
        let before_b = read(&conn, "alice", &w.b).unwrap().revision;
        let (applied, kick) = handover::confirm(&mut conn, "alice", &h.id, h.revision).unwrap();
        assert_eq!(applied.state, "applied");
        assert_eq!(kick.as_deref(), Some(w.b.as_str()));
        // The user proposed it: the receiver's run is the user's.
        let origin: String = conn
            .query_row(
                "SELECT origin FROM pot_wakes WHERE pot_id=?1 AND source='handover' ORDER BY rowid DESC LIMIT 1",
                [&w.b],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(origin, "user");
        // The wake keeps its own input trust for the provider envelope.
        let (input_trust, details): (String, String) = conn
            .query_row(
                "SELECT input_trust, details_json FROM pot_wakes WHERE pot_id=?1 AND source='handover' ORDER BY rowid DESC LIMIT 1",
                [&w.b],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        let details: serde_json::Value = serde_json::from_str(&details).unwrap();
        assert_eq!(details["inputTrust"], json!(input_trust));
        let b = read(&conn, "alice", &w.b).unwrap();
        assert_eq!(b.input.work.responsibilities.len(), 4);
        assert_eq!(b.revision, before_b + 1);
        assert!(
            read(&conn, "alice", &w.a)
                .unwrap()
                .input
                .work
                .responsibilities
                .is_empty()
        );
        let owner_of = |sql: &str| -> String { conn.query_row(sql, [], |r| r.get(0)).unwrap() };
        assert_eq!(
            owner_of("SELECT pot_id FROM pot_works WHERE id='w-here'"),
            w.b
        );
        assert_eq!(
            owner_of("SELECT pot_id FROM pot_works WHERE id='w-else'"),
            w.a,
            "a stop stays"
        );
        assert_eq!(
            owner_of("SELECT pot_id FROM pot_reminders WHERE id='r1'"),
            w.b
        );
        assert_eq!(
            threads::get(&conn, "alice", &w.group)
                .unwrap()
                .host_pot_id
                .as_deref(),
            Some(w.b.as_str())
        );
        let wake: String = conn
            .query_row(
                "SELECT source FROM pot_wakes WHERE pot_id=?1",
                [&w.b],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(wake, "handover");
        // Decided once only.
        assert_eq!(
            handover::confirm(&mut conn, "alice", &h.id, applied.revision)
                .unwrap_err()
                .code,
            "already_decided"
        );
        assert_eq!(handover::get(&conn, "bob", &h.id).unwrap_err().status, 404);
    }

    #[test]
    fn a_receiver_that_may_do_less_narrows_and_fits_are_checked_again_at_apply() {
        let w = world();
        let mut conn = w.db.lock();
        conn.execute(
            "UPDATE pot_permissions SET reach='observe' WHERE pot_id=?1",
            [&w.b],
        )
        .unwrap();
        let h = propose(&conn, &w.a, to_pot(&w.b), ProposedBy::User);
        assert_eq!(fit_of(&h, ItemKind::Responsibility, ""), Fit::Narrowed);
        assert_eq!(fit_of(&h, ItemKind::Work, &w.work_here), Fit::Stop);
        // Back to work reach, but the location is removed before the user confirms.
        conn.execute(
            "UPDATE pot_permissions SET reach='work' WHERE pot_id=?1",
            [&w.b],
        )
        .unwrap();
        let h = propose(&conn, &w.a, to_pot(&w.b), ProposedBy::User);
        assert_eq!(fit_of(&h, ItemKind::Work, &w.work_here), Fit::Ok);
        conn.execute("DELETE FROM pot_work_locations WHERE pot_id=?1", [&w.b])
            .unwrap();
        let (applied, _) = handover::confirm(&mut conn, "alice", &h.id, h.revision).unwrap();
        assert_eq!(fit_of(&applied, ItemKind::Work, &w.work_here), Fit::Stop);
        let still: String = conn
            .query_row("SELECT pot_id FROM pot_works WHERE id='w-here'", [], |r| {
                r.get(0)
            })
            .unwrap();
        assert_eq!(still, w.a);
        // A stale revision is refused; a rejected handover moves nothing.
        let h = propose(&conn, &w.a, to_pot(&w.b), ProposedBy::User);
        assert_eq!(
            handover::confirm(&mut conn, "alice", &h.id, h.revision + 1)
                .unwrap_err()
                .code,
            "revision_conflict"
        );
        assert_eq!(
            handover::reject(&conn, "alice", &h.id).unwrap().state,
            "rejected"
        );
    }

    #[test]
    fn to_the_user_works_are_taken_over_and_the_rest_stops() {
        let w = world();
        let mut conn = w.db.lock();
        let h = propose(&conn, &w.a, To::User, ProposedBy::User);
        assert_eq!(fit_of(&h, ItemKind::Work, &w.work_here), Fit::Ok);
        assert_eq!(fit_of(&h, ItemKind::Responsibility, ""), Fit::Stop);
        handover::confirm(&mut conn, "alice", &h.id, h.revision).unwrap();
        let state: String = conn
            .query_row("SELECT state FROM pot_works WHERE id='w-here'", [], |r| {
                r.get(0)
            })
            .unwrap();
        assert_eq!(state, "taken_over");
        assert_eq!(
            read(&conn, "alice", &w.a)
                .unwrap()
                .input
                .work
                .responsibilities
                .len(),
            2
        );
    }

    #[test]
    fn a_pot_cannot_hand_an_item_straight_back_but_the_user_can() {
        let w = world();
        let mut conn = w.db.lock();
        let h = propose(&conn, &w.a, to_pot(&w.b), ProposedBy::User);
        handover::confirm(&mut conn, "alice", &h.id, h.revision).unwrap();
        // B, as a pot, tries to hand the reminder and the work back to A.
        let back = propose(&conn, &w.b, to_pot(&w.a), ProposedBy::Pot);
        assert_eq!(fit_of(&back, ItemKind::Reminder, "r1"), Fit::Stop);
        assert_eq!(fit_of(&back, ItemKind::Responsibility, ""), Fit::Stop);
        assert!(
            back.items
                .iter()
                .all(|i| i.reason.as_deref().unwrap_or("").contains("recently"))
        );
        // The user can.
        let by_user = propose(&conn, &w.b, to_pot(&w.a), ProposedBy::User);
        assert_eq!(fit_of(&by_user, ItemKind::Reminder, "r1"), Fit::Ok);
        // Nothing to hand over, and no handover to oneself.
        assert_eq!(
            handover::propose(
                &conn,
                "alice",
                NewHandover {
                    from_pot_id: w.a.clone(),
                    to: to_pot(&w.a),
                    items: None,
                    reason: String::new()
                },
                ProposedBy::User
            )
            .unwrap_err()
            .status,
            400
        );
    }
}

mod retire {
    use super::super::retire::{self, Mode, Plan, Retire};
    use super::super::threads;
    use super::*;
    use rusqlite::params;

    fn targets(b: &str) -> Vec<retire::ItemTarget> {
        serde_json::from_value(json!([
            { "kind": "work", "ref": "w-here", "to": { "kind": "pot", "potId": b } },
        ]))
        .unwrap()
    }

    fn count(conn: &rusqlite::Connection, sql: &str) -> i64 {
        conn.query_row(sql, [], |r| r.get(0)).unwrap()
    }

    #[test]
    fn the_preview_shows_every_item_and_changes_nothing() {
        let w = super::handover::world();
        let conn = w.db.lock();
        let mut chosen: Vec<retire::ItemTarget> = serde_json::from_value(json!([
            { "kind": "work", "ref": "w-here", "to": { "kind": "pot", "potId": w.b } },
            { "kind": "work", "ref": "w-else", "to": { "kind": "pot", "potId": w.b } },
        ]))
        .unwrap();
        let activity_before = count(&conn, "SELECT count(*) FROM pot_activity");
        let shown = retire::preview(
            &conn,
            "alice",
            &w.a,
            &Plan {
                mode: Mode::Delete,
                targets: chosen.clone(),
            },
        )
        .unwrap();
        let items = shown["items"].as_array().unwrap();
        assert_eq!(items.len(), 6);
        let fit = |r: &str| items.iter().find(|i| i["ref"] == r).unwrap()["fit"].clone();
        assert_eq!(fit("w-here"), "ok");
        assert_eq!(fit("w-else"), "stop");
        assert_eq!(fit("r1"), "stop", "no target: it stays with the pot");
        assert!(
            shown["stops"]
                .as_array()
                .unwrap()
                .iter()
                .any(|s| s.as_str().unwrap().contains("goes to the trash"))
        );
        assert_eq!(count(&conn, "SELECT count(*) FROM pot_handovers"), 0);
        assert_eq!(
            count(&conn, "SELECT count(*) FROM pot_activity"),
            activity_before
        );
        // A target must name something the pot holds.
        chosen.push(
            serde_json::from_value(
                json!({ "kind": "work", "ref": "nope", "to": { "kind": "user" } }),
            )
            .unwrap(),
        );
        assert_eq!(
            retire::preview(
                &conn,
                "alice",
                &w.a,
                &Plan {
                    mode: Mode::Delete,
                    targets: chosen
                }
            )
            .unwrap_err()
            .status,
            400
        );
    }

    #[test]
    fn archiving_hands_over_drops_the_rest_and_stops_wakes() {
        let w = super::handover::world();
        let mut conn = w.db.lock();
        let direct = threads::direct(&conn, "alice", &w.a).unwrap();
        threads::post_user(
            &conn,
            "alice",
            &direct.id,
            "Still there?",
            vec![],
            false,
            "UTC",
        )
        .unwrap();
        let revision = read(&conn, "alice", &w.a).unwrap().revision;
        let stale = Retire {
            mode: Mode::Archive,
            revision: revision + 1,
            targets: vec![],
        };
        assert_eq!(
            retire::retire(&mut conn, "alice", &w.a, stale, None)
                .unwrap_err()
                .code,
            "revision_conflict"
        );
        let mut chosen = targets(&w.b);
        chosen.push(
            serde_json::from_value(
                json!({ "kind": "group_host", "ref": w.group, "to": { "kind": "pot", "potId": w.b } }),
            )
            .unwrap(),
        );
        for item in retire::to_nobody(&conn, "alice", &w.a) {
            if !chosen.iter().any(|t| t.r#ref == item.r#ref) {
                chosen.push(item);
            }
        }
        let done = retire::retire(
            &mut conn,
            "alice",
            &w.a,
            Retire {
                mode: Mode::Archive,
                revision,
                targets: chosen,
            },
            None,
        )
        .unwrap();
        assert_eq!(done.woken, vec![w.b.clone()]);
        assert_eq!(done.result["pot"]["state"], "archived");
        let pot_of = |id: &str| -> String {
            conn.query_row("SELECT pot_id FROM pot_works WHERE id=?1", [id], |r| {
                r.get(0)
            })
            .unwrap()
        };
        assert_eq!(pot_of("w-here"), w.b);
        let state: String = conn
            .query_row("SELECT state FROM pot_works WHERE id='w-else'", [], |r| {
                r.get(0)
            })
            .unwrap();
        assert_eq!(state, "taken_over", "no target: the user takes it");
        assert_eq!(count(&conn, "SELECT count(*) FROM pot_reminders"), 0);
        assert_eq!(
            threads::get(&conn, "alice", &w.group).unwrap().host_pot_id,
            Some(w.b.clone())
        );
        let failed: String = conn
            .query_row("SELECT state FROM pot_wakes WHERE pot_id=?1", [&w.a], |r| {
                r.get(0)
            })
            .unwrap();
        assert_eq!(failed, "failed");
        // Responsibilities without a target stay with the archived pot.
        assert_eq!(
            read(&conn, "alice", &w.a)
                .unwrap()
                .input
                .work
                .responsibilities
                .len(),
            2
        );
    }

    #[test]
    fn a_deleted_pot_leaves_its_name_on_what_outlives_it() {
        let w = super::handover::world();
        let mut conn = w.db.lock();
        let direct = threads::direct(&conn, "alice", &w.a).unwrap();
        conn.execute(
            "INSERT INTO pot_wakes(id,pot_id,owner_user,source,thread_id,content,state,reply,created_at)
             VALUES('wk','{a}','alice','user',?1,'hi','settled','Hello from Tester',0)"
                .replace("{a}", &w.a)
                .as_str(),
            params![w.group],
        )
        .unwrap();
        threads::post_reply(&conn, "wk").unwrap().unwrap();
        let revision = read(&conn, "alice", &w.a).unwrap().revision;
        let (done, _) = retire::retire_for_good(
            &mut conn,
            "alice",
            &w.a,
            Retire {
                mode: Mode::Delete,
                revision,
                targets: serde_json::from_value(json!([
                    { "kind": "group_host", "ref": w.group, "to": { "kind": "pot", "potId": w.b } },
                    { "kind": "work", "ref": "w-here", "to": { "kind": "none" } },
                    { "kind": "work", "ref": "w-else", "to": { "kind": "none" } },
                    { "kind": "reminder", "ref": "r1", "to": { "kind": "none" } },
                ]))
                .unwrap(),
            },
        )
        .unwrap();
        assert_eq!(done.result["deleted"], true);
        assert_eq!(read(&conn, "alice", &w.a).unwrap_err().status, 404);
        // Its conversation with the user is gone with it.
        assert_eq!(
            threads::get(&conn, "alice", &direct.id).unwrap_err().status,
            404
        );
        let messages = threads::messages(&conn, "alice", &w.group, None).unwrap();
        assert_eq!(messages[0].author_name.as_deref(), Some("Tester"));
        let kinds: Vec<(Option<String>, String, String)> = conn
            .prepare("SELECT pot_id, pot_name, kind FROM pot_activity WHERE pot_name='Tester' ORDER BY rowid")
            .unwrap()
            .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap();
        assert!(!kinds.is_empty());
        assert!(
            kinds
                .iter()
                .all(|(pot, name, _)| pot.is_none() && name == "Tester")
        );
        assert!(threads::get(&conn, "alice", &w.group).is_ok());
    }
}

mod memory {
    use super::super::memory::{self, Action, NoteInput};
    use super::*;

    fn note(
        action: Action,
        id: Option<&str>,
        content: Option<&str>,
        base: Option<i64>,
    ) -> NoteInput {
        NoteInput {
            action,
            id: id.map(str::to_owned),
            content: content.map(str::to_owned),
            base_revision: base,
        }
    }

    #[test]
    fn saved_notes_stay_out_of_run_context_but_remain_searchable() {
        let db = db();
        let mut conn = db.lock();
        let pot = create(&mut conn, "alice", input("Tester")).unwrap().id;
        conn.execute(
            "UPDATE pot_runtime SET session_id='pot-session' WHERE pot_id=?1",
            [&pot],
        )
        .unwrap();
        let context = || super::super::ops::context(&conn, "alice", "pot-session", "UTC").unwrap();
        let before = context();
        let saved = memory::write(
            &conn,
            "alice",
            &pot,
            note(Action::Add, None, Some("CI runs at 2am"), None),
        )
        .unwrap()
        .note
        .unwrap();
        let after = context();
        assert!(after.get("memory").is_none());
        assert_eq!(after, before);
        assert_eq!(
            memory::search(&conn, "alice", &pot, "CI", None).unwrap(),
            std::slice::from_ref(&saved)
        );
        assert_eq!(memory::list(&conn, "alice", &pot).unwrap(), [saved]);
    }

    #[test]
    fn a_pots_memory_is_its_own_and_revisions_guard_updates() {
        let db = db();
        let mut conn = db.lock();
        let a = create(&mut conn, "alice", input("Tester")).unwrap().id;
        let b = create(&mut conn, "alice", input("Helper")).unwrap().id;
        let added = memory::write(
            &conn,
            "alice",
            &a,
            note(Action::Add, None, Some("CI runs at 2am"), None),
        )
        .unwrap();
        let id = added.note.unwrap().id;
        memory::write(
            &conn,
            "alice",
            &b,
            note(Action::Add, None, Some("Helper likes tea"), None),
        )
        .unwrap();
        // Search and list never cross pots.
        let hits = memory::search(&conn, "alice", &a, "ci tea", None).unwrap();
        assert_eq!(
            hits.iter().map(|n| n.content.as_str()).collect::<Vec<_>>(),
            ["CI runs at 2am"]
        );
        assert_eq!(memory::list(&conn, "alice", &b).unwrap().len(), 1);
        assert_eq!(
            memory::write(
                &conn,
                "alice",
                &b,
                note(Action::Remove, Some(&id), None, None)
            )
            .unwrap_err()
            .status,
            404,
            "another pot's note is not found"
        );
        assert_eq!(memory::list(&conn, "bob", &a).unwrap_err().status, 404);
        // Updates need the revision the pot saw.
        let updated = memory::write(
            &conn,
            "alice",
            &a,
            note(Action::Update, Some(&id), Some("CI runs at 3am"), Some(1)),
        )
        .unwrap();
        assert_eq!(updated.note.unwrap().revision, 2);
        // A change that names no revision cannot overwrite what the user wrote.
        for action in [Action::Update, Action::Remove] {
            let refused =
                memory::write(&conn, "alice", &a, note(action, Some(&id), Some("x"), None))
                    .unwrap_err();
            assert_eq!(refused.code, "revision_conflict");
            assert!(
                refused.message.contains("2, after reading") && refused.message.contains("3am"),
                "{}",
                refused.message
            );
        }
        assert_eq!(
            memory::write(
                &conn,
                "alice",
                &a,
                note(Action::Update, Some(&id), Some("x"), Some(1))
            )
            .unwrap_err()
            .code,
            "revision_conflict"
        );
        // The budget holds.
        let big = "x".repeat(memory::MAX_NOTE);
        for _ in 0..(memory::BUDGET / memory::MAX_NOTE - 1) {
            memory::write(
                &conn,
                "alice",
                &a,
                note(Action::Add, None, Some(&big), None),
            )
            .unwrap();
        }
        assert_eq!(
            memory::write(
                &conn,
                "alice",
                &a,
                note(Action::Add, None, Some(&big), None)
            )
            .unwrap_err()
            .code,
            "memory_full"
        );
        // The user forgets a note; a deleted pot's memory goes with it.
        memory::forget(&conn, "alice", &a, &id, None).unwrap();
        assert_eq!(
            memory::forget(&conn, "alice", &a, &id, None)
                .unwrap_err()
                .status,
            404
        );
        conn.execute("DELETE FROM pots WHERE id=?1", [&a]).unwrap();
        let left: i64 = conn
            .query_row(
                "SELECT count(*) FROM pot_memory WHERE pot_id=?1",
                [&a],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(left, 0);
    }
}

/// Both of a pot's limits off: only by the user's confirmed choice, and then
/// bounded by the owner-wide caps and by the guards that are not budgets.
mod no_limits {
    use super::super::budget::{self, Exhaustion, RequestInput, Scope, Unit, Window};
    use super::super::{runtime, threads};
    use super::*;
    use rusqlite::Connection;

    fn off(input: &mut PotInput) {
        input.permissions.budget_money_month_micros = None;
        input.permissions.budget_tokens_day = None;
    }

    fn unlimited(conn: &mut Connection) -> Pot {
        let mut input = input("Unlimited");
        off(&mut input);
        create_checked(conn, "alice", input, None, true).unwrap()
    }

    fn owner_caps(conn: &mut Connection, money: u64, tokens: u64) {
        let mut all = settings(conn, "alice").unwrap();
        all.cap_money_month_micros = money;
        all.cap_tokens_day = tokens;
        // Wakes wait too, instead of being refused at their model request.
        all.on_exhausted = "pause_all".into();
        update_settings(conn, "alice", all).unwrap();
    }

    fn spend(conn: &Connection, pot: &str, micros: i64, tokens: i64) {
        conn.execute(
            "INSERT INTO usage_events(at,owner_user,node_id,node_session,actor_kind,actor_id,provider,
               model,auth_kind,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,
               cost_micros,outcome)
             VALUES(?1,'alice','node','past','pot',?2,'work-anthropic','claude-fable-5','api_key',
               ?4,0,0,0,?3,'ok')",
            rusqlite::params![crate::util::now_ms(), pot, micros, tokens],
        )
        .unwrap();
    }

    fn patch(pot: &Pot, change: impl FnOnce(&mut Permissions), confirm: bool) -> PotPatch {
        let mut permissions = pot.input.permissions.clone();
        change(&mut permissions);
        PotPatch {
            revision: pot.revision,
            profile: None,
            work: None,
            permissions: Some(permissions),
            models: None,
            autonomy: None,
            trust: None,
            confirm_combination: false,
            confirm_no_limits: confirm,
        }
    }

    #[test]
    fn both_limits_turn_off_only_with_the_users_confirmation() {
        let db = db();
        let mut conn = db.lock();
        let mut none = input("None");
        off(&mut none);
        let refused = create_checked(&mut conn, "alice", none, None, false).unwrap_err();
        assert_eq!((refused.status, refused.code), (409, "limits_unconfirmed"));
        assert!(list(&conn, "alice").unwrap().is_empty(), "nothing saved");

        let limited = create(&mut conn, "alice", input("Tester")).unwrap();
        let both_off = |p: &mut Permissions| {
            p.budget_money_month_micros = None;
            p.budget_tokens_day = None;
        };
        let asked = patch(&limited, both_off, false);
        let refused = update(&mut conn, "alice", &limited.id, asked).unwrap_err();
        assert_eq!(refused.code, "limits_unconfirmed");
        assert_eq!(
            read(&conn, "alice", &limited.id).unwrap().input.permissions,
            limited.input.permissions
        );
        let confirmed = patch(&limited, both_off, true);
        let pot = update(&mut conn, "alice", &limited.id, confirmed).unwrap();
        assert!(pot.input.permissions.no_limits());

        // A save that leaves the limits as they are asks nothing again:
        // another permission, or another section.
        let other = patch(&pot, |p| p.max_concurrent_works = 3, false);
        let pot = update(&mut conn, "alice", &pot.id, other).unwrap();
        assert!(pot.input.permissions.no_limits());
        let mut profile = pot.input.profile.clone();
        profile.name = "Renamed".into();
        let renamed = PotPatch {
            permissions: None,
            profile: Some(profile),
            ..patch(&pot, |_| {}, false)
        };
        let pot = update(&mut conn, "alice", &pot.id, renamed).unwrap();
        assert!(pot.input.permissions.no_limits());

        // A limit turned on again is a limit: turning it off asks again.
        let one = patch(&pot, |p| p.budget_tokens_day = Some(1_000), false);
        let pot = update(&mut conn, "alice", &pot.id, one).unwrap();
        assert_eq!(pot.input.permissions.budget_tokens_day, Some(1_000));
        let again = patch(&pot, both_off, false);
        assert_eq!(
            update(&mut conn, "alice", &pot.id, again).unwrap_err().code,
            "limits_unconfirmed"
        );
    }

    #[test]
    fn only_the_owner_wide_caps_stop_the_spending_of_a_pot_without_limits() {
        let db = db();
        let mut conn = db.lock();
        let pot = unlimited(&mut conn);
        let windows = budget::windows("UTC", crate::util::now_ms());
        spend(&conn, &pot.id, 1_000_000_000, 100_000_000);
        let found = budget::exhaustion(&conn, "alice", &pot.id, &windows).unwrap();
        assert_eq!(found, None);
        let status = budget::status(&conn, "alice", &pot.id, windows).unwrap();
        assert_eq!(status["money"]["capMicros"], Value::Null);
        assert_eq!(status["money"]["remainingMicros"], Value::Null);
        assert_eq!(status["tokens"]["cap"], Value::Null);
        assert_eq!(status["tokens"]["remaining"], Value::Null);
        assert_eq!(status["money"]["usedMicros"], 1_000_000_000);
        assert!(
            budget::nearly_exhausted(&conn, "alice", &pot.id, &windows)
                .unwrap()
                .is_empty(),
            "no limit is near"
        );

        for (money, tokens, unit) in [(1_000_000, 0, Unit::Money), (0, 1_000_000, Unit::Tokens)] {
            owner_caps(&mut conn, money, tokens);
            assert_eq!(
                budget::exhaustion(&conn, "alice", &pot.id, &windows).unwrap(),
                Some(Exhaustion {
                    scope: Scope::Owner,
                    unit
                })
            );
            let direct = threads::direct(&conn, "alice", &pot.id).unwrap();
            threads::post_user(&conn, "alice", &direct.id, "Go", vec![], false, "UTC").unwrap();
            assert_eq!(
                runtime::claim_next(&conn, "alice", &pot.id, "UTC").unwrap(),
                None
            );
        }
    }

    #[test]
    fn a_pot_without_limits_has_no_budget_to_ask_for() {
        let db = db();
        let mut conn = db.lock();
        let pot = unlimited(&mut conn);
        for (amount_micros, tokens, window) in
            [(Some(1), None, Window::Month), (None, Some(1), Window::Day)]
        {
            let asked = RequestInput {
                amount_micros,
                tokens,
                window,
                reason: String::new(),
            };
            let refused = budget::request(&mut conn, "alice", &pot.id, asked).unwrap_err();
            assert_eq!((refused.status, refused.code), (409, "budget_unlimited"));
        }
        assert!(budget::list(&conn, "alice", None).unwrap().is_empty());
    }

    fn ask(window: Window) -> RequestInput {
        RequestInput {
            amount_micros: (window == Window::Month).then_some(1_000_000),
            tokens: (window == Window::Day).then_some(1_000),
            window,
            reason: String::new(),
        }
    }

    #[test]
    fn a_request_for_a_limit_turned_off_since_can_only_be_denied() {
        use budget::{Answer, Decision, RequestState};

        for (window, unit) in [(Window::Month, "money"), (Window::Day, "token")] {
            let db = db();
            let mut conn = db.lock();
            let answer = |conn: &mut Connection, id: &str, answer| {
                budget::answer(
                    conn,
                    "alice",
                    id,
                    Answer {
                        answer,
                        amount: None,
                    },
                )
            };
            let pot = create(&mut conn, "alice", input("Tester")).unwrap();
            let request = budget::request(&mut conn, "alice", &pot.id, ask(window)).unwrap();
            let off = patch(
                &read(&conn, "alice", &pot.id).unwrap(),
                |p| match window {
                    Window::Month => p.budget_money_month_micros = None,
                    Window::Day => p.budget_tokens_day = None,
                },
                false,
            );
            update(&mut conn, "alice", &pot.id, off).unwrap();
            let refused = answer(&mut conn, &request.id, Decision::Approve).unwrap_err();
            assert_eq!((refused.status, refused.code), (422, "budget_unlimited"));
            assert!(refused.message.contains(unit), "{}", refused.message);
            let denied = answer(&mut conn, &request.id, Decision::Deny).unwrap();
            assert_eq!(denied.state, RequestState::Denied);
        }
    }

    #[test]
    fn a_limit_that_is_off_cannot_be_asked_for() {
        for (off_window, on_window, unit) in [
            (Window::Month, Window::Day, "money"),
            (Window::Day, Window::Month, "token"),
        ] {
            let db = db();
            let mut conn = db.lock();
            let mut one = input("One");
            match off_window {
                Window::Month => one.permissions.budget_money_month_micros = None,
                Window::Day => one.permissions.budget_tokens_day = None,
            }
            let pot = create(&mut conn, "alice", one).unwrap();
            let refused =
                budget::request(&mut conn, "alice", &pot.id, ask(off_window)).unwrap_err();
            assert_eq!((refused.status, refused.code), (409, "budget_unlimited"));
            assert!(refused.message.contains(unit), "{}", refused.message);
            budget::request(&mut conn, "alice", &pot.id, ask(on_window)).unwrap();
        }
    }

    /// A request still open when both limits are turned off: approving it
    /// changes nothing and says so, denying it closes it, and a limit turned
    /// on again brings the approval back.
    #[test]
    fn an_open_request_of_a_pot_without_limits_can_only_be_denied() {
        use budget::{Answer, Decision, RequestState};

        let db = db();
        let mut conn = db.lock();
        let answer = |conn: &mut Connection, id: &str, answer, amount| {
            budget::answer(conn, "alice", id, Answer { answer, amount })
        };
        let count = |conn: &Connection, table: &str| -> i64 {
            conn.query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r.get(0))
                .unwrap()
        };
        let pot = create(&mut conn, "alice", input("Tester")).unwrap();
        let request = budget::request(&mut conn, "alice", &pot.id, ask(Window::Month)).unwrap();
        let off = patch(
            &read(&conn, "alice", &pot.id).unwrap(),
            |p| {
                p.budget_money_month_micros = None;
                p.budget_tokens_day = None;
            },
            true,
        );
        let pot = update(&mut conn, "alice", &pot.id, off).unwrap();

        let before = (count(&conn, "messages"), count(&conn, "pot_wakes"));
        for (decision, amount) in [
            (Decision::Approve, None),
            (Decision::ApproveAmount, Some(5)),
        ] {
            let refused = answer(&mut conn, &request.id, decision, amount).unwrap_err();
            assert_eq!((refused.status, refused.code), (422, "budget_unlimited"));
        }
        assert_eq!(
            budget::read(&conn, "alice", &request.id).unwrap().state,
            RequestState::Pending
        );
        assert_eq!(
            (count(&conn, "messages"), count(&conn, "pot_wakes")),
            before
        );

        // Only the other limit on again: there is still no money limit for
        // this request to raise, and nothing is stored for when there is.
        let on = patch(&pot, |p| p.budget_tokens_day = Some(1_000), false);
        let pot = update(&mut conn, "alice", &pot.id, on).unwrap();
        for (decision, amount) in [
            (Decision::Approve, None),
            (Decision::ApproveAmount, Some(5)),
        ] {
            let refused = answer(&mut conn, &request.id, decision, amount).unwrap_err();
            assert_eq!((refused.status, refused.code), (422, "budget_unlimited"));
            assert!(refused.message.contains("money"), "{}", refused.message);
        }
        let stored = budget::read(&conn, "alice", &request.id).unwrap();
        assert_eq!(stored.state, RequestState::Pending);
        assert_eq!(stored.approved_amount_micros, None);

        // Its own limit on again: the request can be approved as before.
        let on = patch(
            &pot,
            |p| p.budget_money_month_micros = Some(1_000_000),
            false,
        );
        update(&mut conn, "alice", &pot.id, on).unwrap();
        let approved = answer(&mut conn, &request.id, Decision::Approve, None).unwrap();
        assert_eq!(approved.state, RequestState::Approved);

        // Denying works with no limit.
        let other = create(&mut conn, "alice", input("Other")).unwrap();
        let request = budget::request(&mut conn, "alice", &other.id, ask(Window::Day)).unwrap();
        let off = patch(
            &read(&conn, "alice", &other.id).unwrap(),
            |p| {
                p.budget_money_month_micros = None;
                p.budget_tokens_day = None;
            },
            true,
        );
        update(&mut conn, "alice", &other.id, off).unwrap();
        let denied = answer(&mut conn, &request.id, Decision::Deny, None).unwrap();
        assert_eq!(denied.state, RequestState::Denied);
    }

    #[tokio::test]
    async fn the_api_takes_a_confirmation_only_beside_an_explicit_null_pair() {
        use crate::test_support::{app_with_models, call};

        let (app, _dir) = app_with_models(json!({
            "oauth:openai-codex": { "api": "anthropic-messages", "baseUrl": "https://api.anthropic.com",
                "models": [{ "id": "claude-fable-5" }, { "id": "claude-opus-5" }] },
            "work-openai": { "api": "openai-responses", "baseUrl": "https://api.openai.com/v1",
                "apiKey": "k", "models": [{ "id": "gpt-5" }] }
        }));
        db_setup(&app.db.lock());
        let mut body = serde_json::to_value(input("Tester")).unwrap();
        body["confirmCombination"] = json!(true);
        body["permissions"]["budgetMoneyMonthMicros"] = Value::Null;
        body["permissions"]["budgetTokensDay"] = Value::Null;
        let post = |body: Value| call(&app, "POST", "/api/pots", Some("alice"), None, Some(body));

        let (status, refused) = post(body.clone()).await;
        assert_eq!(
            (status, refused["error"]["code"].clone()),
            (409, json!("limits_unconfirmed")),
            "{refused}"
        );
        // Each confirmation is its own.
        let mut only_limits = body.clone();
        only_limits
            .as_object_mut()
            .unwrap()
            .remove("confirmCombination");
        only_limits["confirmNoLimits"] = json!(true);
        let (status, refused) = post(only_limits).await;
        assert_eq!(
            (status, refused["error"]["code"].clone()),
            (409, json!("combination_unconfirmed"))
        );
        let mut vague = body.clone();
        vague["confirmNoLimits"] = json!("yes");
        assert_eq!(post(vague).await.0, 400);
        // Limits the request leaves out are not limits the user turned off.
        let mut absent = body.clone();
        absent["confirmNoLimits"] = json!(true);
        let permissions = absent["permissions"].as_object_mut().unwrap();
        permissions.remove("budgetMoneyMonthMicros");
        permissions.remove("budgetTokensDay");
        let (status, refused) = post(absent.clone()).await;
        assert_eq!(
            (status, refused["error"]["code"].clone()),
            (409, json!("limits_unconfirmed"))
        );

        let mut confirmed = body.clone();
        confirmed["confirmNoLimits"] = json!(true);
        let (status, created) = post(confirmed).await;
        assert_eq!(status, 201, "{created}");
        assert_eq!(
            created["pot"]["budgetLeft"],
            json!({ "moneyMicros": null, "tokens": null })
        );

        // An update: the same rule.
        let mut limited = serde_json::to_value(input("Limited")).unwrap();
        limited["confirmCombination"] = json!(true);
        let (status, limited) = post(limited).await;
        assert_eq!(status, 201, "{limited}");
        let path = format!("/api/pots/{}", limited["pot"]["id"].as_str().unwrap());
        let patch = |body: Value| call(&app, "PATCH", &path, Some("alice"), None, Some(body));
        let mut change = json!({
            "revision": limited["pot"]["revision"],
            "permissions": body["permissions"],
            "confirmCombination": true,
        });
        let (status, refused) = patch(change.clone()).await;
        assert_eq!(
            (status, refused["error"]["code"].clone()),
            (409, json!("limits_unconfirmed"))
        );
        let mut absent_change = change.clone();
        absent_change["permissions"] = absent["permissions"].clone();
        absent_change["confirmNoLimits"] = json!(true);
        let (status, refused) = patch(absent_change).await;
        assert_eq!(
            (status, refused["error"]["code"].clone()),
            (409, json!("limits_unconfirmed"))
        );
        change["confirmNoLimits"] = json!(true);
        let (status, saved) = patch(change.clone()).await;
        assert_eq!(status, 200, "{saved}");
        assert_eq!(saved["pot"]["permissions"]["budgetTokensDay"], Value::Null);
        // Saved again without the confirmation, as an app that does not know
        // it does.
        change.as_object_mut().unwrap().remove("confirmNoLimits");
        change["revision"] = saved["pot"]["revision"].clone();
        let (status, again) = patch(change).await;
        assert_eq!(status, 200, "{again}");
    }
}
