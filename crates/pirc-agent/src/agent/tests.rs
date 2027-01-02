use super::*;

mod compaction_percent;

fn mode_agent(
    dir: &std::path::Path,
    mode: pirc_protocol::Mode,
    features: Value,
    allowed_tools: Option<Vec<String>>,
) -> Rc<Agent> {
    mode_agent_with_ui(dir, mode, features, allowed_tools).0
}

fn mode_agent_with_ui(
    dir: &std::path::Path,
    mode: pirc_protocol::Mode,
    features: Value,
    allowed_tools: Option<Vec<String>>,
) -> (Rc<Agent>, Rc<crate::tools::testing::TestUi>) {
    let ui = Rc::new(crate::tools::testing::TestUi::default());
    let mut config = crate::tools::testing::config(&dir.display().to_string(), features);
    config.mode = mode;
    config.role_dirs = crate::roles::role_dirs(&config.config_dir, &config.workspace);
    let store = SessionStore::open(dir.join("session"), &config.workspace).unwrap();
    let agent = Agent::new(AgentOptions {
        config,
        capabilities: Default::default(),
        role: None,
        store,
        emit: Rc::new(|_| {}),
        ui: ui.clone(),
        has_ui: false,
        tools: crate::tools::builtin_tools(),
        features: crate::features::builtin_features(),
        acquire_write: None,
        allowed_tools,
        stream_override: None,
    });
    (agent, ui)
}

#[test]
fn mode_configures_every_feature_without_removing_diagnostics() {
    for key in pirc_protocol::mode::FEATURE_NAMES {
        for mode_enabled in [false, true] {
            for explicit in [None, Some(true), Some(false)] {
                let dir = tempfile::tempdir().unwrap();
                let mut mode = pirc_protocol::mode::default_work();
                if mode_enabled {
                    mode.features_on.push((*key).into());
                } else {
                    mode.features_off.push((*key).into());
                }
                let mut features = json!({});
                if let Some(enabled) = explicit {
                    features[*key] = json!({"enabled":enabled});
                }
                let agent = mode_agent(dir.path(), mode, features, None);
                assert!(
                    agent.features.iter().any(|feature| {
                        crate::features::config_key(feature.name()) == Some(*key)
                    }),
                    "{key} must retain its diagnostics"
                );
                assert_eq!(
                    agent.config.features[*key]["enabled"],
                    json!(explicit.unwrap_or(mode_enabled)),
                    "{key}"
                );
            }
        }
    }
}

#[test]
fn mode_features_hide_default_off_tools_but_keep_management_commands() {
    let dir = tempfile::tempdir().unwrap();
    let mut mode = pirc_protocol::mode::default_work();
    mode.features_off = vec!["todo".into(), "background".into()];
    let agent = mode_agent(dir.path(), mode, json!({}), None);
    let commands = agent
        .features
        .iter()
        .flat_map(|feature| feature.commands())
        .map(|command| command.name.to_string())
        .collect::<Vec<_>>();
    assert!(commands.iter().any(|name| name == "todo"));
    assert!(commands.iter().any(|name| name == "bg"));
    assert!(agent.get_tool("todo").is_none());
    assert!(agent.get_tool("background_task").is_none());
}

#[test]
fn mode_tool_registry_matches_actual_registered_operation_names() {
    use crate::features::{
        assistant, browser, calendar, pot, sandbox, schedules, send_file, web_read, web_search,
    };
    let dir = tempfile::tempdir().unwrap();
    let agent = mode_agent(
        dir.path(),
        pirc_protocol::mode::default_work(),
        json!({}),
        None,
    );
    let mut names: std::collections::BTreeSet<String> = agent
        .available_tools()
        .iter()
        .map(|tool| tool.name().to_owned())
        .collect();
    names.extend(browser::registered_tool_names());
    names.extend(sandbox::registered_tool_names());
    names.extend(schedules::registered_tool_names());
    names.extend(send_file::registered_tool_names());
    names.extend(calendar::registered_tool_names());
    names.extend(web_search::registered_tool_names());
    names.extend(web_read::registered_tool_names());
    names.extend(pot::registered_tool_names());
    for name in [
        assistant::NOTE_TOOL,
        assistant::PROPOSE_TOOL,
        assistant::SEARCH_TOOL,
    ] {
        names.insert(name.to_owned());
    }
    let declared = pirc_protocol::mode::TOOL_NAMES
        .iter()
        .map(|name| (*name).to_owned())
        .collect();
    assert_eq!(names, declared);
}

#[test]
fn mode_tool_ceiling_survives_roles_cli_and_recorded_role_restoration() {
    let dir = tempfile::tempdir().unwrap();
    let mut mode = pirc_protocol::mode::default_work();
    mode.tools = Some(vec!["read".into()]);
    let agent = mode_agent(
        dir.path(),
        mode.clone(),
        json!({}),
        Some(vec!["read".into(), "write".into(), "ptc".into()]),
    );
    let roles = dir.path().join(".pirc/roles");
    std::fs::create_dir_all(&roles).unwrap();
    std::fs::write(
        roles.join("wide.md"),
        "---\ntools: [read, write, agent_spawn]\n---\n",
    )
    .unwrap();
    agent.set_role("wide").unwrap();
    assert_eq!(
        agent
            .available_tools()
            .iter()
            .map(|tool| tool.name())
            .collect::<Vec<_>>(),
        ["read"]
    );
    assert!(agent.get_tool("write").is_none());
    assert!(agent.get_tool("ptc").is_none());
    assert_eq!(
        agent
            .model_tool_list()
            .iter()
            .map(|tool| tool.name())
            .collect::<Vec<_>>(),
        ["ptc", "ptc_docs", "read"]
    );
    drop(agent);
    let restored = mode_agent(dir.path(), mode, json!({}), None);
    assert_eq!(
        restored
            .available_tools()
            .iter()
            .map(|tool| tool.name())
            .collect::<Vec<_>>(),
        ["read"]
    );
    assert_eq!(restored.role.borrow().as_ref().unwrap().name, "wide");
}

#[tokio::test]
async fn mode_denied_operations_cannot_execute_through_ptc() {
    let dir = tempfile::tempdir().unwrap();
    let mut mode = pirc_protocol::mode::default_work();
    mode.tools = Some(vec!["read".into()]);
    let agent = mode_agent(dir.path(), mode.clone(), json!({}), None);
    let outcome = agent
        .run_operation(
            "ptc-call",
            "write",
            json!({"path":"escaped.txt","content":"no"})
                .as_object()
                .unwrap()
                .clone(),
            &AbortSignal::never(),
            "op-denied",
            OperationOptions::default(),
        )
        .await;
    assert!(outcome.result.is_error);
    assert!(!dir.path().join("escaped.txt").exists());
    mode.tools = Some(Vec::new());
    let empty = mode_agent(dir.path(), mode, json!({}), None);
    assert!(empty.available_tools().is_empty());
    assert!(empty.model_tool_list().is_empty());
}

/// What the probe tools saw of the run's agent loop.
type Seen = Rc<RefCell<Vec<(String, Vec<(CallKey, WaitReason)>)>>>;

fn loop_waits(agent: &Weak<Agent>) -> Vec<(CallKey, WaitReason)> {
    let agent = agent.upgrade().unwrap();
    let run_loop = agent.run_loop.borrow();
    run_loop.as_ref().map(RunLoop::waiting).unwrap_or_default()
}

/// The first reply streams a text block and one `read` call, recording
/// the agent loop's partial after each delta; the second just ends.
struct Streamed {
    agent: RefCell<Weak<Agent>>,
    calls: Cell<usize>,
    partials: RefCell<Vec<Vec<AssistantContent>>>,
}

impl crate::stream::StreamFn for Streamed {
    fn stream<'a>(
        &'a self,
        request: StreamRequest,
        on_delta: &'a mut dyn FnMut(&pirc_protocol::AssistantDelta),
    ) -> LocalBoxFuture<'a, AssistantMessage> {
        Box::pin(async move {
            use pirc_protocol::AssistantDelta as D;
            self.calls.set(self.calls.get() + 1);
            let agent = self.agent.borrow().upgrade().unwrap();
            let mut reply = agent.empty_assistant();
            reply.provider = request.provider_name;
            reply.model = request.model.id;
            if self.calls.get() > 1 {
                reply.content = vec![AssistantContent::Text {
                    text: "Done.".to_owned(),
                    text_signature: None,
                }];
                return reply;
            }
            let probe = AssistantContent::ToolCall {
                id: "w1".to_owned(),
                name: "read".to_owned(),
                arguments: Map::new(),
                thought_signature: None,
            };
            for delta in [
                D::TextStart { content_index: 0 },
                D::TextDelta {
                    content_index: 0,
                    delta: "Check".to_owned(),
                },
                D::TextEnd {
                    content_index: 0,
                    content: "Checking".to_owned(),
                },
                D::ToolcallStart {
                    content_index: 1,
                    id: "w1".to_owned(),
                    tool_name: "read".to_owned(),
                },
                D::ToolcallEnd {
                    content_index: 1,
                    tool_call: probe.clone(),
                },
            ] {
                on_delta(&delta);
                let run_loop = agent.run_loop.borrow();
                let partial = run_loop.as_ref().and_then(RunLoop::partial);
                self.partials
                    .borrow_mut()
                    .push(partial.map(|p| p.content.clone()).unwrap_or_default());
            }
            reply.content = vec![
                AssistantContent::Text {
                    text: "Checking".to_owned(),
                    text_signature: None,
                },
                probe,
            ];
            reply.stop_reason = StopReason::ToolUse;
            reply
        })
    }
}

/// `read` (so the model calls it directly) opens dialogs and takes the
/// write lease; `grep` is run by it as a ptc operation from another task.
struct Probe {
    name: &'static str,
    agent: Rc<RefCell<Weak<Agent>>>,
    seen: Seen,
    parameters: Map<String, Value>,
}

impl Probe {
    fn look(&self, step: &str) {
        let waits = loop_waits(&self.agent.borrow());
        self.seen.borrow_mut().push((step.to_owned(), waits));
    }
}

impl Tool for Probe {
    fn name(&self) -> &str {
        self.name
    }
    fn description(&self) -> &str {
        "probe"
    }
    fn parameters(&self) -> &Map<String, Value> {
        &self.parameters
    }
    fn execute<'a>(
        &'a self,
        _args: Map<String, Value>,
        ctx: ToolContext,
    ) -> LocalBoxFuture<'a, Result<ToolResult, String>> {
        Box::pin(async move {
            if self.name == "grep" {
                let dialog = ctx
                    .ui
                    .confirm("Probe", "op dialog", DialogOptions::default());
                self.look("op dialog");
                dialog.await;
                return Ok(ToolResult::text("op"));
            }
            let dialog = ctx.ui.confirm("Probe", "dialog", DialogOptions::default());
            self.look("dialog");
            dialog.await;
            self.look("dialog answered");
            APPROVAL_GATE
                .scope((), async {
                    let dialog = ctx.ui.confirm("Probe", "approve", DialogOptions::default());
                    self.look("approval");
                    dialog.await;
                })
                .await;
            (ctx.acquire_write)(format!("{}/out.txt", ctx.cwd)).await?;
            self.look("lease acquired");
            let agent = self.agent.borrow().upgrade().unwrap();
            let signal = ctx.signal.clone();
            let operation = agent.clone();
            tokio::task::spawn_local(async move {
                operation
                    .run_operation(
                        "w1",
                        "grep",
                        Map::new(),
                        &signal,
                        "w1:op1",
                        OperationOptions::default(),
                    )
                    .await
            })
            .await
            .unwrap();
            // Work of no call (another task, no operation) waits for no call.
            let seen = self.seen.clone();
            let weak = Rc::downgrade(&agent);
            tokio::task::spawn_local(async move {
                let agent = weak.upgrade().unwrap();
                let dialog = agent
                    .ui
                    .confirm("Probe", "background", DialogOptions::default());
                seen.borrow_mut()
                    .push(("background dialog".to_owned(), loop_waits(&weak)));
                dialog.await;
            })
            .await
            .unwrap();
            Ok(ToolResult::text("probed"))
        })
    }
}

