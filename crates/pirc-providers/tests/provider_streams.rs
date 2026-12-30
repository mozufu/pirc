//! How a provider's reply ends and what its refusals mean, on every route. A
//! loopback server plays the providers.

use std::sync::{Arc, Mutex};

use axum::Router;
use axum::extract::State;
use axum::http::{StatusCode, header};
use axum::response::{IntoResponse, Response};
use pirc_protocol::{
    AssistantContent, AssistantDelta, AssistantMessage, InferenceRequest, Models, StopReason,
};
use pirc_providers::Inference;
use serde_json::{Value, json};
use tokio::net::TcpListener;

const INTERRUPTED: &str =
    "The reply was interrupted: the connection terminated before the provider finished it.";
const NOT_A_STREAM: &str = "The provider's answer was not an event stream.";
const OVERLOADED: &str = "Model provider is overloaded.";
/// A token with an account claim, which only the loopback server sees.
const CODEX_KEY: &str =
    "h.eyJodHRwczovL2FwaS5vcGVuYWkuY29tL2F1dGgiOnsiY2hhdGdwdF9hY2NvdW50X2lkIjoiYWNjdF8xIn19.s";

const ROUTES: [&str; 7] = [
    "chat",
    "completions",
    "anthropic",
    "native-anthropic",
    "responses",
    "codex",
    "plan",
];

type Reply = Arc<Mutex<(u16, &'static str, String)>>;

async fn answer(State(reply): State<Reply>) -> Response {
    let (status, kind, body) = reply.lock().unwrap().clone();
    let status = StatusCode::from_u16(status).unwrap();
    (status, [(header::CONTENT_TYPE, kind)], body).into_response()
}

struct Provider {
    base: String,
    reply: Reply,
    inference: Inference,
}

impl Provider {
    async fn start() -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let base = format!("http://{}", listener.local_addr().unwrap());
        let reply: Reply = Arc::new(Mutex::new((200, "text/event-stream", String::new())));
        let app = Router::new().fallback(answer).with_state(reply.clone());
        tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
        Self {
            base,
            reply,
            inference: Inference::with_cache_retention(false),
        }
    }

    fn streams(&self, body: String) {
        *self.reply.lock().unwrap() = (200, "text/event-stream", body);
    }

    fn replies(&self, status: u16, kind: &'static str, body: impl Into<String>) {
        *self.reply.lock().unwrap() = (status, kind, body.into());
    }

    async fn ask(&self, route: &str, compat: Value) -> AssistantMessage {
        let (api, pi_provider, key) = match route {
            "chat" => ("openai-chat", None, "test-key"),
            "completions" => ("openai-completions", None, "test-key"),
            "anthropic" => ("anthropic-messages", Some("anthropic"), "test-key"),
            "native-anthropic" => ("anthropic-messages", None, "test-key"),
            "responses" => ("openai-responses", Some("openai"), "test-key"),
            "codex" => ("openai-codex-responses", Some("openai-codex"), CODEX_KEY),
            "plan" => ("openai-codex-responses", Some("openai-codex"), "test-token"),
            other => panic!("{other}"),
        };
        let mut compat = compat;
        if route == "plan" {
            compat["chatgptPlan"] = json!(true);
        }
        let mut provider = json!({ "api": api, "baseUrl": self.base, "apiKey": key,
            "compat": compat, "models": [{ "id": "m", "contextWindow": 100000,
            "maxTokens": 1000 }] });
        if let Some(pi) = pi_provider {
            provider["piProvider"] = json!(pi);
        }
        let models: Models =
            serde_json::from_value(json!({ "providers": { "p": provider } })).unwrap();
        let request: InferenceRequest = serde_json::from_value(json!({
            "providerName": "p", "modelId": "m", "systemPrompt": "s",
            "messages": [{ "role": "user", "content": "Go.", "timestamp": 1 }],
            "tools": [], "thinking": "off", "sessionId": "s1" }))
        .unwrap();
        let mut ignore = |_: &AssistantDelta, _: &AssistantMessage| {};
        self.inference
            .run(&models, &request, "node", &mut ignore)
            .await
    }
}

fn events(list: &[Value]) -> String {
    list.iter()
        .map(|event| match event.get("type").and_then(Value::as_str) {
            Some(kind) => format!("event: {kind}\ndata: {event}\n\n"),
            None => format!("data: {event}\n\n"),
        })
        .collect()
}

