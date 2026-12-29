//! A revoked device's terminals and control end with it (plans/security.md,
//! Step 10). Revoking a device records, in the same transaction that deletes
//! its token, every node that hosts a session of its owner. Each of those
//! nodes is told the device id and the leases the device's clients hold
//! there: it ends the terminals that device opened and releases those
//! leases. A node that is offline is told when it registers again; a row
//! goes only after its node answered. The owner can then take control again
//! from another device.

use rusqlite::{Connection, OptionalExtension as _, params};
use serde_json::{Value, json};

use crate::app::AppState;
use crate::auth::Identity;
use crate::error::ApiResult;
use crate::util::now_ms;
use pirc_protocol::HttpMethod;

/// The node route that ends a device's terminals and releases its leases.
const NODE_ROUTE: &str = "/api/devices/revoke";

/// Record the nodes to tell, inside the transaction that deletes the
/// device's token; how many there are.
pub fn record(conn: &Connection, user: &str, device_id: &str) -> ApiResult<usize> {
    Ok(conn.execute(
        "INSERT OR IGNORE INTO device_revocations(device_id,owner_user,node_id,created_at)
         SELECT DISTINCT ?1, ?2, node_id, ?3 FROM sessions
         WHERE owner_user=?2 AND node_id IS NOT NULL",
        params![device_id, user, now_ms()],
    )?)
}

/// A revoked device a node has not yet been told about, as `GET
/// /api/devices` lists it under `pendingRevocations`.
#[derive(Debug, PartialEq, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Pending {
    pub device_id: String,
    /// The name the device had; absent after the Gateway restarted.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub label: Option<String>,
    pub node_id: String,
    /// When the device was revoked.
    pub since: i64,
}

/// The owner's revocations still waiting for a node, oldest first.
pub fn pending(app: &AppState, user: &str) -> ApiResult<Vec<Pending>> {
    let rows: Vec<(String, String, i64)> = {
        let conn = app.db.lock();
        let mut statement = conn.prepare(
            "SELECT device_id, node_id, created_at FROM device_revocations
             WHERE owner_user=?1 ORDER BY created_at, device_id, node_id",
        )?;
        statement
            .query_map([user], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)))?
            .collect::<Result<_, _>>()?
    };
    Ok(rows
        .into_iter()
        .map(|(device_id, node_id, since)| Pending {
            label: app.devices.revoked_name(&device_id),
            device_id,
            node_id,
            since,
        })
        .collect())
}

/// Which paired device's client holds the session's lease (`None`: a
/// browser), set each time the Gateway mirrors the node's lease.
pub fn set_lease_device(conn: &Connection, session: &str, device: Option<&str>) -> ApiResult<()> {
    conn.execute(
        "UPDATE leases SET device_id=?2 WHERE session_id=?1",
        params![session, device],
    )?;
    Ok(())
}

/// A lease a revoked device's client holds: the Gateway's session, the
/// node's, the client and its generation.
struct Held {
    session: String,
    remote: String,
    client: String,
    generation: i64,
}

/// How often the Gateway tries again the nodes it could not tell.
const RETRY_INTERVAL: std::time::Duration = std::time::Duration::from_secs(60);

/// Try again, in the background, every node not yet told.
pub fn start_retry(app: &AppState) {
    let app = app.clone();
    crate::sweeps::spawn("device revocations", move || async move {
        let mut interval = tokio::time::interval(RETRY_INTERVAL);
        interval.tick().await;
        loop {
            interval.tick().await;
            drain(&app, None, None).await;
        }
    });
}