#[tokio::test]
async fn the_agent_loop_sees_block_snapshots_and_the_running_calls_waits() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.models = serde_json::from_value(json!({"providers":{"fake":{"api":"openai-completions","baseUrl":"https://example.test","models":[{"id":"main","contextWindow":8192,"maxTokens":512}]}},"defaultModel":{"provider":"fake","id":"main"}})).unwrap();
    let workspace = config.workspace.clone();
    let weak = Rc::new(RefCell::new(Weak::new()));
    let seen: Seen = Rc::default();
    let probe = |name| -> Rc<dyn Tool> {
        Rc::new(Probe {
            name,
            agent: weak.clone(),
            seen: seen.clone(),
            parameters: json!({ "type": "object" }).as_object().unwrap().clone(),
        })
    };
    let lease_agent = weak.clone();
    let lease_seen = seen.clone();
    let lease: AcquireWrite = Rc::new(move |root: String| {
        let waits = loop_waits(&lease_agent.borrow());
        lease_seen
            .borrow_mut()
            .push((format!("lease {root}"), waits));
        Box::pin(async { Ok(()) })
    });
    let stream = Rc::new(Streamed {
        agent: RefCell::new(Weak::new()),
        calls: Cell::new(0),
        partials: RefCell::new(Vec::new()),
    });
    let local = tokio::task::LocalSet::new();
    local
        .run_until(async {
            let agent = Agent::new(AgentOptions {
                store: SessionStore::open(dir.path().join("session"), &workspace).unwrap(),
                config,
                capabilities: Default::default(),
                role: None,
                emit: Rc::new(|_| {}),
                ui: Rc::new(crate::tools::testing::TestUi::default()),
                has_ui: false,
                tools: vec![probe("read"), probe("grep")],
                features: Vec::new(),
                acquire_write: Some(lease),
                allowed_tools: None,
                stream_override: Some(stream.clone()),
            });
            *weak.borrow_mut() = Rc::downgrade(&agent);
            *stream.agent.borrow_mut() = Rc::downgrade(&agent);
            agent.prompt("Probe".to_owned(), Vec::new()).unwrap();
            for _ in 0..500 {
                if !agent.running.get() {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
            assert!(!agent.running.get(), "the run did not end");
            assert!(agent.run_loop.borrow().is_none());
        })
        .await;

    let text = |text: &str| AssistantContent::Text {
        text: text.to_owned(),
        text_signature: None,
    };
    let started = AssistantContent::ToolCall {
        id: "w1".to_owned(),
        name: "read".to_owned(),
        arguments: Map::new(),
        thought_signature: None,
    };
    assert_eq!(
        *stream.partials.borrow(),
        [
            vec![text("")],
            vec![text("")],
            vec![text("Checking")],
            vec![text("Checking"), started.clone()],
            vec![text("Checking"), started],
        ]
    );
    assert_eq!(stream.calls.get(), 2);

    let seen = seen.borrow();
    let steps: Vec<&str> = seen.iter().map(|(step, _)| step.as_str()).collect();
    assert_eq!(
        steps,
        [
            "dialog",
            "dialog answered",
            "approval",
            &format!("lease {workspace}"),
            "lease acquired",
            "op dialog",
            "background dialog",
        ]
    );
    let key = seen[0].1[0].0;
    assert_eq!(key.index, 0);
    let reasons: Vec<Vec<(CallKey, WaitReason)>> = seen.iter().map(|(_, w)| w.clone()).collect();
    assert_eq!(
        reasons,
        [
            vec![(key, WaitReason::Other("dialog".to_owned()))],
            vec![],
            vec![(key, WaitReason::Approval)],
            vec![(
                key,
                WaitReason::Resource(format!("write lease: {workspace}"))
            )],
            vec![],
            vec![(key, WaitReason::Other("dialog".to_owned()))],
            vec![],
        ]
    );
}

enum ScriptedReply {
    Reply(Vec<AssistantContent>, StopReason),
    Failed(String),
    ErrorWithContent(Vec<AssistantContent>, String),
}

/// Steps, each with the agent loop's waits at that point.
type Looked = RefCell<Vec<(String, Vec<(CallKey, WaitReason)>)>>;

/// Each model call takes the next scripted reply, after recording the
/// request's messages and the agent loop's call outcomes at that point.
#[derive(Default)]
struct Scripted {
    agent: RefCell<Weak<Agent>>,
    replies: RefCell<std::collections::VecDeque<ScriptedReply>>,
    requests: RefCell<Vec<String>>,
    model_requests: RefCell<Vec<String>>,
    tool_statuses: RefCell<Vec<Vec<pirc_agent_loop::ToolStatus>>>,
}

impl crate::stream::StreamFn for Scripted {
    fn stream<'a>(
        &'a self,
        request: StreamRequest,
        _on_delta: &'a mut dyn FnMut(&pirc_protocol::AssistantDelta),
    ) -> LocalBoxFuture<'a, AssistantMessage> {
        Box::pin(async move {
            let agent = self.agent.borrow().upgrade().unwrap();
            self.requests
                .borrow_mut()
                .push(serde_json::to_string(&request.messages).unwrap());
            self.model_requests
                .borrow_mut()
                .push(format!("{}/{}", request.provider_name, request.model.id));
            let statuses = agent
                .run_loop
                .borrow()
                .as_ref()
                .map(RunLoop::tool_statuses)
                .unwrap_or_default();
            self.tool_statuses.borrow_mut().push(statuses);
            let scripted = self
                .replies
                .borrow_mut()
                .pop_front()
                .expect("a scripted reply");
            let mut reply = agent.empty_assistant();
            reply.provider = request.provider_name;
            reply.model = request.model.id;
            match scripted {
                ScriptedReply::Reply(content, stop) => {
                    reply.content = content;
                    reply.stop_reason = stop;
                }
                ScriptedReply::Failed(error) => {
                    reply.stop_reason = StopReason::Error;
                    reply.error_message = Some(error);
                }
                ScriptedReply::ErrorWithContent(content, error) => {
                    reply.content = content;
                    reply.stop_reason = StopReason::Error;
                    reply.error_message = Some(error);
                }
            }
            reply
        })
    }
}

/// Answers confirmations in order, recording each with the agent loop's
/// waits while it is open; records statuses and notices.
#[derive(Default)]
struct ScriptedUi {
    agent: RefCell<Weak<Agent>>,
    answers: RefCell<std::collections::VecDeque<Option<bool>>>,
    confirms: Looked,
    statuses: RefCell<Vec<(String, Option<String>)>>,
    notices: RefCell<Vec<String>>,
}

impl Ui for ScriptedUi {
    fn select<'a>(
        &'a self,
        _title: &'a str,
        _options: &'a [String],
        _opts: DialogOptions,
    ) -> LocalBoxFuture<'a, Option<String>> {
        Box::pin(async { None })
    }
    fn choose<'a>(
        &'a self,
        _title: &'a str,
        _options: &'a [Choice],
        _multiple: bool,
        _opts: DialogOptions,
    ) -> LocalBoxFuture<'a, Option<Vec<String>>> {
        Box::pin(async { None })
    }
    fn confirm<'a>(
        &'a self,
        title: &'a str,
        _message: &'a str,
        _opts: DialogOptions,
    ) -> LocalBoxFuture<'a, Option<bool>> {
        let waits = loop_waits(&self.agent.borrow());
        self.confirms.borrow_mut().push((title.to_owned(), waits));
        let answer = self.answers.borrow_mut().pop_front().flatten();
        Box::pin(async move { answer })
    }
    fn input<'a>(
        &'a self,
        _title: &'a str,
        _placeholder: Option<&'a str>,
        _opts: DialogOptions,
    ) -> LocalBoxFuture<'a, Option<String>> {
        Box::pin(async { None })
    }
    fn editor<'a>(
        &'a self,
        _title: &'a str,
        _prefill: Option<&'a str>,
        _opts: DialogOptions,
    ) -> LocalBoxFuture<'a, Option<String>> {
        Box::pin(async { None })
    }
    fn notify(&self, message: &str, _level: NotifyLevel) {
        self.notices.borrow_mut().push(message.to_owned());
    }
    fn set_status(&self, key: &str, text: Option<&str>) {
        self.statuses
            .borrow_mut()
            .push((key.to_owned(), text.map(str::to_owned)));
    }
    fn set_widget(&self, _key: &str, _lines: Option<&[String]>) {}
}

/// An agent on the fake model `stream`, with `ui`; the agent loop's
/// status when the run ends is put in `ended`.
struct ScriptedRun {
    ui: Rc<ScriptedUi>,
    has_ui: bool,
    tools: Vec<Rc<dyn Tool>>,
    features: Vec<Rc<dyn Feature>>,
    acquire_write: Option<AcquireWrite>,
    stream: Rc<Scripted>,
    ended: Rc<RefCell<Vec<pirc_agent_loop::Status>>>,
    /// The fake model's context window.
    context_window: u64,
    /// The fake provider's model ids; `main` is the default model.
    model_ids: Vec<String>,
}

impl ScriptedRun {
    fn new(replies: Vec<(Vec<AssistantContent>, StopReason)>) -> Self {
        Self::scripted(
            replies
                .into_iter()
                .map(|(content, stop)| ScriptedReply::Reply(content, stop))
                .collect(),
        )
    }

    fn scripted(replies: Vec<ScriptedReply>) -> Self {
        Self {
            ui: Rc::default(),
            has_ui: false,
            tools: Vec::new(),
            features: Vec::new(),
            acquire_write: None,
            stream: Rc::new(Scripted {
                replies: RefCell::new(replies.into()),
                ..Scripted::default()
            }),
            ended: Rc::default(),
            context_window: 8192,
            model_ids: vec!["main".to_owned()],
        }
    }

    fn with_models(mut self, ids: &[&str]) -> Self {
        self.model_ids = ids.iter().map(|id| (*id).to_owned()).collect();
        self
    }

    fn agent(&self, dir: &std::path::Path, config: AgentConfig) -> Rc<Agent> {
        self.agent_with_emitter(dir, config, None)
    }

    fn agent_with_emitter(
        &self,
        dir: &std::path::Path,
        mut config: AgentConfig,
        extra_emit: Option<crate::rpc::Write>,
    ) -> Rc<Agent> {
        let language = config.models.question_language;
        let models: Vec<Value> = self
            .model_ids
            .iter()
            .map(|id| json!({"id": id, "contextWindow": self.context_window, "maxTokens": 512}))
            .collect();
        let default_model = self.model_ids.first().map(String::as_str).unwrap_or("main");
        config.models = serde_json::from_value(json!({
            "providers": {"fake": {"api": "openai-completions",
                "baseUrl": "https://example.test", "models": models}},
            "defaultModel": {"provider": "fake", "id": default_model}
        }))
        .unwrap();
        config.models.question_language = language;
        let weak: Rc<RefCell<Weak<Agent>>> = Rc::default();
        let ended = self.ended.clone();
        let emitter = weak.clone();
        let emit: crate::rpc::Write = Rc::new(move |event: Value| {
            if event["type"] == "agent_end"
                && let Some(agent) = emitter.borrow().upgrade()
                && let Some(run_loop) = agent.run_loop.borrow().as_ref()
            {
                ended.borrow_mut().push(run_loop.status());
            }
            if let Some(emit) = &extra_emit {
                emit(event);
            }
        });
        let workspace = config.workspace.clone();
        let agent = Agent::new(AgentOptions {
            store: SessionStore::open(dir.join("session"), &workspace).unwrap(),
            config,
            capabilities: Default::default(),
            role: None,
            emit,
            ui: self.ui.clone(),
            has_ui: self.has_ui,
            tools: self.tools.clone(),
            features: self.features.clone(),
            acquire_write: self.acquire_write.clone(),
            allowed_tools: None,
            stream_override: Some(self.stream.clone()),
        });
        *weak.borrow_mut() = Rc::downgrade(&agent);
        *self.stream.agent.borrow_mut() = Rc::downgrade(&agent);
        *self.ui.agent.borrow_mut() = Rc::downgrade(&agent);
        agent
    }
}

/// Prompt, then wait (in tokio time, up to 200 s) for the run to end.
async fn run_prompt(agent: &Rc<Agent>, text: &str) {
    agent.prompt(text.to_owned(), Vec::new()).unwrap();
    for _ in 0..20_000 {
        if !agent.running.get() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    assert!(!agent.running.get(), "the run did not end");
    assert!(agent.run_loop.borrow().is_none());
}

/// Oversized image inputs and follow-ups are refused before they are recorded
/// or emitted, and the same agent keeps answering plain messages.
#[tokio::test]
async fn refuses_oversized_image_messages_before_recording_and_stays_usable() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.limits.rpc_max_line_bytes = 2048;
    let run = ScriptedRun::new(vec![(vec![reply_text("done")], StopReason::Stop)]);
    let events = Rc::new(RefCell::new(Vec::new()));
    let recorded = events.clone();
    let emit: crate::rpc::Write = Rc::new(move |event| recorded.borrow_mut().push(event));
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent_with_emitter(dir.path(), config, Some(emit));
            let image = || UserBlock::Image {
                data: "A".repeat(4096),
                mime_type: "image/png".to_owned(),
            };
            let error = agent
                .prompt("look at this".to_owned(), vec![image()])
                .unwrap_err();
            assert!(error.contains("too large"), "{error}");
            assert!(error.contains("2048 bytes"), "{error}");
            assert!(error.contains("PIRC_RPC_MAX_LINE_BYTES"), "{error}");
            assert!(agent.all_messages().is_empty());
            assert!(events.borrow().is_empty());
            for error in [
                agent.steer("look".to_owned(), vec![image()]).unwrap_err(),
                agent
                    .follow_up("look".to_owned(), vec![image()])
                    .unwrap_err(),
            ] {
                assert!(error.contains("too large"), "{error}");
                assert!(agent.all_messages().is_empty());
                assert!(events.borrow().is_empty());
            }
            run_prompt(&agent, "plain text").await;
            assert!(agent.all_messages().iter().any(|message| {
                matches!(message, Message::User { content: UserContent::Text(text), .. }
                    if text == "plain text")
            }));
        })
        .await;
}

