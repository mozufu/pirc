use pirc_protocol::HttpMethod;
use serde_json::{Value, json};

use super::*;
use crate::router::{Body, Request};
use crate::store::{Db, ModeId, Store};

fn session(conn: &Connection, workspace: &str, n: u32) -> String {
    if conn.find_workspace(workspace).unwrap().is_none() {
        conn.add_workspace(
            workspace,
            "node",
            "W",
            &format!("/state/{workspace}"),
            ModeId::new("pot").unwrap(),
        )
        .unwrap();
    }
    conn.create_session(workspace, &format!("/private/{workspace}/{n}"), "u")
        .unwrap()
        .id
}

fn pot(browser: Option<PotBrowser>) -> (Option<String>, bool) {
    browser.map_or((None, false), |b| (b.pot_id, b.keep_logins))
}

#[test]
fn a_session_belongs_to_the_pot_that_opened_it() {
    let db = Db::memory();
    let conn = db.lock();
    let pots = POTS_WORKSPACE_ID;
    let (user, work, own) = (
        session(&conn, "repo", 1),
        session(&conn, "repo", 2),
        session(&conn, pots, 3),
    );
    // A session the user opened has none; the pots workspace's belong to a
    // pot whatever the node was told.
    assert_eq!(browser_pot(&conn, &user, "repo"), None);
    assert_eq!(pot(browser_pot(&conn, &own, pots)), (None, false));
    // A pot's work the node knows only as one is a pot's, too.
    crate::pot_gate::record_instruction(&conn, &work, None).unwrap();
    assert_eq!(pot(browser_pot(&conn, &work, "repo")), (None, false));

    record_session(&conn, &work, "pot-1").unwrap();
    record_session(&conn, &own, "pot-1").unwrap();
    assert_eq!(
        pot(browser_pot(&conn, &work, "repo")),
        (Some("pot-1".into()), false)
    );
    // The pot's setting is read when the browser starts.
    keep(&conn, "alice", "pot-1").unwrap();
    for (id, workspace) in [(&work, "repo"), (&own, pots)] {
        assert_eq!(
            pot(browser_pot(&conn, id, workspace)),
            (Some("pot-1".into()), true)
        );
    }
    assert_eq!(browser_pot(&conn, &user, "repo"), None);
    // Another pot's instruction (a handover) moves the work.
    let details = json!({ "trust": "clean", "trustPreset": "standard", "potId": "pot-2" });
    crate::pot_gate::record_instruction(&conn, &work, details.as_object()).unwrap();
    assert_eq!(
        pot(browser_pot(&conn, &work, "repo")),
        (Some("pot-2".into()), false)
    );
    // A continuation of the pot's session belongs to the same pot, also a
    // pot's own session that is not a work.
    let next = session(&conn, pots, 4);
    assert!(!crate::pot_gate::inherit(&conn, &own, &next).unwrap());
    assert_eq!(
        pot(browser_pot(&conn, &next, pots)),
        (Some("pot-1".into()), true)
    );
    // Gone with its session.
    conn.execute("DELETE FROM sessions WHERE id=?1", [&own])
        .unwrap();
    assert_eq!(pot(browser_pot(&conn, &own, pots)), (None, false));
    let stored: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM pot_sessions WHERE session_id=?1",
            [&own],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(stored, 0);
}

fn call(user: &str, params: Vec<(String, String)>, body: Value) -> Request {
    Request {
        method: HttpMethod::Post,
        path: String::new(),
        query: Vec::new(),
        params,
        user: user.into(),
        body: Body::Json(body),
    }
}

