use std::collections::HashMap;

use axum::http::HeaderMap;
use axum::response::IntoResponse;
use sha2::{Digest, Sha256};

use super::*;
use crate::test_support::{app_with_env, app_with_models, call};

const INDEX_PATH: &str = "/raw/mozufu/pirc/main/release/index.json";
const HOUR: i64 = 3600;

/// A local stand-in for GitHub: fixed answers by path, every request kept.
#[derive(Default)]
struct Fake {
    answers: HashMap<String, (u16, Vec<u8>, Option<String>)>,
    requests: Vec<(String, Option<String>, HeaderMap)>,
}

type Shared = Arc<Mutex<Fake>>;

struct Github {
    base: String,
    fake: Shared,
}

impl Github {
    async fn start() -> Self {
        let fake: Shared = Arc::default();
        let state = fake.clone();
        let router = Router::new().fallback(move |request: axum::extract::Request| {
            let state = state.clone();
            async move {
                let path = request.uri().path().to_owned();
                let query = request.uri().query().map(str::to_owned);
                let mut fake = state.lock().unwrap();
                fake.requests
                    .push((path.clone(), query, request.headers().clone()));
                match fake.answers.get(&path) {
                    Some((status, body, location)) => {
                        let mut response = (
                            axum::http::StatusCode::from_u16(*status).unwrap(),
                            body.clone(),
                        )
                            .into_response();
                        if let Some(location) = location {
                            response
                                .headers_mut()
                                .insert("location", location.parse().unwrap());
                        }
                        response
                    }
                    None => axum::http::StatusCode::NOT_FOUND.into_response(),
                }
            }
        });
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let base = format!("http://{}", listener.local_addr().unwrap());
        tokio::spawn(async move { axum::serve(listener, router).await });
        Self { base, fake }
    }

    fn answer(&self, path: &str, status: u16, body: impl Into<Vec<u8>>) {
        self.fake
            .lock()
            .unwrap()
            .answers
            .insert(path.to_owned(), (status, body.into(), None));
    }

    fn redirect(&self, path: &str, location: &str) {
        self.fake.lock().unwrap().answers.insert(
            path.to_owned(),
            (302, Vec::new(), Some(location.to_owned())),
        );
    }

    fn index(&self, index: &Value) {
        self.answer(INDEX_PATH, 200, index.to_string());
    }

    /// Publishes `version` as GitHub would: the API answer, and the release
    /// file behind a redirect to an asset host.
    fn publish(&self, version: &str, published_at: &str, immutable: bool, prerelease: bool) {
        self.publish_file(
            version,
            published_at,
            immutable,
            prerelease,
            &release_file(version),
        );
    }

    fn publish_file(
        &self,
        version: &str,
        published_at: &str,
        immutable: bool,
        prerelease: bool,
        file: &Value,
    ) {
        let bytes = serde_json::to_vec_pretty(file).unwrap();
        let digest = format!("sha256:{}", fetch_hex(&Sha256::digest(&bytes)));
        self.answer(
            &format!("/api/repos/mozufu/pirc/releases/tags/v{version}"),
            200,
            json!({
                "tag_name": format!("v{version}"),
                "draft": false,
                "prerelease": prerelease,
                "immutable": immutable,
                "published_at": published_at,
                "name": "a title that is never trusted",
                "assets": [{ "name": "pirc-release.json", "digest": digest }],
            })
            .to_string(),
        );
        self.redirect(
            &format!("/mozufu/pirc/releases/download/v{version}/pirc-release.json"),
            &format!("{}/assets/v{version}", self.base),
        );
        self.answer(&format!("/assets/v{version}"), 200, bytes);
    }

    fn requests(&self) -> Vec<(String, Option<String>, HeaderMap)> {
        self.fake.lock().unwrap().requests.clone()
    }
}

fn fetch_hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn at(seconds_ago: i64) -> String {
    Timestamp::from_unix(now_ms() / 1000 - seconds_ago).to_rfc3339()
}