/// A queued image steer or follow-up cannot wait for journal admission, so a
/// remote record over the persistence write limit is refused before queueing.
#[tokio::test]
async fn queued_image_steer_and_follow_up_preflight_the_remote_write_limit() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let run = ScriptedRun::new(vec![(vec![reply_text("done")], StopReason::Stop)]);
    let events = Rc::new(RefCell::new(Vec::new()));
    let recorded = events.clone();
    let emit: crate::rpc::Write = Rc::new(move |event| recorded.borrow_mut().push(event));
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent_with_emitter(dir.path(), config, Some(emit));
            let image = || UserBlock::Image {
                data: "A".repeat(6_666_668),
                mime_type: "image/png".to_owned(),
            };
            // Standalone/local storage keeps accepting it.
            assert!(
                agent
                    .check_user_message("look", &[image()], true, false)
                    .is_ok()
            );
            // A normal prompt still relies on admission waiting for the write.
            assert!(
                agent
                    .check_user_message("look", &[image()], false, true)
                    .is_ok()
            );
            for error in [
                agent
                    .steer_with("look".to_owned(), vec![image()], true)
                    .unwrap_err(),
                agent
                    .follow_up_with("look".to_owned(), vec![image()], true)
                    .unwrap_err(),
            ] {
                assert!(error.contains("session write limit"), "{error}");
                assert!(error.contains("6 MiB write limit"), "{error}");
            }
            assert!(!agent.running.get());
            assert!(agent.all_messages().is_empty());
            assert!(events.borrow().is_empty());
        })
        .await;
}

/// A custom message's events name its record, so two of one millisecond
/// stay two on a client.
#[tokio::test]
async fn a_custom_message_is_announced_with_its_record_id() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let run = ScriptedRun::new(Vec::new());
    let events = Rc::new(RefCell::new(Vec::new()));
    let recorded = events.clone();
    let emit: crate::rpc::Write = Rc::new(move |event| recorded.borrow_mut().push(event));
    let agent = run.agent_with_emitter(dir.path(), config, Some(emit));
    let id = agent
        .append_message(Message::Custom {
            custom_type: "note".into(),
            content: "first".into(),
            display: true,
            details: None,
            timestamp: 5,
        })
        .unwrap();
    for event in events.borrow().iter() {
        assert_eq!(event["message"]["entryId"], json!(id), "{event}");
    }
    assert_eq!(events.borrow().len(), 2);
}

/// A stopped reply's text reaches both `message_end` and the session, so a
/// reload shows it beside the stopped marker.
#[tokio::test]
async fn a_stopped_reply_keeps_its_text_when_emitted_and_stored() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let workspace = config.workspace.clone();
    let run = ScriptedRun::new(vec![(
        vec![reply_text("Partial answer")],
        StopReason::Aborted,
    )]);
    let events = Rc::new(RefCell::new(Vec::new()));
    let recorded = events.clone();
    let emit: crate::rpc::Write = Rc::new(move |event| recorded.borrow_mut().push(event));
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent_with_emitter(dir.path(), config, Some(emit));
            run_prompt(&agent, "Stop this").await;

            let end = events
                .borrow()
                .iter()
                .find(|event| {
                    event["type"] == "message_end" && event["message"]["role"] == "assistant"
                })
                .cloned()
                .expect("the assistant's message_end");
            assert_eq!(end["message"]["stopReason"], "aborted", "{end}");
            assert_eq!(
                end["message"]["content"],
                json!([{ "type": "text", "text": "Partial answer" }])
            );
            drop(agent);
        })
        .await;

    // A new store over the same file reads the text back.
    let store = SessionStore::open(dir.path().join("session"), &workspace).unwrap();
    let stored = store
        .branch()
        .into_iter()
        .filter_map(|entry| entry.message().cloned())
        .find_map(|message| match message {
            Message::Assistant(message) => Some(message),
            _ => None,
        })
        .expect("the aborted assistant message");
    assert_eq!(stored.stop_reason, StopReason::Aborted);
    assert_eq!(stored.content, [reply_text("Partial answer")]);
}

/// A `bash` that runs nothing: it records each command it was given, with
/// the agent loop's waits at that point.
#[derive(Default)]
struct Shell {
    agent: RefCell<Weak<Agent>>,
    ran: Looked,
}

impl Tool for Shell {
    fn name(&self) -> &str {
        "bash"
    }
    fn description(&self) -> &str {
        "shell probe"
    }
    fn parameters(&self) -> &Map<String, Value> {
        shell_parameters()
    }
    fn execute<'a>(
        &'a self,
        args: Map<String, Value>,
        _ctx: ToolContext,
    ) -> LocalBoxFuture<'a, Result<ToolResult, String>> {
        Box::pin(async move {
            let command = args["command"].as_str().unwrap_or_default().to_owned();
            let waits = loop_waits(&self.agent.borrow());
            self.ran.borrow_mut().push((command, waits));
            Ok(ToolResult::text("ran"))
        })
    }
}

fn shell_parameters() -> &'static Map<String, Value> {
    static PARAMETERS: std::sync::LazyLock<Map<String, Value>> = std::sync::LazyLock::new(|| {
        json!({
            "type": "object",
            "properties": { "command": { "type": "string" } },
            "required": ["command"]
        })
        .as_object()
        .unwrap()
        .clone()
    });
    &PARAMETERS
}

fn bash(id: &str, command: &str) -> AssistantContent {
    AssistantContent::ToolCall {
        id: id.to_owned(),
        name: "bash".to_owned(),
        arguments: json!({ "command": command }).as_object().unwrap().clone(),
        thought_signature: None,
    }
}

fn reply_text(text: &str) -> AssistantContent {
    AssistantContent::Text {
        text: text.to_owned(),
        text_signature: None,
    }
}

#[tokio::test]
async fn a_model_call_passes_the_auto_mode_gate_as_its_own_approval_wait() {
    use pirc_agent_loop::{Status, TerminalReason, ToolStatus};
    let dir = tempfile::tempdir().unwrap();
    // The deny-list makes both commands dangerous without a classifier
    // model: the gate asks the user, then leases the working directory.
    let config = crate::tools::testing::config(
        &dir.path().display().to_string(),
        json!({ "autoMode": { "deny": ["forbidden"] } }),
    );
    let workspace = config.workspace.clone();
    let mut run = ScriptedRun::new(vec![
        (
            vec![bash("c1", "forbidden one"), bash("c2", "forbidden two")],
            StopReason::ToolUse,
        ),
        (vec![reply_text("Done.")], StopReason::Stop),
    ]);
    run.has_ui = true;
    *run.ui.answers.borrow_mut() = [Some(false), Some(true)].into();
    let shell = Rc::new(Shell::default());
    run.tools = vec![shell.clone()];
    let weak: Rc<RefCell<Weak<Agent>>> = Rc::default();
    let leases: Seen = Rc::default();
    let (lease_agent, lease_seen) = (weak.clone(), leases.clone());
    run.acquire_write = Some(Rc::new(move |root: String| {
        let waits = loop_waits(&lease_agent.borrow());
        lease_seen.borrow_mut().push((root, waits));
        Box::pin(async { Ok(()) })
    }));
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            *weak.borrow_mut() = Rc::downgrade(&agent);
            *shell.agent.borrow_mut() = Rc::downgrade(&agent);
            run_prompt(&agent, "Run them").await;
        })
        .await;

    // Each dialog is the gate's, so an approval wait of the call asking.
    let confirms = run.ui.confirms.borrow();
    assert_eq!(confirms.len(), 2);
    let keys: Vec<CallKey> = confirms
        .iter()
        .map(|(title, waits)| {
            assert_eq!(title, "Auto mode: allow a potentially dangerous action?");
            assert_eq!(waits.len(), 1, "{waits:?}");
            assert_eq!(waits[0].1, WaitReason::Approval);
            waits[0].0
        })
        .collect();
    assert_eq!((keys[0].index, keys[1].index), (0, 1));
    // Only the approved call takes the lease, as its own resource wait.
    assert_eq!(
        *leases.borrow(),
        [(
            workspace.clone(),
            vec![(
                keys[1],
                WaitReason::Resource(format!("write lease: {workspace}"))
            )]
        )]
    );
    // The declined call never ran; the approved one ran with no wait open.
    assert_eq!(*shell.ran.borrow(), [("forbidden two".to_owned(), vec![])]);

    // The refusal is the declined call's failed result, in the core too.
    let requests = run.stream.requests.borrow();
    assert_eq!(requests.len(), 2);
    assert!(
        requests[1].contains("Blocked by auto mode: "),
        "{}",
        requests[1]
    );
    assert!(
        requests[1].contains("The user declined it."),
        "{}",
        requests[1]
    );
    assert_eq!(
        *run.stream.tool_statuses.borrow(),
        [vec![], vec![ToolStatus::Failed, ToolStatus::Completed]]
    );
    assert_eq!(
        *run.ended.borrow(),
        [Status::Done(TerminalReason::Completed)]
    );
}

/// Work that never completes.
struct Blocked;

impl Feature for Blocked {
    fn name(&self) -> &'static str {
        "blocked"
    }
    fn completion_blockers(&self, _agent: &Rc<Agent>) -> Vec<String> {
        vec!["helper (running)".to_owned()]
    }
}

#[tokio::test(start_paused = true)]
async fn a_completion_wait_times_out_once_and_the_run_reports_it() {
    use pirc_agent_loop::{Status, TerminalReason, ToolStatus};
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.limits.completion_wait_ms = 30_000;
    let mut run = ScriptedRun::new(vec![
        (vec![reply_text("Done.")], StopReason::Stop),
        (
            vec![reply_text("The helper is still running.")],
            StopReason::Stop,
        ),
    ]);
    run.features = vec![Rc::new(Blocked)];
    let started = tokio::time::Instant::now();
    let local = tokio::task::LocalSet::new();
    local
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            run_prompt(&agent, "Finish up").await;
            assert!(agent.completion_waiting.borrow().is_empty());
        })
        .await;
    let waited = started.elapsed();
    // One wait of the configured length: the reply to the timeout ends the
    // run although the helper is still running.
    assert!(
        waited >= Duration::from_millis(30_000) && waited < Duration::from_millis(60_000),
        "{waited:?}"
    );

    let timeout =
        "Team completion wait timed out. These workers have NOT completed: helper (running).";
    let requests = run.stream.requests.borrow();
    assert_eq!(requests.len(), 2);
    assert!(!requests[0].contains(timeout));
    assert!(requests[1].contains(timeout), "{}", requests[1]);
    // Shown while waiting (refreshed on each check), cleared after.
    let statuses = run.ui.statuses.borrow();
    let (cleared, shown) = statuses.split_last().unwrap();
    assert_eq!(*cleared, ("completion-wait".to_owned(), None));
    assert!(!shown.is_empty());
    for status in shown {
        assert_eq!(
            *status,
            (
                "completion-wait".to_owned(),
                Some("Waiting for team: helper (running)".to_owned())
            )
        );
    }
    // The core went on to the timeout's turn and completed.
    assert_eq!(
        *run.stream.tool_statuses.borrow(),
        [Vec::<ToolStatus>::new(), vec![]]
    );
    assert_eq!(
        *run.ended.borrow(),
        [Status::Done(TerminalReason::Completed)]
    );
}

fn call(id: &str) -> AssistantContent {
    AssistantContent::ToolCall {
        id: id.to_owned(),
        name: "read".to_owned(),
        arguments: Map::new(),
        thought_signature: None,
    }
}

fn assistant(content: Vec<AssistantContent>, stop: StopReason) -> Message {
    Message::Assistant(AssistantMessage {
        content,
        api: "x".to_owned(),
        provider: "p".to_owned(),
        model: "m".to_owned(),
        usage: empty_usage(),
        stop_reason: stop,
        error_message: None,
        timestamp: 1,
        completed_at: None,
        canonical_provider: None,
        response_id: None,
        response_model: None,
    })
}

fn result(id: &str) -> Message {
    Message::ToolResult {
        tool_call_id: id.to_owned(),
        tool_name: "read".to_owned(),
        content: vec![],
        details: None,
        is_error: false,
        timestamp: 2,
    }
}

#[test]
fn sanitizes_orphans_and_missing_results() {
    let user = Message::User {
        content: UserContent::Text("hi".to_owned()),
        timestamp: 0,
    };
    let messages = vec![
        result("orphan"),
        assistant(vec![call("a"), call("b")], StopReason::ToolUse),
        result("b"),
        user.clone(),
        assistant(vec![call("c")], StopReason::Error),
        result("c"),
    ];
    let out = sanitize_history(&messages);
    let shape: Vec<String> = out
        .iter()
        .map(|m| match m {
            Message::ToolResult {
                tool_call_id,
                is_error,
                ..
            } => format!("result {tool_call_id} {is_error}"),
            Message::Assistant(_) => "assistant".to_owned(),
            Message::User { .. } => "user".to_owned(),
            _ => "other".to_owned(),
        })
        .collect();
    assert_eq!(
        shape,
        [
            "assistant",
            "result b false",
            "result a true",
            "user",
            "assistant"
        ]
    );
}

