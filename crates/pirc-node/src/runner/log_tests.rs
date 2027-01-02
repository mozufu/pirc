//! What the node logs about an agent: the events, and nothing of what they
//! carry.
use super::*;
use crate::workspace_memory::tests::Fixture;

const MARKER: &str = "MARKER-node-private-words";
const KEY: &str = "sk-nodeabcdefghijklmnopqrstuvwxyz0123";

fn runner(f: &Fixture) -> Arc<Runner> {
    let row = f.node.db.lock().get_session(&f.current).unwrap();
    let (stdin, _lines) = mpsc::unbounded_channel();
    Arc::new(Runner {
        node: Arc::downgrade(&f.node),
        session_id: row.id.clone(),
        workspace: f.node.db.lock().session_workspace(&row).unwrap(),
        mode: f.mode.clone(),
        epoch: row.runner_epoch,
        pid: None,
        prepared: Prepared::new(
            PathBuf::new(),
            vec![],
            vec![],
            pirc_policy::session::SessionPolicy::default(),
            vec![],
            None,
            || {},
        ),
        persistence: None,
        inference: None,
        launch: None,
        stdin,
        inner: Mutex::default(),
        view: Mutex::default(),
        reaped: AtomicBool::new(true),
        ended: AtomicBool::new(false),
        exited: watch::channel(false).0,
        life: Default::default(),
    })
}

fn event(runner: &Runner, message: Value) {
    let message = message.as_object().unwrap().clone();
    let kind = message["type"].as_str().unwrap().to_owned();
    runner.trace_event(&kind, &message);
}

#[tokio::test]
async fn an_agents_lines_name_its_run_and_never_carry_content() {
    let f = Fixture::new().await;
    let runner = runner(&f);
    let secret = format!("{MARKER} {KEY}");
    let capture = crate::log::capture();
    runner.trace_run_started("run_log_events", Some("command_log_events"));
    event(
        &runner,
        json!({ "type": "message_end", "message": {
            "role": "assistant", "provider": "p", "model": "first", "stopReason": "error",
            "errorMessage": secret, "content": [{ "type": "text", "text": secret }] } }),
    );
    event(
        &runner,
        json!({ "type": "tool_execution_start", "toolName": "bash", "args": { "command": secret } }),
    );
    event(
        &runner,
        json!({ "type": "auto_retry_start", "attempt": 2, "delayMs": 100,
            "errorMessage": format!("Model request failed (HTTP 503) {secret}") }),
    );
    let notice = pirc_agent::fallback_notice::FallbackNotice {
        from: "p/first".into(),
        reason: secret.clone(),
        to: "q/second".into(),
    };
    event(
        &runner,
        json!({ "type": "extension_ui_request", "method": "notify", "message": notice.text() }),
    );
    event(
        &runner,
        json!({ "type": "compaction_start", "reason": "threshold" }),
    );
    event(
        &runner,
        json!({ "type": "compaction_end", "reason": "threshold",
            "result": { "tokensBefore": 1234, "summary": secret }, "errorMessage": secret }),
    );
    event(&runner, json!({ "type": "agent_error", "error": secret }));
    runner.trace_stderr(
        format!(
            "{secret}\nthread 'main' panicked at crates/pirc-agent/src/agent.rs:1:2:\n{secret}\n"
        )
        .as_bytes(),
    );
    runner.trace_run_settled("run_log_events", Some(&secret));
    runner.trace_process_exited(Some(101), None, false);

    let lines = capture.lines();
    let all = lines.join("\n");
    assert!(!all.contains(MARKER) && !all.contains(KEY), "{all}");
    let found: Vec<Value> = lines
        .iter()
        .map(|line| serde_json::from_str::<Value>(line).unwrap())
        .filter(|line| line["nodeSession"] == runner.session_id.as_str())
        .collect();
    let line = |event: &str| {
        found
            .iter()
            .find(|line| line["event"] == event)
            .unwrap_or_else(|| panic!("no {event} line"))
    };
    for event in [
        "run_started",
        "agent_retry",
        "model_fallback",
        "compaction_started",
        "compaction_ended",
        "agent_loop_error",
        "agent_panic",
        "run_ended",
    ] {
        assert_eq!(line(event)["run"], "run_log_events", "{event}");
        assert_eq!(line(event)["command"], "command_log_events", "{event}");
    }
    assert_eq!(line("agent_retry")["attempt"], 2);
    assert_eq!(line("agent_retry")["status"], 503);
    assert_eq!(line("agent_retry")["model"], "first");
    assert_eq!(line("model_fallback")["from"], "p/first");
    assert_eq!(line("model_fallback")["model"], "q/second");
    assert_eq!(line("compaction_ended")["tokensBefore"], 1234);
    assert_eq!(line("compaction_ended")["outcome"], "failed");
    assert_eq!(line("run_ended")["outcome"], "failed");
    assert_eq!(
        line("agent_panic")["at"],
        "crates/pirc-agent/src/agent.rs:1:2"
    );
    let exited = line("agent_process_exited");
    assert_eq!(exited["level"], 50);
    assert_eq!(exited["exitCode"], 101);
    assert_eq!(exited["requested"], false);
    assert_eq!(
        exited["stderr"],
        json!([
            "panicked at crates/pirc-agent/src/agent.rs:1:2",
            "2 other lines left out"
        ])
    );
}
