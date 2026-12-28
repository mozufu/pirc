//! A conversation whose last answer holds thinking and text goes on with
//! another model, an OpenAI one: after Claude, and after another OpenAI model
//! of the same provider. A loopback server plays the providers. As the
//! Responses API does, it refuses an `input` with two items of the same id;
//! the message is the one quoted in the public report earendil-works/pi#5148.

use axum::Router;
use axum::body::Bytes;
use axum::extract::State;
use axum::http::{StatusCode, Uri, header};
use axum::response::{IntoResponse, Response};
use pirc_protocol::{
    AssistantDelta, AssistantMessage, InferenceRequest, Message, Models, StopReason, ThinkingLevel,
};
use pirc_providers::Inference;
use serde_json::{Value, json};
use tokio::net::TcpListener;
use tokio::sync::mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel};

/// A token with an account claim, which only the loopback server sees.
const CODEX_KEY: &str =
    "h.eyJodHRwczovL2FwaS5vcGVuYWkuY29tL2F1dGgiOnsiY2hhdGdwdF9hY2NvdW50X2lkIjoiYWNjdF8xIn19.s";

fn events(list: &[Value]) -> String {
    list.iter()
        .map(|event| {
            let kind = event["type"].as_str().unwrap();
            format!("event: {kind}\ndata: {event}\n\n")
        })
        .collect()
}

/// Claude's answer: a thinking block when it was asked to think, then text.
fn claude(body: &Value) -> String {
    let thinks = matches!(
        body["thinking"]["type"].as_str(),
        Some("adaptive" | "enabled")
    );
    let mut list = vec![json!({ "type": "message_start",
        "message": { "id": "msg_c", "usage": { "input_tokens": 1, "output_tokens": 1 } } })];
    if thinks {
        list.extend([
            json!({ "type": "content_block_start", "index": 0,
                "content_block": { "type": "thinking", "thinking": "" } }),
            json!({ "type": "content_block_delta", "index": 0,
                "delta": { "type": "thinking_delta", "thinking": "Let me see." } }),
            json!({ "type": "content_block_delta", "index": 0,
                "delta": { "type": "signature_delta", "signature": "c2ln" } }),
            json!({ "type": "content_block_stop", "index": 0 }),
        ]);
    }
    let index = u8::from(thinks);
    list.extend([
        json!({ "type": "content_block_start", "index": index,
            "content_block": { "type": "text", "text": "" } }),
        json!({ "type": "content_block_delta", "index": index,
            "delta": { "type": "text_delta", "text": "Hello." } }),
        json!({ "type": "content_block_stop", "index": index }),
        json!({ "type": "message_delta", "delta": { "stop_reason": "end_turn" },
            "usage": { "output_tokens": 1 } }),
        json!({ "type": "message_stop" }),
    ]);
    events(&list)
}

/// The OpenAI answer, or the API's error for a repeated item id.
fn openai(body: &Value) -> Result<String, String> {
    let mut seen = Vec::new();
    for item in body["input"].as_array().unwrap() {
        if let Some(id) = item["id"].as_str() {
            if seen.contains(&id) {
                return Err(format!(
                    "Duplicate item found with id {id}. Remove duplicate items from your input and try again."
                ));
            }
            seen.push(id);
        }
    }
    let summary = json!({ "type": "summary_text", "text": "Let me see." });
    let reasoning = json!({ "type": "reasoning", "id": "rs_o", "summary": [summary],
        "encrypted_content": "ZW5j" });
    let message = json!({ "type": "message", "id": "msg_o", "role": "assistant",
        "status": "completed", "content": [{ "type": "output_text", "text": "Sure." }] });
    let mut list = vec![json!({ "type": "response.created", "response": { "id": "resp_1" } })];
    // The model that is replaced thinks aloud (a reasoning summary).
    if body["model"] == "gpt-first" && body["reasoning"]["effort"] != "none" {
        list.extend([
            json!({ "type": "response.output_item.added", "output_index": 0,
                "item": { "type": "reasoning", "id": "rs_o", "summary": [] } }),
            json!({ "type": "response.reasoning_summary_part.added", "output_index": 0,
                "part": { "type": "summary_text", "text": "" } }),
            json!({ "type": "response.reasoning_summary_text.delta", "output_index": 0,
                "delta": "Let me see." }),
            json!({ "type": "response.output_item.done", "output_index": 0, "item": reasoning }),
        ]);
    }
    list.extend([
        json!({ "type": "response.output_item.added", "output_index": 1,
            "item": { "type": "message", "id": "msg_o", "role": "assistant", "content": [] } }),
        json!({ "type": "response.content_part.added", "output_index": 1,
            "part": { "type": "output_text", "text": "" } }),
        json!({ "type": "response.output_text.delta", "output_index": 1, "delta": "Sure." }),
        json!({ "type": "response.output_item.done", "output_index": 1, "item": message }),
        json!({ "type": "response.completed", "response": { "id": "resp_1",
            "status": "completed", "usage": { "input_tokens": 1, "output_tokens": 1,
            "total_tokens": 2 } } }),
    ]);
    Ok(events(&list))
}

async fn answer(State(tx): State<UnboundedSender<Value>>, uri: Uri, body: Bytes) -> Response {
    let body: Value = serde_json::from_slice(&body).unwrap();
    let reply = if uri.path() == "/v1/messages" {
        Ok(claude(&body))
    } else {
        openai(&body)
    };
    tx.send(body).unwrap();
    match reply {
        Ok(stream) => ([(header::CONTENT_TYPE, "text/event-stream")], stream).into_response(),
        Err(message) => {
            println!("the server answers 400: {message}");
            let error = json!({ "error": { "message": message, "type": "invalid_request_error" } });
            (StatusCode::BAD_REQUEST, error.to_string()).into_response()
        }
    }
}

