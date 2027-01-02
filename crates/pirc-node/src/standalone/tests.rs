use super::*;
use crate::app::tests::{start_workspace_node, workspace_test_node};
use crate::router::Body;
use pirc_protocol::HttpMethod;
use std::os::unix::fs::PermissionsExt as _;

fn asks(params: &[(&str, &str)], body: Body) -> Request {
    Request {
        method: HttpMethod::Post,
        path: String::new(),
        query: Vec::new(),
        params: params
            .iter()
            .map(|(key, value)| ((*key).to_owned(), (*value).to_owned()))
            .collect(),
        user: "test-user".into(),
        body,
    }
}

/// The first message of a new conversation: its id.
async fn starts(node: &Node, operation: &str) -> ApiResult<String> {
    let body = json!({
        "operationId": operation,
        "workspaceId": STANDALONE_WORKSPACE_ID,
        "submissionHash": "a".repeat(64),
    });
    let answer =
        crate::session_creation::prepare(node.clone(), asks(&[], Body::Json(body))).await?;
    Ok(answer.body.unwrap()["creation"]["sessionId"]
        .as_str()
        .unwrap()
        .to_owned())
}

fn workspace(node: &Node, session: &str) -> Workspace {
    let db = node.db.lock();
    db.session_workspace(&db.get_session(session).unwrap())
        .unwrap()
}

fn works_in(node: &Node, session: &str) -> ApiResult<PathBuf> {
    let workspace = workspace(node, session);
    let mode = node.workspace_mode(&workspace)?;
    crate::chat::session_root(&workspace, session, &mode)
}

fn sessions(node: &Node) -> usize {
    node.db
        .lock()
        .workspace_sessions(STANDALONE_WORKSPACE_ID)
        .unwrap()
        .len()
}

async fn puts_place(node: &Node, path: Value) -> ApiResult<Value> {
    set_place(node.clone(), asks(&[], Body::Json(json!({ "path": path }))))
        .await
        .map(|answer| answer.body.unwrap())
}

#[tokio::test]
async fn each_conversation_gets_a_folder_with_its_first_message() {
    let (dir, node) = workspace_test_node().await;
    let home = dir.path().canonicalize().unwrap();
    let registered = crate::link::registration(&node).await.workspaces;
    assert_eq!(registered.len(), 1);
    assert_eq!(registered[0].id, STANDALONE_WORKSPACE_ID);
    assert_eq!(registered[0].ledger_key, None);
    assert_eq!(registered[0].repo, None);
    // Offering it makes nothing on the host.
    assert!(!home.join("pirc").exists());
    assert!(!node.config.state_dir.join(STANDALONE_WORKSPACE_ID).exists());

    let first = starts(&node, "one").await.unwrap();
    let second = starts(&node, "two").await.unwrap();
    let (a, b) = (
        works_in(&node, &first).unwrap(),
        works_in(&node, &second).unwrap(),
    );
    assert_ne!(a, b);
    for (folder, session) in [(&a, &first), (&b, &second)] {
        assert_eq!(folder.parent().unwrap(), home.join("pirc/work"));
        let name = folder.file_name().unwrap().to_str().unwrap();
        let (date, id) = name.rsplit_once('-').unwrap();
        assert_eq!(date.len(), "2027-01-02".len());
        assert!(session.contains(id) && id.len() == 8, "{name}");
        assert_eq!(std::fs::read_dir(folder).unwrap().count(), 0);
        let mode = folder.metadata().unwrap().permissions().mode();
        assert_eq!(mode & 0o777, 0o700);
    }
    // Asked again, the same message makes no second folder.
    assert_eq!(starts(&node, "one").await.unwrap(), first);
    assert_eq!(
        std::fs::read_dir(home.join("pirc/work")).unwrap().count(),
        2
    );

    // However many there are, they take one place.
    assert_eq!(node.db.lock().list_workspaces().unwrap().len(), 1);
    let mode = node.workspace_mode(&workspace(&node, &first)).unwrap();
    assert!(!mode.project_config && !mode.workspace_memory && !mode.recap);
    assert!(mode.repository);
    node.close().await;
}

#[tokio::test]
async fn a_folder_that_cannot_be_made_leaves_no_conversation() {
    let (dir, node) = workspace_test_node().await;
    let home = dir.path().canonicalize().unwrap();
    std::fs::write(home.join("pirc"), "a file is in the way").unwrap();
    assert!(starts(&node, "one").await.is_err());
    assert_eq!(sessions(&node), 0);
    // The same message goes through once there is room.
    std::fs::remove_file(home.join("pirc")).unwrap();
    let session = starts(&node, "one").await.unwrap();
    assert!(works_in(&node, &session).unwrap().is_dir());
    node.close().await;

    let full = unavailable(&std::io::Error::from(ErrorKind::StorageFull));
    assert_eq!(full.status, 507);
    assert_eq!(full.code, "host_disk_full");
    let other = unavailable(&std::io::Error::from(ErrorKind::PermissionDenied));
    assert_eq!(other.code, "work_folder_unavailable");
}

