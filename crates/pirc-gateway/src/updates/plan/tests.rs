use std::sync::Mutex;

use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use pirc_update_plan::socket::{ConsentRecord, PROTOCOL};
use pirc_update_plan::{Change, Consent, FORMAT, Release};
use tokio::net::UnixListener;

use super::*;
use crate::test_support::{app_with_models, call};
use crate::util::{random_bytes, sha256_hex};

/// A stand-in for the coordinator: one plan, the requests it was sent.
#[derive(Default)]
struct Fake {
    active: Option<PlanView>,
    last: Option<PlanView>,
    requests: Vec<Value>,
    /// Sent instead of the plan's own digest.
    wrong_digest: bool,
    /// Every request is refused with this code.
    refuse: Option<&'static str>,
}

type Shared = Arc<Mutex<Fake>>;

fn plan() -> Plan {
    Plan {
        format: FORMAT,
        id: "upd_0123456789abcdef0123456789abcdef".to_owned(),
        action: Action::Update,
        consent: Consent::BoundGrant,
        install: Install::Compose {
            project: "pirc".to_owned(),
            dir: "/srv/pirc".to_owned(),
        },
        from_version: "0.11.0".to_owned(),
        to_version: "0.11.1".to_owned(),
        release: Some(Release {
            tag: "v0.11.1".to_owned(),
            published_at: "2026-12-01T00:00:00Z".to_owned(),
        }),
        changes: vec![Change {
            component: "gateway".to_owned(),
            from: "ghcr.io/mozufu/pirc-gateway@sha256:11".to_owned(),
            to: "ghcr.io/mozufu/pirc-gateway@sha256:22".to_owned(),
        }],
        created_at: "2026-12-04T00:00:00Z".to_owned(),
    }
}

fn view(plan: &Plan, state: PlanState) -> PlanView {
    PlanView {
        plan: serde_json::to_value(plan).unwrap(),
        digest: plan.digest().0,
        state,
        updated_at: "2026-12-04T00:00:00Z".to_owned(),
        note: String::new(),
        waiting_until: Some("2026-12-03T00:00:00Z".to_owned()),
        expires_at: None,
        consent: None,
        drain: None,
    }
}

impl Fake {
    fn answer(&mut self, request: Request) -> Response {
        self.requests
            .push(serde_json::to_value(&request.request).unwrap());
        if let Some(code) = self.refuse {
            return Response::failure(Failure::new(code, "refused by the stand-in"));
        }
        let mut answer = match request.request {
            Op::Status {} => {
                return Response::status(Status {
                    version: "0.11.0".to_owned(),
                    active: self.active.clone().map(|view| self.dress(view)),
                    last: self.last.clone(),
                    ..Status::default()
                });
            }
            Op::Prepare { .. } => {
                self.active = Some(view(&plan(), PlanState::Ready));
                self.active.clone().unwrap()
            }
            Op::Consent(consent) => {
                let Some(active) = self.active.as_mut() else {
                    return Response::failure(Failure::new(Failure::NOT_FOUND, "none"));
                };
                if active.state != PlanState::Ready || active.digest != consent.digest {
                    return Response::failure(Failure::new(Failure::CONFLICT, "not ready"));
                }
                active.state = PlanState::Consented;
                active.consent = Some(ConsentRecord {
                    choice: consent.choice,
                    deadline: "2026-12-04T00:15:00Z".to_owned(),
                    overrun: consent.overrun,
                    at: "2026-12-04T00:00:00Z".to_owned(),
                });
                active.clone()
            }
            Op::Idle { .. } | Op::Drained { .. } | Op::Relay { .. } | Op::Activity { .. } => {
                return Response::failure(Failure::new(Failure::CONFLICT, "not draining"));
            }
            Op::Cancel { .. } => {
                let mut ended = self.active.take().unwrap();
                ended.state = PlanState::Aborted;
                self.last = Some(ended.clone());
                ended
            }
            Op::Renew { plan, digest } => {
                let Some(last) = self.last.take() else {
                    return Response::failure(Failure::new(Failure::NOT_FOUND, "none"));
                };
                if last.state != PlanState::Expired
                    || last.digest != digest
                    || last.plan["id"] != plan
                {
                    self.last = Some(last);
                    return Response::failure(Failure::new(Failure::CONFLICT, "not renewable"));
                }
                let mut renewed = last;
                renewed.state = PlanState::Ready;
                renewed.consent = None;
                self.active = Some(renewed.clone());
                renewed
            }
        };
        answer = self.dress(answer);
        Response::plan(answer)
    }

