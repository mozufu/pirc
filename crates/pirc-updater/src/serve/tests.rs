use std::io::{BufRead, BufReader, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::UnixStream;

use pirc_update_plan::{Action, Change, FORMAT, Install as InstallKind, Plan, Release};
use serde_json::{Value, json};

use super::*;
use crate::journal::new_id;

const HOUR: i64 = 3600;

struct Scratch(PathBuf);

impl Scratch {
    /// A short directory under /tmp: a socket path must fit in about 100
    /// bytes, which the Nix shell's TMPDIR does not leave.
    fn new() -> Self {
        let dir = PathBuf::from("/tmp").join(&new_id().unwrap()[..12]);
        fs::create_dir_all(&dir).unwrap();
        Self(dir)
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn plan(consent: Consent) -> Plan {
    Plan {
        format: FORMAT,
        id: new_id().unwrap(),
        action: Action::Update,
        consent,
        install: InstallKind::Compose {
            project: "pirc".to_owned(),
            dir: "/srv/pirc".to_owned(),
        },
        from_version: "1.0.0".to_owned(),
        to_version: "1.0.1".to_owned(),
        release: Some(Release {
            tag: "v1.0.1".to_owned(),
            published_at: "2026-12-01T00:00:00Z".to_owned(),
        }),
        changes: vec![Change {
            component: "gateway".to_owned(),
            from: "a".to_owned(),
            to: "b".to_owned(),
        }],
        created_at: now().to_rfc3339(),
    }
}

/// A plan in `ready`, its waiting period over `waited` seconds ago.
fn ready(journal: &Journal, consent: Consent, waited: i64) -> Entry {
    let waiting_until = Timestamp::from_unix(now().unix() - waited);
    let mut entry = journal
        .begin(plan(consent), None, Some(waiting_until), false)
        .unwrap();
    if consent == Consent::BoundGrant {
        entry.record(State::Ready, "").unwrap();
    }
    entry
}

fn request(entry: &Entry, choice: Choice) -> ConsentRequest {
    ConsentRequest {
        plan: entry.plan.id.clone(),
        digest: entry.plan.digest().0,
        choice,
        deadline: None,
        overrun: Overrun::Cancel,
    }
}

fn at(offset: i64) -> Timestamp {
    Timestamp::from_unix(now().unix() + offset)
}

fn code(result: Result<PlanView, Failure>) -> String {
    result.unwrap_err().code
}

#[test]
fn consent_is_recorded_once_for_the_ready_plan_with_its_digest() {
    let scratch = Scratch::new();
    let journal = Journal::open(&scratch.0).unwrap();
    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    let mut wrong = request(&entry, Choice::Now);
    wrong.digest = "0".repeat(64);
    assert_eq!(code(consent(&journal, &wrong, now())), Failure::CONFLICT);
    wrong = request(&entry, Choice::Now);
    wrong.plan = new_id().unwrap();
    assert_eq!(code(consent(&journal, &wrong, now())), Failure::NOT_FOUND);
    // Refusals changed nothing.
    assert_eq!(journal.active().unwrap().unwrap().state, State::Ready);

    let view = consent(&journal, &request(&entry, Choice::Now), now()).unwrap();
    assert_eq!(view.state, State::Consented);
    let record = view.consent.unwrap();
    assert_eq!(record.choice, Choice::Now);
    let deadline = Timestamp::parse(&record.deadline).unwrap();
    assert!((deadline.unix() - now().unix() - UPDATE_NOW_SECONDS).abs() <= 2);
    assert_eq!(view.expires_at.as_deref(), Some(record.deadline.as_str()));
    // Read back from disk, and never accepted twice.
    let active = journal.active().unwrap().unwrap();
    assert_eq!(active.consent.unwrap().overrun, Overrun::Cancel);
    assert_eq!(
        code(consent(&journal, &request(&entry, Choice::Now), now())),
        Failure::CONFLICT
    );
}

#[test]
fn a_plan_run_by_hand_or_not_ready_takes_no_consent() {
    let scratch = Scratch::new();
    let journal = Journal::open(&scratch.0).unwrap();
    let mut entry = ready(&journal, Consent::OwnerCli, HOUR);
    entry.record(State::Ready, "").unwrap();
    assert_eq!(
        code(consent(&journal, &request(&entry, Choice::Now), now())),
        Failure::CONFLICT
    );
    assert_eq!(code(cancel(&journal, &entry.plan.id)), Failure::CONFLICT);
    entry.record(State::Aborted, "").unwrap();

    let preparing = journal
        .begin(plan(Consent::BoundGrant), None, Some(at(-HOUR)), false)
        .unwrap();
    assert_eq!(
        code(consent(&journal, &request(&preparing, Choice::Now), now())),
        Failure::CONFLICT
    );
    // A download can be cancelled.
    assert_eq!(
        cancel(&journal, &preparing.plan.id).unwrap().state,
        State::Aborted
    );
}

#[test]
fn update_when_idle_waits_for_the_waiting_period_and_a_bounded_deadline() {
    let scratch = Scratch::new();
    let journal = Journal::open(&scratch.0).unwrap();
    // Inside the waiting period: only Update now.
    let early = ready(&journal, Consent::BoundGrant, -HOUR);
    let refused = consent(&journal, &request(&early, Choice::WhenIdle), now()).unwrap_err();
    assert_eq!(refused.code, Failure::REFUSED);
    assert!(
        refused.message.contains("only Update now"),
        "{}",
        refused.message
    );
    let mut with_deadline = request(&early, Choice::Now);
    with_deadline.deadline = Some(at(HOUR).to_rfc3339());
    assert_eq!(
        code(consent(&journal, &with_deadline, now())),
        Failure::INVALID
    );
    assert_eq!(
        consent(&journal, &request(&early, Choice::Now), now())
            .unwrap()
            .state,
        State::Consented
    );
    cancel(&journal, &early.plan.id).unwrap();

    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    for (deadline, extra) in [
        (Some(at(-60)), 30),
        (Some(at(WHEN_IDLE_MAX_SECONDS + 60)), 30),
        (Some(Timestamp::from_unix(0)), 30),
        (None, 0),
        (None, MAX_EXTRA_MINUTES + 1),
    ] {
        let mut wrong = request(&entry, Choice::WhenIdle);
        wrong.deadline = deadline.map(Timestamp::to_rfc3339);
        wrong.overrun = Overrun::Wait {
            extra_minutes: extra,
        };
        assert_eq!(
            code(consent(&journal, &wrong, now())),
            Failure::INVALID,
            "{deadline:?} {extra}"
        );
    }
    let mut good = request(&entry, Choice::WhenIdle);
    good.overrun = Overrun::Wait { extra_minutes: 30 };
    let view = consent(&journal, &good, now()).unwrap();
    // The consent is recorded, then the plan waits for the Gateway's idle.
    assert_eq!(view.state, State::WaitingIdle);
    let record = view.consent.unwrap();
    let deadline = Timestamp::parse(&record.deadline).unwrap();
    assert!((deadline.unix() - now().unix() - WHEN_IDLE_DEFAULT_SECONDS).abs() <= 2);
    assert_eq!(
        journal.active().unwrap().unwrap().consent.unwrap().choice,
        Choice::WhenIdle
    );
}

/// A consented plan that read its release again: draining, with the drain's
/// times on the record; the Gateway's `drained` starts the backup, and is
/// answered with the plan when repeated. A backup no worker runs ends the
/// plan with nothing changed.
#[test]
fn a_consented_plan_drains_and_then_ends() {
    let scratch = Scratch::new();
    let journal = Journal::open(&scratch.0).unwrap();
    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    let id = entry.plan.id.clone();
    // Not yet consented: neither idle nor drained is taken.
    assert_eq!(code(idle(&journal, &id)), Failure::CONFLICT);
    assert_eq!(code(drained(&journal, &id)), Failure::CONFLICT);
    let mut wait = request(&entry, Choice::WhenIdle);
    wait.overrun = Overrun::Wait { extra_minutes: 30 };
    consent(&journal, &wait, now()).unwrap();
    assert_eq!(idle(&journal, &id).unwrap().state, State::WaitingIdle);
    assert_eq!(code(drained(&journal, &id)), Failure::CONFLICT);

    let started = now();
    start_or_end(&journal, &id, Ok(()), started).unwrap();
    let active = journal.active().unwrap().unwrap();
    assert_eq!(active.state, State::Draining);
    let drain = active.drain.clone().unwrap();
    let unix = |text: &str| Timestamp::parse(text).unwrap().unix();
    assert_eq!(unix(&drain.limit) - unix(&drain.since), DRAIN_LIMIT_SECONDS);
    assert_eq!(unix(&drain.until) - unix(&drain.limit), 30 * 60);
    assert_eq!(
        active.view().expires_at.as_deref(),
        Some(drain.until.as_str())
    );
    assert_eq!(code(idle(&journal, &id)), Failure::CONFLICT);
    // Done again, nothing changes.
    start_or_end(&journal, &id, Ok(()), started).unwrap();
    assert_eq!(journal.active().unwrap().unwrap().drain, Some(drain));

    let view = drained(&journal, &id).unwrap();
    assert_eq!(view.state, State::BackingUp);
    assert_eq!(view.expires_at, None);
    assert_eq!(drained(&journal, &id).unwrap().state, State::BackingUp);
    // Too late to cancel: the backup has started.
    assert_eq!(code(cancel(&journal, &id)), Failure::CONFLICT);
    let mut active = journal.active().unwrap().unwrap();
    assert!(settle(&mut active, now()).unwrap());
    assert_eq!(active.state, State::Aborted);
    assert!(
        active.note.contains("nothing was changed"),
        "{}",
        active.note
    );
    assert!(journal.active().unwrap().is_none());
    assert_eq!(code(drained(&journal, &id)), Failure::NOT_FOUND);
}

#[test]
fn a_withdrawn_release_a_late_start_or_a_long_drain_ends_the_plan() {
    let scratch = Scratch::new();
    let journal = Journal::open(&scratch.0).unwrap();
    // The release read again was refused.
    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    consent(&journal, &request(&entry, Choice::Now), now()).unwrap();
    start_or_end(
        &journal,
        &entry.plan.id,
        Err("the release was withdrawn".to_owned()),
        now(),
    )
    .unwrap();
    let last = journal.last().unwrap().unwrap();
    assert_eq!(last.state, State::Aborted);
    assert_eq!(last.note, "the release was withdrawn");

    // The check took past the consent's deadline.
    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    consent(&journal, &request(&entry, Choice::Now), now()).unwrap();
    start_or_end(&journal, &entry.plan.id, Ok(()), at(16 * 60)).unwrap();
    assert_eq!(journal.last().unwrap().unwrap().state, State::Expired);

    // A drain past its limit is aborted, after a grace while runs stop at
    // their next tool boundary; the owner may cancel one before.
    for (overrun, end) in [
        (Overrun::Cancel, DRAIN_LIMIT_SECONDS),
        (
            Overrun::ToolBoundary,
            DRAIN_LIMIT_SECONDS + TOOL_BOUNDARY_GRACE_SECONDS,
        ),
    ] {
        let entry = ready(&journal, Consent::BoundGrant, HOUR);
        let mut now_request = request(&entry, Choice::Now);
        now_request.overrun = overrun;
        consent(&journal, &now_request, now()).unwrap();
        start_or_end(&journal, &entry.plan.id, Ok(()), now()).unwrap();
        let mut active = journal.active().unwrap().unwrap();
        assert!(!settle(&mut active, at(end - 60)).unwrap());
        assert!(settle(&mut active, at(end + 60)).unwrap());
        let last = journal.last().unwrap().unwrap();
        assert_eq!(last.state, State::Aborted);
        assert!(last.note.contains("did not drain in time"), "{}", last.note);
    }
    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    consent(&journal, &request(&entry, Choice::Now), now()).unwrap();
    start_or_end(&journal, &entry.plan.id, Ok(()), now()).unwrap();
    assert_eq!(
        cancel(&journal, &entry.plan.id).unwrap().state,
        State::Aborted
    );

    // A `drained` report after the drain's time is up ends the plan as the
    // timer would.
    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    consent(&journal, &request(&entry, Choice::Now), now()).unwrap();
    start_or_end(
        &journal,
        &entry.plan.id,
        Ok(()),
        at(-DRAIN_LIMIT_SECONDS - 60),
    )
    .unwrap();
    let late = drained(&journal, &entry.plan.id).unwrap_err();
    assert_eq!(late.code, Failure::CONFLICT);
    let last = journal.last().unwrap().unwrap();
    assert_eq!(last.state, State::Aborted);
    assert!(last.note.contains("did not drain in time"), "{}", last.note);
}

#[test]
fn a_plan_read_again_matches_but_for_its_id_and_time() {
    let prepared = plan(Consent::BoundGrant);
    let mut again = plan(Consent::BoundGrant);
    again.created_at = at(60).to_rfc3339();
    assert_ne!(again.id, prepared.id);
    assert!(same_plan(&again, &prepared));
    again.changes[0].to = "c".to_owned();
    assert!(!same_plan(&again, &prepared));
}

#[test]
fn plans_waiting_for_the_owner_expire() {
    let scratch = Scratch::new();
    let journal = Journal::open(&scratch.0).unwrap();
    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    // Approved too late: the plan ends and says so.
    let late = consent(&journal, &request(&entry, Choice::Now), at(21 * 60)).unwrap_err();
    assert_eq!(late.code, Failure::CONFLICT);
    assert!(late.message.contains("expired"));
    assert!(journal.active().unwrap().is_none());
    assert_eq!(journal.last().unwrap().unwrap().state, State::Expired);

    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    consent(&journal, &request(&entry, Choice::Now), now()).unwrap();
    let mut active = journal.active().unwrap().unwrap();
    assert!(!settle(&mut active, at(10 * 60)).unwrap());
    let mut active = journal.active().unwrap().unwrap();
    assert!(settle(&mut active, at(16 * 60)).unwrap());
    let last = journal.last().unwrap().unwrap();
    assert_eq!(last.state, State::Expired);
    assert!(last.note.contains("deadline"));

    // A plan left while preparing is aborted at start, a run by hand's too:
    // settling happens only when no run holds the install.
    let mut preparing = journal
        .begin(plan(Consent::BoundGrant), None, None, false)
        .unwrap();
    assert!(settle(&mut preparing, now()).unwrap());
    assert_eq!(journal.last().unwrap().unwrap().state, State::Aborted);
    let mut by_hand = journal
        .begin(plan(Consent::OwnerCli), None, None, false)
        .unwrap();
    assert!(settle(&mut by_hand, now()).unwrap());
    let mut ready = journal
        .begin(plan(Consent::OwnerCli), None, None, false)
        .unwrap();
    ready.record(State::Ready, "").unwrap();
    assert!(!settle(&mut ready, at(HOUR)).unwrap());
}

#[test]
fn cancel_ends_a_plan_before_it_starts() {
    let scratch = Scratch::new();
    let journal = Journal::open(&scratch.0).unwrap();
    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    let status_before = status(&journal).unwrap();
    assert_eq!(status_before.active.unwrap().state, State::Ready);
    assert!(status_before.last.is_none());
    consent(&journal, &request(&entry, Choice::Now), now()).unwrap();
    assert_eq!(
        code(cancel(&journal, &new_id().unwrap())),
        Failure::NOT_FOUND
    );
    let view = cancel(&journal, &entry.plan.id).unwrap();
    assert_eq!(view.state, State::Aborted);
    assert_eq!(view.note, "cancelled by the owner");
    // The consent stays on the record.
    assert!(view.consent.is_some());
    let status_after = status(&journal).unwrap();
    assert!(status_after.active.is_none());
    assert_eq!(status_after.last.unwrap().state, State::Aborted);
}

#[test]
fn an_expired_plan_is_renewed_for_a_new_approval() {
    let scratch = Scratch::new();
    let journal = Journal::open(&scratch.0).unwrap();
    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    let id = entry.plan.id.clone();
    let digest = entry.plan.digest().0;
    let renew =
        |digest: &str, at: Timestamp| renewable(&journal, &id, digest, at).map(|e| e.view());
    consent(&journal, &request(&entry, Choice::Now), now()).unwrap();
    // While it waits to drain it is still active.
    assert_eq!(code(renew(&digest, now())), Failure::BUSY);
    let mut active = journal.active().unwrap().unwrap();
    assert!(settle(&mut active, at(16 * 60)).unwrap());
    assert_eq!(code(renew(&"00".repeat(32), now())), Failure::CONFLICT);
    assert_eq!(code(renew(&digest, at(25 * HOUR))), Failure::CONFLICT);
    let mut renewed = renewable(&journal, &id, &digest, now()).unwrap();
    renewed.record_renewed().unwrap();
    // Ready again, without the earlier consent, for a full 20 minutes; read
    // back from the journal the same.
    let active = journal.active().unwrap().unwrap();
    assert_eq!(active.state, State::Ready);
    assert_eq!(active.note, "renewed for a new approval");
    assert!(active.consent.is_none());
    assert!(active.expires_at().unwrap().unix() >= now().unix() + 19 * 60);
    assert_eq!(active.plan.digest().0, digest);
    consent(&journal, &request(&active, Choice::Now), now()).unwrap();
    // Cancelled, it is not renewed: it is prepared again.
    cancel(&journal, &id).unwrap();
    assert_eq!(code(renew(&digest, now())), Failure::CONFLICT);
    // Nor once another plan came after it.
    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    let mut later = journal.active().unwrap().unwrap();
    assert!(settle(&mut later, at(21 * 60)).unwrap());
    assert_eq!(code(renew(&digest, now())), Failure::NOT_FOUND);
    assert!(renewable(&journal, &entry.plan.id, &entry.plan.digest().0, now()).is_ok());
    // A plan run by hand never expires and is never renewed.
    let by_hand = journal
        .begin(plan(Consent::OwnerCli), None, None, false)
        .unwrap();
    let mut by_hand_entry = journal.active().unwrap().unwrap();
    assert!(by_hand_entry.record(State::Expired, "").is_err());
    let _ = by_hand;
}

fn server(scratch: &Scratch) -> Arc<Server> {
    Arc::new(Server {
        state_dir: scratch.0.join("state"),
        lock: scratch.0.join(LOCK),
        kind: Kind::Compose,
        runner: Arc::new(|| Box::new(native::service::System)),
        compose: Options {
            allow_prereleases: false,
            inside_waiting_period: false,
            settle: Duration::from_secs(1),
            registry: crate::REGISTRY.to_owned(),
            backup: true,
        },
        github_base: None,
        writing: Mutex::new(()),
        pulling: AtomicBool::new(false),
        starting: AtomicBool::new(false),
        applying: AtomicBool::new(false),
        roster: Roster::new(scratch.0.join("state"), Limits::default()),
        retried: Mutex::new(None),
    })
}

fn ask(socket: &Path, line: &[u8]) -> Value {
    let mut stream = UnixStream::connect(socket).unwrap();
    stream.write_all(line).unwrap();
    let mut answer = String::new();
    BufReader::new(stream).read_line(&mut answer).unwrap();
    serde_json::from_str(&answer).unwrap()
}

#[test]
fn the_socket_is_owner_only_and_answers_one_request_per_connection() {
    let scratch = Scratch::new();
    let path = scratch.0.join("u.sock");
    // Never another kind of file.
    fs::write(&path, "x").unwrap();
    assert!(
        bind(&path, None, false)
            .unwrap_err()
            .contains("not a socket")
    );
    fs::remove_file(&path).unwrap();
    let listener = bind(&path, None, false).unwrap();
    drop(listener);
    // A socket an earlier run left is replaced.
    drop(bind(&path, None, false).unwrap());
    assert_eq!(
        fs::metadata(&path).unwrap().permissions().mode() & 0o777,
        0o600
    );
    // A system-mode install lets the pirc group in, and nothing else.
    drop(bind(&path, None, true).unwrap());
    assert_eq!(
        fs::metadata(&path).unwrap().permissions().mode() & 0o777,
        0o660
    );
    let listener = bind(&path, None, false).unwrap();
    let server = server(&scratch);
    let journal = Journal::open(&server.state_dir).unwrap();
    let entry = ready(&journal, Consent::BoundGrant, HOUR);
    let serving = server.clone();
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            serving.answer(stream.unwrap());
        }
    });

    // What the job that updates a native updater asks the new one.
    assert!(crate::native::selfupdate::answers(&path));
    let answer = ask(&path, b"{\"protocol\":1,\"request\":{\"op\":\"status\"}}\n");
    assert_eq!(answer["protocol"], 1);
    assert_eq!(answer["status"]["active"]["state"], "ready");
    assert_eq!(answer["status"]["active"]["digest"], entry.plan.digest().0);
    assert_eq!(
        answer["status"]["active"]["plan"]["id"],
        json!(entry.plan.id)
    );
    // Another protocol, garbage, unknown fields and requests the updater
    // never takes.
    for (line, expected) in [
        (
            "{\"protocol\":2,\"request\":{\"op\":\"status\"}}\n",
            "protocol",
        ),
        ("not json\n", "invalid"),
        (
            "{\"protocol\":1,\"request\":{\"op\":\"status\",\"image\":\"x\"}}\n",
            "invalid",
        ),
        (
            "{\"protocol\":1,\"request\":{\"op\":\"apply\",\"plan\":\"x\"}}\n",
            "invalid",
        ),
        (
            "{\"protocol\":1,\"request\":{\"op\":\"prepare\",\"version\":\"latest\"}}\n",
            "invalid",
        ),
        // A relayed message that is no updater envelope.
        (
            "{\"protocol\":1,\"request\":{\"op\":\"relay\",\"node\":\"gpu\",\"envelope\":{}}}\n",
            "invalid",
        ),
    ] {
        let answer = ask(&path, line.as_bytes());
        assert_eq!(answer["error"]["code"], expected, "{line}");
    }
    // A participant's hello (P48, P69) is answered with a step, over the
    // link it came by.
    let hello = json!({"protocol": 1, "request": {"op": "relay", "node": "gpu", "registered": false,
        "envelope": {"type": "updater", "envelope": 1, "id": "m-1", "plan": null,
            "body": {"kind": "hello", "updater": "0.11.0", "installed": "0.11.0",
                     "platform": "linux-x86_64"}}}});
    let answer = ask(&path, format!("{hello}\n").as_bytes());
    assert_eq!(answer["envelope"]["id"], "m-1", "{answer}");
    assert_eq!(answer["envelope"]["body"]["link"], "update_only");
    // Consent through the socket, then a request too long to read.
    let consent_line =
        serde_json::to_string(&Request::new(Op::Consent(request(&entry, Choice::Now)))).unwrap()
            + "\n";
    let answer = ask(&path, consent_line.as_bytes());
    assert_eq!(answer["plan"]["state"], "consented", "{answer}");
    let mut long = vec![b' '; MAX_LINE_BYTES + 10];
    long.push(b'\n');
    let answer = ask(&path, &long);
    assert_eq!(answer["error"]["code"], "invalid");
    // While another process holds the install lock, nothing is written.
    let held = hold_install(&scratch.0.join(LOCK)).unwrap();
    let cancel_line = format!(
        "{{\"protocol\":1,\"request\":{{\"op\":\"cancel\",\"plan\":\"{}\"}}}}\n",
        entry.plan.id
    );
    let answer = ask(&path, cancel_line.as_bytes());
    assert_eq!(answer["error"]["code"], "busy");
    drop(held);
    let answer = ask(&path, cancel_line.as_bytes());
    assert_eq!(answer["plan"]["state"], "aborted", "{answer}");
}

