use std::sync::{Arc, Mutex};

use pirc_protocol::{HttpMethod, ModeId, NodeHttpRequest, NodeHttpResponse, NodeRole};
use serde_json::{Value, json};

use super::{DAY_MS, KEEP_DAYS};
use crate::app::AppState;
use crate::db::Store as _;
use crate::error::ApiError;
use crate::request_shape::tests::{USER, fixture};
use crate::test_support::call;
use crate::util::now_ms;

type Seen = Arc<Mutex<Vec<NodeHttpRequest>>>;
type Answer = Arc<Mutex<Box<dyn Fn(&NodeHttpRequest) -> NodeHttpResponse + Send>>>;

struct World {
    app: AppState,
    _dir: tempfile::TempDir,
    seen: Seen,
    answer: Answer,
}

fn done(status: u16, body: Value) -> NodeHttpResponse {
    NodeHttpResponse {
        status,
        body: Some(body),
    }
}

/// The host "work" with a project and the workspace of Work without one.
fn world() -> World {
    let (app, dir) = fixture();
    let directory = ModeId::new("directory").unwrap();
    let mut modes = crate::app::test_modes();
    modes.modes.get_mut(&directory).unwrap().delete_sessions = true;
    *app.modes.write().unwrap() = Arc::new(modes);
    app.db
        .lock()
        .sync_remote_workspaces(
            "work",
            &[
                ("repo".into(), "Repo".into(), directory.clone()),
                ("standalone-work".into(), "Standalone".into(), directory),
            ],
        )
        .unwrap();
    let world = World {
        app,
        _dir: dir,
        seen: Arc::default(),
        answer: Arc::new(Mutex::new(Box::new(|request| {
            if request.method == HttpMethod::Delete {
                done(204, json!(null))
            } else {
                done(200, json!({ "halted": true }))
            }
        }))),
    };
    world.connect();
    world
}

impl World {
    fn connect(&self) {
        let (seen, answer) = (self.seen.clone(), self.answer.clone());
        self.app.nodes.set_test_node(
            crate::nodes::ConnectedNode {
                updater: None,
                host: None,
                id: "work".into(),
                role: NodeRole::Node,
                modes: vec![ModeId::new("directory").unwrap()],
                workspaces: Vec::new(),
                added: Default::default(),
                connected_at: 0,
                last_seen_at: 0,
            },
            move |request| {
                let answer = (answer.lock().unwrap())(&request);
                seen.lock().unwrap().push(request);
                Ok(answer)
            },
        );
    }

    fn away(&self) {
        self.app.nodes.drop_test_node("work");
    }

    fn answer(&self, answer: impl Fn(&NodeHttpRequest) -> NodeHttpResponse + Send + 'static) {
        *self.answer.lock().unwrap() = Box::new(answer);
    }

    fn session(&self, workspace: &str, remote: &str) -> String {
        self.app
            .db
            .lock()
            .create_session(
                &format!("work:{workspace}"),
                &format!("node://work/{remote}"),
                "work",
                remote,
                USER,
            )
            .unwrap()
            .id
    }

    async fn call(&self, method: &str, path: &str) -> (u16, Value) {
        call(&self.app, method, path, Some(USER), None, None).await
    }

    async fn delete(&self, session: &str) {
        let (status, body) = self
            .call("DELETE", &format!("/api/sessions/{session}"))
            .await;
        assert_eq!(status, 204, "{body}");
    }

    async fn trash(&self) -> Vec<Value> {
        let (status, body) = self.call("GET", "/api/trash").await;
        assert_eq!((status, &body["keepDays"]), (200, &json!(30)));
        body["items"].as_array().unwrap().clone()
    }

    /// The requests so far, as "METHOD url", and forget them.
    fn requests(&self) -> Vec<String> {
        self.seen
            .lock()
            .unwrap()
            .drain(..)
            .map(|request| {
                format!("{:?} {}", request.method, request.url)
                    .replace("Post", "POST")
                    .replace("Delete", "DELETE")
            })
            .collect()
    }

    fn exists(&self, session: &str) -> bool {
        self.app.db.lock().get_session(session).is_ok()
    }
}

fn code(answer: &(u16, Value)) -> (u16, &str) {
    (
        answer.0,
        answer.1["error"]["code"].as_str().unwrap_or_default(),
    )
}

const HALT: &str = "POST /api/sessions/one/halt";

