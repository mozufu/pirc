//! `apps/gateway/test/memory-records.test.ts`.

use serde_json::{Value, json};

use super::*;
use crate::app::App;
use crate::util::sha256_hex;

const ME: &str = "me@example.com";
const OTHER: &str = "other@example.com";
const KEY: &str = "aaaaaaaaaaaaaaaa";
const OTHER_KEY: &str = "bbbbbbbbbbbbbbbb";

fn hash_id(content: &str) -> String {
    sha256_hex(content)[..12].to_owned()
}

/// Node sessions s1/s2 belong to me (a repository and its worktree), s3 to someone else.
fn setup() -> (std::sync::Arc<App>, tempfile::TempDir) {
    let (app, dir) = crate::memory::tests::app();
    {
        let conn = app.db.lock();
        conn.sync_remote_workspaces(
            "n1",
            &[
                (
                    "repo".into(),
                    "pirc".into(),
                    crate::db::ModeId::new("directory").unwrap(),
                ),
                (
                    "wt".into(),
                    "pirc-worktree".into(),
                    crate::db::ModeId::new("directory").unwrap(),
                ),
            ],
        )
        .unwrap();
        conn.create_session("n1:repo", "node://n1/s1", "n1", "s1", ME)
            .unwrap();
        conn.create_session("n1:wt", "node://n1/s2", "n1", "s2", ME)
            .unwrap();
        conn.create_session("n1:repo", "node://n1/s3", "n1", "s3", OTHER)
            .unwrap();
    }
    (app, dir)
}

fn item(content: &str, extra: Value) -> Value {
    let mut item = json!({
        "id": hash_id(content),
        "content": content,
        "relevance": "high",
        "timestamp": "2026-09-27 10:00",
        "sessionId": "s1",
        "sourceMemoryIds": ["aaaaaaaaaaaa"],
    });
    for (key, value) in extra.as_object().unwrap() {
        if value.is_null() {
            item.as_object_mut().unwrap().remove(key);
        } else {
            item[key] = value.clone();
        }
    }
    item
}

fn all(app: &App) -> Vec<String> {
    let conn = app.db.lock();
    let mut statement = conn
        .prepare("SELECT id, status, content, owner_user FROM memory_records")
        .unwrap();
    statement
        .query_map([], |row| {
            let id: String = row.get(0)?;
            let status: String = row.get(1)?;
            let content: String = row.get(2)?;
            let owner: Option<String> = row.get(3)?;
            Ok(format!(
                "{}:{status}:{}",
                if content.is_empty() { id } else { content },
                owner.unwrap_or_else(|| "-".into())
            ))
        })
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap()
}

/// Feed lines as the ledger's next chunk (offsets advance by 100 per chunk).
struct Feeder<'a> {
    app: &'a App,
    key: &'a str,
    offset: u64,
}

impl Feeder<'_> {
    fn feed(&mut self, lines: Value) {
        self.offset = ingest(
            self.app,
            "n1",
            self.key,
            self.offset,
            self.offset + 100,
            false,
            lines.as_array().unwrap(),
        )
        .unwrap();
    }
}

fn ids(hits: &[Value]) -> Vec<String> {
    hits.iter()
        .map(|hit| hit["id"].as_str().unwrap().to_owned())
        .collect()
}

