//! The gateway's WebSockets (`apps/gateway/src/daemon/app.ts`,
//! `socket-relay.ts`): a session's events (`/api/events`), terminal and
//! browser streams relayed to the node, and the node link itself.

use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use axum::extract::ws::{WebSocket, WebSocketUpgrade, rejection::WebSocketUpgradeRejection};
use axum::extract::{ConnectInfo, Path, State};
use axum::http::{HeaderMap, Uri};
use axum::response::{IntoResponse, Response};
use pirc_protocol::NODE_FRAME_MAX_BYTES;
use serde_json::{Value, json};

use crate::app::{AppState, query_map};
use crate::auth::{self, Identity};
use crate::db::Store;
use crate::devices::Tracked;
use crate::error::{ApiError, ApiResult};
use crate::events::{Cursor, GatewayEvent, Subscription};
use crate::hints::HintGuard;
use crate::http::websocket_required;
use crate::nodes::{
    self, BROWSER_MESSAGE_MAX_BYTES, RelayedStream, StreamHandlers, TERMINAL_MESSAGE_MAX_BYTES,
    valid_node_token,
};
use crate::ws::{Outbox, Received, receive};

/// Browsers send nothing on the event socket; anything large is abuse.
const EVENTS_MESSAGE_MAX_BYTES: usize = 4 * 1024;
/// Only live browser frames may be skipped while this much is queued.
const BROWSER_SOCKET_BACKLOG_BYTES: usize = 2 * 1024 * 1024;
/// Largest node→browser message on a relayed stream. Nodes send terminal
/// output and replay (scrollback is 256 KiB before JSON escaping) and live-view
/// frames (JPEG, at most 1280x800); this bounds how far one message can push
/// the socket past its backlog limit, which the 16 MiB node frame cap does not.
const RELAYED_MESSAGE_MAX_BYTES: usize = 4 * 1024 * 1024;

/// The close code for a refused socket (`wsCloseCode`).
pub fn close_code(error: &ApiError) -> u16 {
    match error.status {
        401 => 4401,
        403 => 4403,
        404 => 4404,
        _ => 4400,
    }
}

/// `message.slice(0, 120)`.
fn close_reason(message: &str) -> String {
    message.chars().take(120).collect()
}

/// `epoch:sequence`, if given.
fn cursor_from(value: Option<&str>) -> ApiResult<Option<Cursor>> {
    let Some(value) = value.filter(|value| !value.is_empty()) else {
        return Ok(None);
    };
    let invalid = || ApiError::new(400, "invalid_input", "cursor must be epoch:sequence");
    let (epoch, sequence) = value.split_once(':').ok_or_else(invalid)?;
    let digits = |text: &str| !text.is_empty() && text.bytes().all(|b| b.is_ascii_digit());
    if !digits(epoch) || !digits(sequence) {
        return Err(invalid());
    }
    Ok(Some(Cursor {
        epoch: epoch.parse().map_err(|_| invalid())?,
        sequence: sequence.parse().map_err(|_| invalid())?,
    }))
}

/// One query parameter: absent, or given once (zod's `string().optional()`).
fn single<'a>(
    query: &'a std::collections::HashMap<String, Vec<String>>,
    name: &str,
) -> ApiResult<Option<&'a str>> {
    match query.get(name).map(Vec::as_slice) {
        None => Ok(None),
        Some([value]) => Ok(Some(value.as_str())),
        Some(_) => Err(ApiError::invalid_input()),
    }
}

/// `keepalive=1` on any client socket asks for a frame on a quiet connection
/// (`features.socketKeepalive`).
fn keep_alive(outbox: &Outbox, uri: &Uri) {
    if query_map(uri)
        .get("keepalive")
        .is_some_and(|values| matches!(values.as_slice(), [value] if value == "1"))
    {
        outbox.enable_keepalive();
    }
}

// ---- /api/events ------------------------------------------------------------

