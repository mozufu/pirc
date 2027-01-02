use std::path::{Path, PathBuf};

use pirc_config::{Env, NodeConfig};
use pirc_protocol::mode::{ModeId, default_work};
use pirc_protocol::{HttpMethod, NodeHttpResponse, NodeRole};
use serde_json::{Value, json};

use crate::archive::tests::{add_session, add_workspace, env_for, request};
use crate::services::{Node, Services};
use crate::store::{RunnerState, Store};

struct Host {
    _dir: tempfile::TempDir,
    root: PathBuf,
    env: Env,
    node: Node,
}

async fn start(env: &Env) -> Node {
    let config = NodeConfig::load(env, NodeRole::Node).unwrap();
    let node = Services::start(config, env.clone()).await.unwrap();
    node.replace_modes(vec![default_work()]).await;
    node
}

impl Host {
    async fn new(configured: impl Fn(&Path) -> Value) -> Self {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let env = env_for(&root, &configured(&root).to_string());
        let node = start(&env).await;
        Self {
            _dir: dir,
            root,
            env,
            node,
        }
    }

    async fn empty() -> Self {
        Self::new(|_| json!([])).await
    }

    fn folder(&self, name: &str) -> PathBuf {
        let path = self.root.join("home").join(name);
        std::fs::create_dir_all(&path).unwrap();
        path
    }

    /// A workspace `id` with a conversation of alice, and the conversation.
    fn workspace(&self, id: &str) -> String {
        add_workspace(&self.node.db, id, &self.folder(id), "directory");
        add_session(
            &self.node.db,
            id,
            &self.node.config.sessions_dir.join(format!("{id}-session")),
        )
    }

    fn sql(&self, sql: &str) {
        self.node.db.lock().execute(sql, []).unwrap();
    }

    async fn call(&self, method: HttpMethod, url: &str, body: Option<Value>) -> NodeHttpResponse {
        self.node
            .router
            .handle(&self.node, request(method, url, body))
            .await
    }

    async fn archive(&self, id: &str) -> NodeHttpResponse {
        let url = format!("/api/workspaces/{id}/archive");
        self.call(HttpMethod::Post, &url, Some(json!({}))).await
    }

    async fn refused(&self, id: &str) -> (u16, String) {
        let answer = self.archive(id).await;
        let code = answer
            .body
            .as_ref()
            .and_then(|body| body["error"]["code"].as_str())
            .unwrap_or("no code")
            .to_owned();
        assert!(!self.node.archive().contains_id(id), "{id}");
        (answer.status, code)
    }

    async fn add(&self, path: &Path, name: &str) -> NodeHttpResponse {
        let body = json!({ "path": path, "displayName": name, "restoreExisting": true });
        self.call(HttpMethod::Post, "/api/workspaces", Some(body))
            .await
    }

    async fn announced(&self) -> Vec<String> {
        let mut ids: Vec<_> = crate::link::registration(&self.node)
            .await
            .workspaces
            .into_iter()
            .map(|workspace| workspace.id)
            .filter(|id| !crate::standalone::is(id))
            .collect();
        ids.sort();
        ids
    }
}

fn done(answer: &NodeHttpResponse) -> bool {
    assert_eq!(answer.status, 200, "{:?}", answer.body);
    answer.body.as_ref().unwrap()["archived"]
        .as_bool()
        .expect("whether it was archived")
}

#[tokio::test]
async fn a_removed_workspace_is_archived_while_the_node_runs_and_again_changes_nothing() {
    let host = Host::empty().await;
    let session = host.workspace("repo");
    host.workspace("other");
    let kept = host.folder("repo").join("keep.txt");
    std::fs::write(&kept, "mine").unwrap();
    assert_eq!(host.announced().await, ["other", "repo"]);

    assert!(done(&host.archive("repo").await));
    assert!(done(&host.archive("repo").await));

    assert_eq!(host.announced().await, ["other"]);
    assert_eq!(std::fs::read_to_string(&kept).unwrap(), "mine");
    {
        let db = host.node.db.lock();
        assert!(db.find_workspace("repo").unwrap().is_some());
        assert_eq!(db.get_session(&session).unwrap().workspace_id, "repo");
    }
    // Nothing reaches it until it is added again.
    for url in [
        "/api/workspaces/repo/project-config".to_owned(),
        format!("/api/sessions/{session}/control"),
    ] {
        let answer = host.call(HttpMethod::Get, &url, None).await;
        assert_eq!(
            answer.body.unwrap()["error"]["code"],
            "workspace_archived",
            "{url}"
        );
    }
    // The command, run after the node stopped, sees the same list.
    host.node.close().await;
    let listed = crate::archive::execute(&host.env, &[]).unwrap();
    assert!(listed.contains("Archived workspaces (1)"), "{listed}");
}