#[test]
fn lines_are_applied_like_the_fold_only_in_order() {
    let (app, _dir) = setup();
    let a = item("A note", json!({}));
    let b = item("B note", json!({ "sessionId": "s3" }));
    let c = item("C note", json!({ "sessionId": null }));
    let d = item("D note", json!({ "sessionId": "unknown" }));
    let feed = |offset, end, reset, lines: Value| {
        ingest(
            &app,
            "n1",
            KEY,
            offset,
            end,
            reset,
            lines.as_array().unwrap(),
        )
        .unwrap()
    };
    assert_eq!(
        feed(
            0,
            100,
            false,
            json!([{ "type": "recorded", "items": [a, b, c, d] }])
        ),
        100
    );
    // Owners come from the sessions that wrote the notes; unknown sessions have none.
    assert_eq!(
        all(&app),
        [
            format!("A note:active:{ME}"),
            format!("B note:active:{OTHER}"),
            "C note:active:-".into(),
            "D note:active:-".into(),
        ]
    );
    // A chunk that does not continue the stored part is ignored: the answer says where to resume.
    assert_eq!(feed(150, 200, false, json!([{ "type": "cleared" }])), 100);
    assert_eq!(feed(50, 200, false, json!([{ "type": "cleared" }])), 100);
    assert_eq!(all(&app).len(), 4);

    let mut changed = a.clone();
    changed["content"] = json!("A changed");
    feed(
        100,
        180,
        false,
        json!([
            { "type": "retired", "ids": [a["id"]], "reason": "superseded" },
            { "type": "retired", "ids": [b["id"], hash_id("never seen")], "reason": "forgotten" },
            // A forgotten note never comes back, and the first record of an id wins.
            { "type": "recorded", "items": [b, changed] },
            { "type": "bogus" },
            { "type": "recorded", "items": [{ "id": "not hex" }, item("E note", json!({}))] },
        ]),
    );
    assert_eq!(
        all(&app),
        [
            format!("A note:superseded:{ME}"),
            format!("{}:forgotten:{OTHER}", b["id"].as_str().unwrap()),
            "C note:active:-".into(),
            "D note:active:-".into(),
            format!("{}:forgotten:-", hash_id("never seen")),
            format!("E note:active:{ME}"),
        ]
    );

    // Clearing keeps only what was forgotten.
    feed(
        180,
        250,
        false,
        json!([{ "type": "cleared" }, { "type": "recorded", "items": [item("F note", json!({}))] }]),
    );
    assert_eq!(
        all(&app),
        [
            format!("{}:forgotten:{OTHER}", b["id"].as_str().unwrap()),
            format!("{}:forgotten:-", hash_id("never seen")),
            format!("F note:active:{ME}"),
        ]
    );
    assert_eq!(watermarks(&app, "n1"), json!({ KEY: 250 }));

    // A ledger that shrank cannot erase previously mirrored revocations.
    assert_eq!(
        feed(
            0,
            40,
            true,
            json!([{ "type": "recorded", "items": [item("G note", json!({}))] }])
        ),
        250
    );
    assert!(all(&app).iter().any(|row| row.starts_with("F note:active")));
}

#[test]
fn notes_are_found_by_any_word_in_any_script() {
    let (app, _dir) = setup();
    let mut feed = Feeder {
        app: &app,
        key: KEY,
        offset: 0,
    };
    let deploy = item(
        "部署 uses nginx on lumo",
        json!({ "git": { "head": "abcdef123456", "branch": "main", "dirty": true } }),
    );
    let config = item(
        "The nginx config lives in nix/module.nix",
        json!({ "sessionId": "s2" }),
    );
    let theirs = item("lumo 部署 notes", json!({ "sessionId": "s3" }));
    let percent = item("100% of the tests pass", json!({}));
    feed.feed(json!([{ "type": "recorded", "items": [
        deploy, config, theirs, percent, item("unrelated", json!({})), item("1000 items", json!({})),
    ] }]));
    Feeder {
        app: &app,
        key: OTHER_KEY,
        offset: 0,
    }
    .feed(json!([{ "type": "recorded", "items": [
        item("nginx elsewhere, a later note", json!({ "timestamp": "2026-09-28 09:00" })),
    ] }]));

    let hits = search(&app, ME, "部署 NGINX", None, None).unwrap();
    // Most words first: the two-character Chinese word counts like any other.
    assert_eq!(
        hits[0],
        json!({ "id": deploy["id"], "kind": "workspace", "workspace": "pirc on n1",
            "date": "2026-09-27 10:00", "status": "active", "git": "main@abcdef1*",
            "relevance": "high", "content": "部署 uses nginx on lumo" })
    );
    let found = ids(&hits);
    assert!(!found.contains(&theirs["id"].as_str().unwrap().to_owned()));
    for id in [
        config["id"].as_str().unwrap().to_owned(),
        hash_id("nginx elsewhere, a later note"),
    ] {
        assert!(found.contains(&id), "{id} in {found:?}");
    }
    assert_eq!(
        ids(&search(&app, ME, "部署", None, None).unwrap()),
        [deploy["id"].as_str().unwrap()]
    );
    assert_eq!(
        ids(&search(&app, OTHER, "部署", None, None).unwrap()),
        [theirs["id"].as_str().unwrap()]
    );
    // Wildcards are words, not patterns.
    assert_eq!(
        ids(&search(&app, ME, "100%", None, None).unwrap()),
        [percent["id"].as_str().unwrap()]
    );

    // Superseded notes come after current ones with as many matching words.
    feed.feed(json!([{ "type": "retired", "ids": [config["id"]], "reason": "superseded" }]));
    let nginx = search(&app, ME, "nginx", None, None).unwrap();
    let last = nginx.last().unwrap();
    assert_eq!(
        (&last["id"], &last["status"]),
        (&config["id"], &json!("superseded"))
    );
    // A workspace narrows to the ledgers its sessions wrote (a worktree shares its repository's).
    let mut narrowed = ids(&search(&app, ME, "nginx", Some("n1:wt"), None).unwrap());
    narrowed.sort();
    let mut expected = vec![
        deploy["id"].as_str().unwrap().to_owned(),
        config["id"].as_str().unwrap().to_owned(),
    ];
    expected.sort();
    assert_eq!(narrowed, expected);
    let error = search(&app, ME, "   ", None, None).unwrap_err();
    assert_eq!(error.message, "query is required");
    assert_eq!(search(&app, ME, "nginx", None, Some(1)).unwrap().len(), 1);
}