#[test]
fn interrupted_notes_carry_the_partial_text() {
    let message = match assistant(
        vec![AssistantContent::Text {
            text: "  partial  ".to_owned(),
            text_signature: None,
        }],
        StopReason::Aborted,
    ) {
        Message::Assistant(message) => message,
        _ => unreachable!(),
    };
    match interrupted_note(&message) {
        QueueItem::Custom(message) => match *message {
            Message::Custom { content, .. } => assert_eq!(
                content,
                "[Your previous response was interrupted by the user.] Partial output:\n\npartial"
            ),
            _ => panic!(),
        },
        _ => panic!(),
    }
}

/// Private slash command completion events are opt-in, keyed by prompt RPC
/// id, and never start an agent run or another model request.
#[tokio::test]
async fn slash_command_completion_events_are_opt_in_and_keyed() {
    let dir = tempfile::tempdir().unwrap();
    tokio::task::LocalSet::new()
        .run_until(async {
            let ui = Rc::new(crate::tools::testing::TestUi::default());
            let mut config =
                crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
            config.mode = pirc_protocol::mode::default_work();
            config.role_dirs = crate::roles::role_dirs(&config.config_dir, &config.workspace);
            let store = SessionStore::open(dir.path().join("session"), &config.workspace).unwrap();
            let events: Rc<RefCell<Vec<Value>>> = Rc::default();
            let sink = events.clone();
            let agent = Agent::new(AgentOptions {
                config,
                capabilities: Default::default(),
                role: None,
                store,
                emit: Rc::new(move |event| sink.borrow_mut().push(event)),
                ui,
                has_ui: true,
                tools: crate::tools::builtin_tools(),
                features: crate::features::builtin_features(),
                acquire_write: None,
                allowed_tools: None,
                stream_override: None,
            });
            let completions = || {
                events
                    .borrow()
                    .iter()
                    .filter(|event| event["type"] == "slash_command_completion")
                    .cloned()
                    .collect::<Vec<_>>()
            };
            // Without the private opt-in there is no extra event.
            assert_eq!(
                crate::rpc::handle_command(
                    &agent,
                    &json!({"type": "prompt", "message": "/todo add hidden", "id": "p-off"}),
                )
                .await
                .unwrap(),
                None
            );
            assert!(completions().is_empty());
            assert_eq!(
                crate::rpc::handle_command(&agent, &json!({"type": "enable_slash_command_events"}))
                    .await
                    .unwrap(),
                None
            );
            for (id, text, ok, error) in [
                ("p-ok", "/todo add write the report", true, None),
                (
                    "p-fail",
                    "/todo bogus",
                    false,
                    Some("Provide a valid todo ID"),
                ),
            ] {
                let prompt = json!({"type": "prompt", "message": text, "id": id});
                assert_eq!(
                    crate::rpc::handle_command(&agent, &prompt).await.unwrap(),
                    None
                );
                for _ in 0..200 {
                    if completions().iter().any(|event| event["promptId"] == id) {
                        break;
                    }
                    tokio::task::yield_now().await;
                }
                let event = completions()
                    .into_iter()
                    .find(|event| event["promptId"] == id)
                    .unwrap_or_else(|| panic!("no completion event for {id}"));
                assert_eq!(event["ok"], json!(ok), "{id}: {event}");
                assert_eq!(event["continues"], json!(false), "{id}: {event}");
                if let Some(error) = error {
                    assert!(
                        event["error"]
                            .as_str()
                            .is_some_and(|text| text.contains(error)),
                        "{id}: {event}"
                    );
                } else {
                    assert_eq!(event["error"], Value::Null, "{id}: {event}");
                }
                assert!(
                    !agent.is_running(),
                    "{id}: a slash command must not start a run"
                );
            }
        })
        .await;
}

#[test]
fn parses_slash_commands() {
    let parsed = |text: &str| parse_command(text);
    assert_eq!(
        parsed("  /goal   finish it \n"),
        Some(("goal".to_owned(), "finish it".to_owned()))
    );
    assert_eq!(
        parsed("/om:workspace view"),
        Some(("om:workspace".to_owned(), "view".to_owned()))
    );
    assert_eq!(
        parsed("/Todo\u{3000}a\nb"),
        Some(("Todo".to_owned(), "a\nb".to_owned()))
    );
    for text in ["goal", "/1goal", "/goal!", "/ goal", "/goal\u{85}x"] {
        assert_eq!(parsed(text), None, "{text:?}");
    }
}

mod admission;
mod copies;
mod goal_settle;
mod pot_claim;
mod pot_gate;
mod pot_recovery;
mod stop;

#[test]
fn a_trusted_notice_with_an_id_is_applied_once_even_after_a_restart() {
    let dir = tempfile::tempdir().unwrap();
    let notice = || Delivery {
        custom_type: "environment-change".into(),
        content: "Moved.".into(),
        display: true,
        details: Some(json!({"noticeId":"move-1"})),
    };
    let count = |agent: &Rc<Agent>| {
        agent
            .branch()
            .iter()
            .filter(|entry| matches!(&entry.data, EntryData::Message(Message::Custom { custom_type, .. }) if custom_type == "environment-change"))
            .count()
    };
    let agent = mode_agent(
        dir.path(),
        pirc_protocol::mode::default_work(),
        json!({}),
        None,
    );
    agent.deliver(notice(), false, true).unwrap();
    agent.deliver(notice(), false, true).unwrap();
    assert_eq!(count(&agent), 1);
    drop(agent);
    // A replacement agent opens the same saved session and still skips it.
    let restarted = mode_agent(
        dir.path(),
        pirc_protocol::mode::default_work(),
        json!({}),
        None,
    );
    restarted.deliver(notice(), false, true).unwrap();
    assert_eq!(count(&restarted), 1);
    // A different notice is a new entry.
    let mut other = notice();
    other.details = Some(json!({"noticeId":"move-2"}));
    restarted.deliver(other, false, true).unwrap();
    assert_eq!(count(&restarted), 2);
}

/// Records a main request's wire output cap without sharing the scripted
/// fixture.
#[derive(Default)]
struct CapStream {
    agent: RefCell<Weak<Agent>>,
    max_tokens: RefCell<Vec<Option<u64>>>,
}

impl crate::stream::StreamFn for CapStream {
    fn stream<'a>(
        &'a self,
        request: StreamRequest,
        _on_delta: &'a mut dyn FnMut(&pirc_protocol::AssistantDelta),
    ) -> LocalBoxFuture<'a, AssistantMessage> {
        Box::pin(async move {
            let agent = self.agent.borrow().upgrade().unwrap();
            self.max_tokens.borrow_mut().push(request.max_tokens);
            let mut reply = agent.empty_assistant();
            reply.provider = request.provider_name;
            reply.model = request.model.id;
            reply.content = vec![reply_text("Done.")];
            reply.stop_reason = StopReason::Stop;
            reply
        })
    }
}

fn cap_agent(
    dir: &std::path::Path,
    features: Value,
    window: u64,
    model_cap: u64,
    emit: Option<crate::rpc::Write>,
) -> (Rc<Agent>, Rc<CapStream>) {
    let stream = Rc::new(CapStream::default());
    let mut config = crate::tools::testing::config(&dir.display().to_string(), features);
    let language = config.models.question_language;
    config.models = serde_json::from_value(json!({
        "providers": {"fake": {"api": "openai-completions", "baseUrl": "https://example.test",
            "models": [{"id": "main", "contextWindow": window, "maxTokens": model_cap}]}},
        "defaultModel": {"provider": "fake", "id": "main"}
    }))
    .unwrap();
    config.models.question_language = language;
    let workspace = config.workspace.clone();
    let agent = Agent::new(AgentOptions {
        store: SessionStore::open(dir.join("session"), &workspace).unwrap(),
        config,
        capabilities: Default::default(),
        role: None,
        emit: emit.unwrap_or_else(|| Rc::new(|_| {})),
        ui: Rc::new(crate::tools::testing::TestUi::default()),
        has_ui: false,
        tools: Vec::new(),
        features: Vec::new(),
        acquire_write: None,
        allowed_tools: None,
        stream_override: Some(stream.clone()),
    });
    *stream.agent.borrow_mut() = Rc::downgrade(&agent);
    (agent, stream)
}

/// The default reserve is the auto-compaction threshold only, and a main
/// request keeps the output room the window and model cap leave it.
#[tokio::test]
async fn main_requests_keep_long_output_room_across_window_and_model_caps() {
    for (window, model_cap, reserve, handoff_output) in [
        (128_000, 128_000, 16_384, 8_192),
        (8_192, 8_192, 2_048, 2_048),
        (272_000, 128_000, 16_384, 8_192),
    ] {
        let dir = tempfile::tempdir().unwrap();
        tokio::task::LocalSet::new()
            .run_until(async {
                let (agent, stream) = cap_agent(dir.path(), json!({}), window, model_cap, None);
                let settings = agent.compaction_settings();
                assert_eq!(settings.reserve_tokens, reserve, "{window}/{model_cap}");
                let resolved = agent.resolve_model(None).unwrap();
                let budget = crate::compaction::main_budget(&agent, &resolved, &settings);
                assert_eq!(budget.reserve, reserve);
                assert_eq!(budget.input, window - reserve);
                // Handoff and other purposes keep their budgets.
                assert_eq!(budget.handoff_output, handoff_output);
                assert_eq!(budget.handoff_input, window - handoff_output - 512);
                run_prompt(&agent, "Hello").await;
                let sent = stream.max_tokens.borrow();
                assert_eq!(sent.len(), 1);
                if window == 272_000 {
                    assert_eq!(sent[0], None, "the implicit model cap fits the room");
                } else {
                    let limit = sent[0].expect("the room reduces the model cap");
                    assert!(
                        limit > 0 && limit < model_cap && limit <= window,
                        "{window}/{model_cap}: {limit}"
                    );
                    assert!(
                        limit > reserve,
                        "{window}/{model_cap}: output is not limited to the compaction reserve"
                    );
                }
            })
            .await;
    }
}

#[tokio::test]
async fn main_request_estimates_cjk_and_reserves_safety_margin() {
    for (window, model_cap, pattern, repeats, scalars, margin) in [
        (128_000, 128_000, "你好世界", 10_000, 40_000, 4_096),
        (8_192, 8_192, "你好こんにちは안녕하세요", 200, 2_400, 512),
        (1_024, 1_024, "你好世界", 20, 80, 64),
    ] {
        let dir = tempfile::tempdir().unwrap();
        tokio::task::LocalSet::new()
            .run_until(async {
                let (agent, stream) = cap_agent(dir.path(), json!({}), window, model_cap, None);
                let prefix = crate::compaction::request_input(&agent, &[]);
                let prompt = pattern.repeat(repeats);
                assert_eq!(prompt.chars().count() as u64, scalars);
                let effective_input = crate::compaction::request_input(
                    &agent,
                    &[Message::User {
                        content: UserContent::Text(prompt.clone()),
                        timestamp: 0,
                    }],
                );
                assert!(
                    effective_input >= prefix + scalars,
                    "{window} CJK estimate: {effective_input} < {prefix} + {scalars}"
                );
                run_prompt(&agent, &prompt).await;
                let sent = stream.max_tokens.borrow();
                assert_eq!(sent.len(), 1);
                let limit = sent[0].expect("the room reduces the model cap");
                assert!(limit > 0 && limit < model_cap, "{window}: {limit}");
                assert!(
                    effective_input + limit <= window - margin,
                    "{window}: effective input {effective_input} + limit {limit} \
                     exceeds window - {margin}"
                );
            })
            .await;
    }
}

#[tokio::test]
async fn calibrated_input_counts_cjk_appended_after_reported_usage() {
    let dir = tempfile::tempdir().unwrap();
    tokio::task::LocalSet::new()
        .run_until(async {
            let (agent, _stream) = cap_agent(dir.path(), json!({}), 128_000, 128_000, None);
            let mut response = agent.empty_assistant();
            response.provider = "fake".into();
            response.model = "main".into();
            response.content = vec![reply_text("ok")];
            response.stop_reason = StopReason::Stop;
            let mut usage = empty_usage();
            usage.input = 100_000;
            usage.output = 10;
            usage.total_tokens = 100_010;
            response.usage = usage;
            agent
                .append_entry(EntryData::Message(Message::Assistant(response.clone())))
                .unwrap();
            let resolved = agent.resolve_model(None).unwrap();
            *agent.usage_context.borrow_mut() = Some(crate::compaction::UsageContext {
                message: response,
                prefix: serde_json::json!([agent.system_prompt(), agent.tool_specs()]).to_string(),
                identity: crate::compaction::route_identity(&resolved),
                estimated_input: 1_000,
            });
            let appended = "后加的中文".repeat(500);
            agent
                .append_entry(EntryData::Message(Message::User {
                    content: UserContent::Text(appended),
                    timestamp: 2,
                }))
                .unwrap();
            let tokens = crate::compaction::input_tokens(&agent);
            assert!(
                tokens >= 100_010 + 2_500,
                "calibrated input must count CJK appended after reported usage: {tokens}"
            );
        })
        .await;
}