/// The events of an answer "Hello" without and with its end signal.
fn hello(route: &str) -> (Vec<Value>, String) {
    match route {
        "chat" | "completions" => (
            vec![json!({ "choices": [{ "delta": { "content": "Hello" } }] })],
            events(&[json!({ "choices": [{ "delta": {}, "finish_reason": "stop" }] })]),
        ),
        "anthropic" | "native-anthropic" => (
            vec![
                json!({ "type": "message_start", "message": { "id": "msg_1",
                    "usage": { "input_tokens": 1, "output_tokens": 1 } } }),
                json!({ "type": "content_block_start", "index": 0,
                    "content_block": { "type": "text", "text": "" } }),
                json!({ "type": "content_block_delta", "index": 0,
                    "delta": { "type": "text_delta", "text": "Hello" } }),
                json!({ "type": "content_block_stop", "index": 0 }),
                json!({ "type": "message_delta", "delta": { "stop_reason": "end_turn" },
                    "usage": { "output_tokens": 1 } }),
            ],
            events(&[json!({ "type": "message_stop" })]),
        ),
        _ => (
            vec![
                json!({ "type": "response.output_item.added", "output_index": 0,
                    "item": { "type": "message", "id": "msg_o", "role": "assistant",
                    "content": [] } }),
                json!({ "type": "response.content_part.added", "output_index": 0,
                    "part": { "type": "output_text", "text": "" } }),
                json!({ "type": "response.output_text.delta", "output_index": 0,
                    "delta": "Hello" }),
            ],
            events(&[
                json!({ "type": "response.completed", "response": { "id": "r",
                "status": "completed", "usage": { "input_tokens": 1, "output_tokens": 1,
                "total_tokens": 2 } } }),
            ]),
        ),
    }
}

fn text(message: &AssistantMessage) -> String {
    message
        .content
        .iter()
        .filter_map(|part| match part {
            AssistantContent::Text { text, .. } => Some(text.as_str()),
            _ => None,
        })
        .collect()
}

#[tokio::test]
async fn a_cut_answer_keeps_its_text_and_is_interrupted() {
    let server = Provider::start().await;
    for route in ROUTES {
        let (start, end) = hello(route);
        server.streams(events(&start) + &end);
        let whole = server.ask(route, json!({})).await;
        assert_eq!(whole.stop_reason, StopReason::Stop, "{route}: {whole:?}");

        server.streams(events(&start));
        let cut = server.ask(route, json!({})).await;
        assert_eq!(cut.stop_reason, StopReason::Error, "{route}: {cut:?}");
        assert_eq!(text(&cut), "Hello", "{route}");
        let expected = if route == "plan" {
            "The ChatGPT reply ended early (connection terminated)."
        } else {
            INTERRUPTED
        };
        assert_eq!(cut.error_message.as_deref(), Some(expected), "{route}");
    }
}

#[tokio::test]
async fn a_server_that_sends_no_end_event_can_be_declared() {
    let server = Provider::start().await;
    // The ChatGPT plan is one known service; the flag is for other servers.
    for route in ROUTES.into_iter().filter(|route| *route != "plan") {
        server.streams(events(&hello(route).0));
        let reply = server.ask(route, json!({ "sendsNoEndEvent": true })).await;
        assert_eq!(reply.stop_reason, StopReason::Stop, "{route}: {reply:?}");
        assert_eq!(text(&reply), "Hello", "{route}");
    }
}

