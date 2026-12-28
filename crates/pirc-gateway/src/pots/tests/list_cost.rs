//! What the lists cost in SQL as they and the stored history grow. Counts
//! only (statements, result rows, VM steps), on the in-memory test database,
//! through the real router and handler.

use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};

use rusqlite::StatementStatus;
use rusqlite::params;
use rusqlite::trace::{TraceEvent, TraceEventCodes};
use serde_json::{Value, json};

use super::*;
use crate::test_support::{app_with_models, call};
use crate::util::now_ms;

#[derive(Default)]
struct Meter {
    statements: AtomicU64,
    rows: AtomicU64,
    vm_steps: AtomicU64,
    fullscan_steps: AtomicU64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Cost {
    statements: u64,
    rows: u64,
    vm_steps: u64,
    fullscan_steps: u64,
}

fn app() -> (crate::app::AppState, tempfile::TempDir, Arc<Meter>) {
    let (app, dir) = app_with_models(json!({
        "oauth:openai-codex": { "api": "anthropic-messages", "baseUrl": "https://api.anthropic.com",
            "models": [{ "id": "claude-fable-5" }, { "id": "claude-opus-5" }] },
        "work-openai": { "api": "openai-responses", "baseUrl": "https://api.openai.com/v1",
            "apiKey": "k", "models": [{ "id": "gpt-5" }] }
    }));
    let meter = Arc::new(Meter::default());
    {
        let mut conn = app.db.lock();
        db_setup(&conn);
        let seen = meter.clone();
        conn.trace_v2(
            TraceEventCodes::SQLITE_TRACE_PROFILE | TraceEventCodes::SQLITE_TRACE_ROW,
            Some(move |event: TraceEvent<'_>| match event {
                TraceEvent::Profile(statement, _) => {
                    seen.statements.fetch_add(1, Ordering::Relaxed);
                    seen.fullscan_steps.fetch_add(
                        statement.get_status(StatementStatus::FullscanStep) as u64,
                        Ordering::Relaxed,
                    );
                }
                TraceEvent::Row(_) => {
                    seen.rows.fetch_add(1, Ordering::Relaxed);
                }
                _ => {}
            }),
        )
        .expect("setup: trace");
        let stepped = meter.clone();
        conn.progress_handler(
            1,
            Some(move || {
                stepped.vm_steps.fetch_add(1, Ordering::Relaxed);
                false
            }),
        )
        .expect("setup: progress handler");
    }
    (app, dir, meter)
}

async fn create(app: &crate::app::AppState, user: &str, name: &str) -> String {
    let mut body = serde_json::to_value(input(name)).unwrap();
    body["confirmCombination"] = json!(true);
    let (status, created) = call(app, "POST", "/api/pots", Some(user), None, Some(body)).await;
    assert_eq!(status, 201, "setup: create a pot: {created}");
    created["pot"]["id"].as_str().unwrap().to_owned()
}

/// One GET as `alice`: what it cost and what it answered.
async fn get(app: &crate::app::AppState, meter: &Meter, path: &str) -> (Cost, Value) {
    for counter in [
        &meter.statements,
        &meter.rows,
        &meter.vm_steps,
        &meter.fullscan_steps,
    ] {
        counter.store(0, Ordering::Relaxed);
    }
    let (status, body) = call(app, "GET", path, Some("alice"), None, None).await;
    assert_eq!(status, 200, "setup: GET {path}: {body}");
    let cost = Cost {
        statements: meter.statements.load(Ordering::Relaxed),
        rows: meter.rows.load(Ordering::Relaxed),
        vm_steps: meter.vm_steps.load(Ordering::Relaxed),
        fullscan_steps: meter.fullscan_steps.load(Ordering::Relaxed),
    };
    (cost, body)
}

fn row(line: String) {
    println!("{line}");
    if let Ok(path) = std::env::var("MEASURE_TABLE") {
        use std::io::Write;
        std::fs::OpenOptions::new()
            .append(true)
            .create(true)
            .open(path)
            .and_then(|mut file| writeln!(file, "{line}"))
            .expect("setup: table file");
    }
}

