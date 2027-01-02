use super::*;
use crate::app::tests::workspace_test_node;
use crate::router::Body;
use std::os::unix::fs::{PermissionsExt as _, symlink};

fn asks(query: &[(&str, &str)]) -> Request {
    Request {
        method: pirc_protocol::HttpMethod::Get,
        path: "/api/host-folders".into(),
        query: query
            .iter()
            .map(|(key, value)| ((*key).to_owned(), (*value).to_owned()))
            .collect(),
        params: Vec::new(),
        user: "test-user".into(),
        body: Body::None,
    }
}

async fn shown(node: &Node, query: &[(&str, &str)]) -> ApiResult<Value> {
    get(node.clone(), asks(query))
        .await
        .map(|response| response.body.unwrap())
}

fn names(body: &Value) -> Vec<&str> {
    body["folders"]
        .as_array()
        .unwrap()
        .iter()
        .map(|folder| folder["name"].as_str().unwrap())
        .collect()
}

async fn adds(node: &Node, parent: &str, name: &str) -> ApiResult<Response> {
    let mut request = asks(&[]);
    request.body = Body::Json(json!({ "parent": parent, "name": name }));
    create(node.clone(), request).await
}

#[tokio::test]
async fn folders_are_listed_one_level_at_a_time_and_files_never() {
    let (dir, node) = workspace_test_node().await;
    let home = dir.path().canonicalize().unwrap();
    for path in ["code/app/src", "code/Zoo", "code/été", "code/.cache"] {
        std::fs::create_dir_all(home.join(path)).unwrap();
    }
    std::fs::write(home.join("code/notes.txt"), "x").unwrap();

    let top = shown(&node, &[]).await.unwrap();
    assert_eq!(top["display"], "~");
    assert_eq!(top["path"], json!(home));
    assert!(top.get("parent").is_none());
    // The home folder itself is no project.
    assert_eq!(top["takesProject"], false);
    assert!(names(&top).contains(&"code"));
    // pirc's own folders lie here in this test, and are not named.
    assert!(!names(&top).contains(&"state"));
    assert!(!names(&top).contains(&"config"));

    let code = shown(&node, &[("path", "~/code")]).await.unwrap();
    assert_eq!(names(&code), ["app", "Zoo", "été"]);
    assert_eq!(code["display"], "~/code");
    assert_eq!(code["parent"], json!(home));
    assert_eq!(code["takesProject"], true);
    let hidden = shown(&node, &[("path", "~/code"), ("hidden", "1")])
        .await
        .unwrap();
    assert_eq!(names(&hidden), [".cache", "app", "Zoo", "été"]);
    let found = shown(&node, &[("path", "~/code"), ("search", "ZO")])
        .await
        .unwrap();
    assert_eq!(names(&found), ["Zoo"]);

    let missing = shown(&node, &[("path", "~/code/none")]).await.unwrap_err();
    assert_eq!(missing.code, "folder_not_found");
    let file = shown(&node, &[("path", "~/code/notes.txt")])
        .await
        .unwrap_err();
    assert_eq!(file.code, "folder_not_found");
    for query in [
        ("path", "code"),
        ("path", ""),
        ("hidden", "yes"),
        ("path", "~/a\0"),
    ] {
        assert_eq!(shown(&node, &[query]).await.unwrap_err().status, 400);
    }
    node.close().await;
}

#[tokio::test]
async fn nothing_outside_the_home_folder_is_shown() {
    let (dir, node) = workspace_test_node().await;
    let home = dir.path().canonicalize().unwrap();
    let outside = tempfile::tempdir_in("/tmp").unwrap();
    let outside = outside.path().canonicalize().unwrap();
    std::fs::create_dir_all(outside.join("secret")).unwrap();
    std::fs::create_dir_all(home.join("code/app")).unwrap();
    symlink(&outside, home.join("code/out")).unwrap();
    symlink(home.join("code/app"), home.join("code/in")).unwrap();
    symlink(home.join("nowhere"), home.join("code/broken")).unwrap();
    symlink(home.join("code"), home.join("code/app/loop")).unwrap();

    for path in [
        outside.to_str().unwrap().to_owned(),
        "/".to_owned(),
        "~/..".to_owned(),
        "~/code/../..".to_owned(),
        "~/code/out".to_owned(),
        "~/code/out/secret".to_owned(),
    ] {
        let error = shown(&node, &[("path", &path)]).await.unwrap_err();
        assert_eq!(error.code, "folder_outside_home", "{path}");
        assert_eq!(
            adds(&node, &path, "new").await.unwrap_err().code,
            "folder_outside_home",
            "{path}"
        );
    }
    // A link is listed when it leads to a folder that can be chosen.
    let code = shown(&node, &[("path", "~/code")]).await.unwrap();
    assert_eq!(names(&code), ["app", "in"]);
    let linked = shown(&node, &[("path", "~/code/in")]).await.unwrap();
    assert_eq!(linked["display"], "~/code/app");
    assert_eq!(names(&linked), ["loop"]);
    node.close().await;
}

