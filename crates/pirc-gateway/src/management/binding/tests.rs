use std::sync::Arc;
use std::sync::atomic::{AtomicI64, Ordering};

use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use serde_json::{Value, json};

use super::*;
use crate::app::AppState;
use crate::db::Db;
use crate::devices::DeviceTokens;
use crate::management::{
    MANAGEMENT_GRANT_TTL_MS, MANAGEMENT_REQUEST_TTL_MS, ManagementGrant, ManagementGrantAuthorizer,
};
use crate::test_support::{app_with_models, call};
use crate::util::random_bytes;

/// A stored object standing in for an update plan or an export selection.
struct Stored {
    kind: BindingKind,
    object: Value,
    summary: String,
}

impl Stored {
    fn plan(version: &str) -> Self {
        Self {
            kind: BindingKind::UpdatePlan,
            object: json!({ "target": version, "hosts": ["gateway", "node-1"] }),
            summary: format!("Update to {version} on 2 hosts"),
        }
    }
}

impl BoundObject for Stored {
    fn binding_kind(&self) -> BindingKind {
        self.kind
    }
    fn digest(&self) -> ObjectDigest {
        ObjectDigest::of_json(&self.object)
    }
    fn display_summary(&self) -> String {
        self.summary.clone()
    }
}

fn verifier() -> String {
    URL_SAFE_NO_PAD.encode(random_bytes::<32>())
}

fn store() -> (Arc<DeviceTokens>, NativeManagementGrants, Arc<AtomicI64>) {
    let devices = DeviceTokens::new(Arc::new(Db::memory()), 7 * 86_400_000, 30 * 86_400_000);
    let clock = Arc::new(AtomicI64::new(1_000_000));
    let read = clock.clone();
    let grants = NativeManagementGrants::with_clock(
        devices.clone(),
        Arc::new(move || read.load(Ordering::SeqCst)),
    );
    (devices, grants, clock)
}

/// A bound request opened, approved by the browser and claimed, in memory.
fn claimed(grants: &NativeManagementGrants, device_id: &str, object: &Stored) -> ManagementGrant {
    let secret = verifier();
    let created = grants
        .create_bound("owner", device_id, &sha256_hex(&secret), object, true)
        .unwrap();
    grants
        .decide("owner", None, &created.request.id, true)
        .unwrap();
    grants
        .claim(
            "owner",
            device_id,
            &created.request.id,
            &secret,
            Some(object.digest().as_str()),
        )
        .unwrap()
}

fn redeem(
    grants: &NativeManagementGrants,
    device_id: &str,
    token: &str,
    object: &Stored,
) -> Result<(), u16> {
    grants
        .redeem_bound("owner", device_id, token, object)
        .map_err(|error| error.status)
}

// The API level: a paired device, a browser and the router.

struct Fixture {
    app: AppState,
    token: String,
    device_id: String,
    _dir: tempfile::TempDir,
}

fn fixture() -> Fixture {
    let (app, dir) = app_with_models(json!({}));
    let (device, token) = app.devices.create("alice", "Pixel").unwrap();
    Fixture {
        app,
        token,
        device_id: device.id,
        _dir: dir,
    }
}

impl Fixture {
    fn open(&self, object: &Stored, secret: &str) -> String {
        self.app
            .management
            .create_bound("alice", &self.device_id, &sha256_hex(secret), object, false)
            .unwrap()
            .request
            .id
    }

    async fn device(&self, method: &str, path: &str, body: Option<Value>) -> (u16, Value) {
        call(&self.app, method, path, None, Some(&self.token), body).await
    }

    async fn browser(&self, method: &str, path: &str) -> (u16, Value) {
        call(&self.app, method, path, Some("alice"), None, None).await
    }
}

fn path(id: &str, action: &str) -> String {
    let base = format!("/api/native-management/requests/{id}");
    if action.is_empty() {
        base
    } else {
        format!("{base}/{action}")
    }
}

#[tokio::test]
async fn the_approval_shows_the_summary_the_gateway_wrote_from_the_object() {
    let f = fixture();
    let object = Stored::plan("0.12.0");
    let id = f.open(&object, &verifier());

    let (code, seen) = f.browser("GET", &path(&id, "")).await;
    assert_eq!(code, 200, "{seen}");
    assert_eq!(seen["capabilities"], json!(["updates:apply"]));
    assert_eq!(
        seen["binding"],
        json!({
            "kind": "update_plan",
            "digest": object.digest().as_str(),
            "summary": "Update to 0.12.0 on 2 hosts",
        })
    );
    // The requesting device reads the same.
    let (_, from_device) = f.device("GET", &path(&id, ""), None).await;
    assert_eq!(from_device["binding"], seen["binding"]);

    let (code, approved) = f.browser("POST", &path(&id, "approve")).await;
    assert_eq!(code, 200, "{approved}");
    assert_eq!(approved["binding"], seen["binding"]);
}