const COUNTS: [usize; 6] = [1, 2, 4, 8, 16, 32];

/// The list and the read of the first pot, with 1, 2, 4, ... 32 pots of the same owner.
async fn by_pots(name: &str) -> Vec<(usize, Cost, Cost)> {
    let (app, _dir, meter) = app();
    let mut ids = Vec::new();
    let mut points = Vec::new();
    row(format!(
        "TABLE {name} pots,list_statements,list_rows,list_vm_steps,list_fullscan_steps,one_statements,one_rows,one_vm_steps"
    ));
    for target in COUNTS {
        while ids.len() < target {
            ids.push(create(&app, "alice", &format!("Tester {}", ids.len())).await);
        }
        let (list, body) = get(&app, &meter, "/api/pots").await;
        assert_eq!(
            body["pots"].as_array().map(Vec::len),
            Some(target),
            "setup: the list holds every pot"
        );
        let (one, _) = get(&app, &meter, &format!("/api/pots/{}", ids[0])).await;
        row(format!(
            "ROW {name} {target},{},{},{},{},{},{},{}",
            list.statements,
            list.rows,
            list.vm_steps,
            list.fullscan_steps,
            one.statements,
            one.rows,
            one.vm_steps
        ));
        points.push((target, list, one));
    }
    points
}

#[tokio::test]
async fn the_list_runs_the_same_statements_whatever_the_number_of_pots() {
    let points = by_pots("pots").await;
    let (first, last) = (&points[0], &points[points.len() - 1]);
    let more = last.1.statements - first.1.statements;
    assert!(
        more <= 8,
        "GET /api/pots ran {} SQL statements with {} pot and {} with {}: {:.1} more for each further pot",
        first.1.statements,
        first.0,
        last.1.statements,
        last.0,
        more as f64 / (last.0 - first.0) as f64
    );
}

/// Control: reading one pot costs the same statements however many pots the owner has.
#[tokio::test]
async fn reading_one_pot_runs_the_same_statements_whatever_the_number_of_pots() {
    let points = by_pots("one").await;
    let statements: Vec<u64> = points.iter().map(|point| point.2.statements).collect();
    assert!(
        statements.iter().all(|count| *count == statements[0]),
        "control: the statements of GET /api/pots/<id> changed with the number of pots: {statements:?}"
    );
}

#[derive(Clone, Copy, Debug)]
enum History {
    /// Causal roots of another owner's pot.
    RootsOfAnotherOwner,
    /// Settled reservations of the owner's first pot, in past months.
    SettledReservationsOfPastMonths,
    /// This month's usage rows of the owner's pots, with no tokens and no cost.
    UsageRowsOfThisMonth,
}

fn seed(
    conn: &rusqlite::Connection,
    kind: History,
    from: usize,
    to: usize,
    alice: &[String],
    bob: &str,
) {
    let now = now_ms();
    for index in from..to {
        match kind {
            History::RootsOfAnotherOwner => conn
                .execute(
                    "INSERT INTO causal_roots (id, owner_user, origin_kind, origin_ref, initiator_pot,
                        depth_limit, fanout_limit, state, last_progress_at, created_at)
                     VALUES (?1, 'bob', 'event', ?1, ?2, 4, 4, 'stopped', ?3, ?3)",
                    params![format!("cost-root-{index}"), bob, now - 1_000_000 - index as i64],
                )
                .expect("setup: causal root"),
            History::SettledReservationsOfPastMonths => {
                let month = 1_600_000_000_000i64 + (index % 24) as i64 * 2_592_000_000;
                let day = month + (index % 28) as i64 * 86_400_000;
                conn.execute(
                    "INSERT INTO budget_reservations (id, owner_user, pot_id, node_id, node_session,
                        month_start, month_end, day_start, day_end, money_micros, tokens,
                        input_price, output_price, cache_read_price, cache_write_price,
                        pricing_revision, state, created_at, settled_at)
                     VALUES (?1, 'alice', ?2, 'node', 'lab', ?3, ?4, ?5, ?6, 1000, 1000,
                        1.0, 1.0, 1.0, 1.0, 'lab', 'settled', ?5, ?5)",
                    params![
                        format!("cost-reservation-{index}"),
                        alice[0],
                        month,
                        month + 2_592_000_000,
                        day,
                        day + 86_400_000
                    ],
                )
                .expect("setup: reservation")
            }
            History::UsageRowsOfThisMonth => conn
                .execute(
                    "INSERT INTO usage_events (at, owner_user, node_id, node_session, actor_kind,
                        actor_id, provider, model, auth_kind, input_tokens, output_tokens,
                        cache_read_tokens, cache_write_tokens, cost_micros, outcome)
                     VALUES (?1, 'alice', 'node', 'lab', 'pot', ?2, 'work-openai', 'gpt-5',
                        'api_key', 0, 0, 0, 0, 0, 'ok')",
                    params![now, alice[index % alice.len()]],
                )
                .expect("setup: usage row"),
        };
    }
}