/// Clones of one repository on other nodes find each other's notes and
/// a workspace without a repository keeps to its own ledgers.
#[test]
fn clones_of_a_repository_find_each_others_notes() {
    use crate::db::Store as _;
    let (app, _dir) = setup();
    {
        let conn = app.db.lock();
        conn.sync_remote_workspaces(
            "n2",
            &[
                (
                    "clone".into(),
                    "pirc-clone".into(),
                    crate::db::ModeId::new("directory").unwrap(),
                ),
                (
                    "else".into(),
                    "other".into(),
                    crate::db::ModeId::new("directory").unwrap(),
                ),
            ],
        )
        .unwrap();
        conn.create_session("n2:clone", "node://n2/c1", "n2", "c1", ME)
            .unwrap();
        conn.create_session("n2:else", "node://n2/e1", "n2", "e1", ME)
            .unwrap();
    }
    let feed = |node: &str, key: &str, items: Vec<Value>| {
        ingest(
            &app,
            node,
            key,
            0,
            100,
            false,
            &[json!({ "type": "recorded", "items": items })],
        )
        .unwrap();
    };
    let worktree = item("nginx in the worktree", json!({ "sessionId": "s2" }));
    feed(
        "n1",
        KEY,
        vec![
            item("nginx on the first clone", json!({})),
            worktree.clone(),
        ],
    );
    // Recorded before the gateway knew the repository: tagged when it learns it.
    let early = item("nginx on the second clone", json!({ "sessionId": "c1" }));
    feed("n2", KEY, vec![early.clone()]);
    let repos = |conn: &rusqlite::Connection| -> Vec<(String, Option<String>)> {
        let mut statement = conn
            .prepare("SELECT id, repo FROM workspaces ORDER BY id")
            .unwrap();
        statement
            .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    };
    {
        let conn = app.db.lock();
        conn.set_workspace_repos("n1", &[("repo".into(), Some("github.com/me/pirc".into()))])
            .unwrap();
        conn.set_workspace_repos(
            "n2",
            &[
                ("clone".into(), Some("github.com/me/pirc".into())),
                ("else".into(), Some("github.com/me/other".into())),
            ],
        )
        .unwrap();
        // Only keys a node could have normalized are kept.
        conn.set_workspace_repos(
            "n1",
            &[("wt".into(), Some("user:tok@github.com/x/y".into()))],
        )
        .unwrap();
        assert_eq!(
            repos(&conn),
            [
                ("n1:repo".to_owned(), Some("github.com/me/pirc".to_owned())),
                ("n1:wt".to_owned(), None),
                ("n2:clone".to_owned(), Some("github.com/me/pirc".to_owned())),
                ("n2:else".to_owned(), Some("github.com/me/other".to_owned())),
            ]
        );
    }
    let late = item(
        "nginx on the second clone, later",
        json!({ "sessionId": "c1" }),
    );
    let elsewhere = item("nginx in another repository", json!({ "sessionId": "e1" }));
    ingest(
        &app,
        "n2",
        KEY,
        100,
        200,
        false,
        &[json!({ "type": "recorded", "items": [late.clone()] })],
    )
    .unwrap();
    feed("n2", OTHER_KEY, vec![elsewhere.clone()]);

    let hits = search(&app, ME, "nginx", Some("n1:repo"), Some(20)).unwrap();
    let mut found = ids(&hits);
    found.sort();
    let mut expected = vec![
        hash_id("nginx on the first clone"),
        worktree["id"].as_str().unwrap().to_owned(),
        early["id"].as_str().unwrap().to_owned(),
        late["id"].as_str().unwrap().to_owned(),
    ];
    expected.sort();
    assert_eq!(found, expected);
    // Labelled with the workspace that wrote them.
    let from_clone = hits.iter().find(|hit| hit["id"] == late["id"]).unwrap();
    assert_eq!(from_clone["workspace"], "pirc-clone on n2");
    // The same from the other side, but for the worktree's note: its
    // workspace reported no repository, so only its ledger links it.
    let mut from_other_side = ids(&search(&app, ME, "nginx", Some("n2:clone"), Some(20)).unwrap());
    from_other_side.sort();
    expected.retain(|id| *id != worktree["id"]);
    assert_eq!(from_other_side, expected);
    assert_eq!(
        ids(&search(&app, ME, "nginx", Some("n2:else"), None).unwrap()),
        [elsewhere["id"].as_str().unwrap()]
    );
    // Without a repository: its own ledger only (shared with n1:repo, a worktree).
    let mut own = ids(&search(&app, ME, "nginx", Some("n1:wt"), None).unwrap());
    own.sort();
    let mut ledger = vec![
        hash_id("nginx on the first clone"),
        worktree["id"].as_str().unwrap().to_owned(),
    ];
    ledger.sort();
    assert_eq!(own, ledger);
    // Never someone else's.
    assert!(
        search(&app, OTHER, "nginx", Some("n1:repo"), None)
            .unwrap()
            .is_empty()
    );
}

