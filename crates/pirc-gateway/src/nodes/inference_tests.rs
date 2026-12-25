//! Idle timeouts of charged Gateway model runs.

use std::convert::Infallible;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use axum::body::{Body, Bytes};
use axum::extract::State;
use axum::http::header;
use axum::response::{IntoResponse, Response};
use axum::routing::post;
use pirc_protocol::{
    AssistantContent, AssistantDelta, AssistantMessage, InferenceRequest, Message, RequestPurpose,
    StopReason, ThinkingLevel, UserContent,
};
use serde_json::{Value, json};
use tokio::sync::{mpsc, watch};

use super::*;

type ChunkReceiver = Arc<Mutex<Option<mpsc::UnboundedReceiver<Bytes>>>>;

struct ModelServer {
    base: String,
    chunks: mpsc::UnboundedSender<Bytes>,
    task: tokio::task::JoinHandle<()>,
}

async fn model_server() -> ModelServer {
    async fn handle(State(receiver): State<ChunkReceiver>) -> Response {
        let receiver = receiver.lock().unwrap().take().expect("one model request");
        let stream = futures_util::stream::unfold(receiver, |mut receiver| async move {
            receiver
                .recv()
                .await
                .map(|chunk| (Ok::<_, Infallible>(chunk), receiver))
        });
        (
            [(header::CONTENT_TYPE, "text/event-stream")],
            Body::from_stream(stream),
        )
            .into_response()
    }
    let (chunks, receiver) = mpsc::unbounded_channel::<Bytes>();
    let state: ChunkReceiver = Arc::new(Mutex::new(Some(receiver)));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let router = axum::Router::new()
        .route("/v1/chat/completions", post(handle))
        .with_state(state);
    let task = tokio::spawn(async move {
        let _ = axum::serve(listener, router).await;
    });
    ModelServer {
        base: format!("http://{address}/v1"),
        chunks,
        task,
    }
}

fn request() -> InferenceRequest {
    InferenceRequest {
        purpose: RequestPurpose::Turn,
        provider_name: "fake".to_owned(),
        model_id: "m".to_owned(),
        system_prompt: String::new(),
        messages: vec![Message::User {
            content: UserContent::Text("hello".to_owned()),
            timestamp: 1,
        }],
        tools: Vec::new(),
        thinking: ThinkingLevel::Off,
        session_id: "session".to_owned(),
        max_tokens: None,
        tool_choice: None,
    }
}

fn chunk(content: Value, finish: Value) -> Bytes {
    Bytes::from(format!(
        "data: {}\n\n",
        json!({ "choices": [{ "index": 0, "delta": content, "finish_reason": finish }] })
    ))
}

async fn app_for(server: &ModelServer) -> (AppState, tempfile::TempDir) {
    crate::test_support::app_with_models(json!({
        "fake": {
            "api": "openai-chat",
            "baseUrl": server.base,
            "apiKey": "test-key",
            "models": [{ "id": "m", "contextWindow": 100_000, "maxTokens": 1000 }]
        }
    }))
}

fn start_run(
    app: &AppState,
    recorded: Arc<Mutex<Vec<AssistantDelta>>>,
) -> (tokio::task::JoinHandle<Charged>, watch::Receiver<usize>) {
    let app = app.clone();
    let request = request();
    let (count, deltas) = watch::channel(0_usize);
    let task = tokio::spawn(async move {
        let mut on_delta = |delta: &AssistantDelta, _: &AssistantMessage| {
            recorded.lock().unwrap().push(delta.clone());
            count.send_modify(|count| *count += 1);
        };
        run_charged(
            &app,
            "node",
            "session",
            &request,
            None,
            &mut on_delta,
            std::future::pending::<()>(),
            Duration::from_secs(10),
            true,
        )
        .await
    });
    (task, deltas)
}

async fn wait_count(deltas: &mut watch::Receiver<usize>, expected: usize) {
    loop {
        if *deltas.borrow_and_update() >= expected {
            return;
        }
        deltas.changed().await.unwrap();
    }
}

async fn wait_for(what: &str, check: impl Fn() -> bool) {
    for _ in 0..10_000 {
        if check() {
            return;
        }
        tokio::task::yield_now().await;
    }
    panic!("timed out waiting for {what}");
}

/// While a blocking task runs the paused clock does not auto-advance, so the
/// test advances it explicitly between steps.
async fn inhibit_auto_advance() -> (std::sync::mpsc::Sender<()>, tokio::task::JoinHandle<()>) {
    let (started_tx, started_rx) = std::sync::mpsc::channel();
    let (release, released) = std::sync::mpsc::channel::<()>();
    let task = tokio::task::spawn_blocking(move || {
        let _ = started_tx.send(());
        let _ = released.recv();
    });
    started_rx.recv().unwrap();
    (release, task)
}