    fn dress(&self, mut view: PlanView) -> PlanView {
        if self.wrong_digest {
            view.digest = "0".repeat(64);
        }
        view
    }
}

struct Fixture {
    app: AppState,
    token: String,
    fake: Shared,
    socket: PathBuf,
    _dir: tempfile::TempDir,
}

impl Drop for Fixture {
    fn drop(&mut self) {
        if let Some(dir) = self.socket.parent() {
            let _ = std::fs::remove_dir_all(dir);
        }
    }
}

/// A short path: a socket's must fit in about 100 bytes.
fn short_dir() -> PathBuf {
    let dir = PathBuf::from("/tmp").join(format!("pg{}", &sha256_hex(verifier())[..10]));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

async fn fixture(listening: bool) -> Fixture {
    fixture_with(listening, r#"{"node":"0123456789abcdef0123456789abcdef"}"#).await
}

async fn fixture_with(listening: bool, tokens: &str) -> Fixture {
    let (app, dir) = crate::test_support::app_with_node_tokens(json!({}), tokens);
    // The registered node is the chat node, which the updater updates.
    assert!(crate::db::Store::claim_assistant_node(&*app.db.lock(), "node").unwrap());
    let (_, token) = app.devices.create("alice", "Pixel").unwrap();
    let socket = short_dir().join("u.sock");
    app.slots.set(Arc::new(UpdaterSocket {
        path: Some(socket.clone()),
    }));
    let fake: Shared = Arc::default();
    if listening {
        let listener = UnixListener::bind(&socket).unwrap();
        let state = fake.clone();
        tokio::spawn(async move {
            loop {
                let (stream, _) = listener.accept().await.unwrap();
                let mut reader = BufReader::new(stream);
                let mut line = String::new();
                reader.read_line(&mut line).await.unwrap();
                // Read as strictly as the updater does.
                let request: Request = serde_json::from_str(&line).unwrap();
                assert_eq!(request.protocol, PROTOCOL);
                let answer = state.lock().unwrap().answer(request);
                let mut text = serde_json::to_string(&answer).unwrap();
                text.push('\n');
                reader.get_mut().write_all(text.as_bytes()).await.unwrap();
            }
        });
    }
    Fixture {
        app,
        token,
        fake,
        socket,
        _dir: dir,
    }
}

impl Fixture {
    async fn device(&self, method: &str, path: &str, body: Option<Value>) -> (u16, Value) {
        call(&self.app, method, path, None, Some(&self.token), body).await
    }

    async fn browser(&self, method: &str, path: &str, body: Option<Value>) -> (u16, Value) {
        call(&self.app, method, path, Some("alice"), None, body).await
    }

    fn sent(&self) -> Vec<Value> {
        self.fake.lock().unwrap().requests.clone()
    }

    /// Opens the bound request for the plan, approves it in the browser and
    /// claims the grant from the device.
    async fn grant(&self, digest: &str) -> String {
        let secret = verifier();
        let (code, created) = self
            .device(
                "POST",
                "/api/updates/plan/approval",
                Some(json!({
                    "planId": plan().id,
                    "digest": digest,
                    "challenge": sha256_hex(&secret),
                })),
            )
            .await;
        assert_eq!(code, 201, "{created}");
        let id = created["id"].as_str().unwrap().to_owned();
        let route = format!("/api/native-management/requests/{id}");
        let (code, approved) = self
            .browser("POST", &format!("{route}/approve"), None)
            .await;
        assert_eq!(code, 200, "{approved}");
        let (code, grant) = self
            .device(
                "POST",
                &format!("{route}/claim"),
                Some(json!({ "verifier": secret, "digest": digest })),
            )
            .await;
        assert_eq!(code, 200, "{grant}");
        grant["token"].as_str().unwrap().to_owned()
    }
}

fn verifier() -> String {
    URL_SAFE_NO_PAD.encode(random_bytes::<32>())
}

fn consent_body(digest: &str, grant: &str) -> Value {
    json!({
        "planId": plan().id,
        "digest": digest,
        "grant": grant,
        "choice": "now",
        "overrun": { "kind": "cancel" },
    })
}

#[tokio::test]
async fn without_an_updater_updates_stay_manual() {
    let (app, _dir) = app_with_models(json!({}));
    let (code, seen) = call(&app, "GET", "/api/updates/plan", Some("alice"), None, None).await;
    assert_eq!(code, 200);
    assert_eq!(
        seen,
        json!({ "available": false, "reason": "no_updater", "draining": false })
    );
    let (code, refused) = call(
        &app,
        "POST",
        "/api/updates/plan",
        Some("alice"),
        None,
        Some(json!({ "version": "0.11.1" })),
    )
    .await;
    assert_eq!(code, 503, "{refused}");

    // Configured, but nothing listens.
    let f = fixture(false).await;
    let (code, seen) = f.browser("GET", "/api/updates/plan", None).await;
    assert_eq!(code, 200);
    assert_eq!(seen["reason"], "unreachable");
}

#[tokio::test]
async fn the_owner_approves_the_plan_the_gateway_read_and_consent_reaches_the_updater() {
    let f = fixture(true).await;
    crate::updates::store::update_settings(
        &f.app.db.lock(),
        &serde_json::from_value(json!({ "revision": 1, "alsoOfferPrereleases": true })).unwrap(),
    )
    .unwrap();
    let (code, prepared) = f
        .browser(
            "POST",
            "/api/updates/plan",
            Some(json!({ "version": "0.11.1" })),
        )
        .await;
    assert_eq!(code, 202, "{prepared}");
    // The Gateway sends the version and its pre-release setting, nothing
    // else.
    assert_eq!(
        f.sent()[0],
        json!({ "op": "prepare", "version": "0.11.1", "prereleases": true })
    );
    let digest = plan().digest().0;
    assert_eq!(prepared["plan"]["digest"], digest);

    let (code, seen) = f.device("GET", "/api/updates/plan", None).await;
    assert_eq!(code, 200, "{seen}");
    assert_eq!(seen["available"], true);
    assert_eq!(seen["active"]["state"], "ready");
    assert_eq!(seen["active"]["plan"]["id"], plan().id);
    let summary = seen["active"]["summary"].as_str().unwrap().to_owned();
    assert!(summary.starts_with("Update pirc from 0.11.0 to 0.11.1."));
    assert!(summary.contains("gateway: ghcr.io/mozufu/pirc-gateway@sha256:22"));

    // A digest or plan the owner did not see opens nothing.
    for (id, wrong) in [
        (plan().id, "a".repeat(64)),
        ("upd_x".to_owned(), digest.clone()),
    ] {
        let (code, refused) = f
            .device(
                "POST",
                "/api/updates/plan/approval",
                Some(json!({ "planId": id, "digest": wrong, "challenge": sha256_hex("x") })),
            )
            .await;
        assert_eq!(code, 409, "{refused}");
    }
    // The browser alone cannot open it: the grant belongs to a device.
    let (code, _) = f
        .browser(
            "POST",
            "/api/updates/plan/approval",
            Some(json!({ "planId": plan().id, "digest": digest, "challenge": sha256_hex("x") })),
        )
        .await;
    assert_eq!(code, 403);

    let grant = f.grant(&digest).await;
    // The approval screen showed the Gateway's summary of that plan.
    let (code, consented) = f
        .device(
            "POST",
            "/api/updates/plan/consent",
            Some(consent_body(&digest, &grant)),
        )
        .await;
    assert_eq!(code, 200, "{consented}");
    assert_eq!(consented["plan"]["state"], "consented");
    let sent = f.sent();
    assert_eq!(
        sent.last().unwrap(),
        &json!({
            "op": "consent",
            "plan": plan().id,
            "digest": digest,
            "choice": "now",
            "deadline": null,
            "overrun": { "kind": "cancel" },
        })
    );
    // Once only: the plan is no longer ready, and the grant is spent.
    let (code, _) = f
        .device(
            "POST",
            "/api/updates/plan/consent",
            Some(consent_body(&digest, &grant)),
        )
        .await;
    assert_eq!(code, 409);

    let (code, cancelled) = f
        .browser(
            "POST",
            "/api/updates/plan/cancel",
            Some(json!({ "planId": plan().id })),
        )
        .await;
    assert_eq!(code, 200, "{cancelled}");
    assert_eq!(cancelled["plan"]["state"], "aborted");
    let (_, seen) = f.browser("GET", "/api/updates/plan", None).await;
    assert_eq!(seen["active"], Value::Null);
    assert_eq!(seen["last"]["state"], "aborted");
}

#[tokio::test]
async fn a_grant_is_spent_only_on_its_own_plan() {
    let f = fixture(true).await;
    f.browser(
        "POST",
        "/api/updates/plan",
        Some(json!({ "version": "0.11.1" })),
    )
    .await;
    let digest = plan().digest().0;
    // Not a grant, and an ordinary grant: refused, nothing sent.
    let (code, _) = f
        .device(
            "POST",
            "/api/updates/plan/consent",
            Some(consent_body(&digest, "pirc_mgmt_nothing")),
        )
        .await;
    assert_eq!(code, 403);
    assert!(f.sent().iter().all(|sent| sent["op"] != "consent"));
    // A grant claimed for this plan works after a refused attempt with
    // another digest.
    let grant = f.grant(&digest).await;
    let (code, _) = f
        .device(
            "POST",
            "/api/updates/plan/consent",
            Some(consent_body(&"b".repeat(64), &grant)),
        )
        .await;
    assert_eq!(code, 409);
    let (code, consented) = f
        .device(
            "POST",
            "/api/updates/plan/consent",
            Some(consent_body(&digest, &grant)),
        )
        .await;
    assert_eq!(code, 200, "{consented}");
    // Fields the route does not know are refused.
    let mut body = consent_body(&digest, &grant);
    body["images"] = json!(["evil"]);
    let (code, _) = f
        .device("POST", "/api/updates/plan/consent", Some(body))
        .await;
    assert_eq!(code, 400);
}

/// Step 6's token rule (P44): the grant must be valid when the owner's choice
/// is sent, which starts the drain. A grant that ran out first opens nothing:
/// the updater hears nothing, the plan stays `ready` and the fence stays down;
/// approving the same plan again works.
#[tokio::test]
async fn a_grant_that_expired_before_draining_is_refused_and_nothing_changes() {
    let f = fixture(true).await;
    f.browser(
        "POST",
        "/api/updates/plan",
        Some(json!({ "version": "0.11.1" })),
    )
    .await;
    let digest = plan().digest().0;
    let grant = f.grant(&digest).await;
    f.app
        .management
        .lapse(crate::management::MANAGEMENT_GRANT_TTL_MS);
    let (code, refused) = f
        .device(
            "POST",
            "/api/updates/plan/consent",
            Some(consent_body(&digest, &grant)),
        )
        .await;
    assert_eq!(code, 403, "{refused}");
    assert!(
        f.sent().iter().all(|sent| sent["op"] != "consent"),
        "an expired grant sends no consent"
    );
    let (_, seen) = f.device("GET", "/api/updates/plan", None).await;
    assert_eq!(seen["active"]["state"], "ready");
    assert_eq!(seen["active"]["consent"], Value::Null);
    assert_eq!(seen["draining"], false);
    // The owner approves the same plan again, with a new grant.
    let again = f.grant(&digest).await;
    let (code, consented) = f
        .device(
            "POST",
            "/api/updates/plan/consent",
            Some(consent_body(&digest, &again)),
        )
        .await;
    assert_eq!(code, 200, "{consented}");
    assert_eq!(consented["plan"]["state"], "consented");
}

#[tokio::test]
async fn a_plan_whose_digest_does_not_match_is_refused() {
    let f = fixture(true).await;
    f.browser(
        "POST",
        "/api/updates/plan",
        Some(json!({ "version": "0.11.1" })),
    )
    .await;
    f.fake.lock().unwrap().wrong_digest = true;
    let (code, seen) = f.browser("GET", "/api/updates/plan", None).await;
    assert_eq!(code, 502, "{seen}");
    let (code, _) = f
        .device(
            "POST",
            "/api/updates/plan/approval",
            Some(json!({
                "planId": plan().id,
                "digest": "0".repeat(64),
                "challenge": sha256_hex("x"),
            })),
        )
        .await;
    assert_eq!(code, 502);
}

#[tokio::test]
async fn the_updaters_refusals_keep_their_meaning() {
    let f = fixture(true).await;
    for (refusal, status) in [
        (Failure::BUSY, 409),
        (Failure::REFUSED, 422),
        (Failure::INVALID, 400),
        (Failure::PROTOCOL, 502),
    ] {
        f.fake.lock().unwrap().refuse = Some(refusal);
        let (code, refused) = f
            .browser(
                "POST",
                "/api/updates/plan",
                Some(json!({ "version": "0.11.1" })),
            )
            .await;
        assert_eq!(code, status, "{refusal}: {refused}");
        if refusal != Failure::PROTOCOL {
            assert_eq!(refused["error"]["message"], "refused by the stand-in");
        }
    }
}

#[tokio::test]
async fn a_choice_the_updater_would_refuse_does_not_spend_the_grant() {
    let f = fixture(true).await;
    f.browser(
        "POST",
        "/api/updates/plan",
        Some(json!({ "version": "0.11.1" })),
    )
    .await;
    // The release is still in its waiting period.
    f.fake
        .lock()
        .unwrap()
        .active
        .as_mut()
        .unwrap()
        .waiting_until = Some("2999-01-01T00:00:00Z".to_owned());
    let digest = plan().digest().0;
    let grant = f.grant(&digest).await;
    let mut when_idle = consent_body(&digest, &grant);
    when_idle["choice"] = json!("when_idle");
    let mut now_with_deadline = consent_body(&digest, &grant);
    now_with_deadline["deadline"] = json!("2999-01-01T00:00:00Z");
    let mut no_extra = consent_body(&digest, &grant);
    no_extra["overrun"] = json!({ "kind": "wait", "extraMinutes": 0 });
    for (body, status) in [(when_idle, 422), (now_with_deadline, 400), (no_extra, 400)] {
        let (code, refused) = f
            .device("POST", "/api/updates/plan/consent", Some(body))
            .await;
        assert_eq!(code, status, "{refused}");
    }
    assert!(f.sent().iter().all(|sent| sent["op"] != "consent"));
    // The grant still works for a choice the updater takes.
    let (code, consented) = f
        .device(
            "POST",
            "/api/updates/plan/consent",
            Some(consent_body(&digest, &grant)),
        )
        .await;
    assert_eq!(code, 200, "{consented}");
}

#[tokio::test]
async fn a_plan_run_by_hand_is_not_offered_for_approval() {
    let f = fixture(true).await;
    let mut by_hand = plan();
    by_hand.consent = Consent::OwnerCli;
    let digest = by_hand.digest().0;
    f.fake.lock().unwrap().active = Some(view(&by_hand, PlanState::Ready));
    let (code, refused) = f
        .device(
            "POST",
            "/api/updates/plan/approval",
            Some(json!({ "planId": by_hand.id, "digest": digest, "challenge": sha256_hex("x") })),
        )
        .await;
    assert_eq!(code, 409, "{refused}");
}

#[tokio::test]
async fn internal_failures_and_odd_ids_say_nothing_of_the_host() {
    let f = fixture(true).await;
    let (code, _) = f
        .browser(
            "POST",
            "/api/updates/plan/cancel",
            Some(json!({ "planId": "x\nforged log line" })),
        )
        .await;
    assert_eq!(code, 400);
    assert!(f.sent().is_empty());
    f.fake.lock().unwrap().refuse = Some(Failure::INTERNAL);
    let (code, refused) = f
        .browser(
            "POST",
            "/api/updates/plan",
            Some(json!({ "version": "0.11.1" })),
        )
        .await;
    assert_eq!(code, 502);
    assert_eq!(refused["error"]["message"], "The updater could not do this");
}

/// An expired plan is approved again without preparing it (P37): the
/// Gateway passes the ID and digest the owner saw, and the renewed plan is
/// approved and consented like a new one.
#[tokio::test]
async fn an_expired_plan_is_renewed_and_approved_again() {
    let f = fixture(true).await;
    let plan = plan();
    let digest = plan.digest().0;
    f.fake.lock().unwrap().last = Some(view(&plan, PlanState::Expired));
    for body in [
        json!({ "planId": "upd_x", "digest": digest }),
        json!({ "planId": plan.id, "digest": "zz" }),
        json!({ "planId": plan.id }),
    ] {
        let (code, _) = f
            .device("POST", "/api/updates/plan/renew", Some(body))
            .await;
        assert_eq!(code, 400);
    }
    let (code, refused) = f
        .device(
            "POST",
            "/api/updates/plan/renew",
            Some(json!({ "planId": plan.id, "digest": "ab".repeat(32) })),
        )
        .await;
    assert_eq!(code, 409, "{refused}");
    let (code, renewed) = f
        .device(
            "POST",
            "/api/updates/plan/renew",
            Some(json!({ "planId": plan.id, "digest": digest })),
        )
        .await;
    assert_eq!(code, 200, "{renewed}");
    assert_eq!(renewed["plan"]["state"], "ready");
    assert_eq!(renewed["plan"]["digest"], digest.as_str());
    assert!(
        f.sent()
            .contains(&json!({ "op": "renew", "plan": plan.id, "digest": digest }))
    );
    // The same plan is approved as before, with a new grant.
    let grant = f.grant(&digest).await;
    let (code, consented) = f
        .device(
            "POST",
            "/api/updates/plan/consent",
            Some(json!({
                "planId": plan.id,
                "digest": digest,
                "grant": grant,
                "choice": "now",
                "overrun": { "kind": "cancel" },
            })),
        )
        .await;
    assert_eq!(code, 200, "{consented}");
    assert_eq!(consented["plan"]["state"], "consented");
}

/// A release that changes how nodes connect is not prepared, nor approved,
/// while a registered node other than the chat node has no updater (P38).
#[tokio::test]
async fn an_update_that_would_leave_a_node_behind_is_refused() {
    let f = fixture_with(
        true,
        r#"{"node":"0123456789abcdef0123456789abcdef","gpu":"fedcba9876543210fedcba9876543210"}"#,
    )
    .await;
    // The Gateway does not know the release: it counts as changing nodes.
    let (code, refused) = f
        .device(
            "POST",
            "/api/updates/plan",
            Some(json!({ "version": "0.11.1" })),
        )
        .await;
    assert_eq!(code, 422, "{refused}");
    assert_eq!(refused["error"]["code"], "update_refused");
    assert!(
        refused["error"]["message"]
            .as_str()
            .unwrap()
            .contains(": gpu."),
        "{refused}"
    );
    assert!(f.sent().is_empty(), "nothing reaches the updater");

    // A release with the same node protocol and schema as the connected
    // nodes updates the Gateway host alone.
    let release = |protocol: u32| crate::updates::store::KeptRelease {
        tag: "v0.11.1".to_owned(),
        file: json!({
            "format": 1,
            "version": "0.11.1",
            "tag": "v0.11.1",
            "commit": "0123456789abcdef0123456789abcdef01234567",
            "url": "https://github.com/mozufu/pirc/releases/tag/v0.11.1",
            "apiVersion": 2,
            "nodeProtocol": protocol,
            "schema": {
                "gateway": { "target": 1136, "from": [1136] },
                "node": { "target": 2104, "from": [2104] },
            },
            "rewrites": [],
            "chromiumMinimum": "131.0.6778.0",
            "assets": [],
            "images": [],
        }),
        github: crate::updates::store::KeptGithub {
            immutable: true,
            prerelease: true,
            published_at: "2026-12-01T00:00:00Z".to_owned(),
        },
    };
    let keep = |protocol: u32| {
        crate::updates::store::record_good(
            &f.app.db.lock(),
            &json!({}),
            &[release(protocol)],
            &[],
            crate::util::now_ms(),
        )
        .unwrap();
    };
    f.app.nodes.set_test_node(
        crate::nodes::ConnectedNode {
            updater: None,
            host: Some(pirc_protocol::HostReport {
                version: "0.11.0".to_owned(),
                platform: "linux-x86_64".to_owned(),
                schema: 2104,
                install_kind: "archive".to_owned(),
                chromium: None,
                machine: None,
            }),
            id: "gpu".into(),
            role: pirc_protocol::NodeRole::Node,
            modes: vec![],
            workspaces: vec![],
            connected_at: crate::util::now_ms(),
            last_seen_at: crate::util::now_ms(),
            added: Default::default(),
        },
        |_| Err(crate::error::ApiError::internal()),
    );
    keep(pirc_protocol::NODE_PROTOCOL_VERSION);
    let (code, prepared) = f
        .device(
            "POST",
            "/api/updates/plan",
            Some(json!({ "version": "0.11.1" })),
        )
        .await;
    assert_eq!(code, 202, "{prepared}");
    // A new node protocol: refused again.
    keep(pirc_protocol::NODE_PROTOCOL_VERSION + 1);
    let (code, refused) = f
        .device(
            "POST",
            "/api/updates/plan",
            Some(json!({ "version": "0.11.1" })),
        )
        .await;
    assert_eq!(code, 422, "{refused}");
}

/// An owner with no paired device consents in the browser itself (P37):
/// never from a device, never while one is paired, only for the plan's
/// digest and confirmed version, and only from an allowed Origin.
#[tokio::test]
async fn a_web_only_owner_consents_in_the_browser() {
    let f = fixture(true).await;
    let (code, prepared) = f
        .browser(
            "POST",
            "/api/updates/plan",
            Some(json!({ "version": "0.11.1" })),
        )
        .await;
    assert_eq!(code, 202, "{prepared}");
    let digest = plan().digest().0;
    let body = |digest: &str, version: &str| {
        json!({
            "planId": plan().id,
            "digest": digest,
            "confirmVersion": version,
            "choice": "now",
            "overrun": { "kind": "cancel" },
        })
    };
    let path = "/api/updates/plan/browser-consent";
    // A paired device takes the bound grant instead.
    let (code, refused) = f.device("POST", path, Some(body(&digest, "0.11.1"))).await;
    assert_eq!(code, 403, "{refused}");
    // While the owner has one, the browser cannot approve either.
    let (code, refused) = f.browser("POST", path, Some(body(&digest, "0.11.1"))).await;
    assert_eq!(code, 409, "{refused}");
    assert!(refused.to_string().contains("paired device"), "{refused}");
    for device in f.app.devices.list("alice").unwrap() {
        f.app.devices.revoke("alice", &device.id).unwrap();
    }
    // Nor while the owner has one under their other name.
    let (other, _) = f.app.devices.create("bob", "Phone").unwrap();
    let (code, refused) = f.browser("POST", path, Some(body(&digest, "0.11.1"))).await;
    assert_eq!(code, 409, "{refused}");
    f.app.devices.revoke("bob", &other.id).unwrap();
    // Another site's page, or a request a plain form could send (no request
    // header, no JSON content type), is refused before anything is read.
    for (origin, shaped) in [("https://evil.example", true), ("https://a.example", false)] {
        let (code, _) = foreign(&f.app, path, origin, shaped, body(&digest, "0.11.1")).await;
        assert_eq!(code, if shaped { 403 } else { 415 }, "{origin} {shaped}");
    }
    // Another digest, or a version the owner did not confirm.
    let (code, _) = f
        .browser("POST", path, Some(body(&"a".repeat(64), "0.11.1")))
        .await;
    assert_eq!(code, 409);
    let (code, _) = f.browser("POST", path, Some(body(&digest, "0.11.2"))).await;
    assert_eq!(code, 409);
    // A grant has no place here.
    let mut with_grant = body(&digest, "0.11.1");
    with_grant["grant"] = json!("x");
    let (code, _) = f.browser("POST", path, Some(with_grant)).await;
    assert_eq!(code, 400);
    assert!(
        !f.sent().iter().any(|sent| sent["op"] == "consent"),
        "nothing was consented yet"
    );

    let (code, consented) = f.browser("POST", path, Some(body(&digest, "0.11.1"))).await;
    assert_eq!(code, 200, "{consented}");
    assert_eq!(consented["plan"]["state"], "consented");
    assert_eq!(
        f.sent().last().unwrap(),
        &json!({
            "op": "consent",
            "plan": plan().id,
            "digest": digest,
            "choice": "now",
            "deadline": null,
            "overrun": { "kind": "cancel" },
        })
    );
    // Once only.
    let (code, _) = f.browser("POST", path, Some(body(&digest, "0.11.1"))).await;
    assert_eq!(code, 409);
}

/// A browser request as `alice` from `origin`: `shaped` as the Web app sends
/// it, or else as a plain HTML form could (`text/plain`, no request header).
async fn foreign(
    app: &AppState,
    path: &str,
    origin: &str,
    shaped: bool,
    body: Value,
) -> (u16, Value) {
    use tower::ServiceExt;
    let mut req = axum::http::Request::builder()
        .method("POST")
        .uri(path)
        .header("host", "a.example")
        .header(crate::capabilities::HEADER, "test/2")
        .header("origin", origin)
        .header("x-pirc-user", "alice")
        .extension(axum::extract::ConnectInfo(
            "127.0.0.1:40000".parse::<std::net::SocketAddr>().unwrap(),
        ));
    req = if shaped {
        req.header("content-type", "application/json").header(
            crate::request_shape::REQUEST_HEADER,
            crate::request_shape::REQUEST_VALUE,
        )
    } else {
        req.header("content-type", "text/plain")
    };
    let response = crate::app::router(app.clone())
        .oneshot(req.body(axum::body::Body::from(body.to_string())).unwrap())
        .await
        .unwrap();
    let code = response.status().as_u16();
    let bytes = axum::body::to_bytes(response.into_body(), 1024 * 1024)
        .await
        .unwrap();
    (code, serde_json::from_slice(&bytes).unwrap_or(Value::Null))
}