#[test]
fn notes_are_recalled_for_their_owner_only_never_forgotten() {
    let (app, _dir) = setup();
    let mut feed = Feeder {
        app: &app,
        key: KEY,
        offset: 0,
    };
    let note = item("Staging first", json!({}));
    let id = note["id"].as_str().unwrap().to_owned();
    feed.feed(json!([{ "type": "recorded", "items": [note] }]));
    assert_eq!(
        find(&app, ME, &id).unwrap(),
        [Found {
            node_id: "n1".into(),
            ledger_key: KEY.into(),
            workspace: "pirc on n1".into(),
            date: "2026-09-27 10:00".into(),
            status: "active".into(),
            content: "Staging first".into(),
        }]
    );
    assert!(find(&app, OTHER, &id).unwrap().is_empty());
    feed.feed(json!([{ "type": "retired", "ids": [id], "reason": "forgotten" }]));
    assert!(find(&app, ME, &id).unwrap().is_empty());
    assert!(search(&app, ME, "staging", None, None).unwrap().is_empty());
}

#[test]
fn a_node_keeps_at_most_its_quota() {
    let (app, _dir) = setup();
    let feed = |offset: u64, lines: Value, limits| {
        ingest_within(
            &app,
            "n1",
            KEY,
            (offset, offset + 10, false),
            lines.as_array().unwrap(),
            limits,
        )
        .unwrap()
    };
    // Three rows at most: the third and fourth notes are not kept, but the
    // ledger still advances.
    let notes = json!([{ "type": "recorded", "items": [
        item("one", json!({})), item("two", json!({})),
        item("three", json!({})), item("four", json!({})),
    ] }]);
    assert_eq!(feed(0, notes, (3, 1000)), 10);
    assert_eq!(all(&app).len(), 3);
    // A tombstone takes a row too; with no room it is refused.
    let forget = json!([{ "type": "retired", "ids": [hash_id("unseen")], "reason": "forgotten" }]);
    feed(10, forget, (3, 1000));
    assert_eq!(all(&app).len(), 3);
    // Bytes: "one", "two", "three" hold 11; "eleven" (6) fits in 14 only
    // because forgetting "one" freed 3 bytes first.
    let lines = json!([
        { "type": "retired", "ids": [hash_id("one")], "reason": "forgotten" },
        { "type": "recorded", "items": [item("eleven", json!({}))] },
    ]);
    feed(20, lines, (4, 14));
    let kept = all(&app);
    assert!(kept.contains(&format!("eleven:active:{ME}")), "{kept:?}");
    // Clearing frees the rows it deletes.
    let lines = json!([
        { "type": "cleared" },
        { "type": "recorded", "items": [item("after", json!({}))] },
    ]);
    feed(30, lines, (3, 1000));
    let kept = all(&app);
    assert!(kept.contains(&format!("after:active:{ME}")), "{kept:?}");
}

#[test]
fn versioned_mirror_rejects_invalid_and_over_quota_batches_atomically() {
    let (app, _dir) = setup();
    ingest_within(
        &app,
        "n1",
        KEY,
        (0, 10, false),
        &[json!({"type":"recorded","items":[item("old",json!({}))]})],
        (2, 1000),
    )
    .unwrap();
    let marker = json!({"type":"integrity","version":2,"end":20,"digest":"b".repeat(64),"previousDigest":null,"legacyProjection":projection(&app.db.lock(),"n1",KEY).unwrap()});
    let retirement = json!({"type":"retired","ids":[hash_id("old")],"reason":"superseded"});
    let invalid = vec![
        retirement.clone(),
        json!({"type":"recorded","items":[{"content":"malformed"}]}),
        marker.clone(),
    ];
    assert!(ingest_within(&app, "n1", KEY, (10, 20, false), &invalid, (2, 1000)).is_err());
    assert!(all(&app).iter().any(|s| s.starts_with("old:active:")));
    let quota = vec![
        retirement,
        json!({"type":"recorded","items":[item("new",json!({})),item("extra",json!({}))]}),
        marker,
    ];
    assert_eq!(
        ingest_within(&app, "n1", KEY, (10, 20, false), &quota, (2, 1000))
            .unwrap_err()
            .code,
        "memory_mirror_quota_exceeded"
    );
    assert_eq!(all(&app).len(), 1);
    assert!(all(&app)[0].starts_with("old:active:"));
    assert_eq!(watermarks(&app, "n1")[KEY], 10);
}