#[tokio::test]
async fn a_client_cannot_supply_a_binding_summary_kind_or_bound_capability() {
    let f = fixture();
    let challenge = sha256_hex("x");
    for body in [
        json!({ "challenge": challenge, "capabilities": ["providers"],
                "binding": { "kind": "update_plan", "digest": "a".repeat(64),
                             "summary": "Harmless" } }),
        json!({ "challenge": challenge, "capabilities": ["providers"],
                "summary": "Harmless" }),
        json!({ "challenge": challenge, "capabilities": ["providers"],
                "kind": "export_selection" }),
        // A bound capability cannot be asked for without its object.
        json!({ "challenge": challenge, "capabilities": ["updates:apply"] }),
        json!({ "challenge": challenge, "capabilities": ["exports:create"] }),
        json!({ "challenge": challenge, "capabilities": ["providers", "updates:apply"] }),
    ] {
        let (code, reply) = f
            .device(
                "POST",
                "/api/native-management/requests",
                Some(body.clone()),
            )
            .await;
        assert_eq!(code, 400, "{body} -> {reply}");
    }
    // An ordinary request still works and carries no binding.
    let (code, created) = f
        .device(
            "POST",
            "/api/native-management/requests",
            Some(json!({ "challenge": challenge, "capabilities": ["providers"] })),
        )
        .await;
    assert_eq!(code, 201, "{created}");
    assert!(created.get("binding").is_none());
}

#[tokio::test]
async fn a_bound_request_is_claimed_once_and_only_with_its_digest() {
    let f = fixture();
    let object = Stored::plan("0.12.0");
    let secret = verifier();
    let id = f.open(&object, &secret);
    f.browser("POST", &path(&id, "approve")).await;

    let route = path(&id, "claim");
    let claim = |digest: Option<&str>| {
        let mut body = json!({ "verifier": secret });
        if let Some(digest) = digest {
            body["digest"] = json!(digest);
        }
        f.device("POST", &route, Some(body))
    };
    // No digest, a malformed digest and another object's digest are refused;
    // none of them uses up the request.
    assert_eq!(claim(None).await.0, 400);
    assert_eq!(claim(Some("nope")).await.0, 400);
    let other = Stored::plan("0.13.0").digest();
    let (code, reply) = claim(Some(other.as_str())).await;
    assert_eq!(code, 409, "{reply}");

    let digest = object.digest();
    let (code, grant) = claim(Some(digest.as_str())).await;
    assert_eq!(code, 200, "{grant}");
    assert_eq!(grant["capabilities"], json!(["updates:apply"]));
    assert_eq!(grant["binding"]["digest"], json!(digest.as_str()));
    assert_eq!(
        grant["binding"]["summary"],
        json!("Update to 0.12.0 on 2 hosts")
    );
    // A second claim, even with the right digest, finds nothing to claim.
    assert_eq!(claim(Some(digest.as_str())).await.0, 409);
}

#[tokio::test]
async fn an_unbound_request_is_unchanged_and_refuses_a_digest() {
    let f = fixture();
    let secret = verifier();
    let (_, created) = f
        .device(
            "POST",
            "/api/native-management/requests",
            Some(json!({ "challenge": sha256_hex(&secret), "capabilities": ["devices:read"] })),
        )
        .await;
    let id = created["id"].as_str().unwrap().to_owned();
    f.browser("POST", &path(&id, "approve")).await;
    let (code, _) = f
        .device(
            "POST",
            &path(&id, "claim"),
            Some(json!({ "verifier": secret, "digest": "a".repeat(64) })),
        )
        .await;
    assert_eq!(code, 400);
    let (code, grant) = f
        .device(
            "POST",
            &path(&id, "claim"),
            Some(json!({ "verifier": secret })),
        )
        .await;
    assert_eq!(code, 200, "{grant}");
    assert!(grant.get("binding").is_none());
    // The grant works on its route as before.
    let token = grant["token"].as_str().unwrap();
    assert!(
        f.app
            .management
            .authorize("alice", &f.device_id, token, "GET", "/api/devices")
    );
}