#[tokio::test(start_paused = true)]
async fn what_still_runs_is_named_and_keeps_the_workspace() {
    let host = Host::empty().await;
    let session = host.workspace("repo");
    let conversation = (409, "workspace_conversation_running".to_owned());

    for status in ["queued", "running", "waiting_input", "stopping"] {
        host.sql(&format!(
            "INSERT INTO runs(id,session_id,status,created_at) VALUES('run','{session}','{status}',0)"
        ));
        assert_eq!(host.refused("repo").await, conversation, "{status}");
        host.sql("DELETE FROM runs");
    }
    host.node
        .db
        .lock()
        .set_runner_state(&session, RunnerState::Starting)
        .unwrap();
    assert_eq!(host.refused("repo").await, conversation);
    host.node
        .db
        .lock()
        .set_runner_state(&session, RunnerState::Ready)
        .unwrap();
    host.sql(&format!(
        "INSERT INTO commands(id,session_id,payload_hash,payload_json,status,created_at,updated_at)
         VALUES('c1','{session}','h','{{}}','received',0,0)"
    ));
    assert_eq!(host.refused("repo").await, conversation);
    host.sql("DELETE FROM commands");
    host.sql(&format!(
        "INSERT INTO interactions(id,rpc_id,session_id,runner_epoch,kind,status,request_json,expires_at,created_at)
         VALUES('i1','r1','{session}',0,'ask','pending','{{}}',0,0)"
    ));
    assert_eq!(host.refused("repo").await, conversation);
    host.sql("DELETE FROM interactions");
    let folder = host.folder("repo");
    host.node.writes.acquire(&session, &folder);
    assert_eq!(host.refused("repo").await, conversation);
    host.node.writes.release(&session);

    host.sql(&format!(
        "INSERT INTO host_command_runs(id,session_id,workspace_id,runner_epoch,incarnation,request_id,state,created_at,updated_at)
         VALUES('h1','{session}','repo',0,'before','request','running',1,1)"
    ));
    assert_eq!(
        host.refused("repo").await,
        (409, "workspace_command_running".to_owned())
    );
    host.sql("UPDATE host_command_runs SET state='settled'");
    // A process of an agent that is gone may still be ending.
    host.sql(&format!(
        "INSERT INTO sandbox_launches(launch_id,session_id,workspace_id,runner_epoch,incarnation,state,created_at,updated_at,guard_state,resource_kind)
         VALUES('l1','{session}','repo',0,'before','running',1,1,'released','agent')"
    ));
    assert_eq!(
        host.refused("repo").await,
        (409, "workspace_command_running".to_owned())
    );
    host.sql("UPDATE sandbox_launches SET state='terminated',identity_json='{}'");

    host.sql(
        "INSERT INTO session_creations(owner_user,operation_id,workspace_id,submission_hash,session_id,state,created_at)
         VALUES('alice','op1','repo','h','s1','reserved',0)",
    );
    assert_eq!(
        host.refused("repo").await,
        (409, "workspace_changing".to_owned())
    );
    host.sql("DELETE FROM session_creations");

    assert!(done(&host.archive("repo").await));
}

#[tokio::test]
async fn an_open_terminal_keeps_the_workspace() {
    let host = Host::empty().await;
    let session = host.workspace("repo");
    host.sql(&format!(
        "INSERT INTO terminal_runs(id,session_id,workspace_id,incarnation,cwd,state,created_at,updated_at)
         VALUES('t1','{session}','repo','now','/','running',1,1)"
    ));
    assert_eq!(
        host.refused("repo").await,
        (409, "workspace_terminal_running".to_owned())
    );
}

#[tokio::test]
async fn other_users_missing_and_configured_workspaces_are_refused() {
    let host = Host::new(|root| {
        let path = root.join("home/configured");
        std::fs::create_dir_all(&path).unwrap();
        json!([{ "id": "configured", "path": path }])
    })
    .await;
    assert_eq!(
        host.refused("configured").await,
        (409, "workspace_configured".to_owned())
    );
    assert_eq!(host.refused("missing").await.0, 404);
    assert_eq!(
        host.refused(pirc_config::STANDALONE_WORKSPACE_ID).await.0,
        400
    );
    let session = host.workspace("repo");
    host.sql(&format!(
        "UPDATE sessions SET owner_user='bob' WHERE id='{session}'"
    ));
    assert_eq!(host.refused("repo").await, (403, "forbidden".to_owned()));
}

#[tokio::test]
async fn managed_and_recovery_workspaces_are_left_as_they_are() {
    let host = Host::empty().await;
    host.workspace("recovery_1");
    let inside = host.node.config.state_dir.join("inside");
    std::fs::create_dir_all(&inside).unwrap();
    add_workspace(&host.node.db, "system", &inside, "directory");
    for id in ["recovery_1", "system"] {
        assert!(!done(&host.archive(id).await), "{id}");
        assert!(!host.node.archive().contains_id(id), "{id}");
    }
    assert_eq!(host.announced().await, ["recovery_1", "system"]);
}