#[tokio::test]
async fn a_deleted_conversation_stops_and_comes_back_as_it_was() {
    let w = world();
    let session = w.session("repo", "one");
    {
        let conn = w.app.db.lock();
        conn.execute("UPDATE sessions SET name='Release' WHERE id=?1", [&session])
            .unwrap();
        conn.execute(
            "INSERT INTO leases(session_id,client_id,generation,expires_at,updated_at,owner_user)
             VALUES(?1,'tab',1,?2,0,?3)",
            rusqlite::params![session, now_ms() + 60_000, USER],
        )
        .unwrap();
    }
    w.delete(&session).await;
    // The same press twice.
    w.delete(&session).await;
    super::halt_waiting(&w.app).await;
    super::halt_waiting(&w.app).await;
    super::halt_waiting(&w.app).await;
    assert_eq!(w.requests(), [HALT, HALT], "told twice, and no more");

    let (_, listed) = w.call("GET", "/api/sessions").await;
    assert_eq!(listed["sessions"], json!([]));
    let path = format!("/api/sessions/{session}/files");
    assert_eq!(code(&w.call("GET", &path).await), (409, "in_trash"));
    let (status, refused) =
        crate::agent_ops::run(&w.app, "work", "one", "schedule_list", json!({})).await;
    assert_eq!(
        (status, &refused["error"]["code"]),
        (409, &json!("in_trash"))
    );
    assert!(w.app.db.lock().get_lease(&session).unwrap().is_null());

    let items = w.trash().await;
    assert_eq!(items.len(), 1);
    assert_eq!(items[0]["name"], "Release");
    assert_eq!(items[0]["project"], "Repo");
    assert_eq!(
        items[0]["removeAt"].as_i64().unwrap() - items[0]["deletedAt"].as_i64().unwrap(),
        30 * DAY_MS
    );

    let restore = format!("/api/trash/work/{session}/restore");
    let (status, body) = w.call("POST", &restore).await;
    assert_eq!(
        (status, &body["restored"]["name"]),
        (200, &json!("Release"))
    );
    let (_, listed) = w.call("GET", "/api/sessions").await;
    assert_eq!(listed["sessions"][0]["id"], session.as_str());
    assert!(w.trash().await.is_empty());
    assert_eq!(code(&w.call("POST", &restore).await), (404, "not_found"));
    assert!(
        w.requests()
            .iter()
            .all(|request| !request.starts_with("DELETE"))
    );
}

#[tokio::test]
async fn a_host_that_is_away_stops_it_when_it_returns() {
    let w = world();
    let session = w.session("repo", "one");
    w.away();
    w.delete(&session).await;
    super::halt_waiting(&w.app).await;
    assert!(w.requests().is_empty());
    w.connect();
    super::host_back(&w.app, "work").await;
    assert_eq!(w.requests(), [HALT]);
    assert!(w.exists(&session), "it can still be brought back");
    // Each time: a host that restarts may carry on with what it was doing.
    super::halt_waiting(&w.app).await;
    w.requests();
    super::host_back(&w.app, "work").await;
    assert_eq!(w.requests(), [HALT]);
}

#[tokio::test]
async fn an_older_host_gets_the_stop_it_knows() {
    let w = world();
    let session = w.session("repo", "one");
    w.answer(|request| {
        if request.url.ends_with("/halt") {
            done(404, json!({ "message": "Not found" }))
        } else {
            done(202, json!({}))
        }
    });
    w.delete(&session).await;
    super::halt_waiting(&w.app).await;
    let requests = w.requests();
    assert_eq!(requests[..2], [HALT, "POST /api/sessions/one/commands"]);
}

#[tokio::test]
async fn it_goes_for_good_after_thirty_days() {
    let w = world();
    let (gone, kept) = (w.session("repo", "one"), w.session("repo", "two"));
    w.delete(&gone).await;
    w.delete(&kept).await;
    w.app
        .db
        .lock()
        .execute(
            "UPDATE trash SET purge_at=purge_at+1000 WHERE ref=?1",
            [&kept],
        )
        .unwrap();
    super::halt_waiting(&w.app).await;
    super::halt_waiting(&w.app).await;
    w.requests();
    let at: i64 = w
        .app
        .db
        .lock()
        .query_row("SELECT purge_at FROM trash WHERE ref=?1", [&gone], |r| {
            r.get(0)
        })
        .unwrap();
    assert!((at - now_ms() - KEEP_DAYS * DAY_MS).abs() < 60_000);
    super::sweep(&w.app, at - 1).await;
    assert!(w.requests().is_empty() && w.exists(&gone));
    super::sweep(&w.app, at).await;
    assert_eq!(w.requests(), ["DELETE /api/sessions/one"]);
    assert!(!w.exists(&gone) && w.exists(&kept));
    assert_eq!(w.trash().await.len(), 1);
}