#[test]
fn quota_rejection_then_clear_or_forget_recovers_atomically_without_replaying_old_prefix() {
    for clear in [false, true] {
        let (app, _dir) = setup();
        let old = "old".repeat(25);
        let new = "new".repeat(25);
        ingest_within(
            &app,
            "n1",
            KEY,
            (0, 10, false),
            &[json!({"type":"recorded","items":[item(&old,json!({}))]})],
            (3, 100),
        )
        .unwrap();
        let marker = json!({"type":"integrity","version":2,"end":20,"digest":"b".repeat(64),"previousDigest":null,"legacyProjection":projection(&app.db.lock(),"n1",KEY).unwrap()});
        let addition = json!({"type":"recorded","items":[item(&new,json!({}))]});
        assert_eq!(
            ingest_within(
                &app,
                "n1",
                KEY,
                (10, 20, false),
                &[addition.clone(), marker.clone()],
                (3, 100)
            )
            .unwrap_err()
            .code,
            "memory_mirror_quota_exceeded"
        );
        assert_eq!(watermarks(&app, "n1")[KEY], 10);
        let revoke = if clear {
            json!({"type":"cleared"})
        } else {
            json!({"type":"retired","reason":"forgotten","ids":[hash_id(&old)]})
        };
        let mut marker = marker;
        marker["end"] = json!(30);
        assert_eq!(
            ingest_within(
                &app,
                "n1",
                KEY,
                (10, 30, false),
                &[addition, revoke, marker],
                (3, 100)
            )
            .unwrap(),
            30
        );
        assert!(
            !all(&app)
                .iter()
                .any(|s| s.starts_with(&format!("{old}:active:")))
        );
        if clear {
            assert!(all(&app).is_empty());
        } else {
            assert!(
                all(&app)
                    .iter()
                    .any(|s| s.starts_with(&format!("{new}:active:")))
            );
        }
        // A stale sender cannot restore the pre-revocation projection after reconnect.
        assert_eq!(
            ingest_within(
                &app,
                "n1",
                KEY,
                (0, 10, true),
                &[json!({"type":"recorded","items":[item(&old,json!({}))]})],
                (3, 100)
            )
            .unwrap(),
            30
        );
        assert!(
            !all(&app)
                .iter()
                .any(|s| s.starts_with(&format!("{old}:active:")))
        );
    }
}

#[test]
fn quota_rejected_later_recovery_can_ack_an_earlier_clear_then_resume() {
    let (app, _dir) = setup();
    ingest_within(
        &app,
        "n1",
        KEY,
        (0, 10, false),
        &[json!({"type":"recorded","items":[item("x",json!({}))]})],
        (3, 1),
    )
    .unwrap();
    let marker = |end, digest: &str, previous: Value| json!({"type":"integrity","version":2,"end":end,"digest":digest.repeat(64),"previousDigest":previous,"legacyProjection":projection(&app.db.lock(),"n1",KEY).unwrap()});
    let later = vec![
        json!({"type":"cleared"}),
        json!({"type":"recorded","items":[item("new1",json!({}))]}),
        json!({"type":"retired","reason":"forgotten","ids":[hash_id("new2")]}),
        marker(30, "c", Value::Null),
    ];
    let refusal = ingest_within(&app, "n1", KEY, (10, 30, false), &later, (3, 1));
    assert_eq!(
        refusal.as_ref().unwrap_err().code,
        "memory_mirror_quota_exceeded"
    );
    assert_eq!(
        crate::nodes::mirror_ack(KEY, 10, 30, refusal)["rejectedEnd"],
        30
    );
    assert_eq!(watermarks(&app, "n1")[KEY], 10);
    assert!(all(&app)[0].starts_with("x:active:"));
    let early = [json!({"type":"cleared"}), marker(20, "b", Value::Null)];
    assert_eq!(
        ingest_within(&app, "n1", KEY, (10, 20, false), &early, (3, 1)).unwrap(),
        20
    );
    assert!(all(&app).is_empty());
    let resume = [
        later[1].clone(),
        later[2].clone(),
        marker(30, "c", json!("b".repeat(64))),
    ];
    assert_eq!(
        ingest_within(&app, "n1", KEY, (20, 30, false), &resume, (3, 100)).unwrap(),
        30
    );
    assert!(all(&app).iter().any(|s| s.starts_with("new1:active:")));
}