#[tokio::test]
async fn a_cut_attempt_is_continued_in_the_folder_it_made() {
    let dir = tempfile::tempdir().unwrap();
    let folder = dir.path().join("2027-01-02-1a2b3c4d");
    make(&folder).unwrap();
    make(&folder).unwrap();
    std::fs::write(folder.join("of the user"), "x").unwrap();
    assert!(make(&folder).is_err());
    assert_eq!(
        folder_name("session_1a2b3c4d-5e6f-4000-8000-000000000000", 0).len(),
        "1970-01-01-1a2b3c4d".len()
    );
}

#[tokio::test]
async fn a_folder_removed_by_hand_is_only_made_again_when_asked() {
    let (_dir, node) = workspace_test_node().await;
    let session = starts(&node, "one").await.unwrap();
    let folder = works_in(&node, &session).unwrap();
    std::fs::write(folder.join("result.txt"), "x").unwrap();
    let told = async || {
        let request = asks(&[("id", &session)], Body::None);
        let shown = crate::app::snapshot(node.clone(), request).await.unwrap();
        shown.body.unwrap().get("workFolderMissing").cloned()
    };
    assert_eq!(told().await, None);
    std::fs::remove_dir_all(&folder).unwrap();
    let name = folder.file_name().unwrap().to_string_lossy();
    assert_eq!(told().await, Some(json!(format!("~/pirc/work/{name}"))));

    assert_eq!(
        works_in(&node, &session).unwrap_err().code,
        "work_folder_missing"
    );
    let started = node.runners.ensure_for_test(&session).await;
    assert_eq!(started.err().unwrap().code, "work_folder_missing");
    assert!(!folder.exists());

    let again = || {
        restore(
            node.clone(),
            asks(&[("id", &session)], Body::Json(json!({}))),
        )
    };
    assert_eq!(again().await.unwrap().status, 201);
    assert_eq!(told().await, None);
    assert_eq!(works_in(&node, &session).unwrap(), folder);
    assert_eq!(std::fs::read_dir(&folder).unwrap().count(), 0);
    // One that is there is left alone.
    std::fs::write(folder.join("new.txt"), "x").unwrap();
    assert_eq!(again().await.unwrap().status, 200);
    assert!(folder.join("new.txt").exists());

    // With its whole place gone, too.
    std::fs::remove_dir_all(folder.parent().unwrap().parent().unwrap()).unwrap();
    assert_eq!(again().await.unwrap().status, 201);
    assert!(folder.is_dir());
    node.close().await;
}

#[tokio::test]
async fn another_place_is_for_new_conversations() {
    let (dir, node) = workspace_test_node().await;
    let home = dir.path().canonicalize().unwrap();
    let old = starts(&node, "old").await.unwrap();
    let shown = place(node.clone(), asks(&[], Body::None)).await.unwrap();
    assert_eq!(
        shown.body.unwrap(),
        json!({
            "path": home.join("pirc/work"), "display": "~/pirc/work",
            "usual": true, "usualDisplay": "~/pirc/work", "missing": false,
        })
    );

    for (path, code) in [
        ("~", "folder_too_wide"),
        ("/", "folder_too_wide"),
        ("~/state", "folder_not_found"),
        ("~/none", "folder_not_found"),
        ("relative", "invalid_input"),
    ] {
        let error = puts_place(&node, json!(path)).await.unwrap_err();
        assert_eq!(error.code, code, "{path}");
    }
    let disk = home.join("disk/work");
    std::fs::create_dir_all(&disk).unwrap();
    let shown = puts_place(&node, json!("~/disk/work")).await.unwrap();
    assert_eq!(shown["display"], "~/disk/work");
    assert_eq!(shown["usual"], false);
    assert_eq!(std::fs::read_dir(&disk).unwrap().count(), 0);

    let new = starts(&node, "new").await.unwrap();
    assert_eq!(works_in(&node, &new).unwrap().parent().unwrap(), disk);
    assert_eq!(
        works_in(&node, &old).unwrap().parent().unwrap(),
        home.join("pirc/work")
    );

    // A disk that is not connected: nothing is made in its stead.
    std::fs::rename(home.join("disk"), home.join("away")).unwrap();
    let error = starts(&node, "later").await.unwrap_err();
    assert_eq!(error.code, "work_place_missing");
    assert!(!home.join("disk").exists());
    let shown = place(node.clone(), asks(&[], Body::None)).await.unwrap();
    assert_eq!(shown.body.unwrap()["missing"], true);

    puts_place(&node, Value::Null).await.unwrap();
    let back = starts(&node, "later").await.unwrap();
    assert_eq!(
        works_in(&node, &back).unwrap().parent().unwrap(),
        home.join("pirc/work")
    );
    node.close().await;
}