fn release_file(version: &str) -> Value {
    json!({
        "format": 1,
        "version": version,
        "tag": format!("v{version}"),
        "commit": "0123456789abcdef0123456789abcdef01234567",
        "url": format!("https://github.com/mozufu/pirc/releases/tag/v{version}"),
        "apiVersion": 2,
        "nodeProtocol": 23,
        "schema": {
            "gateway": { "target": crate::db::SCHEMA_VERSION, "from": [crate::db::SCHEMA_VERSION] },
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
        "summary": { "en": format!("Version {version}") },
    })
}

fn advisory(id: &str) -> Value {
    json!({
        "id": id,
        "kind": "bug",
        "severity": "low",
        "components": ["gateway"],
        "affected": [{ "before": "90.0.0" }],
        "fixedIn": "90.0.0",
        "publishedAt": "2026-12-01T00:00:00Z",
        "title": { "en": "A problem" },
        "summary": { "en": "Update to 90.0.0." },
        "action": "update",
        "state": "active",
    })
}

fn index(updated_at: &str, releases: Vec<Value>, advisories: Vec<Value>) -> Value {
    json!({
        "format": 1,
        "updatedAt": updated_at,
        "releases": releases,
        "advisories": advisories,
    })
}

async fn app_reading(github: &Github) -> (AppState, tempfile::TempDir) {
    app_reading_with(github, &[]).await
}

async fn app_reading_with(github: &Github, env: &[(&str, &str)]) -> (AppState, tempfile::TempDir) {
    let (app, dir) = app_with_env(json!({}), env);
    app.slots
        .set(Arc::new(Updater::with_base(github.base.clone())));
    (app, dir)
}

fn now_document(app: &App) -> Value {
    document(app, now_ms()).unwrap()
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

#[tokio::test]
async fn a_good_check_keeps_the_index_and_offers_newer_versions_after_their_wait() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    let new = at(HOUR);
    github.index(&index(
        &at(0),
        vec![
            entry("90.0.0", &old, "supported", false),
            entry("91.0.0", &new, "supported", false),
            entry("0.1.0", &old, "supported", false),
        ],
        vec![advisory("PIRC-2026-0001")],
    ));
    github.publish("90.0.0", &old, true, false);
    github.publish("91.0.0", &new, true, false);
    let (app, _dir) = app_reading(&github).await;

    let before = now_document(&app);
    assert_eq!(before["check"]["freshness"], "no_data");
    assert_eq!(before["check"]["result"], Value::Null);
    assert_eq!(before["index"], Value::Null);

    check(&app).await.unwrap();
    let document = now_document(&app);
    assert_eq!(document["check"]["result"], "ok");
    assert_eq!(document["check"]["freshness"], "current");
    assert_eq!(document["check"]["installAllowed"], true);
    assert_eq!(
        offered(&document),
        [("90.0.0".to_owned(), true), ("91.0.0".to_owned(), false)]
    );
    assert!(refused(&document).is_empty());
    assert_eq!(document["releases"].as_array().unwrap().len(), 2);
    assert_eq!(document["index"]["advisories"][0]["id"], "PIRC-2026-0001");
    assert_eq!(
        document["gateway"]["version"],
        pirc_protocol::host::PRODUCT_VERSION
    );
    assert_eq!(document["gateway"]["schema"], crate::db::SCHEMA_VERSION);
    assert_eq!(
        document["gateway"]["nodeProtocol"],
        pirc_protocol::NODE_PROTOCOL_VERSION
    );
    assert_eq!(document["settings"]["checkForUpdates"], true);
    assert_eq!(document["settings"]["alsoOfferPrereleases"], false);
}

#[tokio::test]
async fn requests_are_plain_gets_that_say_nothing_about_the_installation() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "supported", false)],
        vec![],
    ));
    github.publish("90.0.0", &old, true, false);
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    let requests = github.requests();
    let paths: Vec<&str> = requests.iter().map(|(path, ..)| path.as_str()).collect();
    assert_eq!(
        paths,
        [
            INDEX_PATH,
            "/api/repos/mozufu/pirc/releases/tags/v90.0.0",
            "/mozufu/pirc/releases/download/v90.0.0/pirc-release.json",
            "/assets/v90.0.0",
        ]
    );
    for (path, query, headers) in &requests {
        assert_eq!(query, &None, "{path}");
        let mut names: Vec<&str> = headers.keys().map(|name| name.as_str()).collect();
        names.sort_unstable();
        assert_eq!(
            names,
            ["accept", "host", "user-agent", "x-github-api-version"],
            "{path}"
        );
        assert_eq!(headers["user-agent"], "pirc-update-check");
    }
}

#[tokio::test]
async fn inconsistent_releases_are_refused_with_the_reason() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    let mut foreign = release_file("92.0.0");
    foreign["url"] = json!("https://example.com/releases/tag/v92.0.0");
    let mut disagreeing = release_file("93.0.0");
    disagreeing["version"] = json!("93.0.1");
    disagreeing["tag"] = json!("v93.0.1");
    disagreeing["url"] = json!("https://github.com/mozufu/pirc/releases/tag/v93.0.1");
    github.index(&index(
        &at(0),
        vec![
            entry("90.0.0", &old, "supported", false),
            entry("91.0.0", &old, "supported", false),
            entry("92.0.0", &old, "supported", false),
            entry("93.0.0", &old, "supported", false),
            entry("94.0.0", &old, "supported", false),
            entry("95.0.0", &old, "supported", false),
        ],
        vec![],
    ));
    // Not immutable.
    github.publish("90.0.0", &old, false, false);
    // The index's publishedAt is not GitHub's (backdated).
    github.publish("91.0.0", &at(2 * HOUR), true, false);
    github.publish_file("92.0.0", &old, true, false, &foreign);
    github.publish_file("93.0.0", &old, true, false, &disagreeing);
    // GitHub calls it a pre-release; the index does not.
    github.publish("94.0.0", &old, true, true);
    // 95.0.0 has no release at all.
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    let document = now_document(&app);
    assert!(offered(&document).is_empty());
    assert_eq!(
        refused(&document),
        [
            ("90.0.0".to_owned(), "not_immutable".to_owned()),
            ("91.0.0".to_owned(), "published_at_mismatch".to_owned()),
            ("92.0.0".to_owned(), "missing_release_info".to_owned()),
            ("93.0.0".to_owned(), "version_mismatch".to_owned()),
            ("94.0.0".to_owned(), "prerelease_mismatch".to_owned()),
            ("95.0.0".to_owned(), "missing_release_info".to_owned()),
        ]
    );
}

#[tokio::test]
async fn a_release_file_that_does_not_match_its_api_digest_is_not_used() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "supported", false)],
        vec![],
    ));
    github.publish("90.0.0", &old, true, false);
    // The asset host now serves other bytes than GitHub's digest names.
    let mut replaced = release_file("90.0.0");
    replaced["commit"] = json!("ffffffffffffffffffffffffffffffffffffffff");
    github.answer("/assets/v90.0.0", 200, replaced.to_string());
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    let document = now_document(&app);
    assert_eq!(
        refused(&document),
        [("90.0.0".to_owned(), "missing_release_info".to_owned())]
    );
}