#[test]
fn the_node_is_told_the_users_notes_of_deleted_conversations_only() {
    let (app, _dir) = setup();
    let mut feed = Feeder {
        app: &app,
        key: KEY,
        offset: 0,
    };
    let kept = item("Kept", json!({"sessionId": "s2"}));
    let mine = item("Mine", json!({}));
    let theirs = item("Theirs", json!({"sessionId": "s3"}));
    let nobodys = item("Nobody's", json!({"sessionId": "unknown"}));
    feed.feed(json!([{ "type": "recorded", "items": [kept, mine, theirs, nobodys] }]));
    let own = |user: &str| mirror_state(&app, "n1", KEY, user).unwrap()["own"].clone();
    assert_eq!(own(ME), json!([]));
    app.db
        .lock()
        .execute(
            "DELETE FROM sessions WHERE private_session_path IN ('node://n1/s1','node://n1/s3')",
            [],
        )
        .unwrap();
    assert_eq!(own(ME), json!([hash_id("Mine")]));
    assert_eq!(own(OTHER), json!([hash_id("Theirs")]));
}

#[test]
fn search_ignores_width_and_capitals_beyond_ascii() {
    let (app, _dir) = setup();
    let mut feed = Feeder {
        app: &app,
        key: KEY,
        offset: 0,
    };
    let note = item("Ｓtaging is in ZÜRICH", json!({}));
    feed.feed(json!([{ "type": "recorded", "items": [note] }]));
    for query in ["staging", "zürich", "ＺÜＲＩＣＨ"] {
        assert_eq!(
            ids(&search(&app, ME, query, None, None).unwrap()),
            [hash_id("Ｓtaging is in ZÜRICH")],
            "{query}"
        );
    }
}

#[test]
fn a_project_is_listed_and_shown_to_its_owner_while_the_node_is_away() {
    let (app, _dir) = setup();
    let mut feed = Feeder {
        app: &app,
        key: KEY,
        offset: 0,
    };
    let mine = item("Mine", json!({}));
    let theirs = item("Theirs", json!({"sessionId": "s3"}));
    feed.feed(json!([{ "type": "recorded", "items": [mine, theirs] }]));
    let listed = projects(&app, ME).unwrap();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0]["notes"], 1);
    assert_eq!(listed[0]["online"], false);
    let notes = project_notes(&app, ME, "n1", KEY).unwrap();
    assert_eq!(notes.len(), 1);
    assert_eq!(notes[0]["content"], "Mine");
    assert!(has_project(&app, ME, "n1", KEY).unwrap());
    assert!(!has_project(&app, ME, "n1", OTHER_KEY).unwrap());
}

#[test]
fn a_restored_ledger_is_taken_from_the_node_or_held_as_it_is() {
    let (app, _dir) = setup();
    let mut feed = Feeder {
        app: &app,
        key: KEY,
        offset: 0,
    };
    let old = item("Old", json!({}));
    let newer = item("Newer", json!({}));
    let gone = item("Withdrawn", json!({}));
    feed.feed(json!([
        { "type": "recorded", "items": [old, newer, gone] },
        { "type": "retired", "ids": [hash_id("Withdrawn")], "reason": "forgotten" },
    ]));
    let (forgotten, held) = for_restore(&app, "n1", KEY).unwrap();
    assert_eq!(forgotten, [hash_id("Withdrawn")]);
    assert_eq!(held.len(), 2);
    let answer = |notes: Value, unplaced: Value| json!({"bytes": 77, "digest": "0".repeat(64), "notes": notes, "unplaced": unplaced});
    // From the Gateway's copy nothing here changes but where the ledger ends.
    restored(
        &app,
        ME,
        "n1",
        KEY,
        false,
        &answer(json!([]), json!([hash_id("Old")])),
    )
    .unwrap();
    assert_eq!(all(&app).len(), 3);
    assert_eq!(watermarks(&app, "n1")[KEY], 77);
    // Its conversation is not on the Node: named as the user's from now on.
    assert_eq!(
        mirror_state(&app, "n1", KEY, ME).unwrap()["own"],
        json!([hash_id("Old")])
    );
    let mut kept = old.clone();
    kept["superseded"] = json!(true);
    restored(&app, ME, "n1", KEY, true, &answer(json!([kept]), json!([]))).unwrap();
    let mut left = all(&app);
    left.sort();
    assert_eq!(
        left,
        [
            format!("{}:forgotten:me@example.com", hash_id("Withdrawn")),
            "Old:superseded:me@example.com".to_owned(),
        ]
    );
}

