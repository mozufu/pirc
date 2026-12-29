//! Update checks (plans/updates.md, M10 step 1): the Gateway reads release
//! information from a GitHub stand-in on loopback (`PIRC_UPDATES_GITHUB_BASE`),
//! keeps what passes its checks and serves it on `GET /api/updates`, with the
//! version its node reported. Checked by assertions, not recorded: the
//! versions and times differ with every release and run.

use std::time::{Duration, Instant};

use pirc_conformance::{
    CLIENT, Cluster, FakeGithub, GatewayOptions, HOST, NODE_ID, NODE_TOKEN, ORIGIN, USER,
    assert_node_frame, browser_headers, github_time,
};
use serde_json::{Value, json};

const HOUR: u64 = 3600;

/// The schema version of the Gateway under test, from its source: it offers
/// only a release that can upgrade its database.
fn gateway_schema() -> i64 {
    include_str!("../../pirc-gateway/src/db/schema.rs")
        .split_once("pub const SCHEMA_VERSION: i64 = ")
        .and_then(|(_, rest)| rest.split_once(';'))
        .and_then(|(version, _)| version.parse().ok())
        .expect("SCHEMA_VERSION of the Gateway")
}

fn release_file(version: &str) -> Value {
    json!({
        "format": 1,
        "version": version,
        "tag": format!("v{version}"),
        "commit": "0123456789abcdef0123456789abcdef01234567",
        "url": format!("https://github.com/mozufu/pirc/releases/tag/v{version}"),
        "apiVersion": 2,
        "nodeProtocol": pirc_protocol::NODE_PROTOCOL_VERSION,
        "schema": {
            "gateway": { "target": gateway_schema(), "from": [gateway_schema()] },
            "node": { "target": 2104, "from": [2104] },
        },
        "rewrites": [],
        "chromiumMinimum": "131.0.6778.0",
        "assets": [],
        "images": [],
    })
}

fn entry(version: &str, published_at: &str, status: &str, prerelease: bool) -> Value {
    json!({
        "version": version,
        "tag": format!("v{version}"),
        "publishedAt": published_at,
        "status": status,
        "prerelease": prerelease,
        "summary": { "en": format!("Version {version}"), "zh-TW": format!("版本 {version}") },
    })
}

fn index(updated_at: &str, releases: Vec<Value>) -> Value {
    json!({ "format": 1, "updatedAt": updated_at, "releases": releases, "advisories": [] })
}

async fn updates(cluster: &Cluster) -> Value {
    let response = cluster
        .api()
        .send("GET", "/api/updates", &browser_headers(), None)
        .await;
    assert_eq!(response.status, 200, "{}", response.body);
    response.body
}