#[tokio::test]
async fn a_restart_in_the_middle_ends_archived() {
    let mut host = Host::empty().await;
    let session = host.workspace("repo");
    assert!(done(&host.archive("repo").await));
    // The node died before it answered, and left a run open.
    host.sql(&format!(
        "INSERT INTO runs(id,session_id,status,created_at) VALUES('run','{session}','running',0)"
    ));
    host.node.close().await;
    host.node = start(&host.env).await;
    assert!(host.node.archive().contains_id("repo"));
    assert!(done(&host.archive("repo").await));
    assert!(host.announced().await.is_empty());
}

#[tokio::test]
async fn adding_the_folder_again_brings_the_same_workspace_back() {
    let mut host = Host::empty().await;
    let session = host.workspace("repo");
    host.sql(r#"UPDATE workspaces SET defaults_json='{"model":"a/b"}' WHERE id='repo'"#);
    assert!(done(&host.archive("repo").await));

    // Only when it is asked for: this is how a folder is added anew.
    let folder = host.folder("repo");
    let body = json!({ "path": folder, "displayName": "New" });
    let answer = host
        .call(HttpMethod::Post, "/api/workspaces", Some(body))
        .await;
    assert_eq!(answer.body.unwrap()["error"]["code"], "workspace_archived");

    let answer = host.add(&folder, "New").await;
    assert_eq!(answer.status, 201, "{:?}", answer.body);
    let back = &answer.body.unwrap()["workspace"];
    assert_eq!(back["id"], "repo");
    assert_eq!(back["displayName"], "repo");
    assert_eq!(host.announced().await, ["repo"]);
    let url = format!("/api/sessions/{session}/control");
    assert_eq!(host.call(HttpMethod::Get, &url, None).await.status, 200);
    let kept: String = host
        .node
        .db
        .lock()
        .query_row(
            "SELECT defaults_json FROM workspaces WHERE id='repo'",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(kept, r#"{"model":"a/b"}"#);

    host.node.close().await;
    host.node = start(&host.env).await;
    assert_eq!(host.announced().await, ["repo"]);
}

fn fill(host: &Host, count: usize) {
    let db = host.node.db.lock();
    for index in 0..count {
        db.add_workspace(
            &format!("full{index}"),
            "node-a",
            "Full",
            &format!("/elsewhere/{index}"),
            ModeId::new("directory").unwrap(),
        )
        .unwrap();
    }
}

#[tokio::test]
async fn a_full_node_says_so_and_leaves_the_workspace_archived() {
    let host = Host::empty().await;
    host.workspace("repo");
    assert!(done(&host.archive("repo").await));
    fill(&host, crate::link::MAX_WORKSPACES);
    let list = host
        .node
        .config
        .state_dir
        .join(crate::archive::ARCHIVE_FILE);
    let before = std::fs::read(&list).unwrap();

    let answer = host.add(&host.folder("repo"), "repo").await;
    assert_eq!(answer.status, 409);
    assert_eq!(answer.body.unwrap()["error"]["code"], "limit_reached");
    assert!(host.node.archive().contains_id("repo"));
    assert_eq!(std::fs::read(&list).unwrap(), before);

    // One place is enough.
    assert!(done(&host.archive("full0").await));
    assert_eq!(host.add(&host.folder("repo"), "repo").await.status, 201);
}

#[tokio::test]
async fn more_workspaces_than_the_limit_come_and_go_one_after_another() {
    let host = Host::empty().await;
    fill(&host, crate::link::MAX_WORKSPACES - 1);
    for index in 0..crate::link::MAX_WORKSPACES + 5 {
        let answer = host
            .add(&host.folder(&format!("project{index}")), "Project")
            .await;
        assert_eq!(answer.status, 201, "{index}: {:?}", answer.body);
        let id = answer.body.unwrap()["workspace"]["id"]
            .as_str()
            .unwrap()
            .to_owned();
        assert!(done(&host.archive(&id).await), "{index}");
    }
    assert_eq!(
        host.announced().await.len(),
        crate::link::MAX_WORKSPACES - 1
    );
}

#[tokio::test]
async fn a_conversation_the_user_deleted_goes_from_an_archived_workspace_too() {
    let host = Host::empty().await;
    let session = host.workspace("repo");
    let files = host.node.config.sessions_dir.join("repo-session");
    assert!(files.exists());
    assert!(done(&host.archive("repo").await));
    let halt = format!("/api/sessions/{session}/halt");
    assert_eq!(
        host.call(HttpMethod::Post, &halt, Some(json!({})))
            .await
            .status,
        200
    );
    let url = format!("/api/sessions/{session}");
    assert_eq!(host.call(HttpMethod::Delete, &url, None).await.status, 204);
    assert!(!files.exists());
    assert!(host.node.archive().contains_id("repo"));
}