#[tokio::test]
async fn an_older_index_is_ignored_and_a_dropped_advisory_stays_until_retracted() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    github.index(&index(
        &at(HOUR),
        vec![entry("90.0.0", &old, "supported", false)],
        vec![advisory("PIRC-2026-0001")],
    ));
    github.publish("90.0.0", &old, true, false);
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();

    // Older: ignored, nothing kept changes.
    github.index(&index(&at(2 * HOUR), vec![], vec![]));
    check(&app).await.unwrap();
    let document = now_document(&app);
    assert_eq!(document["check"]["result"], "older_index");
    assert_eq!(offered(&document), [("90.0.0".to_owned(), true)]);

    // Newer, without the advisory: it is still shown.
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "supported", false)],
        vec![advisory("PIRC-2026-0002")],
    ));
    check(&app).await.unwrap();
    let document = now_document(&app);
    assert_eq!(document["check"]["result"], "ok");
    let ids: Vec<&str> = document["index"]["advisories"]
        .as_array()
        .unwrap()
        .iter()
        .map(|advisory| advisory["id"].as_str().unwrap())
        .collect();
    assert_eq!(ids, ["PIRC-2026-0002", "PIRC-2026-0001"]);

    // Retracted: the newer index's own copy replaces the kept one, and the
    // advisory it no longer lists stays.
    let mut retracted = advisory("PIRC-2026-0001");
    retracted["state"] = json!("retracted");
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "supported", false)],
        vec![retracted],
    ));
    check(&app).await.unwrap();
    let document = now_document(&app);
    let states: Vec<(&str, &str)> = document["index"]["advisories"]
        .as_array()
        .unwrap()
        .iter()
        .map(|advisory| {
            (
                advisory["id"].as_str().unwrap(),
                advisory["state"].as_str().unwrap(),
            )
        })
        .collect();
    assert_eq!(
        states,
        [
            ("PIRC-2026-0001", "retracted"),
            ("PIRC-2026-0002", "active")
        ]
    );
}

#[tokio::test]
async fn a_withdrawn_version_stops_being_offered_at_the_next_check() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    github.index(&index(
        &at(HOUR),
        vec![entry("90.0.0", &old, "supported", false)],
        vec![],
    ));
    github.publish("90.0.0", &old, true, false);
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    assert_eq!(offered(&now_document(&app)), [("90.0.0".to_owned(), true)]);
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "withdrawn", false)],
        vec![],
    ));
    check(&app).await.unwrap();
    let document = now_document(&app);
    assert!(offered(&document).is_empty());
    assert!(refused(&document).is_empty());
}

/// The tags of the release files the report carries.
fn report_tags(document: &Value) -> Vec<String> {
    let mut tags: Vec<String> = document["releases"]
        .as_array()
        .unwrap()
        .iter()
        .map(|release| release["tag"].as_str().unwrap().to_owned())
        .collect();
    tags.sort();
    tags
}

#[tokio::test]
async fn the_gateways_own_release_file_is_reported_but_never_offered() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    let own = pirc_protocol::host::PRODUCT_VERSION;
    let own_pre = own.contains('-');
    github.index(&index(
        &at(0),
        vec![
            entry(own, &old, "supported", own_pre),
            entry("90.0.0", &old, "supported", false),
            entry("0.1.0", &old, "supported", false),
        ],
        vec![],
    ));
    github.publish(own, &old, true, own_pre);
    github.publish("90.0.0", &old, true, false);
    github.publish("0.1.0", &old, true, false);
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    let document = now_document(&app);
    // For the app (P71): its Gateway's own release and the newer one.
    assert_eq!(
        report_tags(&document),
        [format!("v{own}"), "v90.0.0".to_owned()]
    );
    // The Gateway does not offer itself, and an older release is no offer.
    assert_eq!(offered(&document), [("90.0.0".to_owned(), true)]);
    assert!(refused(&document).is_empty());
    // An older release is not fetched at all.
    assert!(
        github
            .requests()
            .iter()
            .all(|(path, ..)| !path.contains("v0.1.0"))
    );
}

#[tokio::test]
async fn a_withdrawn_or_unlisted_own_version_has_no_release_file_in_the_report() {
    let own = pirc_protocol::host::PRODUCT_VERSION;
    let own_pre = own.contains('-');
    let old = at(72 * HOUR);
    for status in ["withdrawn", "unlisted"] {
        let github = Github::start().await;
        let releases = if status == "unlisted" {
            vec![entry("90.0.0", &old, "supported", false)]
        } else {
            vec![
                entry(own, &old, status, own_pre),
                entry("90.0.0", &old, "supported", false),
            ]
        };
        github.index(&index(&at(0), releases, vec![]));
        github.publish(own, &old, true, own_pre);
        github.publish("90.0.0", &old, true, false);
        let (app, _dir) = app_reading(&github).await;
        check(&app).await.unwrap();
        let document = now_document(&app);
        assert_eq!(report_tags(&document), ["v90.0.0"], "{status}");
        assert!(
            github
                .requests()
                .iter()
                .all(|(path, ..)| !path.contains(&format!("v{own}"))),
            "{status}"
        );
    }
}