pub async fn events(
    State(app): State<AppState>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    uri: Uri,
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Response {
    let Ok(upgrade) = upgrade else {
        return websocket_required();
    };
    upgrade
        .max_message_size(EVENTS_MESSAGE_MAX_BYTES)
        .on_upgrade(move |socket| run_events(app, peer, headers, uri, socket))
}

/// What an open event socket holds; dropping it unsubscribes everything.
struct EventSocket {
    _subscription: Subscription,
    _hints: Vec<HintGuard>,
    _tracked: Option<Tracked>,
}

async fn run_events(
    app: AppState,
    peer: SocketAddr,
    headers: HeaderMap,
    uri: Uri,
    socket: WebSocket,
) {
    let (outbox, mut stream) = Outbox::start(socket);
    keep_alive(&outbox, &uri);
    let opened = open_events(&app, &peer, &headers, &uri, &outbox);
    if let Err(error) = &opened {
        outbox.close(close_code(error), &close_reason(&error.message));
    }
    receive(&outbox, &mut stream, |received| {
        if matches!(received, Received::TooLarge) {
            outbox.close(1009, "message too large");
        }
    })
    .await;
    drop(opened);
}

/// Send a frame unless the browser is too far behind: then a reset with the
/// stream's watermark, and the socket closes so the client resyncs.
fn send_frame(outbox: &Outbox, max_buffered: usize, frame: String, watermark: Cursor) {
    if !outbox.is_open() {
        return;
    }
    if outbox.buffered() > max_buffered {
        outbox.send(
            json!({ "type": "reset", "reason": "backpressure", "watermark": watermark })
                .to_string(),
        );
        outbox.close(1013, "resync required");
        return;
    }
    outbox.send(frame);
}

/// The `data` of a running command's update as one device takes it: what is
/// new, for a device that appends, or the end of the output. `None` for
/// anything else, which every device gets as it is.
fn output_form(event: &GatewayEvent, appends: bool) -> Option<Value> {
    let data = event.data.as_ref()?;
    if event.kind != "pi_event" || data["type"] != "tool_execution_update" {
        return None;
    }
    data["partialResult"]["appended"].as_object()?;
    let mut data = data.clone();
    data["partialResult"]
        .as_object_mut()?
        .remove(if appends { "content" } else { "appended" });
    Some(data)
}

fn event_frame(event: &GatewayEvent, appends: bool) -> (String, Cursor) {
    let frame = match output_form(event, appends) {
        Some(data) => serde_json::to_string(&GatewayEvent {
            data: Some(data),
            ..event.clone()
        }),
        None => serde_json::to_string(event),
    };
    (
        frame.unwrap_or_default(),
        Cursor {
            epoch: event.epoch,
            sequence: event.sequence,
        },
    )
}

fn open_events(
    app: &AppState,
    peer: &SocketAddr,
    headers: &HeaderMap,
    uri: &Uri,
    outbox: &Arc<Outbox>,
) -> ApiResult<EventSocket> {
    let identity = app.validate(peer, headers, uri, &axum::http::Method::GET, true)?;
    let query = query_map(uri);
    let session_id = single(&query, "sessionId")?
        .filter(|id| !id.is_empty())
        .ok_or_else(ApiError::invalid_input)?;
    let cursor = single(&query, "cursor")?;
    let flags = hint_flags(&query)?;
    let appends = single(&query, "outputAppends")? == Some("1");
    let session = app.claim(&identity, session_id)?.session;
    let cursor = cursor_from(cursor)?;
    let max = app.config.websocket_max_buffered_bytes;

    let listener = {
        let outbox = outbox.clone();
        Arc::new(move |event: &GatewayEvent| {
            let (frame, watermark) = event_frame(event, appends);
            send_frame(&outbox, max, frame, watermark);
        })
    };
    let subscription = app.events.attach(
        &session.id,
        cursor,
        session.runner_epoch,
        |replay| {
            if replay.reset {
                send_frame(
                    outbox,
                    max,
                    json!({
                        "type": "reset",
                        "reason": "cursor_expired_or_epoch_changed",
                        "watermark": replay.watermark,
                    })
                    .to_string(),
                    replay.watermark,
                );
            } else {
                for event in &replay.events {
                    let frame = event_frame(event, appends).0;
                    send_frame(outbox, max, frame, replay.watermark);
                }
            }
        },
        listener,
    );

    let hint = |kind: &'static str| {
        let outbox = outbox.clone();
        let events = app.events.clone();
        let (session_id, epoch) = (session.id.clone(), session.runner_epoch);
        Arc::new(move || {
            let watermark = events.watermark(&session_id, epoch);
            send_frame(&outbox, max, json!({ "type": kind }).to_string(), watermark);
        }) as crate::hints::Hint
    };
    let named = |kind: &'static str, key: &'static str| {
        let outbox = outbox.clone();
        let events = app.events.clone();
        let (session_id, epoch) = (session.id.clone(), session.runner_epoch);
        Arc::new(move |name: &str| {
            let watermark = events.watermark(&session_id, epoch);
            send_frame(
                &outbox,
                max,
                json!({ "type": kind, key: name }).to_string(),
                watermark,
            );
        }) as crate::hints::NamedHint
    };
    let hints = subscribe_hints(app, &identity.user, &flags, hint, named);
    Ok(EventSocket {
        _subscription: subscription,
        _hints: hints,
        _tracked: track_device(app, &identity, headers, outbox),
    })
}

