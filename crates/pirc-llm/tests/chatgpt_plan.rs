#![cfg(feature = "openai-responses")]
//! The ChatGPT plan route against a local stand-in for the Responses API.

use std::sync::{Arc, Mutex};

use axum::Router;
use axum::body::Bytes;
use axum::extract::State;
use axum::http::{HeaderMap, StatusCode, Uri};
use axum::response::IntoResponse;
use pirc_llm::types::{
    CHATGPT_USAGE_LIMIT_MESSAGE, Message, ModelApi, StopReason, ThinkingLevel, ToolSpec,
};
use pirc_llm::{
    Auth, Context, ErrorKind, ResolvedEndpoint, ResolvedModel, Route, RunOutcome, RunRequest,
    Termination, Transport,
};
use serde_json::{Value, json};
use tokio::sync::watch;

#[derive(Default)]
struct Script {
    status: u16,
    reply: String,
    /// `(path, headers, body)`.
    requests: Vec<(String, HeaderMap, Value)>,
}

async fn respond(
    State(script): State<Arc<Mutex<Script>>>,
    uri: Uri,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    let mut script = script.lock().unwrap();
    script.requests.push((
        uri.path().to_owned(),
        headers,
        serde_json::from_slice(&body).unwrap_or(Value::Null),
    ));
    (
        StatusCode::from_u16(script.status).unwrap(),
        [("content-type", "text/event-stream")],
        script.reply.clone(),
    )
}

async fn server(status: u16, reply: &str) -> (String, Arc<Mutex<Script>>) {
    let script = Arc::new(Mutex::new(Script {
        status,
        reply: reply.to_owned(),
        requests: Vec::new(),
    }));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}/v1", listener.local_addr().unwrap());
    let app = Router::new().fallback(respond).with_state(script.clone());
    tokio::spawn(async move { axum::serve(listener, app).await });
    (base, script)
}