/// Tell the connected nodes still to be told (only `node`, only `device`,
/// when given); a node that does not answer keeps its row for the next try.
pub async fn drain(app: &AppState, node: Option<&str>, device: Option<&str>) {
    let pending: Vec<(String, String, String)> = {
        let conn = app.db.lock();
        let rows = conn
            .prepare(
                "SELECT device_id, owner_user, node_id FROM device_revocations
                 WHERE (?1 IS NULL OR node_id=?1) AND (?2 IS NULL OR device_id=?2)
                 ORDER BY created_at",
            )
            .and_then(|mut statement| {
                statement
                    .query_map(params![node, device], |row| {
                        Ok((row.get(0)?, row.get(1)?, row.get(2)?))
                    })?
                    .collect::<Result<Vec<_>, _>>()
            });
        match rows {
            Ok(rows) => rows,
            Err(error) => {
                crate::log::error_event("database_failed", format!("device revocations: {error}"))
                    .emit();
                return;
            }
        }
    };
    // Each node is told on its own task, so one that does not answer (it waits
    // out the request timeout) delays no other; a node's own rows go in order.
    let mut by_node: std::collections::BTreeMap<String, Vec<(String, String)>> =
        std::collections::BTreeMap::new();
    for (device, user, node_id) in pending {
        by_node.entry(node_id).or_default().push((device, user));
    }
    let mut tasks = tokio::task::JoinSet::new();
    for (node_id, rows) in by_node {
        if app.nodes.get(&node_id).is_none() {
            continue;
        }
        let app = app.clone();
        tasks.spawn(async move {
            for (device, user) in rows {
                if let Err(error) = tell(&app, &device, &user, &node_id).await {
                    crate::log::warn_event(
                        "device_revocation_failed",
                        format!("device revocation on node {node_id} failed"),
                    )
                    .id("node", &node_id)
                    .code(error.code)
                    .emit();
                }
            }
        });
    }
    while tasks.join_next().await.is_some() {}
}

/// Tell one node; on its answer, clear the Gateway's copies of the leases it
/// released and say so to every device of the session.
async fn tell(app: &AppState, device: &str, user: &str, node_id: &str) -> ApiResult<()> {
    let held = held(&app.db.lock(), device, user, node_id)?;
    let leases: Vec<Value> = held
        .iter()
        .map(|lease| {
            json!({ "sessionId": lease.remote, "clientId": lease.client,
                "generation": lease.generation })
        })
        .collect();
    let identity = Identity {
        user: user.to_owned(),
        device_id: None,
        management_authorized: false,
    };
    let response = app
        .relay(
            node_id,
            &identity,
            HttpMethod::Post,
            NODE_ROUTE.to_owned(),
            Some(json!({ "deviceId": device, "leases": leases })),
        )
        .await?;
    if response.status != 200 {
        return Err(crate::error::ApiError::new(
            502,
            "node_error",
            format!("Node answered {}", response.status),
        ));
    }
    let mut released = Vec::new();
    {
        let conn = app.db.lock();
        for lease in &held {
            // Only the device's own lease: another client may have taken
            // control since.
            let cleared = conn.execute(
                "DELETE FROM leases WHERE session_id=?1 AND client_id=?2 AND generation=?3
                 AND device_id=?4",
                params![lease.session, lease.client, lease.generation, device],
            )?;
            if cleared > 0 {
                let epoch: Option<i64> = conn
                    .query_row(
                        "SELECT runner_epoch FROM sessions WHERE id=?",
                        [&lease.session],
                        |row| row.get(0),
                    )
                    .optional()?;
                released.push((lease.session.clone(), epoch.unwrap_or(0)));
            }
        }
        conn.execute(
            "DELETE FROM device_revocations WHERE device_id=?1 AND node_id=?2",
            params![device, node_id],
        )?;
        let waiting: bool = conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM device_revocations WHERE device_id=?1)",
            [device],
            |row| row.get(0),
        )?;
        if !waiting {
            app.devices.forget_revoked(device);
        }
    }
    // Clients that show the pending note read the devices again.
    app.hints.devices.notify(&user.to_owned());
    for (session, epoch) in released {
        app.events.publish(
            &session,
            epoch,
            "control_changed",
            json!({ "clientId": null, "holder": null }),
        );
    }
    Ok(())
}

/// The leases the device's clients hold on sessions of `node_id`.
fn held(conn: &Connection, device: &str, user: &str, node_id: &str) -> ApiResult<Vec<Held>> {
    let mut statement = conn.prepare(
        "SELECT l.session_id, s.pi_session_id, l.client_id, l.generation
         FROM leases l JOIN sessions s ON s.id=l.session_id
         WHERE l.device_id=?1 AND l.owner_user=?2 AND s.node_id=?3
           AND s.pi_session_id IS NOT NULL
         LIMIT 1000",
    )?;
    let rows = statement
        .query_map(params![device, user, node_id], |row| {
            Ok(Held {
                session: row.get(0)?,
                remote: row.get(1)?,
                client: row.get(2)?,
                generation: row.get(3)?,
            })
        })?
        .collect::<Result<Vec<_>, _>>()?;
    Ok(rows)
}