#[test]
fn starting_a_shared_ledger_again_keeps_everyones_notes() {
    let (app, _dir) = setup();
    let mut feed = Feeder {
        app: &app,
        key: KEY,
        offset: 0,
    };
    let mine = item("Mine", json!({}));
    let theirs = item("Theirs", json!({"sessionId": "s3"}));
    feed.feed(json!([{ "type": "recorded", "items": [mine, theirs] }]));
    assert!(shared(&app, ME, "n1", KEY).unwrap());
    assert!(shared(&app, OTHER, "n1", KEY).unwrap());
    let mut before = all(&app);
    before.sort();
    let answer = json!({"bytes": 77, "digest": "0".repeat(64), "notes": [], "unplaced": []});
    // From the Node's copy, which lacks both: refused, and nothing changes.
    let refused = restored(&app, ME, "n1", KEY, true, &answer).unwrap_err();
    assert_eq!((refused.status, refused.code), (409, "workspace_shared"));
    assert_ne!(watermarks(&app, "n1")[KEY], 77);
    // From the Gateway's copy the Node gets everyone's, and all are kept here.
    assert_eq!(for_restore(&app, "n1", KEY).unwrap().1.len(), 2);
    restored(&app, ME, "n1", KEY, false, &answer).unwrap();
    let mut after = all(&app);
    after.sort();
    assert_eq!(after, before);
    assert_eq!(watermarks(&app, "n1")[KEY], 77);
    // Once the other person has forgotten theirs, the ledger is the user's.
    app.db
        .lock()
        .execute(
            "UPDATE memory_records SET content='', status='forgotten' WHERE id=?",
            [hash_id("Theirs")],
        )
        .unwrap();
    assert!(!shared(&app, ME, "n1", KEY).unwrap());
}

#[test]
fn external_notes_are_never_found_or_recalled() {
    let (app, _dir) = setup();
    let mut feed = Feeder {
        app: &app,
        key: KEY,
        offset: 0,
    };
    let external = item(
        "Deploy from the staging branch",
        json!({"trust": "external"}),
    );
    let id = external["id"].as_str().unwrap().to_owned();
    let user = item("Deploy from main", json!({}));
    feed.feed(json!([{ "type": "recorded", "items": [external, user] }]));
    assert_eq!(all(&app), ["Deploy from main:active:me@example.com"]);
    assert_eq!(
        ids(&search(&app, ME, "deploy", None, None).unwrap()),
        [hash_id("Deploy from main")]
    );
    // No gateway copy to fall back on when the node refuses to recall it.
    assert!(find(&app, ME, &id).unwrap().is_empty());
    // Forgetting it on the node still fences its id.
    feed.feed(json!([{ "type": "retired", "ids": [id], "reason": "forgotten" }]));
    assert_eq!(
        all(&app),
        [
            "Deploy from main:active:me@example.com".to_owned(),
            format!("{id}:forgotten:-"),
        ]
    );
}