#[test]
fn the_timer_ends_a_plan_left_preparing_by_a_run_by_hand() {
    let scratch = Scratch::new();
    let server = server(&scratch);
    let journal = Journal::open(&server.state_dir).unwrap();
    journal
        .begin(plan(Consent::OwnerCli), None, None, false)
        .unwrap();
    // The run holds the install while it works.
    let held = hold_install(&server.lock).unwrap();
    server.tick();
    assert_eq!(journal.active().unwrap().unwrap().state, State::Preparing);
    drop(held);
    server.tick();
    assert_eq!(journal.last().unwrap().unwrap().state, State::Aborted);
}

#[test]
fn the_timer_ends_a_preparing_plan_no_worker_pulls_for() {
    let scratch = Scratch::new();
    let server = server(&scratch);
    let journal = Journal::open(&server.state_dir).unwrap();
    let left = journal
        .begin(plan(Consent::BoundGrant), None, None, false)
        .unwrap();
    // While a worker pulls (it holds the install lock), the plan stays.
    server.pulling.store(true, Ordering::SeqCst);
    server.tick();
    assert_eq!(journal.active().unwrap().unwrap().state, State::Preparing);
    server.pulling.store(false, Ordering::SeqCst);
    let held = hold_install(&scratch.0.join(LOCK)).unwrap();
    server.tick();
    assert_eq!(journal.active().unwrap().unwrap().state, State::Preparing);
    drop(held);
    server.tick();
    let last = journal.last().unwrap().unwrap();
    assert_eq!(last.plan.id, left.plan.id);
    assert_eq!(last.state, State::Aborted);
}