#[test]
fn the_own_tag_is_the_installed_version_unless_withdrawn() {
    let installed = Version::parse("1.2.3").unwrap();
    let parse = |releases: Vec<Value>| {
        pirc_release_info::parse_index(&index(&at(0), releases, vec![]).to_string())
            .unwrap()
            .index
    };
    let supported = parse(vec![entry("1.2.3", &at(HOUR), "supported", false)]);
    assert_eq!(
        fetch::own_tag(&supported, &installed).as_deref(),
        Some("v1.2.3")
    );
    let deprecated = parse(vec![entry("1.2.3", &at(HOUR), "deprecated", false)]);
    assert!(fetch::own_tag(&deprecated, &installed).is_some());
    let withdrawn = parse(vec![entry("1.2.3", &at(HOUR), "withdrawn", false)]);
    assert!(fetch::own_tag(&withdrawn, &installed).is_none());
    let other = parse(vec![entry("1.2.4", &at(HOUR), "supported", false)]);
    assert!(fetch::own_tag(&other, &installed).is_none());
}

#[tokio::test]
async fn an_unreachable_or_broken_source_keeps_the_last_good_data() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "supported", false)],
        vec![],
    ));
    github.publish("90.0.0", &old, true, false);
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    let good_at = now_document(&app)["check"]["lastGoodAt"].clone();

    for (status, body, result) in [
        (200, "{".to_owned(), "invalid_index"),
        (500, String::new(), "http_error"),
        (200, "x".repeat(2 * 1024 * 1024), "too_large"),
    ] {
        github.answer(INDEX_PATH, status, body);
        check(&app).await.unwrap();
        let document = now_document(&app);
        assert_eq!(document["check"]["result"], result);
        assert_eq!(document["check"]["lastGoodAt"], good_at);
        assert_eq!(offered(&document), [("90.0.0".to_owned(), true)]);
    }

    // A redirect away from the source is not followed.
    github.redirect(INDEX_PATH, "http://127.0.0.2:9/index.json");
    check(&app).await.unwrap();
    assert_eq!(now_document(&app)["check"]["result"], "unreachable");

    // Offline.
    app.slots
        .set(Arc::new(Updater::with_base("http://127.0.0.1:9".into())));
    check(&app).await.unwrap();
    let document = now_document(&app);
    assert_eq!(document["check"]["result"], "unreachable");
    assert_eq!(offered(&document), [("90.0.0".to_owned(), true)]);
}

#[tokio::test]
async fn old_data_is_marked_stale_and_no_longer_allows_installing() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "supported", false)],
        vec![],
    ));
    github.publish("90.0.0", &old, true, false);
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    let day = 24 * HOUR * 1000;
    let a_day_later = document(&app, now_ms() + day + 60_000).unwrap();
    assert_eq!(a_day_later["check"]["freshness"], "current");
    assert_eq!(a_day_later["check"]["installAllowed"], false);
    let a_week_later = document(&app, now_ms() + 7 * day + 60_000).unwrap();
    assert_eq!(a_week_later["check"]["freshness"], "stale");
    assert_eq!(a_week_later["check"]["installAllowed"], false);
    // Still shown, never as up to date.
    assert_eq!(offered(&a_week_later), [("90.0.0".to_owned(), true)]);
}

#[tokio::test]
async fn pre_releases_are_offered_only_with_the_setting_on() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    github.index(&index(
        &at(0),
        vec![
            entry("90.0.0", &old, "supported", false),
            entry("91.0.0-rc.1", &old, "supported", true),
        ],
        vec![],
    ));
    github.publish("90.0.0", &old, true, false);
    github.publish("91.0.0-rc.1", &old, true, true);
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    assert_eq!(offered(&now_document(&app)), [("90.0.0".to_owned(), true)]);

    let (status, body) = call(
        &app,
        "PATCH",
        "/api/updates/settings",
        Some("alice"),
        None,
        Some(json!({ "revision": 1, "alsoOfferPrereleases": true })),
    )
    .await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["settings"]["alsoOfferPrereleases"], true);
    assert_eq!(body["settings"]["revision"], 2);
    assert_eq!(
        offered(&now_document(&app)),
        [
            ("90.0.0".to_owned(), true),
            ("91.0.0-rc.1".to_owned(), true)
        ]
    );
}

#[tokio::test]
async fn settings_keep_their_revision() {
    let (app, _dir) = app_with_models(json!({}));
    let changes = Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let counted = changes.clone();
    let _guard = app.hints.updates.add(
        (),
        Arc::new(move || {
            counted.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        }),
    );
    let patch = |revision: i64| Some(json!({ "revision": revision, "checkForUpdates": false }));
    let (status, body) = call(
        &app,
        "PATCH",
        "/api/updates/settings",
        Some("bob"),
        None,
        patch(1),
    )
    .await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["settings"]["checkForUpdates"], false);
    assert_eq!(changes.load(std::sync::atomic::Ordering::SeqCst), 1);
    let (status, body) = call(
        &app,
        "PATCH",
        "/api/updates/settings",
        Some("alice"),
        None,
        patch(1),
    )
    .await;
    assert_eq!(
        (status, body["error"]["code"].clone()),
        (409, json!("revision_conflict"))
    );
    let (status, _) = call(
        &app,
        "PATCH",
        "/api/updates/settings",
        Some("alice"),
        None,
        Some(json!({ "revision": 2, "install": true })),
    )
    .await;
    assert_eq!(status, 400);
    let document = now_document(&app);
    assert_eq!(document["settings"]["checkForUpdates"], false);
    assert_eq!(document["check"]["nextCheckAt"], Value::Null);
}

#[tokio::test]
async fn check_now_runs_at_most_once_a_minute() {
    let github = Github::start().await;
    github.index(&index(&at(0), vec![], vec![]));
    let (app, _dir) = app_reading(&github).await;
    let (status, body) = call(
        &app,
        "POST",
        "/api/updates/check",
        Some("alice"),
        None,
        None,
    )
    .await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["check"]["result"], "ok");
    let (status, body) = call(
        &app,
        "POST",
        "/api/updates/check",
        Some("alice"),
        None,
        None,
    )
    .await;
    assert_eq!(
        (status, body["error"]["code"].clone()),
        (429, json!("too_many_requests"))
    );
}