#[test]
fn a_grant_is_redeemed_once_for_an_object_with_the_same_digest() {
    let (devices, grants, _) = store();
    let (phone, _) = devices.create("owner", "Pixel").unwrap();
    let plan = Stored::plan("0.12.0");
    let grant = claimed(&grants, &phone.id, &plan);

    // Another object, or the same bytes under another kind, is refused and
    // leaves the grant as it was.
    assert_eq!(
        redeem(&grants, &phone.id, &grant.token, &Stored::plan("0.12.1")),
        Err(409)
    );
    let same_bytes_other_kind = Stored {
        kind: BindingKind::ExportSelection,
        object: plan.object.clone(),
        summary: "Export".into(),
    };
    assert_eq!(
        redeem(&grants, &phone.id, &grant.token, &same_bytes_other_kind),
        Err(409)
    );
    // Not the owner, not the device, not the token.
    let (tablet, _) = devices.create("owner", "Tablet").unwrap();
    assert_eq!(
        grants
            .redeem_bound("other", &phone.id, &grant.token, &plan)
            .map_err(|e| e.status),
        Err(403)
    );
    assert_eq!(redeem(&grants, &tablet.id, &grant.token, &plan), Err(403));
    assert_eq!(
        redeem(&grants, &phone.id, "pirc_mgmt_wrong", &plan),
        Err(403)
    );

    assert_eq!(redeem(&grants, &phone.id, &grant.token, &plan), Ok(()));
    // The second use is refused; the request shows it was spent.
    assert_eq!(redeem(&grants, &phone.id, &grant.token, &plan), Err(403));
    let id = grants
        .lock()
        .requests
        .values()
        .next()
        .map(|request| request.id.clone())
        .unwrap();
    assert_eq!(
        grants.view("owner", None, &id).unwrap().status,
        ManagementRequestStatus::Used
    );
}

#[test]
fn a_bound_grant_opens_no_management_route_and_an_unbound_one_cannot_be_redeemed() {
    let (devices, grants, _) = store();
    let (phone, _) = devices.create("owner", "Pixel").unwrap();
    let plan = Stored::plan("0.12.0");
    let grant = claimed(&grants, &phone.id, &plan);
    for (method, route) in [
        ("GET", "/api/providers"),
        ("POST", "/api/providers"),
        ("GET", "/api/devices"),
        ("POST", "/api/devices"),
        ("DELETE", "/api/devices/x"),
        ("POST", "/api/provider-auth/sessions"),
    ] {
        assert!(
            !grants.authorize("owner", &phone.id, &grant.token, method, route),
            "{method} {route}"
        );
    }
    // The grant is still good for its object after those refusals.
    assert_eq!(redeem(&grants, &phone.id, &grant.token, &plan), Ok(()));

    // An ordinary grant is no consent for any object.
    let secret = verifier();
    let created = grants
        .create(
            "owner",
            &phone.id,
            &sha256_hex(&secret),
            vec![ManagementCapability::Providers],
            true,
        )
        .unwrap();
    grants
        .decide("owner", None, &created.request.id, true)
        .unwrap();
    let ordinary = grants
        .claim("owner", &phone.id, &created.request.id, &secret, None)
        .unwrap();
    assert_eq!(redeem(&grants, &phone.id, &ordinary.token, &plan), Err(403));
    assert!(grants.authorize("owner", &phone.id, &ordinary.token, "GET", "/api/providers"));
}

#[test]
fn expiry_is_the_same_as_for_an_unbound_grant() {
    let (devices, grants, clock) = store();
    let (phone, _) = devices.create("owner", "Pixel").unwrap();
    let plan = Stored::plan("0.12.0");

    // A request that is not claimed within five minutes expires.
    let secret = verifier();
    let pending = grants
        .create_bound("owner", &phone.id, &sha256_hex(&secret), &plan, false)
        .unwrap();
    assert_eq!(
        pending.request.expires_at - pending.request.server_now,
        MANAGEMENT_REQUEST_TTL_MS
    );
    grants
        .decide("owner", None, &pending.request.id, true)
        .unwrap();
    clock.fetch_add(MANAGEMENT_REQUEST_TTL_MS, Ordering::SeqCst);
    let late = grants.claim(
        "owner",
        &phone.id,
        &pending.request.id,
        &secret,
        Some(plan.digest().as_str()),
    );
    assert_eq!(late.map_err(|e| e.status).err(), Some(409));

    // A claimed grant lives fifteen minutes: valid just before, refused at
    // the end.
    let grant = claimed(&grants, &phone.id, &plan);
    assert_eq!(grant.expires_at - grant.server_now, MANAGEMENT_GRANT_TTL_MS);
    clock.fetch_add(MANAGEMENT_GRANT_TTL_MS - 1, Ordering::SeqCst);
    let again = claimed(&grants, &phone.id, &plan);
    // Opening another request replaced the first, which ends its grant.
    assert_eq!(redeem(&grants, &phone.id, &grant.token, &plan), Err(403));
    clock.fetch_add(MANAGEMENT_GRANT_TTL_MS - 1, Ordering::SeqCst);
    assert_eq!(redeem(&grants, &phone.id, &again.token, &plan), Ok(()));
    let last = claimed(&grants, &phone.id, &plan);
    clock.fetch_add(MANAGEMENT_GRANT_TTL_MS, Ordering::SeqCst);
    assert_eq!(redeem(&grants, &phone.id, &last.token, &plan), Err(403));
}