#[tokio::test]
async fn a_final_removal_waits_for_its_host() {
    let w = world();
    let session = w.session("repo", "one");
    w.delete(&session).await;
    w.away();
    let path = format!("/api/trash/work/{session}");
    let (status, body) = w.call("DELETE", &path).await;
    assert_eq!((status, &body["removed"]), (200, &json!(false)));
    let items = w.trash().await;
    assert_eq!(items[0]["removing"], true);
    assert_eq!(items[0]["waitingForHost"], true);
    let restore = format!("{path}/restore");
    assert_eq!(
        code(&w.call("POST", &restore).await),
        (409, "being_removed")
    );
    super::sweep(&w.app, now_ms()).await;
    assert!(w.exists(&session));
    w.connect();
    super::host_back(&w.app, "work").await;
    assert!(!w.exists(&session));
    assert!(w.trash().await.is_empty());
}

/// A host that the Gateway no longer knows can never answer.
#[tokio::test]
async fn nothing_waits_for_a_host_that_was_taken_out() {
    let w = world();
    let session = w.session("repo", "one");
    w.app
        .db
        .lock()
        .execute("UPDATE sessions SET node_id='old' WHERE id=?1", [&session])
        .unwrap();
    w.delete(&session).await;
    let (_, body) = w.call("DELETE", "/api/trash").await;
    assert_eq!(body["waiting"], 0);
    assert!(!w.exists(&session) && w.requests().is_empty());
}

#[tokio::test]
async fn emptying_the_trash_says_how_many_wait() {
    let w = world();
    let (one, two) = (w.session("repo", "one"), w.session("repo", "two"));
    w.delete(&one).await;
    w.delete(&two).await;
    w.answer(|request| match request.url.ends_with("two") {
        true => done(500, json!({ "error": { "code": "internal_error" } })),
        false => done(204, json!(null)),
    });
    let (status, body) = w.call("DELETE", "/api/trash").await;
    assert_eq!((status, &body["waiting"]), (200, &json!(1)));
    assert!(!w.exists(&one) && w.exists(&two));
    let items = w.trash().await;
    assert_eq!(items[0]["waitingForHost"], false);
    assert_eq!(items[0]["problem"], "internal_error");
}

/// Work without a project: its folder stays, or goes with the final removal
/// and not before.
#[tokio::test]
async fn its_folder_goes_only_when_asked_and_at_the_end() {
    let w = world();
    let (keep, remove) = (
        w.session("standalone-work", "one"),
        w.session("standalone-work", "two"),
    );
    w.delete(&keep).await;
    let (status, _) = w
        .call("DELETE", &format!("/api/sessions/{remove}?folder=remove"))
        .await;
    assert_eq!(status, 204);
    super::halt_waiting(&w.app).await;
    super::halt_waiting(&w.app).await;
    assert!(
        w.requests()
            .iter()
            .all(|request| request.ends_with("/halt"))
    );
    let of = |items: &[Value], id: &str| items.iter().find(|i| i["id"] == id).unwrap().clone();
    let items = w.trash().await;
    assert_eq!(of(&items, &keep)["removeFolder"], false);
    assert_eq!(of(&items, &keep)["standalone"], true);
    assert_eq!(of(&items, &remove)["removeFolder"], true);

    // A folder that its host cannot remove keeps the whole.
    w.answer(|_| done(409, json!({ "error": { "code": "work_folder_kept" } })));
    w.call("DELETE", &format!("/api/trash/work/{remove}")).await;
    assert_eq!(of(&w.trash().await, &remove)["problem"], "work_folder_kept");
    w.requests();
    w.answer(|_| done(204, json!(null)));
    let path = format!("/api/trash/work/{remove}?folder=keep");
    assert_eq!(w.call("DELETE", &path).await.1["removed"], true);
    let path = format!("/api/trash/work/{keep}?folder=remove");
    assert_eq!(w.call("DELETE", &path).await.1["removed"], true);
    assert_eq!(
        w.requests(),
        [
            "DELETE /api/sessions/two",
            "DELETE /api/sessions/one?folder=remove"
        ]
    );
}

/// A project has no folder of its own to remove.
#[tokio::test]
async fn the_folder_of_a_project_is_never_asked_for() {
    let w = world();
    let session = w.session("repo", "one");
    w.call("DELETE", &format!("/api/sessions/{session}?folder=remove"))
        .await;
    super::halt_waiting(&w.app).await;
    super::halt_waiting(&w.app).await;
    w.requests();
    w.call(
        "DELETE",
        &format!("/api/trash/work/{session}?folder=remove"),
    )
    .await;
    assert_eq!(w.requests(), ["DELETE /api/sessions/one"]);
}