const POTS: usize = 4;
const ROWS: [usize; 4] = [0, 2000, 4000, 8000];

/// VM steps of the list for each further history row and pot, and of reading one pot.
async fn by_history(kind: History) -> (f64, f64) {
    let (app, _dir, meter) = app();
    let mut alice = Vec::new();
    for index in 0..POTS {
        alice.push(create(&app, "alice", &format!("Tester {index}")).await);
    }
    let bob = create(&app, "bob", "Other").await;
    let mut seeded = 0;
    let mut shown = None;
    let mut points = Vec::new();
    row(format!(
        "TABLE {kind:?} history_rows,pots,list_statements,list_rows,list_vm_steps,list_fullscan_steps,one_vm_steps"
    ));
    for target in ROWS {
        seed(&app.db.lock(), kind, seeded, target, &alice, &bob);
        seeded = target;
        let (list, body) = get(&app, &meter, "/api/pots").await;
        let (one, _) = get(&app, &meter, &format!("/api/pots/{}", alice[1])).await;
        let before = shown.get_or_insert_with(|| body.clone());
        assert_eq!(
            *before, body,
            "setup: the list shows the same with and without the {kind:?} rows"
        );
        row(format!(
            "ROW {kind:?} {target},{POTS},{},{},{},{},{}",
            list.statements, list.rows, list.vm_steps, list.fullscan_steps, one.vm_steps
        ));
        points.push((list, one));
    }
    let rows = (ROWS[3] - ROWS[0]) as f64;
    let (first, last) = (&points[0], &points[3]);
    assert_eq!(
        first.0.statements, last.0.statements,
        "setup: the same statements with and without the history"
    );
    (
        (last.0.vm_steps - first.0.vm_steps) as f64 / rows / POTS as f64,
        (last.1.vm_steps - first.1.vm_steps) as f64 / rows,
    )
}