#[cfg(test)]
mod tests {
    use std::sync::{Arc, Mutex};

    use serde_json::{Value, json};

    use crate::db::Store as _;
    use crate::nodes::ConnectedNode;
    use crate::test_support::{app_with_models, call};
    use crate::util::now_ms;

    /// Wait, up to five seconds, until `done` holds.
    async fn until(mut done: impl FnMut() -> bool) {
        for _ in 0..500 {
            if done() {
                return;
            }
            tokio::time::sleep(std::time::Duration::from_millis(10)).await;
        }
        assert!(done(), "not reached in time");
    }

    /// The nodes still to be told that a device was revoked.
    fn pending(app: &crate::app::AppState) -> Vec<String> {
        app.db
            .lock()
            .prepare("SELECT node_id FROM device_revocations ORDER BY node_id")
            .unwrap()
            .query_map([], |row| row.get::<_, String>(0))
            .unwrap()
            .collect::<Result<Vec<_>, _>>()
            .unwrap()
    }

    fn node(id: &str) -> ConnectedNode {
        ConnectedNode {
            updater: None,
            host: None,
            id: id.into(),
            role: pirc_protocol::NodeRole::Node,
            modes: vec![pirc_protocol::ModeId::new("directory").unwrap()],
            workspaces: vec![pirc_protocol::RegisteredWorkspace {
                checkpoint_private: false,
                id: "repo".into(),
                display_name: "Repo".into(),
                mode: pirc_protocol::ModeId::new("directory").unwrap(),
                roles: None,
                repo: None,
                ledger_key: None,
            }],
            connected_at: now_ms(),
            last_seen_at: now_ms(),
            added: Default::default(),
        }
    }

    /// Revoking a paired device tells each node that hosts its owner's
    /// sessions to end the terminals the device opened and to release the
    /// control its client holds; the same user's other device keeps its
    /// control. A node that is offline is told when it registers again.
    #[tokio::test]
    async fn revoking_a_device_ends_its_terminals_and_control_on_every_node() {
        let (app, _dir) = app_with_models(json!({}));
        let session = |node: &str, remote: &str| {
            let conn = app.db.lock();
            conn.sync_remote_workspaces(
                node,
                &[(
                    "repo".into(),
                    "Repo".into(),
                    pirc_protocol::ModeId::new("directory").unwrap(),
                )],
            )
            .unwrap();
            conn.create_session(
                &format!("{node}:repo"),
                &format!("node://{node}/{remote}"),
                node,
                remote,
                "alice",
            )
            .unwrap()
            .id
        };
        let first = session("node", "r1");
        let second = session("node", "r2");
        session("away", "r3");
        let requests: Arc<Mutex<Vec<pirc_protocol::NodeHttpRequest>>> = Arc::default();
        let recorded = requests.clone();
        app.nodes.set_test_node(node("node"), move |request| {
            recorded.lock().unwrap().push(request.clone());
            let body = match request.url.as_str() {
                url if url.ends_with("/control/acquire") => json!({ "lease": {
                        "clientId": request.payload.as_ref().unwrap()["clientId"],
                        "generation": 1, "expiresAt": now_ms() + 60_000 } }),
                _ => json!({}),
            };
            Ok(pirc_protocol::NodeHttpResponse {
                status: 200,
                body: Some(body),
            })
        });
        let (a, a_token) = app.devices.create("alice", "Phone A").unwrap();
        let (_, b_token) = app.devices.create("alice", "Phone B").unwrap();
        for (session, token, client) in [
            (&first, &a_token, "phone-a"),
            (&second, &b_token, "phone-b"),
        ] {
            let (status, body) = call(
                &app,
                "POST",
                &format!("/api/sessions/{session}/control/acquire"),
                None,
                Some(token),
                Some(json!({ "clientId": client })),
            )
            .await;
            assert_eq!(status, 200, "{body}");
        }
        // The node is told which device opened a terminal; a client's own
        // claim is replaced, and a browser has none.
        let open = |session: String, token: Option<String>, client: &'static str| {
            let app = app.clone();
            async move {
                call(
                    &app,
                    "POST",
                    &format!("/api/sessions/{session}/terminals"),
                    token.is_none().then_some("alice"),
                    token.as_deref(),
                    Some(json!({ "clientId": client, "generation": 1,
                        "executionPath": "isolated_work", "requestId": "request-1",
                        "openedBy": "someone-else" })),
                )
                .await
            }
        };
        assert_eq!(
            open(first.clone(), Some(a_token.clone()), "phone-a")
                .await
                .0,
            200
        );
        assert_eq!(open(second.clone(), None, "web-1").await.0, 200);
        let opened: Vec<Value> = requests
            .lock()
            .unwrap()
            .iter()
            .filter(|request| request.url.ends_with("/terminals"))
            .map(|request| request.payload.clone().unwrap()["openedBy"].clone())
            .collect();
        assert_eq!(opened, [json!(a.id), Value::Null]);
        // Acknowledging an earlier request opens nothing and carries no device.
        let (status, body) = call(
            &app,
            "POST",
            &format!("/api/sessions/{first}/terminals"),
            None,
            Some(&a_token),
            Some(
                json!({ "action": "acknowledge", "clientId": "phone-a", "generation": 1,
                "workRequestId": "request-1", "openedBy": "someone-else" }),
            ),
        )
        .await;
        assert_eq!(status, 200, "{body}");
        let acknowledged = requests
            .lock()
            .unwrap()
            .last()
            .unwrap()
            .payload
            .clone()
            .unwrap();
        assert_eq!(acknowledged["action"], "acknowledge");
        assert!(acknowledged.get("openedBy").is_none(), "{acknowledged}");