#[tokio::test]
async fn a_conversation_of_a_removed_project_waits_for_the_project() {
    let w = world();
    let session = w.session("repo", "one");
    w.delete(&session).await;
    w.app
        .db
        .lock()
        .execute(
            "INSERT INTO workspace_removals(workspace_id,owner_user,status,removed_at)
             VALUES('work:repo',?1,'removed',0)",
            [USER],
        )
        .unwrap();
    let path = format!("/api/trash/work/{session}/restore");
    assert_eq!(code(&w.call("POST", &path).await), (409, "project_removed"));
    assert_eq!(w.trash().await.len(), 1, "nothing changed");
}

#[tokio::test]
async fn another_user_has_another_trash() {
    let w = world();
    let session = w.session("repo", "one");
    w.delete(&session).await;
    let conn = w.app.db.lock();
    for kind in [super::Kind::Work, super::Kind::Pot] {
        let error: ApiError = super::find(&conn, "someone", kind, &session).unwrap_err();
        assert_eq!(error.status, 404);
    }
    assert!(super::rows_of(&conn, "someone").unwrap().is_empty());
}

/// Who did what to which thing and when, with its id and without its content.
#[tokio::test]
async fn activity_says_who_deleted_what_and_keeps_it() {
    let w = world();
    let session = w.session("repo", "one");
    w.app
        .db
        .lock()
        .execute("UPDATE sessions SET name='Secret plan'", [])
        .unwrap();
    let (_, token) = w.app.devices.create(USER, "Phone").unwrap();
    let path = format!("/api/sessions/{session}");
    let (status, _) = call(&w.app, "DELETE", &path, None, Some(&token), None).await;
    assert_eq!(status, 204);
    w.call("POST", &format!("/api/trash/work/{session}/restore"))
        .await;
    w.delete(&session).await;

    let entries = async || {
        let (status, body) = w.call("GET", "/api/activity?includeDeletions=1").await;
        assert_eq!(status, 200, "{body}");
        body["activity"].as_array().unwrap().clone()
    };
    let rows = entries().await;
    let keys: Vec<&str> = rows
        .iter()
        .map(|row| row["text"]["key"].as_str().unwrap())
        .collect();
    assert_eq!(keys, ["moved_to_trash", "brought_back", "moved_to_trash"]);
    assert_eq!(rows[2]["kind"], "deletion");
    assert_eq!(rows[2]["text"]["args"]["what"], "work");
    assert_eq!(rows[2]["text"]["args"]["id"], session.as_str());
    assert_eq!(rows[2]["text"]["args"]["name"], "Secret plan");
    assert_eq!(rows[2]["text"]["args"]["device"], "Phone");
    assert_eq!(rows[0]["text"]["args"]["device"], "");

    let due = now_ms() + KEEP_DAYS * DAY_MS;
    super::sweep(&w.app, due).await;
    let rows = entries().await;
    assert_eq!(rows.len(), 4);
    assert_eq!(rows[0]["text"]["key"], "removed_by_time");
    assert!(!json!(rows).to_string().contains("Secret plan"));
    let recorded: String = w
        .app
        .db
        .lock()
        .query_row(
            "SELECT group_concat(quote(action)||quote(kind)||quote(ref)||quote(actor)) FROM deletion_records",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert!(!recorded.contains("Secret plan"));

    // Asked for by page, by kind, and not at all.
    let (_, page) = w
        .call(
            "GET",
            "/api/activity?includeDeletions=1&kind=deletion&limit=3",
        )
        .await;
    let last = page["activity"][2]["id"].as_str().unwrap().to_owned();
    let (_, rest) = w
        .call(
            "GET",
            &format!("/api/activity?includeDeletions=1&limit=3&before={last}"),
        )
        .await;
    assert_eq!(rest["activity"].as_array().unwrap().len(), 1);
    let (_, without) = w.call("GET", "/api/activity").await;
    assert_eq!(without["activity"], json!([]));

    // No setting removes them early.
    let conn = w.app.db.lock();
    conn.execute(
        "INSERT INTO pot_settings(owner_user,activity_retention_days) VALUES(?1,7)
         ON CONFLICT(owner_user) DO UPDATE SET activity_retention_days=7",
        [USER],
    )
    .unwrap();
    assert_eq!(
        super::sweep_records(&conn, now_ms() + 89 * DAY_MS).unwrap(),
        0
    );
    assert_eq!(
        super::sweep_records(&conn, now_ms() + 91 * DAY_MS).unwrap(),
        4
    );
}

#[test]
fn a_taken_name_gets_the_first_free_number() {
    let taken: Vec<String> = ["Nova", "nova 2"].map(str::to_owned).to_vec();
    assert_eq!(super::free_name(&taken, "Ada", 40), "Ada");
    assert_eq!(super::free_name(&taken, "NOVA", 40), "NOVA 3");
    let long = "x".repeat(40);
    let numbered = super::free_name(std::slice::from_ref(&long), &long, 40);
    assert_eq!(numbered, format!("{} 2", "x".repeat(38)));
}