#[tokio::test]
async fn the_gateway_marks_a_session_when_it_creates_it() {
    let (_dir, node) = crate::app::tests::workspace_test_node().await;
    let root = std::path::Path::new(node.env.get("HOME").unwrap()).join("repository");
    std::fs::create_dir(&root).unwrap();
    node.db
        .lock()
        .add_workspace(
            "repo",
            "test-node",
            "Repository",
            &root.to_string_lossy(),
            ModeId::new("directory").unwrap(),
        )
        .unwrap();
    let create = |body: Value| {
        crate::session_creation::internal(node.clone(), call("test-user", Vec::new(), body))
    };
    for bad in [
        json!({ "workspaceId": "repo", "potId": "" }),
        json!({ "workspaceId": "repo", "potId": "x".repeat(201) }),
        json!({ "workspaceId": "repo", "potId": 3 }),
        json!({ "workspaceId": "repo", "other": 1 }),
    ] {
        assert_eq!(create(bad.clone()).await.unwrap_err().status, 400, "{bad}");
    }
    let plain = create(json!({ "workspaceId": "repo" })).await.unwrap();
    let marked = create(json!({ "workspaceId": "repo", "potId": "pot-1" }))
        .await
        .unwrap();
    let id = |response: &Response| {
        response.body.as_ref().unwrap()["session"]["id"]
            .as_str()
            .unwrap()
            .to_owned()
    };
    {
        let db = node.db.lock();
        assert_eq!(browser_pot(&db, &id(&plain), "repo"), None);
        assert_eq!(
            pot(browser_pot(&db, &id(&marked), "repo")),
            (Some("pot-1".into()), false)
        );
    }

    // The same mark, told later by the route.
    let old = id(&plain);
    let route = |user: &str, body: Value| {
        record_route(
            node.clone(),
            call(user, vec![("id".into(), old.clone())], body),
        )
    };
    for bad in [
        json!({}),
        json!({ "potId": "" }),
        json!({ "potId": "pot-2", "more": 1 }),
    ] {
        assert_eq!(route("test-user", bad).await.unwrap_err().status, 400);
    }
    assert_eq!(
        route("someone-else", json!({ "potId": "pot-2" }))
            .await
            .unwrap_err()
            .status,
        403
    );
    assert_eq!(browser_pot(&node.db.lock(), &old, "repo"), None);
    route("test-user", json!({ "potId": "pot-2" }))
        .await
        .unwrap();
    assert_eq!(
        pot(browser_pot(&node.db.lock(), &old, "repo")),
        (Some("pot-2".into()), false)
    );
}

#[tokio::test]
async fn the_gateway_tells_which_pots_keep_their_browser_logins() {
    let (_dir, node) = crate::app::tests::workspace_test_node().await;
    let kept = node
        .config
        .browser
        .profiles_dir
        .join(crate::browser::manager::POT_KEPT_PROFILES_DIR);
    for pot in ["pot-1", "pot-2", "pot-3"] {
        std::fs::create_dir_all(kept.join(pot)).unwrap();
        std::fs::write(kept.join(pot).join("Cookies"), b"login").unwrap();
    }
    let keeps = |pot: &str| {
        let db = node.db.lock();
        db.query_row(
            "SELECT COUNT(*) FROM kept_browser_pots WHERE pot_id=?1",
            [pot],
            |row| row.get::<_, i64>(0),
        )
        .unwrap()
            == 1
    };
    let put = |user: &str, pot: &str, body: Value| {
        keep_route(
            node.clone(),
            call(user, vec![("id".into(), pot.into())], body),
        )
    };
    for bad in [
        json!({}),
        json!({ "keep": "yes" }),
        json!({ "keep": true, "x": 1 }),
    ] {
        assert_eq!(
            put("test-user", "pot-1", bad).await.unwrap_err().status,
            400
        );
    }
    assert_eq!(
        put("stranger", "pot-1", json!({ "keep": true }))
            .await
            .unwrap_err()
            .status,
        403
    );
    assert!(!keeps("pot-1"));
    put("test-user", "pot-1", json!({ "keep": true }))
        .await
        .unwrap();
    // Told twice is told once.
    put("test-user", "pot-1", json!({ "keep": true }))
        .await
        .unwrap();
    assert!(keeps("pot-1"));
    assert!(kept.join("pot-1/Cookies").exists());
    // Turned off, or deleted: the kept profile goes.
    put("test-user", "pot-1", json!({ "keep": false }))
        .await
        .unwrap();
    assert!(!keeps("pot-1"));
    assert!(!kept.join("pot-1").exists());
    assert!(kept.join("pot-2/Cookies").exists());

    // The whole list at once: what it leaves out no longer keeps.
    let sync = |body: Value| sync_route(node.clone(), call("test-user", Vec::new(), body));
    for bad in [
        json!({}),
        json!({ "potIds": "pot-2" }),
        json!({ "potIds": [""] }),
        json!({ "potIds": ["pot-2"], "x": 1 }),
    ] {
        assert_eq!(sync(bad).await.unwrap_err().status, 400);
    }
    sync(json!({ "potIds": ["pot-2", "pot-3"] })).await.unwrap();
    assert!(keeps("pot-2") && keeps("pot-3"));
    let answer = sync(json!({ "potIds": ["pot-3"] })).await.unwrap();
    assert_eq!(answer.body.unwrap(), json!({ "kept": 1, "removed": 1 }));
    assert!(!keeps("pot-2") && keeps("pot-3"));
    assert!(!kept.join("pot-2").exists());
    assert!(kept.join("pot-3/Cookies").exists());
    // An empty list: no pot keeps anything.
    sync(json!({ "potIds": [] })).await.unwrap();
    assert!(!keeps("pot-3"));
    assert!(!kept.join("pot-3").exists());
}