#[tokio::test]
async fn credentials_and_pircs_own_folders_are_never_named() {
    let (dir, node) = workspace_test_node().await;
    let home = dir.path().canonicalize().unwrap();
    for path in [".ssh/keys", ".config/gh", ".config/mine", "code"] {
        std::fs::create_dir_all(home.join(path)).unwrap();
    }
    symlink(home.join(".ssh"), home.join("code/keys")).unwrap();

    let top = shown(&node, &[("hidden", "1")]).await.unwrap();
    assert!(names(&top).contains(&".config"));
    assert!(!names(&top).contains(&".ssh"));
    let config = shown(&node, &[("path", "~/.config"), ("hidden", "1")])
        .await
        .unwrap();
    assert_eq!(names(&config), ["mine"]);
    // It holds a credential store: a project there could write to it.
    assert_eq!(config["takesProject"], false);
    let code = shown(&node, &[("path", "~/code")]).await.unwrap();
    assert!(names(&code).is_empty());
    for path in [
        "~/.ssh",
        "~/.ssh/keys",
        "~/code/keys",
        "~/state",
        "~/config",
    ] {
        let error = shown(&node, &[("path", path)]).await.unwrap_err();
        assert_eq!(error, missing(), "{path}");
        assert_eq!(adds(&node, path, "new").await.unwrap_err(), missing());
    }
    node.close().await;
}

#[tokio::test]
async fn ten_thousand_folders_come_in_pages() {
    let (dir, node) = workspace_test_node().await;
    let many = dir.path().canonicalize().unwrap().join("many");
    std::fs::create_dir(&many).unwrap();
    for index in 0..10_000 {
        std::fs::create_dir(many.join(format!("f{index:05}"))).unwrap();
    }
    let mut seen: Vec<String> = Vec::new();
    let mut after: Option<String> = None;
    loop {
        let mut query = vec![("path", "~/many")];
        if let Some(after) = &after {
            query.push(("after", after));
        }
        let page = shown(&node, &query).await.unwrap();
        assert!(names(&page).len() <= PAGE);
        assert!(page.get("cut").is_none());
        seen.extend(names(&page).into_iter().map(str::to_owned));
        match page["next"].as_str() {
            Some(next) => after = Some(next.to_owned()),
            None => break,
        }
    }
    let expected: Vec<String> = (0..10_000).map(|index| format!("f{index:05}")).collect();
    assert_eq!(seen, expected);
    let found = shown(&node, &[("path", "~/many"), ("search", "0999")])
        .await
        .unwrap();
    assert_eq!(names(&found).len(), 11);
    node.close().await;
}

#[tokio::test]
async fn a_new_folder_is_made_and_shown() {
    let (dir, node) = workspace_test_node().await;
    let home = dir.path().canonicalize().unwrap();
    let made = adds(&node, "~", " 我的 app ").await.unwrap();
    assert_eq!(made.status, 201);
    let body = made.body.unwrap();
    assert_eq!(body["display"], "~/我的 app");
    assert_eq!(body["takesProject"], true);
    assert!(home.join("我的 app").is_dir());
    assert_eq!(
        adds(&node, "~", "我的 app").await.unwrap_err().code,
        "folder_exists"
    );
    for name in ["", "  ", ".", "..", "a/b", "a\nb", &"x".repeat(256)] {
        let error = adds(&node, "~", name).await.unwrap_err();
        assert_eq!(error.code, "folder_name_invalid", "{name:?}");
    }
    assert_eq!(adds(&node, "~", ".ssh").await.unwrap_err().status, 403);
    assert!(!home.join(".ssh").exists());
    node.close().await;
}

#[tokio::test]
async fn a_folder_the_node_cannot_open_says_so() {
    let (dir, node) = workspace_test_node().await;
    let closed = dir.path().canonicalize().unwrap().join("closed");
    std::fs::create_dir(&closed).unwrap();
    std::fs::set_permissions(&closed, std::fs::Permissions::from_mode(0o000)).unwrap();
    // Root opens every folder.
    if std::fs::read_dir(&closed).is_err() {
        let error = shown(&node, &[("path", "~/closed")]).await.unwrap_err();
        assert_eq!(error.code, "folder_unreadable");
    }
    std::fs::set_permissions(&closed, std::fs::Permissions::from_mode(0o755)).unwrap();
    node.close().await;
}

#[test]
fn project_names_become_folder_names() {
    for (name, folder) in [
        ("app", "app"),
        ("My new  app", "My-new-app"),
        ("a/b\\c", "a-b-c"),
        ("../../etc", "etc"),
        (".hidden", "hidden"),
        ("...", "project"),
        ("/", "project"),
        ("v1.2.", "v1.2"),
        ("我的專案", "我的專案"),
        ("我的 專案／新", "我的-專案／新"),
        ("what? \"yes\"", "what-yes"),
        ("-rf", "rf"),
        ("line\nbreak", "line-break"),
    ] {
        assert_eq!(project_folder_name(name), folder, "{name:?}");
    }
    let long = project_folder_name(&"專".repeat(200));
    assert!(long.len() <= MAX_PROJECT_NAME_BYTES);
    assert!(long.chars().all(|c| c == '專'));
}