#[tokio::test]
async fn reading_needs_authentication_but_no_client_version() {
    use tower::ServiceExt;
    let (app, _dir) = app_with_models(json!({}));
    let (status, _) = call(&app, "GET", "/api/updates", None, None, None).await;
    assert_eq!(status, 401);
    let request = |path: &str| {
        axum::http::Request::builder()
            .uri(path)
            .header("host", "a.example")
            .header("origin", "https://a.example")
            .header("x-pirc-user", "alice")
            .header(crate::capabilities::HEADER, "old/1")
            .extension(axum::extract::ConnectInfo(
                "127.0.0.1:40000".parse::<std::net::SocketAddr>().unwrap(),
            ))
            .body(axum::body::Body::empty())
            .unwrap()
    };
    let response = crate::app::router(app.clone())
        .oneshot(request("/api/updates"))
        .await
        .unwrap();
    assert_eq!(response.status(), 200);
    assert_eq!(response.headers()["cache-control"], "no-store");
    let response = crate::app::router(app.clone())
        .oneshot(request("/api/me"))
        .await
        .unwrap();
    assert_eq!(response.status(), 426);
    // Every answer of the API is private, a refusal too.
    assert_eq!(response.headers()["cache-control"], "no-store");
    // An app of another API version can see that the route exists.
    let response = crate::app::router(app.clone())
        .oneshot(request("/api/capabilities"))
        .await
        .unwrap();
    let body = axum::body::to_bytes(response.into_body(), usize::MAX)
        .await
        .unwrap();
    let capabilities: Value = serde_json::from_slice(&body).unwrap();
    assert_eq!(
        capabilities["features"]["updates"],
        json!({ "supported": true, "enabled": true, "version": 1 })
    );
}

#[tokio::test]
async fn nodes_without_a_report_are_listed_as_unknown() {
    let (app, _dir) = app_with_models(json!({}));
    let mut node = crate::nodes::ConnectedNode {
        updater: None,
        id: "unreported".into(),
        role: pirc_protocol::NodeRole::Node,
        modes: Vec::new(),
        workspaces: Vec::new(),
        connected_at: 0,
        last_seen_at: 0,
        host: None,
        added: Default::default(),
    };
    app.nodes
        .set_test_node(node.clone(), |_| Err(ApiError::internal()));
    node.id = "reported".into();
    node.host = Some(pirc_protocol::HostReport::this_binary(2104));
    app.nodes.set_test_node(node, |_| Err(ApiError::internal()));
    let document = now_document(&app);
    let nodes = document["nodes"].as_array().unwrap();
    let unknown = nodes.iter().find(|node| node["id"] != "reported").unwrap();
    assert_eq!(unknown["version"], Value::Null);
    let reported = nodes.iter().find(|node| node["id"] == "reported").unwrap();
    assert_eq!(reported["version"], pirc_protocol::host::PRODUCT_VERSION);
    assert_eq!(reported["schema"], 2104);
    assert_eq!(reported["installKind"], pirc_protocol::host::install_kind());
    assert_eq!(reported["chromium"], Value::Null);
    assert_eq!(unknown["chromium"], Value::Null);
}

/// The host Chromium a node reported is listed with the node (P53).
#[tokio::test]
async fn a_nodes_reported_chromium_is_listed_with_it() {
    let (app, _dir) = app_with_models(json!({}));
    let report = pirc_protocol::ChromiumReport {
        minimum: "131.0.6778.0".into(),
        version: Some("120.0.6099.109".into()),
        status: pirc_protocol::ChromiumStatus::TooOld,
    };
    let node = crate::nodes::ConnectedNode {
        updater: None,
        id: "old-chromium".into(),
        role: pirc_protocol::NodeRole::Node,
        modes: Vec::new(),
        workspaces: Vec::new(),
        connected_at: 0,
        last_seen_at: 0,
        host: Some(pirc_protocol::HostReport::this_binary(2104).with_chromium(report)),
        added: Default::default(),
    };
    app.nodes.set_test_node(node, |_| Err(ApiError::internal()));
    let document = now_document(&app);
    let listed = &document["nodes"][0];
    assert_eq!(
        listed["chromium"],
        json!({ "minimum": "131.0.6778.0", "version": "120.0.6099.109", "status": "too_old" })
    );
}

#[tokio::test]
async fn a_release_that_cannot_be_read_does_not_hold_back_the_index() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    github.index(&index(
        &at(HOUR),
        vec![
            entry("90.0.0", &old, "supported", false),
            entry("91.0.0", &old, "supported", false),
        ],
        vec![],
    ));
    github.publish("90.0.0", &old, true, false);
    github.publish("91.0.0", &old, true, false);
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();

    // 90.0.0 is withdrawn and an advisory is added while GitHub refuses the
    // API call for 91.0.0 (its rate limit): both changes still apply, and
    // 91.0.0 keeps the facts of the earlier check.
    github.index(&index(
        &at(0),
        vec![
            entry("90.0.0", &old, "withdrawn", false),
            entry("91.0.0", &old, "supported", false),
        ],
        vec![advisory("PIRC-2026-0009")],
    ));
    github.answer(
        "/api/repos/mozufu/pirc/releases/tags/v91.0.0",
        403,
        "rate limited",
    );
    check(&app).await.unwrap();
    let document = now_document(&app);
    assert_eq!(document["check"]["result"], "ok");
    assert_eq!(offered(&document), [("91.0.0".to_owned(), true)]);
    assert_eq!(document["index"]["advisories"][0]["id"], "PIRC-2026-0009");
}