#[tokio::test]
async fn the_list_does_not_read_history_it_does_not_show() {
    let roots = by_history(History::RootsOfAnotherOwner).await;
    let reservations = by_history(History::SettledReservationsOfPastMonths).await;
    let usage = by_history(History::UsageRowsOfThisMonth).await;
    let plans = {
        let (app, _dir, _meter) = app();
        let conn = app.db.lock();
        let plan = |sql: &str| -> String {
            let mut statement = conn.prepare(&format!("EXPLAIN QUERY PLAN {sql}")).unwrap();
            let lines: Vec<String> = statement
                .query_map([], |r| r.get::<_, String>(3))
                .unwrap()
                .collect::<Result<_, _>>()
                .unwrap();
            lines.join(" / ")
        };
        [
            (
                "causal_roots",
                plan(
                    "SELECT count(*) FROM causal_roots WHERE initiator_pot='p' AND state='suspended'",
                ),
            ),
            (
                "tokens_reserved",
                plan(
                    "SELECT COALESCE(SUM(tokens),0) FROM budget_reservations WHERE owner_user='alice' AND day_start=1 AND state IN ('held','charged') AND pot_id='p'",
                ),
            ),
            (
                "tokens_reserved_owner",
                plan(
                    "SELECT COALESCE(SUM(tokens),0) FROM budget_reservations WHERE owner_user='alice' AND day_start=1 AND state IN ('held','charged')",
                ),
            ),
            (
                "money_reserved",
                plan(
                    "SELECT COALESCE(SUM(money_micros),0) FROM budget_reservations WHERE owner_user='alice' AND month_start=1 AND state IN ('held','charged') AND pot_id='p'",
                ),
            ),
            (
                "tokens_used_owner",
                plan(
                    "SELECT COALESCE(SUM(input_tokens),0) FROM usage_events WHERE owner_user='alice' AND actor_kind='pot' AND at>=1 AND at<2",
                ),
            ),
            (
                "tokens_used_pot",
                plan(
                    "SELECT COALESCE(SUM(input_tokens),0) FROM usage_events WHERE owner_user='alice' AND actor_kind='pot' AND at>=1 AND at<2 AND actor_id='p'",
                ),
            ),
        ]
    };
    for (name, plan) in &plans {
        row(format!("PLAN {name}: {plan}"));
    }
    assert!(
        roots.0 < 0.05,
        "causal_roots of another owner cost {:.2} VM steps for each pot and row",
        roots.0
    );
    assert!(
        reservations.0 < 0.05,
        "settled budget_reservations of past months cost {:.2} VM steps for each pot and row",
        reservations.0
    );
    // The month's usage is what the list sums: each row is read once for the
    // whole list, not once for each pot, so a row costs no more than it does
    // one pot's read.
    assert!(
        usage.0 * POTS as f64 <= usage.1 * 1.5,
        "this month's usage_events cost {:.1} VM steps a row for the list, {:.1} for one pot",
        usage.0 * POTS as f64,
        usage.1
    );
}

/// Before each model request: what the owner and the pot still hold.
#[test]
fn a_model_request_reads_only_open_reservations() {
    let (app, _dir, _meter) = app();
    let conn = app.db.lock();
    let plan = |sql: &str| -> String {
        conn.prepare(&format!("EXPLAIN QUERY PLAN {sql}"))
            .unwrap()
            .query_map([], |r| r.get::<_, String>(3))
            .unwrap()
            .collect::<Result<Vec<_>, _>>()
            .unwrap()
            .join(" / ")
    };
    // The owner's day, which no index bounded: settled rows of every month
    // were read.
    let owner = plan(
        "SELECT COALESCE(SUM(CASE WHEN state='charged' THEN COALESCE(actual_tokens,tokens)
             ELSE tokens END),0) FROM budget_reservations
         WHERE owner_user='alice' AND day_start=1 AND state IN ('held','charged')",
    );
    assert!(
        owner.contains("budget_reservations_open (owner_user=? AND day_start=?)"),
        "{owner}"
    );
    for sql in [
        "SELECT sum(money_micros) FROM budget_reservations
         WHERE owner_user='alice' AND month_start=1 AND state IN ('held','charged')",
        "SELECT sum(tokens) FROM budget_reservations
         WHERE owner_user='alice' AND day_start=1 AND state IN ('held','charged') AND pot_id='p'",
    ] {
        let found = plan(sql);
        assert!(
            found.contains("month_start=?") || found.contains("day_start=?"),
            "{found}"
        );
    }
}