#[test]
fn a_revoked_device_or_a_cancelled_request_spends_nothing() {
    let (devices, grants, _) = store();
    let (phone, _) = devices.create("owner", "Pixel").unwrap();
    let plan = Stored::plan("0.12.0");
    let grant = claimed(&grants, &phone.id, &plan);
    devices.revoke("owner", &phone.id).unwrap();
    assert_eq!(redeem(&grants, &phone.id, &grant.token, &plan), Err(403));

    let (tablet, _) = devices.create("owner", "Tablet").unwrap();
    let grant = claimed(&grants, &tablet.id, &plan);
    let id = grants
        .lock()
        .requests
        .values()
        .find(|request| request.device_id == tablet.id && request.is_active(1_000_000))
        .map(|request| request.id.clone())
        .unwrap();
    grants.cancel("owner", Some(&tablet.id), &id).unwrap();
    assert_eq!(redeem(&grants, &tablet.id, &grant.token, &plan), Err(403));
}

#[test]
fn only_plain_bounded_summaries_from_the_object_are_accepted() {
    let (devices, grants, _) = store();
    let (phone, _) = devices.create("owner", "Pixel").unwrap();
    let open = |summary: String| {
        let object = Stored {
            summary,
            ..Stored::plan("0.12.0")
        };
        grants
            .create_bound("owner", &phone.id, &sha256_hex("s"), &object, true)
            .map(|created| created.request.binding)
            .map_err(|e| e.status)
    };
    // Multi-line text is fine.
    let shown = open("Update to 0.12.0\n2 hosts: gateway, node-1".into())
        .unwrap()
        .unwrap();
    assert_eq!(shown.summary, "Update to 0.12.0\n2 hosts: gateway, node-1");

    for bad in [
        String::new(),
        "  \n ".to_owned(),
        "x".repeat(MAX_SUMMARY_CHARS + 1),
        vec!["line"; MAX_SUMMARY_LINES + 1].join("\n"),
        "a\u{0}b".to_owned(),
        "a\rb".to_owned(),
        "a\tb".to_owned(),
        "a\u{1b}[31mb".to_owned(),
        "a\u{202e}b".to_owned(),
        "a\u{200b}b".to_owned(),
        "a\u{2066}b".to_owned(),
        "a\u{feff}b".to_owned(),
        "a\u{e0041}b".to_owned(),
    ] {
        assert_eq!(open(bad.clone()).map(|_| ()), Err(500), "{bad:?}");
    }
    assert!(open("x".repeat(MAX_SUMMARY_CHARS)).is_ok());
    assert!(open(vec!["line"; MAX_SUMMARY_LINES].join("\n")).is_ok());
}

#[test]
fn digests_follow_the_canonical_form_and_the_kind_picks_the_capability() {
    let a = ObjectDigest::of_json(&json!({ "b": 1, "a": [1.0, { "y": 2, "x": 3 }] }));
    let b = ObjectDigest::of_json(&json!({ "a": [1, { "x": 3, "y": 2 }], "b": 1 }));
    assert_eq!(a, b);
    assert_ne!(a, ObjectDigest::of_json(&json!({ "a": [2], "b": 1 })));
    assert_eq!(a.as_str().len(), 64);
    assert_eq!(ObjectDigest::parse(a.as_str()), Some(a));
    for bad in ["", "ABC", &"A".repeat(64), &"g".repeat(64), &"a".repeat(63)] {
        assert_eq!(ObjectDigest::parse(bad), None, "{bad}");
    }
    assert_eq!(
        serde_json::to_value([BindingKind::UpdatePlan, BindingKind::ExportSelection]).unwrap(),
        json!(["update_plan", "export_selection"])
    );
    assert_eq!(
        serde_json::to_value([
            BindingKind::UpdatePlan.capability(),
            BindingKind::ExportSelection.capability()
        ])
        .unwrap(),
        json!(["updates:apply", "exports:create"])
    );
    for capability in [
        ManagementCapability::Providers,
        ManagementCapability::DevicesRead,
        ManagementCapability::DevicesRevoke,
        ManagementCapability::DevicesPair,
    ] {
        assert!(!capability.requires_binding());
    }
    // No route maps to a bound capability.
    assert_eq!(
        crate::management::capability_for_route("POST", "/api/updates"),
        None
    );
}