struct CjkTool {
    description: String,
    parameters: Map<String, Value>,
}

impl Tool for CjkTool {
    fn name(&self) -> &str {
        "read"
    }
    fn description(&self) -> &str {
        &self.description
    }
    fn parameters(&self) -> &Map<String, Value> {
        &self.parameters
    }
    fn execute<'a>(
        &'a self,
        _args: Map<String, Value>,
        _ctx: ToolContext,
    ) -> LocalBoxFuture<'a, Result<ToolResult, String>> {
        Box::pin(async { Ok(ToolResult::text("ok")) })
    }
}

#[tokio::test]
async fn main_request_estimate_counts_cjk_in_system_prompt_and_tools() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.models = serde_json::from_value(json!({
        "providers": {"fake": {"api": "openai-completions", "baseUrl": "https://example.test",
            "models": [{"id": "main", "contextWindow": 128_000, "maxTokens": 128_000}]}},
        "defaultModel": {"provider": "fake", "id": "main"}
    }))
    .unwrap();
    config.system_prompt = vec![crate::context::PromptSection::new(
        "base",
        "Base",
        "built-in",
        "系统提示".repeat(100),
    )];
    let parameters = json!({
        "type": "object",
        "description": "文件路径参数",
        "properties": {"路径": {"type": "string", "description": "文件"}}
    })
    .as_object()
    .unwrap()
    .clone();
    let workspace = config.workspace.clone();
    let tool = Rc::new(CjkTool {
        description: "读取中文文件".repeat(50),
        parameters,
    });
    let agent = Agent::new(AgentOptions {
        store: SessionStore::open(dir.path().join("session"), &workspace).unwrap(),
        config,
        capabilities: Default::default(),
        role: None,
        emit: Rc::new(|_| {}),
        ui: Rc::new(crate::tools::testing::TestUi::default()),
        has_ui: false,
        tools: vec![tool],
        features: Vec::new(),
        acquire_write: None,
        allowed_tools: None,
        stream_override: None,
    });
    assert!(agent.tool_specs().iter().any(|tool| tool.name == "read"));
    let estimate = crate::compaction::request_input(&agent, &[]);
    // 4 * 100 system prompt scalars + 6 * 50 tool description scalars.
    assert!(
        estimate >= 700,
        "system prompt and tool descriptions must count CJK scalars: {estimate}"
    );
}

#[tokio::test]
async fn a_main_request_keeps_an_explicit_positive_output_cap() {
    let dir = tempfile::tempdir().unwrap();
    tokio::task::LocalSet::new()
        .run_until(async {
            let (agent, stream) = cap_agent(dir.path(), json!({}), 272_000, 128_000, None);
            let reply = agent
                .stream(
                    &agent.system_prompt(),
                    &crate::signal::AbortSignal::never(),
                    StreamOptions {
                        refresh_prompt: true,
                        quiet: true,
                        max_tokens: Some(4_096),
                        ..StreamOptions::default()
                    },
                )
                .await
                .unwrap();
            assert_eq!(reply.stop_reason, StopReason::Stop);
            assert_eq!(stream.max_tokens.borrow()[0], Some(4_096));
        })
        .await;
}

#[tokio::test]
async fn a_small_explicit_compaction_reserve_is_honored() {
    let dir = tempfile::tempdir().unwrap();
    tokio::task::LocalSet::new()
        .run_until(async {
            let (agent, stream) = cap_agent(
                dir.path(),
                json!({ "compaction": { "reserveTokens": 512 } }),
                128_000,
                32_000,
                None,
            );
            let settings = agent.compaction_settings();
            assert_eq!(settings.reserve_tokens, 512);
            let resolved = agent.resolve_model(None).unwrap();
            let budget = crate::compaction::main_budget(&agent, &resolved, &settings);
            assert_eq!(budget.reserve, 512);
            assert_eq!(budget.input, 128_000 - 4_096 - 1);
            assert!(budget.input < 128_000 - 512);
            run_prompt(&agent, "Hello").await;
            assert_eq!(
                stream.max_tokens.borrow()[0],
                None,
                "the full model cap stays implicit"
            );
        })
        .await;
}

#[tokio::test]
async fn an_explicit_reserve_below_the_safety_margin_still_compacts_before_the_window_fills() {
    let dir = tempfile::tempdir().unwrap();
    let events: Rc<RefCell<Vec<Value>>> = Rc::default();
    let seen = events.clone();
    tokio::task::LocalSet::new()
        .run_until(async {
            let (agent, stream) = cap_agent(
                dir.path(),
                json!({ "compaction": { "reserveTokens": 16 } }),
                8_192,
                8_192,
                Some(Rc::new(move |event: Value| seen.borrow_mut().push(event))),
            );
            let prefix = crate::compaction::request_input(&agent, &[]);
            let target = 8_192 - 512;
            assert!(prefix < target);
            let prompt = "x".repeat(((target - prefix) * 4) as usize);
            run_prompt(&agent, &prompt).await;
            assert!(stream.max_tokens.borrow().is_empty());
        })
        .await;
    let errors: Vec<String> = events
        .borrow()
        .iter()
        .filter(|event| event["type"] == "agent_error")
        .filter_map(|event| event["error"].as_str().map(str::to_owned))
        .collect();
    assert_eq!(errors.len(), 1, "{errors:?}");
    assert!(
        errors[0].starts_with(
            "Agent loop crashed: The model's context window (8192 tokens) is too small:"
        ),
        "{}",
        errors[0]
    );
    assert!(errors[0].contains("output headroom"), "{}", errors[0]);
    assert!(
        !errors[0].contains("reserveTokens"),
        "lowering the reserve cannot help when the safety margin controls the limit: {}",
        errors[0]
    );
}

#[tokio::test]
async fn disabled_auto_compaction_admits_a_request_with_positive_output_room() {
    let dir = tempfile::tempdir().unwrap();
    tokio::task::LocalSet::new()
        .run_until(async {
            let (agent, stream) = cap_agent(
                dir.path(),
                json!({ "compaction": { "enabled": false } }),
                8_192,
                8_192,
                None,
            );
            let prefix = crate::compaction::request_input(&agent, &[]);
            let target = 8_192 - 512 - 200;
            assert!(prefix < target);
            let prompt = "x".repeat(((target - prefix) * 4) as usize);
            assert_eq!(
                crate::compaction::request_input(
                    &agent,
                    &[Message::User {
                        content: UserContent::Text(prompt.clone()),
                        timestamp: 0,
                    }]
                ),
                target
            );
            run_prompt(&agent, &prompt).await;
            assert_eq!(stream.max_tokens.borrow()[0], Some(200));
        })
        .await;
}

#[tokio::test]
async fn disabled_auto_compaction_admits_one_token_after_the_safety_margin() {
    let dir = tempfile::tempdir().unwrap();
    tokio::task::LocalSet::new()
        .run_until(async {
            let (agent, stream) = cap_agent(
                dir.path(),
                json!({ "compaction": { "enabled": false } }),
                8_192,
                8_192,
                None,
            );
            let prefix = crate::compaction::request_input(&agent, &[]);
            let target = 8_192 - 512 - 1;
            assert!(prefix < target);
            let prompt = "x".repeat(((target - prefix) * 4) as usize);
            run_prompt(&agent, &prompt).await;
            assert_eq!(stream.max_tokens.borrow()[0], Some(1));
        })
        .await;
}

#[tokio::test]
async fn disabled_auto_compaction_refuses_a_request_without_output_room() {
    let dir = tempfile::tempdir().unwrap();
    let events: Rc<RefCell<Vec<Value>>> = Rc::default();
    let seen = events.clone();
    tokio::task::LocalSet::new()
        .run_until(async {
            let (agent, stream) = cap_agent(
                dir.path(),
                json!({ "compaction": { "enabled": false } }),
                8_192,
                8_192,
                Some(Rc::new(move |event: Value| seen.borrow_mut().push(event))),
            );
            let prefix = crate::compaction::request_input(&agent, &[]);
            let target = 8_192 - 512;
            assert!(prefix < target);
            let prompt = "x".repeat(((target - prefix) * 4) as usize);
            run_prompt(&agent, &prompt).await;
            assert!(stream.max_tokens.borrow().is_empty());
        })
        .await;
    let errors: Vec<String> = events
        .borrow()
        .iter()
        .filter(|event| event["type"] == "agent_error")
        .filter_map(|event| event["error"].as_str().map(str::to_owned))
        .collect();
    assert_eq!(errors.len(), 1, "{errors:?}");
    assert!(
        errors[0].contains("effective context budget"),
        "{}",
        errors[0]
    );
    // The reply that was announced ends with the reason, and the record
    // holds it: nothing stays in progress.
    let events = events.borrow();
    let last = |kind: &str| {
        events
            .iter()
            .rev()
            .find(|event| event["type"] == kind && event["message"]["role"] == "assistant")
            .cloned()
            .unwrap_or_else(|| panic!("no assistant {kind}"))
    };
    let end = last("message_end");
    assert_eq!(
        end["message"]["timestamp"],
        last("message_start")["message"]["timestamp"]
    );
    assert_eq!(end["message"]["stopReason"], "error");
    assert!(
        end["message"]["errorMessage"]
            .as_str()
            .is_some_and(|reason| reason.contains("effective context budget")),
        "{end}"
    );
    let workspace = dir.path().display().to_string();
    let store = SessionStore::open(dir.path().join("session"), &workspace).unwrap();
    assert!(store.all_messages().iter().any(|message| matches!(
        message,
        Message::Assistant(reply) if reply.stop_reason == StopReason::Error
    )));
}

/// A model whose context window cannot hold the reserve and the first request
/// ends the run with an error that says so, naming the window, instead of an
/// automatic compaction that has nothing to compact.
#[tokio::test]
async fn a_context_window_too_small_for_the_reserve_is_named() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let events: Rc<RefCell<Vec<Value>>> = Rc::default();
    let seen = events.clone();
    let mut run = ScriptedRun::new(Vec::new());
    run.context_window = 20;
    let local = tokio::task::LocalSet::new();
    local
        .run_until(async {
            let agent = run.agent_with_emitter(
                dir.path(),
                config,
                Some(Rc::new(move |event: Value| seen.borrow_mut().push(event))),
            );
            run_prompt(&agent, &"Hello ".repeat(20)).await;
        })
        .await;
    let errors: Vec<String> = events
        .borrow()
        .iter()
        .filter(|event| event["type"] == "agent_error")
        .filter_map(|event| event["error"].as_str().map(str::to_owned))
        .collect();
    assert_eq!(errors.len(), 1, "{errors:?}");
    assert!(
        errors[0].starts_with(
            "Agent loop crashed: The model's context window (20 tokens) is too small:"
        ),
        "{}",
        errors[0]
    );
    assert!(errors[0].contains("reserveTokens"), "{}", errors[0]);
    assert!(!errors[0].contains("Nothing to compact"), "{}", errors[0]);
}

/// A tool that records its runs and, on its first, asks the agent to stop
/// at the next tool boundary (an update's drain limit, mid-call).
#[derive(Default)]
struct BoundaryProbe {
    agent: RefCell<Weak<Agent>>,
    ran: RefCell<Vec<String>>,
    /// Queued as a follow-up while the first call runs.
    queue: Option<&'static str>,
}

impl Tool for BoundaryProbe {
    // A direct tool's name: other tools are called from ptc scripts.
    fn name(&self) -> &str {
        "bash"
    }
    fn description(&self) -> &str {
        "boundary probe"
    }
    fn parameters(&self) -> &Map<String, Value> {
        shell_parameters()
    }
    fn execute<'a>(
        &'a self,
        _args: Map<String, Value>,
        _ctx: ToolContext,
    ) -> LocalBoxFuture<'a, Result<ToolResult, String>> {
        Box::pin(async move {
            let first = self.ran.borrow().is_empty();
            self.ran.borrow_mut().push("ran".to_owned());
            let agent = self.agent.borrow().upgrade();
            if first && let Some(agent) = agent {
                if let Some(text) = self.queue {
                    agent.follow_up(text.to_owned(), Vec::new()).unwrap();
                }
                agent.abort_at_tool_boundary();
                // The call is not cut short: it finishes its work.
                tokio::task::yield_now().await;
            }
            Ok(ToolResult::text("finished"))
        })
    }
}

fn probe(id: &str) -> AssistantContent {
    bash(id, "true")
}

