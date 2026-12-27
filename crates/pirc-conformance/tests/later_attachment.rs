//! a file can be attached to a later message of a conversation, too.
//!
//! `docs/development/gateway-and-node.md`: an upload that is not an image "is copied into the
//! session's workspace (`.pirc/uploads/`) for the agent's file tools to read". By then the
//! conversation's agent runs, in a sandbox that keeps `<workspace>/.pirc` read-only for it.
//!
//! Real `pirc-gateway`, `pirc-node` and bubblewrap, with a scripted model.

mod node_sessions_support;

use std::process::Command;
use std::time::{Duration, Instant};

use node_sessions_support::Session;
use pirc_conformance::{Cluster, GatewayOptions, Reply, browser_headers};
use serde_json::{Value, json};

const CONTENT: &str = "the content of the attached file\n";

/// Sandboxes that are set up while another fixture stops can fail (see `checkpoints.rs`).
static NATIVE_FIXTURE: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

fn node_env() -> Vec<(&'static str, String)> {
    vec![("PIRC_SANDBOX_SRT", String::new())]
}

fn bubblewrap_works() -> bool {
    Command::new("bwrap")
        .args(["--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc"])
        .args(["--unshare-pid", "--", "sh", "-c", "true"])
        .output()
        .is_ok_and(|output| output.status.success())
}

async fn run_ended(session: &Session) -> Value {
    let deadline = Instant::now() + Duration::from_secs(40);
    loop {
        let run = session.snapshot().await.body["run"].clone();
        let live = matches!(
            run["status"].as_str(),
            None | Some("queued" | "running" | "waiting_input" | "stopping")
        );
        if !live {
            return run;
        }
        assert!(Instant::now() < deadline, "the run did not end: {run}");
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}

/// A conversation with one finished message, then a message with a text file. Returns the
/// answer to the second message and whether the agent could read the file.
async fn second_message_with_a_file(existing_directory: bool) -> (u16, Value, bool) {
    assert!(cfg!(target_os = "linux") && bubblewrap_works());
    let _guard = NATIVE_FIXTURE.lock().await;
    let cluster = Cluster::start_with(GatewayOptions {
        agent_core_only: true,
        node_env: node_env(),
        ..Default::default()
    })
    .await
    .expect("fixture binaries");
    let workspace = cluster.dir.path().join("workspace");
    if existing_directory {
        std::fs::create_dir(workspace.join(".pirc")).unwrap();
    }
    cluster.llm.push([
        Reply::Text("Hello.".into()),
        Reply::Tool {
            id: "t1".into(),
            name: "bash".into(),
            args: json!({ "command": "cat .pirc/uploads/*-notes.txt" }),
        },
        Reply::Text("Read.".into()),
    ]);
    let api = cluster.api();
    let (mut session, _) = Session::create(&api).await;
    session.acquire().await;
    let first = session
        .command(json!({ "type": "prompt", "message": "Hello" }))
        .await;
    assert_eq!(first.status, 202, "{}", first.body);
    assert_eq!(run_ended(&session).await["status"], "succeeded");
    let on_host = std::fs::symlink_metadata(workspace.join(".pirc"))
        .map(|meta| format!("{:?}, {} bytes", meta.file_type(), meta.len()));

    let upload = api
        .send_bytes(
            "POST",
            &format!("/api/sessions/{}/uploads?filename=notes.txt", session.id),
            &browser_headers(),
            Some("text/plain"),
            CONTENT.as_bytes().to_vec(),
        )
        .await;
    assert_eq!(upload.status, 201, "{}", upload.body);
    let second = session
        .command(json!({ "type": "prompt", "message": "Read the file",
            "uploadIds": [upload.body["upload"]["id"]] }))
        .await;
    if second.status == 202 {
        run_ended(&session).await;
    }
    let read = cluster.llm.requests().iter().any(|request| {
        request["messages"].as_array().is_some_and(|messages| {
            messages.iter().any(|message| {
                message["role"] == "tool" && message.to_string().contains(CONTENT.trim())
            })
        })
    });
    println!(
        "existing_directory={existing_directory} .pirc on the host after the first message: {on_host:?}; \
         second message: {} {} {}; the agent read the file: {read}",
        second.status, second.body["command"]["status"], second.body["command"]["error"]
    );
    (second.status, second.body, read)
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_text_file_is_accepted_after_the_first_message() {
    let (status, body, read) = second_message_with_a_file(false).await;
    assert!(status == 202 && read, "answered {status}: {body}");
}

/// The control: the same in a workspace that has a `.pirc` directory already.
#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_text_file_is_accepted_where_the_directory_exists() {
    let (status, body, read) = second_message_with_a_file(true).await;
    assert!(status == 202 && read, "answered {status}: {body}");
}