        let seen: Arc<Mutex<Vec<(String, Value)>>> = Arc::default();
        let sink = seen.clone();
        let _listening = app.events.subscribe_all(Arc::new(move |event| {
            if event.kind == "control_changed" {
                sink.lock()
                    .unwrap()
                    .push((event.session_id.clone(), event.data.clone().unwrap()));
            }
        }));
        requests.lock().unwrap().clear();
        let (status, body) = call(
            &app,
            "DELETE",
            &format!("/api/devices/{}", a.id),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(status, 204, "{body}");
        // The nodes are told in the background.
        until(|| pending(&app) == ["away"] && seen.lock().unwrap().len() == 1).await;

        let told: Vec<_> = requests.lock().unwrap().clone();
        assert_eq!(told.len(), 1, "{told:?}");
        assert_eq!(told[0].url, super::NODE_ROUTE);
        assert_eq!(told[0].user, "alice");
        assert_eq!(
            told[0].payload,
            Some(json!({ "deviceId": a.id, "leases": [
                { "sessionId": "r1", "clientId": "phone-a", "generation": 1 }] }))
        );
        // The device's control is released; the other device keeps its own.
        let holders = |session: &str| {
            app.db
                .lock()
                .query_row(
                    "SELECT client_id FROM leases WHERE session_id=?",
                    [session],
                    |row| row.get::<_, String>(0),
                )
                .ok()
        };
        assert_eq!(holders(&first), None);
        assert_eq!(holders(&second).as_deref(), Some("phone-b"));
        assert_eq!(
            *seen.lock().unwrap(),
            [(first.clone(), json!({ "clientId": null, "holder": null }))]
        );
        // The node that is away is still to be told, and the owner can see it
        // (with the device's name, which its token no longer carries); nobody
        // else can.
        assert_eq!(pending(&app), ["away"]);
        let listed = |user: &'static str| {
            let app = app.clone();
            async move {
                let (status, body) =
                    call(&app, "GET", "/api/devices", Some(user), None, None).await;
                assert_eq!(status, 200, "{body}");
                body
            }
        };
        let body = listed("alice").await;
        assert_eq!(
            body["devices"].as_array().unwrap().len(),
            1,
            "only the other device is left: {body}"
        );
        let waiting = body["pendingRevocations"].as_array().unwrap().clone();
        assert_eq!(waiting.len(), 1, "{body}");
        assert_eq!(waiting[0]["deviceId"], json!(a.id));
        assert_eq!(waiting[0]["label"], "Phone A");
        assert_eq!(waiting[0]["nodeId"], "away");
        assert!(waiting[0]["since"].as_i64().unwrap() > 0);
        assert_eq!(
            listed("bob").await["pendingRevocations"],
            json!([]),
            "another user sees none"
        );
        // The owner's devices hint says when the list changed.
        let hinted = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let counter = hinted.clone();
        let _hint = app.hints.devices.add(
            "alice".to_owned(),
            Arc::new(move || {
                counter.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            }),
        );