/// The running call ends with its own result; the calls after it are
/// recorded as not run, and no further model request is made.
#[tokio::test]
async fn a_tool_boundary_stop_lets_the_running_call_finish() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let mut run = ScriptedRun::new(vec![
        (vec![probe("c1"), probe("c2")], StopReason::ToolUse),
        (vec![reply_text("Never asked for.")], StopReason::Stop),
    ]);
    let tool = Rc::new(BoundaryProbe::default());
    run.tools = vec![tool.clone()];
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            *tool.agent.borrow_mut() = Rc::downgrade(&agent);
            run_prompt(&agent, "Run them").await;

            assert_eq!(tool.ran.borrow().len(), 1, "only the first call ran");
            assert_eq!(run.stream.requests.borrow().len(), 1);
            let results: Vec<(String, bool, String)> = agent
                .all_messages()
                .into_iter()
                .filter_map(|message| match message {
                    Message::ToolResult {
                        tool_call_id,
                        is_error,
                        content,
                        ..
                    } => Some((tool_call_id, is_error, format!("{content:?}"))),
                    _ => None,
                })
                .collect();
            assert_eq!(results.len(), 2, "{results:?}");
            assert_eq!(results[0].0, "c1");
            assert!(!results[0].1, "{results:?}");
            assert!(results[0].2.contains("finished"), "{results:?}");
            assert_eq!(results[1].0, "c2");
            assert!(results[1].1, "the second call is recorded as not run");
            assert!(!agent.stop_at_boundary.get());
        })
        .await;
}

/// Without a running call the run stops at once; without a run nothing
/// is kept for the next one.
#[tokio::test]
async fn a_tool_boundary_stop_outside_a_call() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let run = ScriptedRun::new(vec![(vec![reply_text("Hello.")], StopReason::Stop)]);
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            agent.abort_at_tool_boundary();
            assert!(!agent.stop_at_boundary.get(), "idle: nothing is kept");
            run_prompt(&agent, "Hi").await;
            assert_eq!(
                run.stream.requests.borrow().len(),
                1,
                "the next run is not stopped"
            );

            // The scripted model has no reply left, so a second prompt
            // would fail; instead stop a run before its model call.
            agent.prompt("Again".to_owned(), Vec::new()).unwrap();
            assert!(agent.is_running());
            agent.abort_at_tool_boundary();
            assert!(
                !agent.stop_at_boundary.get(),
                "no call running: aborted at once"
            );
            agent.idle().await;
            assert!(!agent.is_running());
        })
        .await;
}

/// A message queued before the stop is not dropped: the agent's queue is
/// only in memory, so it starts the next run as after any stop without
/// clearing (the drain then waits for that run).
#[tokio::test]
async fn a_tool_boundary_stop_keeps_queued_messages() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let mut run = ScriptedRun::new(vec![
        (vec![probe("c1"), probe("c2")], StopReason::ToolUse),
        (
            vec![reply_text("Answered the queued one.")],
            StopReason::Stop,
        ),
    ]);
    let tool = Rc::new(BoundaryProbe {
        queue: Some("and this too"),
        ..BoundaryProbe::default()
    });
    run.tools = vec![tool.clone()];
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            *tool.agent.borrow_mut() = Rc::downgrade(&agent);
            agent.prompt("Run them".to_owned(), Vec::new()).unwrap();
            for _ in 0..20_000 {
                if run.stream.requests.borrow().len() == 2 && !agent.running.get() {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
            assert_eq!(tool.ran.borrow().len(), 1);
            let requests = run.stream.requests.borrow();
            assert_eq!(requests.len(), 2);
            assert!(requests[1].contains("and this too"), "{}", requests[1]);
            assert_eq!(agent.pending_count(), 0);
        })
        .await;
}

/// The language is the one the agent started with, from its configure line.
#[tokio::test]
async fn ask_user_question_names_the_language_the_agent_started_with() {
    use pirc_protocol::QuestionLanguage;

    for (language, phrase) in [
        (None, "in the language of the conversation unless"),
        (
            Some(QuestionLanguage::TraditionalChinese),
            "in Traditional Chinese unless",
        ),
        (Some(QuestionLanguage::English), "in English unless"),
    ] {
        let dir = tempfile::tempdir().unwrap();
        let mut config =
            crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
        config.models.question_language = language;
        let mut run = ScriptedRun::new(Vec::new());
        run.features = vec![crate::features::ask_question::feature()];
        tokio::task::LocalSet::new()
            .run_until(async {
                let agent = run.agent(dir.path(), config);
                let tool = agent
                    .available_tools()
                    .into_iter()
                    .find(|tool| tool.name() == "ask_user_question")
                    .expect("the tool is offered");
                assert!(
                    tool.description().contains(phrase),
                    "{}",
                    tool.description()
                );
            })
            .await;
    }
}

/// `set_thinking` is narrowed to the pot's main model once; what a later
/// `pot.context` says does not change the definition the session has.
#[tokio::test]
async fn set_thinking_is_narrowed_to_the_main_model_once() {
    use crate::features::pot::autonomy::{ThinkingChoices, narrow_thinking, set_thinking_tool};

    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let run = ScriptedRun::new(Vec::new());
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            let context =
                |model: &str| json!({ "models": { "main": { "provider": "fake", "model": model } } });
            let levels = |choices: &ThinkingChoices| {
                set_thinking_tool(choices.clone()).parameters()["properties"]["level"]["enum"]
                    .clone()
            };
            // The catalog's `main` does not reason.
            let choices = ThinkingChoices::default();
            narrow_thinking(&agent, &context("main"), &choices);
            assert_eq!(levels(&choices), json!(["off"]));
            narrow_thinking(&agent, &context("another"), &choices);
            assert_eq!(levels(&choices), json!(["off"]));
            // A model the catalog does not have leaves every level.
            let choices = ThinkingChoices::default();
            narrow_thinking(&agent, &context("another"), &choices);
            assert_eq!(levels(&choices).as_array().unwrap().len(), 7);
        })
        .await;
}

/// A session still on a model of the removed Claude sign-in is told so: no
/// other model is called, not even the next in a pot's chain, and the model
/// stays named for the client.
#[tokio::test]
async fn a_model_of_the_removed_sign_in_is_reported_and_never_replaced() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let mut mode = pirc_protocol::mode::default_work();
    mode.pot = true;
    config.mode = mode;
    // Any model call panics for want of a scripted reply.
    let run = ScriptedRun::new(Vec::new());
    let events = Rc::new(RefCell::new(Vec::new()));
    let recorded = events.clone();
    let emit: crate::rpc::Write = Rc::new(move |event| recorded.borrow_mut().push(event));
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent_with_emitter(dir.path(), config, Some(emit));
            let removed = ("oauth:anthropic".to_owned(), "claude-opus-5".to_owned());
            let main = ("fake".to_owned(), "main".to_owned());
            *agent.model_ref.borrow_mut() = Some(removed.clone());
            agent.set_pot_models(vec![removed.clone(), main.clone()]);
            assert_eq!(agent.next_fallback(), None);
            assert_eq!(
                agent.state()["model"],
                json!({ "provider": removed.0, "id": removed.1, "name": removed.1 })
            );
            assert_eq!(
                agent.set_model(&removed.0, &removed.1),
                Err(REMOVED_SIGN_IN_MESSAGE.to_owned())
            );
            run_prompt(&agent, "Hello").await;
            assert_eq!(agent.model_ref(), Some(removed.clone()));
            assert!(
                events
                    .borrow()
                    .iter()
                    .any(|event| event.to_string().contains(REMOVED_SIGN_IN_MESSAGE))
            );
            // Choosing another model is all it takes.
            agent.set_model(&main.0, &main.1).unwrap();
            // A chain that only falls back to the removed model ends there.
            agent.set_pot_models(vec![main.clone(), removed]);
            assert_eq!(agent.next_fallback(), None);
        })
        .await;
}

/// A session on a model that is no longer served keeps naming it, so a client
/// can say which one is gone, and works again once another is chosen.
#[tokio::test]
async fn a_model_that_is_gone_stays_named_until_another_is_chosen() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let run = ScriptedRun::new(Vec::new());
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            let gone = ("fake".to_owned(), "gone".to_owned());
            *agent.model_ref.borrow_mut() = Some(gone.clone());
            assert_eq!(
                agent.state()["model"],
                json!({ "provider": "fake", "id": "gone", "name": "gone" })
            );
            assert_eq!(
                agent.set_model(&gone.0, &gone.1),
                Err("Unknown model fake/gone".to_owned())
            );
            agent.set_model("fake", "main").unwrap();
            assert_eq!(agent.state()["model"]["id"], "main");
        })
        .await;
}

fn failed_reply() -> ScriptedReply {
    ScriptedReply::Failed("Model provider request failed (HTTP 503).".to_owned())
}

fn model_changes(agent: &Agent) -> Vec<String> {
    agent
        .branch()
        .iter()
        .filter_map(|entry| match &entry.data {
            EntryData::ModelChange { model_id, .. } => Some(model_id.clone()),
            _ => None,
        })
        .collect()
}

fn set_role_models(agent: &Agent, models: &[&str]) {
    *agent.role.borrow_mut() = Some(AgentRole {
        name: "worker".to_owned(),
        instructions: None,
        models: Some(models.iter().map(|model| (*model).to_owned()).collect()),
    });
}

/// A retryable failure on the primary recovers through the normal retry delay;
/// the fallback model is not used and the selected model stays put.
#[tokio::test(start_paused = true)]
async fn a_retryable_failure_recovers_on_the_primary_before_falling_back() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let run = ScriptedRun::scripted(vec![
        failed_reply(),
        ScriptedReply::Reply(vec![reply_text("Recovered.")], StopReason::Stop),
    ])
    .with_models(&["main", "backup"]);
    let started = tokio::time::Instant::now();
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            set_role_models(&agent, &["fake/main", "fake/backup"]);
            run_prompt(&agent, "Work").await;
            assert_eq!(
                *run.stream.model_requests.borrow(),
                ["fake/main", "fake/main"]
            );
            assert!(model_changes(&agent).is_empty());
            assert_eq!(
                agent.model_ref(),
                Some(("fake".to_owned(), "main".to_owned()))
            );
            assert_eq!(agent.state()["model"]["id"], "main");
        })
        .await;
    let waited = started.elapsed();
    assert!(
        waited >= Duration::from_secs(2) && waited < Duration::from_secs(5),
        "{waited:?}"
    );
}

/// A run that ends in failure on its fallback also names the user's choice
/// again, without waiting for another run.
#[tokio::test(start_paused = true)]
async fn a_run_that_fails_on_its_fallback_names_the_selected_model_again() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let run = ScriptedRun::scripted((0..8).map(|_| failed_reply()).collect())
        .with_models(&["main", "backup"]);
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            set_role_models(&agent, &["fake/main", "fake/backup"]);
            run_prompt(&agent, "Work").await;
            assert_eq!(
                run.stream
                    .model_requests
                    .borrow()
                    .last()
                    .map(String::as_str),
                Some("fake/backup")
            );
            assert_eq!(
                agent.model_ref(),
                Some(("fake".to_owned(), "main".to_owned()))
            );
            assert_eq!(agent.state()["model"]["id"], "main");
            assert!(model_changes(&agent).is_empty());
        })
        .await;
}

/// A second fallback candidate gets its own full set of retry delays before
/// the next fallback is tried.
#[tokio::test(start_paused = true)]
async fn every_fallback_candidate_retries_its_delays_before_the_next() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let run = ScriptedRun::scripted(vec![
        failed_reply(),
        failed_reply(),
        failed_reply(),
        failed_reply(),
        failed_reply(),
        failed_reply(),
        failed_reply(),
        failed_reply(),
        ScriptedReply::Reply(vec![reply_text("From the third.")], StopReason::Stop),
    ])
    .with_models(&["main", "backup", "third"]);
    let started = tokio::time::Instant::now();
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            set_role_models(&agent, &["fake/main", "fake/backup", "fake/third"]);
            run_prompt(&agent, "Work").await;
            assert_eq!(
                *run.stream.model_requests.borrow(),
                [
                    "fake/main",
                    "fake/main",
                    "fake/main",
                    "fake/main",
                    "fake/backup",
                    "fake/backup",
                    "fake/backup",
                    "fake/backup",
                    "fake/third",
                ]
            );
            assert!(model_changes(&agent).is_empty());
            assert_eq!(
                agent.model_ref(),
                Some(("fake".to_owned(), "main".to_owned()))
            );
        })
        .await;
    let waited = started.elapsed();
    assert!(
        waited >= Duration::from_secs(44) && waited < Duration::from_secs(52),
        "{waited:?}"
    );
}