#[tokio::test]
async fn a_release_without_an_api_digest_is_refused() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "supported", false)],
        vec![],
    ));
    github.publish("90.0.0", &old, true, false);
    github.answer(
        "/api/repos/mozufu/pirc/releases/tags/v90.0.0",
        200,
        json!({
            "tag_name": "v90.0.0",
            "draft": false,
            "prerelease": false,
            "immutable": true,
            "published_at": old,
            "assets": [{ "name": "pirc-release.json" }],
        })
        .to_string(),
    );
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    assert_eq!(
        refused(&now_document(&app)),
        [("90.0.0".to_owned(), "missing_release_info".to_owned())]
    );
}

#[tokio::test]
async fn stable_versions_are_looked_up_before_pre_releases() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    let mut releases = vec![entry("90.0.0", &old, "supported", false)];
    github.publish("90.0.0", &old, true, false);
    for rc in 1..=12 {
        let version = format!("91.0.0-rc.{rc}");
        releases.push(entry(&version, &old, "supported", true));
        github.publish(&version, &old, true, true);
    }
    github.index(&index(&at(0), releases, vec![]));
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    let document = now_document(&app);
    assert_eq!(offered(&document), [("90.0.0".to_owned(), true)]);
    assert!(refused(&document).is_empty(), "{}", document["refused"]);
    let lookups = github
        .requests()
        .iter()
        .filter(|(path, ..)| path.starts_with("/api/"))
        .count();
    assert_eq!(lookups, fetch::MAX_RELEASES);

    // With pre-releases on, the newest nine looked up are offered; the
    // others are neither offered nor refused.
    store::update_settings(
        &app.db.lock(),
        &SettingsPatch {
            revision: 1,
            check_for_updates: None,
            also_offer_prereleases: Some(true),
        },
    )
    .unwrap();
    let document = now_document(&app);
    let versions: Vec<String> = offered(&document).into_iter().map(|(v, _)| v).collect();
    assert_eq!(versions.len(), fetch::MAX_RELEASES);
    assert_eq!(versions[0], "90.0.0");
    assert_eq!(versions[1], "91.0.0-rc.4");
    assert!(refused(&document).is_empty());
}

#[tokio::test]
async fn an_index_dated_far_ahead_is_refused() {
    let github = Github::start().await;
    github.index(&index(&at(-3 * 24 * HOUR), vec![], vec![]));
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    let document = now_document(&app);
    assert_eq!(document["check"]["result"], "future_index");
    assert_eq!(document["index"], Value::Null);
}

#[test]
fn a_failed_check_is_tried_again_sooner_and_a_future_one_is_due() {
    let now = 1_000_000_000_000;
    let checked = |at: Option<i64>, result: &str| Checked {
        last_attempt_at: at,
        last_result: Some(result.to_owned()),
        ..Checked::default()
    };
    assert_eq!(next_check(&Checked::default(), now), now);
    assert_eq!(
        next_check(&checked(Some(now), "ok"), now),
        now + INTERVAL_MS
    );
    assert_eq!(
        next_check(&checked(Some(now), "unreachable"), now),
        now + RETRY_MS
    );
    assert_eq!(next_check(&checked(Some(now + 60_000), "ok"), now), now);
}

/// Without an updater; with one see `with_an_updater_the_wait_is_the_one_it_holds`.
#[tokio::test]
async fn the_wait_counts_only_components_this_installation_runs() {
    let github = Github::start().await;
    let old = at(36 * HOUR);
    let mut security = advisory("PIRC-2026-0004");
    security["kind"] = json!("security");
    security["components"] = json!(["chat"]);
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "supported", false)],
        vec![security],
    ));
    github.publish("90.0.0", &old, true, false);
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    // No chat node: the normal 48 hours.
    assert_eq!(now_document(&app)["offers"][0]["waitHours"], 48);
    let chat = crate::nodes::ConnectedNode {
        updater: None,
        id: "chat".into(),
        role: pirc_protocol::NodeRole::Chat,
        modes: Vec::new(),
        workspaces: Vec::new(),
        connected_at: 0,
        last_seen_at: 0,
        host: None,
        added: Default::default(),
    };
    app.nodes.set_test_node(chat, |_| Err(ApiError::internal()));
    let document = now_document(&app);
    assert_eq!(document["offers"][0]["waitHours"], 24);
    assert_eq!(document["offers"][0]["ready"], true);
}

#[test]
fn pirc_updater_updates_archives_images_and_whatever_has_its_socket() {
    for (kind, by_hand) in [
        ("archive", true),
        ("docker", true),
        ("nix", false),
        ("source", false),
    ] {
        assert_eq!(updated_by_pirc_updater(false, kind), by_hand, "{kind}");
        assert!(updated_by_pirc_updater(true, kind), "{kind}");
    }
}

/// A connected node of `role`.
fn connect(app: &App, id: &str, role: pirc_protocol::NodeRole) {
    let node = crate::nodes::ConnectedNode {
        updater: None,
        id: id.into(),
        role,
        modes: Vec::new(),
        workspaces: Vec::new(),
        connected_at: 0,
        last_seen_at: 0,
        host: None,
        added: Default::default(),
    };
    app.nodes.set_test_node(node, |_| Err(ApiError::internal()));
}

