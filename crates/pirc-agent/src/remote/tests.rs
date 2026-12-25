//! `inference-transport.test.ts` (the agent's side) and the catalog part of
//! `agent-remote-inference.test.ts`, against a stand-in for the node's
//! inference socket.

use std::sync::{Arc, Mutex};

use pirc_protocol::{Message, ThinkingLevel, UserBlock, UserContent};
use serde_json::json;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::UnixListener;

use super::*;
use crate::signal::{AbortController, AbortSignal};

const TOKEN: &str = "inference-token";

#[derive(Clone, Debug)]
struct Seen {
    head: String,
    body: Vec<u8>,
}

/// What the stand-in answers: raw pieces written in order, then either
/// closing or holding the connection until the client goes.
#[derive(Clone)]
struct Reply {
    pieces: Vec<Vec<u8>>,
    hang: bool,
}

fn ndjson(lines: &[Value]) -> Reply {
    let body: String = lines.iter().map(|line| format!("{line}\n")).collect();
    Reply {
        pieces: vec![
            format!(
                "HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson\r\nContent-Length: {}\r\n\r\n",
                body.len()
            )
            .into_bytes(),
            body.into_bytes(),
        ],
        hang: false,
    }
}

/// A chunked response whose chunks are these byte pieces.
fn chunked(pieces: &[&[u8]], hang: bool) -> Reply {
    let mut out = vec![b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n".to_vec()];
    for piece in pieces {
        let mut chunk = format!("{:x};ext=1\r\n", piece.len()).into_bytes();
        chunk.extend_from_slice(piece);
        chunk.extend_from_slice(b"\r\n");
        out.push(chunk);
    }
    if !hang {
        out.push(b"0\r\nTrailer: x\r\n\r\n".to_vec());
    }
    Reply { pieces: out, hang }
}

struct Server {
    config: InferenceConfig,
    seen: Arc<Mutex<Vec<Seen>>>,
    closed: Arc<tokio::sync::Notify>,
    _dir: tempfile::TempDir,
}

fn find(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    haystack.windows(needle.len()).position(|w| w == needle)
}

async fn serve(reply: impl Fn(&Seen) -> Reply + Send + Sync + 'static) -> Server {
    serve_with_gap(reply, std::time::Duration::from_millis(1)).await
}

async fn serve_with_gap(
    reply: impl Fn(&Seen) -> Reply + Send + Sync + 'static,
    gap: std::time::Duration,
) -> Server {
    let dir = tempfile::tempdir().unwrap();
    let socket = dir.path().join("inference.sock");
    let listener = UnixListener::bind(&socket).unwrap();
    let seen = Arc::new(Mutex::new(Vec::new()));
    let closed = Arc::new(tokio::sync::Notify::new());
    let reply = Arc::new(reply);
    {
        let (seen, closed) = (seen.clone(), closed.clone());
        tokio::spawn(async move {
            loop {
                let Ok((mut stream, _)) = listener.accept().await else {
                    return;
                };
                let (seen, closed, reply) = (seen.clone(), closed.clone(), reply.clone());
                tokio::spawn(async move {
                    let mut buffer = Vec::new();
                    let mut chunk = [0u8; 4096];
                    let end = loop {
                        if let Some(at) = find(&buffer, b"\r\n\r\n") {
                            break at;
                        }
                        let n = stream.read(&mut chunk).await.unwrap();
                        assert!(n > 0, "client closed early");
                        buffer.extend_from_slice(&chunk[..n]);
                    };
                    let head = String::from_utf8(buffer[..end].to_vec()).unwrap();
                    let length = head
                        .lines()
                        .find_map(|line| line.strip_prefix("Content-Length: "))
                        .map_or(0, |n| n.parse::<usize>().unwrap());
                    let mut body = buffer[end + 4..].to_vec();
                    while body.len() < length {
                        let n = stream.read(&mut chunk).await.unwrap();
                        assert!(n > 0);
                        body.extend_from_slice(&chunk[..n]);
                    }
                    let request = Seen { head, body };
                    seen.lock().unwrap().push(request.clone());
                    let answer = reply(&request);
                    for piece in answer.pieces {
                        if stream.write_all(&piece).await.is_err() {
                            break;
                        }
                        stream.flush().await.unwrap();
                        tokio::time::sleep(gap).await;
                    }
                    if answer.hang {
                        // Until the agent gives the request up.
                        let _ = stream.read(&mut chunk).await;
                        closed.notify_one();
                    }
                });
            }
        });
    }
    Server {
        config: InferenceConfig {
            socket_path: socket.display().to_string(),
            token: TOKEN.to_owned(),
        },
        seen,
        closed,
        _dir: dir,
    }
}

fn models() -> Models {
    parse_models(&json!({ "providers": { "test": {
        "api": "openai-chat", "baseUrl": "https://secret.invalid", "apiKey": "provider-secret",
        "headers": { "authorization": "header-secret" }, "models": [{ "id": "model" }] } } }))
    .unwrap()
}

fn request(signal: AbortSignal) -> StreamRequest {
    let models = models();
    let provider = models.providers["test"].clone();
    StreamRequest {
        purpose: Default::default(),
        provider_name: "test".to_owned(),
        model: provider.models[0].clone(),
        provider,
        system_prompt: "system".to_owned(),
        messages: vec![Message::User {
            content: UserContent::Text("hello".to_owned()),
            timestamp: 1,
        }],
        tools: Vec::new(),
        thinking: ThinkingLevel::Off,
        session_id: "session".to_owned(),
        signal,
        max_tokens: None,
        tool_choice: None,
    }
}

fn final_message() -> Value {
    json!({ "role": "assistant", "api": "openai-chat", "provider": "test", "model": "model",
        "content": [{ "type": "text", "text": "hello", "textSignature": "sig" }],
        "usage": { "input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0 },
        "stopReason": "stop", "timestamp": 1, "responseId": "response", "canonicalProvider": "openai" })
}

fn assistant(value: &Value) -> AssistantMessage {
    match serde_json::from_value(value.clone()).unwrap() {
        Message::Assistant(message) => message,
        other => panic!("{other:?}"),
    }
}

async fn stream(server: &Server, signal: AbortSignal) -> (AssistantMessage, Vec<String>) {
    let remote = RemoteStream {
        config: server.config.clone(),
    };
    let mut deltas = Vec::new();
    let mut on_delta = |delta: &AssistantDelta| {
        deltas.push(
            serde_json::to_value(delta).unwrap()["type"]
                .as_str()
                .unwrap()
                .to_owned(),
        );
    };
    let message = remote.stream(request(signal), &mut on_delta).await;
    (message, deltas)
}

#[tokio::test]
async fn authenticates_projects_requests_and_keeps_replay_metadata() {
    let server = serve(|seen| {
        if !seen
            .head
            .contains(&format!("Authorization: Bearer {TOKEN}"))
        {
            // As the node answers: 401 with an error event.
            let body = "{\"type\":\"model_error\",\"code\":\"unavailable\"}\n";
            return Reply {
                pieces: vec![
                    format!(
                        "HTTP/1.1 401 Unauthorized\r\nContent-Length: {}\r\n\r\n{body}",
                        body.len()
                    )
                    .into_bytes(),
                ],
                hang: false,
            };
        }
        if seen.head.starts_with("GET /models ") {
            let body =
                json!({ "providers": {}, "inference": { "socketPath": "/s", "token": "t" } })
                    .to_string();
            return Reply {
                pieces: vec![
                    format!(
                        "HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n{body}",
                        body.len()
                    )
                    .into_bytes(),
                ],
                hang: false,
            };
        }
        ndjson(&[
            json!({ "type": "model_delta", "delta": { "type": "text_delta", "contentIndex": 0,
                "delta": "hello", "extra": true } }),
            json!({ "type": "model_end", "message": final_message() }),
        ])
    })
    .await;
    let catalog = fetch_remote_models(&server.config).await.unwrap();
    assert_eq!(catalog.inference.unwrap().socket_path, "/s");
    let (message, deltas) = stream(&server, AbortSignal::never()).await;
    assert_eq!(message, assistant(&final_message()));
    assert_eq!(deltas, ["text_delta"]);
    let seen = server.seen.lock().unwrap().clone();
    let sent = String::from_utf8(seen[1].body.clone()).unwrap();
    assert!(seen[1].head.starts_with("POST /inference HTTP/1.1\r\n"));
    assert!(seen[1].head.contains("Content-Type: application/json"));
    for secret in [
        "provider-secret",
        "header-secret",
        "secret.invalid",
        "apiKey",
        "baseUrl",
    ] {
        assert!(!sent.contains(secret), "{sent}");
    }
    assert_eq!(
        sent,
        r#"{"providerName":"test","modelId":"model","systemPrompt":"system","messages":[{"role":"user","content":"hello","timestamp":1}],"tools":[],"thinking":"off","sessionId":"session"}"#
    );

    let wrong = InferenceConfig {
        token: "wrong".to_owned(),
        ..server.config.clone()
    };
    assert_eq!(
        fetch_remote_models(&wrong).await.unwrap_err(),
        "Node model catalog is unavailable"
    );
    let remote = RemoteStream { config: wrong };
    let message = remote
        .stream(request(AbortSignal::never()), &mut |_| {})
        .await;
    assert_eq!(
        message.error_message.as_deref(),
        Some("Gateway inference is unavailable")
    );
}

/// A stop before any text keeps the reply empty, as before.
#[tokio::test]
async fn abort_gives_the_request_up() {
    let server = serve(|_| {
        chunked(
            &[
                br#"{"type":"model_delta","delta":{"type":"text_start","contentIndex":0}}"#,
                b"\n",
            ],
            true,
        )
    })
    .await;
    let controller = AbortController::new();
    let signal = controller.signal();
    let remote = RemoteStream {
        config: server.config.clone(),
    };
    let mut started = false;
    let mut on_delta = |_: &AssistantDelta| started = true;
    let pending = remote.stream(request(signal), &mut on_delta);
    let abort = async {
        tokio::time::sleep(std::time::Duration::from_millis(30)).await;
        controller.abort();
    };
    let (message, ()) = tokio::join!(pending, abort);
    assert!(started);
    assert_eq!(message.stop_reason, StopReason::Aborted);
    assert_eq!(
        message.error_message.as_deref(),
        Some("Inference request cancelled")
    );
    assert!(message.completed_at.is_some());
    assert!(message.content.is_empty());
    assert_eq!(
        (message.api.as_str(), message.provider.as_str()),
        ("openai-chat", "test")
    );
    // The node sees the connection close (and cancels upstream).
    tokio::time::timeout(std::time::Duration::from_secs(5), server.closed.notified())
        .await
        .unwrap();
    assert_eq!(server.seen.lock().unwrap().len(), 1);
}

/// A stop after text keeps exactly what was already delivered, without an
/// open tool call.
#[tokio::test]
async fn abort_keeps_the_text_already_streamed() {
    let server = serve(|_| {
        chunked(
            &[
                br#"{"type":"model_delta","delta":{"type":"text_start","contentIndex":0}}"#,
                b"\n",
                br#"{"type":"model_delta","delta":{"type":"text_delta","contentIndex":0,"delta":"hello "}}"#,
                b"\n",
                br#"{"type":"model_delta","delta":{"type":"text_delta","contentIndex":0,"delta":"world"}}"#,
                b"\n",
            ],
            true,
        )
    })
    .await;
    let controller = AbortController::new();
    let signal = controller.signal();
    let remote = RemoteStream {
        config: server.config.clone(),
    };
    let mut deltas = Vec::new();
    let mut on_delta = |delta: &AssistantDelta| {
        deltas.push(
            serde_json::to_value(delta).unwrap()["type"]
                .as_str()
                .unwrap()
                .to_owned(),
        );
        // The user stops as the second text piece arrives.
        if matches!(delta, AssistantDelta::TextDelta { delta, .. } if delta == "world") {
            controller.abort();
        }
    };
    let message = remote.stream(request(signal), &mut on_delta).await;
    assert_eq!(deltas, ["text_start", "text_delta", "text_delta"]);
    assert_eq!(message.stop_reason, StopReason::Aborted);
    assert_eq!(
        message.content,
        [AssistantContent::Text {
            text: "hello world".to_owned(),
            text_signature: None,
        }]
    );
    assert_eq!(
        message.error_message.as_deref(),
        Some("Inference request cancelled")
    );
    assert!(message.completed_at.is_some());
    // The node sees the connection close (and cancels upstream).
    tokio::time::timeout(std::time::Duration::from_secs(5), server.closed.notified())
        .await
        .unwrap();
}

/// Text and thinking survive a stop; an incomplete tool call does not.
#[test]
fn a_stopped_reply_keeps_only_complete_visible_content() {
    let mut streamed = StreamedContent::default();
    for delta in [
        AssistantDelta::TextStart { content_index: 0 },
        AssistantDelta::TextDelta {
            content_index: 0,
            delta: "hel".to_owned(),
        },
        AssistantDelta::TextDelta {
            content_index: 0,
            delta: "lo".to_owned(),
        },
        AssistantDelta::ThinkingStart { content_index: 1 },
        AssistantDelta::ThinkingDelta {
            content_index: 1,
            delta: "why".to_owned(),
        },
        AssistantDelta::ToolcallStart {
            content_index: 2,
            id: "call-1".to_owned(),
            tool_name: "write".to_owned(),
        },
        AssistantDelta::ToolcallDelta {
            content_index: 2,
            delta: "{\"path\":".to_owned(),
        },
    ] {
        streamed.apply(&delta);
    }
    assert_eq!(
        streamed.into_content(),
        [
            AssistantContent::Text {
                text: "hello".to_owned(),
                text_signature: None,
            },
            AssistantContent::Thinking {
                thinking: "why".to_owned(),
                signature: None,
                redacted: None,
            },
        ]
    );
}

#[tokio::test]
async fn failures_become_error_messages() {
    let cases: Vec<(Reply, &str)> = vec![
        (
            ndjson(&[json!({ "type": "model_error", "code": "timeout" })]),
            "Inference request timed out",
        ),
        (
            ndjson(&[json!({ "type": "model_error", "code": "inference_failed" })]),
            "Model inference failed",
        ),
        (
            ndjson(&[json!({ "type": "model_error", "code": "unavailable" })]),
            "Gateway inference is unavailable",
        ),
        // Ends without model_end.
        (
            ndjson(&[json!({ "type": "model_delta",
                "delta": { "type": "text_start", "contentIndex": 0 } })]),
            "Gateway inference is unavailable",
        ),
        // Not an event.
        (
            ndjson(&[json!({ "type": "model_delta",
                "delta": { "type": "text_start", "contentIndex": -1 } })]),
            "Gateway inference is unavailable",
        ),
        (
            ndjson(&[
                json!({ "type": "model_delta", "delta": { "type": "toolcall_end",
                "contentIndex": 0, "toolCall": { "type": "text", "text": "x" } } }),
            ]),
            "Gateway inference is unavailable",
        ),
        (
            ndjson(&[json!({ "type": "model_end", "message": { "role": "user",
                "content": "x", "timestamp": 1 } })]),
            "Gateway inference is unavailable",
        ),
        (
            ndjson(&[json!({ "type": "model_error", "code": "nope" })]),
            "Gateway inference is unavailable",
        ),
        (
            chunked(&[b"{not json\n"], false),
            "Gateway inference is unavailable",
        ),
        // A final line without its newline.
        (
            chunked(&[final_line().trim_end().as_bytes()], false),
            "Gateway inference is unavailable",
        ),
        // The connection ends mid-chunk.
        (
            Reply {
                pieces: vec![
                    b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n10\r\nabc".to_vec(),
                ],
                hang: false,
            },
            "Gateway inference is unavailable",
        ),
        // A redirect is refused.
        (
            Reply {
                pieces: vec![
                    b"HTTP/1.1 307 Temporary Redirect\r\nLocation: /x\r\nContent-Length: 0\r\n\r\n"
                        .to_vec(),
                ],
                hang: false,
            },
            "Gateway inference is unavailable",
        ),
    ];
    for (reply, expected) in cases {
        let server = serve(move |_| reply.clone()).await;
        let (message, _) = stream(&server, AbortSignal::never()).await;
        assert_eq!(message.stop_reason, StopReason::Error, "{expected}");
        assert_eq!(message.error_message.as_deref(), Some(expected));
        if expected == "Gateway inference is unavailable" {
            assert!(
                !pirc_agent_loop::is_retryable(message.error_message.as_deref().unwrap()),
                "a broken or unknown-delivery failure must stay nonretryable"
            );
        }
    }
    // Nobody listening: connecting failed before any request byte was sent.
    let server = serve(|_| ndjson(&[])).await;
    let gone = RemoteStream {
        config: InferenceConfig {
            socket_path: format!("{}-missing", server.config.socket_path),
            token: TOKEN.to_owned(),
        },
    };
    let message = gone
        .stream(request(AbortSignal::never()), &mut |_| {})
        .await;
    assert_eq!(message.stop_reason, StopReason::Error);
    assert_eq!(
        message.error_message.as_deref(),
        Some(INFERENCE_NOT_SENT_MESSAGE)
    );
    assert!(pirc_agent_loop::is_retryable(
        message.error_message.as_deref().unwrap()
    ));
}

/// A transient connection failure happens before any request byte is
/// written, so the existing retry classification treats it as retryable.
#[tokio::test]
async fn a_transient_connect_failure_before_write_is_retryable() {
    let dir = tempfile::tempdir().unwrap();
    let missing = dir.path().join("missing.sock");
    let refused = dir.path().join("refused.sock");
    // Bound but never listening: a listener closed here could still accept
    // for a moment, through a child another test is spawning.
    let bound = tokio::net::UnixSocket::new_stream().unwrap();
    bound.bind(&refused).unwrap();
    for socket in [missing, refused] {
        let remote = RemoteStream {
            config: InferenceConfig {
                socket_path: socket.display().to_string(),
                token: TOKEN.to_owned(),
            },
        };
        let message = remote
            .stream(request(AbortSignal::never()), &mut |_| {})
            .await;
        assert_eq!(message.stop_reason, StopReason::Error);
        let error = message.error_message.as_deref().unwrap();
        assert_eq!(error, INFERENCE_NOT_SENT_MESSAGE);
        assert!(pirc_agent_loop::is_retryable(error), "{error}");
    }
}

#[test]
fn only_transient_connect_errors_are_not_sent() {
    use std::io::{Error, ErrorKind};
    for kind in [
        ErrorKind::NotFound,
        ErrorKind::ConnectionRefused,
        ErrorKind::ConnectionReset,
        ErrorKind::ConnectionAborted,
        ErrorKind::Interrupted,
        ErrorKind::TimedOut,
        ErrorKind::WouldBlock,
    ] {
        assert_eq!(
            http::RequestError::from_connect(Error::from(kind)),
            http::RequestError::Connect,
            "{kind:?}"
        );
    }
    for kind in [
        ErrorKind::PermissionDenied,
        ErrorKind::InvalidInput,
        ErrorKind::AddrNotAvailable,
        ErrorKind::Other,
    ] {
        assert_eq!(
            http::RequestError::from_connect(Error::from(kind)),
            http::RequestError::Other,
            "{kind:?}"
        );
    }
}

/// A path refusal is configuration, not a transient connection failure.
#[tokio::test]
async fn an_invalid_socket_path_is_not_retryable() {
    let remote = RemoteStream {
        config: InferenceConfig {
            socket_path: "bad\0path".to_owned(),
            token: TOKEN.to_owned(),
        },
    };
    let message = remote
        .stream(request(AbortSignal::never()), &mut |_| {})
        .await;
    assert_eq!(message.stop_reason, StopReason::Error);
    let error = message.error_message.as_deref().unwrap();
    assert_eq!(error, "Gateway inference is unavailable");
    assert!(!pirc_agent_loop::is_retryable(error));
}

/// Once the request may have reached the node, failures are not retryable;
/// neither are local refusals such as an invalid header.
#[tokio::test]
async fn a_failure_after_the_request_may_have_been_sent_is_not_retryable() {
    let server = serve(|_| Reply {
        pieces: Vec::new(),
        hang: false,
    })
    .await;
    let (message, _) = stream(&server, AbortSignal::never()).await;
    assert_eq!(server.seen.lock().unwrap().len(), 1);
    assert_eq!(message.stop_reason, StopReason::Error);
    let error = message.error_message.as_deref().unwrap();
    assert_eq!(error, "Gateway inference is unavailable");
    assert!(!pirc_agent_loop::is_retryable(error));

    let server = serve(|_| ndjson(&[])).await;
    let remote = RemoteStream {
        config: InferenceConfig {
            socket_path: server.config.socket_path.clone(),
            token: "bad\r\nX-Injected: yes".to_owned(),
        },
    };
    let message = remote
        .stream(request(AbortSignal::never()), &mut |_| {})
        .await;
    assert!(server.seen.lock().unwrap().is_empty());
    let error = message.error_message.as_deref().unwrap();
    assert_eq!(error, "Gateway inference is unavailable");
    assert!(!pirc_agent_loop::is_retryable(error));
}

fn final_line() -> String {
    format!(
        "{}\n",
        json!({ "type": "model_end", "message": final_message() })
    )
}

#[tokio::test]
async fn reassembles_lines_and_characters_split_across_chunks() {
    let text = json!({ "type": "model_delta", "delta": { "type": "text_delta",
        "contentIndex": 0, "delta": "☃ snow" } })
    .to_string();
    let bytes = format!("\n{text}\n\n{}", final_line()).into_bytes();
    // Split inside the snowman's three bytes and inside the final line.
    let at = bytes.iter().position(|b| *b == 0xe2).unwrap() + 1;
    let (a, rest) = bytes.split_at(at);
    let (b, c) = rest.split_at(rest.len() - 20);
    let reply = chunked(&[a, b, c], false);
    let server = serve(move |_| reply.clone()).await;
    let remote = RemoteStream {
        config: server.config.clone(),
    };
    let mut texts = Vec::new();
    let message = remote
        .stream(request(AbortSignal::never()), &mut |delta| {
            if let AssistantDelta::TextDelta { delta, .. } = delta {
                texts.push(delta.clone());
            }
        })
        .await;
    assert_eq!(texts, ["☃ snow"]);
    assert_eq!(message, assistant(&final_message()));
}

#[tokio::test]
async fn refuses_oversize_requests_locally_with_a_clear_limit_message() {
    let server = serve(|_| ndjson(&[])).await;
    let remote = RemoteStream {
        config: server.config.clone(),
    };
    let mut large = request(AbortSignal::never());
    large.system_prompt = "x".repeat(INFERENCE_REQUEST_MAX_BYTES);
    let message = remote.stream(large, &mut |_| {}).await;
    let error = message.error_message.as_deref().unwrap();
    assert!(error.contains("inference limit"), "{error}");
    assert!(error.contains("Use /compact"), "{error}");
    assert!(server.seen.lock().unwrap().is_empty());
}

fn image_message(text: &str, image_bytes: usize, timestamp: u64) -> Message {
    Message::User {
        content: UserContent::Blocks(vec![
            UserBlock::Text {
                text: text.to_owned(),
                text_signature: None,
            },
            UserBlock::Image {
                data: "A".repeat(image_bytes),
                mime_type: "image/png".to_owned(),
            },
        ]),
        timestamp,
    }
}

fn tool_image_message(call: &str, image_bytes: usize, timestamp: u64) -> Message {
    Message::ToolResult {
        tool_call_id: call.to_owned(),
        tool_name: "read".to_owned(),
        content: vec![
            UserBlock::Text {
                text: format!("Image {call}"),
                text_signature: None,
            },
            UserBlock::Image {
                data: "A".repeat(image_bytes),
                mime_type: "image/png".to_owned(),
            },
        ],
        details: None,
        is_error: false,
        timestamp,
    }
}

fn image_request(messages: Vec<Message>) -> StreamRequest {
    let mut request = request(AbortSignal::never());
    request.messages = messages;
    request
}

fn custom_message(custom_type: &str, timestamp: u64) -> Message {
    Message::Custom {
        custom_type: custom_type.to_owned(),
        content: "wake".to_owned(),
        display: false,
        details: None,
        timestamp,
    }
}

fn ready(prepared: PreparedRequest) -> (Vec<u8>, usize) {
    match prepared {
        PreparedRequest::Ready {
            body,
            omitted_images,
        } => (body, omitted_images),
        PreparedRequest::TooLarge { bytes } => {
            panic!("request still exceeds the limit at {bytes} bytes")
        }
    }
}

fn image_count(messages: &[Message]) -> usize {
    messages
        .iter()
        .map(|message| match message {
            Message::User {
                content: UserContent::Blocks(blocks),
                ..
            } => blocks
                .iter()
                .filter(|block| matches!(block, UserBlock::Image { .. }))
                .count(),
            Message::ToolResult { content, .. } => content
                .iter()
                .filter(|block| matches!(block, UserBlock::Image { .. }))
                .count(),
            _ => 0,
        })
        .sum()
}

#[test]
fn fits_at_the_exact_limit_without_omitting_or_notifying() {
    let request = image_request(vec![
        image_message("old", 1_000, 1),
        image_message("latest", 1_000, 2),
    ]);
    let exact = serde_json::to_vec(&inference_request(&request)).unwrap();
    let (body, omitted) = ready(prepare_request(&request, exact.len()).unwrap());
    assert_eq!(omitted, 0);
    assert_eq!(body, exact);
    // One byte over omits only the oldest image.
    let (body, omitted) = ready(prepare_request(&request, exact.len() - 1).unwrap());
    assert_eq!(omitted, 1);
    assert!(body.len() < exact.len());
    let fitted: InferenceRequest = serde_json::from_slice(&body).unwrap();
    assert_eq!(image_count(&fitted.messages), 1);
    assert!(matches!(
        &fitted.messages[0],
        Message::User { content: UserContent::Blocks(blocks), .. }
            if matches!(&blocks[1], UserBlock::Text { text, .. } if text == OMITTED_IMAGE_PLACEHOLDER)
    ));
}

#[test]
fn pot_and_scheduled_task_starts_bound_the_current_turn() {
    let image = UserBlock::Image {
        data: "A".repeat(1_000),
        mime_type: "image/png".to_owned(),
    };
    let saved = serialized_len(&image) - placeholder_len(OMITTED_IMAGE_PLACEHOLDER);
    for custom_type in [
        "pot-wake",
        crate::effect_gate::POT_INSTRUCTION,
        "scheduled-run",
    ] {
        // The older user image is before the task start and can be omitted.
        let request = image_request(vec![
            image_message("old", 1_000, 1),
            custom_message(custom_type, 2),
        ]);
        let full = serde_json::to_vec(&inference_request(&request)).unwrap();
        let (body, omitted) = ready(prepare_request(&request, full.len() - 1).unwrap());
        assert_eq!(omitted, 1);
        assert!(body.len() < full.len());
        let mut messages = vec![
            image_message("old", 1_000, 1),
            custom_message(custom_type, 2),
            tool_image_message("active", 1_000, 3),
        ];
        // The active tool image is after the task start and is not eligible:
        // asking for more than the older image saves leaves all images be.
        assert_eq!(omit_oldest_images(&mut messages, saved + 1), 0);
        assert_eq!(image_count(&messages), 2);
        assert_eq!(omit_oldest_images(&mut messages, saved), 1);
        assert_eq!(image_count(&messages), 1);
        assert!(matches!(
            &messages[0],
            Message::User { content: UserContent::Blocks(blocks), .. }
                if matches!(&blocks[1], UserBlock::Text { text, .. } if text == OMITTED_IMAGE_PLACEHOLDER)
        ));
        assert!(matches!(
            &messages[2],
            Message::ToolResult { content, .. }
                if matches!(&content[1], UserBlock::Image { .. })
        ));
    }
}

#[test]
fn omits_only_the_oldest_historical_images_needed_and_keeps_protected_ones() {
    let mut latest = image_message("latest", 1_000, 4);
    if let Message::User {
        content: UserContent::Blocks(blocks),
        ..
    } = &mut latest
    {
        blocks.push(UserBlock::Image {
            data: "B".repeat(1_000),
            mime_type: "image/jpeg".to_owned(),
        });
    }
    let request = image_request(vec![
        image_message("old 1", 1_000, 1),
        image_message("old 2", 1_000, 2),
        tool_image_message("old tool", 1_000, 3),
        latest,
        tool_image_message("active tool", 1_000, 5),
    ]);
    let original = serde_json::to_vec(&inference_request(&request)).unwrap();
    let original_images = image_count(&request.messages);
    assert_eq!(original_images, 6);
    let (body, omitted) = ready(prepare_request(&request, original.len() - 2_000).unwrap());
    assert_eq!(omitted, 3);
    assert!(body.len() <= original.len() - 2_000);
    // The request passed in is a copy; its messages keep every image.
    assert_eq!(image_count(&request.messages), original_images);
    let fitted: InferenceRequest = serde_json::from_slice(&body).unwrap();
    assert_eq!(
        fitted.messages[0],
        Message::User {
            content: UserContent::Blocks(vec![
                UserBlock::Text {
                    text: "old 1".to_owned(),
                    text_signature: None,
                },
                UserBlock::Text {
                    text: OMITTED_IMAGE_PLACEHOLDER.to_owned(),
                    text_signature: None,
                },
            ]),
            timestamp: 1,
        }
    );
    assert!(matches!(
        &fitted.messages[1],
        Message::User { content: UserContent::Blocks(blocks), .. }
            if matches!(&blocks[1], UserBlock::Text { text, .. } if text == OMITTED_IMAGE_PLACEHOLDER)
    ));
    assert!(matches!(
        &fitted.messages[2],
        Message::ToolResult { content, .. }
            if matches!(&content[1], UserBlock::Text { text, .. } if text == OMITTED_TOOL_IMAGE_PLACEHOLDER)
    ));
    // The latest user turn's two images and the active tool image stay.
    assert!(matches!(
        &fitted.messages[3],
        Message::User { content: UserContent::Blocks(blocks), .. }
            if blocks.iter().filter(|b| matches!(b, UserBlock::Image { .. })).count() == 2
    ));
    assert!(matches!(
        &fitted.messages[4],
        Message::ToolResult { content, .. }
            if content.iter().filter(|b| matches!(b, UserBlock::Image { .. })).count() == 1
    ));
    assert_eq!(image_count(&fitted.messages), 3);
}

#[tokio::test]
async fn omits_oldest_history_images_for_an_oversize_request_and_notifies() {
    let server =
        serve(|_| ndjson(&[json!({ "type": "model_end", "message": final_message() })])).await;
    let mut huge = Vec::new();
    for n in 0..9 {
        huge.push(image_message(&format!("picture {n}"), 950_000, n + 1));
    }
    let request = image_request(huge);
    let full = serde_json::to_vec(&inference_request(&request)).unwrap();
    assert!(full.len() > INFERENCE_REQUEST_MAX_BYTES);
    let notified = Rc::new(std::cell::RefCell::new(Vec::new()));
    let record = notified.clone();
    let remote = NotifyingRemoteStream::new(
        server.config.clone(),
        Rc::new(move |count| record.borrow_mut().push(count)),
    );
    let mut ignore = |_: &AssistantDelta| {};
    let message = remote.stream(request, &mut ignore).await;
    assert_eq!(message.stop_reason, StopReason::Stop);
    assert_eq!(message.error_message, None);
    let seen = server.seen.lock().unwrap().clone();
    assert_eq!(seen.len(), 1);
    assert!(seen[0].body.len() <= INFERENCE_REQUEST_MAX_BYTES);
    assert!(seen[0].body.len() < full.len());
    let fitted: InferenceRequest = serde_json::from_slice(&seen[0].body).unwrap();
    assert_eq!(image_count(&fitted.messages), 8);
    assert_eq!(*notified.borrow(), [1]);
    // Every selected image is replaced with the placeholder, oldest first.
    assert!(matches!(
        &fitted.messages[0],
        Message::User { content: UserContent::Blocks(blocks), .. }
            if matches!(&blocks[1], UserBlock::Text { text, .. } if text == OMITTED_IMAGE_PLACEHOLDER)
    ));
    for message in &fitted.messages[1..] {
        if let Message::User {
            content: UserContent::Blocks(blocks),
            ..
        } = message
        {
            assert!(blocks.iter().any(|b| matches!(b, UserBlock::Image { .. })));
        }
    }
}

#[tokio::test]
async fn refuses_a_request_whose_protected_images_still_do_not_fit() {
    let server = serve(|_| ndjson(&[])).await;
    let request = image_request(vec![
        image_message("old", 1_000, 1),
        image_message("latest", 1_000, 2),
    ]);
    let full = serde_json::to_vec(&inference_request(&request)).unwrap();
    let latest_only = image_request(vec![image_message("latest", 1_000, 2)]);
    let latest = serde_json::to_vec(&inference_request(&latest_only)).unwrap();
    // Even omitting every historical image cannot cover this limit: the
    // remaining old message text alone pushes it over.
    let prepared = prepare_request(&request, latest.len() - 1).unwrap();
    assert!(matches!(
        prepared,
        PreparedRequest::TooLarge { bytes } if bytes == full.len()
    ));
    assert_eq!(image_count(&request.messages), 2);
    assert_eq!(image_count(&latest_only.messages), 1);
    let mut protected_too_large = latest_only;
    protected_too_large.system_prompt = "x".repeat(INFERENCE_REQUEST_MAX_BYTES);
    let notified = Rc::new(std::cell::RefCell::new(Vec::new()));
    let record = notified.clone();
    let remote = NotifyingRemoteStream::new(
        server.config.clone(),
        Rc::new(move |count| record.borrow_mut().push(count)),
    );
    let message = remote.stream(protected_too_large, &mut |_| {}).await;
    let error = message.error_message.as_deref().unwrap();
    assert!(error.contains("Use /compact"), "{error}");
    assert!(error.contains("latest turn's images"), "{error}");
    assert!(notified.borrow().is_empty());
    assert!(server.seen.lock().unwrap().is_empty());
}

#[tokio::test]
async fn agent_notifies_and_keeps_stored_history_when_a_request_omits_an_image() {
    let server =
        serve(|_| ndjson(&[json!({ "type": "model_end", "message": final_message() })])).await;
    let dir = tempfile::tempdir().unwrap();
    let workspace = dir.path().join("workspace");
    std::fs::create_dir_all(&workspace).unwrap();
    let mut config = crate::tools::testing::config(&workspace.display().to_string(), json!({}));
    let mut catalog = models();
    catalog.inference = Some(server.config.clone());
    config.models = catalog;
    config.default_model = Some(pirc_protocol::ModelRef {
        provider: "test".to_owned(),
        id: "model".to_owned(),
        thinking: None,
    });
    let ui = Rc::new(crate::tools::testing::TestUi::default());
    let store =
        crate::session_store::SessionStore::open(dir.path().join("session"), &config.workspace)
            .unwrap();
    let agent = crate::agent::Agent::new(crate::agent::AgentOptions {
        config,
        capabilities: Default::default(),
        role: None,
        store,
        emit: Rc::new(|_| {}),
        ui: ui.clone(),
        has_ui: false,
        tools: Vec::new(),
        features: Vec::new(),
        acquire_write: None,
        allowed_tools: None,
        stream_override: None,
    });
    for n in 0..3u64 {
        agent
            .append_message(image_message(&format!("picture {n}"), 3_000_000, n + 1))
            .unwrap();
    }
    let stored_before: Vec<_> = agent
        .context_entries()
        .into_iter()
        .map(|(_, message)| message)
        .collect();
    assert_eq!(image_count(&stored_before), 3);
    let reply = agent
        .stream(
            &agent.system_prompt(),
            &AbortSignal::never(),
            crate::agent::StreamOptions {
                quiet: true,
                ..Default::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(reply.stop_reason, StopReason::Stop);
    assert_eq!(reply.error_message, None);
    let stored_after: Vec<_> = agent
        .context_entries()
        .into_iter()
        .map(|(_, message)| message)
        .collect();
    assert_eq!(stored_after, stored_before);
    assert_eq!(image_count(&stored_after), 3);
    let notes = ui.notes.borrow();
    assert_eq!(notes.len(), 1, "{notes:?}");
    assert!(notes[0].contains("Omitted 1 older image"), "{notes:?}");
    assert!(notes[0].contains("/compact"), "{notes:?}");
    let seen = server.seen.lock().unwrap().clone();
    assert_eq!(seen.len(), 1);
    assert!(seen[0].body.len() <= INFERENCE_REQUEST_MAX_BYTES);
    let sent: InferenceRequest = serde_json::from_slice(&seen[0].body).unwrap();
    assert_eq!(image_count(&sent.messages), 2);
    assert!(matches!(
        &sent.messages[0],
        Message::User { content: UserContent::Blocks(blocks), .. }
            if matches!(&blocks[1], UserBlock::Text { text, .. } if text == OMITTED_IMAGE_PLACEHOLDER)
    ));
}

#[tokio::test(start_paused = true)]
async fn a_request_past_the_deadline_times_out() {
    let server = serve(|_| chunked(&[], true)).await;
    let (message, _) = stream(&server, AbortSignal::never()).await;
    assert_eq!(message.stop_reason, StopReason::Error);
    assert_eq!(
        message.error_message.as_deref(),
        Some("Inference request timed out")
    );
}

fn framed(piece: &[u8]) -> Vec<u8> {
    let mut out = format!("{:x}\r\n", piece.len()).into_bytes();
    out.extend_from_slice(piece);
    out.extend_from_slice(b"\r\n");
    out
}

/// A chunked response whose pieces are sent `gap` apart, with a hanging
/// response end when `hang`.
fn paced(pieces: &[Vec<u8>], hang: bool) -> Reply {
    let mut out = vec![
        b"HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson\r\n\
          Transfer-Encoding: chunked\r\n\r\n"
            .to_vec(),
    ];
    out.extend(pieces.iter().map(|piece| framed(piece)));
    if !hang {
        out.push(b"0\r\n\r\n".to_vec());
    }
    Reply { pieces: out, hang }
}

/// An active reply can run longer than the ten-minute window as long as it
/// keeps making progress.
#[tokio::test(start_paused = true)]
async fn an_active_reply_longer_than_the_window_completes() {
    let lines = |lines: &[Value]| {
        lines
            .iter()
            .map(|line| format!("{line}\n"))
            .collect::<String>()
            .into_bytes()
    };
    let pieces = vec![
        lines(&[
            json!({ "type": "model_delta", "delta": { "type": "text_start",
                "contentIndex": 0 } }),
            json!({ "type": "model_delta", "delta": { "type": "text_delta",
                "contentIndex": 0, "delta": "a" } }),
        ]),
        lines(&[
            json!({ "type": "model_delta", "delta": { "type": "text_delta",
            "contentIndex": 0, "delta": "b" } }),
        ]),
        lines(&[json!({ "type": "model_end", "message": final_message() })]),
    ];
    let server = serve_with_gap(
        move |_| paced(&pieces, true),
        std::time::Duration::from_secs(250),
    )
    .await;
    let started = tokio::time::Instant::now();
    let (message, _) = stream(&server, AbortSignal::never()).await;
    assert_eq!(message, assistant(&final_message()));
    assert_eq!(started.elapsed(), std::time::Duration::from_secs(750));
}

/// A stalled reply times out ten minutes after its last progress and keeps
/// the text already shown.
#[tokio::test(start_paused = true)]
async fn a_stalled_reply_times_out_with_the_text_already_shown() {
    let lines = [
        json!({ "type": "model_delta", "delta": { "type": "text_start",
            "contentIndex": 0 } }),
        json!({ "type": "model_delta", "delta": { "type": "text_delta",
            "contentIndex": 0, "delta": "kept" } }),
    ]
    .iter()
    .map(|line| format!("{line}\n"))
    .collect::<String>()
    .into_bytes();
    let server = serve_with_gap(
        move |_| paced(std::slice::from_ref(&lines), true),
        std::time::Duration::from_secs(250),
    )
    .await;
    let started = tokio::time::Instant::now();
    let (message, _) = stream(&server, AbortSignal::never()).await;
    assert_eq!(message.stop_reason, StopReason::Error);
    assert_eq!(
        message.error_message.as_deref(),
        Some("Inference request timed out")
    );
    assert_eq!(
        message.content,
        [AssistantContent::Text {
            text: "kept".to_owned(),
            text_signature: None,
        }]
    );
    assert_eq!(started.elapsed(), std::time::Duration::from_secs(850));
}

/// Empty blocks and deltas do not reset the idle timeout.
#[tokio::test(start_paused = true)]
async fn empty_events_do_not_reset_the_idle_timeout() {
    let pieces = vec![
        format!(
            "{}\n",
            json!({ "type": "model_delta", "delta": { "type": "text_start",
                "contentIndex": 0 } })
        )
        .into_bytes(),
        format!(
            "{}\n",
            json!({ "type": "model_delta", "delta": { "type": "text_delta",
                "contentIndex": 0, "delta": "" } })
        )
        .into_bytes(),
    ];
    let server = serve_with_gap(
        move |_| paced(&pieces, true),
        std::time::Duration::from_secs(250),
    )
    .await;
    let started = tokio::time::Instant::now();
    let (message, _) = stream(&server, AbortSignal::never()).await;
    assert_eq!(message.stop_reason, StopReason::Error);
    assert_eq!(
        message.error_message.as_deref(),
        Some("Inference request timed out")
    );
    assert!(message.content.is_empty());
    assert_eq!(started.elapsed(), std::time::Duration::from_secs(600));
}

/// A failure after text and a tool call keeps only the visible text; an
/// unfinished tool call is never part of the error reply.
#[tokio::test]
async fn a_failure_after_output_keeps_only_the_visible_text() {
    let server = serve(|_| {
        ndjson(&[
            json!({ "type": "model_delta", "delta": { "type": "text_start",
                "contentIndex": 0 } }),
            json!({ "type": "model_delta", "delta": { "type": "text_delta",
                "contentIndex": 0, "delta": "kept " } }),
            json!({ "type": "model_delta", "delta": { "type": "toolcall_start",
                "contentIndex": 1, "id": "call-1", "toolName": "bash" } }),
            json!({ "type": "model_delta", "delta": { "type": "toolcall_delta",
                "contentIndex": 1, "delta": "{\"command\":\"true\"}" } }),
            json!({ "type": "model_error", "code": "unavailable" }),
        ])
    })
    .await;
    let (message, deltas) = stream(&server, AbortSignal::never()).await;
    assert_eq!(message.stop_reason, StopReason::Error);
    assert_eq!(
        message.error_message.as_deref(),
        Some("Gateway inference is unavailable")
    );
    assert_eq!(
        message.content,
        [AssistantContent::Text {
            text: "kept ".to_owned(),
            text_signature: None,
        }]
    );
    assert!(deltas.iter().any(|delta| delta == "toolcall_delta"));
}

#[tokio::test]
async fn the_catalog_needs_a_good_answer() {
    let server = serve(|seen| {
        if seen.head.contains("Bearer bad-status") {
            return Reply {
                pieces: vec![b"HTTP/1.1 401 Unauthorized\r\nContent-Length: 2\r\n\r\n{}".to_vec()],
                hang: false,
            };
        }
        let body =
            r#"{"providers":{"p":{"api":"openai-completions","baseUrl":"https://x","models":[]}}}"#;
        Reply {
            pieces: vec![format!("HTTP/1.1 200 OK\r\n\r\n{body}").into_bytes()],
            hang: false,
        }
    })
    .await;
    let bad = InferenceConfig {
        token: "bad-status".to_owned(),
        ..server.config.clone()
    };
    assert_eq!(
        fetch_remote_models(&bad).await.unwrap_err(),
        "Node model catalog is unavailable"
    );
    // Read to the end of the connection, then checked.
    assert_eq!(
        fetch_remote_models(&server.config).await.unwrap_err(),
        "providers.p.models: Expected at least one entry"
    );
}

#[test]
fn checks_catalogs_as_the_models_schema_does() {
    let provider = |extra: Value| {
        let mut provider = json!({ "api": "openai-completions", "baseUrl": "https://x",
            "models": [{ "id": "m" }] });
        for (key, value) in extra.as_object().unwrap() {
            provider[key] = value.clone();
        }
        json!({ "providers": { "p": provider } })
    };
    let models = parse_models(&provider(json!({}))).unwrap();
    let model = &models.providers["p"].models[0];
    assert_eq!(
        (model.context_window, model.max_tokens, &model.input),
        (200_000, 32_000, &vec!["text".to_owned()])
    );
    for (extra, error) in [
        (
            json!({ "baseUrl": "not a url" }),
            "providers.p.baseUrl: Expected a URL",
        ),
        (
            json!({ "models": [{ "id": "" }] }),
            "providers.p.models.0.id: Expected a non-empty string",
        ),
        (
            json!({ "models": [{ "id": "m", "contextWindow": 0 }] }),
            "providers.p.models.0.contextWindow: Expected a positive number",
        ),
        (
            json!({ "models": [{ "id": "m", "input": ["text", "audio"] }] }),
            "providers.p.models.0.input.1: Expected 'text' or 'image'",
        ),
    ] {
        assert_eq!(parse_models(&provider(extra)).unwrap_err(), error);
    }
    assert!(parse_models(&json!({ "providers": { "p": { "api": "zzz" } } })).is_err());
    assert_eq!(
        parse_models(&json!({ "inference": { "socketPath": "/s", "token": "" } })).unwrap_err(),
        "inference.token: Expected a non-empty string"
    );
    // Unknown keys are dropped, as zod strips them.
    assert!(parse_models(&json!({ "extra": 1 })).is_ok());
    // The owner's question language comes with the catalog; one this build
    // does not know is as if there were none.
    let language = |value: &str| {
        parse_models(&json!({ "questionLanguage": value }))
            .unwrap()
            .question_language
    };
    assert_eq!(
        language("zh-Hant"),
        Some(pirc_protocol::QuestionLanguage::TraditionalChinese)
    );
    assert_eq!(language("fr"), None);
}

#[test]
fn parses_events_as_the_wire_schema_does() {
    assert_eq!(
        parse_event(r#"{"type":"model_error","code":"cancelled"}"#),
        Some(InferenceEvent::Error(InferenceErrorCode::Cancelled))
    );
    assert!(matches!(
        parse_event(&final_line()),
        Some(InferenceEvent::End(_))
    ));
    let call = json!({ "type": "model_delta", "delta": { "type": "toolcall_end", "contentIndex": 1,
        "toolCall": { "type": "toolCall", "id": "c", "name": "read", "arguments": { "path": "a" } } } });
    assert!(matches!(
        parse_event(&call.to_string()),
        Some(InferenceEvent::Delta(AssistantDelta::ToolcallEnd { .. }))
    ));
    assert_eq!(parse_event(r#"{"type":"model_start"}"#), None);
    assert_eq!(parse_event("\r"), None);
}