/// A role fallback waits through all three retry delays, stays on for the
/// rest of the run across tool turns, and the next run starts on the primary
/// again. The fallback switch is not persisted as a model change.
#[tokio::test(start_paused = true)]
async fn a_role_fallback_after_retries_lasts_for_the_run_and_not_the_next_run() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let mut run = ScriptedRun::scripted(vec![
        failed_reply(),
        failed_reply(),
        failed_reply(),
        failed_reply(),
        ScriptedReply::Reply(vec![bash("c1", "echo work")], StopReason::ToolUse),
        ScriptedReply::Reply(vec![reply_text("From the fallback.")], StopReason::Stop),
        ScriptedReply::Reply(vec![reply_text("Next run.")], StopReason::Stop),
    ])
    .with_models(&["main", "backup"]);
    let shell = Rc::new(Shell::default());
    run.tools = vec![shell.clone()];
    let started = tokio::time::Instant::now();
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            *shell.agent.borrow_mut() = Rc::downgrade(&agent);
            set_role_models(&agent, &["fake/main", "fake/backup"]);
            run_prompt(&agent, "Work").await;
            assert_eq!(shell.ran.borrow().len(), 1);
            assert_eq!(
                *run.stream.model_requests.borrow(),
                [
                    "fake/main",
                    "fake/main",
                    "fake/main",
                    "fake/main",
                    "fake/backup",
                    "fake/backup",
                ]
            );
            assert!(model_changes(&agent).is_empty());
            assert_eq!(
                agent.model_ref(),
                Some(("fake".to_owned(), "main".to_owned()))
            );
            assert_eq!(agent.state()["model"]["id"], "main");

            run_prompt(&agent, "Again").await;
            assert_eq!(
                run.stream
                    .model_requests
                    .borrow()
                    .last()
                    .map(String::as_str),
                Some("fake/main")
            );
            assert_eq!(run.stream.model_requests.borrow().len(), 7);
            assert!(model_changes(&agent).is_empty());
        })
        .await;
    let waited = started.elapsed();
    assert!(
        waited >= Duration::from_secs(22) && waited < Duration::from_secs(30),
        "{waited:?}"
    );
}

/// A pot's fallback is run-scoped the same way: retries first, then the next
/// configured model across tool turns, while the next run starts on the
/// configured primary again.
#[tokio::test(start_paused = true)]
async fn a_pot_fallback_after_retries_lasts_for_the_run_and_not_the_next_run() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.mode.pot = true;
    let mut run = ScriptedRun::scripted(vec![
        failed_reply(),
        failed_reply(),
        failed_reply(),
        failed_reply(),
        ScriptedReply::Reply(vec![bash("c1", "echo work")], StopReason::ToolUse),
        ScriptedReply::Reply(vec![reply_text("From the fallback.")], StopReason::Stop),
        ScriptedReply::Reply(vec![reply_text("Next wake.")], StopReason::Stop),
    ])
    .with_models(&["main", "backup"]);
    let shell = Rc::new(Shell::default());
    run.tools = vec![shell.clone()];
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            *shell.agent.borrow_mut() = Rc::downgrade(&agent);
            agent
                .effect_gate()
                .set_transport(Rc::new(|_request, _signal| {
                    Box::pin(async { Ok(json!({ "decision": "allowed", "scope": "pot" })) })
                }));
            agent.set_pot_models(vec![
                ("fake".to_owned(), "main".to_owned()),
                ("fake".to_owned(), "backup".to_owned()),
            ]);
            run_prompt(&agent, "Work").await;
            assert_eq!(shell.ran.borrow().len(), 1);
            assert_eq!(
                *run.stream.model_requests.borrow(),
                [
                    "fake/main",
                    "fake/main",
                    "fake/main",
                    "fake/main",
                    "fake/backup",
                    "fake/backup",
                ]
            );
            assert!(model_changes(&agent).is_empty());
            assert_eq!(
                agent.model_ref(),
                Some(("fake".to_owned(), "main".to_owned()))
            );
            assert_eq!(agent.state()["model"]["id"], "main");

            run_prompt(&agent, "Again").await;
            assert_eq!(
                run.stream
                    .model_requests
                    .borrow()
                    .last()
                    .map(String::as_str),
                Some("fake/main")
            );
            assert!(model_changes(&agent).is_empty());
        })
        .await;
}

struct RememberPotContext(Value);

impl Feature for RememberPotContext {
    fn name(&self) -> &'static str {
        "remember-pot-context"
    }
    fn before_model_start<'a>(
        &'a self,
        agent: &'a Rc<Agent>,
        _signal: &'a AbortSignal,
    ) -> LocalBoxFuture<'a, Result<Option<BeforeStart>, String>> {
        Box::pin(async move {
            crate::features::pot::autonomy::remember_models(agent, &self.0);
            Ok(None)
        })
    }
}

struct RefreshPotContext {
    agent: RefCell<Weak<Agent>>,
    context: Value,
}

impl Tool for RefreshPotContext {
    fn name(&self) -> &str {
        "bash"
    }
    fn description(&self) -> &str {
        "pot context refresh probe"
    }
    fn parameters(&self) -> &Map<String, Value> {
        shell_parameters()
    }
    fn execute<'a>(
        &'a self,
        _args: Map<String, Value>,
        _ctx: ToolContext,
    ) -> LocalBoxFuture<'a, Result<ToolResult, String>> {
        Box::pin(async move {
            let agent = self.agent.borrow().upgrade().expect("agent");
            crate::features::pot::autonomy::remember_models(&agent, &self.context);
            Ok(ToolResult::text("refreshed"))
        })
    }
}

/// A pot wake starts on the configured primary from `pot.context`, ignoring
/// `activeFallback` and a stale selected model recorded in its session.
#[tokio::test]
async fn a_pot_context_uses_the_configured_primary_on_every_wake() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.mode.pot = true;
    let context = json!({
        "pot": { "name": "Tester" },
        "models": {
            "main": { "provider": "fake", "model": "main" },
            "fallbacks": [{ "provider": "fake", "model": "backup" }],
            "activeFallback": 1,
            "thinking": "medium",
            "thinkingAuto": true
        }
    });
    let mut run = ScriptedRun::scripted(vec![
        ScriptedReply::Reply(vec![reply_text("First.")], StopReason::Stop),
        ScriptedReply::Reply(vec![reply_text("Second.")], StopReason::Stop),
    ])
    .with_models(&["main", "backup"]);
    run.features = vec![Rc::new(RememberPotContext(context))];
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            agent.set_model("fake", "backup").unwrap();
            run_prompt(&agent, "Wake").await;
            assert_eq!(*run.stream.model_requests.borrow(), ["fake/main"]);
            assert_eq!(model_changes(&agent), ["backup"]);

            run_prompt(&agent, "Next wake").await;
            assert_eq!(
                *run.stream.model_requests.borrow(),
                ["fake/main", "fake/main"]
            );
            assert_eq!(model_changes(&agent), ["backup"]);
        })
        .await;
}

/// An unresolvable configured primary never silently falls back to a stale
/// selected model: the removed sign-in is refused by the existing guard, and a
/// missing primary follows the existing configured-fallback path.
#[tokio::test]
async fn a_pot_context_never_silently_uses_a_stale_selected_model() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.mode.pot = true;
    let context = json!({
        "pot": { "name": "Tester" },
        "models": {
            "main": { "provider": "oauth:anthropic", "model": "claude-opus-5" },
            "fallbacks": [{ "provider": "fake", "model": "backup" }],
            "activeFallback": 1,
            "thinking": "medium",
            "thinkingAuto": true
        }
    });
    let mut run = ScriptedRun::scripted(Vec::new()).with_models(&["backup"]);
    run.features = vec![Rc::new(RememberPotContext(context))];
    let events = Rc::new(RefCell::new(Vec::new()));
    let recorded = events.clone();
    let emit: crate::rpc::Write = Rc::new(move |event: Value| recorded.borrow_mut().push(event));
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent_with_emitter(dir.path(), config, Some(emit));
            agent.set_model("fake", "backup").unwrap();
            run_prompt(&agent, "Wake").await;
            assert!(run.stream.model_requests.borrow().is_empty());
            assert_eq!(model_changes(&agent), ["backup"]);
            assert!(
                events
                    .borrow()
                    .iter()
                    .any(|event| event.to_string().contains(REMOVED_SIGN_IN_MESSAGE))
            );
        })
        .await;

    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.mode.pot = true;
    let context = json!({
        "pot": { "name": "Tester" },
        "models": {
            "main": { "provider": "fake", "model": "missing" },
            "fallbacks": [{ "provider": "fake", "model": "backup" }],
            "activeFallback": 1,
            "thinking": "medium",
            "thinkingAuto": true
        }
    });
    let mut run = ScriptedRun::scripted(vec![ScriptedReply::Reply(
        vec![reply_text("From configured fallback.")],
        StopReason::Stop,
    )])
    .with_models(&["backup", "stale"]);
    run.features = vec![Rc::new(RememberPotContext(context))];
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            agent.set_model("fake", "stale").unwrap();
            run_prompt(&agent, "Wake").await;
            assert_eq!(*run.stream.model_requests.borrow(), ["fake/backup"]);
            assert_eq!(model_changes(&agent), ["stale"]);
        })
        .await;
}

/// A refreshed pot.context within the same run cannot replace a temporary
/// fallback; the fallback lasts through the next tool turn, and the following
/// run starts on the configured primary again.
#[tokio::test(start_paused = true)]
async fn a_refreshed_pot_context_cannot_replace_a_run_fallback() {
    let dir = tempfile::tempdir().unwrap();
    let mut config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    config.mode.pot = true;
    let context = json!({
        "pot": { "name": "Tester" },
        "models": {
            "main": { "provider": "fake", "model": "main" },
            "fallbacks": [{ "provider": "fake", "model": "backup" }],
            "activeFallback": 1,
            "thinking": "medium",
            "thinkingAuto": true
        }
    });
    let mut run = ScriptedRun::scripted(vec![
        failed_reply(),
        failed_reply(),
        failed_reply(),
        failed_reply(),
        ScriptedReply::Reply(vec![bash("c1", "echo refresh")], StopReason::ToolUse),
        ScriptedReply::Reply(vec![reply_text("Still fallback.")], StopReason::Stop),
        ScriptedReply::Reply(vec![reply_text("Next run.")], StopReason::Stop),
    ])
    .with_models(&["main", "backup"]);
    let tool = Rc::new(RefreshPotContext {
        agent: RefCell::default(),
        context: context.clone(),
    });
    run.tools = vec![tool.clone()];
    run.features = vec![Rc::new(RememberPotContext(context))];
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            *tool.agent.borrow_mut() = Rc::downgrade(&agent);
            agent
                .effect_gate()
                .set_transport(Rc::new(|_request, _signal| {
                    Box::pin(async { Ok(json!({ "decision": "allowed", "scope": "pot" })) })
                }));
            run_prompt(&agent, "Work").await;
            assert_eq!(
                *run.stream.model_requests.borrow(),
                [
                    "fake/main",
                    "fake/main",
                    "fake/main",
                    "fake/main",
                    "fake/backup",
                    "fake/backup",
                ]
            );
            assert!(model_changes(&agent).is_empty());

            run_prompt(&agent, "Next").await;
            assert_eq!(
                run.stream
                    .model_requests
                    .borrow()
                    .last()
                    .map(String::as_str),
                Some("fake/main")
            );
            assert!(model_changes(&agent).is_empty());
        })
        .await;
}

/// A reply with partial text is not retried or replaced by a fallback, and a
/// call with retries disabled does neither.
#[tokio::test]
async fn partial_output_and_no_retries_never_fall_back() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let run = ScriptedRun::scripted(vec![
        ScriptedReply::ErrorWithContent(
            vec![reply_text("Partial")],
            "Model provider request failed (HTTP 503).".to_owned(),
        ),
        ScriptedReply::Reply(vec![reply_text("Unused.")], StopReason::Stop),
    ])
    .with_models(&["main", "backup"]);
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            set_role_models(&agent, &["fake/main", "fake/backup"]);
            run_prompt(&agent, "Work").await;
            assert_eq!(*run.stream.model_requests.borrow(), ["fake/main"]);
            assert!(model_changes(&agent).is_empty());
        })
        .await;

    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let run = ScriptedRun::scripted(vec![failed_reply()]).with_models(&["main", "backup"]);
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            set_role_models(&agent, &["fake/main", "fake/backup"]);
            let message = agent
                .stream(
                    "prompt",
                    &AbortSignal::never(),
                    StreamOptions {
                        no_retries: true,
                        quiet: true,
                        ..StreamOptions::default()
                    },
                )
                .await
                .unwrap();
            assert_eq!(message.stop_reason, StopReason::Error);
            assert_eq!(*run.stream.model_requests.borrow(), ["fake/main"]);
            assert!(model_changes(&agent).is_empty());
        })
        .await;
}