fn client() -> reqwest::Client {
    let tls = rustls::ClientConfig::builder_with_provider(Arc::new(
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

fn events(list: &[Value]) -> String {
    list.iter()
        .map(|event| format!("data: {event}\n\n"))
        .collect()
}

fn text_reply(last: Value) -> String {
    events(&[
        json!({"type":"response.created","response":{"id":"resp_1"}}),
        json!({"type":"response.output_item.added","output_index":0,
            "item":{"type":"message","id":"msg_1","role":"assistant","content":[]}}),
        json!({"type":"response.content_part.added","output_index":0,"content_index":0,
            "part":{"type":"output_text","text":""}}),
        json!({"type":"response.output_text.delta","output_index":0,"content_index":0,
            "delta":"Hello"}),
        json!({"type":"response.output_item.done","output_index":0,
            "item":{"type":"message","id":"msg_1","role":"assistant",
                "content":[{"type":"output_text","text":"Hello"}]}}),
        last,
    ])
}

fn completed() -> Value {
    json!({"type":"response.completed","response":{"id":"resp_1","status":"completed",
        "usage":{"input_tokens":12,"output_tokens":3,"total_tokens":15,
            "input_tokens_details":{"cached_tokens":4}}}})
}

struct Run<'a> {
    base: &'a str,
    reasoning: bool,
    messages: Vec<Message>,
    tools: Vec<ToolSpec>,
}

impl<'a> Run<'a> {
    fn new(base: &'a str) -> Self {
        Self {
            base,
            reasoning: true,
            messages: vec![
                serde_json::from_value(json!({"role":"user","content":"Hi","timestamp":0}))
                    .unwrap(),
            ],
            tools: vec![ToolSpec {
                name: "read".to_owned(),
                description: "Read a file".to_owned(),
                parameters: serde_json::from_value(json!({"type":"object","properties":{}}))
                    .unwrap(),
            }],
        }
    }

    async fn send(&self) -> RunOutcome {
        let mut endpoint =
            ResolvedEndpoint::new(ModelApi::OpenaiResponses, "openai-codex", self.base);
        endpoint.managed_credentials = true;
        // Configured output limits and headers have no way into the request.
        endpoint
            .headers
            .insert("x-configured".to_owned(), "no".to_owned());
        endpoint
            .compat
            .insert("supportsDeveloperRole".to_owned(), json!(false));
        let mut model = ResolvedModel::new("gpt-test", 128_000);
        model.reasoning = self.reasoning;
        let mut request = RunRequest::new("oauth:openai-codex", &endpoint, &model);
        request.auth = Auth::Key("access-token-secret");
        request.context = Context {
            system_prompt: "Be brief.",
            messages: &self.messages,
            tools: &self.tools,
        };
        request.options.thinking = ThinkingLevel::High;
        request.options.session_id = "[\"node\",\"session\",\"oauth:openai-codex\"]";
        request.options.max_tokens = Some(1024);
        let (_cancel, receiver) = watch::channel(0);
        Transport::new(client(), true)
            .run_request(Route::ChatGptPlan, &request, receiver, &mut |_, _| {})
            .await
    }
}

/// The reply's own error text, as a host reads it.
fn error_of(outcome: &RunOutcome) -> String {
    let message = outcome.clone().into_legacy_message();
    assert_eq!(message.stop_reason, StopReason::Error);
    message.error_message.unwrap()
}

#[tokio::test(flavor = "current_thread")]
async fn sends_only_fields_plan_use_accepts() {
    let (base, script) = server(200, &text_reply(completed())).await;
    let outcome = Run::new(&base).send().await;
    assert_eq!(outcome.message.stop_reason, StopReason::Stop);
    assert_eq!(outcome.message.api, "openai-responses");
    assert_eq!(outcome.message.usage.input, 8);
    assert_eq!(outcome.message.usage.cache_read, 4);
    assert_eq!(outcome.message.usage.output, 3);

    let script = script.lock().unwrap();
    let (path, headers, body) = &script.requests[0];
    assert_eq!(path, "/v1/responses");
    assert_eq!(headers["authorization"], "Bearer access-token-secret");
    for legacy in [
        "chatgpt-account-id",
        "originator",
        "openai-beta",
        "session_id",
        "x-configured",
    ] {
        assert!(!headers.contains_key(legacy), "{legacy}");
    }
    let mut fields: Vec<&str> = body
        .as_object()
        .unwrap()
        .keys()
        .map(String::as_str)
        .collect();
    fields.sort_unstable();
    assert_eq!(
        fields,
        [
            "include",
            "input",
            "instructions",
            "model",
            "parallel_tool_calls",
            "prompt_cache_key",
            "reasoning",
            "store",
            "stream",
            "text",
            "tool_choice",
            "tools",
        ]
    );
    assert_eq!(body["store"], false);
    assert_eq!(body["stream"], true);
    assert_eq!(body["instructions"], "Be brief.");
    assert_eq!(body["tools"][0]["type"], "function");
    assert!(body["prompt_cache_key"].as_str().unwrap().len() <= 64);
    assert!(!body["prompt_cache_key"].as_str().unwrap().contains("node"));
    let input = body["input"].as_array().unwrap();
    assert!(input.iter().all(|item| item["role"] != "system"));
}

#[tokio::test(flavor = "current_thread")]
async fn a_model_without_reasoning_sends_no_reasoning_fields() {
    let (base, script) = server(200, &text_reply(completed())).await;
    let mut run = Run::new(&base);
    run.reasoning = false;
    run.tools.clear();
    assert_eq!(run.send().await.message.stop_reason, StopReason::Stop);
    let body = script.lock().unwrap().requests[0].2.clone();
    for field in ["reasoning", "include", "text", "tools"] {
        assert!(body.get(field).is_none(), "{field}");
    }
}

#[tokio::test(flavor = "current_thread")]
async fn only_a_terminal_event_ends_a_reply() {
    // The stream ends without one.
    let (base, _) = server(200, &text_reply(json!({"type":"response.in_progress"}))).await;
    let outcome = Run::new(&base).send().await;
    assert_eq!(
        error_of(&outcome),
        "The ChatGPT reply ended early (connection terminated)."
    );
    assert_eq!(
        serde_json::to_value(&outcome.message.content).unwrap()[0]["text"],
        "Hello"
    );

    // Cut short at the model's own output limit.
    let cut = |reason: &str| {
        json!({"type":"response.incomplete","response":{"status":"incomplete",
            "incomplete_details":{"reason":reason}}})
    };
    let (base, _) = server(200, &text_reply(cut("max_output_tokens"))).await;
    let outcome = Run::new(&base).send().await;
    assert_eq!(outcome.message.stop_reason, StopReason::Length);
    let (base, _) = server(200, &text_reply(cut("content_filter"))).await;
    let outcome = Run::new(&base).send().await;
    assert_eq!(error_of(&outcome), "ChatGPT could not complete the reply.");
}

/// Every documented code: the status it arrives with and its message.
const CODES: [(&str, u16, &str); 9] = [
    (
        "subscription_sharing_user_not_eligible",
        403,
        "ChatGPT plan use is not available for this account or workspace.",
    ),
    (
        "subscription_sharing_usage_limit_exceeded",
        429,
        CHATGPT_USAGE_LIMIT_MESSAGE,
    ),
    (
        "subscription_sharing_usage_unavailable",
        503,
        "ChatGPT could not check your plan usage (HTTP 503). Try again shortly.",
    ),
    (
        "subscription_sharing_user_unavailable",
        503,
        "ChatGPT could not read your account right now (HTTP 503). Try again shortly.",
    ),
    (
        "subscription_sharing_unsupported_capability",
        400,
        "ChatGPT plan use does not support part of this request (HTTP 400). Field: tools[0]",
    ),
    (
        "subscription_sharing_route_not_supported",
        403,
        "ChatGPT plan use does not allow this kind of request (HTTP 403).",
    ),
    (
        "subscription_sharing_invalid_user",
        401,
        "ChatGPT did not accept this sign-in. Sign in again in Settings, under model providers.",
    ),
    (
        "chatpass_v2_scope_not_authorized",
        403,
        "This ChatGPT sign-in does not permit the request (HTTP 403).",
    ),
    (
        "chatpass_v2_invalid_authorization_context",
        403,
        "This ChatGPT sign-in does not permit the request (HTTP 403).",
    ),
];

#[tokio::test(flavor = "current_thread")]
async fn each_error_code_has_its_own_words_before_and_during_the_stream() {
    for (code, status, expected) in CODES {
        let error = json!({"code":code,"param":"tools[0]","message":"service-text"});
        let refused = json!({ "error": error }).to_string();
        let failed = events(&[
            json!({"type":"response.failed","response":{"status":"failed","error":error}}),
        ]);
        let stream_error = events(&[json!({"type":"error","error":error})]);
        for (status, body) in [(status, refused), (200, failed), (200, stream_error)] {
            let (base, script) = server(status, &body).await;
            let outcome = Run::new(&base).send().await;
            let message = error_of(&outcome);
            assert_eq!(message, expected, "{code}");
            assert_eq!(script.lock().unwrap().requests.len(), 1, "{code}");
        }
    }
}

#[tokio::test(flavor = "current_thread")]
async fn other_refusals_show_no_service_text_and_are_not_retried_here() {
    for (status, body, expected) in [
        (
            400,
            r#"{"detail":"service-text"}"#,
            "Model provider request failed (HTTP 400).",
        ),
        (
            422,
            r#"{"error":{"code":"unknown","message":"service-text"}}"#,
            "Model provider request failed (HTTP 422).",
        ),
        (
            400,
            r#"{"error":{"code":"context_length_exceeded"}}"#,
            "Model context window exceeded.",
        ),
        (
            400,
            "service-text",
            "Model provider request failed (HTTP 400).",
        ),
        (
            401,
            "service-text",
            "ChatGPT did not accept the access token (HTTP 401). Sign in again in Settings, under model providers.",
        ),
        (
            403,
            r#"{"detail":"service-text"}"#,
            "ChatGPT refused the request for this account or region (HTTP 403).",
        ),
        (
            429,
            "service-text",
            "Model provider request failed (HTTP 429).",
        ),
        (
            500,
            "service-text",
            "Model provider request failed (HTTP 500).",
        ),
    ] {
        let (base, script) = server(status, body).await;
        let outcome = Run::new(&base).send().await;
        assert_eq!(error_of(&outcome), expected);
        let Termination::Failed(error) = &outcome.termination else {
            panic!("a failure");
        };
        if expected != "Model context window exceeded." && status != 429 {
            assert_eq!(error.kind(), ErrorKind::Http);
        }
        assert_eq!(error.status(), Some(status));
        assert_eq!(script.lock().unwrap().requests.len(), 1);
        let printed = format!("{outcome:?}");
        assert!(!printed.contains("service-text"), "{printed}");
        assert!(!printed.contains("access-token-secret"), "{printed}");
    }
}

#[tokio::test(flavor = "current_thread")]
async fn a_field_name_that_would_read_as_retryable_is_left_out() {
    let body = json!({"error":{"code":"subscription_sharing_unsupported_capability",
        "param":"options.timeout"}})
    .to_string();
    let (base, _) = server(400, &body).await;
    let outcome = Run::new(&base).send().await;
    assert_eq!(
        error_of(&outcome),
        "ChatGPT plan use does not support part of this request (HTTP 400)."
    );
}

#[tokio::test(flavor = "current_thread")]
async fn missing_credentials_send_nothing() {
    let (base, script) = server(200, "").await;
    let mut endpoint = ResolvedEndpoint::new(ModelApi::OpenaiResponses, "openai-codex", &base);
    endpoint.managed_credentials = true;
    let model = ResolvedModel::new("gpt-test", 1);
    let request = RunRequest::new("oauth:openai-codex", &endpoint, &model);
    let (_cancel, receiver) = watch::channel(0);
    let outcome = Transport::new(client(), false)
        .run_request(Route::ChatGptPlan, &request, receiver, &mut |_, _| {})
        .await;
    assert_eq!(error_of(&outcome), "Model credentials are unavailable.");
    assert!(script.lock().unwrap().requests.is_empty());
}
