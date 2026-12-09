//! Device tokens for the native client: pairing, what a token may reach,
//! and revocation closing the device's open sockets
//! (`apps/gateway/src/daemon/devices.ts`); a revocation a node has not
//! applied yet shows in the device list until the node answers.

use std::time::Duration;

use pirc_conformance::{Api, Cluster, FirstSend, HOST, Transcript, WORKSPACE_ID, browser_headers};
use serde_json::json;

/// Wait until no node has a revocation left to answer: the nodes are told in
/// the background, so the list right after a revocation may still name one.
async fn until_nothing_pending(api: &Api, headers: &[(&str, String)]) {
    for _ in 0..200 {
        let listed = api.send("GET", "/api/devices", headers, None).await;
        if listed.body["pendingRevocations"]
            .as_array()
            .is_some_and(Vec::is_empty)
        {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("a node never answered the revocation");
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn device_token_lifecycle() {
    let Some(cluster) = Cluster::start().await else {
        return;
    };
    let api = cluster.api();
    let browser = browser_headers();
    let mut t = Transcript::new(cluster.volatile());

    let session = FirstSend::new(&api, &browser)
        .workspace(WORKSPACE_ID)
        .start_idle()
        .await
        .id;

    let paired = api
        .send(
            "POST",
            "/api/devices",
            &browser,
            Some(json!({ "name": "Phone" })),
        )
        .await;
    t.response("pair a device", "POST /api/devices", &paired);
    // Timestamps are placeholders in the transcript; the lifetime is not.
    let device = &paired.body["device"];
    t.note(
        "expiresAt - createdAt (ms): 7 days without use",
        json!(device["expiresAt"].as_u64().unwrap() - device["createdAt"].as_u64().unwrap()),
    );
    let token = paired.body["token"].as_str().unwrap().to_owned();
    let device_id = paired.body["device"]["id"].as_str().unwrap().to_owned();

    let invalid = api
        .send(
            "POST",
            "/api/devices",
            &browser,
            Some(json!({ "name": "Phone", "extra": true })),
        )
        .await;
    t.response("pair with an unknown field", "POST /api/devices", &invalid);

    let listed = api.send("GET", "/api/devices", &browser, None).await;
    t.response("list devices", "GET /api/devices", &listed);

    // No Origin: a bearer token is never sent ambiently.
    let device = vec![
        ("host", HOST.to_owned()),
        ("x-pirc-client", pirc_conformance::CLIENT.to_owned()),
        ("authorization", format!("Bearer {token}")),
    ];
    for (method, path) in [
        ("GET", "/api/sessions"),
        ("GET", "/api/devices"),
        ("GET", "/api/providers"),
        ("GET", "/api/provider-auth/sessions"),
    ] {
        let response = api.send(method, path, &device, None).await;
        t.response(
            &format!("device token: {method} {path}"),
            &format!("{method} {path}"),
            &response,
        );
    }
    let response = api
        .send(
            "DELETE",
            &format!("/api/devices/{device_id}"),
            &device,
            None,
        )
        .await;
    t.response(
        "device token revoking itself",
        "DELETE /api/devices/<device>",
        &response,
    );

    let mut socket = api
        .connect(&format!("/api/events?sessionId={session}"), &device)
        .await
        .open();
    // The upgrade completes before event-socket authentication and tracking.
    // A pong proves the receive loop has started before we revoke the token.
    socket.ping().await;
    let revoked = api
        .send(
            "DELETE",
            &format!("/api/devices/{device_id}"),
            &browser,
            None,
        )
        .await;
    t.response(
        "revoke the device",
        &format!("DELETE /api/devices/{device_id}"),
        &revoked,
    );
    let (code, reason) = socket.closed().await;
    t.note(
        "the device's event socket closes",
        json!({ "closed": code, "reason": reason }),
    );

    let after = api.send("GET", "/api/sessions", &device, None).await;
    t.response("revoked token", "GET /api/sessions", &after);
    until_nothing_pending(&api, &browser).await;
    let listed = api.send("GET", "/api/devices", &browser, None).await;
    t.response("list devices after revoking", "GET /api/devices", &listed);
    let again = api
        .send(
            "DELETE",
            &format!("/api/devices/{device_id}"),
            &browser,
            None,
        )
        .await;
    t.response(
        "revoke again",
        &format!("DELETE /api/devices/{device_id}"),
        &again,
    );

    insta::assert_json_snapshot!("device_token_lifecycle", t.into_value());
}

/// A node that is away has not ended the revoked device's terminals: the
/// device list names it (with the device's name and when it was revoked) and
/// sends the devices hint; once the node is back and has answered, the entry
/// goes and the hint is sent again.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_revocation_stays_pending_until_the_node_answers() {
    let Some(mut cluster) = Cluster::start().await else {
        return;
    };
    let api = cluster.api();
    let browser = browser_headers();
    let mut t = Transcript::new(cluster.volatile());

    FirstSend::new(&api, &browser)
        .workspace(WORKSPACE_ID)
        .start_idle()
        .await;
    let paired = api
        .send(
            "POST",
            "/api/devices",
            &browser,
            Some(json!({ "name": "Phone" })),
        )
        .await;
    assert_eq!(paired.status, 201, "{}", paired.body);
    let device_id = paired.body["device"]["id"].as_str().unwrap().to_owned();

    let mut hints = api.connect("/api/hints?devices=1", &browser).await.open();
    // A pong proves the Gateway is listening before the first revocation.
    hints.ping().await;

    cluster.stop_node(false).await;
    let revoked = api
        .send(
            "DELETE",
            &format!("/api/devices/{device_id}"),
            &browser,
            None,
        )
        .await;
    t.response(
        "revoke the device while its node is away",
        &format!("DELETE /api/devices/{device_id}"),
        &revoked,
    );
    let frames = hints
        .until(|frame| frame["type"] == "devices_changed")
        .await;
    t.note("the hint after revoking", json!(frames));
    // Nothing tells the node: the row stays however long it is away.
    tokio::time::sleep(Duration::from_millis(500)).await;
    let listed = api.send("GET", "/api/devices", &browser, None).await;
    t.response(
        "list devices: the node has not answered",
        "GET /api/devices",
        &listed,
    );

    // The node registers again, is told, and answers.
    cluster.resume_node().await;
    let frames = hints
        .until(|frame| frame["type"] == "devices_changed")
        .await;
    t.note("the hint after the node answered", json!(frames));
    let listed = api.send("GET", "/api/devices", &browser, None).await;
    t.response(
        "list devices: the node answered",
        "GET /api/devices",
        &listed,
    );

    insta::assert_json_snapshot!("revocation_pending_until_the_node_answers", t.into_value());
}
