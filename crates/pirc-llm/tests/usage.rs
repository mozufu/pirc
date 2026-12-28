#![cfg(feature = "_transport")]
//! What each route reads from a recorded answer's usage.
use axum::{Router, extract::State, response::IntoResponse, routing::post};
use pirc_llm::types::ModelApi;
use pirc_llm::{Auth, ResolvedEndpoint, ResolvedModel, Route, RunRequest, Transport};
use serde_json::{Value, json};
use tokio::sync::watch;

fn client() -> reqwest::Client {
    let tls = rustls::ClientConfig::builder_with_provider(std::sync::Arc::new(
        rustls::crypto::ring::default_provider(),
    ))
    .with_safe_default_protocol_versions()
    .unwrap()
    .with_root_certificates(rustls::RootCertStore::empty())
    .with_no_client_auth();
    reqwest::Client::builder()
        .no_proxy()
        .tls_backend_preconfigured(tls)
        .build()
        .unwrap()
}

async fn answer(route: Route, api: ModelApi, events: &[Value]) -> [u64; 5] {
    async fn respond(State(body): State<String>) -> impl IntoResponse {
        ([("content-type", "text/event-stream")], body)
    }
    let body: String = events
        .iter()
        .map(|event| match event["type"].as_str() {
            Some(kind) => format!("event: {kind}\ndata: {event}\n\n"),
            None => format!("data: {event}\n\n"),
        })
        .collect();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let router = Router::new().fallback(post(respond)).with_state(body);
    let server = tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
    let endpoint = ResolvedEndpoint::new(api, "synthetic", &base);
    let model = ResolvedModel::new("synthetic", 64);
    let mut request = RunRequest::new("host", &endpoint, &model);
    // An unsigned account claim, which the Codex route reads from its token.
    request.auth = Auth::Key(if route == Route::Codex {
        "h.eyJodHRwczovL2FwaS5vcGVuYWkuY29tL2F1dGgiOnsiY2hhdGdwdF9hY2NvdW50X2lkIjoiYWNjdF8xIn19.s"
    } else {
        "synthetic-key"
    });
    let (_cancel, receiver) = watch::channel(0);
    let usage = Transport::new(client(), false)
        .run_request(route, &request, receiver, &mut |_, _| {})
        .await
        .message
        .usage;
    server.abort();
    [
        usage.input,
        usage.output,
        usage.cache_read,
        usage.cache_write,
        usage.cache_write_1h,
    ]
}

/// An Anthropic answer whose counts arrive in `start` and `delta`.
fn anthropic(start: Value, delta: Value) -> Vec<Value> {
    vec![
        json!({"type": "message_start", "message": {"id": "msg_1", "usage": start}}),
        json!({"type": "content_block_start", "index": 0,
            "content_block": {"type": "text", "text": ""}}),
        json!({"type": "content_block_delta", "index": 0,
            "delta": {"type": "text_delta", "text": "hi"}}),
        json!({"type": "content_block_stop", "index": 0}),
        json!({"type": "message_delta", "delta": {"stop_reason": "end_turn"}, "usage": delta}),
        json!({"type": "message_stop"}),
    ]
}

/// A Chat Completions answer with `usage`.
fn chat(usage: Value) -> Vec<Value> {
    vec![
        json!({"id": "c1", "choices": [{"index": 0, "delta": {"content": "hi"}}]}),
        json!({"id": "c1", "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}],
            "usage": usage}),
    ]
}

/// A Responses answer with `usage`.
fn responses(usage: Value) -> Vec<Value> {
    vec![json!({"type": "response.completed",
        "response": {"id": "r1", "status": "completed", "usage": usage}})]
}

/// A name, the route, its API, the recorded events and the counts.
type Case = (&'static str, Route, ModelApi, Vec<Value>, [u64; 5]);

#[tokio::test(flavor = "current_thread")]
async fn each_route_counts_tokens_by_the_providers_rule() {
    let mut table: Vec<Case> = Vec::new();
    #[cfg(feature = "anthropic-messages")]
    for route in [Route::NativeAnthropic, Route::Anthropic] {
        let api = ModelApi::AnthropicMessages;
        table.push((
            "input counted at the end",
            route,
            api,
            anthropic(
                json!({"input_tokens": 0, "output_tokens": 1}),
                json!({"input_tokens": 900, "output_tokens": 20,
                    "cache_read_input_tokens": 300, "cache_creation_input_tokens": 40}),
            ),
            [900, 20, 300, 40, 0],
        ));
        table.push((
            "one-hour writes",
            route,
            api,
            anthropic(
                json!({"input_tokens": 100, "output_tokens": 1,
                    "cache_read_input_tokens": 1800, "cache_creation_input_tokens": 248,
                    "cache_creation": {"ephemeral_5m_input_tokens": 148,
                        "ephemeral_1h_input_tokens": 100}}),
                json!({"output_tokens": 20}),
            ),
            [100, 20, 1800, 248, 100],
        ));
    }
    let both = json!({"prompt_tokens": 1000, "completion_tokens": 20, "total_tokens": 1020,
        "prompt_tokens_details": {"cached_tokens": 600, "cache_write_tokens": 300}});
    #[cfg(feature = "openai-completions")]
    table.push((
        "reads and writes",
        Route::Completions,
        ModelApi::OpenaiCompletions,
        chat(both.clone()),
        [100, 20, 600, 300, 0],
    ));
    #[cfg(feature = "openai-chat")]
    table.push((
        "reads and writes",
        Route::Chat,
        ModelApi::OpenaiChat,
        chat(both.clone()),
        [100, 20, 600, 300, 0],
    ));
    let written = json!({"input_tokens": 1000, "output_tokens": 20, "total_tokens": 1020,
        "input_tokens_details": {"cached_tokens": 600, "cache_write_tokens": 300}});
    #[cfg(feature = "openai-responses")]
    table.push((
        "cache writes",
        Route::Responses,
        ModelApi::OpenaiResponses,
        responses(written.clone()),
        [100, 20, 600, 300, 0],
    ));
    #[cfg(feature = "openai-codex-responses")]
    table.push((
        "cache writes",
        Route::Codex,
        ModelApi::OpenaiCodexResponses,
        responses(written.clone()),
        [100, 20, 600, 300, 0],
    ));
    let _ = (&both, &written, anthropic, chat, responses);
    for (name, route, api, events, expected) in table {
        assert_eq!(
            answer(route, api, &events).await,
            expected,
            "{name} on {route:?}"
        );
    }
}