#[tokio::test]
async fn it_cannot_be_removed_or_moved_and_a_deleted_one_leaves_its_folder() {
    let (dir, node) = workspace_test_node().await;
    let session = starts(&node, "one").await.unwrap();
    let folder = works_in(&node, &session).unwrap();
    std::fs::write(folder.join("result.txt"), "x").unwrap();
    {
        let db = node.db.lock();
        db.begin_session_deletion(&session, "test-user").unwrap();
        db.finish_session_deletion(&session).unwrap();
        let left: i64 = db
            .query_row("SELECT COUNT(*) FROM standalone_folders", [], |row| {
                row.get(0)
            })
            .unwrap();
        assert_eq!(left, 0);
    }
    assert!(folder.join("result.txt").exists());
    node.close().await;

    // It is offered again after a restart, once.
    let node = start_workspace_node(dir.path(), false).await;
    assert_eq!(node.db.lock().list_workspaces().unwrap().len(), 1);
    node.close().await;
}

/// The user deletes `session` for good, with what is to happen to its
/// folder: the status and the error's code.
async fn deletes(node: &Node, session: &str, folder: &str) -> (u16, Value) {
    let answer = crate::router::Router::new(crate::app::routes(&node.config))
        .handle(
            node,
            pirc_protocol::NodeHttpRequest {
                method: HttpMethod::Delete,
                url: format!("/api/sessions/{session}?folder={folder}"),
                user: "test-user".into(),
                payload: None,
                body_base64: None,
                content_type: None,
            },
        )
        .await;
    let code = answer
        .body
        .and_then(|body| body.pointer("/error/code").cloned());
    (answer.status, code.unwrap_or_default())
}

#[tokio::test]
async fn its_folder_goes_with_a_final_deletion_only_when_that_is_asked_for() {
    let (dir, node) = workspace_test_node().await;
    let (kept, removed, linked) = (
        starts(&node, "one").await.unwrap(),
        starts(&node, "two").await.unwrap(),
        starts(&node, "three").await.unwrap(),
    );
    let folder = |session: &str| works_in(&node, session).unwrap();
    let (kept_folder, removed_folder, linked_folder) =
        (folder(&kept), folder(&removed), folder(&linked));
    for folder in [&kept_folder, &removed_folder] {
        std::fs::create_dir(folder.join("src")).unwrap();
        std::fs::write(folder.join("src/result.txt"), "x").unwrap();
    }
    assert_eq!(
        deletes(&node, &kept, "all").await,
        (400, json!("invalid_input"))
    );
    assert_eq!(deletes(&node, &kept, "keep").await.0, 204);
    assert_eq!(deletes(&node, &removed, "remove").await.0, 204);
    assert!(kept_folder.join("src/result.txt").exists());
    assert!(!removed_folder.exists());

    // What stands in the folder's place is not the folder.
    let other = dir.path().join("other");
    std::fs::create_dir(&other).unwrap();
    std::fs::write(other.join("mine.txt"), "x").unwrap();
    std::fs::remove_dir(&linked_folder).unwrap();
    std::os::unix::fs::symlink(&other, &linked_folder).unwrap();
    assert_eq!(deletes(&node, &linked, "remove").await.0, 204);
    assert!(other.join("mine.txt").exists());
    assert_eq!(sessions(&node), 0);
    node.close().await;
}

#[tokio::test]
async fn a_folder_that_cannot_be_removed_keeps_the_deletion_open() {
    let (_dir, node) = workspace_test_node().await;
    let session = starts(&node, "one").await.unwrap();
    let folder = works_in(&node, &session).unwrap();
    std::fs::create_dir(folder.join("locked")).unwrap();
    std::fs::write(folder.join("locked/file"), "x").unwrap();
    let mode = |mode| {
        std::fs::set_permissions(folder.join("locked"), std::fs::Permissions::from_mode(mode))
            .unwrap();
    };
    mode(0o500);
    // Root may remove it all the same.
    if std::fs::write(folder.join("locked/probe"), "x").is_err() {
        assert_eq!(
            deletes(&node, &session, "remove").await,
            (409, json!("work_folder_kept"))
        );
        assert_eq!(sessions(&node), 1);
    }
    mode(0o700);
    assert_eq!(deletes(&node, &session, "remove").await.0, 204);
    assert!(!folder.exists());
    node.close().await;
}