        // A node that does not answer keeps its row; it registers again and
        // is told.
        app.nodes.set_test_node(node("away"), |_| {
            Ok(pirc_protocol::NodeHttpResponse {
                status: 404,
                body: Some(json!({ "error": { "code": "not_found" } })),
            })
        });
        super::drain(&app, Some("away"), None).await;
        assert_eq!(pending(&app), ["away"]);
        assert_eq!(
            hinted.load(std::sync::atomic::Ordering::SeqCst),
            0,
            "a refusal changes nothing"
        );
        assert_eq!(
            listed("alice").await["pendingRevocations"][0]["label"],
            "Phone A"
        );
        let away: Arc<Mutex<Vec<pirc_protocol::NodeHttpRequest>>> = Arc::default();
        let recorded = away.clone();
        app.nodes.set_test_node(node("away"), move |request| {
            recorded.lock().unwrap().push(request.clone());
            Ok(pirc_protocol::NodeHttpResponse {
                status: 200,
                body: Some(json!({})),
            })
        });
        super::drain(&app, Some("away"), None).await;
        assert!(pending(&app).is_empty());
        assert_eq!(hinted.load(std::sync::atomic::Ordering::SeqCst), 1);
        assert_eq!(listed("alice").await["pendingRevocations"], json!([]));
        assert_eq!(app.devices.revoked_name(&a.id), None, "the name is dropped");
        let away = away.lock().unwrap().clone();
        assert_eq!(away.len(), 1);
        assert_eq!(
            away[0].payload,
            Some(json!({ "deviceId": a.id, "leases": [] }))
        );
    }

    /// After a restart the Gateway no longer has the revoked device's name:
    /// the pending entry is listed without a `label`.
    #[tokio::test]
    async fn a_pending_revocation_without_a_known_name_has_no_label() {
        let (app, _dir) = app_with_models(json!({}));
        {
            let conn = app.db.lock();
            conn.sync_remote_workspaces(
                "node",
                &[(
                    "repo".into(),
                    "Repo".into(),
                    pirc_protocol::ModeId::new("directory").unwrap(),
                )],
            )
            .unwrap();
            conn.create_session("node:repo", "node://node/r1", "node", "r1", "alice")
                .unwrap();
            assert_eq!(super::record(&conn, "alice", "gone-device").unwrap(), 1);
        }
        let (status, body) = call(&app, "GET", "/api/devices", Some("alice"), None, None).await;
        assert_eq!(status, 200, "{body}");
        let entries = body["pendingRevocations"].as_array().unwrap();
        assert_eq!(entries.len(), 1, "{body}");
        let entry = entries[0].as_object().unwrap();
        assert_eq!(entry["deviceId"], "gone-device");
        assert_eq!(entry["nodeId"], "node");
        assert!(entry["since"].as_i64().unwrap() > 0);
        assert!(!entry.contains_key("label"), "{entry:?}");
    }

    /// A node that does not answer delays no other node: the one that does
    /// answer is told and its row goes while the silent one is still waited on.
    #[tokio::test(flavor = "multi_thread", worker_threads = 4)]
    async fn a_silent_node_does_not_delay_another_node() {
        let (app, _dir) = app_with_models(json!({}));
        for (name, remote) in [("a-silent", "r1"), ("b-quick", "r2")] {
            let conn = app.db.lock();
            conn.sync_remote_workspaces(
                name,
                &[(
                    "repo".into(),
                    "Repo".into(),
                    pirc_protocol::ModeId::new("directory").unwrap(),
                )],
            )
            .unwrap();
            conn.create_session(
                &format!("{name}:repo"),
                &format!("node://{name}/{remote}"),
                name,
                remote,
                "alice",
            )
            .unwrap();
        }
        let (release, held) = std::sync::mpsc::channel::<()>();
        let held = Mutex::new(held);
        let calls = std::sync::atomic::AtomicUsize::new(0);
        // The test hook is one function for every test node: the first node
        // asked stays silent until released, the other answers.
        let hook = Arc::new(move |_: pirc_protocol::NodeHttpRequest| {
            if calls.fetch_add(1, std::sync::atomic::Ordering::SeqCst) == 0 {
                let _ = held.lock().unwrap().recv();
            }
            Ok(pirc_protocol::NodeHttpResponse {
                status: 200,
                body: Some(json!({})),
            })
        });
        for name in ["a-silent", "b-quick"] {
            let hook = hook.clone();
            app.nodes
                .set_test_node(node(name), move |request| hook(request));
        }
        let (device, _) = app.devices.create("alice", "Phone").unwrap();
        let (status, body) = call(
            &app,
            "DELETE",
            &format!("/api/devices/{}", device.id),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(status, 204, "{body}");
        // Told in the background: the answering node's row goes at once, the
        // silent node's stays until it answers.
        until(|| pending(&app).len() == 1).await;
        tokio::time::sleep(std::time::Duration::from_millis(200)).await;
        assert_eq!(pending(&app).len(), 1);
        release.send(()).unwrap();
        until(|| pending(&app).is_empty()).await;
    }

    /// Revoking a device answers at once, even when a connected node never
    /// answers the revocation route; the node is told once, and when it
    /// answers the revocation is complete.
    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn revoking_a_device_does_not_wait_for_a_silent_node() {
        let (app, _dir) = app_with_models(json!({}));
        {
            let conn = app.db.lock();
            conn.sync_remote_workspaces(
                "node",
                &[(
                    "repo".into(),
                    "Repo".into(),
                    pirc_protocol::ModeId::new("directory").unwrap(),
                )],
            )
            .unwrap();
            conn.create_session("node:repo", "node://node/r1", "node", "r1", "alice")
                .unwrap();
        }
        let requests: Arc<Mutex<Vec<pirc_protocol::NodeHttpRequest>>> = Arc::default();
        let recorded = requests.clone();
        let (release, held) = std::sync::mpsc::channel::<()>();
        let held = Mutex::new(held);
        // The node receives the request and stays silent until released.
        app.nodes.set_test_node(node("node"), move |request| {
            recorded.lock().unwrap().push(request.clone());
            let _ = held.lock().unwrap().recv();
            Ok(pirc_protocol::NodeHttpResponse {
                status: 200,
                body: Some(json!({})),
            })
        });
        let (device, _) = app.devices.create("alice", "Phone").unwrap();
        let revoking = tokio::spawn({
            let app = app.clone();
            let path = format!("/api/devices/{}", device.id);
            async move { call(&app, "DELETE", &path, Some("alice"), None, None).await }
        });
        let answered = tokio::time::timeout(std::time::Duration::from_secs(5), revoking).await;
        let Ok(Ok((status, body))) = answered else {
            let _ = release.send(());
            panic!("revoking waited for the node");
        };
        assert_eq!(status, 204, "{body}");
        // The node is being told and has not answered: its row stays.
        until(|| requests.lock().unwrap().len() == 1).await;
        assert_eq!(pending(&app), ["node"]);
        // Once it answers the row goes, and nothing tells it again.
        release.send(()).unwrap();
        until(|| pending(&app).is_empty()).await;
        super::drain(&app, None, None).await;
        let told = requests.lock().unwrap().clone();
        assert_eq!(told.len(), 1, "{told:?}");
        assert_eq!(told[0].url, super::NODE_ROUTE);
        assert_eq!(
            told[0].payload,
            Some(json!({ "deviceId": device.id, "leases": [] }))
        );
    }
}