#[test]
fn a_plan_file_not_yet_written_is_not_read() {
    let scratch = Scratch::new();
    let journal = Journal::open(&scratch.0).unwrap();
    fs::write(scratch.0.join("journal").join("upd_x.jsonl"), "").unwrap();
    assert!(status(&journal).unwrap().active.is_none());
    ready(&journal, Consent::BoundGrant, HOUR);
    assert_eq!(
        status(&journal).unwrap().active.unwrap().state,
        State::Ready
    );
}

/// A native install's plan approved through the Gateway: drained, it is
/// applied by the native updater, and the install runs the new release.
#[test]
fn a_native_plan_is_applied_once_the_gateway_drained() {
    let f = crate::native::tests::fixture();
    let id = {
        let native = f.open(None);
        f.plan(&native, Consent::BoundGrant).plan.id
    };
    let server = native_server(&f);
    let journal = Journal::open(&f.state).unwrap();
    let entry = journal.active().unwrap().unwrap();
    consent(&journal, &request(&entry, Choice::Now), now()).unwrap();
    start_or_end(&journal, &id, Ok(()), now()).unwrap();
    assert_eq!(server.on_drained(&id).unwrap().state, State::BackingUp);
    for _ in 0..200 {
        if !server.applying.load(Ordering::SeqCst) {
            break;
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    let last = journal.last().unwrap().unwrap();
    assert_eq!(
        (last.plan.id.as_str(), last.state),
        (id.as_str(), State::Done),
        "{}",
        last.note
    );
    assert_eq!(
        crate::native::releases::Releases::new(&f.root)
            .current()
            .unwrap(),
        "0.11.1"
    );
}

/// A native updater's server over the fixture's install.
fn native_server(f: &crate::native::tests::Fixture) -> Arc<Server> {
    let services = f.runner();
    Arc::new(Server {
        state_dir: f.state.clone(),
        lock: f.state.join(crate::native::LOCK),
        kind: Kind::Native,
        runner: Arc::new(move || Box::new(services.clone())),
        compose: Options {
            allow_prereleases: false,
            inside_waiting_period: false,
            settle: Duration::ZERO,
            registry: crate::REGISTRY.to_owned(),
            backup: true,
        },
        github_base: None,
        writing: Mutex::new(()),
        pulling: AtomicBool::new(false),
        starting: AtomicBool::new(false),
        applying: AtomicBool::new(false),
        roster: Roster::new(f.state.clone(), Limits::default()),
        retried: Mutex::new(None),
    })
}

/// An updater killed after the drain started, or while backing up, and
/// started again (plans/updates.md step 6's done-when): a plan left
/// draining keeps the same ID and waits for the Gateway until its drain
/// deadline, then ends; one left backing up is aborted, its partial
/// snapshot removed, and nothing is switched or restarted.
#[test]
fn an_updater_killed_after_drain_or_while_backing_up_recovers_the_same_plan() {
    let f = crate::native::tests::fixture();
    let id = {
        let native = f.open(None);
        f.plan(&native, Consent::BoundGrant).plan.id
    };
    let journal = Journal::open(&f.state).unwrap();
    let entry = journal.active().unwrap().unwrap();
    consent(&journal, &request(&entry, Choice::Now), now()).unwrap();
    start_or_end(&journal, &id, Ok(()), now()).unwrap();
    f.commands();

    // Killed while the Gateway drains, inside the drain's time.
    native_server(&f).recover();
    let active = journal.active().unwrap().unwrap();
    assert_eq!(
        (active.plan.id.as_str(), active.state),
        (id.as_str(), State::Draining)
    );
    // The Gateway reports drained to the new server: the same plan goes on.
    let server = native_server(&f);
    server.applying.store(true, Ordering::SeqCst); // the worker is not started
    assert_eq!(server.on_drained(&id).unwrap().state, State::BackingUp);

    // Killed while backing up, with half a snapshot written.
    let snapshot = f.state.join("snapshots").join(&id);
    fs::create_dir_all(&snapshot).unwrap();
    fs::write(snapshot.join("gateway.db"), b"half").unwrap();
    native_server(&f).recover();
    assert!(journal.active().unwrap().is_none());
    let last = journal.last().unwrap().unwrap();
    assert_eq!(
        (last.plan.id.as_str(), last.state),
        (id.as_str(), State::Aborted)
    );
    assert!(!snapshot.exists(), "the partial snapshot is removed");
    assert_eq!(
        crate::native::releases::Releases::new(&f.root)
            .current()
            .unwrap(),
        "0.11.0"
    );
    assert!(f.commands().is_empty(), "nothing was stopped or started");

    // A plan left draining past its drain deadline ends at the next start.
    let id = {
        let native = f.open(None);
        f.plan(&native, Consent::BoundGrant).plan.id
    };
    let entry = journal.active().unwrap().unwrap();
    consent(&journal, &request(&entry, Choice::Now), now()).unwrap();
    start_or_end(&journal, &id, Ok(()), at(-2 * HOUR)).unwrap();
    native_server(&f).recover();
    assert!(journal.active().unwrap().is_none());
    let last = journal.last().unwrap().unwrap();
    assert_eq!(last.plan.id, id);
    assert_eq!(last.state, State::Aborted, "{}", last.note);
    assert!(last.note.contains("did not drain in time"), "{}", last.note);
    assert_eq!(
        crate::native::releases::Releases::new(&f.root)
            .current()
            .unwrap(),
        "0.11.0"
    );
}

/// Cancel is taken while the updater's own worker holds the install (the
/// download and the wait for the nodes), and during the backup until the
/// swap begins; a run by hand still keeps it out.
#[test]
fn cancel_works_until_the_swap() {
    let scratch = Scratch::new();
    let server = server(&scratch);
    let journal = Journal::open(&server.state_dir).unwrap();
    let mut entry = ready(&journal, Consent::BoundGrant, HOUR);
    let held = hold_install(&server.lock).unwrap();
    assert_eq!(
        server.cancel_plan(&entry.plan.id).unwrap_err().code,
        Failure::BUSY
    );
    server.starting.store(true, Ordering::SeqCst);
    assert_eq!(
        server.cancel_plan(&entry.plan.id).unwrap().state,
        State::Aborted
    );
    entry = ready(&journal, Consent::BoundGrant, HOUR);
    consent(&journal, &request(&entry, Choice::Now), now()).unwrap();
    start_or_end(&journal, &entry.plan.id, Ok(()), now()).unwrap();
    drained(&journal, &entry.plan.id).unwrap();
    let id = entry.plan.id.clone();
    assert_eq!(server.cancel_plan(&id).unwrap().state, State::BackingUp);
    assert_eq!(server.roster.begin_swap(&id).unwrap_err(), CANCELLED);
    // Once the swap has begun it is refused.
    server.roster.cancel("another");
    server.roster.begin_swap(&id).unwrap();
    assert_eq!(server.cancel_plan(&id).unwrap_err().code, Failure::CONFLICT);
    drop(held);
}