/// The threads, a pot's view and the notices, with 1 and then 200 rows each.
#[tokio::test]
async fn threads_and_notices_run_the_same_statements_for_1_and_200_rows() {
    let (app, _dir, meter) = app();
    let pot = create(&app, "alice", "Tester").await;
    let other = create(&app, "alice", "Helper").await;
    let view = format!("/api/pots/{pot}/view");
    let paths = ["/api/threads", "/api/observation-notifications", &view];
    let mut costs = Vec::new();
    let mut seeded = 0;
    for target in [1, 200] {
        {
            let conn = app.db.lock();
            for index in seeded..target {
                let thread = format!("t-{index}");
                conn.execute(
                    "INSERT INTO threads(id,owner_user,kind,name,last_seq,created_at,updated_at)
                     VALUES(?1,'alice','group','Team',1,1,1)",
                    [&thread],
                )
                .expect("setup: thread");
                conn.execute(
                    "INSERT INTO thread_members(thread_id,pot_id) VALUES(?1,?2),(?1,?3)",
                    params![thread, pot, other],
                )
                .expect("setup: members");
                conn.execute(
                    "INSERT INTO messages(id,thread_id,seq,author_kind,author_id,body,created_at)
                     VALUES(?1,?2,1,'pot',?3,'Done',?4)",
                    params![format!("m-{index}"), thread, pot, index as i64],
                )
                .expect("setup: message");
                conn.execute(
                    "INSERT INTO obs_events(id,owner_user,source_kind,source_ref,condition_key,
                        occurrence_key,created_at)
                     VALUES(?1,'alice','session','s','run_finished',?1,1)",
                    [format!("e-{index}")],
                )
                .expect("setup: event");
                conn.execute(
                    "INSERT INTO obs_observations(id,pot_id,event_id,note,created_at)
                     VALUES(?1,?2,?3,'Seen',1)",
                    params![format!("o-{index}"), pot, format!("e-{index}")],
                )
                .expect("setup: note");
                conn.execute(
                    "INSERT INTO obs_notifications(id,owner_user,event_id,observation_ids_json,
                        created_at,updated_at)
                     VALUES(?1,'alice',?2,json_array(?3),1,1)",
                    params![
                        format!("n-{index}"),
                        format!("e-{index}"),
                        format!("o-{index}")
                    ],
                )
                .expect("setup: notification");
            }
        }
        seeded = target;
        let mut statements = Vec::new();
        for path in paths {
            let (cost, body) = get(&app, &meter, path).await;
            let rows = match path {
                "/api/threads" => &body["threads"],
                "/api/observation-notifications" => &body["notifications"],
                _ => &body["sent"],
            };
            // A page of a view holds 50 messages.
            let shown = if path == view { target.min(50) } else { target };
            assert_eq!(rows.as_array().map(Vec::len), Some(shown), "{path}");
            if path == "/api/observation-notifications" {
                assert_eq!(rows[0]["observations"][0]["note"], "Seen");
            }
            statements.push(cost.statements);
        }
        costs.push(statements);
    }
    assert_eq!(costs[0], costs[1], "{paths:?}");
}

/// The other timer: events the calendar-watching pots are told of.
#[tokio::test]
async fn the_calendar_poll_runs_the_same_statements_for_1_and_500_events() {
    let (app, _dir, _meter) = app();
    let pot = create(&app, "alice", "Tester").await;
    let mut conn = app.db.lock();
    conn.execute(
        "INSERT OR IGNORE INTO pot_observe_scopes(pot_id,kind,ref,lead) VALUES(?1,'calendar','',0)",
        [&pot],
    )
    .expect("setup: watch the calendar");
    // A day away: nothing is starting soon.
    let mut counts = Vec::new();
    for (from, to) in [(0, 1), (1, 500)] {
        for index in from..to {
            conn.execute(
                "INSERT INTO calendar_events(id,owner_user,creation_key,creation_hash,revision,
                    spec_json,created_at,updated_at)
                 VALUES(?1,'alice',?1,'',1,?2,1,1)",
                params![
                    format!("event-{index}"),
                    json!({ "title": "Later", "description": "", "location": "",
                        "start": "2026-10-21T09:00", "end": "2026-10-21T10:00",
                        "timezone": "UTC", "allDay": false, "reminderMinutes": [] })
                    .to_string()
                ],
            )
            .expect("setup: event");
        }
        counts.push(crate::test_support::statements(&mut conn, |conn| {
            super::super::observe::poll(conn, 0, "UTC").unwrap();
        }));
    }
    assert_eq!(counts[0], counts[1]);
}