/// Close a device's socket once its token is revoked or expires. A token
/// that a rotation ended between authentication and tracking (the new
/// token's first use closed the sockets tracked then) closes it at once.
fn track_device(
    app: &AppState,
    identity: &Identity,
    headers: &HeaderMap,
    outbox: &Arc<Outbox>,
) -> Option<Tracked> {
    let device_id = identity.device_id.as_deref()?;
    let closer = outbox.clone();
    let tracked = app.devices.track(
        device_id,
        Box::new(move || closer.close(4401, "device token revoked or expired")),
    );
    let live = match auth::device_token(headers) {
        Some(token) => app.devices.still_live(&token),
        None => Ok(false),
    };
    match live {
        Ok(true) => {}
        Ok(false) => outbox.close(4401, "device token revoked or expired"),
        // A server failure, not a dead token: the app reconnects.
        Err(_) => outbox.close(1011, "internal error"),
    }
    Some(tracked)
}

/// The change hints a socket asked for (`directory=1`, `pots=1`, …).
type HintFlags = [bool; 16];

pub(crate) const HINT_NAMES: [&str; 16] = [
    "directory",
    "memory",
    "schedules",
    "sessions",
    "pots",
    "threads",
    "approvals",
    "activity",
    "budgetRequests",
    "notifications",
    "causalRoots",
    "updates",
    "devices",
    "threadReplies",
    "runChecks",
    "proposals",
];

fn hint_flags(query: &std::collections::HashMap<String, Vec<String>>) -> ApiResult<HintFlags> {
    let mut flags = [false; 16];
    for (index, name) in HINT_NAMES.iter().enumerate() {
        match single(query, name)? {
            None => {}
            Some("1") => flags[index] = true,
            Some(_) => return Err(ApiError::invalid_input()),
        }
    }
    Ok(flags)
}