async fn finish(
    server: ModelServer,
    release: std::sync::mpsc::Sender<()>,
    inhibitor: tokio::task::JoinHandle<()>,
) {
    drop(server.chunks);
    server.task.abort();
    drop(release);
    inhibitor.await.unwrap();
}

/// Genuine progress resets the idle window, so a response that runs longer
/// than the window still completes.
#[tokio::test(start_paused = true)]
async fn an_active_reply_longer_than_the_idle_window_completes() {
    let server = model_server().await;
    let (app, _dir) = app_for(&server).await;
    let (release, inhibitor) = inhibit_auto_advance().await;
    let recorded = Arc::new(Mutex::new(Vec::new()));
    let (task, mut deltas) = start_run(&app, recorded.clone());
    let started = tokio::time::Instant::now();
    server
        .chunks
        .send(chunk(json!({ "content": "a" }), Value::Null))
        .unwrap();
    wait_count(&mut deltas, 2).await;
    assert_eq!(started.elapsed(), Duration::ZERO);
    tokio::time::advance(Duration::from_secs(8)).await;
    server
        .chunks
        .send(chunk(json!({ "content": "b" }), Value::Null))
        .unwrap();
    wait_count(&mut deltas, 3).await;
    assert_eq!(started.elapsed(), Duration::from_secs(8));
    tokio::time::advance(Duration::from_secs(8)).await;
    server.chunks.send(chunk(json!({}), json!("stop"))).unwrap();
    server.chunks.send(Bytes::from("data: [DONE]\n\n")).unwrap();
    let ran = task.await.unwrap();
    let Charged::Answered(message) = ran else {
        panic!("expected a completed answer");
    };
    assert_eq!(message.stop_reason, StopReason::Stop);
    let text: String = message
        .content
        .iter()
        .filter_map(|part| match part {
            AssistantContent::Text { text, .. } => Some(text.as_str()),
            _ => None,
        })
        .collect();
    assert_eq!(text, "ab");
    assert_eq!(started.elapsed(), Duration::from_secs(16));
    finish(server, release, inhibitor).await;
}

/// Provider heartbeats and empty or start-only deltas do not reset the idle
/// window: the request times out ten seconds after the last genuine delta.
#[tokio::test(start_paused = true)]
async fn heartbeats_and_empty_events_do_not_reset_the_idle_timeout() {
    let server = model_server().await;
    let (app, _dir) = app_for(&server).await;
    let (release, inhibitor) = inhibit_auto_advance().await;
    let recorded = Arc::new(Mutex::new(Vec::new()));
    let (task, mut deltas) = start_run(&app, recorded.clone());
    let started = tokio::time::Instant::now();
    let call = |index: usize, id: &str, arguments: Option<&str>| {
        let function = match arguments {
            Some(arguments) => json!({ "name": "bash", "arguments": arguments }),
            None => json!({ "name": "bash" }),
        };
        chunk(
            json!({ "tool_calls": [{ "index": index, "id": id, "function": function }] }),
            Value::Null,
        )
    };
    server.chunks.send(call(0, "c0", Some("{"))).unwrap();
    wait_count(&mut deltas, 2).await;
    assert_eq!(started.elapsed(), Duration::ZERO);
    tokio::time::advance(Duration::from_secs(8)).await;
    server.chunks.send(Bytes::from(": keepalive\n\n")).unwrap();
    server
        .chunks
        .send(chunk(json!({ "content": "" }), Value::Null))
        .unwrap();
    // A new tool call starts without arguments: a ToolcallStart, which is not
    // progress, and an observable sign that the earlier lines were parsed.
    server.chunks.send(call(1, "c1", None)).unwrap();
    wait_count(&mut deltas, 3).await;
    assert_eq!(started.elapsed(), Duration::from_secs(8));
    assert!(
        matches!(
            recorded.lock().unwrap().last(),
            Some(AssistantDelta::ToolcallStart { .. })
        ),
        "{:?}",
        recorded.lock().unwrap()
    );
    tokio::time::advance(Duration::from_secs(2)).await;
    wait_for("the timeout", || task.is_finished()).await;
    let ran = task.await.unwrap();
    assert!(matches!(ran, Charged::TimedOut));
    assert_eq!(started.elapsed(), Duration::from_secs(10));
    finish(server, release, inhibitor).await;
}