/// `pirc-updater` counts the Gateway, the chat node and coding nodes, whichever
/// nodes are connected (`updater_components`), so where it carries out the
/// update the Gateway counts the same: an offer is never ready before the
/// updater's plan is. An app's advisory shortens nothing for these two apps.
#[tokio::test]
async fn with_an_updater_the_wait_is_the_one_it_holds() {
    use pirc_protocol::NodeRole;
    let image = format!("ghcr.io/mozufu/pirc-web@sha256:{}", "5".repeat(64));
    for (component, hours) in [
        ("gateway", 24),
        ("chat", 24),
        ("node", 24),
        ("app-android", 48),
        ("app-macos", 48),
    ] {
        for web in [false, true] {
            let github = Github::start().await;
            let old = at(36 * HOUR);
            let mut security = advisory("PIRC-2026-0006");
            security["kind"] = json!("security");
            security["components"] = json!([component]);
            github.index(&index(
                &at(0),
                vec![entry("90.0.0", &old, "supported", false)],
                vec![security],
            ));
            github.publish("90.0.0", &old, true, false);
            let mut env = vec![("PIRC_UPDATER_SOCKET", "/nonexistent/updater.sock")];
            if web {
                env.push(("PIRC_WEB_IMAGE", image.as_str()));
            }
            let (app, _dir) = app_reading_with(&github, &env).await;
            check(&app).await.unwrap();
            let wait = |when: &str| {
                let document = now_document(&app);
                let offer = &document["offers"][0];
                let case = format!("{component}, web {web}, {when}");
                assert_eq!(offer["waitHours"], hours, "{case}");
                assert_eq!(offer["ready"], hours == 24, "{case}");
                // The advisory stays in what the App lists as known problems.
                assert_eq!(
                    document["index"]["advisories"][0]["components"],
                    json!([component])
                );
            };
            wait("no node");
            connect(&app, "chat", NodeRole::Chat);
            wait("a chat node");
            connect(&app, "gpu", NodeRole::Node);
            wait("a coding node");
        }
    }
}

/// A coding node's advisory shortens the wait only for the release that fixes
/// it, and only when it is a security one.
#[tokio::test]
async fn with_an_updater_an_unfixed_or_other_node_advisory_keeps_48_hours() {
    for (case, kind, affected_before, fixed_in) in [
        ("not a security advisory", "bug", "90.0.0", Some("90.0.0")),
        ("fixed in a later one", "security", "91.0.0", Some("91.0.0")),
        ("not fixed yet", "security", "91.0.0", None),
    ] {
        let github = Github::start().await;
        let old = at(36 * HOUR);
        let mut advised = advisory("PIRC-2026-0008");
        advised["kind"] = json!(kind);
        advised["components"] = json!(["node"]);
        advised["affected"] = json!([{ "before": affected_before }]);
        match fixed_in {
            Some(version) => advised["fixedIn"] = json!(version),
            None => {
                advised.as_object_mut().unwrap().remove("fixedIn");
            }
        }
        github.index(&index(
            &at(0),
            vec![entry("90.0.0", &old, "supported", false)],
            vec![advised],
        ));
        github.publish("90.0.0", &old, true, false);
        let env = [("PIRC_UPDATER_SOCKET", "/nonexistent/updater.sock")];
        let (app, _dir) = app_reading_with(&github, &env).await;
        check(&app).await.unwrap();
        let document = now_document(&app);
        assert_eq!(document["offers"][0]["waitHours"], 48, "{case}");
        assert_eq!(document["offers"][0]["ready"], false, "{case}");
    }
}

/// Without an updater (Nix, a source build) the owner updates what runs,
/// so a connected node's security fix shortens the wait.
#[tokio::test]
async fn without_an_updater_a_connected_node_counts() {
    let github = Github::start().await;
    let old = at(36 * HOUR);
    let mut security = advisory("PIRC-2026-0007");
    security["kind"] = json!("security");
    security["components"] = json!(["node"]);
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "supported", false)],
        vec![security],
    ));
    github.publish("90.0.0", &old, true, false);
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    assert_eq!(now_document(&app)["offers"][0]["waitHours"], 48);
    connect(&app, "gpu", pirc_protocol::NodeRole::Node);
    assert_eq!(now_document(&app)["offers"][0]["waitHours"], 24);
}

#[tokio::test]
async fn a_web_advisory_counts_where_the_install_serves_the_web_app() {
    let github = Github::start().await;
    let old = at(36 * HOUR);
    let mut security = advisory("PIRC-2026-0005");
    security["kind"] = json!("security");
    security["components"] = json!(["app-web"]);
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "supported", false)],
        vec![security],
    ));
    github.publish("90.0.0", &old, true, false);
    // Without the Web service, and with its variable empty as compose.yaml
    // passes it then: the normal 48 hours.
    for env in [&[][..], &[("PIRC_WEB_IMAGE", "")][..]] {
        let (app, _dir) = app_reading_with(&github, env).await;
        check(&app).await.unwrap();
        let document = now_document(&app);
        assert_eq!(document["offers"][0]["waitHours"], 48);
        assert_eq!(document["offers"][0]["ready"], false);
        assert_eq!(document["gateway"].get("webService"), None);
    }
    let image = format!("ghcr.io/mozufu/pirc-web@sha256:{}", "5".repeat(64));
    let (app, _dir) = app_reading_with(&github, &[("PIRC_WEB_IMAGE", &image)]).await;
    check(&app).await.unwrap();
    let document = now_document(&app);
    assert_eq!(document["offers"][0]["waitHours"], 24);
    assert_eq!(document["offers"][0]["ready"], true);
    assert_eq!(document["gateway"]["webService"], true);
    assert_eq!(document["index"]["advisories"][0]["kind"], "security");
}