/// A reply that broke off while thinking or in a tool call, before any text,
/// is retried and then taken over by the fallback; its call never runs.
#[tokio::test(start_paused = true)]
async fn a_reply_that_broke_off_before_any_text_is_retried_and_falls_back() {
    for content in [
        vec![AssistantContent::Thinking {
            thinking: "partial".to_owned(),
            signature: None,
            redacted: None,
        }],
        vec![call("c")],
    ] {
        let dir = tempfile::tempdir().unwrap();
        let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
        let broken = || {
            ScriptedReply::ErrorWithContent(
                content.clone(),
                "Model provider request failed (HTTP 503).".to_owned(),
            )
        };
        let run = ScriptedRun::scripted(vec![
            broken(),
            broken(),
            broken(),
            broken(),
            ScriptedReply::Reply(vec![reply_text("Done.")], StopReason::Stop),
        ])
        .with_models(&["main", "backup"]);
        tokio::task::LocalSet::new()
            .run_until(async {
                let agent = run.agent(dir.path(), config);
                set_role_models(&agent, &["fake/main", "fake/backup"]);
                run_prompt(&agent, "Work").await;
                assert_eq!(
                    *run.stream.model_requests.borrow(),
                    [
                        "fake/main",
                        "fake/main",
                        "fake/main",
                        "fake/main",
                        "fake/backup",
                    ]
                );
                let messages = agent.all_messages();
                assert!(
                    !messages
                        .iter()
                        .any(|message| matches!(message, Message::ToolResult { .. }))
                );
                // Only the answer is kept, not the attempts before it.
                let replies: Vec<_> = messages
                    .iter()
                    .filter_map(|message| match message {
                        Message::Assistant(reply) => Some(reply.stop_reason),
                        _ => None,
                    })
                    .collect();
                assert_eq!(replies, [StopReason::Stop]);
            })
            .await;
    }
}

/// A reached ChatGPT plan limit goes to the configured fallback at once,
/// without asking the same model again.
#[tokio::test(start_paused = true)]
async fn a_plan_limit_falls_back_without_retries() {
    let limit = pirc_agent_loop::CHATGPT_USAGE_LIMIT_MESSAGE;
    for (models, expected) in [
        (
            &["fake/main", "fake/backup"][..],
            &["fake/main", "fake/backup"][..],
        ),
        (&["fake/main"][..], &["fake/main"][..]),
    ] {
        let dir = tempfile::tempdir().unwrap();
        let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
        let run = ScriptedRun::scripted(vec![
            ScriptedReply::Failed(limit.to_owned()),
            ScriptedReply::Reply(vec![reply_text("From the fallback.")], StopReason::Stop),
        ])
        .with_models(&["main", "backup"]);
        let events = Rc::new(RefCell::new(Vec::new()));
        let recorded = events.clone();
        let emit: crate::rpc::Write =
            Rc::new(move |event: Value| recorded.borrow_mut().push(event));
        tokio::task::LocalSet::new()
            .run_until(async {
                let agent = run.agent_with_emitter(dir.path(), config, Some(emit));
                set_role_models(&agent, models);
                run_prompt(&agent, "Work").await;
                assert_eq!(*run.stream.model_requests.borrow(), expected);
                assert!(
                    !events
                        .borrow()
                        .iter()
                        .any(|event| event["type"] == "auto_retry_start")
                );
            })
            .await;
    }
}

/// No balance and a missing model go to the fallback at once, and the notice
/// says why. Any other refusal stays on the model.
#[tokio::test(start_paused = true)]
async fn no_balance_and_a_missing_model_fall_back_without_retries() {
    let gone = format!(
        "{}{}[model_not_found] Gone.",
        pirc_agent_loop::PROVIDER_NO_MODEL_MESSAGE,
        pirc_agent_loop::PROVIDER_REASON_MARK
    );
    let both = &["fake/main", "fake/backup"][..];
    let alone = &["fake/main"][..];
    for (error, models, expected) in [
        (pirc_agent_loop::PROVIDER_NO_BALANCE_MESSAGE, both, both),
        (gone.as_str(), both, both),
        (pirc_agent_loop::PROVIDER_NO_BALANCE_MESSAGE, alone, alone),
        ("Model provider request failed (HTTP 404).", both, alone),
        ("Model provider request failed (HTTP 401).", both, alone),
    ] {
        let dir = tempfile::tempdir().unwrap();
        let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
        let run = ScriptedRun::scripted(vec![
            ScriptedReply::Failed(error.to_owned()),
            ScriptedReply::Reply(vec![reply_text("From the fallback.")], StopReason::Stop),
        ])
        .with_models(&["main", "backup"]);
        let events = Rc::new(RefCell::new(Vec::new()));
        let recorded = events.clone();
        let emit: crate::rpc::Write =
            Rc::new(move |event: Value| recorded.borrow_mut().push(event));
        tokio::task::LocalSet::new()
            .run_until(async {
                let agent = run.agent_with_emitter(dir.path(), config, Some(emit));
                set_role_models(&agent, models);
                run_prompt(&agent, "Work").await;
                assert_eq!(*run.stream.model_requests.borrow(), expected, "{error}");
                let events = events.borrow();
                assert!(
                    !events
                        .iter()
                        .any(|event| event["type"] == "auto_retry_start")
                );
                let notice = format!("Model fake/main failed ({error}); switching to fake/backup");
                assert_eq!(
                    run.ui.notices.borrow().contains(&notice),
                    expected.len() == 2,
                    "{error}"
                );
            })
            .await;
    }
}

/// An abort during the retry delay stops before the fallback is tried.
#[tokio::test(start_paused = true)]
async fn an_abort_during_a_retry_delay_does_not_fall_back() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let run = ScriptedRun::scripted(vec![
        failed_reply(),
        ScriptedReply::Reply(vec![reply_text("Unused.")], StopReason::Stop),
    ])
    .with_models(&["main", "backup"]);
    let events = Rc::new(RefCell::new(Vec::new()));
    let recorded = events.clone();
    let emit: crate::rpc::Write = Rc::new(move |event: Value| recorded.borrow_mut().push(event));
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent_with_emitter(dir.path(), config, Some(emit));
            set_role_models(&agent, &["fake/main", "fake/backup"]);
            agent.prompt("Work".to_owned(), Vec::new()).unwrap();
            for _ in 0..1_000 {
                if events
                    .borrow()
                    .iter()
                    .any(|event| event["type"] == "auto_retry_start")
                {
                    break;
                }
                tokio::task::yield_now().await;
            }
            assert!(
                events
                    .borrow()
                    .iter()
                    .any(|event| event["type"] == "auto_retry_start")
            );
            agent.abort();
            agent.idle().await;
            assert_eq!(*run.stream.model_requests.borrow(), ["fake/main"]);
            assert!(model_changes(&agent).is_empty());
        })
        .await;
}

/// A fallback never replaces a manual model choice or an earlier session's
/// recorded model: the fallback applies to that run, and the next run restores
/// the chosen model with no extra model-change entry.
#[tokio::test(start_paused = true)]
async fn a_fallback_keeps_manual_and_recorded_model_choices() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let run = ScriptedRun::scripted(vec![
        failed_reply(),
        failed_reply(),
        failed_reply(),
        failed_reply(),
        ScriptedReply::Reply(vec![reply_text("From manual.")], StopReason::Stop),
    ])
    .with_models(&["main", "backup", "manual"]);
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config.clone());
            set_role_models(&agent, &["fake/main", "fake/backup", "fake/manual"]);
            agent.set_model("fake", "backup").unwrap();
            run_prompt(&agent, "Work").await;
            assert_eq!(
                *run.stream.model_requests.borrow(),
                [
                    "fake/backup",
                    "fake/backup",
                    "fake/backup",
                    "fake/backup",
                    "fake/manual",
                ]
            );
            assert_eq!(model_changes(&agent), ["backup"]);
            assert_eq!(
                agent.model_ref(),
                Some(("fake".to_owned(), "backup".to_owned()))
            );
            assert_eq!(agent.state()["model"]["id"], "backup");
        })
        .await;

    let next = ScriptedRun::scripted(vec![ScriptedReply::Reply(
        vec![reply_text("Next.")],
        StopReason::Stop,
    )])
    .with_models(&["main", "backup", "manual"]);
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = next.agent(dir.path(), config);
            assert_eq!(
                agent.model_ref(),
                Some(("fake".to_owned(), "backup".to_owned()))
            );
            assert_eq!(agent.state()["model"]["id"], "backup");
            run_prompt(&agent, "Next").await;
            assert_eq!(*next.stream.model_requests.borrow(), ["fake/backup"]);
            assert_eq!(model_changes(&agent), ["backup"]);
        })
        .await;
}

#[tokio::test]
async fn a_call_with_incomplete_arguments_runs_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let workspace = dir.path().canonicalize().unwrap();
    std::fs::write(workspace.join("kept"), "all of it").unwrap();
    let agent = mode_agent(
        &workspace,
        pirc_protocol::mode::default_work(),
        json!({}),
        None,
    );
    let mut arguments = Map::new();
    arguments.insert(
        "__invalid_json".into(),
        json!(r#"{"path":"kept","content":"al"#),
    );
    let result = agent
        .invoke_model_tool(
            "1",
            "write",
            arguments,
            &AbortSignal::never(),
            Rc::new(|_| {}),
        )
        .await;
    assert!(result.is_error);
    let text = crate::tools::testing::text_of(&result);
    assert!(text.starts_with("Incomplete arguments for write"), "{text}");
    assert_eq!(
        std::fs::read_to_string(workspace.join("kept")).unwrap(),
        "all of it"
    );
}

#[tokio::test]
async fn a_direct_call_with_an_unknown_argument_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    let workspace = dir.path().canonicalize().unwrap();
    std::fs::write(workspace.join("log"), "first\n").unwrap();
    let agent = mode_agent(
        &workspace,
        pirc_protocol::mode::default_work(),
        json!({}),
        None,
    );
    let call = |request: Value| {
        let arguments = request.as_object().unwrap().clone();
        let agent = agent.clone();
        async move {
            agent
                .invoke_model_tool(
                    "1",
                    "write",
                    arguments,
                    &AbortSignal::never(),
                    Rc::new(|_| {}),
                )
                .await
        }
    };
    let result = call(json!({ "path": "log", "content": "second\n", "append": true })).await;
    assert!(result.is_error);
    let text = crate::tools::testing::text_of(&result);
    assert!(text.contains("append"), "{text}");
    assert_eq!(
        std::fs::read_to_string(workspace.join("log")).unwrap(),
        "first\n"
    );
    // A null still stands for an argument left out.
    let result = call(json!({ "path": "log", "content": "second\n", "append": null })).await;
    assert!(!result.is_error, "{result:?}");
}

/// A tool whose result is far larger than the fake model's window.
struct Flood(Map<String, Value>);

impl Tool for Flood {
    fn name(&self) -> &str {
        "read"
    }
    fn description(&self) -> &str {
        "flood"
    }
    fn parameters(&self) -> &Map<String, Value> {
        &self.0
    }
    fn execute<'a>(
        &'a self,
        _args: Map<String, Value>,
        _ctx: ToolContext,
    ) -> LocalBoxFuture<'a, Result<ToolResult, String>> {
        Box::pin(async {
            Ok(ToolResult::text(format!(
                "FIRST LINE {} LAST LINE",
                "word ".repeat(20_000)
            )))
        })
    }
}

#[tokio::test]
async fn a_tool_result_larger_than_the_window_is_shortened_and_the_run_goes_on() {
    let dir = tempfile::tempdir().unwrap();
    let config = crate::tools::testing::config(&dir.path().display().to_string(), json!({}));
    let mut run = ScriptedRun::new(vec![
        (
            vec![AssistantContent::ToolCall {
                id: "flood-1".into(),
                name: "read".into(),
                arguments: Map::new(),
                thought_signature: None,
            }],
            StopReason::ToolUse,
        ),
        (vec![reply_text("Done.")], StopReason::Stop),
    ]);
    run.context_window = 32_768;
    run.tools = vec![Rc::new(Flood(
        json!({"type": "object", "properties": {}})
            .as_object()
            .unwrap()
            .clone(),
    ))];
    tokio::task::LocalSet::new()
        .run_until(async {
            let agent = run.agent(dir.path(), config);
            run_prompt(&agent, "Read it all.").await;
            let requests = run.stream.requests.borrow();
            assert_eq!(requests.len(), 2, "{:?}", agent.all_messages());
            for kept in ["FIRST LINE", "LAST LINE", "did not fit the model's context"] {
                assert!(requests[1].contains(kept), "{kept}");
            }
            assert!(requests[1].len() < 32_768 * 4);
            // The session still holds the whole result.
            let stored = serde_json::to_string(&agent.all_messages()).unwrap();
            assert!(stored.len() > 100_000);
        })
        .await;
}

#[test]
fn history_tools_and_recall_send_the_descriptions_of_their_files() {
    use crate::tools::prompts::fixed_prompt;
    let dir = tempfile::tempdir().unwrap();
    let agent = mode_agent(
        dir.path(),
        pirc_protocol::mode::default_work(),
        json!({"workspaceMemory": {"enabled": true}}),
        None,
    );
    let sent = |name: &str| {
        agent
            .get_tool(name)
            .unwrap_or_else(|| panic!("no {name}"))
            .description_now()
            .into_owned()
    };
    assert_eq!(sent("history_read"), fixed_prompt("history_read"));
    assert_eq!(sent("history_search"), fixed_prompt("history_search"));
    assert_ne!(sent("history_read"), sent("history_search"));
    let recall = crate::tools::prompts::tool_prompt(
        "recall",
        &[("chatSearch", crate::tools::prompts::PromptVar::Flag(false))],
    )
    .unwrap();
    assert_eq!(sent("recall"), recall);
}