struct Chat {
    inference: Inference,
    models: Models,
    bodies: UnboundedReceiver<Value>,
    history: Vec<Message>,
}

impl Chat {
    async fn new() -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let base = format!("http://{}", listener.local_addr().unwrap());
        let (tx, bodies) = unbounded_channel();
        let app = Router::new().fallback(answer).with_state(tx);
        tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
        let model = |id: &str| {
            json!({ "id": id, "reasoning": true, "contextWindow": 200000, "maxTokens": 32000,
            "thinkingLevelMap": { "off": "none" } })
        };
        let gpt = json!([model("gpt-second"), model("gpt-first")]);
        let models = json!({ "providers": {
            "claude": { "api": "anthropic-messages", "piProvider": "anthropic", "baseUrl": base,
                "apiKey": "test-key", "models": [model("claude-sonnet-4-6")] },
            "openai": { "api": "openai-responses", "piProvider": "openai",
                "baseUrl": format!("{base}/v1"), "apiKey": "test-key", "models": gpt },
            "codex": { "api": "openai-codex-responses", "piProvider": "openai-codex",
                "baseUrl": base, "apiKey": CODEX_KEY, "models": gpt },
            // The official ChatGPT sign-in, which sends Responses requests.
            "plan": { "api": "openai-codex-responses", "piProvider": "openai-codex",
                "baseUrl": format!("{base}/v1"), "apiKey": "test-token", "models": gpt,
                "compat": { "chatgptPlan": true } },
        } });
        Self {
            inference: Inference::with_cache_retention(false),
            models: serde_json::from_value(models).unwrap(),
            bodies,
            history: Vec::new(),
        }
    }

    /// One turn; the request body and the reply.
    async fn turn(
        &mut self,
        (provider, model): (&str, &str),
        level: ThinkingLevel,
    ) -> (Value, AssistantMessage) {
        let user = json!({ "role": "user", "content": "Go on.", "timestamp": 1 });
        self.history.push(serde_json::from_value(user).unwrap());
        let mut request: InferenceRequest = serde_json::from_value(json!({
            "providerName": provider, "modelId": model,
            "systemPrompt": "s", "messages": [], "tools": [], "thinking": level,
            "sessionId": "0123456789abcdef" }))
        .unwrap();
        request.messages = self.history.clone();
        let mut ignore = |_: &AssistantDelta, _: &AssistantMessage| {};
        let reply = self
            .inference
            .run(&self.models, &request, "chat", &mut ignore)
            .await;
        self.history.push(Message::Assistant(reply.clone()));
        (self.bodies.try_recv().expect("a request"), reply)
    }
}

const CLAUDE: (&str, &str) = ("claude", "claude-sonnet-4-6");

/// `first` answers at `level`, then `second` answers. Returns the ids in the
/// second request's `input` and what became of it.
async fn switch(
    first: (&str, &str),
    level: ThinkingLevel,
    second: (&str, &str),
) -> (Vec<String>, AssistantMessage) {
    let mut chat = Chat::new().await;
    let (_, reply) = chat.turn(first, level).await;
    assert_eq!(reply.stop_reason, StopReason::Stop, "{first:?} answers");
    let blocks = if level == ThinkingLevel::Off { 1 } else { 2 };
    assert_eq!(reply.content.len(), blocks, "{first:?} at {level:?}");
    let (body, reply) = chat.turn(second, ThinkingLevel::Low).await;
    let ids = body["input"]
        .as_array()
        .unwrap()
        .iter()
        .filter_map(|item| item["id"].as_str().map(str::to_owned))
        .collect();
    println!("{first:?} -> {second:?} input: {}", body["input"]);
    (ids, reply)
}

type Model = (&'static str, &'static str);

/// From Claude, and from one model to another of the same provider.
const SWITCHES: [(Model, Model); 6] = [
    (CLAUDE, ("openai", "gpt-second")),
    (CLAUDE, ("codex", "gpt-second")),
    (("openai", "gpt-first"), ("openai", "gpt-second")),
    (("codex", "gpt-first"), ("codex", "gpt-second")),
    (CLAUDE, ("plan", "gpt-second")),
    (("plan", "gpt-first"), ("plan", "gpt-second")),
];

#[tokio::test]
async fn an_openai_model_goes_on_after_another_model_thought() {
    let mut refused = Vec::new();
    for (first, second) in SWITCHES {
        let (ids, reply) = switch(first, ThinkingLevel::Low, second).await;
        if reply.stop_reason != StopReason::Stop {
            refused.push((first, second, ids, reply.error_message));
        }
    }
    assert!(
        refused.is_empty(),
        "the turn after the model change was refused: {refused:#?}"
    );
}

/// Only the thinking of the first answer is missing.
#[tokio::test]
async fn control_an_openai_model_goes_on_after_an_answer_without_thinking() {
    for (first, second) in SWITCHES {
        let (ids, reply) = switch(first, ThinkingLevel::Off, second).await;
        assert_eq!(ids.len(), 1, "{first:?} {second:?}");
        assert_eq!(reply.stop_reason, StopReason::Stop, "{first:?} {second:?}");
    }
}

/// Only the model change is missing.
#[tokio::test]
async fn control_the_same_model_goes_on_after_its_own_thinking() {
    for model in [CLAUDE, ("openai", "gpt-first"), ("codex", "gpt-first")] {
        let mut chat = Chat::new().await;
        chat.turn(model, ThinkingLevel::Low).await;
        let (_, reply) = chat.turn(model, ThinkingLevel::Low).await;
        assert_eq!(reply.stop_reason, StopReason::Stop, "{model:?}");
    }
}