#[tokio::test]
async fn a_release_without_an_upgrade_path_is_listed_as_not_installable() {
    let github = Github::start().await;
    let mut file = release_file("90.0.0");
    file["schema"]["gateway"] = json!({ "target": 9000, "from": [8999, 9000] });
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &at(0), "supported", false)],
        vec![],
    ));
    github.publish_file("90.0.0", &at(0), true, false, &file);
    let (app, _dir) = app_reading(&github).await;
    check(&app).await.unwrap();
    let document = now_document(&app);
    assert!(offered(&document).is_empty(), "{document}");
    assert_eq!(
        document["refused"],
        json!([{ "version": "90.0.0", "reason": "no_upgrade_path" }])
    );
}

#[test]
fn a_patch_of_the_installed_line_is_looked_up_behind_newer_releases() {
    let mut versions = vec!["0.11.1".to_owned()];
    versions.extend((0..12).map(|minor| format!("0.{}.0", 20 + minor)));
    let entries = versions
        .iter()
        .map(|version| entry(version, &at(0), "supported", false))
        .collect();
    let parsed =
        pirc_release_info::parse_index(&index(&at(0), entries, vec![]).to_string()).unwrap();
    let tags = fetch::newer_tags(&parsed.index, &Version::parse("0.11.0").unwrap());
    assert_eq!(tags.len(), fetch::MAX_RELEASES);
    assert!(tags.contains(&"v0.11.1".to_owned()), "{tags:?}");
}

/// A coding node on the Gateway's computer, with the updater there restarting
/// it, is updated with the Gateway only while a rollback can bring it back:
/// its state is in the backup, or the release leaves its database alone.
#[tokio::test]
async fn a_hosted_node_without_a_backup_counts_only_for_an_unchanged_schema() {
    use pirc_protocol::NodeRole;
    let github = Github::start().await;
    let old = at(72 * HOUR);
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "supported", false)],
        Vec::new(),
    ));
    github.publish("90.0.0", &old, true, false);
    let tokens =
        r#"{"chat":"0123456789abcdef0123456789abcdef","desk":"abcdef0123456789abcdef0123456789"}"#;
    let (app, _dir) = app_reading_with(&github, &[("PIRC_NODE_TOKENS", tokens)]).await;
    check(&app).await.unwrap();
    crate::db::Store::claim_assistant_node(&*app.db.lock(), "chat").unwrap();
    let release_schema = release_file("90.0.0")["schema"]["node"]["target"]
        .as_i64()
        .unwrap();
    let connect_at = |schema: i64| {
        for (id, role) in [("chat", NodeRole::Chat), ("desk", NodeRole::Node)] {
            let mut host = pirc_protocol::HostReport::this_binary(schema);
            host.machine = Some("one-machine".into());
            let node = crate::nodes::ConnectedNode {
                updater: None,
                id: id.into(),
                role,
                modes: Vec::new(),
                workspaces: Vec::new(),
                connected_at: 0,
                last_seen_at: 0,
                host: Some(host),
                added: Default::default(),
            };
            app.nodes.set_test_node(node, |_| Err(ApiError::internal()));
        }
    };
    let registered = |unsaved: bool| {
        holding::note(&app, |seen| {
            seen.restarts_node = true;
            seen.node_unsaved = unsaved;
            seen.root = Some("/opt/pirc".into());
        });
    };

    connect_at(release_schema - 1);
    registered(false);
    nodes_left::check(&app, "90.0.0", "0.11.0").unwrap();
    registered(true);
    let refused = nodes_left::check(&app, "90.0.0", "0.11.0").unwrap_err();
    assert_eq!(refused.code, "update_refused");
    assert!(refused.message.contains("desk"), "{}", refused.message);
    assert!(
        refused.message.contains("does not back up its state"),
        "{}",
        refused.message
    );
    // Without a schema change a rollback only swaps the release back.
    connect_at(release_schema);
    nodes_left::check(&app, "90.0.0", "0.11.0").unwrap();
}

/// A participant whose node runs a release between the installed one and the
/// target cannot take part: the update is refused where it is prepared.
#[tokio::test]
async fn a_participant_ahead_of_the_gateway_is_refused_at_prepare() {
    let github = Github::start().await;
    let old = at(72 * HOUR);
    github.index(&index(
        &at(0),
        vec![entry("90.0.0", &old, "supported", false)],
        Vec::new(),
    ));
    github.publish("90.0.0", &old, true, false);
    let (app, _dir) = app_reading_with(
        &github,
        &[("PIRC_UPDATER_SOCKET", "/nonexistent/updater.sock")],
    )
    .await;
    check(&app).await.unwrap();
    let mut host = pirc_protocol::HostReport::this_binary(2103);
    host.version = "50.0.0".into();
    let node = crate::nodes::ConnectedNode {
        updater: None,
        id: "node".into(),
        role: pirc_protocol::NodeRole::Node,
        modes: Vec::new(),
        workspaces: Vec::new(),
        connected_at: 0,
        last_seen_at: 0,
        host: Some(host),
        added: Default::default(),
    };
    app.nodes.set_test_node(node, |_| Err(ApiError::internal()));
    app.nodes.participant_seen("node", now_ms());
    let (status, body) = call(
        &app,
        "POST",
        "/api/updates/plan",
        Some("alice"),
        None,
        Some(json!({ "version": "90.0.0" })),
    )
    .await;
    assert_eq!(
        (status, body["error"]["code"].as_str()),
        (422, Some("update_refused")),
        "{body}"
    );
    let message = body["error"]["message"].as_str().unwrap();
    assert!(message.contains("node"), "{message}");
}