/// A session asks the Gateway about its own workspace only: its history,
/// and the memory ledger its node registered for that workspace (worktrees of
/// one repository share a ledger). A session of another workspace on the same
/// node is refused, another node cannot name a session it does not host, and
/// a session of an identity that is not allowed is refused
/// (plans/security.md, Step 9).
#[tokio::test]
async fn history_authority_and_mirror_state_answer_only_for_the_asking_workspace() {
    use crate::db::Store as _;
    let (app, _dir) = setup();
    let directory = || crate::db::ModeId::new("directory").unwrap();
    let registered = |id: &str, key: Option<&str>| pirc_protocol::RegisteredWorkspace {
        checkpoint_private: false,
        id: id.into(),
        display_name: id.into(),
        mode: directory(),
        roles: None,
        repo: None,
        ledger_key: key.map(str::to_owned),
    };
    {
        let conn = app.db.lock();
        conn.sync_remote_workspaces(
            "n1",
            &[
                ("other".into(), "other".into(), directory()),
                ("bare".into(), "bare".into(), directory()),
            ],
        )
        .unwrap();
        conn.create_session("n1:other", "node://n1/s4", "n1", "s4", ME)
            .unwrap();
        conn.create_session("n1:bare", "node://n1/s5", "n1", "s5", ME)
            .unwrap();
        conn.sync_remote_workspaces("n2", &[("clone".into(), "pirc-clone".into(), directory())])
            .unwrap();
        conn.create_session("n2:clone", "node://n2/c1", "n2", "c1", ME)
            .unwrap();
    }
    for (node, workspaces) in [
        (
            "n1",
            vec![
                registered("repo", Some(KEY)),
                registered("wt", Some(KEY)),
                registered("other", Some(OTHER_KEY)),
                registered("bare", None),
            ],
        ),
        ("n2", vec![registered("clone", Some(KEY))]),
    ] {
        app.nodes.set_test_node(
            crate::nodes::ConnectedNode {
                updater: None,
                host: None,
                id: node.into(),
                role: pirc_protocol::NodeRole::Node,
                modes: vec![directory()],
                workspaces,
                connected_at: 0,
                last_seen_at: 0,
                added: Default::default(),
            },
            |_| Err(crate::error::ApiError::internal()),
        );
    }
    ingest(
        &app,
        "n1",
        KEY,
        0,
        100,
        false,
        &[json!({ "type": "recorded", "items": [item("nginx on the first clone", json!({}))] })],
    )
    .unwrap();
    let ask = |node: &'static str, session: &'static str, op: &'static str, args: Value| {
        let app = app.clone();
        async move { crate::agent_ops::run(&app, node, session, op, args).await }
    };
    let mirror = |key: &str| json!({ "ledgerKey": key });
    let history = |workspace: &str| json!({ "workspace": workspace });

    // The repository and its worktree read their shared ledger.
    for (session, workspace) in [("s1", "repo"), ("s2", "wt")] {
        let (status, own) = ask("n1", session, "history.authority", history(workspace)).await;
        assert_eq!((status, own), (200, json!({ "result": { "owner": ME } })));
        let (status, own) = ask("n1", session, "workspace.mirrorState", mirror(KEY)).await;
        assert_eq!(status, 200, "{session}: {own}");
        assert_eq!(own["result"]["watermark"], 100, "{session}");
    }
    // Another workspace on the same node reads its own ledger only.
    let (status, own) = ask("n1", "s4", "workspace.mirrorState", mirror(OTHER_KEY)).await;
    assert_eq!(status, 200, "{own}");
    assert_eq!(own["result"]["watermark"], 0);
    let (status, own) = ask("n1", "s4", "history.authority", history("other")).await;
    assert_eq!(status, 200, "{own}");
    let refusals = [
        // The other workspace's session names the repository's ledger or
        // history.
        ("s4", "workspace.mirrorState", mirror(KEY)),
        ("s4", "history.authority", history("repo")),
        // The repository's session names the other workspace's.
        ("s1", "workspace.mirrorState", mirror(OTHER_KEY)),
        ("s1", "history.authority", history("other")),
        // A workspace its node registered without a ledger key.
        ("s5", "workspace.mirrorState", mirror(KEY)),
    ];
    for (session, op, args) in refusals {
        let (status, refused) = ask("n1", session, op, args.clone()).await;
        assert_eq!(status, 403, "{session} {op} {args}: {refused}");
        assert_eq!(refused["error"]["code"], "forbidden", "{refused}");
        assert!(refused.get("result").is_none(), "{refused}");
        assert!(!refused.to_string().contains(ME), "{refused}");
    }
    // A request without the workspace it is about is not accepted.
    let (status, refused) = ask("n1", "s1", "history.authority", json!({})).await;
    assert_eq!(status, 400, "{refused}");

    // Another node naming n1's session is told the Gateway does not know it.
    for (op, args) in [
        ("history.authority", history("repo")),
        ("workspace.mirrorState", mirror(KEY)),
    ] {
        let (status, refused) = ask("n2", "s1", op, args).await;
        assert_eq!(status, 404, "{op}: {refused}");
        assert_eq!(refused["error"]["code"], "not_found", "{op}: {refused}");
        assert!(!refused.to_string().contains(ME), "{refused}");
    }
    // n2's own session reads n2's mirror of its ledger, which holds nothing.
    let (status, empty) = ask("n2", "c1", "workspace.mirrorState", mirror(KEY)).await;
    assert_eq!(status, 200, "{empty}");
    let empty = &empty["result"];
    assert_eq!(empty["watermark"], 0);
    assert_eq!(empty["digest"], Value::Null);
    assert_eq!(empty["legacyProjection"], sha256_hex("[]"));
    // A session of an identity the Gateway does not allow.
    let (status, _) = ask("n1", "s3", "history.authority", history("repo")).await;
    assert_eq!(status, 403);

    // The ledger keys stay between the nodes and the Gateway, also for a
    // workspace added after registration.
    let added = registered("added", Some(OTHER_KEY));
    let raw = serde_json::to_value(&added).unwrap();
    assert_eq!(raw["ledgerKey"], OTHER_KEY);
    app.nodes.add_workspace("n1", added, raw).unwrap();
    let listed = serde_json::to_string(&app.nodes.get("n1").unwrap()).unwrap();
    assert!(listed.contains("\"added\""), "{listed}");
    assert!(!listed.contains("ledgerKey"), "{listed}");
    assert!(
        !listed.contains(KEY) && !listed.contains(OTHER_KEY),
        "{listed}"
    );
}