/// Subscribe the asked-for hints; `make` builds the frame sender for a kind.
fn subscribe_hints(
    app: &AppState,
    user: &str,
    flags: &HintFlags,
    make: impl Fn(&'static str) -> crate::hints::Hint,
    make_named: impl Fn(&'static str, &'static str) -> crate::hints::NamedHint,
) -> Vec<HintGuard> {
    let user = user.to_owned();
    let mut hints = Vec::new();
    if flags[0] {
        hints.push(app.hints.directory.add((), make("directory_changed")));
    }
    if flags[1] {
        hints.push(app.hints.memory.add(user.clone(), make("memory_changed")));
    }
    if flags[2] {
        hints.push(
            app.hints
                .schedules
                .add(user.clone(), make("schedules_changed")),
        );
    }
    if flags[3] {
        hints.push(
            app.hints
                .sessions
                .add(user.clone(), make("sessions_changed")),
        );
    }
    if flags[4] {
        hints.push(app.hints.pots.add(user.clone(), make("pots_changed")));
    }
    if flags[5] {
        hints.push(app.hints.threads.add(user.clone(), make("threads_changed")));
    }
    if flags[6] {
        hints.push(
            app.hints
                .approvals
                .add(user.clone(), make("approvals_changed")),
        );
    }
    if flags[8] {
        hints.push(
            app.hints
                .budget_requests
                .add(user.clone(), make("budget_requests_changed")),
        );
    }
    if flags[9] {
        hints.push(
            app.hints
                .notifications
                .add(user.clone(), make("notifications_changed")),
        );
    }
    if flags[7] {
        hints.push(
            app.hints
                .activity
                .add(user.clone(), make("activity_changed")),
        );
    }
    if flags[10] {
        hints.push(
            app.hints
                .causal_roots
                .add(user.clone(), make("causal_roots_changed")),
        );
    }
    if flags[11] {
        hints.push(app.hints.updates.add((), make("updates_changed")));
    }
    if flags[12] {
        hints.push(app.hints.devices.add(user.clone(), make("devices_changed")));
    }
    if flags[13] {
        hints.push(app.hints.thread_replies.add(
            user.clone(),
            make_named("thread_replies_changed", "threadId"),
        ));
    }
    if flags[14] {
        hints.push(
            app.hints
                .run_checks
                .add(user.clone(), make_named("run_checks_changed", "sessionId")),
        );
    }
    if flags[15] {
        hints.push(app.hints.proposals.add(user, make("proposals_changed")));
    }
    hints
}

// ---- /api/hints ----------------------------------------------------------

/// Change hints without a session (`/api/hints?pots=1&threads=1…`): screens
/// that list things (pots, threads, activity) learn when to read them again.
/// Frames are `{ "type": "<kind>_changed" }`; nothing is replayed, so a client
/// reads its lists again after every (re)connect.
pub async fn hints(
    State(app): State<AppState>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    uri: Uri,
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Response {
    let Ok(upgrade) = upgrade else {
        return websocket_required();
    };
    upgrade
        .max_message_size(EVENTS_MESSAGE_MAX_BYTES)
        .on_upgrade(move |socket| run_hints(app, peer, headers, uri, socket))
}

struct HintSocket {
    _hints: Vec<HintGuard>,
    _tracked: Option<Tracked>,
}

fn open_hints(
    app: &AppState,
    peer: &SocketAddr,
    headers: &HeaderMap,
    uri: &Uri,
    outbox: &Arc<Outbox>,
) -> ApiResult<HintSocket> {
    let identity = app.validate(peer, headers, uri, &axum::http::Method::GET, true)?;
    let query = query_map(uri);
    // `client` names the client API version for sockets that cannot send the
    // `X-Pirc-Client` header (checked before this handler runs). A flag this
    // Gateway does not know (`name=1`) is a hint kind a newer client asks for:
    // it is ignored, so an app that is newer than the Gateway still gets the
    // kinds both know. Anything else is a malformed request.
    if query.iter().any(|(key, values)| {
        key != crate::capabilities::QUERY
            && !HINT_NAMES.contains(&key.as_str())
            && !matches!(values.as_slice(), [value] if value == "1")
    }) {
        return Err(ApiError::invalid_input());
    }
    let flags = hint_flags(&query)?;
    if !flags.contains(&true) {
        return Err(ApiError::new(
            400,
            "invalid_input",
            "Ask for at least one hint",
        ));
    }
    let max = app.config.websocket_max_buffered_bytes;
    let hint = |kind: &'static str| {
        let outbox = outbox.clone();
        Arc::new(move || {
            if !outbox.is_open() {
                return;
            }
            // Too far behind: close, and the client reads everything again.
            if outbox.buffered() > max {
                outbox.close(1013, "resync required");
                return;
            }
            outbox.send(json!({ "type": kind }).to_string());
        }) as crate::hints::Hint
    };
    let named = |kind: &'static str, key: &'static str| {
        let outbox = outbox.clone();
        Arc::new(move |name: &str| {
            if !outbox.is_open() {
                return;
            }
            if outbox.buffered() > max {
                outbox.close(1013, "resync required");
                return;
            }
            outbox.send(json!({ "type": kind, key: name }).to_string());
        }) as crate::hints::NamedHint
    };
    Ok(HintSocket {
        _hints: subscribe_hints(app, &identity.user, &flags, hint, named),
        _tracked: track_device(app, &identity, headers, outbox),
    })
}

async fn run_hints(
    app: AppState,
    peer: SocketAddr,
    headers: HeaderMap,
    uri: Uri,
    socket: WebSocket,
) {
    let (outbox, mut stream) = Outbox::start(socket);
    keep_alive(&outbox, &uri);
    let opened = open_hints(&app, &peer, &headers, &uri, &outbox);
    if let Err(error) = &opened {
        outbox.close(close_code(error), &close_reason(&error.message));
    }
    receive(&outbox, &mut stream, |received| {
        if matches!(received, Received::TooLarge) {
            outbox.close(1009, "message too large");
        }
    })
    .await;
    drop(opened);
}

// ---- terminal and browser streams --------------------------------------------

pub async fn terminal_stream(
    State(app): State<AppState>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    Path((session_id, terminal_id)): Path<(String, String)>,
    headers: HeaderMap,
    uri: Uri,
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Response {
    let Ok(upgrade) = upgrade else {
        return websocket_required();
    };
    let target = Target {
        session_id,
        terminal_id: Some(terminal_id),
    };
    upgrade
        .max_message_size(TERMINAL_MESSAGE_MAX_BYTES)
        .on_upgrade(move |socket| relay(app, peer, headers, uri, target, socket))
}

pub async fn browser_stream(
    State(app): State<AppState>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    Path(session_id): Path<String>,
    headers: HeaderMap,
    uri: Uri,
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Response {
    let Ok(upgrade) = upgrade else {
        return websocket_required();
    };
    let target = Target {
        session_id,
        terminal_id: None,
    };
    upgrade
        .max_message_size(BROWSER_MESSAGE_MAX_BYTES)
        .on_upgrade(move |socket| relay(app, peer, headers, uri, target, socket))
}

struct Target {
    session_id: String,
    /// `None`: the browser live view.
    terminal_id: Option<String>,
}

/// The browser side of a relayed stream.
struct Relay {
    outbox: Arc<Outbox>,
    browser: bool,
    max_buffered: usize,
    finished: AtomicBool,
    stream: Mutex<Option<Arc<RelayedStream>>>,
    tracked: Mutex<Option<Tracked>>,
}

impl Relay {
    /// Finish once: detach from the node, stop tracking, close the socket.
    fn close(&self, code: u16, reason: &str) {
        if self.finished.swap(true, Ordering::AcqRel) {
            return;
        }
        self.done();
        self.outbox.close(code, &close_reason(reason));
    }

    fn done(&self) {
        self.finished.store(true, Ordering::Release);
        let stream = self.stream.lock().unwrap_or_else(|p| p.into_inner()).take();
        let tracked = self
            .tracked
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .take();
        if let Some(stream) = stream {
            stream.close();
        }
        drop(tracked);
    }
}

impl StreamHandlers for Relay {
    fn on_frame(&self, frame: Value) {
        if self.finished.load(Ordering::Acquire) || !self.outbox.is_open() {
            return;
        }
        let live = self.browser && frame.get("type").and_then(Value::as_str) == Some("frame");
        let text = frame.to_string();
        match relay_verdict(live, self.outbox.buffered(), text.len(), self.max_buffered) {
            Verdict::Send => {
                self.outbox.send(text);
            }
            Verdict::Skip => {}
            Verdict::Close(code, reason) => self.close(code, reason),
        }
    }

    fn on_close(&self, code: u16, reason: &str) {
        self.close(code, reason);
    }
}

#[derive(Debug, PartialEq, Eq)]
enum Verdict {
    Send,
    /// A disposable live-view frame while the socket is backed up.
    Skip,
    Close(u16, &'static str),
}

/// What to do with one node→browser message of `len` bytes while `buffered`
/// bytes are queued.
fn relay_verdict(live: bool, buffered: usize, len: usize, max_buffered: usize) -> Verdict {
    if len > RELAYED_MESSAGE_MAX_BYTES {
        return if live {
            Verdict::Skip
        } else {
            Verdict::Close(1009, "message too large")
        };
    }
    if live && buffered > BROWSER_SOCKET_BACKLOG_BYTES {
        return Verdict::Skip;
    }
    if buffered > max_buffered {
        return Verdict::Close(1013, "resync required");
    }
    Verdict::Send
}

async fn relay(
    app: AppState,
    peer: SocketAddr,
    headers: HeaderMap,
    uri: Uri,
    target: Target,
    socket: WebSocket,
) {
    let (outbox, mut stream) = Outbox::start(socket);
    keep_alive(&outbox, &uri);
    let browser = target.terminal_id.is_none();
    let relay = Arc::new(Relay {
        outbox: outbox.clone(),
        browser,
        max_buffered: app.config.websocket_max_buffered_bytes,
        finished: AtomicBool::new(false),
        stream: Mutex::new(None),
        tracked: Mutex::new(None),
    });
    let opened = (|| -> ApiResult<(RelayedStream, Option<Tracked>)> {
        let identity = app.validate(&peer, &headers, &uri, &axum::http::Method::GET, true)?;
        let claimed = app.claim(&identity, &target.session_id)?;
        app.require_writable(&claimed.session)?;
        let terminal_id = match &target.terminal_id {
            None => "browser".to_owned(),
            Some(id) if (1..=100).contains(&id.chars().count()) => id.clone(),
            Some(_) => return Err(ApiError::invalid_input()),
        };
        let mut open = json!({
            "user": identity.user,
            "sessionId": claimed.pi_session_id,
            "terminalId": terminal_id,
        });
        if browser {
            open["kind"] = json!("browser");
        }
        let stream = app
            .nodes
            .open_stream(&claimed.node_id, open, browser, relay.clone())?;
        Ok((stream, track_device(&app, &identity, &headers, &outbox)))
    })();
    match opened {
        Err(error) => relay.close(close_code(&error), &error.message),
        Ok((stream, tracked)) => {
            if relay.finished.load(Ordering::Acquire) {
                // Closed while opening: let go of what arrived late.
                stream.close();
            } else {
                *relay.stream.lock().unwrap_or_else(|p| p.into_inner()) = Some(Arc::new(stream));
                *relay.tracked.lock().unwrap_or_else(|p| p.into_inner()) = tracked;
            }
        }
    }
    receive(&outbox, &mut stream, |received| {
        if relay.finished.load(Ordering::Acquire) {
            return;
        }
        let text = match received {
            Received::TooLarge => return relay.close(1009, "message too large"),
            Received::Text(text) => text,
            Received::Binary(bytes) => String::from_utf8_lossy(&bytes).into_owned(),
        };
        let session = { app.db.lock().get_session(&target.session_id) };
        let writable = session.and_then(|session| app.require_writable(&session));
        if let Err(error) = writable {
            return relay.close(close_code(&error), &error.message);
        }
        // Malformed JSON has always been ignored on these routes.
        // Sent outside the lock: a failed send ends the stream, which locks it.
        let stream = relay
            .stream
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .clone();
        if let Ok(message) = serde_json::from_str::<Value>(&text)
            && let Some(stream) = stream
        {
            stream.send(&message);
        }
    })
    .await;
    relay.done();
}

// ---- /node/connect -----------------------------------------------------------

/// Refused node connections are logged at most this often for each reason and
/// node id: `/node/connect` is outside the browser forward-auth, so anyone who
/// reaches it could otherwise fill the log, yet one failure must not hide
/// another.
pub const REFUSED_NODE_LOG_INTERVAL: std::time::Duration = std::time::Duration::from_secs(60);

/// Log a refused node connection, naming the node id it claimed (cut short,
/// as it comes from the request) and never the token, unless the same refusal
/// of the same node id was logged within [`REFUSED_NODE_LOG_INTERVAL`].
fn log_refused_node(node_id: Option<&str>) {
    let shown = match node_id {
        Some(id) => format!("{:?}", id.chars().take(64).collect::<String>()),
        None => "(none)".to_owned(),
    };
    crate::log::warn_event(
            "node_refused",
            format!(
            "refused a node connection: no PIRC_NODE_TOKENS entry matches node id {shown} and its token \
             (answered 401 before any upgrade; the same refusal is logged once a minute)"
        ),
        )
        .id("node", &shown)
        .code("invalid_node_credentials")
        .emit_limited("node credentials", &shown, REFUSED_NODE_LOG_INTERVAL);
}

pub async fn node_connect(
    State(app): State<AppState>,
    headers: HeaderMap,
    upgrade: Result<WebSocketUpgrade, WebSocketUpgradeRejection>,
) -> Response {
    let node_id = auth::header(&headers, "x-pirc-node-id");
    let token = auth::header(&headers, "authorization")
        .and_then(|value| {
            value
                .strip_prefix("Bearer ")
                .filter(|token| !token.is_empty() && !token.contains(' '))
                .map(str::to_owned)
        })
        .unwrap_or_default();
    let Ok(upgrade) = upgrade else {
        return websocket_required();
    };
    // The credentials are decided before the connection is upgraded: a
    // request that fails them is answered with plain HTTP and never becomes
    // a WebSocket.
    let valid = node_id
        .as_deref()
        .is_some_and(|node_id| valid_node_token(&app.config.node_tokens, node_id, &token));
    let Some(node_id) = node_id.filter(|_| valid) else {
        log_refused_node(auth::header(&headers, "x-pirc-node-id").as_deref());
        return ApiError::new(401, "unauthenticated", "Invalid node credentials").into_response();
    };
    upgrade
        .max_message_size(NODE_FRAME_MAX_BYTES)
        .max_frame_size(NODE_FRAME_MAX_BYTES)
        .on_upgrade(move |socket| nodes::serve(app, node_id, socket))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cursors() {
        assert_eq!(cursor_from(None).unwrap(), None);
        assert_eq!(cursor_from(Some("")).unwrap(), None);
        assert_eq!(
            cursor_from(Some("2:15")).unwrap(),
            Some(Cursor {
                epoch: 2,
                sequence: 15
            })
        );
        for bad in ["abc", "1:", ":1", "1:2:3", "-1:2", "1.0:2"] {
            assert!(cursor_from(Some(bad)).is_err(), "{bad}");
        }
    }

    /// Ten seconds of a command that writes 20 KB each 100 ms, as the agent
    /// announces it: a device is sent less than twice the output, whether it
    /// appends or shows the end.
    #[test]
    fn a_running_commands_update_goes_to_a_device_in_the_form_it_takes() {
        let (mut written, mut appending, mut showing) = (0, 0, 0);
        for index in 0..100 {
            let new = "x".repeat(20_000);
            let tail = "x".repeat(8_192);
            let event = GatewayEvent {
                session_id: "s".into(),
                epoch: 1,
                sequence: index,
                kind: "pi_event".into(),
                data: Some(json!({ "type": "tool_execution_update", "toolCallId": "t",
                    "partialResult": {
                        "content": [{ "type": "text", "text": tail }],
                        "appended": { "from": written, "text": new },
                    } })),
                timestamp: 1,
                origin: None,
            };
            written += new.len();
            let appends = event_frame(&event, true).0;
            assert!(appends.contains("\"appended\"") && !appends.contains("\"content\""));
            let shows = event_frame(&event, false).0;
            assert!(shows.contains("\"content\"") && !shows.contains("\"appended\""));
            appending += appends.len();
            showing += shows.len();
        }
        assert!(appending < 2 * written, "{appending} for {written}");
        assert!(showing < 2 * written, "{showing} for {written}");
    }

    #[test]
    fn relayed_messages_are_size_checked() {
        let max = 1024 * 1024;
        let big = RELAYED_MESSAGE_MAX_BYTES + 1;
        assert_eq!(relay_verdict(false, 0, 1000, max), Verdict::Send);
        assert_eq!(
            relay_verdict(false, 0, RELAYED_MESSAGE_MAX_BYTES, max),
            Verdict::Send
        );
        // One oversized message closes a terminal, and is dropped from the live view.
        assert_eq!(
            relay_verdict(false, 0, big, max),
            Verdict::Close(1009, "message too large")
        );
        assert_eq!(relay_verdict(true, 0, big, max), Verdict::Skip);
        // The backlog limits are unchanged.
        assert_eq!(
            relay_verdict(false, max + 1, 10, max),
            Verdict::Close(1013, "resync required")
        );
        assert_eq!(
            relay_verdict(true, BROWSER_SOCKET_BACKLOG_BYTES + 1, 10, max),
            Verdict::Skip
        );
    }

    mod keepalive {
        use std::time::Duration;

        use futures_util::StreamExt;
        use tokio_tungstenite::tungstenite::{Message, client::IntoClientRequest};

        use crate::test_support::app_with_models;

        /// The first `each` frames of two ping rounds of a quiet hint socket.
        async fn frames(query: &str, each: usize) -> Vec<Message> {
            let (app, _dir) = app_with_models(serde_json::json!({}));
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let address = listener.local_addr().unwrap();
            let router = crate::app::router(app);
            tokio::spawn(async move {
                axum::serve(
                    listener,
                    router.into_make_service_with_connect_info::<std::net::SocketAddr>(),
                )
                .await
                .unwrap();
            });
            let mut request = format!("ws://{address}/api/hints?pots=1{query}")
                .into_client_request()
                .unwrap();
            for (name, value) in [
                ("x-pirc-user", "alice"),
                ("x-pirc-client", "test/2"),
                ("origin", "https://a.example"),
                ("host", "a.example"),
            ] {
                request.headers_mut().insert(name, value.parse().unwrap());
            }
            let (mut socket, _) = tokio_tungstenite::connect_async(request).await.unwrap();
            let mut frames = Vec::new();
            for _ in 0..2 {
                tokio::time::pause();
                tokio::time::advance(Duration::from_secs(30)).await;
                tokio::time::resume();
                for _ in 0..each {
                    let frame = tokio::time::timeout(Duration::from_secs(20), socket.next());
                    frames.push(frame.await.expect("a frame in time").unwrap().unwrap());
                }
            }
            frames
        }

        #[tokio::test]
        async fn a_socket_that_asks_gets_a_frame_with_each_ping() {
            let frames = frames("&keepalive=1", 2).await;
            let keepalives = frames
                .iter()
                .filter(|frame| matches!(frame, Message::Text(text) if text.as_str() == r#"{"type":"keepalive"}"#))
                .count();
            assert_eq!(keepalives, 2, "{frames:?}");
        }

        #[tokio::test]
        async fn a_socket_that_does_not_ask_only_gets_pings() {
            let frames = frames("", 1).await;
            assert!(
                frames.iter().all(|frame| matches!(frame, Message::Ping(_))),
                "{frames:?}"
            );
        }
    }

    mod node_link_credentials {
        use tokio_tungstenite::tungstenite::{Error, client::IntoClientRequest};

        use crate::test_support::app_with_models;

        const NODE_TOKEN: &str = "0123456789abcdef0123456789abcdef";

        /// The status of a handshake with these headers: `101` when the
        /// connection upgraded, else the HTTP answer.
        async fn handshake(headers: &[(&str, &str)]) -> u16 {
            let (app, _dir) = app_with_models(serde_json::json!({}));
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let address = listener.local_addr().unwrap();
            let router = crate::app::router(app);
            tokio::spawn(async move {
                axum::serve(
                    listener,
                    router.into_make_service_with_connect_info::<std::net::SocketAddr>(),
                )
                .await
                .unwrap();
            });
            let mut request = format!("ws://{address}/node/connect")
                .into_client_request()
                .unwrap();
            for (name, value) in headers {
                request.headers_mut().insert(
                    axum::http::HeaderName::from_bytes(name.as_bytes()).unwrap(),
                    value.parse().unwrap(),
                );
            }
            match tokio_tungstenite::connect_async(request).await {
                Ok((_socket, response)) => response.status().as_u16(),
                Err(Error::Http(response)) => response.status().as_u16(),
                Err(other) => panic!("unexpected handshake failure: {other}"),
            }
        }

        fn bearer(token: &str) -> String {
            format!("Bearer {token}")
        }

        #[tokio::test]
        async fn a_valid_token_connects() {
            let authorization = bearer(NODE_TOKEN);
            let status = handshake(&[
                ("x-pirc-node-id", "node"),
                ("authorization", authorization.as_str()),
            ])
            .await;
            assert_eq!(status, 101);
        }

        #[tokio::test]
        async fn refused_credentials_never_upgrade() {
            let wrong = bearer("wrong-token-wrong-token-wrong-token");
            let right = bearer(NODE_TOKEN);
            let cases: [(&str, Vec<(&str, &str)>); 7] = [
                ("no credentials", vec![]),
                ("no token", vec![("x-pirc-node-id", "node")]),
                ("no node id", vec![("authorization", right.as_str())]),
                (
                    "wrong token",
                    vec![
                        ("x-pirc-node-id", "node"),
                        ("authorization", wrong.as_str()),
                    ],
                ),
                (
                    "malformed token",
                    vec![
                        ("x-pirc-node-id", "node"),
                        ("authorization", "Basic bm9kZTp0b2tlbg=="),
                    ],
                ),
                (
                    "a node no longer listed",
                    vec![
                        ("x-pirc-node-id", "retired"),
                        ("authorization", right.as_str()),
                    ],
                ),
                (
                    "another node's token",
                    vec![
                        ("x-pirc-node-id", "other"),
                        ("authorization", right.as_str()),
                    ],
                ),
            ];
            for (name, headers) in cases {
                assert_eq!(handshake(&headers).await, 401, "{name}");
            }
        }
    }
}