/// The document once the check at startup has run.
async fn after_first_check(cluster: &Cluster) -> Value {
    let deadline = Instant::now() + Duration::from_secs(20);
    loop {
        let document = updates(cluster).await;
        if !document["check"]["result"].is_null() {
            return document;
        }
        assert!(Instant::now() < deadline, "no check ran: {document}");
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}

fn offered(document: &Value) -> Vec<(String, bool)> {
    document["offers"]
        .as_array()
        .unwrap()
        .iter()
        .map(|offer| {
            (
                offer["version"].as_str().unwrap().to_owned(),
                offer["ready"].as_bool().unwrap(),
            )
        })
        .collect()
}

fn refused(document: &Value) -> Vec<(String, String)> {
    document["refused"]
        .as_array()
        .unwrap()
        .iter()
        .map(|refused| {
            (
                refused["version"].as_str().unwrap().to_owned(),
                refused["reason"].as_str().unwrap().to_owned(),
            )
        })
        .collect()
}

fn owned(pairs: &[(&str, &str)]) -> Vec<(String, String)> {
    pairs
        .iter()
        .map(|(a, b)| ((*a).to_owned(), (*b).to_owned()))
        .collect()
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn update_checks_read_github_and_report_the_installation() {
    let github = FakeGithub::start().await.expect("GitHub stand-in");
    let old = github_time(72 * HOUR);
    let new = github_time(HOUR);
    github.index(&index(
        &github_time(HOUR),
        vec![
            entry("90.0.0", &old, "supported", false),
            entry("91.0.0", &new, "supported", false),
            entry("91.5.0-rc.1", &old, "supported", true),
            entry("92.0.0", &old, "supported", false),
            entry("93.0.0", &old, "supported", false),
            entry("94.0.0", &old, "supported", false),
            entry("95.0.0", &old, "supported", false),
            entry("0.1.0", &old, "supported", false),
        ],
    ));
    github.publish("90.0.0", &old, true, false, &release_file("90.0.0"));
    github.publish("91.0.0", &new, true, false, &release_file("91.0.0"));
    github.publish(
        "91.5.0-rc.1",
        &old,
        true,
        true,
        &release_file("91.5.0-rc.1"),
    );
    // A link outside the repository's release pages.
    let mut foreign = release_file("92.0.0");
    foreign["url"] = json!("https://example.com/releases/tag/v92.0.0");
    github.publish("92.0.0", &old, true, false, &foreign);
    // A release file for another version than the index entry.
    let mut disagreeing = release_file("93.0.0");
    disagreeing["version"] = json!("93.0.1");
    disagreeing["tag"] = json!("v93.0.1");
    disagreeing["url"] = json!("https://github.com/mozufu/pirc/releases/tag/v93.0.1");
    github.publish("93.0.0", &old, true, false, &disagreeing);
    // The index's publishedAt is earlier than GitHub's (backdated).
    github.publish(
        "94.0.0",
        &github_time(2 * HOUR),
        true,
        false,
        &release_file("94.0.0"),
    );
    // Its steps begin after this Gateway's schema.
    let mut stuck = release_file("95.0.0");
    let later = gateway_schema() + 2;
    stuck["schema"]["gateway"] = json!({ "target": later, "from": [later - 1, later] });
    github.publish("95.0.0", &old, true, false, &stuck);

    let Some(cluster) = Cluster::start_with(GatewayOptions {
        env: vec![("PIRC_UPDATES_GITHUB_BASE", github.url().to_owned())],
        ..GatewayOptions::default()
    })
    .await
    else {
        return;
    };
    let document = after_first_check(&cluster).await;
    assert_eq!(document["check"]["result"], "ok", "{document}");
    assert_eq!(document["check"]["freshness"], "current");
    assert_eq!(document["check"]["installAllowed"], true);
    assert_eq!(
        offered(&document),
        [("90.0.0".to_owned(), true), ("91.0.0".to_owned(), false)]
    );
    assert_eq!(
        refused(&document),
        owned(&[
            ("92.0.0", "missing_release_info"),
            ("93.0.0", "version_mismatch"),
            ("94.0.0", "published_at_mismatch"),
            ("95.0.0", "no_upgrade_path"),
        ])
    );
    let gateway_version = document["gateway"]["version"].as_str().unwrap().to_owned();
    assert_eq!(
        document["gateway"]["nodeProtocol"],
        pirc_protocol::NODE_PROTOCOL_VERSION
    );
    assert!(document["gateway"]["installKind"].is_string());

    // The node reported its version when it registered.
    let deadline = Instant::now() + Duration::from_secs(20);
    let node = loop {
        let document = updates(&cluster).await;
        let node = document["nodes"]
            .as_array()
            .unwrap()
            .iter()
            .find(|node| node["id"] == NODE_ID)
            .cloned();
        if let Some(node) = node {
            break node;
        }
        assert!(Instant::now() < deadline, "the node never registered");
        tokio::time::sleep(Duration::from_millis(100)).await;
    };
    assert_eq!(node["version"], gateway_version.as_str(), "{node}");
    assert!(
        node["platform"].as_str().is_some_and(|p| p.contains('-')),
        "{node}"
    );
    assert!(node["schema"].as_i64().is_some_and(|s| s > 0), "{node}");

    // Requests are plain GETs that say nothing about the installation.
    for request in github.requests() {
        assert_eq!(request.method, "GET", "{}", request.path);
        assert_eq!(request.query, None, "{}", request.path);
        let mut names: Vec<&str> = request.headers.keys().map(|name| name.as_str()).collect();
        names.sort_unstable();
        assert_eq!(
            names,
            ["accept", "host", "user-agent", "x-github-api-version"],
            "{}",
            request.path
        );
        assert_eq!(request.headers["user-agent"], "pirc-update-check");
    }
    assert!(
        github
            .requests()
            .iter()
            .all(|request| !request.path.contains("v0.1.0")),
        "only newer versions are looked up"
    );

    // Reading needs authentication, but no current client version.
    let api = cluster.api();
    let anonymous = vec![
        ("host", HOST.to_owned()),
        ("origin", ORIGIN.to_owned()),
        ("x-pirc-client", CLIENT.to_owned()),
    ];
    let response = api.send("GET", "/api/updates", &anonymous, None).await;
    assert_eq!(response.status, 401, "{}", response.body);
    let old_client = vec![
        ("host", HOST.to_owned()),
        ("origin", ORIGIN.to_owned()),
        ("x-pirc-user", USER.to_owned()),
        ("x-pirc-client", "conformance/1".to_owned()),
    ];
    let response = api.send("GET", "/api/updates", &old_client, None).await;
    assert_eq!(response.status, 200, "{}", response.body);
    let response = api.send("GET", "/api/me", &old_client, None).await;
    assert_eq!(response.status, 426, "{}", response.body);

    // Pre-releases are offered once the setting is on.
    let response = api
        .send(
            "PATCH",
            "/api/updates/settings",
            &browser_headers(),
            Some(json!({ "revision": 1, "alsoOfferPrereleases": true })),
        )
        .await;
    assert_eq!(response.status, 200, "{}", response.body);
    assert_eq!(
        offered(&updates(&cluster).await),
        [
            ("90.0.0".to_owned(), true),
            ("91.0.0".to_owned(), false),
            ("91.5.0-rc.1".to_owned(), true),
        ]
    );

    // A version withdrawn in a newer index is no longer offered after Check now.
    github.index(&index(
        &github_time(0),
        vec![
            entry("90.0.0", &old, "withdrawn", false),
            entry("91.0.0", &new, "supported", false),
        ],
    ));
    let response = api
        .send("POST", "/api/updates/check", &browser_headers(), None)
        .await;
    assert_eq!(response.status, 200, "{}", response.body);
    assert_eq!(offered(&response.body), [("91.0.0".to_owned(), false)]);
    let response = api
        .send("POST", "/api/updates/check", &browser_headers(), None)
        .await;
    assert_eq!(response.status, 429, "{}", response.body);
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn an_older_index_is_ignored() {
    let github = FakeGithub::start().await.expect("GitHub stand-in");
    let old = github_time(72 * HOUR);
    github.index(&index(
        &github_time(HOUR),
        vec![entry("90.0.0", &old, "supported", false)],
    ));
    github.publish("90.0.0", &old, true, false, &release_file("90.0.0"));
    let Some(cluster) = Cluster::start_with(GatewayOptions {
        env: vec![("PIRC_UPDATES_GITHUB_BASE", github.url().to_owned())],
        without_node: true,
        ..GatewayOptions::default()
    })
    .await
    else {
        return;
    };
    let first = after_first_check(&cluster).await;
    assert_eq!(first["check"]["result"], "ok", "{first}");
    github.index(&index(&github_time(2 * HOUR), vec![]));
    let response = cluster
        .api()
        .send("POST", "/api/updates/check", &browser_headers(), None)
        .await;
    assert_eq!(response.status, 200, "{}", response.body);
    assert_eq!(response.body["check"]["result"], "older_index");
    assert_eq!(
        response.body["check"]["lastGoodAt"],
        first["check"]["lastGoodAt"]
    );
    assert_eq!(offered(&response.body), [("90.0.0".to_owned(), true)]);
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn an_unreachable_source_is_could_not_check_and_an_old_node_is_unknown() {
    // The cluster's default stand-in is a closed port.
    let Some(cluster) = Cluster::start_with(GatewayOptions {
        without_node: true,
        ..GatewayOptions::default()
    })
    .await
    else {
        return;
    };
    let document = after_first_check(&cluster).await;
    assert_eq!(document["check"]["result"], "unreachable", "{document}");
    assert_eq!(document["check"]["lastGoodAt"], Value::Null);
    assert_eq!(document["check"]["freshness"], "no_data");
    assert_eq!(document["check"]["installAllowed"], false);
    assert_eq!(document["index"], Value::Null);
    assert!(offered(&document).is_empty());

    // A node built before nodes reported themselves is listed as unknown.
    let mut node = cluster
        .api()
        .connect(
            "/node/connect",
            &[
                ("x-pirc-node-id", NODE_ID.to_owned()),
                ("authorization", format!("Bearer {NODE_TOKEN}")),
            ],
        )
        .await
        .open();
    let register = json!({
        "type": "register",
        "role": "node",
        "protocol": pirc_protocol::NODE_PROTOCOL_VERSION,
        "modes": ["directory"],
        "workspaces": [],
    });
    assert_node_frame(&register);
    node.send_json(&register).await;
    assert_eq!(
        node.next_json().await.expect("registered")["type"],
        "registered"
    );
    let nodes = updates(&cluster).await["nodes"].clone();
    let listed = nodes
        .as_array()
        .unwrap()
        .iter()
        .find(|listed| listed["id"] == NODE_ID)
        .unwrap_or_else(|| panic!("{nodes}"))
        .clone();
    for field in ["version", "platform", "schema", "installKind"] {
        assert_eq!(listed[field], Value::Null, "{listed}");
    }
}