#[tokio::test]
async fn a_success_that_is_not_a_stream_is_an_error() {
    let server = Provider::start().await;
    for route in ROUTES {
        for (kind, body) in [
            ("text/html", "<html><body>Sign in</body></html>"),
            ("application/json", r#"{"choices":[]}"#),
            ("text/event-stream", ""),
        ] {
            server.replies(200, kind, body);
            for compat in [json!({}), json!({ "sendsNoEndEvent": true })] {
                let reply = server.ask(route, compat).await;
                assert_eq!(reply.stop_reason, StopReason::Error, "{route} {kind}");
                assert_eq!(
                    reply.error_message.as_deref(),
                    Some(NOT_A_STREAM),
                    "{route} {kind}"
                );
            }
        }
    }
}

/// What llama.cpp, GitHub Copilot, Groq, xAI and Kimi say of a request that
/// does not fit.
const TOO_LONG: [&str; 6] = [
    "the request exceeds the available context size, try increasing it",
    "request (9000 tokens) exceeds the available context size (8192 tokens), try increasing it",
    "prompt token count of 150000 exceeds the limit of 128000",
    "Please reduce the length of the messages or completion.",
    "This model's maximum prompt length is 131072 but the request contains 537812 tokens.",
    "Invalid request: Your request exceeded model token limit: 262144 (requested: 291351)",
];

#[tokio::test]
async fn a_request_that_is_too_long_is_recognised() {
    let server = Provider::start().await;
    for sentence in TOO_LONG {
        let body = json!({ "error": { "message": sentence, "type": "invalid_request_error" } });
        server.replies(400, "application/json", body.to_string());
        // The plan's refusals are read by their code alone, and the Codex
        // route words its own.
        for route in ROUTES.into_iter().filter(|route| *route != "plan") {
            let reply = server.ask(route, json!({})).await;
            let message = reply.error_message.unwrap_or_default();
            assert_eq!(
                message.trim_end_matches('.'),
                "Model context window exceeded",
                "{route}: {sentence}"
            );
        }
    }
}

/// The event each route gets when the service is too busy mid-reply.
fn overload(route: &str) -> Value {
    match route {
        "anthropic" | "native-anthropic" => json!({ "type": "error",
            "error": { "type": "overloaded_error", "message": "Try again later." } }),
        "chat" | "completions" => json!({ "error": { "type": "overloaded_error",
            "message": "The engine is currently overloaded." } }),
        "responses" => json!({ "type": "error", "code": "server_is_overloaded",
            "message": "Our servers are currently overloaded." }),
        _ => json!({ "type": "response.failed", "response": { "error": {
            "code": "server_is_overloaded", "message": "Try again later." } } }),
    }
}

#[tokio::test]
async fn an_overload_in_the_middle_of_a_reply_can_be_tried_again() {
    let server = Provider::start().await;
    for route in ROUTES.into_iter().filter(|route| *route != "plan") {
        let mut list = hello(route).0;
        list.push(overload(route));
        server.streams(events(&list));
        let reply = server.ask(route, json!({})).await;
        assert_eq!(reply.stop_reason, StopReason::Error, "{route}");
        let message = reply.error_message.unwrap_or_default();
        assert_eq!(message, OVERLOADED, "{route}");
    }
}

#[tokio::test]
async fn an_unknown_refusal_gives_the_code_and_reason() {
    let server = Provider::start().await;
    let body = json!({ "error": { "code": "model_not_found", "type": "invalid_request_error",
        "message": "No model m for test-key at http://10.0.0.1/v1" } });
    server.replies(404, "application/json", body.to_string());
    for route in ROUTES {
        let reply = server.ask(route, json!({})).await;
        let message = reply.error_message.unwrap_or_default();
        assert!(
            message.ends_with("Provider said: [model_not_found] No model m for [removed] at [link]")
                // The subscriptions' keys are other ones, so this text stays.
                || matches!(route, "codex" | "plan")
                    && message.ends_with("[model_not_found] No model m for test-key at [link]"),
            "{route}: {message}"
        );
    }
}

/// A provider without balance and one without the model say so in pirc's own
/// words, which the agent reads to move on to a fallback model. Another 404,
/// as a wrong address gives, is not taken for a missing model.
#[tokio::test]
async fn no_balance_and_a_missing_model_are_told_apart() {
    const NO_BALANCE: &str = "Model provider request failed (HTTP 402): no balance left.";
    const NO_MODEL: &str = "Model provider request failed (HTTP 404): the model was not found.";
    let server = Provider::start().await;
    let own_words = |reply: AssistantMessage| {
        assert_eq!(reply.stop_reason, StopReason::Error);
        let message = reply.error_message.unwrap_or_default();
        message.split(" Provider said: ").next().unwrap().to_owned()
    };
    for (status, body, expected) in [
        (
            402,
            json!({ "error": { "message": "Insufficient Balance" } }).to_string(),
            Some(NO_BALANCE),
        ),
        (
            402,
            json!({ "error": { "message": "Quota used up, lower max_tokens" } }).to_string(),
            Some(NO_BALANCE),
        ),
        (
            404,
            json!({ "error": { "code": "model_not_found", "message": "Gone." } }).to_string(),
            Some(NO_MODEL),
        ),
        (
            404,
            json!({ "type": "error", "error": { "type": "not_found_error",
                "message": "model: m" } })
            .to_string(),
            Some(NO_MODEL),
        ),
        (
            404,
            json!({ "error": "model 'm' not found" }).to_string(),
            Some(NO_MODEL),
        ),
        (404, json!({ "detail": "Not Found" }).to_string(), None),
        (
            404,
            json!({ "error": { "message": "Invalid URL (POST /v1/x)" } }).to_string(),
            None,
        ),
        (404, "404 page not found".to_owned(), None),
    ] {
        server.replies(status, "application/json", body.clone());
        for route in ROUTES {
            let said = own_words(server.ask(route, json!({})).await);
            match expected {
                Some(expected) => assert_eq!(said, expected, "{route} {body}"),
                None => assert!(
                    said != NO_BALANCE && said != NO_MODEL,
                    "{route} {body}: {said}"
                ),
            }
        }
    }
}
